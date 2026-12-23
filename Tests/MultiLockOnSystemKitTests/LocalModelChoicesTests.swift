import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("18g Installed local models in Engines & Pipelines")
struct LocalModelChoicesTests {
    private static let catalog = Dictionary(uniqueKeysWithValues: LocalModelSpec.catalog.map { ($0.id, $0) })

    private func repo(_ id: String) throws -> String { try #require(Self.catalog[id]).repoID }

    private func statuses(_ installed: [String], incomplete: [String] = [], cTranslate: [String] = []) -> [LocalModelStatus] {
        LocalModelSpec.catalog.map { spec in
            var status = LocalModelStatus(
                spec: spec, directoryURL: URL(filePath: "/tmp/\(spec.directoryName)"),
                presence: installed.contains(spec.id) ? .verified : incomplete.contains(spec.id) ? .incomplete : .notDownloaded,
                sizeBytes: 0, fileCount: 0
            )
            status.hasCTranslateWeights = cTranslate.contains(spec.id)
            return status
        }
    }

    @Test("Nothing installed: no choices, a warning for the role, and the way to its section", arguments: [
        (LocalModelRole.speechToText, "No local STT models installed"),
        (.visionOCR, "No local Vision OCR models installed"),
        (.textAndTranslation, "No local text or translation models installed"),
    ])
    func noneInstalled(role: LocalModelRole, warning: String) throws {
        let saved = try repo(role == .speechToText ? "kotoba-whisper-v22" : "qwen38-27b-jp-en-4bit")
        let all = statuses([], incomplete: ["kotoba-whisper-v22", "qwen38-27b-jp-en-4bit"])
        let choices = LocalModelChoices(role: role, saved: saved, statuses: all)
        #expect(choices.state == .noneInstalled && choices.installed.isEmpty && choices.emptyTitle == warning)
        #expect(choices.savedID == saved, "The choice stays")
        #expect(choices.dependenciesTarget(in: LocalModelSections(all, budgetGB: 100)) == role.sectionID)
    }

    @Test("Some installed: only those are offered, by RAM, and a Heretic model in both of its roles")
    func subset() throws {
        let installed = ["gemma-4-31b-jp-en-6bit", "qwen38-27b-jp-en-4bit", "qwen38-27b-4bit", "kotoba-whisper-v22"]
        let all = statuses(installed, incomplete: ["gemma-4-12b-4bit"])
        let vision = LocalModelChoices(role: .visionOCR, saved: try repo("qwen38-27b-jp-en-4bit"), statuses: all)
        #expect(vision.state == .ready)
        #expect(Set(vision.installedIDs) == Set(try installed.prefix(3).map(repo)))
        #expect(vision.installed.map(\.spec.peakRAMGB) == vision.installed.map(\.spec.peakRAMGB).sorted())
        let text = LocalModelChoices(role: .textAndTranslation, saved: try repo("gemma-4-31b-jp-en-6bit"), statuses: all)
        #expect(text.state == .ready)
        #expect(try Set(text.installedIDs).isSuperset(of: [repo("gemma-4-31b-jp-en-6bit"), repo("qwen38-27b-jp-en-4bit")]))
        #expect(LocalModelChoices(role: .speechToText, saved: try repo("kotoba-whisper-v22"), statuses: all).installedIDs == [try repo("kotoba-whisper-v22")])
    }

    @Test("All six Heretic models are offered for images and for text once they are installed")
    func heretic() {
        let heretic = LocalModelSpec.catalog.filter { $0.isJapaneseTranslator && $0.repoID.hasPrefix("mobiusNT/") }
        for role in [LocalModelRole.visionOCR, .textAndTranslation] {
            let choices = LocalModelChoices(role: role, saved: heretic[0].repoID, statuses: statuses(heretic.map(\.id)))
            #expect(heretic.count == 6 && Set(choices.installedIDs) == Set(heretic.map(\.repoID)) && choices.state == .ready)
        }
    }

    @Test("The saved model was deleted: it stays the choice, is named, and its row is where the button leads")
    func savedIsMissing() throws {
        let saved = try repo("gemma-4-31b-jp-en-5bit"), all = statuses(["qwen38-27b-4bit"])
        let choices = LocalModelChoices(role: .visionOCR, saved: saved, statuses: all)
        #expect(choices.state == .savedIsMissing && choices.savedID == saved)
        #expect(choices.installedIDs == [try repo("qwen38-27b-4bit")], "The missing model is no choice in the list")
        let name = try #require(Self.catalog["gemma-4-31b-jp-en-5bit"]).pickerTitle
        #expect(choices.missingTitle == "\(name) (Not Installed)")
        for budget in [8.0, 100] {
            #expect(choices.dependenciesTarget(in: LocalModelSections(all, budgetGB: budget)) == "gemma-4-31b-jp-en-5bit")
        }
        let unknown = LocalModelChoices(role: .visionOCR, saved: "someone/removed-custom-model", statuses: all)
        #expect(unknown.state == .savedIsMissing && unknown.missingTitle == "someone/removed-custom-model (Not Installed)")
        #expect(unknown.dependenciesTarget(in: LocalModelSections(all, budgetGB: 100)) == LocalModelRole.visionOCR.sectionID)
    }

    @Test("Before the first scan nothing is called missing")
    func checking() throws {
        let choices = LocalModelChoices(role: .visionOCR, saved: try repo("qwen38-27b-4bit"), statuses: [])
        #expect(choices.state == .checking && choices.installed.isEmpty)
        #expect(choices.model(recommended: "any/model", budgetGB: 20) == "any/model")
    }

    @Test("faster-whisper is offered only models with weights it can read")
    func cTranslate() throws {
        let all = statuses(["kotoba-whisper-v22", "whisper-large-v3"].filter { Self.catalog[$0] != nil }, cTranslate: ["kotoba-whisper-v22"])
        let choices = LocalModelChoices(role: .speechToText, saved: "", statuses: all, needsCTranslate: true)
        #expect(choices.installedIDs == [try repo("kotoba-whisper-v22")])
    }

    @Test("A change of the engine starts with the recommended model if it is there, or else with an installed one that fits")
    func startingModel() throws {
        let small = try repo("gemma-4-12b-4bit"), qwen = try repo("qwen38-27b-4bit"), large = try repo("gemma-4-31b-jp-en-6bit")
        func start(_ installed: [String], _ recommended: String) -> String {
            LocalModelChoices(role: .visionOCR, saved: "", statuses: statuses(installed)).model(recommended: recommended, budgetGB: 24)
        }
        #expect(start([], qwen) == qwen)
        #expect(start(["gemma-4-12b-4bit", "qwen38-27b-4bit"], small) == small)
        #expect(start(["gemma-4-12b-4bit", "qwen38-27b-4bit", "gemma-4-31b-jp-en-6bit"], "org/other") == qwen)
        #expect(start(["gemma-4-31b-jp-en-6bit"], qwen) == large, "The only installed one, also when it is over the budget")
    }
}
