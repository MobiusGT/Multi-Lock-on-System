import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// Unified `12-14b` Character Sheet, Relationship-Aware Honorifics table, and Confirmed WavLM Voice Bank
/// inside `Presets & Glossary` (`⌘5`). Seamlessly replaces and extends `S-059`'s Character Voice Notes
/// with zero duplicate cast storage or UI.
struct CharacterSheetSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let preset: ShowPreset

    @State private var isExpanded: Bool = true
    @State private var expandedCharacterIDs: Set<UUID> = []
    @State private var expandedStyleCharacterIDs: Set<UUID> = []
    @State private var expandedProfileCharacterIDs: Set<UUID> = []
    @State private var newCharacterName: String = ""
    @State private var newRelSpeakerID: UUID? = nil
    @State private var newRelAddresseeID: UUID? = nil
    @State private var newRelPreferredForm: String = ""
    @State private var newRelNote: String = ""

    /// 18g: a rule that was typed but not added yet, with the two characters picked for it.
    private struct NewRelationship: Equatable {
        var speakerID: UUID
        var addresseeID: UUID
        var form: String
        var note: String
    }

    private var newCharacterKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "new-character") }
    private var newRelationshipKey: PresetDrafts.Key { .init(presetUID: preset.uid, field: "new-relationship") }
    private struct CharacterColorPickerSession: Identifiable {
        let id = UUID()
        let characterID: UUID
        let isPrimary: Bool
        let request: VideoFrameColorPickerRequest
    }

    @State private var capturingCharacterID: UUID? = nil
    @State private var actionError: String? = nil
    @State private var colorPickerSession: CharacterColorPickerSession? = nil

    private var sheet: ShowCharacterSheet {
        preset.characterSheet
    }

    private var previewVideoSource: ASSStylePreviewSource? {
        model.assStylePreviewSource(for: preset.uid)
    }

    private var hasOnlineMedia: Bool {
        model.resolveAuditionTarget(forPresetUID: preset.uid) != nil
    }

    private var collapsedSummary: String {
        if sheet.isEmpty {
            return "Character Sheet & Voice Bank (Empty — add characters, voice notes & relationships)"
        }
        let charCount = sheet.characters.count
        let profileCount = sheet.confirmedVoiceProfileCount
        let relCount = sheet.relationships.count
        var parts = ["\(charCount) \(charCount == 1 ? "character" : "characters")"]
        if profileCount > 0 {
            parts.append("\(profileCount) confirmed \(profileCount == 1 ? "voice" : "voices")")
        }
        if relCount > 0 {
            parts.append("\(relCount) \(relCount == 1 ? "relationship" : "relationships")")
        }
        return "Character Sheet & Voice Bank (\(parts.joined(separator: " • ")))"
    }

    var body: some View {
        SectionCard {
            FullRowDisclosure(
                "Character Sheet & Voice Bank (\(sheet.characters.count))",
                collapsedTitle: collapsedSummary,
                help: "Manage unified character profiles, S-059 speaking styles, confirmed cross-episode voiceprints, and relationship-aware honorifics (never invalidates Stage 1–3.5 caches)",
                isExpanded: $isExpanded
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    headerToolbar
                    addCharacterRow

                    if let error = actionError ?? model.voiceClipAudition.lastError {
                        errorNoticeRow(error)
                    }

                    if sheet.characters.isEmpty {
                        Text("No characters saved yet. Add cast members here, import them or assign diarized speakers from Flagged Review / STT Compare.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: Space.sm) {
                            ForEach(sheet.characters) { entry in
                                CharacterSheetCardRow(
                                    entry: entry,
                                    draftKey: .init(presetUID: preset.uid, field: "character-\(entry.id)"),
                                    presetUID: preset.uid,
                                    hasOnlineMedia: hasOnlineMedia,
                                    isCapturingThumbnail: capturingCharacterID == entry.id,
                                    isExpanded: Binding(
                                        get: { expandedCharacterIDs.contains(entry.id) },
                                        set: { expanded in
                                            if expanded { expandedCharacterIDs.insert(entry.id) }
                                            else { expandedCharacterIDs.remove(entry.id) }
                                        }
                                    ),
                                    isStyleExpanded: Binding(
                                        get: { expandedStyleCharacterIDs.contains(entry.id) },
                                        set: { expanded in
                                            if expanded { expandedStyleCharacterIDs.insert(entry.id) }
                                            else { expandedStyleCharacterIDs.remove(entry.id) }
                                        }
                                    ),
                                    isProfilesExpanded: Binding(
                                        get: { expandedProfileCharacterIDs.contains(entry.id) },
                                        set: { expanded in
                                            if expanded { expandedProfileCharacterIDs.insert(entry.id) }
                                            else { expandedProfileCharacterIDs.remove(entry.id) }
                                        }
                                    ),
                                    onCommitEntry: { updated in
                                        commitCharacterUpdate(updated)
                                    },
                                    onCaptureThumbnail: {
                                        captureThumbnail(for: entry.id)
                                    },
                                    onClearThumbnail: {
                                        model.clearCharacterFaceThumbnail(
                                            forCharacterID: entry.id,
                                            in: preset.uid,
                                            undoManager: undoManager
                                        )
                                    },
                                    onAuditionProfile: { profile in
                                        actionError = nil
                                        model.toggleAuditionVoiceProfile(
                                            clipKey: "preset-\(preset.uid.uuidString)-\(profile.id.uuidString)",
                                            profile: profile,
                                            presetUID: preset.uid
                                        )
                                    },
                                    onDeleteProfile: { profileID in
                                        removeVoiceProfile(profileID, fromCharacterID: entry.id)
                                    },
                                    onDeleteCharacter: {
                                        removeCharacter(entry.id)
                                    },
                                    canPickColorFromVideo: previewVideoSource != nil,
                                    onPickColorFromVideo: { isPrimary in
                                        guard let source = previewVideoSource else { return }
                                        let initialMs = entry.firstAppearanceMs ?? source.frameMs(step: 0)
                                        let roleLabel = "\(entry.canonicalName) \(isPrimary ? "Primary" : "Outline")"
                                        colorPickerSession = CharacterColorPickerSession(
                                            characterID: entry.id,
                                            isPrimary: isPrimary,
                                            request: VideoFrameColorPickerRequest(
                                                title: source.jobTitle,
                                                roleLabel: roleLabel,
                                                videoURL: source.url,
                                                initialTimestampMs: initialMs,
                                                durationMs: source.durationMs
                                            )
                                        )
                                    }
                                )
                            }
                        }
                    }

                    Divider()
                    relationshipTableSection
                }
            }
        }
        .onAppear {
            syncNewRelationshipDefaults()
        }
        .onChange(of: sheet.characters.map(\.id)) { _, _ in
            syncNewRelationshipDefaults()
        }
        .sheet(item: $colorPickerSession) { session in
            VideoFrameColorPickerSheet(request: session.request) { sampled in
                applySampledCharacterColor(sampled, characterID: session.characterID, isPrimary: session.isPrimary)
            }
            .sheetCanvas()
        }
    }

    private var headerToolbar: some View {
        HStack(spacing: Space.xs) {
            Text("Unified cast notes, confirmed WavLM voiceprints & honorific relationships")
                .font(.caption)
                .foregroundStyle(.secondary)
            InfoPopoverButton(
                title: "Unified Character Sheet & Voice Bank",
                message: "Each character combines their S-059 Dialogue Polisher voice note, aliases, Japanese reading, pronouns, face frame, and one or more explicitly confirmed WavLM voice profiles.\n\nEditing characters, relationships, or voice profiles never invalidates Stage 1–3.5 caches. Confirmed voiceprints only update when you explicitly confirm a speaker binding."
            )
            Spacer(minLength: 0)
        }
    }

    private var addCharacterRow: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                TextField("New character canonical name…", text: $newCharacterName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.savePresetDraft(newCharacterKey) }
                    .accessibilityLabel("New character canonical name")
                    .help("Enter a character's canonical name (press Return to add; ⌘Z to undo)")

                Button("Add Character", systemImage: "person.badge.plus") { model.savePresetDraft(newCharacterKey) }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(newCharacterName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .fixedSize()
                .help("Add a new character card to this Show Preset (⌘Z to undo)")
            }
            .presetDraft(
                newCharacterKey, newCharacterName,
                isUnsaved: !newCharacterName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                commit: addCharacter
            )
            AnimeCastImportButton(presetUID: preset.uid)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
    }

    private var relationshipTableSection: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Text("Relationship-Aware Honorifics (\(sheet.relationships.count))")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                InfoPopoverButton(
                    title: "Relationship-Aware Honorifics",
                    message: "Specify how one character addresses another (for example, Haru → Aki: \"Aki-chan\"). Opt-in Dialogue Polisher and Stage 3.5 Translation QA receive these directed rules automatically."
                )
                Spacer(minLength: 0)
            }

            if sheet.characters.count < 2 {
                Text("Add at least two characters above to define directed address and honorific rules.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                if !sheet.relationships.isEmpty {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(sheet.relationships) { rule in
                            RelationshipRuleRow(
                                rule: rule,
                                draftKey: .init(presetUID: preset.uid, field: "relationship-\(rule.id)"),
                                characters: sheet.characters,
                                onUpdate: { updated in
                                    updateRelationship(updated)
                                },
                                onDelete: {
                                    deleteRelationship(rule.id)
                                }
                            )
                        }
                    }
                }

                addRelationshipRow
            }
        }
    }

    private var addRelationshipRow: some View {
        let speakers = sheet.characters
        let speakerBinding = Binding<UUID>(
            get: {
                if let current = newRelSpeakerID, speakers.contains(where: { $0.id == current }) {
                    return current
                }
                return speakers.first?.id ?? UUID()
            },
            set: { newID in
                newRelSpeakerID = newID
                if newRelAddresseeID == newID {
                    newRelAddresseeID = speakers.first(where: { $0.id != newID })?.id
                }
            }
        )
        let activeSpeakerID = speakerBinding.wrappedValue
        let addressees = speakers.filter { $0.id != activeSpeakerID }
        let addresseeBinding = Binding<UUID>(
            get: {
                if let current = newRelAddresseeID, addressees.contains(where: { $0.id == current }) {
                    return current
                }
                return addressees.first?.id ?? UUID()
            },
            set: { newRelAddresseeID = $0 }
        )

        return HStack(spacing: Space.sm) {
            AdaptiveOptionPicker(
                "Speaker",
                options: speakers.map(\.id),
                selection: speakerBinding,
                help: "Character speaking the line"
            ) { id in
                speakers.first(where: { $0.id == id })?.canonicalName ?? "Character"
            }
            .labelsHidden()
            .frame(width: 128)

            Image(systemName: "arrow.right")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)

            AdaptiveOptionPicker(
                "Addressing",
                options: addressees.map(\.id),
                selection: addresseeBinding,
                help: "Character being addressed"
            ) { id in
                addressees.first(where: { $0.id == id })?.canonicalName ?? "Character"
            }
            .labelsHidden()
            .frame(width: 128)

            TextField("Preferred form (e.g. Aki-chan)", text: $newRelPreferredForm)
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.savePresetDraft(newRelationshipKey) }
                .accessibilityLabel("Preferred address form")
                .help("Preferred name or honorific form used when addressing this character")

            TextField("Note (optional)", text: $newRelNote)
                .textFieldStyle(.roundedBorder)
                .onSubmit { model.savePresetDraft(newRelationshipKey) }
                .accessibilityLabel("Relationship honorific note")
                .help("Optional context such as childhood friend, superior, or younger sibling")

            Button("Add Rule") { model.savePresetDraft(newRelationshipKey) }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(newRelPreferredForm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || addressees.isEmpty)
            .help("Add relationship-aware honorific rule (⌘Z to undo)")
        }
        .presetDraft(
            newRelationshipKey,
            NewRelationship(
                speakerID: activeSpeakerID, addresseeID: addresseeBinding.wrappedValue,
                form: newRelPreferredForm, note: newRelNote
            ),
            isUnsaved: !newRelPreferredForm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !addressees.isEmpty,
            commit: addRelationship
        )
    }

    private func errorNoticeRow(_ message: String) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(StatusTone.error.foreground)
                .accessibilityHidden(true)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
            Button("Dismiss") {
                actionError = nil
                model.voiceClipAudition.lastError = nil
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(StatusTone.error.fill, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    // MARK: - Actions (⌘Z Undoable, Zero Stage-Cache Churn)

    private func addCharacter(_ typed: String) {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = sheet
        if let existing = updated.character(matchingName: trimmed) {
            expandedCharacterIDs.insert(existing.id)
            newCharacterName = ""
            return
        }
        let created = CharacterSheetEntry(canonicalName: trimmed)
        updated.characters.append(created)
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: "Add Character",
            undoManager: undoManager
        )
        expandedCharacterIDs.insert(created.id)
        newCharacterName = ""
        syncNewRelationshipDefaults()
    }

    private func commitCharacterUpdate(_ entry: CharacterSheetEntry) {
        var updated = sheet
        guard let idx = updated.characters.firstIndex(where: { $0.id == entry.id }) else { return }
        guard updated.characters[idx] != entry else { return }
        updated.characters[idx] = entry
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: "Edit Character",
            undoManager: undoManager
        )
    }

    private func applySampledCharacterColor(
        _ sampled: SampledSubtitleColor,
        characterID: UUID,
        isPrimary: Bool
    ) {
        var updated = sheet
        guard let idx = updated.characters.firstIndex(where: { $0.id == characterID }) else { return }
        var style = updated.characters[idx].dialogueStyleOverride ?? CharacterDialogueStyleOverride()
        if isPrimary {
            style.primaryColorHex = sampled.srgbHex
        } else {
            style.outlineColorHex = sampled.srgbHex
        }
        updated.characters[idx].dialogueStyleOverride = style.isEmpty ? nil : style
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: isPrimary ? "Sample Speaker Primary Color" : "Sample Speaker Outline Color",
            undoManager: undoManager
        )
    }

    private func removeCharacter(_ id: UUID) {
        var updated = sheet
        let deleted = updated.character(byID: id)
        updated.removeCharacter(id: id)
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: "Delete Character",
            undoManager: undoManager
        )
        if let filename = deleted?.faceThumbnailFilename {
            CharacterThumbnailStorage.deleteThumbnail(
                filename: filename,
                rootDirectory: model.presetAssetsRootDirectory,
                presetUID: preset.uid
            )
        }
        expandedCharacterIDs.remove(id)
        expandedStyleCharacterIDs.remove(id)
        expandedProfileCharacterIDs.remove(id)
    }

    private func removeVoiceProfile(_ profileID: UUID, fromCharacterID characterID: UUID) {
        var updated = sheet
        guard let idx = updated.characters.firstIndex(where: { $0.id == characterID }) else { return }
        updated.characters[idx].voiceProfiles.removeAll { $0.id == profileID }
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: "Delete Voice Profile",
            undoManager: undoManager
        )
    }

    private func captureThumbnail(for characterID: UUID) {
        guard capturingCharacterID == nil else { return }
        actionError = nil
        capturingCharacterID = characterID
        Task {
            defer { capturingCharacterID = nil }
            if let error = await model.captureCharacterFaceThumbnail(
                forCharacterID: characterID,
                in: preset.uid,
                undoManager: undoManager
            ) {
                actionError = error
            }
        }
    }

    private func addRelationship(_ typed: NewRelationship) {
        let (speakerID, addresseeID) = (typed.speakerID, typed.addresseeID)
        let form = typed.form.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !form.isEmpty, speakerID != addresseeID else { return }
        var updated = sheet
        let rule = CharacterRelationshipRule(
            speakerCharacterID: speakerID,
            addresseeCharacterID: addresseeID,
            preferredAddressForm: form,
            honorificNote: typed.note
        )
        if let existingIdx = updated.relationships.firstIndex(where: {
            $0.speakerCharacterID == speakerID && $0.addresseeCharacterID == addresseeID
        }) {
            updated.relationships[existingIdx].preferredAddressForm = rule.preferredAddressForm
            updated.relationships[existingIdx].honorificNote = rule.honorificNote
        } else {
            updated.relationships.append(rule)
        }
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: "Add Relationship Rule",
            undoManager: undoManager
        )
        newRelPreferredForm = ""
        newRelNote = ""
    }

    private func updateRelationship(_ rule: CharacterRelationshipRule) {
        var updated = sheet
        guard let idx = updated.relationships.firstIndex(where: { $0.id == rule.id }) else { return }
        guard updated.relationships[idx] != rule else { return }
        updated.relationships[idx] = rule
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: "Edit Relationship Rule",
            undoManager: undoManager
        )
    }

    private func deleteRelationship(_ id: UUID) {
        var updated = sheet
        updated.relationships.removeAll { $0.id == id }
        model.updatePresetCharacterSheet(
            updated,
            for: preset.uid,
            actionName: "Delete Relationship Rule",
            undoManager: undoManager
        )
    }

    private func syncNewRelationshipDefaults() {
        let ids = sheet.characters.map(\.id)
        guard ids.count >= 2 else {
            newRelSpeakerID = nil
            newRelAddresseeID = nil
            return
        }
        if newRelSpeakerID == nil || !ids.contains(newRelSpeakerID!) {
            newRelSpeakerID = ids[0]
        }
        if newRelAddresseeID == nil || newRelAddresseeID == newRelSpeakerID || !ids.contains(newRelAddresseeID!) {
            newRelAddresseeID = ids.first(where: { $0 != newRelSpeakerID })
        }
    }
}

