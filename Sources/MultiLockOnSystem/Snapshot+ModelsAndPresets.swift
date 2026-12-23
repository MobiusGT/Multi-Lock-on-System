import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 18g: the local model pickers of Settings → Engines, the GPU memory limit, and saving a Show Preset.
extension Snapshot {
    private static func fakeModelFolder(_ spec: LocalModelSpec, in cache: ModelCacheManager) -> URL {
        cache.rootDirectory.appending(path: spec.directoryName, directoryHint: .isDirectory)
    }

    /// Small files that count as an installed model. The folder belongs to the test store.
    static func install(_ ids: [String], in cache: ModelCacheManager) {
        for id in ids {
            guard let spec = LocalModelSpec.catalog.first(where: { $0.id == id }) else { continue }
            let folder = fakeModelFolder(spec, in: cache)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data("{}".utf8).write(to: folder.appending(path: "config.json"))
            for file in ["weights.safetensors", "model.safetensors", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json", "chat_template.jinja"] {
                try? Data(repeating: 0x2A, count: 131_072).write(to: folder.appending(path: file))
            }
        }
        cache.refresh()
    }

    static func uninstall(_ ids: [String], in cache: ModelCacheManager) {
        for spec in LocalModelSpec.catalog where ids.contains(spec.id) {
            try? FileManager.default.removeItem(at: fakeModelFolder(spec, in: cache))
        }
        cache.refresh()
    }

    /// Scrolls the Settings window to each target and captures it.
    private static func captureSettings(_ targets: [(String, String)], model: AppModel, dir: String, mode: String) async {
        for (target, name) in targets {
            model.settingsScrollTarget = nil
            try? await Task.sleep(for: .seconds(0.1))
            model.settingsScrollTarget = target
            try? await Task.sleep(for: .seconds(0.7))
            guard let settings = settingsWindow, settings.isVisible else {
                print("SNAPSHOT missing Settings window for \(name)")
                continue
            }
            capture(to: "\(dir)/settings-\(name)-\(mode).png", window: settings)
        }
        model.settingsScrollTarget = nil
    }

    /// Every local picker with installed models, with none, and with a saved model that was deleted. Then the API key rows.
    static func captureEngineModels(model: AppModel, dir: String, modes: [String], openSettings: OpenSettingsAction) async {
        let cache = model.modelCache, engines = model.engines.configuration
        let ids = ["kotoba-whisper-v22", "qwen38-27b-jp-en-4bit", "gemma-4-31b-jp-en-5bit", "qwen38-27b-4bit"]
        func repo(_ id: String) -> String { LocalModelSpec.catalog.first { $0.id == id }?.repoID ?? id }
        func use(_ change: (inout EngineConfiguration) -> Void) {
            model.engines.update(actionName: "Snapshot", undoManager: nil, change)
        }
        let stages = [("engines-stage15", "stage15"), ("engines-stage2", "stage2"), ("engines-stage25", "stage25"), ("engines-bottom", "stage35")]
        openSettings()
        for mode in modes {
            NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
            model.settingsTab = .engines
            use {
                $0.stage15Engine = .mlxWhisper
                $0.stage15Model = repo("kotoba-whisper-v22")
                $0.stage2Engine = .mlxVLM
                $0.stage2Model = repo("gemma-4-31b-jp-en-5bit")
                $0.translatorEngine = .localLLM
                $0.translatorModel = repo("qwen38-27b-jp-en-4bit")
                $0.stage35Engine = .localLLM
                $0.stage35Model = repo("qwen38-27b-jp-en-4bit")
            }
            func capture(_ state: String) async {
                try? await Task.sleep(for: .seconds(0.4))
                await captureSettings(stages.map { ($0.0, "engine-models-\(state)-\($0.1)") }, model: model, dir: dir, mode: mode)
            }
            install(ids, in: cache)
            await capture("installed")
            // 18i: the two native MLX speech models, first before their download and then installed.
            for id in ["anime-whisper", "moss-diarize-ja-anime"] {
                use { $0.stage15Model = repo(id) }
                try? await Task.sleep(for: .seconds(0.4))
                await captureSettings([("engines-stage15", "engine-models-missing-\(id)")], model: model, dir: dir, mode: mode)
            }
            install(["anime-whisper", "moss-diarize-ja-anime"], in: cache)
            for id in ["anime-whisper", "moss-diarize-ja-anime"] {
                use { $0.stage15Model = repo(id) }
                try? await Task.sleep(for: .seconds(0.4))
                report("engine-models-\(id)-\(mode)", cache.status(for: id)?.presence == .verified, "the picker offers it")
                await captureSettings([("engines-stage15", "engine-models-installed-\(id)")], model: model, dir: dir, mode: mode)
            }
            uninstall(["anime-whisper", "moss-diarize-ja-anime"], in: cache)
            use { $0.stage15Model = repo("kotoba-whisper-v22") }
            uninstall(["kotoba-whisper-v22", "gemma-4-31b-jp-en-5bit"], in: cache)
            use { $0.stage35Model = repo("qwen38-27b-jp-en-6bit") }
            await capture("deleted")
            uninstall(ids, in: cache)
            await capture("none")
            use {
                $0.stage15Engine = .cloudSTT
                $0.stage2Engine = .geminiAPI
                $0.translatorEngine = .deepl
                $0.stage35Engine = .geminiAPI
            }
            await capture("api-key")
        }
        use { $0 = engines }
    }

