import Foundation

// MARK: - 19p 30-Second Vocal Separation Shootout Engine (Pure Swift Kit)

/// Dry vs. residual audio quality metrics matching `worker/vocal_isolation.py:compute_dry_residual_metrics`.
public struct VocalShootoutMetrics: Equatable, Codable, Sendable {
    public var rawRms: Double
    public var dryRms: Double
    public var residualRms: Double
    public var rawRmsDb: Double
    public var dryRmsDb: Double
    public var residualRmsDb: Double
    public var dryToResidualSnrDb: Double
    public var vocalRetentionRatio: Double
    public var clippingSampleCount: Int

    public init(
        rawRms: Double,
        dryRms: Double,
        residualRms: Double,
        rawRmsDb: Double,
        dryRmsDb: Double,
        residualRmsDb: Double,
        dryToResidualSnrDb: Double,
        vocalRetentionRatio: Double,
        clippingSampleCount: Int
    ) {
        self.rawRms = rawRms
        self.dryRms = dryRms
        self.residualRms = residualRms
        self.rawRmsDb = rawRmsDb
        self.dryRmsDb = dryRmsDb
        self.residualRmsDb = residualRmsDb
        self.dryToResidualSnrDb = dryToResidualSnrDb
        self.vocalRetentionRatio = vocalRetentionRatio
        self.clippingSampleCount = clippingSampleCount
    }

    /// Computes identical RMS, dBFS, dry-to-residual SNR, retention ratio, and clipping count in pure Swift
    /// for native Core ML `SubRoformer` entries.
    public static func compute(
        rawLeft: [Float],
        rawRight: [Float],
        dryLeft: [Float],
        dryRight: [Float]
    ) -> VocalShootoutMetrics {
        let count = min(min(rawLeft.count, rawRight.count), min(dryLeft.count, dryRight.count))
        guard count > 0 else {
            return VocalShootoutMetrics(
                rawRms: 0, dryRms: 0, residualRms: 0,
                rawRmsDb: -120, dryRmsDb: -120, residualRmsDb: -120,
                dryToResidualSnrDb: 0, vocalRetentionRatio: 0, clippingSampleCount: 0
            )
        }

        var rawSq = 0.0
        var drySq = 0.0
        var resSq = 0.0
        var clips = 0

        for i in 0..<count {
            let rl = Double(rawLeft[i])
            let rr = Double(rawRight[i])
            let dl = Double(dryLeft[i])
            let dr = Double(dryRight[i])
            let resL = rl - dl
            let resR = rr - dr
            rawSq += rl * rl + rr * rr
            drySq += dl * dl + dr * dr
            resSq += resL * resL + resR * resR
            if abs(dl) >= 0.999 { clips += 1 }
            if abs(dr) >= 0.999 { clips += 1 }
        }

        let denom = Double(count * 2)
        let rawRms = sqrt(rawSq / denom)
        let dryRms = sqrt(drySq / denom)
        let resRms = sqrt(resSq / denom)
        let eps = 1e-12

        func toDb(_ v: Double) -> Double {
            (20.0 * log10(max(v, eps)) * 1000.0).rounded() / 1000.0
        }
        let snrDb = (20.0 * log10(max(dryRms, eps) / max(resRms, eps)) * 1000.0).rounded() / 1000.0
        let retention = rawRms > eps ? ((dryRms / max(rawRms, eps)) * 10_000.0).rounded() / 10_000.0 : 0.0

        return VocalShootoutMetrics(
            rawRms: (rawRms * 1_000_000.0).rounded() / 1_000_000.0,
            dryRms: (dryRms * 1_000_000.0).rounded() / 1_000_000.0,
            residualRms: (resRms * 1_000_000.0).rounded() / 1_000_000.0,
            rawRmsDb: toDb(rawRms),
            dryRmsDb: toDb(dryRms),
            residualRmsDb: toDb(resRms),
            dryToResidualSnrDb: snrDb,
            vocalRetentionRatio: retention,
            clippingSampleCount: clips
        )
    }

