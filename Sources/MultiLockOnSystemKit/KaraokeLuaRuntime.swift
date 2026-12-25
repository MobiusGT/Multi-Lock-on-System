import CLua51
import Foundation
import Synchronization

// MARK: - 19d-3a Limits and errors

/// What a template may use before it is stopped.
public struct KaraokeLuaLimits: Hashable, Sendable {
    /// Everything that the script holds at one time.
    public var memoryBytes: Int
    public var time: Duration
    public var instructions: UInt64
    /// Lines that it may make, and all of their text together.
    public var rows: Int
    public var textBytes: Int

    public init(
        memoryBytes: Int = 64 << 20, time: Duration = .seconds(5), instructions: UInt64 = 2_000_000_000, rows: Int = 150_000, textBytes: Int = 64 << 20
    ) {
        (self.memoryBytes, self.time, self.instructions, self.rows, self.textBytes) = (memoryBytes, time, instructions, rows, textBytes)
    }

    /// Enough for a whole song with many effects.
    public static let song = Self()

    fileprivate var raw: clua51_limits {
        let (seconds, attoseconds) = time.components
        let nanoseconds = max(0, min(3_600, Double(seconds) + Double(attoseconds) / 1e18)) * 1e9
        return clua51_limits(memory: max(0, memoryBytes), instructions: instructions, nanoseconds: UInt64(nanoseconds))
    }
}

/// Why a template gave no lines.
public enum KaraokeLuaError: Error, Equatable, LocalizedError, Sendable {
    /// A mistake in the template, with what Lua says about it.
    case failed(String)
    case outOfTime(seconds: Double)
    case outOfInstructions
    case outOfMemory(megabytes: Int)
    case tooManyLines(Int)

    public var errorDescription: String? {
        switch self {
        case .failed(let message): "The karaoke template has an error. \(message)"
        case .outOfTime(let seconds): "The karaoke template was stopped after \(seconds.formatted()) seconds. It may have a loop that never ends."
        case .outOfInstructions: "The karaoke template was stopped because it takes too many steps. It may have a loop that never ends."
        case .outOfMemory(let megabytes): "The karaoke template was stopped because it needs more than \(megabytes) MB of memory."
        case .tooManyLines(let count): "The karaoke template was stopped because it makes more than \(count.formatted()) lines or too much text."
        }
    }
}

// MARK: - Runtime

/// 19d-3a: runs karaoke templates of Aegisub in a closed Lua 5.1 (`CLua51`), with the part of Aegisub that they build on
/// (`KaraokeLuaScripts`). Every run starts from nothing, so the same script always gives the same lines.
public enum KaraokeLuaRuntime {
    /// What a template sees of a script and its video.
    struct Input: Sendable {
        /// `Key: value`
        var info: [String] = []
        /// `Style:` lines
        var styles: [String] = []
        /// `code` and `template` lines
        var templates: [KaraokeScriptEvent] = []
        var lines: [KaraokeScriptEvent] = []
        var video = KaraokeVideoShape()
    }

    struct Output: Equatable, Sendable {
        var rows: [KaraokeScriptEvent] = []
        /// What the templater and the template had to say, each thing once.
        var notes: [String] = []
        var missingFonts: [String] = []
    }

    static func apply(_ input: Input, fonts: [SubtitleFontFile] = [], limits: KaraokeLuaLimits = .song) async throws -> Output {
        try await run(KaraokeLuaScripts.runtime, input: input, fonts: fonts, limits: limits)
    }

