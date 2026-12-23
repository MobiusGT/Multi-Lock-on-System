import AppKit
import CoreData
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

/// Tags, corrections and moves on several lines, with the real store on disk, so a reload is a real reload.
@Suite("18d STT Compare: spelling, song tags and several lines", .serialized)
@MainActor
final class STTCompareEditingTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-18d-stt-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let storeURL: URL
    private let model: AppModel
    private let job: ExtractionJob
    private let undo = UndoManager()
    /// Knows every word but these.
    private let dictionary = SpellingDictionary(
        unknown: { words, _ in words.filter(["Ychko", "Yohko", "Yohka", "recieve"].contains) },
        guesses: { word, _ in word == "recieve" ? ["receive", "relieve"] : [] },
        languages: { ["en"] }
    )

    init() throws {
        // A menu sends its actions through the app.
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        storeURL = root.appending(path: "test.store")
        let container = try Self.container(at: storeURL)
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
        job = ExtractionJob(title: "Episode", sourcePath: "/tmp/offline-episode.mkv", status: .completed)
        container.mainContext.insert(job)
        try container.mainContext.save()
        model.sidebar = .sttCompare
        model.selectedJobUID = job.uid
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private static func container(at url: URL) throws -> ModelContainer {
        try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(url: url))
    }

    private var cues: [SubtitleCue] { model.fetchCues(for: job.uid) }
    private var states: [CueEditState] { cues.map(CueEditState.init) }
    private var texts: [String] { cues.map(\.editedText) }
    private var times: [UUID: [Int]] { Dictionary(uniqueKeysWithValues: cues.map { ($0.uid, [$0.startMs, $0.endMs]) }) }

    /// One line per second, and the list as the page shows it.
    @discardableResult
    private func add(_ texts: [String]) throws -> [SubtitleCue] {
        for text in texts {
            let index = cues.count + 1
            model.container.mainContext.insert(SubtitleCue(
                jobUID: job.uid, index: index, startMs: index * 1_000, endMs: index * 1_000 + 900, engineAText: text, engineBText: "", editedText: text
            ))
            try model.container.mainContext.save()
        }
        rows()
        return cues
    }

    @discardableResult
    private func rows(_ cues: [SubtitleCue]? = nil) -> [UUID] {
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(cues ?? self.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        model.sttCompareRows = index.visible.map(\.uid)
        return model.sttCompareRows
    }

    /// The same episode, read again from the file.
    private func reloaded() throws -> [SubtitleCue] {
        try ModelContext(Self.container(at: storeURL)).fetch(FetchDescriptor(sortBy: [SortDescriptor(\SubtitleCue.index)]))
    }

    private func pick(_ lines: [Int], in uids: [UUID]) {
        model.clickCue(uids[lines[0]], in: uids, modifiers: [])
        for line in lines.dropFirst() { model.clickCue(uids[line], in: uids, modifiers: .command) }
    }

    /// Runs one action the way a button does. One ⌘Z must take it back and ⇧⌘Z must repeat it.
    private func checkUndo(_ name: String, _ action: () -> Void) {
        let before = states
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
        let after = states
        #expect(after != before && undo.undoActionName == name)
        undo.undo()
        #expect(states == before && !undo.canUndo, "One undo restores everything")
        undo.redo()
        #expect(states == after)
        undo.removeAllActions()
    }

    @discardableResult
    private func addPreset(_ terms: [String] = ["Yohko"]) throws -> ShowPreset {
        let preset = ShowPreset(name: "Show", glossaryEntries: terms.map { ShowGlossaryEntry(term: $0) })
        model.container.mainContext.insert(preset)
        job.presetUID = preset.uid
        try model.container.mainContext.save()
        return preset
    }

    private func index() async -> SpellcheckIndex {
        let index = SpellcheckIndex(dictionary: dictionary)
        await index.refresh(cues, model: model)
        return index
    }

    private func words(_ index: SpellcheckIndex, _ cue: SubtitleCue) -> [String] {
        index.squiggles(of: cue).map { (cue.editedText as NSString).substring(with: $0.range) }
    }

    /// The menu of the first underlined part of a line, as the text box opens it.
    private func menu(_ cue: SubtitleCue, _ index: SpellcheckIndex, isSpelling: Bool = true) throws -> NSMenu {
        let squiggle = try #require(index.squiggles(of: cue).first { $0.isSpelling == isSpelling }), text = cue.editedText
        let menu = SquiggleMenu(cue: cue, spelling: index, model: model, undoManager: undo, text: text) { [model, undo] in
            model.correctLine($0, uid: cue.uid, name: $1, undoManager: undo)
        }
        return try #require(menu.menu(for: squiggle))
    }

    private func titles(_ menu: NSMenu) -> [String] { menu.items.filter { !$0.isSeparatorItem }.map(\.title) }

    private func choose(_ title: String, in menu: NSMenu) throws {
        menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == title }))
    }

    // MARK: - Spelling

    @Test("English subtitles are checked as English when the show is spoken in another language", arguments: ["spa", "kor", "jpn"])
    func checksWrittenLanguage(spoken: String) async throws {
        try addPreset().sourceLanguage = spoken
        let lines = try add(["Akari, wait! The storeroom is locked.", "Did you recieve the key?", "It can't be helped, so we leave at dawn."])
        let index = SpellcheckIndex(dictionary: SpellingDictionary(
            unknown: { words, language in language == "en" ? words.filter { $0 == "recieve" } : words },
            guesses: { _, language in [language] }, languages: { ["en", "es", "ko"] }
        ))
        await index.refresh(cues, model: model)
        #expect(lines.map { words(index, $0) } == [[], ["recieve"], []])
        #expect(index.suggestions(for: "recieve", in: job.uid).map(\.text) == ["en"])
    }

    @Test("The menu of a misspelled name offers the Glossary first, corrects one word in one step and repeats in every line")
    func correctsSpelling() async throws {
        try addPreset()
        let lines = try add(["Ychko, wait!", "Where is Ychko's lamp?", "Ychko and Ychko", "Yohko's here."])
        let index = await index()
        #expect(lines.map { words(index, $0) } == [["Ychko"], ["Ychko"], ["Ychko", "Ychko"], []], "Yohko is in the Glossary")

        let menu = try menu(lines[0], index)
        #expect(titles(menu) == ["Yohko (Glossary)", "Replace All “Ychko” (3 lines)", "Add “Ychko” to Glossary"])
        checkUndo("Correct Spelling") { try? choose("Yohko (Glossary)", in: menu) }
        #expect(texts == ["Yohko, wait!", "Where is Ychko's lamp?", "Ychko and Ychko", "Yohko's here."])

        let again = try self.menu(lines[1], index), all = try #require(again.items.first { $0.title.hasPrefix("Replace All") })
        #expect(all.title == "Replace All “Ychko” (2 lines)" && all.submenu.map(titles) == ["Yohko (Glossary)"])
        checkUndo("Replace All “Ychko”") { all.submenu.map { try? choose("Yohko (Glossary)", in: $0) } }
        #expect(texts == ["Yohko, wait!", "Where is Yohko's lamp?", "Yohko and Yohko", "Yohko's here."])
    }

    @Test("Replace All is offered only for a word that occurs more than once, and macOS suggests what the Glossary does not know")
    func offersReplaceAll() async throws {
        try addPreset()
        let lines = try add(["I recieve it.", "We ship it."]), index = await index()
        #expect(titles(try menu(lines[0], index)) == ["receive", "relieve", "Add “recieve” to Glossary"])
        lines[1].editedText = "We recieve it."
        #expect(titles(try menu(lines[0], index)) == ["receive", "relieve", "Replace All “recieve” (2 lines)", "Add “recieve” to Glossary"])
        // Twice in one line is more than once too.
        (lines[0].editedText, lines[1].editedText) = ("recieve, recieve", "We ship it.")
        #expect(titles(try menu(lines[0], index)).contains("Replace All “recieve” (1 line)"))
    }

    @Test("Replace All leaves locked text alone and does not count it", arguments: 0...7)
    func replaceAllLocks(_ mask: Int) async throws {
        try addPreset()
        let lines = try add(["Ychko one", "Ychko two", "Ychko three"]), locks = CueLockFlags(intRawValue: mask)
        lines[1].cueLocks = locks
        let isOpen = locks.canMutateText, index = await index()
        #expect(model.misspellingCount(of: "Ychko", in: job.uid).lines == (isOpen ? 3 : 2))
        checkUndo("Replace All “Ychko”") { model.replaceMisspelling("Ychko", with: "Yohko", in: job.uid, undoManager: undo) }
        #expect(texts == ["Yohko one", isOpen ? "Yohko two" : "Ychko two", "Yohko three"] && lines[1].cueLocks == locks)
        guard !isOpen else { return }
        let menu = try menu(lines[1], index)
        #expect(menu.items.first { $0.title == "Yohko (Glossary)" }?.isEnabled == false)
        #expect(!model.correctLine("Changed", uid: lines[1].uid, name: "Correct Spelling", undoManager: undo) && texts[1] == "Ychko two")
    }

    @Test("Add to Glossary saves the word at once and clears its underline in every line, and undo brings both back")
    func addsToGlossary() async throws {
        let preset = try addPreset([]), lines = try add(["Ychko one", "Ychko's two"]), index = await index()
        #expect(lines.allSatisfy { words(index, $0) == ["Ychko"] })
        undo.beginUndoGrouping()
        try choose("Add “Ychko” to Glossary", in: menu(lines[0], index))
        undo.endUndoGrouping()
        #expect(preset.glossaryEntries.map(\.term) == ["Ychko"])
        let stored = try ModelContext(Self.container(at: storeURL)).fetch(FetchDescriptor<ShowPreset>())
        #expect(stored.map { $0.glossaryEntries.map(\.term) } == [["Ychko"]], "Saved, not only on screen")
        // The page does this as soon as a preset changes. No word has to be looked up again.
        index.readPresets(of: [job.uid], model: model)
        #expect(lines.allSatisfy { words(index, $0).isEmpty } && texts == ["Ychko one", "Ychko's two"])
        undo.undo()
        index.readPresets(of: [job.uid], model: model)
        #expect(preset.glossaryEntries.isEmpty && lines.allSatisfy { words(index, $0) == ["Ychko"] })
    }

    @Test("Without a Show Preset, adding a word opens the page where one is made")
    func guidesToPresets() async throws {
        let lines = try add(["Ychko one"]), index = await index()
        #expect(titles(try menu(lines[0], index)) == ["No Suggestions", "Add “Ychko” to Glossary…"])
        try choose("Add “Ychko” to Glossary…", in: menu(lines[0], index))
        #expect(model.sidebar == .presetsGlossary && !undo.canUndo)
    }

    @Test("Names of the Character Sheet are correct too, and new text is looked up without starting over")
    func checksNewText() async throws {
        let preset = try addPreset([])
        preset.characterSheet = ShowCharacterSheet(characters: [CharacterSheetEntry(canonicalName: "Yohko Haruno", aliases: ["Yohka"])])
        let lines = try add(["Yohko and Yohka's lamp", "Fine."]), index = await index()
        #expect(words(index, lines[0]).isEmpty)
        lines[1].editedText = "Ychko"
        #expect(words(index, lines[1]).isEmpty, "Not looked up yet")
        await index.refresh(cues, model: model)
        #expect(words(index, lines[1]) == ["Ychko"])
        #expect(index.suggestions(for: "Ychko", in: job.uid).map(\.title) == ["Yohko (Character Sheet)", "Yohka (Character Sheet)"])
        lines[1].isNoise = true
        #expect(words(index, lines[1]).isEmpty)
    }

    @Test("macOS itself flags the misspelled name and not the words around it")
    func usesSystemDictionary() async throws {
        try addPreset(["Yohko", "Kagariya"])
        let lines = try add(["Ychko will recieve Yohko's letter at Kagariya."]), index = SpellcheckIndex()
        await index.refresh(cues, model: model)
        #expect(words(index, lines[0]) == ["Ychko", "recieve"])
        let titles = index.suggestions(for: "recieve", in: job.uid).map(\.title)
        #expect(titles.contains("receive") && index.suggestions(for: "Ychko", in: job.uid).first?.title == "Yohko (Glossary)")
    }

    // MARK: - Punctuation

    @Test("The menu of a punctuation mark fixes that place in one step, or hides the warning for good")
    func fixesPunctuation() async throws {
        let lines = try add(["Hello , world ?", "Hello , you"]), index = await index()
        #expect(words(index, lines[0]) == [" , ", " ?"])
        let first = try menu(lines[0], index, isSpelling: false)
        #expect(titles(first) == ["Fix Punctuation: “, ”", "Dismiss Warning"])
        checkUndo("Fix Punctuation") { try? choose("Fix Punctuation: “, ”", in: first) }
        #expect(lines[0].editedText == "Hello, world ?")

        let second = try menu(lines[1], index, isSpelling: false)
        checkUndo("Dismiss Warning") { try? choose("Dismiss Warning", in: second) }
        #expect(words(index, lines[1]).isEmpty && lines[1].editedText == "Hello , you")
        #expect(try reloaded()[1].dismissedHygieneRuleIDs == [SubtitleHygieneRule.spaceBeforePunctuation.rawValue])
        let hygiene = CueHygieneIndex()
        await hygiene.refresh(cues)
        #expect(hygiene.findings(for: lines[1]).isEmpty, "The callout below the text knows it too")

        lines[0].cueLocks = [.text]
        let locked = try menu(lines[0], index, isSpelling: false)
        #expect(locked.items.map(\.isEnabled) == [false, true])
    }

    // MARK: - Song tags

    @Test("Tags are saved, split with their line, and one undo step each")
    func tagsLines() throws {
        let lines = try add(["Over the hills\nwe go", "Hello."]), uid = lines[0].uid
        checkUndo("Mark as OP") { model.toggleTag(.op, on: [uid], undoManager: undo) }
        checkUndo("Mark as Karaoke") { model.toggleTag(.karaoke, on: [uid], undoManager: undo) }
        #expect(lines[0].song.label == "Opening Karaoke" && lines[1].song.isEmpty)
        checkUndo("Mark as ED") { model.toggleTag(.ed, on: [uid], undoManager: undo) }
        #expect(lines[0].song.label == "Ending Karaoke", "ED replaces OP")
        #expect(try reloaded().map(\.song) == [SongTag(section: .ed, isKaraoke: true), SongTag()])
        let half = try #require(model.splitCue(uid: uid))
        #expect(model.fetchCue(uid: half)?.song.label == "Ending Karaoke")
        checkUndo("Remove ED Tag") { model.toggleTag(.ed, on: [uid], undoManager: undo) }
        #expect(lines[0].song.label == "Karaoke")
        // A sign and a song line are two different things.
        checkUndo("Mark as Sign") { model.toggleTag(.sign, on: [uid], undoManager: undo) }
        #expect(lines[0].isTaggedSign && lines[0].song.isKaraoke)
    }

    @Test("A tag on several lines goes on every one that lacks it, comes off when all have it, and skips locked text", arguments: LineTag.allCases)
    func tagsSelection(_ tag: LineTag) throws {
        let lines = try add((1...5).map { "Line \($0)" }), uids = lines.map(\.uid)
        lines[1].cueLocks = [.text]
        lines[2].cueLocks = [.timing]
        model.toggleTag(tag, on: [uids[0]])
        pick([0, 1, 2, 4], in: uids)
        var result = LineTagResult()
        let name = tag == .sign ? "Mark as Sign" : "Mark as \(tag.title)"
        checkUndo(name) { result = model.toggleTag(tag, on: model.lineSelection.ids, undoManager: undo) }
        #expect(result == LineTagResult(changed: 2, skippedLocked: 1) && result.message == "1 locked line skipped")
        #expect(lines.map(tag.isOn) == [true, false, true, false, true])
        checkUndo("Remove \(tag.title) Tag") { result = model.toggleTag(tag, on: model.lineSelection.ids, undoManager: undo) }
        #expect(result.changed == 3 && !lines.contains(where: tag.isOn))
        #expect(model.toggleTag(tag, on: [uids[1]], undoManager: undo) == LineTagResult(changed: 0, skippedLocked: 1) && !undo.canUndo)
        #expect(model.toggleTag(tag, on: [uids[3]]).message == nil)
    }

    @Test("Tags survive a checkpoint and an archive")
    func keepsTags() throws {
        let lines = try add(["La la", "Hello."])
        model.setTag(.op, true, on: [lines[0].uid])
        let snapshot = model.currentCheckpointCues(for: .job(job.uid))
        #expect(snapshot.map { $0.song ?? SongTag() } == [SongTag(section: .op), SongTag()])
        let archived = lines.map(ArchivedSubtitleCue.init(record:))
        #expect(archived[0].song == SongTag(section: .op) && archived[1].song == nil)
        model.setTag(.op, false, on: [lines[0].uid])
        lines[0].restoreFields(from: archived[0])
        #expect(lines[0].song == SongTag(section: .op))
        #expect(ExportableSubtitleCue(record: lines[0]).song == SongTag(section: .op))
    }

    @Test("A store from 18c, which has no song tags, opens with every line untagged and nothing lost")
    func opensOldStore() throws {
        // The same tables without the two new columns.
        let schema = try #require(NSManagedObjectModel.makeManagedObjectModel(for: [ExtractionJob.self, SubtitleCue.self, ShowPreset.self]))
        let old = try #require(schema.copy() as? NSManagedObjectModel), cueTable = try #require(old.entitiesByName["SubtitleCue"])
        #expect(cueTable.attributesByName["songSectionRaw"] != nil && cueTable.attributesByName["isKaraoke"] != nil)
        cueTable.properties.removeAll { ["songSectionRaw", "isKaraoke"].contains($0.name) }
        let url = root.appending(path: "18c.store"), coordinator = NSPersistentStoreCoordinator(managedObjectModel: old)
        let store = try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: url)
        let context = NSManagedObjectContext(.mainQueue)
        context.persistentStoreCoordinator = coordinator
        let cue = NSManagedObject(entity: cueTable, insertInto: context), uid = UUID()
        for (key, value) in ["uid": uid, "jobUID": UUID(), "index": 7, "startMs": 1_000, "endMs": 2_000, "editedText": "Old line", "signComment": "Sign: door"] as [String: Any] {
            cue.setValue(value, forKey: key)
        }
        for (name, attribute) in cueTable.attributesByName where !attribute.isOptional && cue.value(forKey: name) == nil {
            cue.setValue(attribute.attributeType == .stringAttributeType ? "" : attribute.attributeType == .dateAttributeType ? Date.now : 0, forKey: name)
        }
        try context.save()
        try coordinator.remove(store)

        let opened = try ModelContext(Self.container(at: url)).fetch(FetchDescriptor<SubtitleCue>())
        #expect(opened.map(\.uid) == [uid] && opened[0].editedText == "Old line" && opened[0].index == 7 && opened[0].signComment == "Sign: door")
        #expect(opened[0].song == SongTag() && opened[0].songSectionRaw.isEmpty && !opened[0].isKaraoke)
    }

    // MARK: - Combine Selected

    @Test("⌘-click Line 1 and Line 3 and combine them: Line 1 keeps its text, ends with Line 3, and Line 2 is untouched")
    func combinesApart() throws {
        let lines = try add(["First, verbatim -san", "Between", "Third", "Fourth"]), uids = lines.map(\.uid), all = states
        lines[2].cueLocks = []
        pick([0, 2], in: uids)
        #expect(model.combineIssue(in: cues) == nil)
        checkUndo("Combine Selected Lines") { model.combineLines(at: uids[2], undoManager: undo) }
        #expect(cues.map(\.uid) == [uids[0], uids[1], uids[3]] && texts == ["First, verbatim -san", "Between", "Fourth"])
        #expect(times[uids[0]] == [1_000, 3_900] && times[uids[1]] == [2_000, 2_900] && states[2].uid == all[3].uid)
        #expect(model.selectedCueUID == uids[0] && model.lineSelection.ids.isEmpty)
        #expect(try reloaded().map(\.editedText) == texts)
    }

    @Test("The first line in the list keeps its text, also when it was moved there, and the time covers all of them")
    func combinesInListOrder() throws {
        let uids = try add(["One", "Two", "Three", "Four"]).map(\.uid)
        model.moveCues([uids[3]], to: .before(uids[0]))
        #expect(rows() == [uids[3], uids[0], uids[1], uids[2]])
        pick([3, 1], in: rows())
        #expect(model.lineSelection.ids == [uids[2], uids[0]])
        model.clickCue(uids[3], in: rows(), modifiers: .command)
        model.combineLines(at: uids[0])
        let kept = try #require(model.fetchCue(uid: uids[3]))
        #expect(kept.editedText == "Four" && [kept.startMs, kept.endMs] == [1_000, 4_900] && cues.count == 2)
    }

    @Test("Combine Selected is refused while a lock is in its way", arguments: 1...7)
    func combineLocks(_ mask: Int) throws {
        let locks = CueLockFlags(intRawValue: mask), lines = try add(["One", "Two", "Three"]), uids = lines.map(\.uid)
        lines[2].cueLocks = locks
        pick([0, 2], in: uids)
        let before = states
        #expect(model.combineIssue(in: cues) == .locked)
        model.combineLines(at: uids[0], undoManager: undo)
        #expect(states == before && !undo.canUndo && model.lastBatchSkippedLockedCount == 1)
        // The first line gets a new end and keeps its text, so only a lock on its times is in the way.
        (lines[0].cueLocks, lines[2].cueLocks) = (locks, [])
        #expect((model.combineIssue(in: cues) == nil) == locks.canMutateTiming)
        #expect(model.combineSelectedCues([uids[0], uids[2]]) == locks.canMutateTiming)
        #expect(cues.count == (locks.canMutateTiming ? 2 : 3) && cues[0].editedText == "One" && cues[0].cueLocks == locks)
    }

    // MARK: - Several lines in another place

    @Test("Selected lines move as one block in their order, with the times they had", arguments: [[1, 2], [0, 2, 4], [4, 1]])
    func movesBlock(_ picked: [Int]) throws {
        let uids = try add((1...6).map { "Line \($0)" }).map(\.uid), before = times
        pick(picked, in: uids)
        let block = picked.sorted().map { uids[$0] }, rest = uids.filter { !block.contains($0) }
        checkUndo("Move Lines") { model.moveCues(model.lineTargets(uids[picked[0]]), to: .after(uids[5]), undoManager: undo) }
        #expect(rows() == rest + block && times == before)
        checkUndo("Move Lines") { model.moveCues(model.lineTargets(uids[picked[0]]), to: .before(rest[1]), undoManager: undo) }
        #expect(rows() == [rest[0]] + block + rest.dropFirst() && times == before)
        #expect(rows(try reloaded()) == [rest[0]] + block + rest.dropFirst(), "The order is saved")
    }
}
