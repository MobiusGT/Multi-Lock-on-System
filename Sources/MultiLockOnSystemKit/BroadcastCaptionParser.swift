import Foundation

// MARK: - 12-21a ARIB STD-B24 & EIA-608 (.scc) Broadcast Captions Parser

public enum BroadcastCaptionStandard: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case eia608 = "eia_608"
    case aribSTDB24 = "arib_std_b24"

    public var title: String {
        switch self {
        case .eia608: "EIA-608 (.scc)"
        case .aribSTDB24: "ARIB STD-B24"
        }
    }
}

/// Normalized broadcast caption cue compatible with Coverage Inspector CC lane and 12-20c Translate CC.
public struct BroadcastCaptionCue: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var languageCode: String
    public var standard: BroadcastCaptionStandard
    public var presentationMode: String?

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        languageCode: String,
        standard: BroadcastCaptionStandard,
        presentationMode: String? = nil
    ) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 1, endMs)
        self.id = id
        self.index = index
        self.startMs = safeStart
        self.endMs = safeEnd
        self.text = text
        self.languageCode = languageCode
        self.standard = standard
        self.presentationMode = presentationMode
    }

    /// Converts directly into a `12-20c` `RelaySourceCue` for `Translate CC` mode.
    public func toRelaySourceCue() -> RelaySourceCue {
        RelaySourceCue(
            cueID: id,
            index: index,
            startMs: startMs,
            endMs: endMs,
            rawText: text.replacingOccurrences(of: "\n", with: "\\N"),
            styleName: "BroadcastCC",
            actorName: nil,
            isItalic: false,
            isTopZone: false,
            isSignOrTypeset: false,
            isVectorDrawing: false
        )
    }

    /// Converts directly into a `SubCompareCue` for Sub Compare CC lanes and alignment.
    public func toSubCompareCue() -> SubCompareCue {
        SubCompareCue(
            id: id,
            index: index,
            startMs: startMs,
            endMs: endMs,
            text: text,
            rawText: text.replacingOccurrences(of: "\n", with: "\\N"),
            isItalic: false,
            isTopZone: false,
            styleName: "BroadcastCC",
            layer: 0,
            isASSFormat: false
        )
    }

    /// Converts directly into an `ExportableSubtitleCue`.
    public func toExportableSubtitleCue() -> ExportableSubtitleCue {
        ExportableSubtitleCue(
            index: index,
            startMs: startMs,
            endMs: endMs,
            zone: .bottom,
            text: text
        )
    }
}

public struct BroadcastCaptionParseResult: Equatable, Codable, Sendable {
    public var standard: BroadcastCaptionStandard
    public var cues: [BroadcastCaptionCue]
    public var warnings: [String]
    public var detectedFrameRate: Double?
    public var isDropFrame: Bool

    public init(
        standard: BroadcastCaptionStandard,
        cues: [BroadcastCaptionCue],
        warnings: [String] = [],
        detectedFrameRate: Double? = nil,
        isDropFrame: Bool = false
    ) {
        self.standard = standard
        self.cues = cues
        self.warnings = warnings
        self.detectedFrameRate = detectedFrameRate
        self.isDropFrame = isDropFrame
    }
}

// MARK: - EIA-608 / CEA-608 Scenarist `.scc` Parser

public enum EIA608SCCParser: Sendable {
    private static let maxInputBytes = 16 * 1024 * 1024
    private static let maxLineCount = 200_000
    private static let maxTokensPerLine = 4_096
    private static let defaultOpenEndDurationMs = 3_000

    private enum CaptionMode {
        case popOn
        case rollUp(rows: Int)
        case paintOn
    }

    /// Parses a Scenarist `.scc` (`Scenarist_SCC V1.0`) caption file with full SMPTE drop-frame (`;`)
    /// and non-drop-frame (`:`) timing, odd-parity stripping, Pop-On, Roll-Up, Paint-On, and `EDM` end times.
    public static func parse(
        _ content: String,
        nonDropFrameRate: Double = 29.97,
        languageCode: String = "eng"
    ) -> BroadcastCaptionParseResult {
        guard content.utf8.count <= maxInputBytes else {
            return BroadcastCaptionParseResult(
                standard: .eia608,
                cues: [],
                warnings: ["Input exceeds the 16 MB safety limit for .scc parsing."]
            )
        }

        let normalized = content
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count <= maxLineCount else {
            return BroadcastCaptionParseResult(
                standard: .eia608,
                cues: [],
                warnings: ["Input exceeds the 200,000-line safety limit for .scc parsing."]
            )
        }

        var warnings: [String] = []
        var sawHeader = false
        var sawDropFrame = false
        var sawNonDropFrame = false

        var mode: CaptionMode = .popOn
        var nonDisplayedLines: [String] = []
        var currentLine = ""
        var rollUpLines: [String] = []
        var rollUpActiveStartMs: Int? = nil

        var displayedCue: (startMs: Int, text: String, modeLabel: String)? = nil
        var emitted: [BroadcastCaptionCue] = []

        var lastControlPair: (UInt8, UInt8)? = nil
        var lastTimestampMs: Int = 0
        var activeRowCode: UInt8? = nil

        func flushCurrentLineInto(_ target: inout [String]) {
            let trimmed = currentLine.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                target.append(trimmed)
            }
            currentLine = ""
        }