// MARK: - Character Card Row

private struct CharacterSheetCardRow: View {
    @Environment(AppModel.self) private var model

    let entry: CharacterSheetEntry
    let draftKey: PresetDrafts.Key
    let presetUID: UUID
    let hasOnlineMedia: Bool
    let isCapturingThumbnail: Bool
    @Binding var isExpanded: Bool
    @Binding var isStyleExpanded: Bool
    @Binding var isProfilesExpanded: Bool
    let onCommitEntry: (CharacterSheetEntry) -> Void
    let onCaptureThumbnail: () -> Void
    let onClearThumbnail: () -> Void
    let onAuditionProfile: (CharacterVoiceProfile) -> Void
    let onDeleteProfile: (UUID) -> Void
    let onDeleteCharacter: () -> Void
    let canPickColorFromVideo: Bool
    let onPickColorFromVideo: (Bool) -> Void

    @State private var draft = Draft()
    @FocusState private var isFieldFocused: Bool

    /// `nil` for a field that shows what is stored, so that a change of the entry keeps what was typed elsewhere.
    private struct Draft: Equatable {
        var name: String?
        var aliases: String?
        var japaneseName: String?
        var japaneseReading: String?
        var honorific: String?
        var pronoun: String?
        var voiceNote: String?
        var styleFont: String?
    }

