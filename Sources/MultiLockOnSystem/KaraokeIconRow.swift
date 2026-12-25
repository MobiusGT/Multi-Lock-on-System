import AppKit
import MultiLockOnSystemKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 19j A picture in place of a shape

/// Takes an SVG file as the shape of a guide, of particles or of what pops up behind a syllable, and changes its colors.
struct KaraokeIconRow: View {
    /// What the icon is there for, such as `the ball`.
    let use: String
    let icon: CompositeVectorIcon?
    let steps: KaraokeChoiceSteps
    let set: (inout KaraokeAnimationChoice, CompositeVectorIcon?) -> Void
    @State private var notes: [String] = []
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            WrappingRow(spacing: Space.sm) {
                if let icon {
                    KaraokeIconPicture(icon: icon)
                        .frame(width: Space.section, height: Space.section)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(icon.name.isEmpty ? "Custom Icon" : icon.name)
                            .lineLimit(1)
                        Text("\(icon.layers.count) of \(CompositeVectorIcon.maxLayers) layers · \(icon.vertexCount) of \(CompositeVectorIcon.maxVertices) points")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                Button(icon == nil ? "Use an SVG File…" : "Replace…", systemImage: "square.and.arrow.down", action: pick)
                    .help("Draw \(use) as the picture of an SVG file, in up to \(CompositeVectorIcon.maxLayers) colors. You can also drop the file here")
                if icon != nil {
                    Button("Remove", systemImage: "trash") { change(nil) }
                        .help("Draw \(use) as a shape of the app again")
                }
            }
            if let icon {
                WrappingRow(spacing: Space.xs) {
                    ForEach(Array(icon.layers.enumerated()), id: \.offset) { place, layer in
                        KaraokeShadePicker(title: "Layer \(place + 1)", hex: layer.colorHex.isEmpty ? "#FFFFFF" : layer.colorHex, help: layer.colorHex.isEmpty ? "Layer \(place + 1) has the color of the line. Choose one of its own" : "The color of layer \(place + 1)") { hex in
                            recolor { $0.setColor(hex, ofLayer: place) }
                        }
                        .labelsHidden()
                    }
                    if !icon.colors.isEmpty {
                        Button("Colors of the Line") { recolor { icon in for place in icon.layers.indices { icon.setColor("", ofLayer: place) } } }
                            .help("Let every layer follow the colors that \(use) would have without an icon")
                    }
                }
            }
            if let problem { KaraokeSongNote(problem, isWarning: true) }
            ForEach(notes, id: \.self) { KaraokeSongNote($0) }
        }
        .controlSize(.small)
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: { $0.pathExtension.lowercased() == "svg" }) else { return false }
            Task { await read(url) }
            return true
        }
    }

    private func change(_ icon: CompositeVectorIcon?) {
        (notes, problem) = ([], nil)
        steps.change { set(&$0, icon) }
    }

    private func recolor(_ make: (inout CompositeVectorIcon) -> Void) {
        guard var icon else { return }
        make(&icon)
        steps.change { set(&$0, icon) }
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.title = "Choose an SVG File"
        panel.allowedContentTypes = [.svg]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await read(url) }
    }

    private func read(_ url: URL) async {
        do {
            let imported = try await BackgroundIO.run { try KaraokeIconFile.read(url) }
            change(imported.icon)
            notes = imported.notes
        } catch {
            problem = "Couldn’t use \(url.lastPathComponent). \(error.localizedDescription)"
        }
    }
}

nonisolated enum KaraokeIconFile {
    static func read(_ url: URL) throws -> KaraokeSVGImporter.Imported {
        try KaraokeSVGImporter.icon(from: ZGMFXLocalStore.readRegularFile(url, limit: KaraokeSVGImporter.maxBytes), name: url.deletingPathExtension().lastPathComponent)
    }
}

/// An icon as a player draws it, on a dark backdrop.
struct KaraokeIconPicture: View {
    let icon: CompositeVectorIcon

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / CGFloat(CompositeVectorIcon.side)
            let place = CGAffineTransform(translationX: size.width / 2, y: size.height / 2).scaledBy(x: scale, y: scale)
            for layer in icon.layers {
                let color = layer.colorHex.isEmpty ? KitInk.scrimText : Color(cgColor: KaraokeThemeColors.color(layer.colorHex))
                context.fill(Path(layer.path).applying(place), with: .color(color.opacity(layer.opacity)))
            }
        }
        .padding(2)
        .background(Surface.videoCanvas, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        .accessibilityLabel(icon.name.isEmpty ? "Custom icon" : icon.name)
    }
}