        func commitDisplayedCue(endMs: Int) {
            guard let active = displayedCue else { return }
            let cleanText = active.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanText.isEmpty {
                let finalEnd = max(active.startMs + 200, endMs)
                emitted.append(
                    BroadcastCaptionCue(
                        index: emitted.count + 1,
                        startMs: active.startMs,
                        endMs: finalEnd,
                        text: cleanText,
                        languageCode: languageCode,
                        standard: .eia608,
                        presentationMode: active.modeLabel
                    )
                )
            }
            displayedCue = nil
        }

        func commitRollUpBuffer(endMs: Int) {
            flushCurrentLineInto(&rollUpLines)
            let joined = rollUpLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty, let start = rollUpActiveStartMs {
                let finalEnd = max(start + 200, endMs)
                emitted.append(
                    BroadcastCaptionCue(
                        index: emitted.count + 1,
                        startMs: start,
                        endMs: finalEnd,
                        text: joined,
                        languageCode: languageCode,
                        standard: .eia608,
                        presentationMode: "Roll-Up"
                    )
                )
            }
            rollUpLines.removeAll()
            rollUpActiveStartMs = nil
        }

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            if line.lowercased().hasPrefix("scenarist_scc") {
                sawHeader = true
                continue
            }

            // Split timestamp from hex word pairs (tab or spaces).
            let tokens = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
            guard tokens.count >= 2 else {
                warnings.append("Skipped malformed .scc line without caption bytes.")
                continue
            }
            let tcToken = String(tokens[0])
            guard let parsedTC = parseSMPTETimecode(tcToken, nonDropFrameRate: nonDropFrameRate) else {
                warnings.append("Skipped unparseable timecode “\(tcToken)”.")
                continue
            }
            if parsedTC.isDropFrame { sawDropFrame = true } else { sawNonDropFrame = true }
            let lineStartMs = parsedTC.milliseconds
            lastTimestampMs = max(lastTimestampMs, lineStartMs)

            // Each EIA-608 word pair advances approximately 1 frame (~33.367 ms at 29.97 fps).
            let frameDurationMs = 1000.0 / (parsedTC.isDropFrame ? (30_000.0 / 1001.0) : max(1.0, nonDropFrameRate))
            let pairTokens = tokens.dropFirst().prefix(maxTokensPerLine)