    private var thumbnailImage: NSImage? {
        guard let filename = entry.faceThumbnailFilename,
              let data = model.characterThumbnailData(filename: filename, presetUID: presetUID)
        else { return nil }
        return NSImage(data: data)
    }

    private var collapsedHeaderTitle: String {
        var parts = [entry.canonicalName]
        if let jp = entry.japaneseName { parts.append(jp) }
        let confirmed = entry.confirmedVoiceProfiles.count
        if confirmed > 0 {
            parts.append("\(confirmed) confirmed \(confirmed == 1 ? "voice" : "voices")")
        }
        if entry.dialogueStyleOverride != nil {
            parts.append("Custom ASS style")
        }
        if !entry.speechRegisterAndMannerisms.isEmpty {
            let preview = String(entry.speechRegisterAndMannerisms.prefix(48))
            parts.append(preview + (entry.speechRegisterAndMannerisms.count > 48 ? "…" : ""))
        }
        return parts.joined(separator: " • ")
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        VStack(alignment: .leading, spacing: Space.sm) {
            FullRowDisclosure(
                entry.canonicalName,
                collapsedTitle: collapsedHeaderTitle,
                help: "Expand or collapse \(entry.canonicalName)'s Character Sheet and confirmed voice profiles",
                isExpanded: $isExpanded
            ) {
                VStack(alignment: .leading, spacing: Space.md) {
                    faceAndActionsRow
                    identityFieldsGrid
                    speakerStyleSection
                    voiceProfilesSection
                }
                .padding(.top, Space.xs)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .onChange(of: isFieldFocused) { _, focused in
            if !focused { model.savePresetDraft(draftKey) }
        }
        .presetDraft(draftKey, buildUpdatedEntry(), isUnsaved: draft != Draft(), commit: store)
        .task(id: isStyleExpanded) {
            guard isStyleExpanded else { return }
            FontFamilyCatalog.shared.loadIfNeeded()
        }
    }

    private var faceAndActionsRow: some View {
        HStack(alignment: .center, spacing: Space.md) {
            ZStack {
                let thumbShape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                if let image = thumbnailImage {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 48, height: 48)
                        .clipShape(thumbShape)
                } else {
                    thumbShape
                        .fill(Surface.card)
                        .frame(width: 48, height: 48)
                        .overlay {
                            Image(systemName: "person.crop.square")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Surface.hairline, lineWidth: 1)
            )
            .accessibilityLabel("\(entry.canonicalName) face thumbnail")

            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Button {
                        onCaptureThumbnail()
                    } label: {
                        if isCapturingThumbnail {
                            HStack(spacing: Space.xs) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Capturing…")
                            }
                        } else {
                            Label("Capture Face Frame", systemImage: "camera")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!hasOnlineMedia || isCapturingThumbnail)
                    .help(
                        hasOnlineMedia
                            ? "Capture a face thumbnail from the active episode video (stored safely under presets/characters/)"
                            : "Keep an episode video online for this show preset to capture a face frame"
                    )

                    if entry.faceThumbnailFilename != nil {
                        Button("Clear") {
                            onClearThumbnail()
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.small)
                        .help("Remove this character's face thumbnail (⌘Z to undo)")
                    }
                }

                if let firstEp = entry.firstAppearanceEpisode {
                    let timeSuffix = entry.firstAppearanceMs.map { " · \(SubtitleCue.formatMs($0))" } ?? ""
                    StatusBadge(
                        title: "First seen: \(firstEp)\(timeSuffix)",
                        symbol: "film",
                        tone: .neutral
                    )
                }
            }

            Spacer(minLength: Space.sm)

            Button(role: .destructive, action: onDeleteCharacter) {
                Label("Remove", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Delete \(entry.canonicalName)")
            .help("Remove \(entry.canonicalName) and any linked relationship rules (⌘Z to undo)")
        }
    }

    private var identityFieldsGrid: some View {
        Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
            GridRow {
                Text("Canonical Name")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Canonical name", text: $draft.name.editing(entry.canonicalName))
                    .textFieldStyle(.roundedBorder)
                    .focused($isFieldFocused)
                    .onSubmit { model.savePresetDraft(draftKey) }
                    .accessibilityLabel("Canonical character name")
                    .help("Canonical English spelling written into ASS Name (Actor) column")
            }

            GridRow {
                Text("Aliases")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("Nicknames or alternate spellings (comma-separated)", text: $draft.aliases.editing(entry.aliases.joined(separator: ", ")))
                    .textFieldStyle(.roundedBorder)
                    .focused($isFieldFocused)
                    .onSubmit { model.savePresetDraft(draftKey) }
                    .accessibilityLabel("Character aliases")
                    .help("Comma-separated nicknames or alternate spellings")
            }

            GridRow {
                Text("Japanese")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: Space.sm) {
                    TextField("JP Name (e.g. 三笠)", text: $draft.japaneseName.editing(entry.japaneseName ?? ""))
                        .textFieldStyle(.roundedBorder)
                        .focused($isFieldFocused)
                        .onSubmit { model.savePresetDraft(draftKey) }
                        .accessibilityLabel("Japanese character name")
                    TextField("Reading (e.g. Mikasa)", text: $draft.japaneseReading.editing(entry.japaneseReading ?? ""))
                        .textFieldStyle(.roundedBorder)
                        .focused($isFieldFocused)
                        .onSubmit { model.savePresetDraft(draftKey) }
                        .accessibilityLabel("Japanese reading")
                }
            }

            GridRow {
                Text("Pronoun & Honorifics")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: Space.sm) {
                    TextField("1st-person (e.g. ore / watashi)", text: $draft.pronoun.editing(entry.firstPersonPronoun ?? ""))
                        .textFieldStyle(.roundedBorder)
                        .focused($isFieldFocused)
                        .onSubmit { model.savePresetDraft(draftKey) }
                        .accessibilityLabel("First-person pronoun")
                    TextField("Honorific preference (e.g. -san / formal)", text: $draft.honorific.editing(entry.honorificPreference ?? ""))
                        .textFieldStyle(.roundedBorder)
                        .focused($isFieldFocused)
                        .onSubmit { model.savePresetDraft(draftKey) }
                        .accessibilityLabel("Honorific preference")
                }
            }

            GridRow {
                Text("Voice & Mannerisms")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField(
                    "Speaking register, tone, and S-059 Dialogue Polisher voice note…",
                    text: $draft.voiceNote.editing(entry.speechRegisterAndMannerisms),
                    axis: .vertical
                )
                .lineLimit(2...4)
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit { model.savePresetDraft(draftKey) }
                .accessibilityLabel("Speech register and mannerisms")
                .help("Used by S-059 Dialogue Polisher and opt-in Stage 3.5 Translation QA")
            }

            GridRow {
                Spacer()
                    .frame(width: 1, height: 1)
                HStack(spacing: Space.sm) {
                    Spacer(minLength: 0)
                    Button("Save Character Details") { model.savePresetDraft(draftKey) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(draft == Draft())
                    .help("Commit edits to this character card (⌘Z to undo)")
                }
            }
        }
    }

