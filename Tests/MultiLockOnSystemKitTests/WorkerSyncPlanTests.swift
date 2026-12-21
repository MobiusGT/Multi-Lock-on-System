import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("WorkerSyncPlan")
struct WorkerSyncPlanTests {
    private let baseBundled = WorkerManifest(
        pyprojectHash: "pyproj-v1",
        uvLockHash: "lock-v1",
        pythonFiles: [
            "src/multi_lock_on_system_worker/__init__.py": "hash-init-v1",
            "src/multi_lock_on_system_worker/main.py": "hash-main-v2",
        ]
    )

    @Test("Detects .py-only diff and copies source without running uv sync")
    func pythonOnlyDiffSkipsUVSync() {
        let installed = WorkerManifest(
            pyprojectHash: "pyproj-v1",
            uvLockHash: "lock-v1",
            pythonFiles: [
                "src/multi_lock_on_system_worker/__init__.py": "hash-init-v1",
                "src/multi_lock_on_system_worker/main.py": "hash-main-v1",
            ],
            installedExtras: ["audio"]
        )
        let plan = WorkerSyncPlan.compute(
            bundled: baseBundled,
            installed: installed,
            selectedExtras: [.audio],
            venvExists: true
        )
        #expect(plan.needsSourceCopy)
        #expect(plan.changedPythonFiles == ["src/multi_lock_on_system_worker/main.py"])
        #expect(plan.removedPythonFiles.isEmpty)
        #expect(!plan.needsDependencyFilesCopy)
        #expect(!plan.needsUVSync)
    }

    @Test("Detects pyproject.toml change and schedules uv sync")
    func pyprojectDiffTriggersUVSync() {
        let installed = WorkerManifest(
            pyprojectHash: "pyproj-v0",
            uvLockHash: "lock-v1",
            pythonFiles: baseBundled.pythonFiles,
            installedExtras: ["audio"]
        )
        let plan = WorkerSyncPlan.compute(
            bundled: baseBundled,
            installed: installed,
            selectedExtras: [.audio],
            venvExists: true
        )
        #expect(plan.needsDependencyFilesCopy)
        #expect(plan.needsUVSync)
        #expect(plan.uvSyncArguments == ["sync", "--extra", "audio"])
    }

    @Test("Detects extra toggles and emits sorted --extra flags")
    func extraTogglesEmitSortedFlags() {
        let installed = WorkerManifest(
            pyprojectHash: "pyproj-v1",
            uvLockHash: "lock-v1",
            pythonFiles: baseBundled.pythonFiles,
            installedExtras: ["audio"]
        )
        let plan = WorkerSyncPlan.compute(
            bundled: baseBundled,
            installed: installed,
            selectedExtras: [.romanize, .diarization, .audio, .mlxVLM],
            venvExists: true
        )
        #expect(!plan.needsSourceCopy)
        #expect(plan.needsUVSync)
        #expect(plan.uvSyncArguments == ["sync", "--extra", "audio", "--extra", "diarization", "--extra", "mlx-vlm", "--extra", "romanize"])
    }

    @Test("Missing .venv triggers uv sync even when manifests match")
    func missingVenvTriggersUVSync() {
        let installed = WorkerManifest(
            pyprojectHash: "pyproj-v1",
            uvLockHash: "lock-v1",
            pythonFiles: baseBundled.pythonFiles,
            installedExtras: []
        )
        let plan = WorkerSyncPlan.compute(
            bundled: baseBundled,
            installed: installed,
            selectedExtras: [],
            venvExists: false
        )
        #expect(plan.needsUVSync)
        #expect(plan.uvSyncArguments == ["sync"])
    }

    @Test("worker/pyproject.toml defines required base deps, supported extras, and GitHub repository URL")
    func verifiesBundledPyprojectSpec() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let pyprojectURL = repoRoot.appending(path: "worker/pyproject.toml")
        let content = try String(contentsOf: pyprojectURL, encoding: .utf8)