            for (pairOffset, rawPair) in pairTokens.enumerated() {
                guard let pair = parseHexWord(rawPair) else {
                    warnings.append("Ignored invalid hex word “\(rawPair)”.")
                    continue
                }
                let b1 = UInt8((pair >> 8) & 0x7F)
                let b2 = UInt8(pair & 0x7F)
                if b1 == 0x00 && b2 == 0x00 {
                    lastControlPair = nil
                    continue
                }

                let eventMs = lineStartMs + Int((Double(pairOffset) * frameDurationMs).rounded())

                // Control code range: b1 in 0x10...0x1F (Channel 1: 0x10..0x17, Channel 2: 0x18..0x1F).
                if b1 >= 0x10 && b1 <= 0x1F {
                    // EIA-608 transmits control pairs twice consecutively for noise immunity.
                    if let prev = lastControlPair, prev.0 == b1 && prev.1 == b2 {
                        lastControlPair = nil
                        continue
                    }
                    lastControlPair = (b1, b2)

                    let ch1B1 = (b1 >= 0x18) ? (b1 - 0x08) : b1

                    // Special North American character set (0x11 0x30..0x3F).
                    if ch1B1 == 0x11, (0x30...0x3F).contains(b2) {
                        if let ch = specialNorthAmericanCharacter(b2) {
                            appendText(ch, mode: mode, eventMs: eventMs, currentLine: &currentLine, rollUpActiveStartMs: &rollUpActiveStartMs)
                        }
                        continue
                    }

                    // Extended Western European characters (0x12 / 0x13 0x20..0x3F) replace preceding fallback char.
                    if (ch1B1 == 0x12 || ch1B1 == 0x13), (0x20...0x3F).contains(b2) {
                        if !currentLine.isEmpty { currentLine.removeLast() }
                        if let ch = extendedCharacter(page: ch1B1, code: b2) {
                            appendText(ch, mode: mode, eventMs: eventMs, currentLine: &currentLine, rollUpActiveStartMs: &rollUpActiveStartMs)
                        }
                        continue
                    }

                    // Mid-row style codes (0x11 0x20..0x2F) emit a single space per EIA-608 when mid-line.
                    if ch1B1 == 0x11, (0x20...0x2F).contains(b2) {
                        if !currentLine.isEmpty && !currentLine.hasSuffix(" ") {
                            currentLine.append(" ")
                        }
                        continue
                    }

                    // Miscellaneous control codes (0x14 / 0x15 0x20..0x2F).
                    if ch1B1 == 0x14 || ch1B1 == 0x15 {
                        switch b2 {
                        case 0x20: // RCL — Resume Caption Loading (Pop-On)
                            if case .rollUp = mode { commitRollUpBuffer(endMs: eventMs) }
                            mode = .popOn
                            activeRowCode = nil

                        case 0x21: // BS — Backspace
                            if !currentLine.isEmpty { currentLine.removeLast() }

                        case 0x25, 0x26, 0x27: // RU2, RU3, RU4 — Roll-Up Captions
                            let rowCount = Int(b2 - 0x23)
                            if case .popOn = mode {
                                commitDisplayedCue(endMs: eventMs)
                            }
                            mode = .rollUp(rows: rowCount)

                        case 0x29: // RDC — Resume Direct Captioning (Paint-On)
                            if case .rollUp = mode { commitRollUpBuffer(endMs: eventMs) }
                            mode = .paintOn

                        case 0x2C: // EDM — Erase Displayed Memory
                            commitDisplayedCue(endMs: eventMs)
                            if case .rollUp = mode {
                                commitRollUpBuffer(endMs: eventMs)
                            } else if case .paintOn = mode {
                                flushCurrentLineInto(&nonDisplayedLines)
                                let paintText = nonDisplayedLines.joined(separator: "\n")
                                if !paintText.isEmpty, let start = rollUpActiveStartMs {
                                    emitted.append(
                                        BroadcastCaptionCue(
                                            index: emitted.count + 1,
                                            startMs: start,
                                            endMs: max(start + 200, eventMs),
                                            text: paintText,
                                            languageCode: languageCode,
                                            standard: .eia608,
                                            presentationMode: "Paint-On"
                                        )
                                    )
                                }
                                nonDisplayedLines.removeAll()
                                rollUpActiveStartMs = nil
                            }

                        case 0x2D: // CR — Carriage Return (Roll-Up)
                            if case .rollUp(let maxRows) = mode {
                                flushCurrentLineInto(&rollUpLines)
                                if rollUpLines.count >= maxRows {
                                    commitRollUpBuffer(endMs: eventMs)
                                }
                            } else {
                                flushCurrentLineInto(&nonDisplayedLines)
                            }

                        case 0x2E: // ENM — Erase Non-Displayed Memory
                            nonDisplayedLines.removeAll()
                            currentLine = ""
                            activeRowCode = nil

                        case 0x2F: // EOC — End of Caption (flip Pop-On memory to screen)
                            commitDisplayedCue(endMs: eventMs)
                            flushCurrentLineInto(&nonDisplayedLines)
                            let text = nonDisplayedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                            nonDisplayedLines.removeAll()
                            activeRowCode = nil
                            if !text.isEmpty {
                                displayedCue = (startMs: eventMs, text: text, modeLabel: "Pop-On")
                            }

                        default:
                            break
                        }
                        continue
                    }

                    // Preamble Address Code (PAC): b2 in 0x40...0x7F signals cursor row position.
                    if (0x40...0x7F).contains(b2) {
                        let rowKey = (ch1B1 << 1) | ((b2 >= 0x60) ? 1 : 0)
                        if activeRowCode != nil && activeRowCode != rowKey {
                            switch mode {
                            case .rollUp:
                                flushCurrentLineInto(&rollUpLines)
                            case .popOn, .paintOn:
                                flushCurrentLineInto(&nonDisplayedLines)
                            }
                        }
                        activeRowCode = rowKey
                        continue
                    }

                    continue
                }

                // Printable basic characters (b1 and optional b2).
                lastControlPair = nil
                if let ch1 = basicCharacter(b1) {
                    appendText(ch1, mode: mode, eventMs: eventMs, currentLine: &currentLine, rollUpActiveStartMs: &rollUpActiveStartMs)
                }
                if let ch2 = basicCharacter(b2) {
                    appendText(ch2, mode: mode, eventMs: eventMs, currentLine: &currentLine, rollUpActiveStartMs: &rollUpActiveStartMs)
                }
            }
        }

        // Flush any trailing open caption safely.
        if let active = displayedCue {
            commitDisplayedCue(endMs: max(active.startMs + defaultOpenEndDurationMs, lastTimestampMs + 1_500))
        }
        if case .rollUp = mode {
            commitRollUpBuffer(endMs: max((rollUpActiveStartMs ?? lastTimestampMs) + defaultOpenEndDurationMs, lastTimestampMs + 1_500))
        } else if case .paintOn = mode {
            flushCurrentLineInto(&nonDisplayedLines)
            let paintText = nonDisplayedLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !paintText.isEmpty, let start = rollUpActiveStartMs {
                emitted.append(
                    BroadcastCaptionCue(
                        index: emitted.count + 1,
                        startMs: start,
                        endMs: max(start + defaultOpenEndDurationMs, lastTimestampMs + 1_500),
                        text: paintText,
                        languageCode: languageCode,
                        standard: .eia608,
                        presentationMode: "Paint-On"
                    )
                )
            }
        }

        if !sawHeader && emitted.isEmpty {
            warnings.append("Missing Scenarist_SCC V1.0 header and no valid captions were decoded.")
        }

        let detectedFPS = sawDropFrame ? (30_000.0 / 1001.0) : (sawNonDropFrame ? nonDropFrameRate : nil)
        return BroadcastCaptionParseResult(
            standard: .eia608,
            cues: emitted,
            warnings: warnings,
            detectedFrameRate: detectedFPS,
            isDropFrame: sawDropFrame
        )
    }

    private static func appendText(
        _ chunk: String,
        mode: CaptionMode,
        eventMs: Int,
        currentLine: inout String,
        rollUpActiveStartMs: inout Int?
    ) {
        if case .rollUp = mode, rollUpActiveStartMs == nil {
            rollUpActiveStartMs = eventMs
        } else if case .paintOn = mode, rollUpActiveStartMs == nil {
            rollUpActiveStartMs = eventMs
        }
        currentLine.append(chunk)
    }

    /// Parses `HH:MM:SS;FF` (drop-frame 29.97) or `HH:MM:SS:FF` (non-drop-frame).
    public static func parseSMPTETimecode(
        _ raw: String,
        nonDropFrameRate: Double = 29.97
    ) -> (milliseconds: Int, isDropFrame: Bool)? {
        guard nonDropFrameRate.isFinite, (1...120).contains(nonDropFrameRate),
              let nominal = Int(exactly: nonDropFrameRate.rounded()) else { return nil }
        let isDropFrame = raw.contains(";")
        let normalized = raw.replacingOccurrences(of: ";", with: ":")
        let parts = normalized.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4,
              let hh = Int(parts[0]),
              let mm = Int(parts[1]),
              let ss = Int(parts[2]),
              let ff = Int(parts[3]),
              hh >= 0, hh < 100,
              mm >= 0, mm < 60,
              ss >= 0, ss < 60,
              ff >= 0, ff < (isDropFrame ? 30 : nominal)
        else { return nil }

        if isDropFrame {
            let totalMinutes = hh * 60 + mm
            let droppedFrames = 2 * (totalMinutes - totalMinutes / 10)
            let totalFrames = max(0, ((hh * 3600 + mm * 60 + ss) * 30 + ff) - droppedFrames)
            let ms = Int((Double(totalFrames) * 1001.0 / 30.0).rounded())
            return (ms, true)
        } else {
            let fps = nonDropFrameRate
            let nominalIntFPS = nominal
            let totalFrames = (hh * 3600 + mm * 60 + ss) * nominalIntFPS + ff
            let ms = Int((Double(totalFrames) * 1000.0 / fps).rounded())
            return (ms, false)
        }
    }

    private static func parseHexWord(_ token: Substring) -> UInt16? {
        guard token.count == 4 else { return nil }
        return UInt16(token, radix: 16)
    }

    private static func basicCharacter(_ byte: UInt8) -> String? {
        guard byte >= 0x20 && byte <= 0x7F else { return nil }
        switch byte {
        case 0x2A: return "á"
        case 0x5C: return "é"
        case 0x5E: return "í"
        case 0x5F: return "ó"
        case 0x60: return "ú"
        case 0x7B: return "ç"
        case 0x7C: return "÷"
        case 0x7D: return "Ñ"
        case 0x7E: return "ñ"
        case 0x7F: return "█"
        default:
            return String(UnicodeScalar(byte))
        }
    }

    private static func specialNorthAmericanCharacter(_ code: UInt8) -> String? {
        switch code {
        case 0x30: "®"
        case 0x31: "°"
        case 0x32: "½"
        case 0x33: "¿"
        case 0x34: "™"
        case 0x35: "¢"
        case 0x36: "£"
        case 0x37: "♪"
        case 0x38: "à"
        case 0x39: " "
        case 0x3A: "è"
        case 0x3B: "â"
        case 0x3C: "ê"
        case 0x3D: "î"
        case 0x3E: "ô"
        case 0x3F: "û"
        default: nil
        }
    }

    private static func extendedCharacter(page: UInt8, code: UInt8) -> String? {
        if page == 0x12 {
            let table: [UInt8: String] = [
                0x20: "Á", 0x21: "É", 0x22: "Ó", 0x23: "Ú", 0x24: "Ü", 0x25: "ü",
                0x26: "‘", 0x27: "¡", 0x28: "*", 0x29: "'", 0x2A: "—", 0x2B: "©",
                0x2C: "℠", 0x2D: "•", 0x2E: "“", 0x2F: "”", 0x30: "À", 0x31: "Â",
                0x32: "Ç", 0x33: "È", 0x34: "Ê", 0x35: "Ë", 0x36: "ë", 0x37: "Î",
                0x38: "Ï", 0x39: "ï", 0x3A: "Ô", 0x3B: "Ù", 0x3C: "ù", 0x3D: "Û",
                0x3E: "«", 0x3F: "»",
            ]
            return table[code]
        } else {
            let table: [UInt8: String] = [
                0x20: "Ã", 0x21: "ã", 0x22: "Í", 0x23: "Ì", 0x24: "ì", 0x25: "Ò",
                0x26: "ò", 0x27: "Õ", 0x28: "õ", 0x29: "{", 0x2A: "}", 0x2B: "\\",
                0x2C: "^", 0x2D: "_", 0x2E: "|", 0x2F: "~", 0x30: "Ä", 0x31: "ä",
                0x32: "Ö", 0x33: "ö", 0x34: "ß", 0x35: "¥", 0x36: "¤", 0x37: "¦",
                0x38: "Å", 0x39: "å", 0x3A: "Ø", 0x3B: "ø", 0x3C: "┌", 0x3D: "┐",
                0x3E: "└", 0x3F: "┘",
            ]
            return table[code]
        }
    }
}