    private var speakerStyleSummary: String {
        guard let style = entry.dialogueStyleOverride, !style.isEmpty else {
            return "Speaker Dialogue Style (Inherit Show Default)"
        }
        var parts: [String] = []
        if let primary = style.primaryColorHex { parts.append("Fill \(primary)") }
        if let outline = style.outlineColorHex { parts.append("Outline \(outline)") }
        if let font = style.fontName { parts.append(font) }
        if let bold = style.isBold { parts.append(bold ? "Bold" : "Regular") }
        if let italic = style.isItalic { parts.append(italic ? "Italic" : "Roman") }
        return "Speaker Dialogue Style (\(parts.joined(separator: " · ")))"
    }

    private var speakerStyleSection: some View {
        let current = entry.dialogueStyleOverride
        let hasOverride = current != nil && current?.isEmpty == false
        let styleName = CharacterDialogueStyleOverride.sanitizedASSStyleName(forCharacterName: entry.canonicalName)

        return FullRowDisclosure(
            "Speaker Dialogue Style",
            collapsedTitle: speakerStyleSummary,
            help: "Assign optional ASS dialogue color, font, bold, or italic overrides for \(entry.canonicalName) (⌘Z undoable; never invalidates Stage 1–3.5 caches)",
            isExpanded: $isStyleExpanded
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.xs) {
                    Text("Overrides the show’s Default dialogue style for lines attributed to \(entry.canonicalName). Signs, Top, and Karaoke styles stay untouched.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    InfoPopoverButton(
                        title: "Speaker-Aware ASS Dialogue Style",
                        message: "When any override is configured, ASS export writes a dedicated \(styleName) entry in [V4+ Styles] only when \(entry.canonicalName) appears in exported dialogue.\n\nUpdates MasteringFingerprint (marking older Verified Masters Outdated) without ever invalidating Stage 1–3.5 extraction caches."
                    )
                    Spacer(minLength: 0)
                }

                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                    GridRow {
                        Text("Primary Color")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Space.sm) {
                            Toggle(
                                "Custom",
                                isOn: Binding(
                                    get: { current?.primaryColorHex != nil },
                                    set: { enabled in
                                        updateDialogueStyleOverride { style in
                                            style.primaryColorHex = enabled
                                                ? (style.primaryColorHex ?? CharacterDialogueStyleOverride.hexString(from: .solidWhite))
                                                : nil
                                        }
                                    }
                                )
                            )
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .accessibilityLabel("\(entry.canonicalName) custom primary color")

                            if let hex = current?.primaryColorHex,
                               let assColor = CharacterDialogueStyleOverride.parseColor(hex)
                            {
                                ColorPicker(
                                    "Primary",
                                    selection: Binding(
                                        get: { assColor.cgColor },
                                        set: { newCGColor in
                                            let nextHex = CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: newCGColor))
                                            updateDialogueStyleOverride { $0.primaryColorHex = nextHex }
                                        }
                                    ),
                                    supportsOpacity: false
                                )
                                .labelsHidden()
                                .accessibilityLabel("\(entry.canonicalName) primary fill color")
                                .help("Dialogue text fill color for \(entry.canonicalName) (\(hex))")

                                Text(hex)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Inherit Default")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            PickFromVideoFrameButton(
                                roleLabel: "\(entry.canonicalName) Primary",
                                isDisabled: !canPickColorFromVideo,
                                disabledReason: "Keep an episode video online for this Show Preset to sample speaker colors from a video frame"
                            ) {
                                onPickColorFromVideo(true)
                            }
                            Spacer(minLength: 0)
                        }
                    }

                    GridRow {
                        Text("Outline Color")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Space.sm) {
                            Toggle(
                                "Custom",
                                isOn: Binding(
                                    get: { current?.outlineColorHex != nil },
                                    set: { enabled in
                                        updateDialogueStyleOverride { style in
                                            style.outlineColorHex = enabled
                                                ? (style.outlineColorHex ?? CharacterDialogueStyleOverride.hexString(from: .solidBlack))
                                                : nil
                                        }
                                    }
                                )
                            )
                            .toggleStyle(.checkbox)
                            .controlSize(.small)
                            .accessibilityLabel("\(entry.canonicalName) custom outline color")

                            if let hex = current?.outlineColorHex,
                               let assColor = CharacterDialogueStyleOverride.parseColor(hex)
                            {
                                ColorPicker(
                                    "Outline",
                                    selection: Binding(
                                        get: { assColor.cgColor },
                                        set: { newCGColor in
                                            let nextHex = CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: newCGColor))
                                            updateDialogueStyleOverride { $0.outlineColorHex = nextHex }
                                        }
                                    ),
                                    supportsOpacity: false
                                )
                                .labelsHidden()
                                .accessibilityLabel("\(entry.canonicalName) outline border color")
                                .help("Dialogue outline border color for \(entry.canonicalName) (\(hex))")

                                Text(hex)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text("Inherit Default")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            PickFromVideoFrameButton(
                                roleLabel: "\(entry.canonicalName) Outline",
                                isDisabled: !canPickColorFromVideo,
                                disabledReason: "Keep an episode video online for this Show Preset to sample speaker outline colors from a video frame"
                            ) {
                                onPickColorFromVideo(false)
                            }
                            Spacer(minLength: 0)
                        }
                    }

                    GridRow {
                        Text("Font Override")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Space.sm) {
                            TextField("Inherit show default font", text: $draft.styleFont.editing(entry.dialogueStyleOverride?.fontName ?? ""))
                                .textFieldStyle(.roundedBorder)
                                .focused($isFieldFocused)
                                .onSubmit { model.savePresetDraft(draftKey) }
                                .accessibilityLabel("\(entry.canonicalName) dialogue font override")
                                .help("Optional ASS font family override for \(entry.canonicalName). Press Return to apply (⌘Z to undo).")

                            InstalledFontMenu(families: FontFamilyCatalog.shared.families) { family in
                                updateDialogueStyleOverride { $0.fontName = CharacterDialogueStyleOverride.sanitizedFontName(family) }
                            }
                            .equatable()
                        }
                    }

                    GridRow {
                        Text("Weight & Style")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: Space.md) {
                            AdaptiveOptionPicker(
                                "Bold",
                                options: SpeakerStyleTriState.allCases,
                                selection: Binding(
                                    get: { SpeakerStyleTriState(current?.isBold) },
                                    set: { choice in
                                        updateDialogueStyleOverride { $0.isBold = choice.boolValue }
                                    }
                                ),
                                help: "Inherit show Default bold weight, force Bold On, or force Bold Off"
                            ) { $0.label(for: "Bold") }
                            .controlSize(.small)
                            .accessibilityLabel("\(entry.canonicalName) bold override")

                            AdaptiveOptionPicker(
                                "Italic",
                                options: SpeakerStyleTriState.allCases,
                                selection: Binding(
                                    get: { SpeakerStyleTriState(current?.isItalic) },
                                    set: { choice in
                                        updateDialogueStyleOverride { $0.isItalic = choice.boolValue }
                                    }
                                ),
                                help: "Inherit show Default italic style, force Italic On, or force Italic Off"
                            ) { $0.label(for: "Italic") }
                            .controlSize(.small)
                            .accessibilityLabel("\(entry.canonicalName) italic override")

                            Spacer(minLength: 0)
                        }
                    }
                }

                HStack(spacing: Space.sm) {
                    Text("ASS Style: \(styleName)")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.xs)
                    Button("Clear Override") {
                        var updated = buildUpdatedEntry()
                        updated.dialogueStyleOverride = nil
                        store(updated)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!hasOverride)
                    .help("Remove all speaker-specific ASS style overrides for \(entry.canonicalName) (⌘Z to undo)")
                    .accessibilityLabel("Clear Speaker Dialogue Style Override for \(entry.canonicalName)")
                }
            }
        }
    }

    private func updateDialogueStyleOverride(_ mutate: (inout CharacterDialogueStyleOverride) -> Void) {
        var updated = buildUpdatedEntry()
        var next = updated.dialogueStyleOverride ?? CharacterDialogueStyleOverride()
        mutate(&next)
        updated.dialogueStyleOverride = next.isEmpty ? nil : next
        store(updated)
    }

    private var voiceProfilesSection: some View {
        let count = entry.voiceProfiles.count
        return FullRowDisclosure(
            "Confirmed Voice Profiles (\(count))",
            collapsedTitle: count == 0
                ? "Confirmed Voice Profiles (None — enroll via Speakers in Flagged Review or STT Compare)"
                : "Confirmed Voice Profiles (\(count) saved)",
            help: "Inspect, audition, or remove confirmed WavLM voice profiles enrolled for \(entry.canonicalName)",
            isExpanded: $isProfilesExpanded
        ) {
            if entry.voiceProfiles.isEmpty {
                Text("No voice profiles enrolled yet. Use the Speakers button in Flagged Review or STT Compare to confirm and enroll this character’s voice.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(entry.voiceProfiles) { profile in
                        let clipKey = "preset-\(presetUID.uuidString)-\(profile.id.uuidString)"
                        let isThisActive = model.voiceClipAudition.activeClipKey == clipKey
                        let isThisLoading = isThisActive && model.voiceClipAudition.isLoading
                        let isThisPlaying = isThisActive && model.voiceClipAudition.isPlaying
                        let canAudition = profile.representativeClip != nil && hasOnlineMedia

                        HStack(spacing: Space.sm) {
                            StatusBadge(
                                title: profile.label,
                                symbol: profile.isUserConfirmed ? "waveform.badge.checkmark" : "waveform",
                                tone: profile.isUserConfirmed ? .ready : .warning
                            )

                            Text("\(profile.enrolledSampleCount) \(profile.enrolledSampleCount == 1 ? "sample" : "samples")")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()

                            if let ep = profile.sampleEpisodeTitle {
                                let spanText: String = {
                                    if let clip = profile.representativeClip {
                                        return " · \(SubtitleCue.formatMs(clip.startMs))"
                                    }
                                    return ""
                                }()
                                Text("\(ep)\(spanText)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }

                            Spacer(minLength: Space.sm)

                            Button {
                                onAuditionProfile(profile)
                            } label: {
                                if isThisLoading {
                                    HStack(spacing: Space.xs) {
                                        ProgressView().controlSize(.small)
                                        Text("Loading…")
                                    }
                                } else {
                                    Label(isThisPlaying ? "Stop" : "Audition Clip", systemImage: isThisPlaying ? "stop.fill" : "play.fill")
                                }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(!canAudition)
                            .help(
                                canAudition
                                    ? "Audition this voice profile’s representative clip via PsychoFrame extractPCM"
                                    : (profile.representativeClip == nil
                                        ? "No sample clip timestamps stored for this profile"
                                        : "Source episode media is offline")
                            )

                            Button(role: .destructive) {
                                onDeleteProfile(profile.id)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Delete \(profile.label) voice profile")
                            .help("Remove this voice profile from \(entry.canonicalName) (⌘Z to undo)")
                        }
                    }
                }
            }
        }
    }

    /// The entry with everything typed so far. A blank name keeps the old one.
    private func buildUpdatedEntry() -> CharacterSheetEntry {
        let cleanName = (draft.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let aliases = draft.aliases?
            .split(separator: ",")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
        var style = entry.dialogueStyleOverride ?? CharacterDialogueStyleOverride()
        if let font = draft.styleFont { style.fontName = CharacterDialogueStyleOverride.sanitizedFontName(font) }
        return CharacterSheetEntry(
            id: entry.id,
            canonicalName: cleanName.isEmpty ? entry.canonicalName : cleanName,
            aliases: aliases ?? entry.aliases,
            japaneseName: draft.japaneseName ?? entry.japaneseName,
            japaneseReading: draft.japaneseReading ?? entry.japaneseReading,
            faceThumbnailFilename: entry.faceThumbnailFilename,
            honorificPreference: draft.honorific ?? entry.honorificPreference,
            firstPersonPronoun: draft.pronoun ?? entry.firstPersonPronoun,
            speechRegisterAndMannerisms: draft.voiceNote ?? entry.speechRegisterAndMannerisms,
            firstAppearanceEpisode: entry.firstAppearanceEpisode,
            firstAppearanceMs: entry.firstAppearanceMs,
            voiceProfiles: entry.voiceProfiles,
            dialogueStyleOverride: style.isEmpty ? nil : style
        )
    }

    private func store(_ updated: CharacterSheetEntry) {
        onCommitEntry(updated)
        draft = Draft()
    }
}

// MARK: - Relationship Row

private struct RelationshipRuleRow: View {
    @Environment(AppModel.self) private var model

    let rule: CharacterRelationshipRule
    let draftKey: PresetDrafts.Key
    let characters: [CharacterSheetEntry]
    let onUpdate: (CharacterRelationshipRule) -> Void
    let onDelete: () -> Void

    @State private var formDraft: String?
    @State private var noteDraft: String?
    @FocusState private var isFieldFocused: Bool

    /// The rule as typed. A blank form keeps the old one.
    private var edited: CharacterRelationshipRule {
        let form = (formDraft ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return CharacterRelationshipRule(
            id: rule.id,
            speakerCharacterID: rule.speakerCharacterID,
            addresseeCharacterID: rule.addresseeCharacterID,
            preferredAddressForm: form.isEmpty ? rule.preferredAddressForm : form,
            honorificNote: noteDraft ?? rule.honorificNote
        )
    }

    private var speakerName: String {
        characters.first(where: { $0.id == rule.speakerCharacterID })?.canonicalName ?? "Unknown"
    }

    private var addresseeName: String {
        characters.first(where: { $0.id == rule.addresseeCharacterID })?.canonicalName ?? "Unknown"
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            StatusBadge(title: speakerName, symbol: "person.fill", tone: .info)
            Image(systemName: "arrow.right")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            StatusBadge(title: addresseeName, symbol: "person", tone: .neutral)

            TextField("Preferred form", text: $formDraft.editing(rule.preferredAddressForm))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit { model.savePresetDraft(draftKey) }
                .frame(width: 144)
                .accessibilityLabel("Preferred form when \(speakerName) addresses \(addresseeName)")

            TextField("Note (optional)", text: $noteDraft.editing(rule.honorificNote ?? ""))
                .textFieldStyle(.roundedBorder)
                .focused($isFieldFocused)
                .onSubmit { model.savePresetDraft(draftKey) }
                .accessibilityLabel("Honorific note for \(speakerName) addressing \(addresseeName)")

            if formDraft != nil || noteDraft != nil {
                Button("Save") { model.savePresetDraft(draftKey) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Save updated address form (⌘Z to undo)")
            }

            Button(role: .destructive, action: onDelete) {
                Image(systemName: "trash")
                    .font(.caption)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Delete relationship rule \(speakerName) to \(addresseeName)")
            .help("Remove this relationship rule (⌘Z to undo)")
        }
        .onChange(of: isFieldFocused) { _, focused in
            if !focused { model.savePresetDraft(draftKey) }
        }
        .presetDraft(draftKey, edited, isUnsaved: formDraft != nil || noteDraft != nil) { typed in
            onUpdate(typed)
            formDraft = nil
            noteDraft = nil
        }
    }
}

private enum SpeakerStyleTriState: String, CaseIterable, Hashable {
    case inherit
    case on
    case off

    init(_ value: Bool?) {
        switch value {
        case nil: self = .inherit
        case true?: self = .on
        case false?: self = .off
        }
    }

    var boolValue: Bool? {
        switch self {
        case .inherit: nil
        case .on: true
        case .off: false
        }
    }

    func label(for trait: String) -> String {
        switch self {
        case .inherit: "Inherit"
        case .on: "\(trait) On"
        case .off: "\(trait) Off"
        }
    }
}
