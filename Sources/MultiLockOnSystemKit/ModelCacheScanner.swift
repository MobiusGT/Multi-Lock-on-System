import CryptoKit
import Foundation

/// Presence and integrity state of a cached local MLX/Whisper model checkpoint.
public enum LocalModelPresence: String, Codable, Equatable, Sendable {
    case notDownloaded = "Not Downloaded"
    case verified = "Verified"
    case incomplete = "Incomplete"
}

public enum LocalModelKind: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
    case audioSTT = "Audio STT"
    case visionLLM = "Vision OCR"
    case speakerStitching = "Speaker Stitching"
    case vocalSeparation = "Vocal Separation"
    case forcedAlignment = "Forced Alignment"

    public var id: String { rawValue }

    public var requiredExtra: WorkerExtra {
        switch self {
        case .audioSTT, .vocalSeparation, .forcedAlignment: .audio
        case .visionLLM: .mlxVLM
        case .speakerStitching: .diarization
        }
    }
}

/// Alias exposing `LocalModelSpec` as `ModelCatalogItem` for model cache & picker consumers.
public typealias ModelCatalogItem = LocalModelSpec

/// Volume availability and free-space snapshot for a local or mounted external/NAS model cache folder.
public struct VolumeStorageInfo: Equatable, Sendable {
    public var path: String
    public var volumeName: String
    public var isAvailable: Bool
    public var isExternalOrNetwork: Bool
    public var availableBytes: Int64?
    public var totalBytes: Int64?

    public init(
        path: String,
        volumeName: String,
        isAvailable: Bool,
        isExternalOrNetwork: Bool,
        availableBytes: Int64?,
        totalBytes: Int64?
    ) {
        self.path = path
        self.volumeName = volumeName
        self.isAvailable = isAvailable
        self.isExternalOrNetwork = isExternalOrNetwork
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
    }

    public var formattedAvailableSpace: String {
        guard isAvailable else { return "Volume unavailable" }
        guard let availableBytes else { return "Free space unknown" }
        return "\(ModelCacheScanner.formatByteCount(availableBytes)) free"
    }

    public func hasEnoughSpace(forEstimatedGB estimatedGB: Double, safetyMarginGB: Double = 1.0) -> Bool {
        guard isAvailable else { return false }
        guard estimatedGB > 0, let availableBytes else { return true }
        let requiredBytes = Int64((estimatedGB + max(0, safetyMarginGB)) * 1_000_000_000.0)
        return availableBytes >= requiredBytes
    }
}