// MARK: - ARIB STD-B24 Japanese Broadcast Captions Parser

public enum ARIBCaptionParser: Sendable {
    private static let maxInputBytes = 16 * 1024 * 1024
    private static let maxRecords = 100_000
    private static let defaultCueDurationMs = 3_000

    /// Common ARIB STD-B24 additional-symbol (gaiji) mappings keyed by 2-byte JIS row-cell (`0x7A..0x7E`).
    private static let aribAdditionalSymbols: [UInt16: String] = [
        0x7A50: "[HV]",
        0x7A51: "[SD]",
        0x7A52: "[P]",
        0x7A53: "[W]",
        0x7A54: "[MV]",
        0x7A55: "[手]",
        0x7A56: "[字]",
        0x7A57: "[双]",
        0x7A58: "[デ]",
        0x7A59: "[S]",
        0x7A5A: "[二]",
        0x7A5B: "[多]",
        0x7A5C: "[解]",
        0x7A5D: "[SS]",
        0x7A5E: "[B]",
        0x7A5F: "[N]",
        0x7A60: "■",
        0x7A61: "●",
        0x7A62: "[天]",
        0x7A63: "[交]",
        0x7A64: "[映]",
        0x7A65: "[無]",
        0x7A66: "[料]",
        0x7A67: "☎",
        0x7A68: "[前]",
        0x7A69: "[後]",
        0x7A6A: "[再]",
        0x7A6B: "[新]",
        0x7A6C: "[初]",
        0x7A6D: "[終]",
        0x7A6E: "[生]",
        0x7A6F: "[販]",
        0x7A70: "[声]",
        0x7A71: "[吹]",
        0x7A72: "[PPV]",
        0x7C21: "➔",
        0x7C22: "‼",
        0x7C23: "⁉",
        0x7D21: "♪",
        0x7D22: "♫",
    ]

