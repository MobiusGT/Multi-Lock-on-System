import Foundation

// MARK: - 12-15b-2 Rendered Subtitle QC, 3-State Font Portability & Visual Variant Diff (Pure Swift Kit Core)

/// Canvas edge touched by rendered subtitle ink in top-left pixel coordinates.
public enum RenderedCanvasEdge: String, CaseIterable, Codable, Hashable, Comparable, Sendable {
    case left
    case right
    case top
    case bottom

    public var title: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .top: "Top"
        case .bottom: "Bottom"
        }
    }

    private var sortOrder: Int {
        switch self {
        case .top: 0
        case .bottom: 1
        case .left: 2
        case .right: 3
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.sortOrder < rhs.sortOrder }
}

/// Pure-Swift mirror of `PsychoFrame.ASSAttributionConfidence`.
public enum RenderedAttributionConfidence: String, Codable, Hashable, Sendable {
    case exact
    case composedCollisionAdjusted = "composed_collision_adjusted"
    case occluded
    case ambiguous

    public var title: String {
        switch self {
        case .exact: "Exact"
        case .composedCollisionAdjusted: "Collision-Adjusted"
        case .occluded: "Occluded"
        case .ambiguous: "Ambiguous"
        }
    }
}

/// Pure-Swift mirror of `PsychoFrame.ASSGlyphDiagnosticConfidence`.
public enum RenderedGlyphDiagnosticConfidence: String, Codable, Hashable, Sendable {
    case authoritativeLibass = "authoritative_libass"
    case coreTextBasicMapping = "core_text_basic_mapping"
    case complexShapingQualified = "complex_shaping_qualified"

    public var title: String {
        switch self {
        case .authoritativeLibass: "libass (Authoritative)"
        case .coreTextBasicMapping: "CoreText (System Mapping)"
        case .complexShapingQualified: "CoreText (Complex Shaping — Advisory)"
        }
    }
}

/// Top-left pixel rectangle on the rendered subtitle canvas.
public struct RenderedPixelRect: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = max(0, width)
        self.height = max(0, height)
    }

    public var minX: Double { x }
    public var minY: Double { y }
    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var area: Double { width * height }

    public func intersectionArea(_ other: RenderedPixelRect) -> Double {
        let ix0 = max(minX, other.minX)
        let iy0 = max(minY, other.minY)
        let ix1 = min(maxX, other.maxX)
        let iy1 = min(maxY, other.maxY)
        guard ix1 > ix0, iy1 > iy0 else { return 0 }
        return (ix1 - ix0) * (iy1 - iy0)
    }

    public func intersects(_ other: RenderedPixelRect) -> Bool {
        intersectionArea(other) > 0
    }
}

/// Measurements for one active ASS event at a sampled timestamp.
public struct RenderedEventObservation: Codable, Equatable, Hashable, Sendable {
    /// Zero-based event index in the parsed ASS track.
    public var eventIndex: Int
    public var isolatedBounds: RenderedPixelRect?
    public var composedBounds: RenderedPixelRect?
    public var visibleContributionBounds: RenderedPixelRect?
    public var visiblePixelCount: Int
    public var occludedFraction: Double
    public var clippedEdges: [RenderedCanvasEdge]
    public var attributionConfidence: RenderedAttributionConfidence

    public var isClipped: Bool { !clippedEdges.isEmpty }

    public init(
        eventIndex: Int,
        isolatedBounds: RenderedPixelRect? = nil,
        composedBounds: RenderedPixelRect? = nil,
        visibleContributionBounds: RenderedPixelRect? = nil,
        visiblePixelCount: Int = 0,
        occludedFraction: Double = 0,
        clippedEdges: [RenderedCanvasEdge] = [],
        attributionConfidence: RenderedAttributionConfidence = .exact
    ) {
        self.eventIndex = eventIndex
        self.isolatedBounds = isolatedBounds
        self.composedBounds = composedBounds
        self.visibleContributionBounds = visibleContributionBounds
        self.visiblePixelCount = max(0, visiblePixelCount)
        self.occludedFraction = occludedFraction.isFinite ? min(1, max(0, occludedFraction)) : 0
        self.clippedEdges = Array(Set(clippedEdges)).sorted()
        self.attributionConfidence = attributionConfidence
    }
}

/// One font resolution or glyph diagnostic observed during ASS rendering.
public struct RenderedFontDiagnosticObservation: Codable, Equatable, Hashable, Sendable {
    public var requestedFont: String
    public var resolvedFont: String?
    public var isFallback: Bool
    public var missingCharacters: [String]
    public var confidence: RenderedGlyphDiagnosticConfidence
    public var notes: String

    public init(
        requestedFont: String,
        resolvedFont: String? = nil,
        isFallback: Bool,
        missingCharacters: [String] = [],
        confidence: RenderedGlyphDiagnosticConfidence,
        notes: String = ""
    ) {
        self.requestedFont = requestedFont.trimmingCharacters(in: .whitespacesAndNewlines)
        self.resolvedFont = resolvedFont?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isFallback = isFallback
        self.missingCharacters = missingCharacters
        self.confidence = confidence
        self.notes = notes
    }
}

/// One timestamp sample fed into `RenderedSubtitleQCEngine`.
public struct RenderedInspectionSampleInput: Equatable, Sendable {
    public var timestampMs: Int
    public var events: [RenderedEventObservation]
    public var fontDiagnostics: [RenderedFontDiagnosticObservation]

