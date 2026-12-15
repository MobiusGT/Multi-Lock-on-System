import CoreGraphics
import CoreText
import Foundation

/// All Core Text objects are confined to one inspection. Only values leave the worker.
public enum ASSFontInspector: Sendable {
    public struct Face: Hashable, Sendable {
        public var family: String
        public var bold: Bool
        public var italic: Bool

        public var label: String {
            family + (bold ? " Bold" : "") + (italic ? " Italic" : "")
        }

        fileprivate static func name(_ value: String) -> String {
            String(value.trimmingCharacters(in: .whitespaces).drop(while: { $0 == "@" }))
                .trimmingCharacters(in: .whitespaces)
        }
    }

    public struct Result: Sendable {
        public let face: Face
        public let installed: Bool
        public let matchingFace: Bool
        public let missingGlyphs: [String]
        public let fileURL: URL?
        public let fileSize: Int?

        public var requiresOptIn: Bool {
            fileURL?.pathExtension.lowercased() == "ttc" || (fileSize ?? .max) > 5_000_000
        }

        public var warning: String? {
            if !installed { return "\(face.family) is missing." }
            if !matchingFace { return "\(face.label) is unavailable." }
            var issues = [String]()
            if !missingGlyphs.isEmpty { issues.append("missing \(missingGlyphs.joined(separator: " "))") }
            if fileURL == nil { issues.append("no attachable font file") }
            return issues.isEmpty ? nil : "\(face.label) — \(issues.joined(separator: ", "))"
        }
    }

    /// One `[V4+ Styles]` entry and the face it requests.
    public struct StyleFace: Hashable, Sendable {
        public var name: String
        public var face: Face
    }

    /// Style faces in script order, parsed without Core Text so scripts can be compared cheaply.
    public static func styleFaces(in ass: String) -> [StyleFace] {
        (try? parse(ass).styles) ?? []
    }

    @concurrent
    public static func inspect(ass: String) async throws -> [Result] {
        let requested = try parse(ass).requested
        var families = [String: [CTFont]]()
        return try requested.sorted { $0.label < $1.label }.map { face in
            try Task.checkCancellation()
            if families[face.family] == nil {
                let descriptor = CTFontDescriptorCreateWithAttributes(
                    [kCTFontFamilyNameAttribute as String: face.family] as CFDictionary
                )
                let required = NSSet(object: kCTFontFamilyNameAttribute) as CFSet
                let matches = CTFontDescriptorCreateMatchingFontDescriptors(descriptor, required) as? [CTFontDescriptor] ?? []
                families[face.family] = matches.map { CTFontCreateWithFontDescriptor($0, 12, nil) }.filter {
                    (CTFontCopyFamilyName($0) as String).caseInsensitiveCompare(face.family) == .orderedSame
                }
            }
            let fonts = families[face.family] ?? []
            guard let font = fonts.first(where: {
                let traits = CTFontGetSymbolicTraits($0)
                return traits.contains(.traitBold) == face.bold && traits.contains(.traitItalic) == face.italic
            }) else {
                return Result(face: face, installed: !fonts.isEmpty, matchingFace: false, missingGlyphs: [],
                              fileURL: nil, fileSize: nil)
            }
            let missing = ["—", "♪"].filter { symbol in
                var character = symbol.utf16.first ?? 0
                var glyph: CGGlyph = 0
                return !CTFontGetGlyphsForCharacters(font, &character, &glyph, 1) || glyph == 0
            }
            let url = CTFontCopyAttribute(font, kCTFontURLAttribute) as? URL
            let path = url.flatMap { $0.isFileURL ? MKVMuxer.validatedFont($0.path) : nil }
            let file = path.map { URL(fileURLWithPath: $0) }
            return Result(face: face, installed: true, matchingFace: true, missingGlyphs: missing,
                          fileURL: file, fileSize: try? file?.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        }
    }

    private static func parse(_ ass: String) throws -> (styles: [StyleFace], requested: Set<Face>) {
        var section = ""
        var styles = [String: Face]()
        var ordered = [StyleFace]()
        var requested = Set<Face>()
        var styleKeys = ["name", "fontname", "fontsize", "primarycolour", "secondarycolour",
                         "outlinecolour", "backcolour", "bold", "italic"]
        var eventKeys = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        for raw in ass.split(whereSeparator: \.isNewline) {
            try Task.checkCancellation()
            let line = raw.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if line.hasPrefix("[") { section = line.lowercased(); continue }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let kind = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...]
            let isStyle = section == "[v4+ styles]" || section == "[v4 styles]"
            guard isStyle || section == "[events]" else { continue }
            if kind == "format" {
                let keys = value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                guard !keys.isEmpty else { continue }
                if isStyle { styleKeys = keys } else { eventKeys = keys }
                continue
            }
            let keys = isStyle ? styleKeys : eventKeys
            let fields = value.split(separator: ",", maxSplits: isStyle ? Int.max : keys.count - 1, omittingEmptySubsequences: false)
            func field(_ name: String) -> String {
                guard let i = keys.firstIndex(of: name), fields.indices.contains(i) else { return "" }
                return fields[i].trimmingCharacters(in: .whitespaces)
            }
            if isStyle, kind == "style" {
                let face = Face(family: Face.name(field("fontname")), bold: (Int(field("bold")) ?? 0) != 0,
                                italic: (Int(field("italic")) ?? 0) != 0)
                guard !face.family.isEmpty else { continue }
                let name = field("name")
                styles[name.lowercased()] = face
                if let index = ordered.firstIndex(where: { $0.name.lowercased() == name.lowercased() }) {
                    ordered[index].face = face
                } else {
                    ordered.append(StyleFace(name: name, face: face))
                }
                requested.insert(face)
            } else if !isStyle, kind == "dialogue" {
                let base = styles[field("style").lowercased()] ?? styles["default"]
                    ?? Face(family: "", bold: false, italic: false)
                var current = base
                let dialogue = field("text")
                for block in dialogue.matches(of: /\{([^{}]*)\}/) {
                    for tag in block.1.split(separator: "\\").map({ $0.trimmingCharacters(in: .whitespaces) }) {
                        if tag.hasPrefix("fn") {
                            let name = Face.name(String(tag.dropFirst(2)))
                            current.family = name.isEmpty ? base.family : name
                        } else if tag.hasPrefix("r") {
                            current = styles[tag.dropFirst().lowercased()] ?? base
                        } else if let flag = tag.first, flag == "b" || flag == "i",
                                  let number = Int(tag.dropFirst()) {
                            if flag == "b" { current.bold = number == 1 || number == -1 || number >= 600 }
                            else { current.italic = number != 0 }
                        }
                    }
                    if !current.family.isEmpty { requested.insert(current) }
                }
            }
        }
        return (ordered, requested)
    }
}
