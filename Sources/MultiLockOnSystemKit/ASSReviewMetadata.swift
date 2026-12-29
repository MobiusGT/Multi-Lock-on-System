import CryptoKit
import Foundation

/// Version 1 uses the Effect column for the record type and Name for the cue UUID.
/// The file and cue records are compact JSON. The three transcript rows stay readable in an ASS editor.
public struct ASSReviewMetadata: Equatable, Sendable {
    public struct Track: Codable, Equatable, Sendable {
        public let title: String
        public let language: String
        public let isDefault: Bool
        public let isForced: Bool

        public init(title: String = "English", language: String = "eng", isDefault: Bool = true, isForced: Bool = false) {
            self.title = title
            self.language = language
            self.isDefault = isDefault
            self.isForced = isForced
        }
    }

    public struct File: Codable, Equatable, Sendable {
        public let version: Int
        public let appVersion: String
        public let sourceLanguage: String
        public let track: Track
    }

    public struct Event: Codable, Hashable, Sendable {
        public let startMs: Int
        public let endMs: Int
        public let style: String
        public let textHash: String
        /// Absent for dialogue so existing review payloads retain their exact bytes.
        public let isComment: Bool?

        init(_ event: KaraokeScriptEvent) {
            startMs = event.startMs
            endMs = event.endMs
            let name = event.style.utf8.count <= 256 ? safe(event.style) : ""
            style = name.isEmpty ? "#" + Self.hash(event.style) : name
            textHash = Self.hash(event.text)
            isComment = event.isComment ? true : nil
        }

        private static func hash(_ text: String) -> String {
            Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
        }
    }

    public struct Cue: Codable, Equatable, Sendable {
        public let version: Int
        public let cueID: UUID
        public let startMs: Int
        public let endMs: Int
        public let song: SongTag
        public let isSign: Bool
        public let signComment: String
        public let locks: CueLockFlags
        public let userApprovedText: Bool
        public let userApprovedTiming: Bool
        public let userModifiedText: Bool
        public let userModifiedTiming: Bool
        public let isBookmarked: Bool
        public let speakerLabel: String
        public let frameTiming: FrameTiming?
        public let karaoke: CueKaraoke?
        /// 21s (S-183): optional foreign reference dialogue text (sanitized; strictly never a local file path).
        /// Omitted from JSON when `nil` so v1 payloads remain byte-identical.
        public let foreignReferenceText: String?
        public let eventCount: Int
        public let events: [Event]

        public init(
            version: Int,
            cueID: UUID,
            startMs: Int,
            endMs: Int,
            song: SongTag,
            isSign: Bool,
            signComment: String,
            locks: CueLockFlags,
            userApprovedText: Bool,
            userApprovedTiming: Bool,
            userModifiedText: Bool,
            userModifiedTiming: Bool,
            isBookmarked: Bool,
            speakerLabel: String,
            frameTiming: FrameTiming?,
            karaoke: CueKaraoke?,
            foreignReferenceText: String? = nil,
            eventCount: Int,
            events: [Event]
        ) {
            self.version = version
            self.cueID = cueID
            self.startMs = startMs
            self.endMs = endMs
            self.song = song
            self.isSign = isSign
            self.signComment = signComment
            self.locks = locks
            self.userApprovedText = userApprovedText
            self.userApprovedTiming = userApprovedTiming
            self.userModifiedText = userModifiedText
            self.userModifiedTiming = userModifiedTiming
            self.isBookmarked = isBookmarked
            self.speakerLabel = speakerLabel
            self.frameTiming = frameTiming
            self.karaoke = karaoke
            self.foreignReferenceText = foreignReferenceText
            self.eventCount = eventCount
            self.events = events
        }
    }

    public struct Record: Equatable, Sendable {
        public let cue: Cue
        public let stt: String
        public let romaji: String
        public let ai: String
        /// Zero-based Dialogue ordinals in the input, in original emission order.
        public let dialogueIndices: [Int]
    }

    public let file: File
    public let records: [Record]

    public enum ReadError: Error { case oversized, malformed, unmatchedEvents }

    private static let version = 1
    private static let textLimit = 64 * 1024
    private static let payloadLimit = 2 * 1024 * 1024
    private static let scriptLimit = 128 * 1024 * 1024

