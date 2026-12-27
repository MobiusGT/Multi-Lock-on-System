import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("Pre-M5 Upgrades: RAM+Storage, External/NAS Volume & LAN Server Discovery")
struct PreM5UpgradesTests {
    @Test("Every built-in Audio STT and Vision OCR model formats explicit RAM and Storage sizing")
    func explicitRAMAndStorageFormatting() throws {
        let expectations: [(String, String)] = [
            ("kotoba-tech/kotoba-whisper-v2.2", "~2.0 GB RAM (FP16) · ~3.0 GB Storage"),
            ("mlx-community/whisper-large-v3-turbo", "~1.6 GB RAM · ~1.6 GB Storage"),
            ("mobiusNT/anime-whisper-mlx", "~2.2 GB RAM (FP16) · ~1.5 GB Storage"),
            ("mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16", "~4.4 GB RAM (BF16) · ~4.1 GB Storage"),
            ("mrjnzzz/Haas-ja-v1.0-mlx", "~1.8 GB RAM · ~1.2 GB Storage"),
            ("mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16", "~2.5 GB RAM (BF16) · ~1.8 GB Storage"),
            ("mlx-community/PaddleOCR-VL-1.8-8bit", "~1.9 GB RAM · ~1.1 GB Storage"),
            ("mlx-community/Qwen3.5-4B-MLX-8bit", "~6.3 GB RAM · ~5.2 GB Storage"),
            ("mlx-community/Qwen3.5-9B-6bit", "~9.8 GB RAM · ~8.2 GB Storage"),
            ("mlx-community/gemma-4-e4b-it-4bit", "~6.5 GB RAM · ~5.2 GB Storage"),
            ("mlx-community/gemma-4-12b-it-4bit", "~9.5 GB RAM · ~7.8 GB Storage"),
            ("mlx-community/gemma-4-26b-a4b-it-4bit", "~17.0 GB RAM · ~15.3 GB Storage"),
            ("mlx-community/Qwen3.8-27B-4bit", "~20.5 GB RAM · ~16.1 GB Storage"),
            ("mlx-community/gemma-4-31b-it-4bit", "~22.2 GB RAM · ~18.5 GB Storage"),
            ("mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit", "~22.2 GB RAM · ~17.8 GB Storage"),
            ("mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit", "~23.8 GB RAM · ~19.4 GB Storage"),
            ("mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit", "~27.2 GB RAM · ~22.8 GB Storage"),
            ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit", "~24.1 GB RAM · ~20.4 GB Storage"),
            ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit", "~26.0 GB RAM · ~22.3 GB Storage"),
            ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit", "~29.8 GB RAM · ~26.1 GB Storage"),
            ("mlx-community/Qwen4-35B-A3B-oQ3e-mtp", "~33.0 GB RAM (~18.1 GB via oMLX offload) · ~28.5 GB Storage"),
            ("mlx-community/Qwen4-35B-A3B-oQ6e-mtp", "~46.0 GB RAM · ~44.0 GB Storage"),
        ]

        for (repoID, expectedSummary) in expectations {
            let item: ModelCatalogItem = try #require(LocalModelSpec.catalog.first { $0.repoID == repoID })
            #expect(item.ramAndStorageSummary() == expectedSummary)
            // The open menu shows both parts. The closed picker shows the name, with the sizes below it.
            #expect(item.pickerTitle == item.displayName && item.pickerSizing() == expectedSummary)
            #expect(item.pickerDisplayLabel() == "\(item.pickerTitle) — \(item.pickerSizing())")
        }

        // Custom HF model displays live disk usage once downloaded
        let custom = LocalModelSpec.customHuggingFace(repoID: "mlx-community/Custom-VLM-4bit", kind: .visionLLM, peakRAMGB: 14.0)
        #expect(custom.ramAndStorageSummary(actualDiskBytes: 12_500_000_000).contains("12.5 GB Storage"))
        #expect(custom.pickerSizing(actualDiskBytes: 12_500_000_000).contains("12.5 GB Storage"))
        #expect(custom.pickerTitle == "mlx-community/Custom-VLM-4bit")
    }

