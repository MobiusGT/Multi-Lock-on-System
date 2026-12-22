import Foundation

/// Script filter applied during the fast full-episode Typeset & Missing-Text Sweep so raw in-world
/// Japanese signs can be ignored cleanly when extracting English burned-in subtitles.
public enum TypesetScriptFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case latinOnly = "latin_only"
    case anyScript = "any_script"
    case cjkOnly = "cjk_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .latinOnly: "Latin / English Only"
        case .anyScript: "All Scripts"
        case .cjkOnly: "CJK / Kana Only"
        }
    }
}

/// Evaluates whether a Vision OCR hit from the full-frame Typeset Sweep passes the configured script filter.
public enum TypesetSweepFilter: Sendable {
    public static func passesScriptFilter(_ text: String, filter: TypesetScriptFilter) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }

        var latinLetters = 0
        var cjkScalars = 0
        var digits = 0

        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if (v >= 0x0041 && v <= 0x005A)
                || (v >= 0x0061 && v <= 0x007A)
                || (v >= 0x00C0 && v <= 0x024F)
            {
                latinLetters += 1
            } else if (v >= 0x3040 && v <= 0x30FF) // Hiragana & Katakana
                || (v >= 0x4E00 && v <= 0x9FFF)    // CJK Unified Ideographs
                || (v >= 0x3400 && v <= 0x4DBF)    // CJK Extension A
                || (v >= 0xAC00 && v <= 0xD7AF)    // Hangul Syllables
            {
                cjkScalars += 1
            } else if v >= 0x0030 && v <= 0x0039 {
                digits += 1
            }
        }

        switch filter {
        case .latinOnly:
            // Require at least 2 Latin letters so pure-CJK in-world signs and stray punctuation are ignored.
            return latinLetters >= 2
        case .cjkOnly:
            return cjkScalars >= 1
        case .anyScript:
            return (latinLetters + cjkScalars + digits) >= 2
        }
    }
}

/// One spatial text observation detected during the sparse full-frame Typeset Sweep.
public struct TypesetBoxObservation: Equatable, Sendable {
    public var timestampMs: Int
    public var text: String
    public var confidence: Double
    /// Top-left normalized full-frame screen bounds (`0.0...1.0`).
    public var boundingBox: NormalizedRect

    public init(
        timestampMs: Int,
        text: String,
        confidence: Double = 1.0,
        boundingBox: NormalizedRect
    ) {
        self.timestampMs = timestampMs
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox.clamped(minimum: 0.01)
    }
}

/// Surviving persistent typeset / floating-text candidate ready for boundary refinement & Stage 2 OCR.
public struct TypesetCandidateCue: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var startBracketLowMs: Int
    public var endBracketHighMs: Int
    public var typesetBounds: NormalizedRect
    public var representativeText: String
    public var confidence: Double
    public var hitCount: Int

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        startBracketLowMs: Int,
        endBracketHighMs: Int,
        typesetBounds: NormalizedRect,
        representativeText: String,
        confidence: Double,
        hitCount: Int
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.startBracketLowMs = startBracketLowMs
        self.endBracketHighMs = endBracketHighMs
        self.typesetBounds = typesetBounds
        self.representativeText = representativeText
        self.confidence = confidence
        self.hitCount = hitCount
    }
}

/// Clusters spatially overlapping Typeset Sweep hits across consecutive sampled frames,
/// dropping single-frame flashes and padding surviving bounding boxes for clean Stage 2 crops.
public enum TypesetSweepClusterer: Sendable {
    public static func intersectionOverUnion(_ lhs: NormalizedRect, _ rhs: NormalizedRect) -> Double {
        let interLeft = max(lhs.x, rhs.x)
        let interTop = max(lhs.y, rhs.y)
        let interRight = min(lhs.maxX, rhs.maxX)
        let interBottom = min(lhs.maxY, rhs.maxY)
        let interW = max(0.0, interRight - interLeft)
        let interH = max(0.0, interBottom - interTop)
        let interArea = interW * interH
        guard interArea > 0 else { return 0 }
        let unionArea = (lhs.width * lhs.height) + (rhs.width * rhs.height) - interArea
        return unionArea > 0 ? (interArea / unionArea) : 0
    }