    // Only review fields cross this boundary. Never encode options, a project, source names,
    // model settings or worker configuration. Also guard against paths and secrets pasted into text.
    // Local folders follow `ProjectArchiveEngine.localPath`, so `Note:\N…`, `/whispers/` and `Room:204` stay. This adds
    // relative folders (`../a`, not `../..`), file servers, addresses of this Mac or its network, and named secrets.
    private static let privateValue = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}_.])\.\.?/(?!\.\.?(?:[/\s]|$))[^\s]|(?<![\p{L}\p{N}_.~])(?:~|\.\.?)\\(?!(?-i:[Nnh]))[^\s\\]"#
            + #"|\b(?:smb|afp|nfs|cifs|s?ftp|ssh|webdavs?)://|://\[|\[[\da-f:]+\]:\d|\b(?:\d{1,3}\.){3}\d{1,3}\b"#
            // A host without a dot, or with an ending that never exists on the internet.
            + #"|://(?:(?:[\w-]+\.)*(?:"# + privateHost + #")|[\w-]+)(?!\.?[\w-])|\b(?:localhost|[\w-]+\.(?:"# + privateHost + #")):\d{2,5}\b"#
            + #"|\b(?:api[-_ ]?key|password|secret|token|endpoint|credential)s?\s*[:=]"#
    )
    private static let privateHost = "localhost|localdomain|local|lan|internal|intranet|home|home\\.arpa|test|example|invalid"

    private static func safe(_ text: String) -> String {
        let whole = NSRange(text.startIndex..., in: text)
        guard text.utf8.count <= textLimit,
              privateValue.firstMatch(in: text, range: whole) == nil,
              ProjectArchiveEngine.localPath.firstMatch(in: text, range: whole) == nil,
              DiagnosticRedactor.redact(text) == text else { return "" }
        return text
    }

    fileprivate static func isSafeForeignReferenceText(_ text: String) -> Bool {
        safe(text) == text
    }

    // Inspect decoded string values, so JSON escapes for ordinary ASS overrides never
    // resemble network paths. A private nested field disqualifies the entire karaoke style.
    private static func shareable(_ karaoke: CueKaraoke) -> CueKaraoke? {
        func allowed(_ item: Any) -> Bool {
            if let text = item as? String { return safe(text) == text }
            if let array = item as? [Any] { return array.allSatisfy(allowed) }
            if let fields = item as? [String: Any] {
                return fields.allSatisfy { safe($0.key) == $0.key && allowed($0.value) }
            }
            return true
        }
        guard let bytes = encode(karaoke), bytes.count <= payloadLimit,
              let fields = try? JSONSerialization.jsonObject(with: bytes), allowed(fields) else { return nil }
        return karaoke
    }

    private static func encode<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(value)
    }

    static func header(_ options: SubtitleExportOptions) -> String {
        let track = options.reviewTrack
        let file = File(
            version: version, appVersion: MLSCLICommandEngine.versionString, sourceLanguage: safe(options.sourceLanguage),
            track: Track(title: safe(track.title), language: safe(track.language), isDefault: track.isDefault, isForced: track.isForced)
        )
        let body = encode(file)?.base64EncodedString() ?? ""
        return "Comment: 0,0:00:00.00,0:00:00.00,Default,,0,0,0,mls:file,\(body)"
    }

    static func comments(for cue: ExportableSubtitleCue, ordinal: Int, lines: ArraySlice<String>, covered: Bool = false) -> [String] {
        // Only the final source comment is the cue. CHECK, TIMING and Romaji notes precede it.
        let source = covered ? lines.suffix(1) : lines
        let events = source.compactMap { line -> Event? in
            guard line.hasPrefix(covered ? "Comment:" : "Dialogue:"), let event = KaraokeScriptEvent(line: line) else { return nil }
            return Event(event)
        }
        guard let first = events.first, events.count <= KaraokeEventBudget.hardEventCeiling else { return [] }
        // Kit callers without persisted IDs still need a distinct, reproducible key within this file.
        let id = cue.cueID ?? UUID(uuidString: String(format: "00000000-0000-4000-8000-%012llx", ordinal))!
        let karaoke = cue.karaoke.flatMap(shareable)
        let sanitizedForeignRef: String? = cue.foreignReferenceText.flatMap { raw in
            let cleaned = safe(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }
        let data = Cue(
            version: version, cueID: id, startMs: cue.startMs, endMs: cue.endMs, song: cue.song,
            isSign: cue.isSign, signComment: safe(cue.signComment), locks: cue.cueLocks,
            userApprovedText: cue.userApprovedText, userApprovedTiming: cue.userApprovedTiming,
            userModifiedText: cue.userModifiedText, userModifiedTiming: cue.userModifiedTiming,
            isBookmarked: cue.isBookmarked, speakerLabel: safe(cue.speakerLabel), frameTiming: cue.frameTiming,
            karaoke: karaoke, foreignReferenceText: sanitizedForeignRef, eventCount: events.count, events: events
        )
        guard data.isValid, let payload = encode(data)?.base64EncodedString(), payload.utf8.count <= payloadLimit else { return [] }
        let start = ASSExporter.formatTimestamp(first.startMs), end = ASSExporter.formatTimestamp(first.endMs)
        let prefix = "Comment: 0,\(start),\(end),Default,\(id.uuidString),0,0,0,mls:"
        var comments = [prefix + "data," + payload]
        let romaji = cue.sttRomanized.isEmpty ? cue.romajiComment ?? "" : cue.sttRomanized
        for (kind, raw) in [("stt", cue.sttOriginal), ("romaji", romaji), ("ai", cue.sttEnglish)] {
            let text = safe(raw)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                comments.append(prefix + kind + "," + escape(text))
            }
        }
        return comments
    }

    // Escape scalars, not Characters. CRLF is a single Swift Character, and a literal \N
    // in a transcript must remain distinguishable from a real line break.
    private static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\", "{", "}": result += "\\" + String(scalar)
            case "\n": result += "\\N"
            case "\r": result += "\\r"
            case _ where CharacterSet.newlines.contains(scalar) || scalar == "\0":
                result += String(format: "\\u%04X", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    private static func unescape(_ text: String) throws -> String {
        var result = ""
        var scalars = text.unicodeScalars.makeIterator()
        while let scalar = scalars.next() {
            guard scalar == "\\" else { result.unicodeScalars.append(scalar); continue }
            switch scalars.next() {
            case "N": result += "\n"
            case "r": result += "\r"
            case "\\": result += "\\"
            case "{": result += "{"
            case "}": result += "}"
            case "u":
                var hex = ""
                for _ in 0..<4 {
                    guard let digit = scalars.next() else { throw ReadError.malformed }
                    hex.unicodeScalars.append(digit)
                }
                guard let code = UInt32(hex, radix: 16), let value = Unicode.Scalar(code) else { throw ReadError.malformed }
                result.unicodeScalars.append(value)
            default: throw ReadError.malformed
            }
        }
        guard result.utf8.count <= textLimit, !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              escape(result) == text else { throw ReadError.malformed }
        return result
    }
}