    static func run(_ chunks: [KaraokeLuaScripts.Chunk], input: Input, fonts: [SubtitleFontFile] = [], limits: KaraokeLuaLimits) async throws -> Output {
        try Task.checkCancellation()
        // Lua and its pattern matcher go up to 200 calls deep on the C stack, which is more than a thread of the pool has. A run may
        // also take seconds, and those threads are for short work.
        let isCancelled = StopFlag()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let thread = Thread { continuation.resume(with: Result { try execute(chunks, input: input, fonts: fonts, limits: limits, isCancelled: isCancelled) }) }
                thread.name = "Karaoke template"
                thread.stackSize = 8 << 20
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        } onCancel: {
            isCancelled.set()
        }
    }

    private static func execute(
        _ chunks: [KaraokeLuaScripts.Chunk], input: Input, fonts: [SubtitleFontFile], limits: KaraokeLuaLimits, isCancelled: StopFlag
    ) throws -> Output {
        let resolution = KaraokeScriptResolution(info: input.info)
        let attached = AttachedFonts(fonts)
        let host = Host(
            measurer: ScriptTextMeasurer(attached: attached, playRes: resolution.playRes, layoutRes: input.video.layout(for: resolution)),
            limits: limits, isCancelled: isCancelled
        )
        // Before the clock starts, because the first question about a font can take a while.
        for line in input.styles { if let style = KaraokeScriptStyle(line: line), input.uses(style.name) { host.measurer.noteFont(of: style.text) } }

        let copies = chunks.map { (name: strdup($0.name), source: strdup($0.source)) }
        defer { copies.forEach { free($0.name); free($0.source) } }
        let sources = copies.map { clua51_chunk(name: $0.name, source: $0.source, length: $0.source.map { strlen($0) } ?? 0) }
        var limitsForLua = limits.raw, hostForLua = host.raw, message = [CChar](repeating: 0, count: 2_048)
        let records = Array(input.records(resolution).utf8)
        let status = withExtendedLifetime(host) {
            records.withUnsafeBytes { bytes in
                clua51_run(
                    &limitsForLua, &hostForLua, sources, sources.count,
                    clua51_text(bytes: bytes.bindMemory(to: CChar.self).baseAddress, length: bytes.count), &message, message.count
                )
            }
        }
        switch status {
        case CLUA51_OK:
            // Also those that the lines name and that no template measured.
            let named = KaraokeFontCheck(attached: attached, styles: input.styles).missingFonts(in: host.rows)
            return Output(rows: host.rows, notes: host.notes, missingFonts: host.measurer.missingFonts.union(named).sorted())
        case CLUA51_CANCELLED: throw CancellationError()
        case CLUA51_OUT_OF_TIME: throw KaraokeLuaError.outOfTime(seconds: Double(limitsForLua.nanoseconds) / 1e9)
        case CLUA51_OUT_OF_INSTRUCTIONS: throw KaraokeLuaError.outOfInstructions
        case CLUA51_OUT_OF_MEMORY: throw KaraokeLuaError.outOfMemory(megabytes: limits.memoryBytes >> 20)
        case CLUA51_TOO_MUCH_OUTPUT: throw KaraokeLuaError.tooManyLines(limits.rows)
        default: throw KaraokeLuaError.failed(String(decoding: message.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
    }

    private final class StopFlag: Sendable {
        private let isSet = Atomic(false)
        func set() { isSet.store(true, ordering: .relaxed) }
        var value: Bool { isSet.load(ordering: .relaxed) }
    }

    // MARK: The other side of Lua

    /// Lives on the thread of one run.
    private final class Host {
        var measurer: ScriptTextMeasurer
        private(set) var rows: [KaraokeScriptEvent] = []
        private(set) var notes: [String] = []
        private var textBytes = 0
        private let limits: KaraokeLuaLimits
        private let isCancelled: StopFlag

        init(measurer: ScriptTextMeasurer, limits: KaraokeLuaLimits, isCancelled: StopFlag) {
            (self.measurer, self.limits, self.isCancelled) = (measurer, limits, isCancelled)
        }

        private static func at(_ context: UnsafeMutableRawPointer?) -> Host? { context.map { Unmanaged<Host>.fromOpaque($0).takeUnretainedValue() } }

        var raw: clua51_host {
            clua51_host(
                context: Unmanaged.passUnretained(self).toOpaque(),
                text_extents: { context, font, text, result in
                    guard let host = Host.at(context), let font = font?.pointee, let result else { return }
                    let style = ScriptTextMeasurer.Style(
                        fontName: font.name.string, fontSize: font.size, bold: font.bold != 0, italic: font.italic != 0, scaleX: font.scale_x,
                        scaleY: font.scale_y, spacing: font.spacing
                    )
                    let extents = host.measurer.extents(of: text.string, style: style)
                    result.pointee = clua51_extents(width: extents.width, height: extents.height, descent: extents.descent, external_leading: 0)
                },
                row: { context, row in
                    guard let host = Host.at(context), let row = row?.pointee else { return 0 }
                    return host.add(row) ? 1 : 0
                },
                log: { context, _, message in Host.at(context)?.note(message.string) },
                is_cancelled: { context in Host.at(context)?.isCancelled.value == true ? 1 : 0 }
            )
        }

        private func add(_ row: clua51_row) -> Bool {
            textBytes += row.text.length
            guard rows.count < limits.rows, textBytes <= limits.textBytes else { return false }
            func time(_ ms: Int64) -> Int { (min(max(0, Int(ms)), SubtitleTime.limit) + 5) / 10 * 10 }
            func margin(_ value: Int64) -> String { String(min(max(0, value), 9_999)) }
            // A line break or a comma in a wrong place would make other lines out of this one.
            func field(_ text: clua51_text) -> String { text.line.replacingOccurrences(of: ",", with: ";") }
            let start = time(row.start_ms)
            rows.append(KaraokeScriptEvent(
                layer: Int(min(max(row.layer, -1_000_000), 1_000_000)), startMs: start, endMs: max(start, time(row.end_ms)), style: field(row.style),
                actor: field(row.actor), marginL: margin(row.margin_l), marginR: margin(row.margin_r), marginV: margin(row.margin_v),
                effect: field(row.effect), text: row.text.line
            ))
            return true
        }

        private func note(_ message: String) {
            let message = String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500))
            if !message.isEmpty, notes.count < 50, !notes.contains(message) { notes.append(message) }
        }
    }
}