    /// Parses extracted ARIB STD-B24 caption streams or timed sidecars:
    /// - Timed text records (`HH:MM:SS.mmm --> HH:MM:SS.mmm` or `[HH:MM:SS.mmm] <payload>`) containing
    ///   UTF-8 / ISO-2022-JP / ARIB CSI/ESC/C1 control codes, OR
    /// - Binary ARIB STD-B24 data-group records (`0x80`/`0x81` caption statement groups with optional 8-byte ms header).
    public static func parse(
        data: Data,
        languageCode: String = "jpn"
    ) -> BroadcastCaptionParseResult {
        guard !data.isEmpty else {
            return BroadcastCaptionParseResult(standard: .aribSTDB24, cues: [], warnings: ["ARIB caption input is empty."])
        }
        guard data.count <= maxInputBytes else {
            return BroadcastCaptionParseResult(
                standard: .aribSTDB24,
                cues: [],
                warnings: ["ARIB caption input exceeds the 16 MB safety limit."]
            )
        }

        // 1. Check for binary ARIB STD-B24 timed container (`ARIB` magic header + repeated [startMs:UInt32, endMs:UInt32, len:UInt32, bytes]).
        if data.count >= 4, data[0] == 0x41, data[1] == 0x52, data[2] == 0x49, data[3] == 0x42 {
            return parseBinaryTimedRecords(data: data, languageCode: languageCode)
        }

        // 2. Check for raw ARIB data group stream (data_group_id 0x80 / 0x81 or PES private 0x80 0xFF 0xF0).
        if isLikelyBinaryARIBDataGroup(data) {
            return parseRawDataGroups(data: data, languageCode: languageCode)
        }

        // 3. Parse timed sidecar text / extracted ARIB caption payload lines.
        return parseTimedTextSidecar(data: data, languageCode: languageCode)
    }

