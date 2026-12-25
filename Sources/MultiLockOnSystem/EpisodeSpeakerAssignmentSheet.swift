import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// Sheet launch identity for per-episode speaker assignment (`12-14b`).
struct EpisodeSpeakerAssignmentRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    let jobUID: UUID

    init(id: UUID = UUID(), jobUID: UUID) {
        self.id = id
        self.jobUID = jobUID
    }
}

/// Compact toolbar entry shown in `Flagged Review` (`⌘3`) and `STT Compare` (`⌘4`) whenever
/// the active episode has diarized speakers.
struct EpisodeSpeakersToolbarButton: View {
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Speakers", systemImage: "person.wave.2")
        }
        .disabled(isDisabled)
        .help("Match diarized episode speakers against the Show Character Sheet & Voice Bank, audition sample clips, and apply ASS Actor names (⌘Z)")
    }
}

/// Per-episode speaker review & enrollment sheet (`12-14b`):
/// - Runs pure-Swift cosine + Hungarian matching against confirmed voice profiles.
/// - Auditions each speaker's representative clip via `PsychoFrameTools.extractPCM`.
/// - Leaves **Enroll / Update Voice Profile** unchecked by default on `Unsure` / `Unmatched` matches
///   so unconfirmed predictions never contaminate stored centroids.
/// - Applies all cue `Name` (Actor) updates and explicitly confirmed voice enrollments in one atomic `⌘Z` step.
struct EpisodeSpeakerAssignmentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var environmentUndoManager
    @Query(sort: \ShowPreset.createdAt, order: .reverse) private var presets: [ShowPreset]

    let request: EpisodeSpeakerAssignmentRequest
    let parentUndoManager: UndoManager?

    init(request: EpisodeSpeakerAssignmentRequest, parentUndoManager: UndoManager? = nil) {
        self.request = request
        self.parentUndoManager = parentUndoManager
    }

    private var effectiveUndoManager: UndoManager? {
        parentUndoManager ?? model.mainUndoManager ?? environmentUndoManager
    }

    @State private var selectedPresetUID: UUID? = nil
    @State private var rows: [SpeakerAssignmentRowState] = []
    @State private var hasMOSSSpeakers: Bool = false
    @State private var statusBanner: String? = nil

    private var job: ExtractionJob? {
        model.fetchJob(uid: request.jobUID)
    }

    private var activePreset: ShowPreset? {
        if let uid = selectedPresetUID, let match = presets.first(where: { $0.uid == uid }) {
            return match
        }
        if let jobPreset = job?.presetUID, let match = presets.first(where: { $0.uid == jobPreset }) {
            return match
        }
        return presets.first
    }

    private var activeSheet: ShowCharacterSheet {
        activePreset?.characterSheet ?? .empty
    }

    private var isMediaOnline: Bool {
        model.resolveAuditionTarget(forJobUID: request.jobUID) != nil
    }

    private var pendingBindingCount: Int {
        rows.count { $0.hasExecutableBinding }
    }

    private var pendingEnrollmentCount: Int {
        rows.count { $0.willEnrollVoiceProfile }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            headerSection
            presetSelectorRow

            if let error = model.voiceClipAudition.lastError {
                bannerRow(error, symbol: "exclamationmark.triangle.fill", tone: .error)
            } else if let statusBanner {
                bannerRow(statusBanner, symbol: "info.circle.fill", tone: .info)
            }

            if rows.isEmpty && !hasMOSSSpeakers {
                ContentUnavailableView {
                    Label("No Diarized Speakers", systemImage: "person.wave.2")
                } description: {
                    Text("Run Stage 1.5 Audio STT with a diarizing engine to identify speakers in this episode.")
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.md) {
                        if hasMOSSSpeakers {
                            MOSSSpeakerMappingSection(
                                jobUID: request.jobUID,
                                presetUID: activePreset?.uid,
                                characterSheet: activeSheet,
                                activeUndoManager: effectiveUndoManager
                            ) { _ in
                                rebuildMatches()
                            }
                        }

                        if !rows.isEmpty {
                            VStack(alignment: .leading, spacing: Space.sm) {
                                ForEach($rows) { $row in
                                    speakerRowCard($row)
                                }
                            }
                        }
                    }
                    .padding(.vertical, Space.xs)
                }
                .frame(maxHeight: 420)
            }

            footerSection
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("speaker-assignment-sheet")
        .noInitialFocus()
        .sheetUndoRouting(effectiveUndoManager, fallback: model.mainUndoManager)
        .onAppear {
            selectedPresetUID = job?.presetUID ?? presets.first?.uid
            rebuildMatches()
        }
        .onChange(of: selectedPresetUID) { _, _ in
            rebuildMatches()
        }
        .onDisappear {
            model.voiceClipAudition.stop()
        }
    }

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Image(systemName: "person.wave.2")
                .font(.headline)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Assign Episode Speakers")
                    .font(.headline)
                Text(job?.title ?? "Episode")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Confirmed Voice Bank & Anti-Contamination",
                message: "Automatic voice matching runs locally against explicitly confirmed voice profiles only.\n\nWeak or ambiguous matches are flagged Unsure with enrollment unchecked by default so a misread never averages into a character's voiceprint. Applying writes canonical character names into the ASS Name (Actor) column in one ⌘Z undo step."
            )
        }
    }

    private var presetSelectorRow: some View {
        HStack(spacing: Space.sm) {
            Text("Show Character Sheet")
                .font(.callout)
                .foregroundStyle(.secondary)

            if presets.isEmpty {
                Button("Create Show Preset", systemImage: "plus") {
                    let name = job?.presetName.isEmpty == false ? job!.presetName : "Show Preset"
                    model.addPreset(name: name, undoManager: effectiveUndoManager)
                    selectedPresetUID = model.selectedPresetUID
                    rebuildMatches()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Create a Show Preset to store this show's Character Sheet and confirmed voice profiles")
            } else {
                AdaptiveOptionPicker(
                    "Show Preset",
                    options: presets.map(\.uid),
                    selection: Binding(
                        get: { activePreset?.uid ?? presets[0].uid },
                        set: { selectedPresetUID = $0 }
                    ),
                    help: "Select the Show Preset whose Character Sheet and Voice Bank to match against"
                ) { uid in
                    presets.first(where: { $0.uid == uid })?.name ?? "Show Preset"
                }
                .labelsHidden()
            }

            Spacer(minLength: Space.sm)

            if !isMediaOnline {
                StatusBadge(title: "Media Offline", symbol: "bolt.slash", tone: .warning)
                    .help("Relink the episode video to audition speaker clips")
            }
        }
    }

    private func speakerRowCard(_ rowBinding: Binding<SpeakerAssignmentRowState>) -> some View {
        let row = rowBinding.wrappedValue
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let clipKey = "episode-\(request.jobUID.uuidString)-\(row.speakerID)"
        let isThisActive = model.voiceClipAudition.activeClipKey == clipKey
        let isThisLoading = isThisActive && model.voiceClipAudition.isLoading
        let isThisPlaying = isThisActive && model.voiceClipAudition.isPlaying
        let canPlayClip = isMediaOnline && row.centroid.representativeClip != nil

        return VStack(alignment: .leading, spacing: Space.sm) {
            // Top bar: Speaker ID, stats, sample clip audition, semantic confidence badge
            HStack(alignment: .center, spacing: Space.sm) {
                Text(row.speakerID)
                    .font(.callout.monospaced().weight(.semibold))
                    .foregroundStyle(.primary)

                Text(row.statsSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()

                Spacer(minLength: Space.sm)

                matchConfidenceBadge(for: row)

                Button {
                    if let clip = row.centroid.representativeClip {
                        model.toggleAuditionSpeakerClip(clipKey: clipKey, jobUID: request.jobUID, clip: clip)
                    }
                } label: {
                    if isThisLoading {
                        HStack(spacing: Space.xs) {
                            ProgressView().controlSize(.small)
                            Text("Loading…")
                        }
                    } else {
                        Label(
                            isThisPlaying ? "Stop" : "Play Sample Clip",
                            systemImage: isThisPlaying ? "stop.fill" : "play.fill"
                        )
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!canPlayClip)
                .help(auditionTooltip(for: row, canPlay: canPlayClip))
            }

            // Target character assignment picker
            HStack(spacing: Space.sm) {
                Text("Assign to")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(width: 64, alignment: .leading)

                let targetOptions = characterPickerOptions
                AdaptiveOptionPicker(
                    "Character",
                    options: targetOptions,
                    selection: Binding(
                        get: { rowBinding.wrappedValue.selection },
                        set: { nextSelection in
                            rowBinding.wrappedValue.selection = nextSelection
                            if case .existing(let charID) = nextSelection {
                                let charProfiles = activeSheet.character(byID: charID)?.voiceProfiles ?? []
                                if let currentProf = rowBinding.wrappedValue.profileSelection.profileID,
                                   !charProfiles.contains(where: { $0.id == currentProf })
                                {
                                    rowBinding.wrappedValue.profileSelection = charProfiles.first.map { .existing($0.id) } ?? .createNew
                                }
                            } else if case .createNew = nextSelection {
                                rowBinding.wrappedValue.profileSelection = .createNew
                            }
                        }
                    ),
                    help: "Choose an existing character, create a new character card, or keep the current speaker label"
                ) { option in
                    optionTitle(option)
                }
                .labelsHidden()

                if case .createNew = row.selection {
                    TextField("New character canonical name…", text: rowBinding.newCharacterName)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel("New character name for \(row.speakerID)")
                }
            }

            // Explicit confirmation gate for WavLM voice-profile enrollment
            if row.hasExecutableBinding && row.centroid.embedding != nil {
                HStack(spacing: Space.sm) {
                    Toggle("Enroll / Update Voice Profile", isOn: rowBinding.enrollVoiceProfile)
                        .toggleStyle(.checkbox)
                        .font(.callout)
                        .help(
                            row.matchResult.classification.isUnsure
                                ? "Unchecked by default on Unsure matches. Check only after listening to confirm this voice belongs to the chosen character."
                                : "Average this speaker's WavLM embedding into the selected character's confirmed voice profile"
                        )

                    Spacer(minLength: Space.sm)

                    if row.enrollVoiceProfile {
                        profilePicker(for: rowBinding)
                    }
                }

                if row.matchResult.classification.isUnsure && !row.enrollVoiceProfile {
                    Text("Match is Unsure — verify by listening before enrolling into the Voice Bank.")
                        .font(.caption)
                        .foregroundStyle(StatusTone.warning.foreground)
                }
            } else if row.hasExecutableBinding && row.centroid.embedding == nil {
                Text("No WavLM embedding for this run — applying updates ASS Actor names only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(Space.md)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    @ViewBuilder
    private func matchConfidenceBadge(for row: SpeakerAssignmentRowState) -> some View {
        switch row.matchResult.classification {
        case .confident(let charID, _, let sim):
            let name = activeSheet.character(byID: charID)?.canonicalName ?? "Match"
            StatusBadge(
                title: "Confident · \(Int((sim * 100).rounded()))%",
                symbol: "checkmark.seal.fill",
                tone: .ready
            )
            .help("High-confidence WavLM match to \(name) (\(Int((sim * 100).rounded()))% cosine similarity)")

        case .unsure(let charID, _, let sim, let runnerUpID):
            let name = activeSheet.character(byID: charID)?.canonicalName ?? "Candidate"
            let runnerUpText: String = {
                if let runnerUpID, let other = activeSheet.character(byID: runnerUpID)?.canonicalName {
                    return " Ambiguous with \(other) — listen before enrolling."
                }
                return " Below high-confidence threshold — listen before enrolling."
            }()
            StatusBadge(
                title: "Unsure · \(Int((sim * 100).rounded()))%",
                symbol: "exclamationmark.triangle.fill",
                tone: .warning
            )
            .help("Unsure match to \(name) (\(Int((sim * 100).rounded()))%).\(runnerUpText)")

        case .unmatched:
            StatusBadge(
                title: "Unmatched",
                symbol: "person.crop.circle.badge.questionmark",
                tone: .neutral
            )
            .help("No confirmed voice profile matched this speaker above threshold")
        }
    }

    @ViewBuilder
    private func profilePicker(for rowBinding: Binding<SpeakerAssignmentRowState>) -> some View {
        let row = rowBinding.wrappedValue
        let existingProfiles: [CharacterVoiceProfile] = {
            if case .existing(let charID) = row.selection {
                return activeSheet.character(byID: charID)?.voiceProfiles ?? []
            }
            return []
        }()
        let options: [ProfileTargetOption] = existingProfiles.map { .existing($0.id) } + [.createNew]

        HStack(spacing: Space.sm) {
            if options.count > 1 {
                AdaptiveOptionPicker(
                    "Voice Profile",
                    options: options,
                    selection: rowBinding.profileSelection,
                    help: "Update an existing confirmed profile or create a distinct profile (e.g. Young / Flashback)"
                ) { opt in
                    switch opt {
                    case .existing(let id):
                        if let prof = existingProfiles.first(where: { $0.id == id }) {
                            return "Update \(prof.label) (\(prof.enrolledSampleCount))"
                        }
                        return "Existing Profile"
                    case .createNew:
                        return "New Profile…"
                    }
                }
                .labelsHidden()
                .frame(width: 176)
            }

            if case .createNew = row.profileSelection {
                TextField("Profile label", text: rowBinding.newProfileLabel)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 128)
                    .accessibilityLabel("Voice profile label for \(row.speakerID)")
                    .help("Label for this voice profile, e.g. Primary VA or Young / Flashback")
            }
        }
    }

    private var footerSection: some View {
        HStack(spacing: Space.sm) {
            Text(footerSummary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()

            Spacer(minLength: Space.sm)

            Button("Cancel") {
                model.voiceClipAudition.stop()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .help("Close without modifying cue speaker labels or voice profiles (Esc)")

            Button("Apply Selected (⌘Z)") {
                applyBindings()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(activePreset == nil || pendingBindingCount == 0)
            .help("Update matching cues' ASS Actor (Name) field and enroll checked confirmed voice profiles in one atomic ⌘Z undo step")
        }
    }

    private func bannerRow(_ text: String, symbol: String, tone: StatusTone) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: symbol)
                .foregroundStyle(tone.foreground)
                .accessibilityHidden(true)
            Text(text)
                .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    // MARK: - Helpers

    private var characterPickerOptions: [CharacterTargetOption] {
        [.skip] + activeSheet.characters.map { .existing($0.id) } + [.createNew]
    }

    private func optionTitle(_ option: CharacterTargetOption) -> String {
        switch option {
        case .skip:
            return "Keep Original Label"
        case .existing(let id):
            return activeSheet.character(byID: id)?.canonicalName ?? "Character"
        case .createNew:
            return "Create New Character…"
        }
    }

    private var footerSummary: String {
        guard pendingBindingCount > 0 else { return "Select a character for one or more speakers to apply." }
        let bindText = "\(pendingBindingCount) \(pendingBindingCount == 1 ? "speaker" : "speakers") assigned"
        if pendingEnrollmentCount > 0 {
            return "\(bindText) · \(pendingEnrollmentCount) \(pendingEnrollmentCount == 1 ? "voice" : "voices") to enroll"
        }
        return bindText
    }

    private func auditionTooltip(for row: SpeakerAssignmentRowState, canPlay: Bool) -> String {
        if !isMediaOnline {
            return "Source media is offline. Relink the episode video to audition clips."
        }
        guard let clip = row.centroid.representativeClip else {
            return "No representative clip timestamp available for \(row.speakerID)."
        }
        return "Play \(row.speakerID)'s representative clip (\(SubtitleCue.formatMs(clip.startMs)) → \(SubtitleCue.formatMs(clip.endMs))) via PsychoFrame extractPCM"
    }

    private func rebuildMatches() {
        hasMOSSSpeakers = model.hasMOSSSpeakers(for: request.jobUID)
        let speakers = model.episodeSpeakerCentroids(for: request.jobUID)
        let sheet = activeSheet
        let results = CharacterVoiceBankMatcher.match(speakers: speakers, against: sheet)
        let byID = Dictionary(uniqueKeysWithValues: results.map { ($0.speakerID, $0) })

        rows = speakers.map { speaker in
            let result = byID[speaker.speakerID]
                ?? SpeakerVoiceMatchResult(speakerID: speaker.speakerID, classification: .unmatched)
            // Already-named speakers matching a character by canonical name/alias stay preselected cleanly.
            let directChar = sheet.character(matchingName: speaker.speakerID)

            let initialSelection: CharacterTargetOption
            let initialProfile: ProfileTargetOption
            let defaultEnroll: Bool

            switch result.classification {
            case .confident(let charID, let profID, _):
                initialSelection = .existing(charID)
                initialProfile = .existing(profID)
                defaultEnroll = speaker.embedding != nil
            case .unsure(let charID, let profID, _, _):
                initialSelection = .existing(charID)
                initialProfile = .existing(profID)
                // Hard anti-contamination default: ALWAYS unchecked on Unsure matches!
                defaultEnroll = false
            case .unmatched:
                if let directChar {
                    initialSelection = .existing(directChar.id)
                    initialProfile = directChar.voiceProfiles.first.map { .existing($0.id) } ?? .createNew
                } else {
                    initialSelection = .skip
                    initialProfile = .createNew
                }
                defaultEnroll = false
            }

            return SpeakerAssignmentRowState(
                centroid: speaker,
                matchResult: result,
                selection: initialSelection,
                newCharacterName: "",
                profileSelection: initialProfile,
                newProfileLabel: "Primary VA",
                enrollVoiceProfile: defaultEnroll
            )
        }
    }

    private func applyBindings() {
        guard let preset = activePreset else { return }
        // Link job to selected preset if it didn't have one yet.
        if let job, job.presetUID == nil {
            job.presetUID = preset.uid
            job.presetName = preset.name
        }

        let decisions: [EpisodeSpeakerBindingDecision] = rows.compactMap { row in
            guard row.hasExecutableBinding else { return nil }
            let targetCharID: UUID?
            let newCharName: String?
            switch row.selection {
            case .skip:
                return nil
            case .existing(let id):
                targetCharID = id
                newCharName = nil
            case .createNew:
                targetCharID = nil
                newCharName = row.newCharacterName.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let targetProfileID: UUID? = {
                if case .existing(let id) = row.profileSelection { return id }
                return nil
            }()
            return EpisodeSpeakerBindingDecision(
                speakerID: row.speakerID,
                targetCharacterID: targetCharID,
                newCharacterName: newCharName,
                targetProfileID: targetProfileID,
                newProfileLabel: row.newProfileLabel,
                enrollVoiceProfile: row.enrollVoiceProfile,
                isUserConfirmed: true,
                embedding: row.centroid.embedding,
                representativeClip: row.centroid.representativeClip
            )
        }

        let outcome = model.applyEpisodeSpeakerBindings(
            decisions,
            forJobUID: request.jobUID,
            presetUID: preset.uid,
            undoManager: effectiveUndoManager
        )
        model.voiceClipAudition.stop()
        if outcome.updatedCueCount == 0 && outcome.enrolledProfileCount == 0 {
            statusBanner = "No cue labels or voice profiles changed."
        } else {
            dismiss()
        }
    }
}

// MARK: - Sheet Row Models

private enum CharacterTargetOption: Hashable {
    case skip
    case existing(UUID)
    case createNew
}

private enum ProfileTargetOption: Hashable {
    case existing(UUID)
    case createNew

    var profileID: UUID? {
        if case .existing(let id) = self { return id }
        return nil
    }
}

private struct SpeakerAssignmentRowState: Identifiable {
    let centroid: EpisodeSpeakerCentroid
    let matchResult: SpeakerVoiceMatchResult
    var selection: CharacterTargetOption
    var newCharacterName: String
    var profileSelection: ProfileTargetOption
    var newProfileLabel: String
    var enrollVoiceProfile: Bool

    var id: String { centroid.speakerID }
    var speakerID: String { centroid.speakerID }

    var hasExecutableBinding: Bool {
        switch selection {
        case .skip:
            return false
        case .existing:
            return true
        case .createNew:
            return !newCharacterName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    var willEnrollVoiceProfile: Bool {
        hasExecutableBinding && enrollVoiceProfile && centroid.embedding != nil
    }

    var statsSummary: String {
        let cues = "\(centroid.segmentCount) \(centroid.segmentCount == 1 ? "cue" : "cues")"
        let seconds = max(0, centroid.totalDurationMs / 1_000)
        return seconds > 0 ? "\(cues) · \(seconds) s" : cues
    }
}
