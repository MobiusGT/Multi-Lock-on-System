import AppKit
import ImageIO
import MultiLockOnSystemKit
import SwiftUI

/// Inline Target Style Samples strip shared between `Capture & Queue` (with capture action)
/// and `Presets & Glossary` (for managing preset reference samples).
struct StyleSampleStripView: View {
    @Environment(AppModel.self) private var model

    let preset: ShowPreset
    let canCapture: Bool
    var captureJobID: UUID? = nil
    let onCapture: (() -> Void)?
    let onRemove: (UUID) -> Void

    private var frameAvailable: Bool {
        guard let captureJobID else { return true }
        let scrubber = model.frameScrubber
        return scrubber.currentJobUID == captureJobID && scrubber.currentFrame != nil && !scrubber.isDecoding
    }

    private var samples: [StyleSampleReference] {
        preset.styleSamples
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                HStack(spacing: Space.xs) {
                    Text("Target Style Samples (\(samples.count))")
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                    InfoPopoverButton(
                        title: "Target Style Samples",
                        message: "Capture 1–2 frames showing typical target subtitles (for example, regular white dialogue and italic or secondary-color lines). Stage 2 attaches these lossless PNG crops so Vision LLMs recognize your target fansub style and ignore baked-in source signs or credits."
                    )
                }

                if samples.count < StyleSampleStorage.maxRecommendedSamples {
                    Text("1–2 recommended")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if let onCapture {
                    Button {
                        onCapture()
                    } label: {
                        Label("Capture Style Sample", systemImage: "camera.viewfinder")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!canCapture || !frameAvailable)
                    .help("Crop the active Include Zone from the current frame as a lossless PNG Target Style Sample (⌘Z to undo)")
                }
            }

            if samples.isEmpty {
                Text("Scrub to a frame showing your target subtitle font and click Capture Style Sample.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Space.sm) {
                        ForEach(samples) { sample in
                            StyleSampleThumbnailCard(
                                sample: sample,
                                presetUID: preset.uid,
                                onRemove: { onRemove(sample.id) }
                            )
                        }
                    }
                }
            }
        }
    }
}

private struct StyleSampleThumbnailCard: View {
    let sample: StyleSampleReference
    let presetUID: UUID
    @Environment(AppModel.self) private var model
    let onRemove: () -> Void

    @State private var isHovering = false
    @State private var showPreviewPopover = false

    @State private var decoded: CGImage?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        VStack(alignment: .leading, spacing: Space.xs) {
            ZStack(alignment: .topTrailing) {
                ZStack {
                    Surface.videoCanvas
                    if let decoded {
                        Image(decorative: decoded, scale: 1)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Label("Missing PNG", systemImage: "photo")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: LayoutMetric.styleSampleThumbWidth, height: LayoutMetric.styleSampleThumbHeight)
                .clipShape(shape)
                .overlay(shape.strokeBorder(isHovering ? Palette.accent : Surface.hairline, lineWidth: 1))
                .contentShape(shape)
                .onTapGesture {
                    showPreviewPopover.toggle()
                }
                .onHover { hovering in
                    isHovering = hovering
                }
                .help("Click to inspect full-resolution Target Style Sample (\(sample.dimensionSummary))")

                Button {
                    onRemove()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(KitInk.scrimText)
                        .background(KitInk.scrim, in: Circle())
                }
                .buttonStyle(.plain)
                .padding(Space.xs)
                .accessibilityLabel("Remove Style Sample \(sample.label)")
                .help("Remove Target Style Sample (⌘Z to undo)")
            }

            HStack(spacing: Space.xs) {
                Text(sample.label)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text(sample.dimensionSummary)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: LayoutMetric.styleSampleThumbWidth)
        }
        .padding(Space.xs)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .task(id: sample.filename) {
            decoded = nil
            let root = model.presetAssetsRootDirectory
            let name = sample.filename
            let uid = presetUID
            let image: CGImage? = await BackgroundIO.run {
                guard !Task.isCancelled,
                      let data = StyleSampleStorage.readPNGData(filename: name, rootDirectory: root, presetUID: uid),
                      let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
            }
            if !Task.isCancelled { decoded = image }
        }
        .popover(isPresented: $showPreviewPopover, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack {
                    Text(sample.label)
                        .font(.headline)
                    Spacer()
                    Text(sample.dimensionSummary)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let decoded {
                    Image(decorative: decoded, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: LayoutMetric.styleSamplePopoverWidth)
                        .background(Surface.videoCanvas, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                }
                Text(sample.filename)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
            }
            .padding(Space.md)
            .frame(width: LayoutMetric.styleSamplePopoverWidth)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Target Style Sample \(sample.label), \(sample.dimensionSummary)")
    }
}