    /// Strips ARIB STD-B24 ESC/CSI/C1 control sequences and decodes JIS/UTF-8 text + gaiji symbols safely.
    public static func decodeCaptionPayload(_ bytes: Data) -> String {
        guard !bytes.isEmpty else { return "" }
        let raw = Array(bytes.prefix(65_536))
        var cleanedBytes: [UInt8] = []
        cleanedBytes.reserveCapacity(raw.count)

        var output = ""
        var inKanjiMode = false
        var inAdditionalSymbols = false
        var i = 0

        func flushCleanedUTF8() {
            guard !cleanedBytes.isEmpty else { return }
            if let str = String(bytes: cleanedBytes, encoding: .utf8) {
                output.append(str)
            } else if let str = String(bytes: cleanedBytes, encoding: .shiftJIS) {
                output.append(str)
            } else if let str = String(bytes: cleanedBytes, encoding: .japaneseEUC) {
                output.append(str)
            } else {
                output.append(String(decoding: cleanedBytes, as: UTF8.self))
            }
            cleanedBytes.removeAll(keepingCapacity: true)
        }

        while i < raw.count {
            let b = raw[i]

            // CSI sequence: 0x9B <params 0x20..0x3F>* <final 0x40..0x7E>
            if b == 0x9B {
                flushCleanedUTF8()
                i += 1
                var guardSteps = 0
                while i < raw.count && guardSteps < 64 {
                    let c = raw[i]
                    i += 1
                    guardSteps += 1
                    if c >= 0x40 && c <= 0x7E {
                        break
                    }
                }
                continue
            }

            // ESC sequence (ISO-2022 / ARIB G-set designation or CSI 0x1B 0x5B).
            if b == 0x1B {
                flushCleanedUTF8()
                if i + 1 >= raw.count { break }
                let next = raw[i + 1]
                // 7-bit CSI: ESC '['
                if next == 0x5B {
                    i += 2
                    var guardSteps = 0
                    while i < raw.count && guardSteps < 64 {
                        let c = raw[i]
                        i += 1
                        guardSteps += 1
                        if c >= 0x40 && c <= 0x7E { break }
                    }
                    continue
                }
                // Multi-byte G-set designation: ESC '$' <intermediate?> <final 0x30..0x7E>
                if next == 0x24 {
                    i += 2
                    // Optional intermediate byte (0x28..0x2F)
                    if i < raw.count && (0x28...0x2F).contains(raw[i]) {
                        i += 1
                    }
                    if i < raw.count && (0x30...0x7E).contains(raw[i]) {
                        let finalByte = raw[i]
                        i += 1
                        // 0x42 = JIS X 0208 Kanji, 0x39/0x3A/0x3B = ARIB Kanji / Additional Symbols
                        inKanjiMode = (finalByte == 0x42 || finalByte == 0x40 || finalByte == 0x39)
                        inAdditionalSymbols = (finalByte == 0x3B)
                    }
                    continue
                }
                // Single-byte G-set designation: ESC '(' / ')' / '*' / '+' <final 0x30..0x7E>
                if (0x28...0x2F).contains(next) {
                    i += 2
                    if i < raw.count && (0x30...0x7E).contains(raw[i]) {
                        let finalByte = raw[i]
                        i += 1
                        if finalByte == 0x42 || finalByte == 0x4A || finalByte == 0x30 || finalByte == 0x31 {
                            inKanjiMode = false
                            inAdditionalSymbols = false
                        }
                    }
                    continue
                }
                // Locking/single shift or unknown 2-byte ESC
                i += 2
                continue
            }

            // ARIB C1 control codes (0x80...0x9F): colors, sizes, macros, TIME wait.
            if b >= 0x80 && b <= 0x9F {
                // Only treat as C1 control if it is NOT a valid UTF-8 multibyte sequence start/continuation.
                if isValidUTF8SequenceStart(raw, at: i) {
                    let seqLen = utf8SequenceLength(b)
                    let end = min(raw.count, i + seqLen)
                    cleanedBytes.append(contentsOf: raw[i..<end])
                    i = end
                    continue
                }
                flushCleanedUTF8()
                switch b {
                case 0x9D: // TIME control: 0x9D <0x20> <duration_byte>
                    i += min(3, raw.count - i)
                case 0x92, 0x93, 0x94, 0x95, 0x98, 0x9A: // Parameterized C1 codes (RPC, SPL, STL, MACRO, etc.)
                    i += min(2, raw.count - i)
                default:
                    i += 1
                }
                continue
            }

            // C0 controls
            if b < 0x20 {
                flushCleanedUTF8()
                switch b {
                case 0x0C: // CS — Clear Screen
                    if !output.isEmpty && !output.hasSuffix("\n") {
                        output.append("\n")
                    }
                case 0x0D, 0x0A: // APR / LF — Newline
                    if !output.hasSuffix("\n") {
                        output.append("\n")
                    }
                case 0x09: // APF — Space forward
                    output.append(" ")
                case 0x16, 0x1C, 0x1D, 0x1E, 0x1F: // APS / parameterized C0
                    i += min(3, raw.count - i)
                    continue
                default:
                    break
                }
                i += 1
                continue
            }

            // Two-byte JIS / ARIB Additional Symbols when in explicit ESC '$' mode.
            if (inKanjiMode || inAdditionalSymbols), (0x21...0x7E).contains(b), i + 1 < raw.count {
                let b2 = raw[i + 1]
                if (0x21...0x7E).contains(b2) {
                    flushCleanedUTF8()
                    let code = (UInt16(b) << 8) | UInt16(b2)
                    if let symbol = aribAdditionalSymbols[code] {
                        output.append(symbol)
                    } else {
                        let iso2022 = Data([0x1B, 0x24, 0x42, b, b2, 0x1B, 0x28, 0x42])
                        if let decoded = String(data: iso2022, encoding: .iso2022JP) {
                            output.append(decoded)
                        }
                    }
                    i += 2
                    continue
                }
            }

            // UTF-8 multi-byte sequence preservation (0xC2...0xF4).
            if b >= 0xC2 && b <= 0xF4, isValidUTF8SequenceStart(raw, at: i) {
                let seqLen = utf8SequenceLength(b)
                let end = min(raw.count, i + seqLen)
                cleanedBytes.append(contentsOf: raw[i..<end])
                i = end
                continue
            }

            cleanedBytes.append(b)
            i += 1
        }

        flushCleanedUTF8()

        // Normalize whitespace per line while keeping genuine line breaks.
        let cleanedLines = output
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return cleanedLines.joined(separator: "\n")
    }

    // MARK: - Sub-Parsers

    private static func parseBinaryTimedRecords(data: Data, languageCode: String) -> BroadcastCaptionParseResult {
        // Format: "ARIB" (4 bytes) + repeated [startMs: UInt32 BE, endMs: UInt32 BE, len: UInt32 BE, payload]
        var offset = 4
        var cues: [BroadcastCaptionCue] = []
        var warnings: [String] = []
        var recordCount = 0

        while offset + 12 <= data.count && recordCount < maxRecords {
            recordCount += 1
            let startMs = Int(readUInt32BE(data, at: offset))
            let endMs = Int(readUInt32BE(data, at: offset + 4))
            let length = Int(readUInt32BE(data, at: offset + 8))
            offset += 12

            guard length >= 0, offset + length <= data.count else {
                warnings.append("Truncated ARIB timed record at byte offset \(offset).")
                break
            }
            let payload = data.subdata(in: offset..<(offset + length))
            offset += length

            let decoded = decodeCaptionPayload(payload)
            guard !decoded.isEmpty else { continue }
            let safeEnd = endMs > startMs ? endMs : (startMs + defaultCueDurationMs)
            cues.append(
                BroadcastCaptionCue(
                    index: cues.count + 1,
                    startMs: startMs,
                    endMs: safeEnd,
                    text: decoded,
                    languageCode: languageCode,
                    standard: .aribSTDB24,
                    presentationMode: "ARIB Timed"
                )
            )
        }

        return BroadcastCaptionParseResult(standard: .aribSTDB24, cues: cues, warnings: warnings)
    }

    private static func isLikelyBinaryARIBDataGroup(_ data: Data) -> Bool {
        guard data.count >= 5 else { return false }
        // Synchronized PES private caption header 0x80 0xFF 0xF0 or data_group_id (0x80/0x81) with data_group_size.
        if data[0] == 0x80 && data[1] == 0xFF && data[2] == 0xF0 {
            return true
        }
        if (data[0] == 0x80 || data[0] == 0x81) && data[1] == 0x00 && data[2] == 0x00 {
            return true
        }
        return false
    }

