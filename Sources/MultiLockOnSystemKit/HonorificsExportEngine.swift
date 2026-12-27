import Foundation

/// Keep the Stage 2.5 offsets tied to their original string, before cleanup changes it.
public struct HonorificsExportCue: Sendable {
    public let id: String
    public let cue: ExportableSubtitleCue
    public let englishWithHonorifics: String?
    public let honorificSpans: [WorkerHonorificSpan]

    public init(
        _ cue: ExportableSubtitleCue, id: String? = nil,
        englishWithHonorifics: String? = nil, honorificSpans: [WorkerHonorificSpan]? = nil
    ) {
        self.id = id ?? String(cue.index)
        self.cue = cue
        self.englishWithHonorifics = englishWithHonorifics
        self.honorificSpans = honorificSpans ?? []
    }

    fileprivate var source: String {
        if let englishWithHonorifics, !englishWithHonorifics.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return englishWithHonorifics
        }
        return cue.text
    }

    /// The exporter also accepts a combined two-line primary with the second line repeated in secondaryText.
    fileprivate var hasSeparateSecondary: Bool {
        cue.isDualSpeaker && !cue.isTypeset && !cue.secondaryText.isEmpty && !source.contains(cue.secondaryText)
    }

    fileprivate var exportable: Bool {
        !cue.isNoise && !cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct HonorificsExportTrack: Sendable {
    public enum Language: String, Sendable { case eng, enm }

    public let language: Language
    public let title: String
    public let isDefault: Bool
    public let cues: [ExportableSubtitleCue]

    public var languageCode: String { language.rawValue }
    public var ietf: String { language == .eng ? "en" : "enm" }
    public var sidecarSuffix: String { "." + languageCode }

    public func sidecarFilename(
        stem: String,
        fileExtension: String = "ass",
        template: ExportFilenameTemplate? = nil,
        context: ExportFilenameContext? = nil
    ) -> String {
        let cleanedExt = fileExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        let ext = cleanedExt.isEmpty ? "ass" : cleanedExt
        if let template, template.isConfigured {
            var resolvedContext = context ?? ExportFilenameContext(stem: stem)
            resolvedContext.stem = stem
            resolvedContext.lang = languageCode
            resolvedContext.track = title
            resolvedContext.ext = ext
            resolvedContext.isStandalone = false
            resolvedContext.isReleaseNotes = false
            resolvedContext.isMuxedMKV = false
            return template.resolve(context: resolvedContext, requiresLanguageDisambiguation: true)
        }
        return SubtitleExporter.safeStem(stem) + sidecarSuffix + "." + ext
    }

    public func muxInput(url: URL) -> MKVSubtitleTrackInput {
        .init(url: url, title: title, languageCode: languageCode, isDefault: isDefault)
    }
}

public struct HonorificsExportAnalysis: Sendable {
    public let detectedCount: Int
    public let affectedCueIDs: [String]
    public let recommendedDefaultTrack: HonorificsExportTrack.Language
    /// Always eng first, followed by enm only when the scripts differ.
    public let tracks: [HonorificsExportTrack]
    public var hasHonorificVariants: Bool { tracks.count == 2 }

    /// Both sidecars share `options`, so 12-14a `assStyleProfile` typography (or the built-in styles when
    /// nil), PlayRes/LayoutRes and OP/ED or Karaoke merges stay identical between `eng` and `enm`.
    public func renderASS(options: SubtitleExportOptions = .init()) throws -> [(track: HonorificsExportTrack, script: String)] {
        try tracks.map { track in
            try Task.checkCancellation()
            let cues = SubtitleExporter.preparedCues(track.cues, cleanup: options.cleanup)
            try Task.checkCancellation()
            guard !cues.isEmpty else { throw SubtitleExportError.noExportableCues }
            var effectiveOptions = options
            effectiveOptions.reviewTrack = .init(title: track.title, language: track.languageCode, isDefault: track.isDefault)
            return (track, ASSExporter.render(cues, options: effectiveOptions))
        }
    }

    /// Renders paired `.eng.vtt` and `.enm.vtt` WebVTT sidecars with shared cleanup and timing offset.
    public func renderVTT(options: SubtitleExportOptions = .init()) throws -> [(track: HonorificsExportTrack, script: String)] {
        try tracks.map { track in
            try Task.checkCancellation()
            let cues = SubtitleExporter.preparedCues(track.cues, cleanup: options.cleanup)
            try Task.checkCancellation()
            guard !cues.isEmpty else { throw SubtitleExportError.noExportableCues }
            return (track, VTTExporter.render(cues, timingOffsetMs: options.assStyle.globalTimingOffsetMs))
        }
    }
}

public struct DiscoveredHonorificCandidate: Equatable, Identifiable, Sendable {
    public var id: String { suffix }
    public let suffix: String
    public let count: Int
    public let examples: [String]
    public let sampleCueIDs: [String]
}

/// Local, per-show analysis. The app supplies a value snapshot of the preset and episode.
public struct HonorificsExportEngine: Sendable {
    private let policy: HonorificsPolicy
    private let names: Set<String>
    private let rules: [String: CustomHonorificRule]

    public init(
        policy: HonorificsPolicy = .flagMismatches,
        customHonorifics: [CustomHonorificRule] = [],
        glossary: [ShowGlossaryEntry] = []
    ) {
        self.policy = policy
        var names: Set<String> = []
        for entry in glossary where ["name", "character", "person"].contains(entry.category.lowercased()) {
            for value in [entry.term, entry.readingOrAlias] {
                names.formUnion(value.split(whereSeparator: \.isWhitespace).map(String.init))
            }
        }
        self.names = names
        var rules: [String: CustomHonorificRule] = [:]
        for rule in customHonorifics {
            let key = CustomHonorificRule.normalizedSuffix(rule.suffix).trimmingCharacters(in: .whitespaces).lowercased()
            if key.wholeMatch(of: /[a-z]{1,24}/) != nil { rules[key] = rule }
        }
        self.rules = rules
    }

    public func analyze(_ cues: [HonorificsExportCue]) throws -> HonorificsExportAnalysis {
        var eng: [ExportableSubtitleCue] = []
        var enm: [ExportableSubtitleCue] = []
        var affected: [String] = []
        var count = 0
        for input in cues where input.exportable {
            try Task.checkCancellation()
            var plain = input.cue
            var retained = input.cue
            let primary = variants(input.source, spans: input.honorificSpans)
            plain.text = primary.eng
            retained.text = primary.enm
            count += primary.count
            if plain.isDualSpeaker && !plain.isTypeset {
                let secondary = variants(plain.secondaryText, spans: [])
                plain.secondaryText = secondary.eng
                retained.secondaryText = secondary.enm
                if input.hasSeparateSecondary { count += secondary.count }
            }
            if plain.text != retained.text || plain.secondaryText != retained.secondaryText {
                affected.append(input.id)
            }
            eng.append(plain)
            enm.append(retained)
        }

        let paired = !affected.isEmpty
        let preferred: HonorificsExportTrack.Language = paired && policy == .keep ? .enm : .eng
        var tracks = [HonorificsExportTrack(
            language: .eng, title: paired ? "English (No Honorifics)" : "English",
            isDefault: preferred == .eng, cues: eng
        )]
        if paired {
            tracks.append(.init(language: .enm, title: "English (Honorifics)", isDefault: preferred == .enm, cues: enm))
        }
        return .init(detectedCount: count, affectedCueIDs: affected, recommendedDefaultTrack: preferred, tracks: tracks)
    }

    public func discoverUnknownHonorifics(_ cues: [HonorificsExportCue]) throws -> [DiscoveredHonorificCandidate] {
        struct Evidence {
            var count = 0
            var examples: Set<String> = []
            var ids: [String] = []

            mutating func record(_ example: Substring, id: String) {
                count += 1
                examples.insert(String(example))
                if ids.count < 5 && !ids.contains(id) { ids.append(id) }
            }
        }
        var findings: [String: Evidence] = [:]
        for input in cues where input.exportable {
            try Task.checkCancellation()
            var lines = [input.source]
            if input.hasSeparateSecondary { lines.append(input.cue.secondaryText) }
            for line in lines {
                for token in tokens(in: line) {
                    let suffix = token.suffix
                    guard token.hyphenated, names.contains(token.name), (2...12).contains(suffix.count),
                          !Self.known.contains(suffix), rules[suffix] == nil, !Self.compounds.contains(suffix)
                    else { continue }
                    findings[suffix, default: Evidence()].record(line[token.range], id: input.id)
                }
            }
        }
        return findings.compactMap { suffix, evidence -> DiscoveredHonorificCandidate? in
            guard evidence.count >= 2 else { return nil }
            return .init(suffix: suffix, count: evidence.count, examples: evidence.examples.sorted(),
                         sampleCueIDs: evidence.ids)
        }.sorted { $0.count == $1.count ? $0.suffix < $1.suffix : $0.count > $1.count }
    }

    /// The text to store after someone edits the `eng` (No Honorifics) line of `cue`. Honorifics that
    /// line hides go back on the names that survived the edit, so the `enm` line keeps them.
    /// Returns `edited` unchanged when that would show anything else in `eng`.
    public func sourceText(forEditedPlain edited: String, of cue: HonorificsExportCue) -> String {
        var hidden: [HiddenHonorific] = []
        let plain = variants(cue.source, spans: cue.honorificSpans, hidden: &hidden).eng
        guard !hidden.isEmpty else { return edited }

        let old = Self.words(in: plain), new = Self.words(in: edited)
        var kept = [Int: Int]()
        let changes = new.map(\.text).difference(from: old.map(\.text))
        var removed = Set<Int>(), inserted = Set<Int>()
        for change in changes {
            switch change {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        // Unchanged words pair in order. Between them, equally many replaced words pair too, so
        // correcting a misspelled name keeps its honorific.
        let sameOld = old.indices.filter { !removed.contains($0) } + [old.count]
        let sameNew = new.indices.filter { !inserted.contains($0) } + [new.count]
        var lastOld = -1, lastNew = -1
        for (oldIndex, newIndex) in zip(sameOld, sameNew) {
            if oldIndex - lastOld == newIndex - lastNew {
                for step in 1..<max(1, oldIndex - lastOld)
                where new[lastNew + step].text.first?.isUppercase == true {
                    kept[lastOld + step] = lastNew + step
                }
            }
            kept[oldIndex] = newIndex
            (lastOld, lastNew) = (oldIndex, newIndex)
        }

        var result = edited
        for item in hidden.reversed() {
            guard let oldIndex = old.firstIndex(where: { $0.offset == item.offset }),
                  let newIndex = kept[oldIndex], newIndex < new.count,
                  !new[newIndex].text.isEmpty else { continue }
            let end = result.index(result.startIndex, offsetBy: new[newIndex].offset + new[newIndex].text.count)
            guard !result[end...].hasPrefix(item.suffix) else { continue }
            result.insert(contentsOf: item.suffix, at: end)
        }
        return variants(result, spans: []).eng == edited ? result : edited
    }

    /// An honorific the `eng` text leaves out: the name's character offset there, and what followed it.
    private struct HiddenHonorific {
        let offset: Int
        let suffix: String
    }

    private static func words(in text: String) -> [(offset: Int, text: String)] {
        text.matches(of: /[\p{L}][\p{L}\p{M}'’]*/).map {
            (text.distance(from: text.startIndex, to: $0.range.lowerBound), String($0.output))
        }
    }

    private struct Token {
        let range: Range<String.Index>
        let name: String
        let suffix: String
        let hyphenated: Bool
    }

    /// Validate worker evidence against visible tokens. Stale, overlapping or out-of-range
    /// offsets cannot move a rewrite onto unrelated text, even after a user edit.
    private func variants(_ text: String, spans: [WorkerHonorificSpan]) -> (eng: String, enm: String, count: Int) {
        var hidden: [HiddenHonorific] = []
        return variants(text, spans: spans, hidden: &hidden)
    }

    private func variants(
        _ text: String, spans: [WorkerHonorificSpan], hidden: inout [HiddenHonorific]
    ) -> (eng: String, enm: String, count: Int) {
        let scalars = text.unicodeScalars
        var annotations: [Range<String.Index>: WorkerHonorificSpan] = [:]
        for span in spans {
            guard span.start >= 0, span.end > span.start,
                  let start = scalars.index(scalars.startIndex, offsetBy: span.start, limitedBy: scalars.endIndex),
                  let end = scalars.index(start, offsetBy: span.end - span.start, limitedBy: scalars.endIndex)
            else { continue }
            annotations[start..<end] = span
        }

        var eng = "", enm = "", count = 0
        var cursor = text.startIndex
        for token in tokens(in: text) where token.range.lowerBound >= cursor {
            let suffix = token.suffix
            let rule = rules[suffix]
            let span = annotations[token.range].flatMap { $0.name == token.name && $0.suffix == suffix ? $0 : nil }
            let workerAction = span.flatMap { CustomHonorificAction(rawValue: $0.action) }
            let action = rule?.action ?? workerAction ?? (Self.standard.contains(suffix) ? .strip : nil)
            guard action != nil || span != nil || (token.hyphenated && Self.known.contains(suffix)) else { continue }
            count += 1
            let prefix = text[cursor..<token.range.lowerBound]
            eng += prefix
            enm += prefix
            let original = String(text[token.range])
            switch action {
            case .strip:
                hidden.append(.init(offset: eng.count, suffix: String(original.dropFirst(token.name.count))))
                eng += token.name
                enm += original
            case .replaceWith:
                let title = (rule?.replacement ?? span?.replacement ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let localized = title.isEmpty ? token.name : "\(title) \(token.name)"
                eng += localized
                enm += localized
            case .keep, nil:
                eng += original
                enm += original
            }
            cursor = token.range.upperBound
        }
        return (eng + text[cursor...], enm + text[cursor...], count)
    }

    private func tokens(in text: String) -> [Token] {
        var result: [Token] = []
        for line in Self.visibleText(text) {
            for word in line.matches(of: /[\p{L}][\p{L}\p{M}'’]*/) {
                let start = word.range.lowerBound
                let name = String(word.output)
                guard start == line.startIndex || !Self.isWordPart(line[line.index(before: start)]),
                      names.contains(name) || (name.first?.isUppercase == true && !Self.nonNames.contains(name.lowercased())),
                      let match = line[word.range.upperBound...].prefixMatch(of: /([- ])([a-z]{1,24})(?![\w-])/)
                else { continue }
                let suffix = String(match.2)
                // Keep non-Latin names intact. Only a complete term such as Onii-chan is protected.
                let stem = name.lowercased().filter(\.isLetter)
                guard !Self.protected.contains(stem + suffix) else { continue }
                // Avoid reading the English contraction "don't" as the regional suffix "don".
                if suffix == "don", line[match.range.upperBound...].prefixMatch(of: /['’][tT]/) != nil { continue }
                result.append(.init(range: start..<match.range.upperBound, name: name, suffix: suffix,
                                    hyphenated: match.1 == "-"))
            }
        }
        return result
    }

    private static func isWordPart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "-"
    }

    /// Match the worker's parenthesis-aware ASS tokenizer. Leave tags and comments untouched.
    private static func visibleText(_ text: String) -> [Substring] {
        var rest = text[...]
        var parts: [Substring] = []
        while let open = rest.firstIndex(of: "{") {
            var depth = 0
            let block = rest[open...]
            let end = block.firstIndex { character in
                if character == "(" { depth += 1 }
                if character == ")" { depth = max(0, depth - 1) }
                return character == "}" && depth == 0
            }
            guard let close = end ?? block.firstIndex(of: "}") else { break }
            parts.append(rest[..<open])
            rest = rest[rest.index(after: close)...]
        }
        parts.append(rest)
        // ASS line breaks and hard spaces delimit words, including a name immediately after \N.
        return parts.flatMap { $0.split(separator: /\\[Nnh]/) }
    }

    // Schema 1 of Tests/MultiLockOnSystemKitTests/Fixtures/honorifics-lexicon.json, including aliases.
    // Kept in Kit so exports work without a source checkout or a Python installation.
    private static func words(_ list: String) -> Set<String> {
        Set(list.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    private static let standard = words("""
        san kun chan sama dono senpai sempai kouhai kohai sensei shi jou jo han don
        """)

    private static let known = standard.union(words("""
        waka wakasama wakadanna wakagimi danna dannasama tono tonosama ue aniue aneue chichiue hahaue gimi
        himegimi anigimi gozen kyou kyo kou okami okamisan okusan okusama oyabun kashira kumichou kumicho souchou
        socho shishou shisho shihan roushi roshi aniki anki anchan anego anija nii niisan niichan niisama
        niichama niitan niini niyan nee neesan neechan neesama neechama neetan neene neeyan ojou ojousama
        ojouchan bocchan botchan hime himesama ouji oujisama ousama osama joou joousama taichou taicho buchou
        bucho kaichou kaicho shachou shacho fukuchou fukucho danchou dancho senchou sencho tenchou tencho kachou
        kacho iinchou inchou incho ryouchou ryocho kouchou kocho kantoku senshu kyouju kyoju hakase shogun
        shougun heika denka kakka gunsou gunso taii shousa shosa chuusa chusa taisa teitoku gensui daigensui
        oyaji tousan touchan otousan otouchan kaasan kaachan okaasan okaachan obasan obachan obaasan obaachan
        ojisan ojichan ojiisan ojiichan jiisan jiichan jiji jijii baasan baachan baba babaa paisen chwan chuwan
        swan suwan ssan tan chin cchin cchi chi chii chama pyon pi pii ppi yan rin min run bou bo bouzu bouya
        kyun nyan nyon poyo tama ko suke nosuke maru kichi zou zo tarou taro pon pei kko nyo sha bocchi
        """))

    private static let protected = words("""
        sensei senpai sempai kouhai kohai shishou shihan roushi waka wakasama wakadanna wakagimi danna dannasama
        tono tonosama okami okamisan okusan okusama oyabun kashira kumichou souchou aniki anego anija anchan
        aniue aneue chichiue hahaue niisan niichan niisama niichama niitan oniisan oniichan oniisama neesan
        neechan neesama neechama neetan oneesan oneechan oneesama jiisan jiichan ojiisan ojiichan baasan baachan
        obaasan obaachan oyaji tousan touchan kaasan kaachan ojousama bocchan hime himesama ouji oujisama ousama
        joou taichou buchou kaichou shachou fukuchou danchou senchou tenchou kachou iinchou ryouchou kouchou
        kantoku senshu hakase kyouju heika denka kakka gunsou taii shousa chuusa taisa teitoku gensui paisen
        """)

    private static let compounds = words("""
        like style themed level tier free made based bound side ish esque only type
        """)

    private static let nonNames = words("""
        re co pre non anti self ex sub multi semi post mid over under well half all high low long short one two
        three mini super ultra mega hyper un in out up down off big old new top x t no so oh uh ah um eh
        """)
}