    public init(
        timestampMs: Int,
        events: [RenderedEventObservation] = [],
        fontDiagnostics: [RenderedFontDiagnosticObservation] = []
    ) {
        self.timestampMs = max(0, timestampMs)
        self.events = events
        self.fontDiagnostics = fontDiagnostics
    }
}

// MARK: - Rendered Subtitle QC Findings & Report

public enum RenderedSubtitleQCSeverity: String, Codable, Hashable, Sendable {
    case error
    case warning

    public var title: String {
        switch self {
        case .error: "Error"
        case .warning: "Advisory"
        }
    }

    public var symbol: String {
        switch self {
        case .error: "exclamationmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
    }
}

public enum RenderedSubtitleQCCategory: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case collision
    case clipped
    case invisible
    case fontFallback = "font_fallback"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .collision: "Event Collision"
        case .clipped: "Clipped / Out-of-Frame"
        case .invisible: "Zero-Pixel / Invisible"
        case .fontFallback: "Font Fallback & Missing Glyphs"
        }
    }

    public var symbol: String {
        switch self {
        case .collision: "square.on.square.intersection.dashed"
        case .clipped: "crop"
        case .invisible: "eye.slash"
        case .fontFallback: "textformat.alt"
        }
    }
}

/// One actionable finding from rendered `libass` subtitle QC.
public struct RenderedSubtitleQCFinding: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String
    public var category: RenderedSubtitleQCCategory
    public var severity: RenderedSubtitleQCSeverity
    public var timestampMs: Int
    public var eventIndices: [Int]
    public var title: String
    public var detail: String
    public var attributionConfidence: RenderedAttributionConfidence?
    public var clippedEdges: [RenderedCanvasEdge]
    public var fontFamily: String?

    public init(
        id: String,
        category: RenderedSubtitleQCCategory,
        severity: RenderedSubtitleQCSeverity,
        timestampMs: Int,
        eventIndices: [Int] = [],
        title: String,
        detail: String,
        attributionConfidence: RenderedAttributionConfidence? = nil,
        clippedEdges: [RenderedCanvasEdge] = [],
        fontFamily: String? = nil
    ) {
        self.id = id
        self.category = category
        self.severity = severity
        self.timestampMs = max(0, timestampMs)
        self.eventIndices = eventIndices
        self.title = title
        self.detail = detail
        self.attributionConfidence = attributionConfidence
        self.clippedEdges = clippedEdges
        self.fontFamily = fontFamily
    }

    public var formattedTimestamp: String {
        ChapterMetadataEngine.formatTimestampMs(timestampMs)
    }
}

/// Aggregated rendered subtitle QC report across all sampled timestamps.
public struct RenderedSubtitleQCReport: Codable, Equatable, Hashable, Sendable {
    public var sampledTimestampCount: Int
    public var inspectedEventCount: Int
    public var findings: [RenderedSubtitleQCFinding]
    public var fontDiagnostics: [RenderedFontDiagnosticObservation]

    public init(
        sampledTimestampCount: Int = 0,
        inspectedEventCount: Int = 0,
        findings: [RenderedSubtitleQCFinding] = [],
        fontDiagnostics: [RenderedFontDiagnosticObservation] = []
    ) {
        self.sampledTimestampCount = max(0, sampledTimestampCount)
        self.inspectedEventCount = max(0, inspectedEventCount)
        self.findings = findings
        self.fontDiagnostics = fontDiagnostics
    }

    public var errorCount: Int { findings.count(where: { $0.severity == .error }) }
    public var warningCount: Int { findings.count(where: { $0.severity == .warning }) }
    public var isClean: Bool { findings.isEmpty }
    public var hasBlockingErrors: Bool { errorCount > 0 }
    public var collisionCount: Int { findings.count(where: { $0.category == .collision }) }
    public var clippedCount: Int { findings.count(where: { $0.category == .clipped }) }
    public var invisibleCount: Int { findings.count(where: { $0.category == .invisible }) }
    public var fontIssueCount: Int { findings.count(where: { $0.category == .fontFallback }) }

    public func findings(in category: RenderedSubtitleQCCategory) -> [RenderedSubtitleQCFinding] {
        findings.filter { $0.category == category }
    }
}

// MARK: - 3-State Font Portability Simulator Types

/// Explicit 3-state font portability verdict powered by `PsychoFrame v0.4.1`
/// (`allowSystemFontFallback: false` vs. `allowSystemFontFallback: true`).
public enum FontPortabilityState: String, CaseIterable, Codable, Hashable, Sendable {
    /// Resolves cleanly with zero fallback/missing glyphs under `allowSystemFontFallback: false`
    /// using strictly the script's exported font attachments.
    case selfContained = "self_contained"
    /// Falls back or misses glyphs under `allowSystemFontFallback: false`, but resolves cleanly
    /// under `allowSystemFontFallback: true` via locally installed macOS fonts.
    case systemDependent = "system_dependent"
    /// Falls back or has missing glyphs even with system fonts enabled.
    case missingOrSubstituted = "missing_or_substituted"

    public var title: String {
        switch self {
        case .selfContained: "Self-contained"
        case .systemDependent: "System-dependent"
        case .missingOrSubstituted: "Missing or substituted"
        }
    }

    public var symbol: String {
        switch self {
        case .selfContained: "checkmark.seal.fill"
        case .systemDependent: "laptopcomputer.trianglebadge.exclamationmark"
        case .missingOrSubstituted: "xmark.octagon.fill"
        }
    }

    fileprivate var severityRank: Int {
        switch self {
        case .selfContained: 0
        case .systemDependent: 1
        case .missingOrSubstituted: 2
        }
    }
}