    private static func parseRawDataGroups(data: Data, languageCode: String) -> BroadcastCaptionParseResult {
        var offset = 0
        if data.count >= 3 && data[0] == 0x80 && data[1] == 0xFF && data[2] == 0xF0 {
            offset = 3
        }
        var cues: [BroadcastCaptionCue] = []
        var warnings: [String] = []
        var cursorMs = 0
        var groupsParsed = 0

        while offset + 5 <= data.count && groupsParsed < maxRecords {
            groupsParsed += 1
            let groupID = data[offset]
            let groupSize = Int(readUInt16BE(data, at: offset + 3))
            offset += 5
            guard groupSize >= 0, offset + groupSize <= data.count else {
                warnings.append("Truncated ARIB data group at byte offset \(offset).")
                break
            }
            let body = data.subdata(in: offset..<(offset + groupSize))
            offset += groupSize
            // Optional trailing CRC-16
            if offset + 2 <= data.count { offset += 2 }

            // Caption statement groups use id 0x81..0x88 (0x80 is management data).
            let maskedID = (groupID >> 2) & 0x3F
            guard maskedID >= 1 || groupID == 0x81 else { continue }

            // Statement header is typically 4 bytes (TMD + data_unit_loop_length) before unit 0x1F 0x20.
            let payload: Data
            if body.count > 9, body[4] == 0x1F {
                let unitLen = (Int(body[6]) << 16) | (Int(body[7]) << 8) | Int(body[8])
                let end = min(body.count, 9 + max(0, unitLen))
                payload = body.subdata(in: 9..<end)
            } else {
                payload = body
            }

            let decoded = decodeCaptionPayload(payload)
            if !decoded.isEmpty {
                cues.append(
                    BroadcastCaptionCue(
                        index: cues.count + 1,
                        startMs: cursorMs,
                        endMs: cursorMs + defaultCueDurationMs,
                        text: decoded,
                        languageCode: languageCode,
                        standard: .aribSTDB24,
                        presentationMode: "ARIB Data Group"
                    )
                )
                cursorMs += defaultCueDurationMs
            }
        }

        return BroadcastCaptionParseResult(standard: .aribSTDB24, cues: cues, warnings: warnings)
    }

    private static func parseTimedTextSidecar(data: Data, languageCode: String) -> BroadcastCaptionParseResult {
        // Split on newlines at byte level so ESC/C1 control codes embedded in each line stay intact.
        let bytes = Array(data)
        var lines: [Data] = []
        var lineStart = 0
        for idx in bytes.indices {
            if bytes[idx] == 0x0A {
                var lineEnd = idx
                if lineEnd > lineStart && bytes[lineEnd - 1] == 0x0D { lineEnd -= 1 }
                lines.append(Data(bytes[lineStart..<lineEnd]))
                lineStart = idx + 1
                if lines.count >= maxRecords { break }
            }
        }
        if lineStart < bytes.count && lines.count < maxRecords {
            lines.append(Data(bytes[lineStart..<bytes.count]))
        }

        var cues: [BroadcastCaptionCue] = []
        var warnings: [String] = []
        var pendingRange: (startMs: Int, endMs: Int)? = nil
        var pendingTextLines: [String] = []

        func flushPending() {
            guard let range = pendingRange else { return }
            let joined = pendingTextLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                cues.append(
                    BroadcastCaptionCue(
                        index: cues.count + 1,
                        startMs: range.startMs,
                        endMs: max(range.startMs + 200, range.endMs),
                        text: joined,
                        languageCode: languageCode,
                        standard: .aribSTDB24,
                        presentationMode: "ARIB Sidecar"
                    )
                )
            }
            pendingRange = nil
            pendingTextLines.removeAll()
        }

        for lineData in lines {
            if lineData.isEmpty {
                flushPending()
                continue
            }
            let asciiPrefix = String(decoding: lineData.prefix(48), as: UTF8.self)
                .replacingOccurrences(of: "\u{FEFF}", with: "")
                .trimmingCharacters(in: .whitespaces)

            // Pattern A: `HH:MM:SS.mmm --> HH:MM:SS.mmm` (or `,`)
            if let range = parseArrowTimeRange(asciiPrefix) {
                flushPending()
                pendingRange = range
                continue
            }

            // Pattern B: `[HH:MM:SS.mmm] <payload>` or `HH:MM:SS.mmm\t<payload>`
            if let (startMs, payloadOffset) = parseInlineTimestampPrefix(lineData) {
                flushPending()
                let payload = payloadOffset < lineData.count ? lineData.subdata(in: payloadOffset..<lineData.count) : Data()
                let decoded = decodeCaptionPayload(payload)
                if !decoded.isEmpty {
                    // Close previous open inline cue if needed.
                    if let prevIdx = cues.indices.last, cues[prevIdx].endMs > startMs && startMs > cues[prevIdx].startMs {
                        cues[prevIdx].endMs = startMs
                    }
                    cues.append(
                        BroadcastCaptionCue(
                            index: cues.count + 1,
                            startMs: startMs,
                            endMs: startMs + defaultCueDurationMs,
                            text: decoded,
                            languageCode: languageCode,
                            standard: .aribSTDB24,
                            presentationMode: "ARIB Timed"
                        )
                    )
                }
                continue
            }

            // Body line belonging to Pattern A range.
            if pendingRange != nil {
                let decoded = decodeCaptionPayload(lineData)
                if !decoded.isEmpty {
                    pendingTextLines.append(decoded)
                }
            }
        }
        flushPending()