    public init?(from entry: WorkerVocalShootoutEntry) {
        guard let rawRms = entry.rawRms,
              let dryRms = entry.dryRms,
              let residualRms = entry.residualRms,
              let rawRmsDb = entry.rawRmsDb,
              let dryRmsDb = entry.dryRmsDb,
              let residualRmsDb = entry.residualRmsDb,
              let snr = entry.dryToResidualSnrDb,
              let retention = entry.vocalRetentionRatio
        else { return nil }
        self.init(
            rawRms: rawRms,
            dryRms: dryRms,
            residualRms: residualRms,
            rawRmsDb: rawRmsDb,
            dryRmsDb: dryRmsDb,
            residualRmsDb: residualRmsDb,
            dryToResidualSnrDb: snr,
            vocalRetentionRatio: retention,
            clippingSampleCount: entry.clippingSampleCount ?? 0
        )
    }
}

/// Selectable vocal separator candidate for the 30-second Vocal Separation Shootout.
public struct VocalShootoutCandidate: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let vocalModel: KaraokeVocalIsolationModel
    public let dereverbModel: KaraokeDereverbModel?

    public var isNativeCoreML: Bool { vocalModel == .fourStems }
    public var runtimeBadge: String { isNativeCoreML ? (dereverbModel == nil ? "Core ML" : "Core ML + MLX") : "MLX" }

    public var label: String {
        if let dereverbModel {
            return "\(vocalModel.title) + \(dereverbModel.title)"
        }
        return vocalModel.title
    }

    public var repositoryID: String { vocalModel.repository ?? "" }

    public init(vocalModel: KaraokeVocalIsolationModel, dereverbModel: KaraokeDereverbModel? = nil) {
        self.vocalModel = vocalModel
        self.dereverbModel = dereverbModel
        let suffix = dereverbModel.map { "+\($0.rawValue)" } ?? ""
        self.id = "\(vocalModel.rawValue)\(suffix)"
    }

    public static func allCandidates(includeDereverb: Bool = false) -> [VocalShootoutCandidate] {
        let dereverb: KaraokeDereverbModel? = includeDereverb ? .bsRoformer : nil
        return KaraokeVocalIsolationModel.allCases
            .filter { $0 != .rawMix }
            .map { VocalShootoutCandidate(vocalModel: $0, dereverbModel: dereverb) }
    }
}