/// Portability classification for one font family used by an ASS script.
public struct FontPortabilityEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { fontFamily.lowercased() }
    public var fontFamily: String
    public var state: FontPortabilityState
    public var resolvedWithAttachmentsOnly: String?
    public var resolvedWithSystemFonts: String?
    public var missingGlyphsWithoutSystemFonts: [String]
    public var missingGlyphsWithSystemFonts: [String]
    public var detail: String

    public init(
        fontFamily: String,
        state: FontPortabilityState,
        resolvedWithAttachmentsOnly: String? = nil,
        resolvedWithSystemFonts: String? = nil,
        missingGlyphsWithoutSystemFonts: [String] = [],
        missingGlyphsWithSystemFonts: [String] = [],
        detail: String
    ) {
        self.fontFamily = fontFamily
        self.state = state
        self.resolvedWithAttachmentsOnly = resolvedWithAttachmentsOnly
        self.resolvedWithSystemFonts = resolvedWithSystemFonts
        self.missingGlyphsWithoutSystemFonts = missingGlyphsWithoutSystemFonts
        self.missingGlyphsWithSystemFonts = missingGlyphsWithSystemFonts
        self.detail = detail
    }
}

/// Aggregated 3-state font portability report for one ASS script + attachment set.
public struct FontPortabilityReport: Codable, Equatable, Hashable, Sendable {
    public var entries: [FontPortabilityEntry]
    public var attachedFontNames: [String]

    public init(entries: [FontPortabilityEntry] = [], attachedFontNames: [String] = []) {
        self.entries = entries
        self.attachedFontNames = attachedFontNames
    }

    public var selfContainedCount: Int { entries.count(where: { $0.state == .selfContained }) }
    public var systemDependentCount: Int { entries.count(where: { $0.state == .systemDependent }) }
    public var missingOrSubstitutedCount: Int { entries.count(where: { $0.state == .missingOrSubstituted }) }

    public var overallState: FontPortabilityState {
        entries.max(by: { $0.state.severityRank < $1.state.severityRank })?.state ?? .selfContained
    }

    public var summaryLine: String {
        guard !entries.isEmpty else { return "No active font faces used." }
        return "\(overallState.title) (\(selfContainedCount) self-contained · \(systemDependentCount) system-dependent · \(missingOrSubstitutedCount) missing/substituted)"
    }
}

// MARK: - Subtitle Visual Variant Comparison Types

/// Pure-Swift mirror of `PsychoFrame.SubtitleVisualChangeKind`.
public enum VisualDiffChangeKind: String, CaseIterable, Codable, Hashable, Sendable {
    case identical
    case contentAdded = "content_added"
    case contentRemoved = "content_removed"
    case layoutShifted = "layout_shifted"
    case stylingOrGlyphChanged = "styling_or_glyph_changed"
    case mixed

    public var title: String {
        switch self {
        case .identical: "Identical"
        case .contentAdded: "Content Added"
        case .contentRemoved: "Content Removed"
        case .layoutShifted: "Layout Shifted"
        case .stylingOrGlyphChanged: "Styling / Glyph Changed"
        case .mixed: "Mixed Change"
        }
    }

    public var symbol: String {
        switch self {
        case .identical: "checkmark.circle"
        case .contentAdded: "plus.circle.fill"
        case .contentRemoved: "minus.circle.fill"
        case .layoutShifted: "arrow.up.and.down.and.arrow.left.and.right"
        case .stylingOrGlyphChanged: "paintbrush.pointed.fill"
        case .mixed: "sparkles.rectangle.stack"
        }
    }
}

/// Visual diff metrics at a single presentation timestamp.
public struct VisualDiffSampleSummary: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: Int { timestampMs }
    public var timestampMs: Int
    public var kind: VisualDiffChangeKind
    public var differingPixelCount: Int
    public var differingPixelFraction: Double
    public var maxChannelDelta: Int
    public var meanAbsoluteDelta: Double
    public var changedBounds: RenderedPixelRect?
    public var changedRegions: [RenderedPixelRect]
    public var layoutDeltaX: Double?
    public var layoutDeltaY: Double?

    public init(
        timestampMs: Int,
        kind: VisualDiffChangeKind,
        differingPixelCount: Int,
        differingPixelFraction: Double,
        maxChannelDelta: Int,
        meanAbsoluteDelta: Double,
        changedBounds: RenderedPixelRect? = nil,
        changedRegions: [RenderedPixelRect] = [],
        layoutDeltaX: Double? = nil,
        layoutDeltaY: Double? = nil
    ) {
        self.timestampMs = max(0, timestampMs)
        self.kind = kind
        self.differingPixelCount = max(0, differingPixelCount)
        self.differingPixelFraction = differingPixelFraction.isFinite ? max(0, differingPixelFraction) : 0
        self.maxChannelDelta = max(0, maxChannelDelta)
        self.meanAbsoluteDelta = meanAbsoluteDelta.isFinite ? max(0, meanAbsoluteDelta) : 0
        self.changedBounds = changedBounds
        self.changedRegions = changedRegions
        self.layoutDeltaX = layoutDeltaX.flatMap { $0.isFinite ? $0 : nil }
        self.layoutDeltaY = layoutDeltaY.flatMap { $0.isFinite ? $0 : nil }
    }

    public var formattedTimestamp: String {
        ChapterMetadataEngine.formatTimestampMs(timestampMs)
    }

    public var formattedPercentChanged: String {
        String(format: "%.2f%%", differingPixelFraction * 100.0)
    }
}