/// Catalog metadata for a built-in or user-added local model checkpoint.
public struct LocalModelSpec: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var repoID: String
    public var displayName: String
    public var kind: LocalModelKind
    public var approximateDownloadSize: String
    public var peakRAMGB: Double
    public var estimatedStorageGB: Double
    public var offloadRAMNote: String?
    public var note: String
    public var requiredExtra: WorkerExtra
    public var isCustom: Bool
    /// When set, the model is linked in place on disk without copying into `models/`.
    public var linkedLocalPath: String?
    /// Optional concise license badge shown on Dependencies cards (e.g., `MIT`, `GPL-3.0`, `Apache-2.0`, `CC-BY-NC-SA-4.0`).
    public var licenseTag: String?
    /// Optional runtime badge shown on Dependencies cards (e.g., `MLX`, `Core ML`).
    public var runtimeTag: String?
    /// Optional dataset/license notice surfaced on Dependencies cards (e.g., MUSDB18-HQ non-commercial notice).
    public var datasetNotice: String?
    /// Optional Hugging Face `allow_patterns` restricting snapshot downloads (e.g., SubRoformer Core ML package only).
    public var downloadAllowPatterns: [String]?
    public var downloadRevision: String?
    public var expectedFileSHA256: [String: String]?

    public static let wavLMRepoID = "microsoft/wavlm-base-plus-sv"
    public var isCoreMLPackage: Bool { runtimeTag?.localizedCaseInsensitiveContains("Core ML") == true }

    /// 18i: what the loader of a built-in speech model for MLX opens. One name of each group must be there. A folder with the
    /// PyTorch files of the same model has a `config.json` and weights as well, but `mlx-whisper` cannot load them.
    var requiredFiles: [Set<String>] {
        guard !isCustom, kind == .audioSTT else { return [] }
        return switch ASRModelCapabilities.resolve(forModelID: repoID).preferredBackend {
        case .mlxWhisper: [["config.json"], ["weights.safetensors", "weights.npz"]]
        case .qwen3ASRMLX:
            ["config.json", "model.safetensors", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json"].map { [$0] }
        case .mossDiarizeMLX:
            ["config.json", "model.safetensors", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json", "chat_template.jinja"].map { [$0] }
        default: []
        }
    }

    /// These loaders resolve a repo ID at runtime. Keep the Hub's refs, snapshots and blobs together.
    public var usesHubCache: Bool {
        linkedLocalPath == nil && (kind == .speakerStitching ||
            (kind == .audioSTT && ASRModelCapabilities.resolve(forModelID: repoID).requiresTrustRemoteCode))
    }

    /// 18f: what to know before choosing the model. Settings shows it under the name.
    public var limitation: String? {
        LocalLLMSupport.isPaddleOCRVL(repoID)
            ? "Fits Macs with little memory, but puts a hardsub of two stacked lines on one line." : nil
    }

    /// Deterministic directory slug under the active model cache directory.
    public var directoryName: String {
        (usesHubCache ? "models--" : "") + repoID.replacingOccurrences(of: "/", with: "--")
    }

    /// Explicit RAM + Storage display string (e.g., `~20.5 GB RAM · ~16.1 GB Storage`,
    /// `~33.0 GB RAM (~18.1 GB via oMLX offload) · ~28.5 GB Storage`, or live disk usage once downloaded).
    public func ramAndStorageSummary(actualDiskBytes: Int64? = nil) -> String {
        var parts: [String] = []
        if peakRAMGB > 0 {
            let ramText = "~\(String(format: "%.1f", peakRAMGB)) GB RAM"
            if let offload = offloadRAMNote, !offload.isEmpty {
                parts.append("\(ramText) (\(offload))")
            } else {
                parts.append(ramText)
            }
        }
        if let bytes = actualDiskBytes, bytes > 0 {
            parts.append("\(ModelCacheScanner.formatByteCount(bytes)) Storage")
        } else if !approximateDownloadSize.isEmpty && estimatedStorageGB < 1.0 {
            parts.append(approximateDownloadSize)
        } else if estimatedStorageGB > 0 {
            parts.append("~\(String(format: "%.1f", estimatedStorageGB)) GB Storage")
        } else if !approximateDownloadSize.isEmpty {
            parts.append(approximateDownloadSize)
        }
        return parts.joined(separator: " · ")
    }

    /// Concise picker row label displaying the model name alongside explicit RAM + Storage specs.
    public func pickerDisplayLabel(actualDiskBytes: Int64? = nil) -> String {
        let sizing = pickerSizing(actualDiskBytes: actualDiskBytes)
        return sizing.isEmpty ? pickerTitle : "\(pickerTitle) — \(sizing)"
    }

    /// The name in `pickerDisplayLabel`. A custom model shows its repository ID.
    public var pickerTitle: String { isCustom ? repoID : displayName }

    /// The sizes in `pickerDisplayLabel`. The catalog's storage estimate wins over the bytes on disk.
    public func pickerSizing(actualDiskBytes: Int64? = nil) -> String {
        ramAndStorageSummary(actualDiskBytes: estimatedStorageGB > 0 ? nil : actualDiskBytes)
    }

    public init(
        id: String,
        repoID: String,
        displayName: String,
        kind: LocalModelKind,
        approximateDownloadSize: String,
        peakRAMGB: Double,
        estimatedStorageGB: Double = 0,
        offloadRAMNote: String? = nil,
        note: String = "",
        requiredExtra: WorkerExtra,
        isCustom: Bool = false,
        linkedLocalPath: String? = nil,
        licenseTag: String? = nil,
        runtimeTag: String? = nil,
        datasetNotice: String? = nil,
        downloadAllowPatterns: [String]? = nil,
        downloadRevision: String? = nil,
        expectedFileSHA256: [String: String]? = nil
    ) {
        self.id = id
        self.repoID = repoID
        self.displayName = displayName
        self.kind = kind
        self.approximateDownloadSize = approximateDownloadSize
        self.peakRAMGB = peakRAMGB
        self.estimatedStorageGB = estimatedStorageGB
        self.offloadRAMNote = offloadRAMNote
        self.note = note
        self.requiredExtra = requiredExtra
        self.isCustom = isCustom
        self.linkedLocalPath = linkedLocalPath
        self.licenseTag = licenseTag
        self.runtimeTag = runtimeTag
        self.datasetNotice = datasetNotice
        self.downloadAllowPatterns = downloadAllowPatterns
        self.downloadRevision = downloadRevision
        self.expectedFileSHA256 = expectedFileSHA256
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        repoID = try c.decode(String.self, forKey: .repoID)
        displayName = try c.decode(String.self, forKey: .displayName)
        kind = try c.decode(LocalModelKind.self, forKey: .kind)
        approximateDownloadSize = try c.decodeIfPresent(String.self, forKey: .approximateDownloadSize) ?? ""
        peakRAMGB = try c.decodeIfPresent(Double.self, forKey: .peakRAMGB) ?? 0
        estimatedStorageGB = try c.decodeIfPresent(Double.self, forKey: .estimatedStorageGB) ?? 0
        offloadRAMNote = try c.decodeIfPresent(String.self, forKey: .offloadRAMNote)
        note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        requiredExtra = try c.decodeIfPresent(WorkerExtra.self, forKey: .requiredExtra) ?? kind.requiredExtra
        isCustom = try c.decodeIfPresent(Bool.self, forKey: .isCustom) ?? false
        linkedLocalPath = try c.decodeIfPresent(String.self, forKey: .linkedLocalPath)
        licenseTag = try c.decodeIfPresent(String.self, forKey: .licenseTag)
        runtimeTag = try c.decodeIfPresent(String.self, forKey: .runtimeTag)
        datasetNotice = try c.decodeIfPresent(String.self, forKey: .datasetNotice)
        downloadRevision = try c.decodeIfPresent(String.self, forKey: .downloadRevision)
        expectedFileSHA256 = try c.decodeIfPresent([String: String].self, forKey: .expectedFileSHA256)
        downloadAllowPatterns = try c.decodeIfPresent([String].self, forKey: .downloadAllowPatterns)
    }

    /// Creates a user-added Hugging Face model entry.
    public static func customHuggingFace(
        repoID: String,
        kind: LocalModelKind,
        peakRAMGB: Double = 0,
        estimatedStorageGB: Double = 0
    ) -> LocalModelSpec {
        let trimmed = repoID.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortName = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        let storageText = estimatedStorageGB > 0
            ? "~\(String(format: "%.1f", estimatedStorageGB)) GB Storage"
            : "Custom HF"
        return LocalModelSpec(
            id: "custom-hf-\(trimmed.lowercased().replacingOccurrences(of: "/", with: "-"))",
            repoID: trimmed,
            displayName: shortName,
            kind: kind,
            approximateDownloadSize: storageText,
            peakRAMGB: peakRAMGB,
            estimatedStorageGB: estimatedStorageGB,
            offloadRAMNote: nil,
            note: "User-added Hugging Face repository",
            requiredExtra: kind.requiredExtra,
            isCustom: true,
            linkedLocalPath: nil
        )
    }

    /// Creates a user-linked local model folder entry verified in place without copying.
    public static func customLocalFolder(
        folderURL: URL,
        kind: LocalModelKind,
        peakRAMGB: Double = 0
    ) -> LocalModelSpec {
        let name = folderURL.lastPathComponent
        let path = folderURL.standardizedFileURL.path
        return LocalModelSpec(
            id: "custom-local-\(abs(path.hashValue))",
            repoID: path,
            displayName: name,
            kind: kind,
            approximateDownloadSize: "Linked Folder",
            peakRAMGB: peakRAMGB,
            estimatedStorageGB: 0,
            offloadRAMNote: nil,
            note: "Linked local directory (verified in place)",
            requiredExtra: kind.requiredExtra,
            isCustom: true,
            linkedLocalPath: path
        )
    }

    /// Newest current local model families only:
    /// Audio STT (Japanese-first anime/general ASR catalog) + Vision OCR & JP->EN (PaddleOCR-VL 1.8, Qwen 3.5, Gemma 4, Qwen 3.8, Qwen 4).
    private static let jpEnTranslatorNote = "Specialized uncensored JP→EN anime translator"

    public static let catalog: [LocalModelSpec] = [
        // Audio STT — Japanese-First Recommendations & Specialized Anime/Galgame ASR
        LocalModelSpec(
            id: "kotoba-whisper-v22",
            repoID: ASRModelCapabilities.kotobaV22RepoID,
            displayName: "Kotoba Whisper v2.2",
            kind: .audioSTT,
            approximateDownloadSize: "~3.0 GB Storage",
            peakRAMGB: 2.0,
            estimatedStorageGB: 3.0,
            offloadRAMNote: "FP16",
            note: "Recommended Japanese Default (allow custom GGML/MLX override)",
            requiredExtra: .audioHF
        ),
        LocalModelSpec(
            id: "whisper-large-v3-turbo",
            repoID: ASRModelCapabilities.whisperLargeV3TurboRepoID,
            displayName: "Whisper Large v3 Turbo (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.6 GB Storage",
            peakRAMGB: 1.6,
            estimatedStorageGB: 1.6,
            note: "Multilingual Fallback",
            requiredExtra: .audio
        ),
        LocalModelSpec(
            id: "anime-whisper",
            repoID: ASRModelCapabilities.animeWhisperRepoID,
            displayName: "Anime Whisper (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.5 GB Storage",
            peakRAMGB: 2.2,
            estimatedStorageGB: 1.5,
            offloadRAMNote: "FP16",
            note: "Anime/Galgame Whisper fine-tune (initial_prompt hard-blocked, VAD ≤ 28 s forced)",
            requiredExtra: .audio
        ),
        LocalModelSpec(
            id: "qwen3-asr-ja-anime-mlx",
            repoID: ASRModelCapabilities.qwen3ASRMLXRepoID,
            displayName: "Qwen3-ASR 1.7B JA Anime (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~4.1 GB Storage",
            peakRAMGB: 4.4,
            estimatedStorageGB: 4.1,
            offloadRAMNote: "BF16",
            note: "Japanese anime and visual novels. Transcribes each subtitle cue on Apple Silicon MLX.",
            requiredExtra: .audio
        ),
        LocalModelSpec(
            id: "haas-ja-v10-mlx",
            repoID: ASRModelCapabilities.haasMLXRepoID,
            displayName: "Haas-ja v1.0 (MLX / Third Intelligence)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.2 GB Storage",
            peakRAMGB: 1.8,
            estimatedStorageGB: 1.2,
            note: "Apple Silicon haas-mlx port (~76× RT; use third-intelligence/Haas-ja-v1.0 on Linux/CUDA LAN)",
            requiredExtra: .audioHaas
        ),
        LocalModelSpec(
            id: "moss-diarize-ja-anime",
            repoID: ASRModelCapabilities.mossDiarizeRepoID,
            displayName: "MOSS Transcribe-Diarize JA Anime (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.8 GB Storage",
            peakRAMGB: 2.5,
            estimatedStorageGB: 1.8,
            offloadRAMNote: "BF16",
            note: "0.9B Japanese Anime joint transcription + speaker diarization (primary or 2nd pass)",
            requiredExtra: .audio
        ),

        LocalModelSpec(
            id: "wavlm-base-plus-sv",
            repoID: wavLMRepoID,
            displayName: "WavLM Base Plus SV",
            kind: .speakerStitching,
            approximateDownloadSize: "~400 MB Storage",
            peakRAMGB: 1.0,
            estimatedStorageGB: 0.4,
            note: "Speaker Stitching across audio chunks. Install the diarization extra for WavLM embeddings.",
            requiredExtra: .diarization
        ),

        // Karaoke models in pipeline order
        LocalModelSpec(
            id: "subroformer-coreml",
            repoID: SubRoformerModelBundle.repositoryID,
            displayName: "SubRoformer 48 kHz (Core ML)",
            kind: .vocalSeparation,
            approximateDownloadSize: "~220 MB Storage",
            peakRAMGB: 1.2,
            estimatedStorageGB: 0.22,
            note: "Native Swift Core ML 4-stem vocal extractor (48 kHz, zero Python deps). Downloads only the Core ML package.",
            requiredExtra: .audio,
            licenseTag: "MIT",
            runtimeTag: "Core ML",
            datasetNotice: "MUSDB18-HQ non-commercial dataset notice: weights and Core ML package are MIT, while upstream training included MUSDB18-HQ (academic/non-commercial dataset terms). Review dataset terms for your intended use.",
            downloadAllowPatterns: SubRoformerModelBundle.downloadAllowPatterns
        ),
        LocalModelSpec(
            id: "karaoke-bs-roformer-anvuew",
            repoID: KaraokeVocalIsolationModel.leadAndBacking.rawValue,
            displayName: "BS-RoFormer Karaoke (anvuew)",
            kind: .vocalSeparation,
            approximateDownloadSize: "~204 MB Storage",
            peakRAMGB: 1.5,
            estimatedStorageGB: 0.21,
            note: "Separates lead vocals from backing harmonies and instruments (44.1 kHz stereo, MLX FP32).",
            requiredExtra: .audio,
            licenseTag: "GPL-3.0",
            runtimeTag: "MLX"
        ),
        LocalModelSpec(
            id: "bs-roformer-karaoke-becruily",
            repoID: KaraokeVocalIsolationModel.leadAndBackingBecruily.rawValue,
            displayName: "BS-RoFormer Karaoke (becruily)",
            kind: .vocalSeparation,
            approximateDownloadSize: "~204 MB Storage",
            peakRAMGB: 1.5,
            estimatedStorageGB: 0.21,
            note: "Alternative lead-vs-backing vocal separator trained by becruily (44.1 kHz stereo, MLX FP32).",
            requiredExtra: .audio,
            licenseTag: "Upstream Terms",
            runtimeTag: "MLX"
        ),
        LocalModelSpec(
            id: "dereverb-bs-roformer-anvuew",
            repoID: KaraokeDereverbModel.bsRoformer.rawValue,
            displayName: "BS-RoFormer De-Reverb (anvuew)",
            kind: .vocalSeparation,
            approximateDownloadSize: "~204 MB Storage",
            peakRAMGB: 1.5,
            estimatedStorageGB: 0.21,
            note: "Optional Stage-2 vocal de-reverb removing hall/echo tails from isolated vocals (SDR 22.5, MLX FP32).",
            requiredExtra: .audio,
            licenseTag: "GPL-3.0",
            runtimeTag: "MLX"
        ),
        LocalModelSpec(
            id: "mel-roformer-kim-vocal-2-mlx",
            repoID: KaraokeVocalIsolationModel.kimVocal2.rawValue,
            displayName: "Mel-RoFormer Kim Vocal 2 (MLX)",
            kind: .vocalSeparation,
            approximateDownloadSize: "~457 MB Storage",
            peakRAMGB: 1.8,
            estimatedStorageGB: 0.46,
            offloadRAMNote: "BF16",
            note: "Default all-voices MLX vocal separator (44.1 kHz stereo, MIT license).",
            requiredExtra: .audio,
            licenseTag: "MIT",
            runtimeTag: "MLX"
        ),
        LocalModelSpec(
            id: "bs-roformer-viperx-ep317",
            repoID: KaraokeVocalIsolationModel.idolAndDuet.rawValue,
            displayName: "BS-RoFormer ViperX ep317 (MLX)",
            kind: .vocalSeparation,
            approximateDownloadSize: "~639 MB Storage",
            peakRAMGB: 2.4,
            estimatedStorageGB: 0.64,
            note: "Full-band vocal extraction tuned for idol groups and duets (SDR 12.98, 44.1 kHz stereo, MLX FP32).",
            requiredExtra: .audio,
            licenseTag: "Upstream Terms",
            runtimeTag: "MLX"
        ),
        LocalModelSpec(
            id: "mms-300m-karaoke-ja-mlx",
            repoID: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            displayName: "MMS-300M Karaoke Aligner (JA)",
            kind: .forcedAlignment,
            approximateDownloadSize: "~1.26 GB Storage",
            peakRAMGB: 2.0,
            estimatedStorageGB: 1.26,
            note: "Default Japanese Romaji/Kana karaoke syllable forced aligner (20 ms stride, trained on raw mixes).",
            requiredExtra: .audio,
            licenseTag: "CC-BY-NC-SA-4.0",
            runtimeTag: "MLX",
            datasetNotice: "Non-commercial license (CC-BY-NC-SA-4.0 fine-tune / CC-BY-NC-4.0 base facebook/mms-300m). Best started on raw mix."
        ),
        LocalModelSpec(
            id: "qwen3-forced-aligner-06b-bf16",
            repoID: KaraokeAlignerModel.qwen3.rawValue,
            displayName: "Qwen3 ForcedAligner 0.6B (MLX)",
            kind: .forcedAlignment,
            approximateDownloadSize: "~1.84 GB Storage",
            peakRAMGB: 2.4,
            estimatedStorageGB: 1.84,
            offloadRAMNote: "BF16",
            note: "Multilingual syllable/word forced aligner across 11 languages (80 ms segment grid, Apache-2.0).",
            requiredExtra: .audio,
            licenseTag: "Apache-2.0",
            runtimeTag: "MLX"
        ),

        LocalModelSpec(
            id: "kugiri-mlx",
            repoID: KaraokeRefinerModel.kugiri.rawValue,
            displayName: "Kugiri Fine-Timing Refiner",
            kind: .forcedAlignment,
            approximateDownloadSize: "~20 MB Storage",
            peakRAMGB: 0.4,
            estimatedStorageGB: 0.02,
            note: "Optional second stage for MMS-300M syllable starts and held note endings.",
            requiredExtra: .audio,
            licenseTag: "CC-BY-NC-SA-4.0",
            runtimeTag: "MLX",
            datasetNotice: "Kugiri weights are licensed for non-commercial use only (CC-BY-NC-SA-4.0).",
            downloadAllowPatterns: [KaraokeRefinerModel.kugiri.checkpointFilename],
            downloadRevision: KaraokeRefinerModel.kugiri.pinnedRevision,
            expectedFileSHA256: [KaraokeRefinerModel.kugiri.checkpointFilename: KaraokeRefinerModel.kugiri.checkpointSHA256]
        ),

        // Vision OCR & JP->EN Local Models — Newest Families Only
        LocalModelSpec(
            id: "paddleocr-vl-18-8bit",
            repoID: "mlx-community/PaddleOCR-VL-1.8-8bit",
            displayName: "PaddleOCR-VL 1.8 (8-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~1.1 GB Storage",
            peakRAMGB: 1.9,
            estimatedStorageGB: 1.1,
            note: "Dedicated 0.9B OCR VLM (< 6 GB budget)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen35-4b-8bit",
            repoID: "mlx-community/Qwen3.5-4B-MLX-8bit",
            displayName: "Qwen 3.5 4B (8-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~5.2 GB Storage",
            peakRAMGB: 6.3,
            estimatedStorageGB: 5.2,
            note: "Recommended for subtitle OCR (6–10 GB budget). 8-bit keeps small text accurate",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen35-9b-6bit",
            repoID: "mlx-community/Qwen3.5-9B-6bit",
            displayName: "Qwen 3.5 9B (6-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~8.2 GB Storage",
            peakRAMGB: 9.8,
            estimatedStorageGB: 8.2,
            note: "Recommended for subtitle OCR (16 GB Macs)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-e4b-4bit",
            repoID: "mlx-community/gemma-4-e4b-it-4bit",
            displayName: "Gemma 4 E4B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~5.2 GB Storage",
            peakRAMGB: 6.5,
            estimatedStorageGB: 5.2,
            note: "Better for translation than OCR. Can misread small or dense subtitles",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-12b-4bit",
            repoID: "mlx-community/gemma-4-12b-it-4bit",
            displayName: "Gemma 4 12B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~7.8 GB Storage",
            peakRAMGB: 9.5,
            estimatedStorageGB: 7.8,
            note: "Better for translation than OCR. Can misread small or dense subtitles",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-26b-a4b-4bit",
            repoID: "mlx-community/gemma-4-26b-a4b-it-4bit",
            displayName: "Gemma 4 26B-A4B MoE (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~15.3 GB Storage",
            peakRAMGB: 17.0,
            estimatedStorageGB: 15.3,
            note: "Fast MoE for translation (18+ GB budget). Can misread small or dense subtitles",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen38-27b-4bit",
            repoID: "mlx-community/Qwen3.8-27B-4bit",
            displayName: "Qwen 3.8 27B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~16.1 GB Storage",
            peakRAMGB: 20.5,
            estimatedStorageGB: 16.1,
            note: "Recommended for subtitle OCR and JP→EN (32 GB Safe Default)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-31b-4bit",
            repoID: "mlx-community/gemma-4-31b-it-4bit",
            displayName: "Gemma 4 31B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~18.5 GB Storage",
            peakRAMGB: 22.2,
            estimatedStorageGB: 18.5,
            note: "Strong JP→EN alternative (32 GB Safe). Can misread small or dense subtitles",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen38-27b-jp-en-4bit",
            repoID: "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit",
            displayName: "Qwen 3.8 27B Heretic JP→EN (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~17.8 GB Storage",
            peakRAMGB: 22.2,
            estimatedStorageGB: 17.8,
            note: "\(jpEnTranslatorNote) (32 GB Macs)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen38-27b-jp-en-5bit",
            repoID: "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit",
            displayName: "Qwen 3.8 27B Heretic JP→EN (5-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~19.4 GB Storage",
            peakRAMGB: 23.8,
            estimatedStorageGB: 19.4,
            note: "\(jpEnTranslatorNote) (36 GB Macs, tight on 32 GB)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen38-27b-jp-en-6bit",
            repoID: "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit",
            displayName: "Qwen 3.8 27B Heretic JP→EN (6-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~22.8 GB Storage",
            peakRAMGB: 27.2,
            estimatedStorageGB: 22.8,
            note: "\(jpEnTranslatorNote) (48 GB Macs)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-31b-jp-en-4bit",
            repoID: "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit",
            displayName: "Gemma 4 31B Heretic JP→EN (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~20.4 GB Storage",
            peakRAMGB: 24.1,
            estimatedStorageGB: 20.4,
            note: "\(jpEnTranslatorNote) (36 GB Macs, or 32 GB in Experimental Mode)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-31b-jp-en-5bit",
            repoID: "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit",
            displayName: "Gemma 4 31B Heretic JP→EN (5-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~22.3 GB Storage",
            peakRAMGB: 26.0,
            estimatedStorageGB: 22.3,
            note: "\(jpEnTranslatorNote) (36 GB Macs)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-31b-jp-en-6bit",
            repoID: "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit",
            displayName: "Gemma 4 31B Heretic JP→EN (6-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~26.1 GB Storage",
            peakRAMGB: 29.8,
            estimatedStorageGB: 26.1,
            note: "\(jpEnTranslatorNote) (48 GB Macs)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen4-35b-a3b-oq3e",
            repoID: "mlx-community/Qwen4-35B-A3B-oQ3e-mtp",
            displayName: "Qwen 4 35B-A3B (oQ3e)",
            kind: .visionLLM,
            approximateDownloadSize: "~28.5 GB Storage",
            peakRAMGB: 33.0,
            estimatedStorageGB: 28.5,
            offloadRAMNote: "~18.1 GB via oMLX offload",
            note: "33.0 GB RAM (~18.1 GB via oMLX SSD offload)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen4-35b-a3b-oq6e",
            repoID: "mlx-community/Qwen4-35B-A3B-oQ6e-mtp",
            displayName: "Qwen 4 35B-A3B (oQ6e)",
            kind: .visionLLM,
            approximateDownloadSize: "~44.0 GB Storage",
            peakRAMGB: 46.0,
            estimatedStorageGB: 44.0,
            note: "High-precision Qwen 4 MoE (64 GB+ Macs)",
            requiredExtra: .mlxVLM
        ),
    ]

    /// Replacements for built-in repositories that were removed from the catalog or renamed.
    /// `mlx-community` never published a 6-bit Qwen 3.8 27B, so every download of it failed with HTTP 401.
    static let retiredRepositories: [String: String] = [
        "mlx-community/Qwen3.8-27B-6bit": "mlx-community/Qwen3.8-27B-4bit",
        // Renamed on Hugging Face. The weights are the same, so a saved choice follows the new name.
        "mobiusNT/Qwen3.8-27B-JP-EN-Translator-MLX-6bit":
            "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit",
        "mobiusNT/Gemma-4-31B-JP-EN-Translator-MLX-5bit":
            "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit",
        "mobiusNT/Gemma-4-31B-JP-EN-Translator-MLX-6bit":
            "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit",
        // 18i / 20n-QA4: the same speech models, converted for MLX.
        "litagin/anime-whisper": ASRModelCapabilities.animeWhisperRepoID,
        ASRModelCapabilities.mossDiarizeServerModelID: ASRModelCapabilities.mossDiarizeRepoID,
        ASRModelCapabilities.retiredQwen3ASRHFRepoID: ASRModelCapabilities.qwen3ASRMLXRepoID,
    ]

    public static var audioCatalog: [LocalModelSpec] {
        catalog.filter { $0.kind == .audioSTT }
    }

    /// The 8 confirmed v1.3.0 vocal separation, de-reverb, and forced alignment models.
    public static var vocalAndAlignmentCatalog: [LocalModelSpec] {
        catalog.filter { $0.kind == .vocalSeparation || $0.kind == .forcedAlignment }
    }

    /// Fine-tuned for one job: translating Japanese dialogue and signs into English.
    public var isJapaneseTranslator: Bool { repoID.contains("Japanese-to-English-Translator") }

    public static var visionCatalog: [LocalModelSpec] {
        catalog.filter { $0.kind == .visionLLM }
    }

    /// Built-in models offered for Local LLM stages. Excludes architectures the locked `mlx-lm` cannot load.
    public static var localLLMCatalog: [LocalModelSpec] {
        visionCatalog.filter { LocalLLMSupport.supports($0.repoID) }
    }
}

/// Disk-usage and verification snapshot for one cached or linked local model.
public struct LocalModelStatus: Identifiable, Equatable, Sendable {
    public var spec: LocalModelSpec
    public var directoryURL: URL
    public var presence: LocalModelPresence
    public var sizeBytes: Int64
    public var fileCount: Int
    public var hasCTranslateWeights = false

    public var id: String { spec.id }

    public var formattedSize: String {
        ModelCacheScanner.formatByteCount(sizeBytes)
    }

    public init(
        spec: LocalModelSpec,
        directoryURL: URL,
        presence: LocalModelPresence,
        sizeBytes: Int64,
        fileCount: Int
    ) {
        self.spec = spec
        self.directoryURL = directoryURL
        self.presence = presence
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
    }
}

/// Pure filesystem scanner that computes disk usage and verification state for cached
/// and in-place linked local model directories.
public enum ModelCacheScanner: Sendable {
    /// Supply a completed scan to a synchronous manager update without repeating I/O.
    /// Task-local scope keeps results private to that update, including on a shared executor.
    package struct Snapshot: Sendable {
        let root: URL
        let volume: VolumeStorageInfo
        let statuses: [LocalModelSpec: LocalModelStatus]

        package init(root: URL, models: [LocalModelSpec]) {
            self.root = root
            volume = ModelCacheScanner.inspectVolume(for: root)
            var results: [LocalModelSpec: LocalModelStatus] = [:]
            for spec in models where !Task.isCancelled {
                results[spec] = ModelCacheScanner.scan(spec: spec, rootDirectory: root)
            }
            statuses = results
        }
    }

    @TaskLocal private static var preparedScan: Snapshot?

    package static func withPreparedScan(_ snapshot: Snapshot, _ update: () -> Void) {
        $preparedScan.withValue(snapshot, operation: update)
    }

    private static let weightExtensions: Set<String> = ["safetensors", "npz", "bin", "gguf"]
    private static let partialExtensions: Set<String> = ["incomplete", "part", "tmp", "download"]

    public static func scanAll(
        models: [LocalModelSpec] = LocalModelSpec.catalog,
        rootDirectory: URL = AppConstants.modelsDirectory()
    ) -> [LocalModelStatus] {
        models.map { scan(spec: $0, rootDirectory: rootDirectory) }
    }

    public static func scan(
        spec: LocalModelSpec,
        rootDirectory: URL = AppConstants.modelsDirectory()
    ) -> LocalModelStatus {
        if let preparedScan, preparedScan.root == rootDirectory, let status = preparedScan.statuses[spec] {
            return status
        }
        let dirURL: URL
        if let linkedPath = spec.linkedLocalPath, !linkedPath.isEmpty {
            dirURL = URL(fileURLWithPath: linkedPath, isDirectory: true)
        } else {
            dirURL = rootDirectory.appending(path: spec.directoryName, directoryHint: .isDirectory)
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else {
            return LocalModelStatus(
                spec: spec,
                directoryURL: dirURL,
                presence: .notDownloaded,
                sizeBytes: 0,
                fileCount: 0
            )
        }

        var snapshot = dirURL
        if spec.usesHubCache {
            guard let revision = spec.downloadRevision ?? (try? String(contentsOf: dirURL.appending(path: "refs/main"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)),
                  revision.count == 40, revision.allSatisfy(\.isHexDigit) else {
                return LocalModelStatus(spec: spec, directoryURL: dirURL, presence: .incomplete, sizeBytes: 0, fileCount: 0)
            }
            snapshot = dirURL.appending(path: "snapshots/" + revision)
        }
        guard let enumerator = fm.enumerator(
            at: snapshot,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return LocalModelStatus(
                spec: spec,
                directoryURL: dirURL,
                presence: .incomplete,
                sizeBytes: 0,
                fileCount: 0
            )
        }

        var totalBytes: Int64 = 0
        var fileCount = 0
        var files: Set<String> = []
        var requiredShards: Set<String> = []
        var hasPartialMarker = false

        for case let fileURL as URL in enumerator {
            if Task.isCancelled { hasPartialMarker = true; break }
            let resolved = (try? fileURL.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
                ? fileURL.resolvingSymlinksInPath() : fileURL
            guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            totalBytes += size
            fileCount += 1

            let name = fileURL.lastPathComponent.lowercased()
            let ext = fileURL.pathExtension.lowercased()
            if partialExtensions.contains(ext) { hasPartialMarker = true }
            guard enumerator.level == 1, size > 0 else { continue }
            files.insert(name)
            if name.hasSuffix(".safetensors.index.json") || name == "pytorch_model.bin.index.json" {
                struct Index: Decodable {
                    let weightMap: [String: String]
                    enum CodingKeys: String, CodingKey { case weightMap = "weight_map" }
                }
                guard size <= 8_388_608, let data = try? Data(contentsOf: resolved),
                      let index = try? JSONDecoder().decode(Index.self, from: data), !index.weightMap.isEmpty else {
                    hasPartialMarker = true
                    continue
                }
                requiredShards.formUnion(index.weightMap.values.map { $0.lowercased() })
            }
        }

        let hasConfig: Bool
        let hasWeights: Bool
        if let hashes = spec.expectedFileSHA256, !hashes.isEmpty {
            hasConfig = true // The joint checkpoint carries its configuration in the header.
            hasWeights = hashes.allSatisfy { name, hash in
                guard name.hasSuffix(".safetensors"), !name.contains("/"), files.contains(name.lowercased()) else { return false }
                let file = snapshot.appending(path: name).resolvingSymlinksInPath()
                guard file.path.hasPrefix(dirURL.resolvingSymlinksInPath().path + "/") else { return false }
                return matchesSHA256(file, expected: hash)
            }
        } else if spec.isCoreMLPackage {
            let coreMLBundlePresent = SubRoformerModelBundle.locate(in: snapshot) != nil
            hasConfig = coreMLBundlePresent
            hasWeights = coreMLBundlePresent
        } else {
            let hasYAMLConfig = spec.kind == .vocalSeparation && files.contains { $0.hasSuffix(".yaml") || $0.hasSuffix(".yml") }
            hasConfig = files.contains("config.json") || hasYAMLConfig
            hasWeights = files.contains { name in
                guard let ext = name.split(separator: ".").last, weightExtensions.contains(String(ext)) else { return false }
                if name.contains("-of-") { return requiredShards.contains(name) }
                return true
            } && requiredShards.isSubset(of: files)
        }
        let validSpeakerModel = spec.kind != .speakerStitching || (files.contains("preprocessor_config.json")
            && !files.isDisjoint(with: ["pytorch_model.bin", "model.safetensors"]))
        let hasRequiredFiles = spec.requiredFiles.allSatisfy { !files.isDisjoint(with: $0) }
        let presence: LocalModelPresence
        if fileCount == 0 || totalBytes == 0 {
            presence = .notDownloaded
        } else if hasConfig && hasWeights && hasRequiredFiles && validSpeakerModel && !hasPartialMarker {
            presence = .verified
        } else {
            presence = .incomplete
        }

        var status = LocalModelStatus(
            spec: spec,
            directoryURL: dirURL,
            presence: presence,
            sizeBytes: totalBytes,
            fileCount: fileCount
        )
        status.hasCTranslateWeights = files.contains("model.bin")
        return status
    }

    private static func matchesSHA256(_ file: URL, expected: String) -> Bool {
        do {
            let input = try FileHandle(forReadingFrom: file)
            defer { try? input.close() }
            var hash = SHA256()
            while let data = try input.read(upToCount: 1 << 20), !data.isEmpty {
                try Task.checkCancellation()
                hash.update(data: data)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined() == expected.lowercased()
        } catch {
            return false
        }
    }

    public static func formatByteCount(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        return formatter.string(fromByteCount: bytes)
    }

    /// Inspects availability, mount kind, and free disk capacity on the volume backing `directory`
    /// (supporting default Application Support, external drives, and mounted SMB/NFS NAS shares under `/Volumes/...`).
    public static func inspectVolume(for directory: URL) -> VolumeStorageInfo {
        if let preparedScan, preparedScan.root == directory { return preparedScan.volume }
        let standardized = directory.standardizedFileURL
        let path = standardized.path
        let fm = FileManager.default

        // If targeting /Volumes/<ShareName>/..., confirm the mount root itself exists before climbing to /.
        if path.hasPrefix("/Volumes/") {
            let parts = path.split(separator: "/")
            if parts.count >= 2 {
                let mountRoot = "/Volumes/\(parts[1])"
                var isDir: ObjCBool = false
                if !fm.fileExists(atPath: mountRoot, isDirectory: &isDir) || !isDir.boolValue {
                    return VolumeStorageInfo(
                        path: path,
                        volumeName: String(parts[1]),
                        isAvailable: false,
                        isExternalOrNetwork: true,
                        availableBytes: nil,
                        totalBytes: nil
                    )
                }
            }
        }

        // Walk up until we find an existing ancestor directory whose volume metrics can be queried.
        var probeURL = standardized
        while !fm.fileExists(atPath: probeURL.path) {
            let parent = probeURL.deletingLastPathComponent()
            if parent.path == probeURL.path { break }
            probeURL = parent
        }

        guard fm.fileExists(atPath: probeURL.path) else {
            return VolumeStorageInfo(
                path: path,
                volumeName: standardized.lastPathComponent,
                isAvailable: false,
                isExternalOrNetwork: path.hasPrefix("/Volumes/"),
                availableBytes: nil,
                totalBytes: nil
            )
        }

        let resolvedURL = probeURL.resolvingSymlinksInPath()
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey,
            .volumeTotalCapacityKey,
            .volumeIsLocalKey,
            .volumeIsRemovableKey,
        ]
        let values = try? resolvedURL.resourceValues(forKeys: keys)
        let fsAttrs = try? fm.attributesOfFileSystem(forPath: resolvedURL.path)
        let fsFree = (fsAttrs?[.systemFreeSize] as? NSNumber)?.int64Value
        let fsTotal = (fsAttrs?[.systemSize] as? NSNumber)?.int64Value
        let availImportant = values?.volumeAvailableCapacityForImportantUsage.flatMap { $0 > 0 ? $0 : nil }
        let availRegular = values?.volumeAvailableCapacity.map(Int64.init).flatMap { $0 > 0 ? $0 : nil }
        let available = availImportant ?? availRegular ?? fsFree
        let total = values?.volumeTotalCapacity.map(Int64.init).flatMap { $0 > 0 ? $0 : nil } ?? fsTotal
        let isLocal = values?.volumeIsLocal ?? true
        let isRemovable = values?.volumeIsRemovable ?? false
        let volumeName = values?.volumeName ?? resolvedURL.lastPathComponent

        return VolumeStorageInfo(
            path: path,
            volumeName: volumeName,
            isAvailable: true,
            isExternalOrNetwork: !isLocal || isRemovable || path.hasPrefix("/Volumes/"),
            availableBytes: available,
            totalBytes: total
        )
    }

    /// Runs the worker's `model_download` module via `uv run` to download a Hugging Face repo snapshot locally.
    /// Run it from the worker runtime directory. The module loads from `src/`, so no installed extras are needed.
    public static func downloadCommandArguments(
        spec: LocalModelSpec,
        destinationDirectory: URL
    ) -> [String] {
        let code = """
        import sys
        sys.path.insert(0, "src")
        from multi_lock_on_system_worker.model_download import cli
        sys.exit(cli())
        """
        var arguments = ["run", "--no-sync", "--with", "huggingface-hub", "python", "-c", code,
                         spec.repoID, destinationDirectory.path, spec.usesHubCache ? "hub" : "directory"]
        if let revision = spec.downloadRevision { arguments += ["--revision", revision] }
        if let patterns = spec.downloadAllowPatterns, !patterns.isEmpty {
            arguments += ["--allow_patterns"] + patterns
        }
        for (name, digest) in (spec.expectedFileSHA256 ?? [:]).sorted(by: { $0.key < $1.key }) {
            arguments += ["--expected_file_sha256", name, digest]
        }
        return arguments
    }
}
