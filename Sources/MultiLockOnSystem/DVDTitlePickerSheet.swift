import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// S-028 modal sheet for inspecting and selecting Titles/PGCs, Subtitle Streams (e.g., `0x20 English`),
/// and Audio Streams from a `VIDEO_TS` disc folder, `.vob`+`.ifo`, or VobSub `.idx`/`.sub` job.
struct DVDTitlePickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    let job: ExtractionJob

    @State private var isLoading = true
    @State private var loadError: String? = nil
    @State private var inspectResult: WorkerDVDInspectResult? = nil
    @State private var selectedTitleNumbers: Set<Int> = []
    @State private var selectedSubtitleStreamID: Int = 0x20
    @State private var selectedAudioTrackIndex: Int = 0

    private var preferredSourceLanguage: String {
        model.resolvedPreset(for: job)?.sourceLanguage ?? "jpn"
    }

    private var availableTitles: [WorkerDVDTitleInfo] {
        inspectResult?.titles ?? []
    }

    private var primaryTitle: WorkerDVDTitleInfo? {
        if let firstChosen = availableTitles.first(where: { selectedTitleNumbers.contains($0.titleNumber) }) {
            return firstChosen
        }
        return availableTitles.first
    }

    private var availableSubtitles: [WorkerDVDSubtitleStream] {
        primaryTitle?.subtitleStreams ?? []
    }

    private var availableAudio: [WorkerDVDAudioStream] {
        primaryTitle?.audioStreams ?? []
    }

    private var chosenTitleCount: Int {
        selectedTitleNumbers.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            // Header
            HStack(alignment: .top, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(job.inputSourceKind == .vobSubPair ? "Choose VobSub Subtitle Track" : "Choose DVD Titles & Streams")
                        .font(.title3.weight(.semibold))
                    Text(job.sourcePath)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                if let result = inspectResult {
                    StatusBadge(
                        title: "\(result.frameWidth)×\(result.frameHeight)",
                        symbol: "opticaldisc",
                        tone: .info
                    )
                }
            }

            if isLoading {
                VStack(spacing: Space.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Inspecting IFO tables, PGC titles, and subtitle streams…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 220)
            } else if let error = loadError {
                InlineBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "Could Not Inspect DVD Source",
                    detail: error,
                    tone: .error,
                    actionTitle: "Retry",
                    actionHelp: "Re-scan IFO tables and subtitle streams"
                ) {
                    Task { await loadDVDInfo() }
                }
                .frame(maxWidth: .infinity, minHeight: 140, alignment: .top)
            } else {
                // Stream pickers (Subtitle + Audio)
                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    GridRow {
                        HStack(spacing: Space.xs) {
                            Text("Subtitle Stream")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            InfoPopoverButton(
                                title: "DVD / VobSub Subtitle Stream",
                                message: "Multi Lock-on System auto-selects English when present. Each SPU bitmap stream preserves exact millisecond timestamps and (x, y) placement directly without video scanning."
                            )
                        }
                        if availableSubtitles.isEmpty {
                            Text("Default Stream 0x20")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        } else {
                            AdaptiveOptionPicker(
                                "Subtitle Stream",
                                options: availableSubtitles.map(\.streamID),
                                selection: $selectedSubtitleStreamID,
                                help: "Select which bitmap subtitle stream to decode"
                            ) { streamID in
                                availableSubtitles.first(where: { $0.streamID == streamID })?.label
                                    ?? String(format: "Stream 0x%02X", streamID)
                            }
                            .labelsHidden()
                        }
                    }

                    if !availableAudio.isEmpty && job.inputSourceKind != .vobSubPair {
                        GridRow {
                            HStack(spacing: Space.xs) {
                                Text("Audio Stream")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                InfoPopoverButton(
                                    title: "DVD Audio Track",
                                    message: "Auto-matched to your Show Preset's source language (\(preferredSourceLanguage.uppercased())) for Stage 1.5 Audio STT cross-checking."
                                )
                            }
                            AdaptiveOptionPicker(
                                "Audio Stream",
                                options: availableAudio.map(\.audioIndex),
                                selection: $selectedAudioTrackIndex,
                                help: "Choose which embedded DVD audio track Stage 1.5 transcribes"
                            ) { idx in
                                availableAudio.first(where: { $0.audioIndex == idx })?.label ?? "Track \(idx + 1)"
                            }
                            .labelsHidden()
                        }
                    }
                }

                // Multi-Title / PGC list (for VIDEO_TS / VOB+IFO)
                if !availableTitles.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack {
                            Text("Disc Titles / PGCs (\(availableTitles.count))")
                                .font(.callout.weight(.semibold))
                            Spacer()
                            if availableTitles.count > 1 {
                                Button("Select All") {
                                    selectedTitleNumbers = Set(availableTitles.map(\.titleNumber))
                                }
                                .buttonStyle(.link)
                                .controlSize(.small)
                                .help("Queue every discovered episode title on this disc")

                                Button("Title 1 Only") {
                                    if let first = availableTitles.first {
                                        selectedTitleNumbers = [first.titleNumber]
                                    }
                                }
                                .buttonStyle(.link)
                                .controlSize(.small)
                                .help("Select only the first program chain")
                            }
                        }

                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(availableTitles.enumerated()), id: \.element.titleNumber) { idx, title in
                                    let isSelected = selectedTitleNumbers.contains(title.titleNumber)
                                    HStack(spacing: Space.sm) {
                                        Toggle(isOn: Binding(
                                            get: { isSelected },
                                            set: { checked in
                                                if checked {
                                                    selectedTitleNumbers.insert(title.titleNumber)
                                                } else if selectedTitleNumbers.count > 1 {
                                                    selectedTitleNumbers.remove(title.titleNumber)
                                                }
                                            }
                                        )) {
                                            VStack(alignment: .leading, spacing: 2) { // grid: ok tight title/meta stack
                                                Text("Title \(title.titleNumber)")
                                                    .font(.callout.weight(.medium))
                                                Text(
                                                    "VTS \(String(format: "%02d", title.vtsNumber)) · PGC \(title.pgcNumber ?? 1) · \(formatDuration(title.durationSeconds)) · \(title.vobPaths.count) VOB \(title.vobPaths.count == 1 ? "file" : "files")"
                                                )
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                            }
                                        }
                                        .toggleStyle(.checkbox)
                                        .help("Include Title \(title.titleNumber) in the extraction queue")
                                        Spacer()
                                    }
                                    .padding(.horizontal, Space.sm)
                                    .padding(.vertical, Space.xs)
                                    .overlay(alignment: .bottom) {
                                        if idx < availableTitles.count - 1 {
                                            Divider()
                                        }
                                    }
                                }
                            }
                        }
                        .frame(minHeight: 120, maxHeight: 220)
                        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                                .strokeBorder(Surface.hairline, lineWidth: 1)
                        )
                    }
                }
            }

            // Footer buttons
            HStack {
                if chosenTitleCount > 1 {
                    Text("\(chosenTitleCount) titles will be queued as separate jobs.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .help("Close without changing the DVD title or subtitle stream")

                Button(chosenTitleCount > 1 ? "Queue \(chosenTitleCount) Titles" : "Apply Selection") {
                    commitSelection()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(isLoading || loadError != nil || availableTitles.isEmpty || selectedTitleNumbers.isEmpty)
                .help("Apply the chosen DVD title(s) and subtitle stream to this job")
            }
        }
        .padding(Space.lg)
        .frame(width: 560)
        .task(id: job.uid) {
            await loadDVDInfo()
        }
    }

    private func loadDVDInfo() async {
        isLoading = true
        loadError = nil
        do {
            let result = try await model.inspectDVDSource(for: job.uid)
            inspectResult = result

            // Select matching title (or all episode-length titles on multi-episode VIDEO_TS discs).
            if job.inputSourceKind == .dvdVideoTS, result.titles.count > 1 {
                let episodeTitles = result.titles.filter { $0.durationSeconds >= 600 }
                if !episodeTitles.isEmpty {
                    selectedTitleNumbers = Set(episodeTitles.map(\.titleNumber))
                } else {
                    selectedTitleNumbers = Set(result.titles.map(\.titleNumber))
                }
            } else if let current = result.titles.first(where: { $0.titleNumber == job.dvdTitleNumber }) {
                selectedTitleNumbers = [current.titleNumber]
            } else if let first = result.titles.first {
                selectedTitleNumbers = [first.titleNumber]
            }

            let titleStreams = result.titles.first(where: { selectedTitleNumbers.contains($0.titleNumber) }) ?? result.titles.first
            let subStreams = titleStreams?.subtitleStreams ?? []
            let audioStreams = titleStreams?.audioStreams ?? []

            // Auto-select English subtitle stream (or job's existing stream if present).
            if let existing = subStreams.first(where: { $0.streamID == job.dvdSubtitleStreamID }) {
                selectedSubtitleStreamID = existing.streamID
            } else if let recommended = BitmapRoutingPolicy.recommendedSubtitleStream(
                in: subStreams,
                preferredLanguage: "eng"
            ) {
                selectedSubtitleStreamID = recommended.streamID
            } else if let firstSub = subStreams.first {
                selectedSubtitleStreamID = firstSub.streamID
            }

            // Auto-select Audio stream matching Show Preset sourceLanguage.
            if !audioStreams.isEmpty {
                selectedAudioTrackIndex = BitmapRoutingPolicy.recommendedAudioTrackIndex(
                    in: audioStreams,
                    preferredSourceLanguage: preferredSourceLanguage
                )
            } else {
                selectedAudioTrackIndex = job.selectedAudioTrackIndex
            }

            isLoading = false
        } catch {
            loadError = error.localizedDescription
            isLoading = false
        }
    }

    private func commitSelection() {
        let chosenSub = availableSubtitles.first(where: { $0.streamID == selectedSubtitleStreamID })
            ?? availableSubtitles.first
            ?? WorkerDVDSubtitleStream(
                streamID: selectedSubtitleStreamID,
                index: 0,
                language: "und",
                label: String(format: "Stream 0x%02X", selectedSubtitleStreamID)
            )
        let chosenAudioLabel = availableAudio.first(where: { $0.audioIndex == selectedAudioTrackIndex })?.label ?? ""

        let orderedTitles = availableTitles
            .filter { selectedTitleNumbers.contains($0.titleNumber) }
            .sorted { $0.titleNumber < $1.titleNumber }

        let selections = orderedTitles.map { title in
            DVDTitleSelectionChoice(
                title: title,
                subtitleStream: chosenSub,
                audioTrackIndex: selectedAudioTrackIndex,
                audioTrackLabel: chosenAudioLabel
            )
        }

        _ = model.applyDVDTitleSelection(
            for: job.uid,
            selections: selections,
            inspectResult: inspectResult,
            undoManager: undoManager
        )
        dismiss()
    }

    private func formatDuration(_ seconds: Double) -> String {
        guard seconds > 0 else { return "—" }
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