/// Summary comparing two rendered ASS scripts across sampled timestamps.
public struct SubtitleVisualDiffSummary: Codable, Equatable, Hashable, Sendable {
    public var baselineLabel: String
    public var candidateLabel: String
    public var sampleCount: Int
    public var differingTimestampsMs: [Int]
    public var maxChannelDelta: Int
    public var meanAbsoluteDelta: Double
    public var changedSpanCount: Int
    public var changedSamples: [VisualDiffSampleSummary]

    public init(
        baselineLabel: String,
        candidateLabel: String,
        sampleCount: Int,
        differingTimestampsMs: [Int],
        maxChannelDelta: Int,
        meanAbsoluteDelta: Double,
        changedSpanCount: Int,
        changedSamples: [VisualDiffSampleSummary]
    ) {
        self.baselineLabel = baselineLabel
        self.candidateLabel = candidateLabel
        self.sampleCount = max(0, sampleCount)
        self.differingTimestampsMs = differingTimestampsMs
        self.maxChannelDelta = max(0, maxChannelDelta)
        self.meanAbsoluteDelta = meanAbsoluteDelta.isFinite ? max(0, meanAbsoluteDelta) : 0
        self.changedSpanCount = max(0, changedSpanCount)
        self.changedSamples = changedSamples
    }

    public var isIdentical: Bool { differingTimestampsMs.isEmpty }
    public var differingCount: Int { differingTimestampsMs.count }
}

// MARK: - Pure-Swift Rendered Subtitle QC Analyzer

/// Pure-Swift analyzer for 3-tier `libass` rendered subtitle observations.
/// Concrete `PsychoFrameTools.inspectASS` streaming extends this namespace in the app target.
public enum RenderedSubtitleQCEngine: Sendable {
    /// Analyzes streamed `libass` observations into deduplicated, severity-classified QC findings.
    /// - Strictly compares distinct `eventIndex` values for collisions so single multi-line events never false-positive.
    /// - Surfaces `.ambiguous` attribution observations strictly as cautious `.warning` advisories, never hard `.error` blockers.
    /// - Respects `RenderedGlyphDiagnosticConfidence` (authoritative `libass` vs. CoreText basic mapping vs. complex shaping).
    public static func analyze(samples: [RenderedInspectionSampleInput]) -> RenderedSubtitleQCReport {
        var findings: [RenderedSubtitleQCFinding] = []
        var seenFindingIDs: Set<String> = []
        var allDiagnostics: [RenderedFontDiagnosticObservation] = []
        var seenDiagnostics: Set<RenderedFontDiagnosticObservation> = []
        var inspectedEventCount = 0

        for sample in samples {
            inspectedEventCount += sample.events.count
            for diag in sample.fontDiagnostics where seenDiagnostics.insert(diag).inserted {
                allDiagnostics.append(diag)
            }

            // 1. Independent-event collisions (strictly distinct eventIndex values).
            analyzeCollisions(in: sample, into: &findings, seen: &seenFindingIDs)

            // 2. Clipped / out-of-frame & zero-pixel / invisible events.
            for event in sample.events {
                if event.isClipped {
                    let edges = event.clippedEdges.map(\.title).joined(separator: ", ")
                    let severity: RenderedSubtitleQCSeverity = event.attributionConfidence == .ambiguous ? .warning : .error
                    let id = "clipped:\(sample.timestampMs):\(event.eventIndex):\(edges)"
                    if seenFindingIDs.insert(id).inserted {
                        findings.append(
                            RenderedSubtitleQCFinding(
                                id: id,
                                category: .clipped,
                                severity: severity,
                                timestampMs: sample.timestampMs,
                                eventIndices: [event.eventIndex],
                                title: "Event #\(event.eventIndex + 1) touches canvas edge (\(edges))",
                                detail: "Rendered ink reached the \(edges.lowercased()) frame edge at \(ChapterMetadataEngine.formatTimestampMs(sample.timestampMs)). Check margins, line wrapping, or \\pos coordinates.",
                                attributionConfidence: event.attributionConfidence,
                                clippedEdges: event.clippedEdges
                            )
                        )
                    }
                }

                // Zero-pixel / invisible event (skip ambiguous attribution where visiblePixelCount is unknown).
                if event.attributionConfidence != .ambiguous {
                    if event.attributionConfidence == .occluded && event.visiblePixelCount == 0 {
                        let id = "invisible-occluded:\(sample.timestampMs):\(event.eventIndex)"
                        if seenFindingIDs.insert(id).inserted {
                            findings.append(
                                RenderedSubtitleQCFinding(
                                    id: id,
                                    category: .invisible,
                                    severity: .error,
                                    timestampMs: sample.timestampMs,
                                    eventIndices: [event.eventIndex],
                                    title: "Event #\(event.eventIndex + 1) completely occluded (0 visible pixels)",
                                    detail: "Higher subtitle layers completely hid Event #\(event.eventIndex + 1) at \(ChapterMetadataEngine.formatTimestampMs(sample.timestampMs)).",
                                    attributionConfidence: .occluded
                                )
                            )
                        }
                    } else if event.isolatedBounds == nil && event.composedBounds == nil && event.visiblePixelCount == 0 {
                        let id = "invisible-empty:\(sample.timestampMs):\(event.eventIndex)"
                        if seenFindingIDs.insert(id).inserted {
                            findings.append(
                                RenderedSubtitleQCFinding(
                                    id: id,
                                    category: .invisible,
                                    severity: .warning,
                                    timestampMs: sample.timestampMs,
                                    eventIndices: [event.eventIndex],
                                    title: "Event #\(event.eventIndex + 1) rendered 0 pixels",
                                    detail: "Active event at \(ChapterMetadataEngine.formatTimestampMs(sample.timestampMs)) produced no visible ink (off-canvas \\pos, full transparency, empty text, or unavailable font).",
                                    attributionConfidence: event.attributionConfidence
                                )
                            )
                        }
                    }
                }
            }
        }

        // 3. Font fallbacks & missing glyphs respecting ASSGlyphDiagnosticConfidence.
        analyzeFontDiagnostics(allDiagnostics, into: &findings, seen: &seenFindingIDs)

        return RenderedSubtitleQCReport(
            sampledTimestampCount: samples.count,
            inspectedEventCount: inspectedEventCount,
            findings: findings,
            fontDiagnostics: allDiagnostics
        )
    }