    @Test("Volume storage inspector checks local free space and flags unmounted /Volumes NAS shares offline")
    func volumeStorageInspection() {
        let localInfo = ModelCacheScanner.inspectVolume(for: URL(fileURLWithPath: "/tmp", isDirectory: true))
        #expect(localInfo.isAvailable)
        #expect((localInfo.availableBytes ?? 0) > 0)
        #expect(localInfo.formattedAvailableSpace.contains("free"))

        let missingNAS = URL(fileURLWithPath: "/Volumes/NonExistentMLOSNAS_99999/models", isDirectory: true)
        let nasInfo = ModelCacheScanner.inspectVolume(for: missingNAS)
        #expect(!nasInfo.isAvailable)
        #expect(nasInfo.isExternalOrNetwork)
        #expect(!nasInfo.hasEnoughSpace(forEstimatedGB: 5.0))
    }

    @Test("RemoteServerDiscovery builds /v1/models and Ollama /api/tags requests, parses models, and routes endpoints cleanly")
    func remoteServerDiscoveryAndRouting() throws {
        let ollama = RemoteServerProfile(name: "Home NAS", baseURL: "http://192.168.1.50:11434/v1/", kind: .ollama)
        let ollamaReq = try #require(RemoteServerDiscovery.makeDiscoveryRequest(for: ollama, bearerToken: nil))
        #expect(ollamaReq.url?.absoluteString == "http://192.168.1.50:11434/api/tags")
        #expect(ollamaReq.value(forHTTPHeaderField: "Authorization") == nil)

        let ollamaBody = Data(#"{"models":[{"name":"qwen3.8:27b"},{"name":"gemma4:12b"}]}"#.utf8)
        let ollamaParsed = try RemoteServerDiscovery.parseDiscoveredModels(from: ollamaBody, kind: .ollama)
        #expect(ollamaParsed == ["gemma4:12b", "qwen3.8:27b"])

        let sttNAS = RemoteServerProfile(name: "Whisper Box", baseURL: "http://my-nas.local:8000", kind: .remoteWhisperSTT)
        let sttReq = try #require(RemoteServerDiscovery.makeDiscoveryRequest(for: sttNAS, bearerToken: "lan-secret"))
        #expect(sttReq.url?.absoluteString == "http://my-nas.local:8000/v1/models")
        #expect(sttReq.value(forHTTPHeaderField: "Authorization") == "Bearer lan-secret")
        #expect(RemoteServerDiscovery.audioTranscriptionsURL(for: sttNAS) == "http://my-nas.local:8000/v1/audio/transcriptions")

        let openAIBody = Data(#"{"data":[{"id":"Systran/faster-whisper-large-v3"},{"id":"kotoba-whisper-v2"}]}"#.utf8)
        let sttParsed = try RemoteServerDiscovery.parseDiscoveredModels(from: openAIBody, kind: .remoteWhisperSTT)
        #expect(sttParsed == ["kotoba-whisper-v2", "Systran/faster-whisper-large-v3"])

        // Confirm serialized RemoteServerProfile never embeds secrets
        let encoded = try String(data: JSONEncoder().encode(sttNAS), encoding: .utf8) ?? ""
        #expect(!encoded.contains("lan-secret"))
    }

    @Test("Secret generic secret keys store optional LAN Bearer tokens independently from cloud API keys")
    func remoteServerSecretSecrets() throws {
        let store = InMemorySecretStore()
        let server = RemoteServerProfile(name: "NAS", baseURL: "http://192.168.1.10:8000/v1", kind: .oMLX)
        try store.saveSecret("nas-token-42", forKey: server.secretAccountKey)
        #expect(try store.readSecret(forKey: server.secretAccountKey) == "nas-token-42")
        try store.deleteSecret(forKey: server.secretAccountKey)
        #expect(try store.readSecret(forKey: server.secretAccountKey) == nil)
    }
}