extension ASSReviewMetadata {
    /// Raw validated `mls:` review entries extracted for import without requiring every dialogue event to be unchanged.
    public struct RawEntry: Equatable, Sendable {
        public let cue: Cue
        public let stt: String
        public let romaji: String
        public let ai: String
    }

    public struct RawImport: Equatable, Sendable {
        public let file: File
        public let entries: [RawEntry]
    }

    /// Reads and validates `mls:` review comments with strict bounds without rejecting externally edited dialogue events.
    /// Returns `nil` when no `mls:` comments are present. Throws `.oversized` or `.malformed` on invalid metadata comments.
    public static func readForImport(
        _ script: String,
        maxScriptBytes: Int = 32 * 1024 * 1024,
        maxPayloadBytes: Int = 2 * 1024 * 1024,
        maxEventCount: Int = 100_000
    ) throws -> RawImport? {
        let effectiveScriptLimit = min(scriptLimit, max(1, maxScriptBytes))
        let effectivePayloadLimit = min(payloadLimit, max(1, maxPayloadBytes))
        guard script.utf8.count <= effectiveScriptLimit else { throw ReadError.oversized }
        guard script.contains("mls:") else { return nil }
        var file: File?
        var cues: [Cue] = []
        var ids = Set<UUID>()
        var transcripts: [UUID: [String: String]] = [:]
        var eventCount = 0
        var inEvents = false
        var eventColumns = KaraokeScriptEvent.columns
        var remaining = script[...]
        while !remaining.isEmpty {
            let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
            var line = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            if line.last == "\r" { line = line.dropLast() }
            let trimmed = line.drop { $0 == " " || $0 == "\t" || $0 == "\u{FEFF}" }
            if trimmed.first == "[" {
                inEvents = trimmed.trimmingCharacters(in: .whitespaces).lowercased() == "[events]"
                continue
            }
            guard inEvents else { continue }
            if trimmed.lowercased().hasPrefix("format:") {
                if let colon = trimmed.firstIndex(of: ":") {
                    let named = trimmed[trimmed.index(after: colon)...]
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                    if named.last == "text" { eventColumns = named }
                }
                continue
            }
            let lowerPrefix = trimmed.prefix(9).lowercased()
            guard lowerPrefix.hasPrefix("comment:") || lowerPrefix.hasPrefix("dialogue:") else { continue }
            eventCount += 1
            if eventCount & 511 == 0 { try Task.checkCancellation() }
            guard eventCount <= maxEventCount else { throw ReadError.oversized }
            guard trimmed.utf8.count <= effectivePayloadLimit + 256 else { throw ReadError.oversized }
            guard let event = KaraokeScriptEvent(line: trimmed, columns: eventColumns) else {
                if lowerPrefix.hasPrefix("comment:") && trimmed.contains("mls:") {
                    throw ReadError.malformed
                }
                continue
            }
            guard event.isComment, event.effect.hasPrefix("mls:") else { continue }
            if event.effect == "mls:file" {
                guard file == nil else { throw ReadError.malformed }
                let header = try decode(File.self, event.text, maxBytes: effectivePayloadLimit)
                guard header.version == version, !header.appVersion.isEmpty else { throw ReadError.malformed }
                file = header
                continue
            }
            guard let id = UUID(uuidString: event.actor) else { throw ReadError.malformed }
            switch event.effect {
            case "mls:data":
                let cue = try decode(Cue.self, event.text, maxBytes: effectivePayloadLimit)
                guard cue.cueID == id, ids.insert(id).inserted, cue.isValid else { throw ReadError.malformed }
                cues.append(cue)
            case "mls:stt", "mls:romaji", "mls:ai":
                guard !event.text.isEmpty, transcripts[id]?[event.effect] == nil else { throw ReadError.malformed }
                transcripts[id, default: [:]][event.effect] = try unescape(event.text)
            default:
                throw ReadError.malformed
            }
        }
        guard file != nil || !cues.isEmpty || !transcripts.isEmpty else { return nil }
        guard let file, transcripts.keys.allSatisfy(ids.contains) else { throw ReadError.malformed }
        // Hidden sources cannot grant approvals to a similar visible dialogue on import.
        let entries = cues.filter { !$0.events.contains { $0.isComment == true } }.map { cue in
            let text = transcripts[cue.cueID]
            return RawEntry(
                cue: cue,
                stt: text?["mls:stt"] ?? "",
                romaji: text?["mls:romaji"] ?? "",
                ai: text?["mls:ai"] ?? ""
            )
        }
        return RawImport(file: file, entries: entries)
    }

