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
            selectedExtras: [.romanize, .audio, .mlxVLM],
            venvExists: true
        )
        #expect(!plan.needsSourceCopy)
        #expect(plan.needsUVSync)
        #expect(plan.uvSyncArguments == ["sync", "--extra", "audio", "--extra", "mlx-vlm", "--extra", "romanize"])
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

    @Test("worker/pyproject.toml defines required base deps, 4 extras, and GitHub repository URL")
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
        for extra in ["audio", "mlx-vlm", "paddle", "romanize"] {
            #expect(content.contains("\(extra) = ["))
        }
        #expect(content.contains(AppConstants.repositoryURLString))
    }
}