/// The video behind a script. A template can ask for its size and frames, and a script without `LayoutRes` takes the shape of it.
public struct KaraokeVideoShape: Hashable, Sendable {
    public var width: Int
    public var height: Int
    public var framesPerSecond: Double?

    /// Zero for no video.
    public init(width: Int = 0, height: Int = 0, framesPerSecond: Double? = nil) {
        (self.width, self.height) = (max(0, width), max(0, height))
        self.framesPerSecond = framesPerSecond.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
    }

    func layout(for resolution: KaraokeScriptResolution) -> (x: Int, y: Int) {
        resolution.layoutRes.x > 0 ? resolution.layoutRes : width > 0 && height > 0 ? (width, height) : (0, 0)
    }
}

private extension KaraokeLuaRuntime.Input {
    func uses(_ style: String) -> Bool { lines.contains { $0.style == style } }

    /// Each record ends with ASCII 30, and its fields have ASCII 31 between them.
    func records(_ resolution: KaraokeScriptResolution) -> String {
        func record(_ fields: [String]) -> String {
            fields.map { $0.unicodeScalars.contains { $0.value < 32 } ? String(String.UnicodeScalarView($0.unicodeScalars.filter { $0.value >= 32 })) : $0 }
                .joined(separator: "\u{1F}") + "\u{1E}"
        }
        func event(_ event: KaraokeScriptEvent, _ kind: String) -> String {
            record([
                kind, String(event.layer), String(event.startMs), String(event.endMs), event.style, event.actor, String(Int(event.marginL) ?? 0),
                String(Int(event.marginR) ?? 0), String(Int(event.marginV) ?? 0), event.effect, event.text,
            ])
        }
        var records = info.compactMap { line in
            line.firstIndex(of: ":").map { record(["info", String(line[..<$0]), line[line.index(after: $0)...].trimmingCharacters(in: .whitespaces)]) }
        }
        records.append(record(["resolution", String(resolution.playRes.x), String(resolution.playRes.y)]))
        records.append(record([
            "video", video.width > 0 ? String(video.width) : "", video.height > 0 ? String(video.height) : "", video.framesPerSecond.map { String($0) } ?? "",
        ]))
        records += styles.compactMap { KaraokeScriptStyle(line: $0).map { record($0.record) } }
        records += templates.map { event($0, "template") } + lines.map { event($0, "line") }
        return records.joined()
    }
}

private extension clua51_text {
    var string: String { String(decoding: UnsafeRawBufferPointer(start: bytes, count: length), as: UTF8.self) }

    /// On one line. Control characters have no place in a script.
    var line: String {
        let buffer = UnsafeRawBufferPointer(start: bytes, count: length)
        return buffer.contains { $0 < 32 } ? String(decoding: buffer.filter { $0 >= 32 }, as: UTF8.self) : string
    }
}