    private static func analyzeCollisions(
        in sample: RenderedInspectionSampleInput,
        into findings: inout [RenderedSubtitleQCFinding],
        seen: inout Set<String>
    ) {
        // Deduplicate by eventIndex so one multi-line or multi-pass event can never collide with itself.
        var byIndex: [Int: RenderedEventObservation] = [:]
        for event in sample.events {
            if byIndex[event.eventIndex] == nil {
                byIndex[event.eventIndex] = event
            }
        }
        let distinctEvents = byIndex.values.sorted { $0.eventIndex < $1.eventIndex }
        guard distinctEvents.count >= 2 else { return }

        for i in 0..<distinctEvents.count {
            for j in (i + 1)..<distinctEvents.count {
                let a = distinctEvents[i]
                let b = distinctEvents[j]
                guard a.eventIndex != b.eventIndex else { continue }

                // Confidence guard: if either event's composed attribution is ambiguous, never emit a hard blocking error.
                if a.attributionConfidence == .ambiguous || b.attributionConfidence == .ambiguous {
                    if let isoA = a.isolatedBounds, let isoB = b.isolatedBounds, isoA.intersects(isoB) {
                        let id = "collision-ambiguous:\(sample.timestampMs):\(a.eventIndex):\(b.eventIndex)"
                        if seen.insert(id).inserted {
                            findings.append(
                                RenderedSubtitleQCFinding(
                                    id: id,
                                    category: .collision,
                                    severity: .warning,
                                    timestampMs: sample.timestampMs,
                                    eventIndices: [a.eventIndex, b.eventIndex],
                                    title: "Possible overlap between Events #\(a.eventIndex + 1) and #\(b.eventIndex + 1) (Ambiguous)",
                                    detail: "Isolated bounds overlap at \(ChapterMetadataEngine.formatTimestampMs(sample.timestampMs)), but composed mask attribution was ambiguous. Visually preview this timestamp to confirm.",
                                    attributionConfidence: .ambiguous
                                )
                            )
                        }
                    }
                    continue
                }

                // Direct composed overlap between two distinct events.
                if let compA = a.composedBounds, let compB = b.composedBounds, compA.intersects(compB) {
                    let id = "collision-composed:\(sample.timestampMs):\(a.eventIndex):\(b.eventIndex)"
                    if seen.insert(id).inserted {
                        let maxOccluded = max(a.occludedFraction, b.occludedFraction)
                        let pct = Int((maxOccluded * 100).rounded())
                        let detail = maxOccluded > 0
                            ? "Events #\(a.eventIndex + 1) and #\(b.eventIndex + 1) overlap in the composed frame at \(ChapterMetadataEngine.formatTimestampMs(sample.timestampMs)) (up to \(pct)% occluded)."
                            : "Events #\(a.eventIndex + 1) and #\(b.eventIndex + 1) bounding boxes intersect in the composed frame at \(ChapterMetadataEngine.formatTimestampMs(sample.timestampMs))."
                        findings.append(
                            RenderedSubtitleQCFinding(
                                id: id,
                                category: .collision,
                                severity: .error,
                                timestampMs: sample.timestampMs,
                                eventIndices: [a.eventIndex, b.eventIndex],
                                title: "Overlap between Events #\(a.eventIndex + 1) and #\(b.eventIndex + 1)",
                                detail: detail,
                                attributionConfidence: maxOccluded >= 0.99 ? .occluded : .exact
                            )
                        )
                    }
                    continue
                }

                // Isolated overlap resolved by libass vertical collision displacement.
                if let isoA = a.isolatedBounds, let isoB = b.isolatedBounds, isoA.intersects(isoB),
                   a.attributionConfidence == .composedCollisionAdjusted || b.attributionConfidence == .composedCollisionAdjusted
                {
                    let id = "collision-adjusted:\(sample.timestampMs):\(a.eventIndex):\(b.eventIndex)"
                    if seen.insert(id).inserted {
                        findings.append(
                            RenderedSubtitleQCFinding(
                                id: id,
                                category: .collision,
                                severity: .warning,
                                timestampMs: sample.timestampMs,
                                eventIndices: [a.eventIndex, b.eventIndex],
                                title: "Collision displaced Events #\(a.eventIndex + 1) and #\(b.eventIndex + 1)",
                                detail: "Events #\(a.eventIndex + 1) and #\(b.eventIndex + 1) collided at their default positions at \(ChapterMetadataEngine.formatTimestampMs(sample.timestampMs)) and were displaced by libass collision avoidance.",
                                attributionConfidence: .composedCollisionAdjusted
                            )
                        )
                    }
                }
            }
        }
    }