    public static func paddedCropBounds(for box: NormalizedRect, padX: Double = 0.03, padY: Double = 0.035) -> NormalizedRect {
        let left = max(0.0, box.x - padX)
        let top = max(0.0, box.y - padY)
        let right = min(1.0, box.maxX + padX)
        let bottom = min(1.0, box.maxY + padY)
        return NormalizedRect(
            x: left,
            y: top,
            width: max(NormalizedRect.minimumDimension, right - left),
            height: max(NormalizedRect.minimumDimension, bottom - top)
        ).clamped()
    }

    /// Clusters chronologically ordered observations across full-frame sweep samples.
    /// Drops single-frame flashes (`hitCount < minConsecutiveHits`, default `2`).
    public static func cluster(
        observations: [TypesetBoxObservation],
        stepIntervalMs: Int = 1000,
        minConsecutiveHits: Int = 2,
        maxGapMultiplier: Double = 2.2
    ) -> [TypesetCandidateCue] {
        guard !observations.isEmpty else { return [] }
        let safeStep = max(100, stepIntervalMs)
        let maxGapMs = Int((Double(safeStep) * maxGapMultiplier).rounded())
        let ordered = observations.sorted { $0.timestampMs < $1.timestampMs }

        struct Track {
            var timestamps: [Int]
            var unionBox: NormalizedRect
            var representativeText: String
            var bestScore: Double
            var confidenceSum: Double
        }

        var active: [Track] = []
        var finished: [Track] = []

        func matches(_ track: Track, _ obs: TypesetBoxObservation) -> Bool {
            guard let lastTs = track.timestamps.last, (obs.timestampMs - lastTs) <= maxGapMs else {
                return false
            }
            let iou = intersectionOverUnion(track.unionBox, obs.boundingBox)
            let textSim = CueClusterer.textSimilarity(track.representativeText, obs.text)
            if iou >= 0.25 && textSim >= 0.45 { return true }
            if textSim >= 0.72 {
                // Allow slightly drifting signs/titles when centers stay close
                let dx = abs((track.unionBox.x + track.unionBox.width / 2) - (obs.boundingBox.x + obs.boundingBox.width / 2))
                let dy = abs((track.unionBox.y + track.unionBox.height / 2) - (obs.boundingBox.y + obs.boundingBox.height / 2))
                return dx <= 0.15 && dy <= 0.12
            }
            return false
        }

        func union(_ a: NormalizedRect, _ b: NormalizedRect) -> NormalizedRect {
            let left = min(a.x, b.x)
            let top = min(a.y, b.y)
            let right = max(a.maxX, b.maxX)
            let bottom = max(a.maxY, b.maxY)
            return NormalizedRect(x: left, y: top, width: right - left, height: bottom - top).clamped(minimum: 0.01)
        }

        for obs in ordered {
            // Retire stale tracks first.
            var remaining: [Track] = []
            for track in active {
                if let lastTs = track.timestamps.last, (obs.timestampMs - lastTs) > maxGapMs {
                    finished.append(track)
                } else {
                    remaining.append(track)
                }
            }
            active = remaining

            if let matchIdx = active.firstIndex(where: { matches($0, obs) }) {
                var track = active[matchIdx]
                if track.timestamps.last != obs.timestampMs {
                    track.timestamps.append(obs.timestampMs)
                }
                track.unionBox = union(track.unionBox, obs.boundingBox)
                track.confidenceSum += obs.confidence
                let score = obs.confidence * Double(obs.text.count)
                if score > track.bestScore {
                    track.bestScore = score
                    track.representativeText = obs.text
                }
                active[matchIdx] = track
            } else {
                active.append(
                    Track(
                        timestamps: [obs.timestampMs],
                        unionBox: obs.boundingBox,
                        representativeText: obs.text,
                        bestScore: obs.confidence * Double(obs.text.count),
                        confidenceSum: obs.confidence
                    )
                )
            }
        }
        finished.append(contentsOf: active)

        let minHits = max(1, minConsecutiveHits)
        return finished
            .filter { $0.timestamps.count >= minHits }
            .map { track in
                let firstMs = track.timestamps.first ?? 0
                let lastMs = track.timestamps.last ?? firstMs
                let startLow = max(0, firstMs - safeStep)
                let endHigh = lastMs + safeStep
                let avgConf = track.confidenceSum / Double(max(1, track.timestamps.count))
                return TypesetCandidateCue(
                    startMs: firstMs,
                    endMs: max(firstMs + safeStep / 2, lastMs + safeStep / 2),
                    startBracketLowMs: startLow,
                    endBracketHighMs: endHigh,
                    typesetBounds: paddedCropBounds(for: track.unionBox),
                    representativeText: track.representativeText,
                    confidence: min(1.0, avgConf),
                    hitCount: track.timestamps.count
                )
            }
            .sorted { $0.startMs < $1.startMs }
    }