        if cues.isEmpty {
            warnings.append("No timed ARIB STD-B24 caption records were found.")
        }

        return BroadcastCaptionParseResult(standard: .aribSTDB24, cues: cues, warnings: warnings)
    }

    private static func parseArrowTimeRange(_ line: String) -> (startMs: Int, endMs: Int)? {
        guard line.contains("-->") else { return nil }
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2,
              let start = parseClockMs(parts[0].trimmingCharacters(in: .whitespaces)),
              let end = parseClockMs(parts[1].trimmingCharacters(in: .whitespaces))
        else { return nil }
        return (start, max(start + 1, end))
    }

    private static func parseInlineTimestampPrefix(_ lineData: Data) -> (startMs: Int, payloadOffset: Int)? {
        let bytes = Array(lineData)
        var start = 0
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            start = 3
        }
        guard start < bytes.count else { return nil }

        // `[HH:MM:SS.mmm]`
        if bytes[start] == 0x5B {
            if let closeIdx = bytes[(start + 1)..<min(bytes.count, start + 24)].firstIndex(of: 0x5D) {
                let tcStr = String(decoding: bytes[(start + 1)..<closeIdx], as: UTF8.self)
                if let ms = parseClockMs(tcStr) {
                    var next = closeIdx + 1
                    while next < bytes.count && (bytes[next] == 0x20 || bytes[next] == 0x09) { next += 1 }
                    return (ms, next)
                }
            }
        }

        // `HH:MM:SS.mmm\t` or `HH:MM:SS.mmm `
        let limit = min(bytes.count, start + 16)
        if let sepIdx = bytes[start..<limit].firstIndex(where: { $0 == 0x09 || $0 == 0x20 }) {
            let tcStr = String(decoding: bytes[start..<sepIdx], as: UTF8.self)
            if let ms = parseClockMs(tcStr) {
                var next = sepIdx + 1
                while next < bytes.count && (bytes[next] == 0x20 || bytes[next] == 0x09) { next += 1 }
                return (ms, next)
            }
        }

        return nil
    }

    private static func parseClockMs(_ raw: String) -> Int? {
        let cleaned = raw.replacingOccurrences(of: ",", with: ".")
        let parts = cleaned.split(separator: ":")
        guard parts.count == 3 || parts.count == 2 else { return nil }
        let hh: Int
        let mm: Int
        let secPart: String
        if parts.count == 3 {
            guard let h = Int(parts[0]), let m = Int(parts[1]) else { return nil }
            hh = h
            mm = m
            secPart = String(parts[2])
        } else {
            hh = 0
            guard let m = Int(parts[0]) else { return nil }
            mm = m
            secPart = String(parts[1])
        }
        guard (0...99).contains(hh), mm >= 0, mm < 60, let sec = Double(secPart), sec.isFinite, sec >= 0, sec < 60.0 else {
            return nil
        }
        return Int(exactly: ((Double(hh * 3600 + mm * 60) + sec) * 1000.0).rounded())
    }

    private static func readUInt16BE(_ data: Data, at offset: Int) -> UInt16 {
        (UInt16(data[offset]) << 8) | UInt16(data[offset + 1])
    }

    private static func readUInt32BE(_ data: Data, at offset: Int) -> UInt32 {
        (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    private static func utf8SequenceLength(_ lead: UInt8) -> Int {
        if lead < 0x80 { return 1 }
        if (lead & 0xE0) == 0xC0 { return 2 }
        if (lead & 0xF0) == 0xE0 { return 3 }
        if (lead & 0xF8) == 0xF0 { return 4 }
        return 1
    }

    private static func isValidUTF8SequenceStart(_ bytes: [UInt8], at index: Int) -> Bool {
        let lead = bytes[index]
        guard lead >= 0xC2 && lead <= 0xF4 else { return false }
        let len = utf8SequenceLength(lead)
        guard index + len <= bytes.count else { return false }
        for offset in 1..<len {
            if (bytes[index + offset] & 0xC0) != 0x80 { return false }
        }
        return true
    }
}

// MARK: - Unified Broadcast Caption Entry Point

public enum BroadcastCaptionParser: Sendable {
    public static func parse(
        data: Data,
        filename: String,
        nonDropFrameRate: Double = 29.97
    ) -> BroadcastCaptionParseResult {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        if ext == "scc" {
            let text = String(decoding: data, as: UTF8.self)
            return EIA608SCCParser.parse(text, nonDropFrameRate: nonDropFrameRate)
        }
        if ext == "arib" || ext == "b24" {
            return ARIBCaptionParser.parse(data: data)
        }
        // Content sniffing for `.txt` or unknown extensions.
        let prefix = String(decoding: data.prefix(256), as: UTF8.self).lowercased()
        if prefix.contains("scenarist_scc") {
            let text = String(decoding: data, as: UTF8.self)
            return EIA608SCCParser.parse(text, nonDropFrameRate: nonDropFrameRate)
        }
        return ARIBCaptionParser.parse(data: data)
    }

    public static func parseFile(
        at url: URL,
        nonDropFrameRate: Double = 29.97
    ) throws -> BroadcastCaptionParseResult {
        let data = try SafeFiles.read(url, limit: 16 * 1024 * 1024)
        return parse(data: data, filename: url.lastPathComponent, nonDropFrameRate: nonDropFrameRate)
    }
}