/// Unified benchmark row combining native Core ML `SubRoformer` and Python worker MLX results.
public struct VocalShootoutEntryResult: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let vocalModel: KaraokeVocalIsolationModel?
    public let modelRepoID: String
    public let dereverbModel: KaraokeDereverbModel?
    public let runtimeBadge: String
    public let isOK: Bool
    public let dryClipPath: String?
    public let elapsedSeconds: Double
    public let peakRssBytes: Int64
    public let peakMetalBytes: Int64
    public let metrics: VocalShootoutMetrics?
    public let usedNativeCoreML: Bool
    public let memoryReleased: Bool
    public let warnings: [String]
    public let error: String?

    public init(
        id: String,
        label: String,
        vocalModel: KaraokeVocalIsolationModel?,
        modelRepoID: String,
        dereverbModel: KaraokeDereverbModel?,
        runtimeBadge: String,
        isOK: Bool,
        dryClipPath: String?,
        elapsedSeconds: Double,
        peakRssBytes: Int64,
        peakMetalBytes: Int64,
        metrics: VocalShootoutMetrics?,
        usedNativeCoreML: Bool,
        memoryReleased: Bool,
        warnings: [String] = [],
        error: String? = nil
    ) {
        self.id = id
        self.label = label
        self.vocalModel = vocalModel
        self.modelRepoID = modelRepoID
        self.dereverbModel = dereverbModel
        self.runtimeBadge = runtimeBadge
        self.isOK = isOK
        self.dryClipPath = dryClipPath
        self.elapsedSeconds = elapsedSeconds
        self.peakRssBytes = peakRssBytes
        self.peakMetalBytes = peakMetalBytes
        self.metrics = metrics
        self.usedNativeCoreML = usedNativeCoreML
        self.memoryReleased = memoryReleased
        self.warnings = warnings
        self.error = error
    }

    public init(from workerEntry: WorkerVocalShootoutEntry, candidate: VocalShootoutCandidate? = nil) {
        let matchedModel = candidate?.vocalModel ?? KaraokeVocalIsolationModel(rawValue: workerEntry.model)
        let matchedDereverb = candidate?.dereverbModel ?? workerEntry.dereverbModel.flatMap(KaraokeDereverbModel.init(rawValue:))
        let isSub = matchedModel == .fourStems || workerEntry.usedSubRoformerCache
        self.init(
            id: candidate?.id ?? workerEntry.id,
            label: candidate?.label ?? workerEntry.label,
            vocalModel: matchedModel,
            modelRepoID: workerEntry.model,
            dereverbModel: matchedDereverb,
            runtimeBadge: isSub ? (matchedDereverb == nil ? "Core ML" : "Core ML + MLX") : "MLX",
            isOK: workerEntry.isOK,
            dryClipPath: workerEntry.dryClipPath,
            elapsedSeconds: workerEntry.elapsedSeconds,
            peakRssBytes: workerEntry.peakRssBytes,
            peakMetalBytes: workerEntry.peakMetalBytes,
            metrics: VocalShootoutMetrics(from: workerEntry),
            usedNativeCoreML: isSub,
            memoryReleased: workerEntry.memoryReleased,
            warnings: workerEntry.warnings,
            error: workerEntry.error
        )
    }

    public static func fromNativeSubRoformer(
        candidate: VocalShootoutCandidate,
        result: SubRoformerSeparationResult
    ) -> VocalShootoutEntryResult {
        VocalShootoutEntryResult(
            id: candidate.id,
            label: candidate.label,
            vocalModel: .fourStems,
            modelRepoID: SubRoformerModelBundle.repositoryID,
            dereverbModel: nil,
            runtimeBadge: "Core ML",
            isOK: true,
            dryClipPath: result.outputWavURL.path,
            elapsedSeconds: result.elapsedSeconds,
            peakRssBytes: result.peakRssBytes,
            peakMetalBytes: 0,
            metrics: result.metrics,
            usedNativeCoreML: true,
            memoryReleased: true
        )
    }

    public var formattedElapsed: String {
        String(format: "%.2f s", elapsedSeconds)
    }

    public var formattedPeakRSS: String {
        peakRssBytes > 0 ? ModelCacheScanner.formatByteCount(peakRssBytes) : "—"
    }

    public var formattedPeakMetal: String {
        if peakMetalBytes > 0 {
            return ModelCacheScanner.formatByteCount(peakMetalBytes)
        }
        return usedNativeCoreML ? "Core ML GPU" : "—"
    }

    public var formattedSNR: String {
        guard let snr = metrics?.dryToResidualSnrDb else { return "—" }
        return String(format: "%+.1f dB", snr)
    }

    public var formattedDryRMS: String {
        guard let db = metrics?.dryRmsDb else { return "—" }
        return String(format: "%.1f dBFS", db)
    }

    public var formattedResidualRMS: String {
        guard let db = metrics?.residualRmsDb else { return "—" }
        return String(format: "%.1f dBFS", db)
    }

    public var formattedRetention: String {
        guard let ratio = metrics?.vocalRetentionRatio else { return "—" }
        return String(format: "%.0f%%", ratio * 100.0)
    }
}

/// Aggregated 30-second vocal separation benchmark report ready for A/B audition & inspection.
public struct VocalShootoutReport: Equatable, Sendable {
    public let rawClipPath: String
    public let windowStartMs: Int
    public let windowEndMs: Int
    public let durationSeconds: Double
    public let sampleRate: Int
    public let entries: [VocalShootoutEntryResult]

    public init(
        rawClipPath: String,
        windowStartMs: Int,
        windowEndMs: Int,
        durationSeconds: Double,
        sampleRate: Int,
        entries: [VocalShootoutEntryResult]
    ) {
        self.rawClipPath = rawClipPath
        self.windowStartMs = windowStartMs
        self.windowEndMs = windowEndMs
        self.durationSeconds = durationSeconds
        self.sampleRate = sampleRate
        self.entries = entries
    }

    public var completedEntries: [VocalShootoutEntryResult] {
        entries.filter { $0.isOK && $0.dryClipPath != nil }
    }

    public var fastestEntryID: String? {
        completedEntries.min { $0.elapsedSeconds < $1.elapsedSeconds }?.id
    }

    public var highestSNREntryID: String? {
        completedEntries
            .compactMap { entry -> (String, Double)? in
                guard let snr = entry.metrics?.dryToResidualSnrDb else { return nil }
                return (entry.id, snr)
            }
            .max { $0.1 < $1.1 }?.0
    }
}