    /// Drops Typeset Sweep candidates that duplicate an already-detected Bottom/Top cue (for example,
    /// when a tall multi-line bottom subtitle auto-expanded slightly above the default `bottomZone`).
    public static func deduplicate(
        candidates: [TypesetCandidateCue],
        against existingCues: [CachedStage1Cue]
    ) -> [TypesetCandidateCue] {
        guard !existingCues.isEmpty else { return candidates }
        return candidates.filter { cand in
            for cue in existingCues {
                let timeOverlaps = cand.startMs <= cue.endMs + 250 && cand.endMs + 250 >= cue.startMs
                guard timeOverlaps else { continue }
                if let existingRect = cue.effectiveCropRect,
                   intersectionOverUnion(cand.typesetBounds, existingRect) >= 0.15
                {
                    return false
                }
                let normalizedCand = cand.representativeText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let normalizedCue = cue.rawText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !normalizedCand.isEmpty,
                   (normalizedCue.contains(normalizedCand)
                    || CueClusterer.textSimilarity(cand.representativeText, cue.rawText) >= 0.55)
                {
                    return false
                }
            }
            return true
        }
    }
}

/// Builds fast sparse 720p full-frame `ffmpeg` pipelines that black out already-scanned Bottom/Top
/// zones and all red Exclusion Masks via `drawbox` before streaming raw RGBA into Apple Vision.
public enum TypesetSweepFFmpeg: Sendable {
    public static func outputDimensions(
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        maxHeight: Int = 720
    ) -> (width: Int, height: Int) {
        let sar = FFprobeParser.parseRatio(sampleAspectRatio) ?? 1.0
        let displayW = max(2.0, Double(max(2, codedWidth)) * (abs(sar - 1.0) > 0.01 ? sar : 1.0))
        let displayH = max(2.0, Double(max(2, codedHeight)))

        let scale = displayH > Double(maxHeight) ? (Double(maxHeight) / displayH) : 1.0
        let outW = max(2, Int(floor((displayW * scale) / 2.0)) * 2)
        let outH = max(2, Int(floor((displayH * scale) / 2.0)) * 2)
        return (outW, outH)
    }

    public static func streamArguments(
        videoPath: String,
        bottomZone: NormalizedRect,
        topZone: NormalizedRect?,
        exclusionMasks: [NormalizedRect],
        codedWidth: Int,
        codedHeight: Int,
        sampleAspectRatio: String = "1:1",
        sweepFPS: Double = 1.0,
        maxHeight: Int = 720,
        useVideoToolbox: Bool = true
    ) -> [String] {
        let clampedFPS = min(max(0.25, sweepFPS.isFinite ? sweepFPS : 1.0), 4.0)
        let fpsStr = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), clampedFPS)
        let outDims = outputDimensions(
            codedWidth: codedWidth,
            codedHeight: codedHeight,
            sampleAspectRatio: sampleAspectRatio,
            maxHeight: maxHeight
        )

        var blackoutZones: [NormalizedRect] = [bottomZone]
        if let topZone {
            blackoutZones.append(topZone)
        }
        blackoutZones.append(contentsOf: exclusionMasks)

        var filters: [String] = [FFmpegStage1Pipeline.onScreenFrames(at: fpsStr)]
        for zone in blackoutZones {
            let px = CropFilterBuilder.codedPixelRect(
                for: zone,
                codedWidth: codedWidth,
                codedHeight: codedHeight
            )
            filters.append("drawbox=x=\(px.x):y=\(px.y):w=\(px.width):h=\(px.height):color=black@1.0:t=fill")
        }
        filters.append("scale=\(outDims.width):\(outDims.height)")

        var args: [String] = [
            "-hide_banner",
            "-loglevel", "error",
        ]
        if useVideoToolbox {
            args.append(contentsOf: ["-hwaccel", "videotoolbox"])
        }
        args.append(contentsOf: [
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", videoPath,
            "-an", "-sn", "-dn",
            "-vf", filters.joined(separator: ","),
            "-f", "rawvideo",
            "-pix_fmt", "rgba",
            "pipe:1",
        ])
        return args
    }
}