        for dep in ["google-genai", "pysubs2", "pillow", "numpy", "httpx", "openai"] {
            #expect(content.contains(dep))
        }
        for extra in WorkerExtra.allCases.map(\.rawValue) {
            #expect(content.contains("\(extra) = ["))
        }
        #expect(content.contains(AppConstants.repositoryURLString))
    }

    @Test("Mastering requires the selected manifest, interpreter and both nonempty modules")
    func mastering() throws {
        let plan = WorkerSyncPlan.compute(
            bundled: baseBundled, installed: baseBundled, selectedExtras: [.mastering], venvExists: true
        )
        #expect(plan.needsUVSync)
        #expect(plan.uvSyncArguments == ["sync", "--extra", "mastering"])

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        var manifest = baseBundled
        manifest.installedExtras = ["mastering"]
        func check() -> EngineReadinessStatus {
            var context = EngineReadinessContext()
            context.worker = WorkerInstallation.inspect(runtime: root, manifest: manifest)
            return context.mastering().status
        }
        #expect(check() == .packageNotInstalled)
        try fm.createDirectory(at: root.appending(path: ".venv/bin"), withIntermediateDirectories: true)
        let python = root.appending(path: ".venv/bin/python")
        try fm.createSymbolicLink(at: python, withDestinationURL: URL(filePath: "/bin/sh"))
        let site = root.appending(path: ".venv/lib/python3.12/site-packages")
        let fonts = site.appending(path: "font_collector/__init__.py")
        let timing = site.appending(path: "video_timestamps/__init__.py")
        for file in [fonts, timing] {
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: file)
        }
        #expect(check() == .packageNotInstalled)
        try Data("# font".utf8).write(to: fonts)
        #expect(check() == .packageNotInstalled)
        try Data("# timing".utf8).write(to: timing)
        #expect(check() == .ready(nil))
        manifest.installedExtras = []
        #expect(check() == .packageNotInstalled)
        manifest.installedExtras = ["mastering"]
        try fm.removeItem(at: fonts)
        #expect(check() == .packageNotInstalled)
    }

    @Test("mlx-lm installs with the selected extras and needs its module on disk")
    func textLLM() throws {
        let plan = WorkerSyncPlan.compute(
            bundled: baseBundled, installed: baseBundled, selectedExtras: [.mlxVLM, .mlxLM], venvExists: true
        )
        #expect(plan.needsUVSync)
        #expect(plan.uvSyncArguments == ["sync", "--extra", "mlx-lm", "--extra", "mlx-vlm"])

        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root.appending(path: ".venv/bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appending(path: ".venv/bin/python"), withDestinationURL: URL(filePath: "/bin/sh"))
        let site = root.appending(path: ".venv/lib/python3.12/site-packages")
        var manifest = baseBundled
        manifest.installedExtras = ["mlx-lm", "mlx-vlm"]
        func check() -> EngineReadinessStatus {
            var context = EngineReadinessContext()
            context.worker = WorkerInstallation.inspect(runtime: root, manifest: manifest)
            return context.textLLM().status
        }
        for name in ["mlx_vlm", "mlx_lm"] {
            #expect(check() == .packageNotInstalled)
            try fm.createDirectory(at: site.appending(path: name), withIntermediateDirectories: true)
            try Data([1]).write(to: site.appending(path: name + "/__init__.py"))
        }
        #expect(check() == .ready(nil))
    }

    @Test("A stale manifest or partial virtual environment cannot satisfy diarization or RapidOCR")
    func passiveInspection() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        var manifest = baseBundled
        manifest.installedExtras = ["diarization", "paddle"]
        func inspect() -> WorkerInstallation { WorkerInstallation.inspect(runtime: root, manifest: manifest) }
        #expect(inspect().extras.isEmpty)
        try fm.createDirectory(at: root.appending(path: ".venv/bin"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root.appending(path: ".venv/bin/python"), withDestinationURL: URL(filePath: "/bin/sh"))
        let site = root.appending(path: ".venv/lib/python3.12/site-packages")
        for name in ["torch", "rapidocr_onnxruntime", "onnxruntime", "transformers"] {
            let module = site.appending(path: name)
            try fm.createDirectory(at: module, withIntermediateDirectories: true)
            if name == "transformers" { #expect(inspect().extras == [.paddle]) }
            try Data([1]).write(to: module.appending(path: "__init__.py"))
        }
        #expect(inspect().extras == [.paddle, .diarization])
        let weights = site.appending(path: "rapidocr_onnxruntime/models")
        try fm.createDirectory(at: weights, withIntermediateDirectories: true)
        for part in ["det", "rec", "cls"] {
            #expect(!inspect().hasRapidOCRWeights)
            try Data([1]).write(to: weights.appending(path: "model_" + part + ".onnx"))
        }
        #expect(inspect().hasRapidOCRWeights)
        try fm.removeItem(at: root.appending(path: ".venv/bin/python"))
        #expect(inspect().extras.isEmpty)
    }
}