    /// Returns nil for ordinary ASS. Never attach a partial record or use the same event twice.
    public static func read(_ script: String) throws -> Self? {
        guard script.utf8.count <= scriptLimit else { throw ReadError.oversized }
        guard script.contains("mls:") else { return nil }
        var file: File?
        var cues: [Cue] = []
        var ids = Set<UUID>()
        var transcripts: [UUID: [String: String]] = [:]
        var positions: [Event: [Int]] = [:]
        var dialogueCount = 0
        var sources: [Event: Int] = [:]
        var inEvents = false
        var remaining = script[...]
        while !remaining.isEmpty {
            let end = remaining.firstIndex(where: \.isNewline) ?? remaining.endIndex
            let line = remaining[..<end]
            remaining = remaining[end...].dropFirst()
            if line.first == "[" {
                inEvents = line == "[Events]"
                continue
            }
            guard inEvents, line.hasPrefix("Comment:") || line.hasPrefix("Dialogue:") else { continue }
            guard line.utf8.count <= payloadLimit + 256 else { throw ReadError.oversized }
            guard let event = KaraokeScriptEvent(line: line) else { throw ReadError.malformed }
            if !event.isComment {
                guard dialogueCount < 500_000 else { throw ReadError.oversized }
                positions[Event(event), default: []].append(dialogueCount)
                dialogueCount += 1
                continue
            }
            if event.effect.isEmpty {
                sources[Event(event), default: 0] += 1
                continue
            }
            guard event.effect.hasPrefix("mls:") else { continue }
            if event.effect == "mls:file" {
                guard file == nil else { throw ReadError.malformed }
                let header = try decode(File.self, event.text)
                guard header.version == version, !header.appVersion.isEmpty else { throw ReadError.malformed }
                file = header
                continue
            }
            guard let id = UUID(uuidString: event.actor) else { throw ReadError.malformed }
            switch event.effect {
            case "mls:data":
                let cue = try decode(Cue.self, event.text)
                guard cue.cueID == id, ids.insert(id).inserted, cue.isValid else { throw ReadError.malformed }
                cues.append(cue)
            case "mls:stt", "mls:romaji", "mls:ai":
                guard !event.text.isEmpty, transcripts[id]?[event.effect] == nil else { throw ReadError.malformed }
                transcripts[id, default: [:]][event.effect] = try unescape(event.text)
            default: throw ReadError.malformed
            }
        }
        guard file != nil || !cues.isEmpty || !transcripts.isEmpty else { return nil }
        guard let file, transcripts.keys.allSatisfy(ids.contains) else { throw ReadError.malformed }
        let records = try cues.map { cue in
            let indices = try cue.events.compactMap { key -> Int? in
                if key.isComment == true {
                    guard let count = sources[key], count > 0 else { throw ReadError.unmatchedEvents }
                    sources[key] = count - 1
                    return nil
                }
                guard let index = positions[key]?.popLast() else { throw ReadError.unmatchedEvents }
                return index
            }
            let text = transcripts[cue.cueID]
            return Record(cue: cue, stt: text?["mls:stt"] ?? "", romaji: text?["mls:romaji"] ?? "",
                          ai: text?["mls:ai"] ?? "", dialogueIndices: indices)
        }
        return Self(file: file, records: records)
    }