    /// Experimental Mode with the limit of macOS, during a job, and after a change by hand. Nothing here touches the real one.
    static func captureWiredLimit(model: AppModel, dir: String, mode: String) async {
        let cache = model.modelCache, budget = cache.budgetMode, monitor = WiredLimitMonitor.shared
        cache.budgetMode = .experimental
        model.settingsTab = .dependencies
        for (reading, name) in [
            (WiredLimitMonitor.Reading(limitMB: 0, isLease: false), "default"),
            (.init(limitMB: cache.experimentalWiredLimitMB, isLease: true), "job"),
            (.init(limitMB: 26_624, isLease: false), "by-hand"),
        ] {
            monitor.preview = reading
            await captureSettings([(WiredLimitPanel.id, "wired-limit-\(name)")], model: model, dir: dir, mode: mode)
        }
        monitor.preview = nil
        cache.budgetMode = budget
    }

    /// The header of a Show Preset with everything saved, with an edit, after Save Preset and after a blank name, and the
    /// sheets of New Preset… and Rename….
    static func capturePresetSaving(model: AppModel, dir: String, mode: String) async {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
        func shot(_ name: String, of shown: NSWindow? = nil) {
            capture(to: "\(dir)/preset-saving-\(name)-\(mode).png", window: shown ?? window, area: shown == nil ? nil : "preset-name-sheet")
        }
        model.sidebar = .presetsGlossary
        model.selectedPresetUID = model.fetchPresets().last?.uid
        try? await Task.sleep(for: .seconds(0.9))
        guard let preset = model.fetchPresets().last else { return print("SNAPSHOT missing preset-saving-\(mode)") }
        shot("saved")

        func type(_ text: String) async {
            guard let field = views(NSTextField.self, in: window.contentView).first(where: { $0.isEditable && $0.stringValue == preset.name }) else {
                return print("SNAPSHOT missing the name field of preset-saving-\(mode)")
            }
            window.makeFirstResponder(field)
            (window.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: 0, length: (preset.name as NSString).length))
            try? await Task.sleep(for: .seconds(0.5))
        }
        let name = preset.name
        await type("Kagari Harbor, Second Season")
        shot("unsaved")
        model.saveShowPreset()
        try? await Task.sleep(for: .seconds(0.6))
        shot("confirmed")
        report("preset-saving-\(mode)", preset.name == "Kagari Harbor, Second Season", "the name is “\(preset.name)”")
        await type(" ")
        model.saveShowPreset()
        try? await Task.sleep(for: .seconds(0.6))
        shot("blank-name")
        window.makeFirstResponder(nil)
        model.renamePreset(name, for: preset.uid)

        for (request, sheet) in [
            (PresetNameRequest(), "new"), (PresetNameRequest(presetUID: preset.uid, name: name), "rename"),
            (PresetNameRequest(presetUID: preset.uid, name: " "), "rename-blank"),
        ] {
            model.presetNameRequest = request
            if await wait({ window.attachedSheet != nil }) {
                try? await Task.sleep(for: .seconds(0.7))
                shot("sheet-\(sheet)", of: window.attachedSheet)
            } else {
                print("SNAPSHOT missing preset-saving-sheet-\(sheet)-\(mode)")
            }
            model.presetNameRequest = nil
            _ = await wait { window.attachedSheet == nil }
        }
    }
}