    private static func analyzeFontDiagnostics(
        _ diagnostics: [RenderedFontDiagnosticObservation],
        into findings: inout [RenderedSubtitleQCFinding],
        seen: inout Set<String>
    ) {
        // Track fonts that libass authoritatively confirmed resolved cleanly so supplementary CoreText
        // checks don't false-positive on private memory-attached fonts.
        var authoritativelyResolvedClean: Set<String> = []
        for diag in diagnostics where diag.confidence == .authoritativeLibass && !diag.isFallback && diag.missingCharacters.isEmpty {
            let key = diag.requestedFont.lowercased()
            if !key.isEmpty { authoritativelyResolvedClean.insert(key) }
        }

        for diag in diagnostics {
            let family = diag.requestedFont.isEmpty ? "Unknown Font" : diag.requestedFont
            let key = diag.requestedFont.lowercased()

            switch diag.confidence {
            case .authoritativeLibass:
                guard diag.isFallback || !diag.missingCharacters.isEmpty else { continue }
                let hasMissing = !diag.missingCharacters.isEmpty
                let severity: RenderedSubtitleQCSeverity = hasMissing || diag.resolvedFont == nil ? .error : .warning
                let id = "font-libass:\(key):\(diag.resolvedFont ?? ""):\(diag.missingCharacters.joined())"
                if seen.insert(id).inserted {
                    let title: String
                    if hasMissing {
                        title = "\(family): missing \(diag.missingCharacters.count) glyph\(diag.missingCharacters.count == 1 ? "" : "s") (libass)"
                    } else if let resolved = diag.resolvedFont, !resolved.isEmpty {
                        title = "\(family) fell back to \(resolved) (libass)"
                    } else {
                        title = "\(family) could not be resolved (libass)"
                    }
                    let detail = diag.notes.isEmpty
                        ? "Authoritative libass renderer reported font substitution or missing glyph coverage."
                        : diag.notes
                    findings.append(
                        RenderedSubtitleQCFinding(
                            id: id,
                            category: .fontFallback,
                            severity: severity,
                            timestampMs: 0,
                            title: title,
                            detail: detail,
                            fontFamily: family
                        )
                    )
                }

            case .coreTextBasicMapping:
                // Never override an authoritative libass clean resolution (e.g., private attached font).
                if !key.isEmpty && authoritativelyResolvedClean.contains(key) { continue }
                guard diag.isFallback || !diag.missingCharacters.isEmpty else { continue }
                let id = "font-ct:\(key):\(diag.resolvedFont ?? ""):\(diag.missingCharacters.joined())"
                if seen.insert(id).inserted {
                    let detail: String
                    if !diag.missingCharacters.isEmpty {
                        let sampleChars = diag.missingCharacters.prefix(8).joined(separator: " ")
                        detail = "System font mapping reported unmapped character(s): \(sampleChars). Private MKV font attachments may still supply these glyphs."
                    } else {
                        detail = "System font mapping resolved “\(family)” to “\(diag.resolvedFont ?? "fallback")”. Attach the font file to guarantee portability."
                    }
                    findings.append(
                        RenderedSubtitleQCFinding(
                            id: id,
                            category: .fontFallback,
                            severity: .warning,
                            timestampMs: 0,
                            title: "\(family): system font advisory",
                            detail: detail,
                            fontFamily: family
                        )
                    )
                }

            case .complexShapingQualified:
                // Ligatures (fi/fl/ff), combining marks, and shaped runs are inconclusive for scalar CoreText checks.
                // Never flag missing glyphs here; only surface a cautious advisory if system face fell back AND
                // libass did not already confirm clean resolution.
                if !key.isEmpty && authoritativelyResolvedClean.contains(key) { continue }
                guard diag.isFallback else { continue }
                let id = "font-ct-complex:\(key):\(diag.resolvedFont ?? "")"
                if seen.insert(id).inserted {
                    findings.append(
                        RenderedSubtitleQCFinding(
                            id: id,
                            category: .fontFallback,
                            severity: .warning,
                            timestampMs: 0,
                            title: "\(family): system face fallback (complex shaping)",
                            detail: "System font mapping resolved “\(family)” to “\(diag.resolvedFont ?? "fallback")” on a shaped/ligature line; scalar glyph verdicts are omitted to avoid false positives.",
                            fontFamily: family
                        )
                    )
                }
            }
        }
    }
}

// MARK: - Pure-Swift 3-State Font Portability Simulator

/// Pure-Swift classifier comparing an ASS render pass with `allowSystemFontFallback: false`
/// (`ASS_FONTPROVIDER_NONE`, attachments only) against `allowSystemFontFallback: true` (system fonts enabled).
/// Concrete `PsychoFrameTools.inspectASS` dual-pass execution extends this namespace in the app target.
public enum FontPortabilitySimulator: Sendable {
    /// Extracts ordered unique font families referenced by `[V4+ Styles]` and inline `\fn` tags
    /// along with the dialogue event indices (0-based) that use each font family.
    public static func extractUsedFontFamilies(fromASS script: String) -> [(family: String, eventIndices: [Int])] {
        var styleFonts: [String: String] = [:]
        var section = ""
        var styleNameCol = 0
        var styleFontCol = 1
        var eventStyleCol = 3
        var eventTextCol = 9
        var eventIndex = 0
        var familyToEvents: [String: (canonicalName: String, indices: [Int])] = [:]
        var orderedKeys: [String] = []

        func record(family raw: String, eventIdx: Int) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let clean = trimmed.hasPrefix("@") ? String(trimmed.dropFirst()) : trimmed
            let key = clean.lowercased()
            guard !key.isEmpty else { return }
            if var existing = familyToEvents[key] {
                if existing.indices.last != eventIdx {
                    existing.indices.append(eventIdx)
                    familyToEvents[key] = existing
                }
            } else {
                orderedKeys.append(key)
                familyToEvents[key] = (trimmed, [eventIdx])
            }
        }