    private static func decode<T: Codable>(_ type: T.Type, _ text: String, maxBytes: Int = payloadLimit) throws -> T {
        guard text.utf8.count <= maxBytes else { throw ReadError.oversized }
        // The v1 writer uses canonical sorted JSON. Re-encoding catches duplicate fields,
        // lossy fallback decoders in legacy styles, unknown keys and noncanonical Base64.
        guard let bytes = Data(base64Encoded: text), bytes.count <= maxBytes,
              bytes.first == UInt8(ascii: "{"), bytes.last == UInt8(ascii: "}"),
              bytes.base64EncodedString() == text,
              let value = try? JSONDecoder().decode(type, from: bytes), encode(value) == bytes
        else { throw ReadError.malformed }
        return value
    }
}

private extension ASSReviewMetadata.Cue {
    func validInterval(startMs: Int, endMs: Int) -> Bool {
        (0...SubtitleTime.limit).contains(startMs) && (0...SubtitleTime.limit).contains(endMs) && startMs <= endMs
    }

    var isValid: Bool {
        let limit = SubtitleTime.limit
        guard version == ASSReviewMetadata.version, validInterval(startMs: startMs, endMs: endMs),
              events.allSatisfy({ validInterval(startMs: $0.startMs, endMs: $0.endMs) }),
              locks.isSubset(of: .all), (1...KaraokeEventBudget.hardEventCeiling).contains(eventCount),
              eventCount == events.count else { return false }
        for edge in [frameTiming?.start, frameTiming?.end].compactMap({ $0 }) {
            guard (0...limit).contains(edge.ms), (0...limit / 10).contains(edge.centiseconds) else { return false }
        }
        if let karaoke {
            guard !karaoke.syllables.isEmpty, (0...limit / 10).contains(karaoke.leadCs),
                  karaoke.syllables.allSatisfy({ (0...limit / 10).contains($0.durationCs) }) else { return false }
        }
        if let foreignRef = foreignReferenceText {
            let trimmed = foreignRef.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, ASSReviewMetadata.isSafeForeignReferenceText(foreignRef) else { return false }
        }
        return true
    }
}