        for rawLine in script.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line.lowercased()
                continue
            }
            if section == "[v4+ styles]" || section == "[v4 styles]" {
                if line.lowercased().hasPrefix("format:") {
                    let cols = line.dropFirst(7).split(separator: ",").map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    }
                    if let idx = cols.firstIndex(of: "name") { styleNameCol = idx }
                    if let idx = cols.firstIndex(of: "fontname") { styleFontCol = idx }
                } else if line.lowercased().hasPrefix("style:") {
                    let cols = line.dropFirst(6).split(separator: ",", omittingEmptySubsequences: false).map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    if styleNameCol < cols.count && styleFontCol < cols.count {
                        styleFonts[cols[styleNameCol]] = cols[styleFontCol]
                    }
                }
            } else if section == "[events]" {
                if line.lowercased().hasPrefix("format:") {
                    let cols = line.dropFirst(7).split(separator: ",").map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    }
                    if let idx = cols.firstIndex(of: "style") { eventStyleCol = idx }
                    if let idx = cols.firstIndex(of: "text") { eventTextCol = idx }
                } else if line.lowercased().hasPrefix("dialogue:") {
                    let payload = String(line.dropFirst(9))
                    let cols = splitLimited(payload, maxFields: max(eventStyleCol, eventTextCol) + 1)
                    let styleName = eventStyleCol < cols.count ? cols[eventStyleCol].trimmingCharacters(in: .whitespacesAndNewlines) : "Default"
                    let text = eventTextCol < cols.count ? cols[eventTextCol] : ""
                    let baseFont = styleFonts[styleName] ?? styleFonts["Default"] ?? "Arial"
                    let inlineFonts = extractInlineFontOverrides(from: text)
                    if inlineFonts.isEmpty {
                        record(family: baseFont, eventIdx: eventIndex)
                    } else {
                        // If text appears before or outside overrides, include base font as well.
                        record(family: baseFont, eventIdx: eventIndex)
                        for fn in inlineFonts {
                            record(family: fn, eventIdx: eventIndex)
                        }
                    }
                    eventIndex += 1
                }
            }
        }

        // If script defined styles without active dialogue events, still surface style fonts.
        if orderedKeys.isEmpty {
            for font in styleFonts.values.sorted() {
                let key = font.lowercased()
                if familyToEvents[key] == nil {
                    orderedKeys.append(key)
                    familyToEvents[key] = (font, [])
                }
            }
        }

        return orderedKeys.compactMap { key in
            guard let item = familyToEvents[key] else { return nil }
            return (item.canonicalName, item.indices)
        }
    }

    /// Classifies every used font face into `.selfContained`, `.systemDependent`, or `.missingOrSubstituted`
    /// by comparing the strict attachments-only pass (`allowSystemFontFallback: false`) with the
    /// system-fonts-enabled pass (`allowSystemFontFallback: true`).
    public static func classify(
        script: String,
        attachedFontNames: [String],
        strictPassSamples: [RenderedInspectionSampleInput],
        systemPassSamples: [RenderedInspectionSampleInput]
    ) -> FontPortabilityReport {
        let used = extractUsedFontFamilies(fromASS: script)
        let strictDiagnostics = strictPassSamples.flatMap(\.fontDiagnostics)
        let systemDiagnostics = systemPassSamples.flatMap(\.fontDiagnostics)

        let strictInkByEvent = maxVisiblePixelsByEvent(in: strictPassSamples)
        let systemInkByEvent = maxVisiblePixelsByEvent(in: systemPassSamples)

        var entries: [FontPortabilityEntry] = []
        entries.reserveCapacity(used.count)

        for (family, eventIndices) in used {
            let strictVerdict = evaluatePass(
                family: family,
                eventIndices: eventIndices,
                diagnostics: strictDiagnostics,
                inkByEvent: strictInkByEvent,
                requireAuthoritativeOrInk: true
            )
            let systemVerdict = evaluatePass(
                family: family,
                eventIndices: eventIndices,
                diagnostics: systemDiagnostics,
                inkByEvent: systemInkByEvent,
                requireAuthoritativeOrInk: false
            )

            let state: FontPortabilityState
            let detail: String
            if strictVerdict.resolvedCleanly {
                state = .selfContained
                let resolved = strictVerdict.resolvedFont ?? family
                detail = "Resolved cleanly as “\(resolved)” using only exported font attachments (allowSystemFontFallback: false)."
            } else if systemVerdict.resolvedCleanly {
                state = .systemDependent
                let resolved = systemVerdict.resolvedFont ?? family
                detail = "Resolved as “\(resolved)” only via locally installed macOS fonts. Viewers without “\(family)” installed will see font substitution unless the font file is attached."
            } else {
                state = .missingOrSubstituted
                let resolvedNote = systemVerdict.resolvedFont.map { " (substituted with “\($0)”)" } ?? ""
                if !systemVerdict.missingGlyphs.isEmpty {
                    detail = "Missing \(systemVerdict.missingGlyphs.count) glyph\(systemVerdict.missingGlyphs.count == 1 ? "" : "s")\(resolvedNote) even with macOS system fonts enabled."
                } else {
                    detail = "Font “\(family)” fell back or could not be resolved\(resolvedNote) even with macOS system fonts enabled."
                }
            }

            entries.append(
                FontPortabilityEntry(
                    fontFamily: family,
                    state: state,
                    resolvedWithAttachmentsOnly: strictVerdict.resolvedFont,
                    resolvedWithSystemFonts: systemVerdict.resolvedFont,
                    missingGlyphsWithoutSystemFonts: strictVerdict.missingGlyphs,
                    missingGlyphsWithSystemFonts: systemVerdict.missingGlyphs,
                    detail: detail
                )
            )
        }

        return FontPortabilityReport(entries: entries, attachedFontNames: attachedFontNames)
    }

    // MARK: - Classification Helpers

    private struct PassVerdict {
        var resolvedCleanly: Bool
        var resolvedFont: String?
        var missingGlyphs: [String]
    }

    private static func evaluatePass(
        family: String,
        eventIndices: [Int],
        diagnostics: [RenderedFontDiagnosticObservation],
        inkByEvent: [Int: Int],
        requireAuthoritativeOrInk: Bool
    ) -> PassVerdict {
        let normalizedTarget = normalizeFontName(family)
        let matching = diagnostics.filter { diag in
            !diag.requestedFont.isEmpty && normalizeFontName(diag.requestedFont) == normalizedTarget
        }
        let authoritative = matching.filter { $0.confidence == .authoritativeLibass }
        let genericFailures = diagnostics.filter { diag in
            diag.confidence == .authoritativeLibass && diag.requestedFont.isEmpty && (diag.isFallback || !diag.missingCharacters.isEmpty)
        }

        let eventsRenderedInk: Bool = {
            guard !eventIndices.isEmpty else { return true }
            let sampledEvents = eventIndices.filter { inkByEvent[$0] != nil }
            guard !sampledEvents.isEmpty else { return !requireAuthoritativeOrInk }
            return sampledEvents.contains { (inkByEvent[$0] ?? 0) > 0 }
        }()

        // Prefer authoritative libass diagnostics when present for this family.
        if !authoritative.isEmpty {
            let anyFallback = authoritative.contains(where: \.isFallback)
            let missing = Array(Set(authoritative.flatMap(\.missingCharacters))).sorted()
            let resolved = authoritative.compactMap(\.resolvedFont).last
            let clean = !anyFallback && missing.isEmpty && eventsRenderedInk
            return PassVerdict(resolvedCleanly: clean, resolvedFont: resolved, missingGlyphs: missing)
        }

        // Strict pass (`ASS_FONTPROVIDER_NONE`): if no authoritative match was logged and either
        // generic provider failure occurred or no ink rendered, the font is NOT self-contained.
        if requireAuthoritativeOrInk {
            let missing = Array(Set(genericFailures.flatMap(\.missingCharacters))).sorted()
            let clean = genericFailures.isEmpty && eventsRenderedInk && !eventIndices.isEmpty
            return PassVerdict(resolvedCleanly: clean, resolvedFont: clean ? family : nil, missingGlyphs: missing)
        }

        // System pass: consult CoreText basic mapping (never flagging complex-shaping scalar misses).
        let coreTextBasic = matching.filter { $0.confidence == .coreTextBasicMapping }
        if !coreTextBasic.isEmpty {
            let anyFallback = coreTextBasic.contains(where: \.isFallback)
            let missing = Array(Set(coreTextBasic.flatMap(\.missingCharacters))).sorted()
            let resolved = coreTextBasic.compactMap(\.resolvedFont).last
            return PassVerdict(resolvedCleanly: !anyFallback && missing.isEmpty && eventsRenderedInk,
                               resolvedFont: resolved, missingGlyphs: missing)
        }

        let coreTextComplex = matching.filter { $0.confidence == .complexShapingQualified }
        if !coreTextComplex.isEmpty {
            let anyFallback = coreTextComplex.contains(where: \.isFallback)
            let resolved = coreTextComplex.compactMap(\.resolvedFont).last
            return PassVerdict(resolvedCleanly: !anyFallback && eventsRenderedInk,
                               resolvedFont: resolved, missingGlyphs: [])
        }

        let clean = genericFailures.isEmpty && eventsRenderedInk
        return PassVerdict(resolvedCleanly: clean, resolvedFont: clean ? family : nil, missingGlyphs: [])
    }

    private static func maxVisiblePixelsByEvent(in samples: [RenderedInspectionSampleInput]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for sample in samples {
            for event in sample.events {
                let hasInk = event.visiblePixelCount > 0 || event.isolatedBounds != nil || event.composedBounds != nil
                let count = max(event.visiblePixelCount, hasInk ? 1 : 0)
                result[event.eventIndex] = max(result[event.eventIndex] ?? 0, count)
            }
        }
        return result
    }

    private static func normalizeFontName(_ raw: String) -> String {
        let stripped = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let noAt = stripped.hasPrefix("@") ? String(stripped.dropFirst()) : stripped
        return noAt.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func splitLimited(_ text: String, maxFields: Int) -> [String] {
        guard maxFields > 1 else { return [text] }
        var fields: [String] = []
        var start = text.startIndex
        var remaining = maxFields - 1
        while remaining > 0, let comma = text[start...].firstIndex(of: ",") {
            fields.append(String(text[start..<comma]))
            start = text.index(after: comma)
            remaining -= 1
        }
        fields.append(String(text[start...]))
        return fields
    }

    private static func extractInlineFontOverrides(from text: String) -> [String] {
        var found: [String] = []
        guard let regex = try? NSRegularExpression(pattern: #"\\fn([^\\}]+)"#) else { return [] }
        let ns = text as NSString
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) where match.numberOfRanges >= 2 {
            let raw = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty { found.append(raw) }
        }
        return found
    }
}
