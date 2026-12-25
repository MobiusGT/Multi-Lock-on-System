import CoreText
import Foundation
import Synchronization

/// 19d-2: macOS keeps its fonts in another process. When a process has just started and several threads ask for a font at the same
/// time, sometimes none of them ever gets an answer. So one thread asks after the other.
enum SystemFonts {
    private static let turn = Mutex(())
    static func ask<Answer>(_ question: () -> sending Answer) -> sending Answer { turn.withLock { _ in question() } }
}

/// 19d-2: finds the font that libass draws a letter with, which is not always the one that Core Text has for the same name.
///
/// libass knows a font by the names that its file has for Windows, then takes the closest weight. macOS has no font of the name
/// "Hiragino Sans" there, only "Hiragino Sans W4" and so on. For such a name, and for a letter that a font lacks, libass asks Core
/// Text for a family and takes the closest weight of that one. Make one matcher per line, so it looks each font up only once.
struct LibassFontMatcher {
    private struct Face: Hashable {
        var name: String
        var weight: Int
        var isItalic: Bool
        /// Whether Core Text gave the name, and not the script.
        var isStandIn: Bool
    }

    /// The PostScript name of each font that was looked up, because reading the names of a whole family takes 2 to 3 ms and every
    /// line of a song asks for the same few.
    private static let faces = Mutex<[Face: String?]>([:])

    private let face: Face
    private let named: CTFont?
    private var others: [Character: CTFont] = [:]

    init(fontName: String, bold: Bool, italic: Bool) {
        let name = fontName.drop { $0 == "@" }.trimmingCharacters(in: .whitespaces)
        let face = Face(name: name.isEmpty ? ASSStyleDefinition.fallbackFontName : name, weight: bold ? 700 : 400, isItalic: italic, isStandIn: false)
        self.face = face
        named = SystemFonts.ask { Self.font(face) }
    }

    /// The font of a letter. Its size has no meaning.
    mutating func font(for letter: Character) -> CTFont {
        if let named, named.has(letter) { return named }
        if let known = others[letter] { return known }
        let face = face, text = String(letter)
        let font = SystemFonts.ask {
            let base = CTFontCreateWithName(face.name as CFString, 100, nil)
            let found = CTFontCreateForString(base, text as CFString, CFRange(location: 0, length: text.utf16.count))
            return Self.font(Face(name: CTFontCopyFamilyName(found) as String, weight: face.weight, isItalic: face.isItalic, isStandIn: true)) ?? found
        }
        others[letter] = font
        return font
    }

    /// The font of a line without a letter.
    mutating func font() -> CTFont { named ?? font(for: "x") }

    private static func font(_ face: Face) -> CTFont? {
        let name = faces.withLock { known in
            if let name = known[face] { return name }
            let name = find(face).map { CTFontCopyPostScriptName($0) as String }
            known[face] = .some(name)
            return name
        }
        return name.map { CTFontCreateWithName($0 as CFString, 100, nil) }
    }

    private static func find(_ face: Face) -> CTFont? {
        guard !face.isStandIn else { return closest(fonts(face.name, kCTFontFamilyNameAttribute), to: face) }
        let fonts = [kCTFontFamilyNameAttribute, kCTFontDisplayNameAttribute, kCTFontNameAttribute].flatMap { fonts(face.name, $0) }
        // The full name of one font wins over a family, but not when it is the name of that family too.
        let family = fonts.filter { $0.goesBy(family: face.name) }
        return fonts.first { $0.goesBy(full: face.name) && !$0.goesBy(family: face.name) } ?? closest(family, to: face)
    }

    private static func fonts(_ name: String, _ attribute: CFString) -> [CTFont] {
        let wanted = CTFontDescriptorCreateWithAttributes([attribute: name] as CFDictionary)
        let found = CTFontDescriptorCreateMatchingFontDescriptors(wanted, nil) as? [CTFontDescriptor] ?? []
        return found.map { CTFontCreateWithFontDescriptor($0, 100, nil) }
    }

    /// The same marks as `font_attributes_similarity` of libass.
    private static func closest(_ fonts: [CTFont], to face: Face) -> CTFont? {
        func distance(_ font: CTFont) -> Int {
            let isItalic = CTFontGetSymbolicTraits(font).contains(.traitItalic)
            return (face.isItalic == isItalic ? 0 : isItalic ? 4 : 1) + abs(font.windowsWeight - face.weight) * 73 / 256
        }
        return fonts.map { (font: $0, distance: distance($0)) }.min { $0.distance < $1.distance }?.font
    }
}

private extension CTFont {
    func has(_ letter: Character) -> Bool {
        let units = Array(String(letter).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        return CTFontGetGlyphsForCharacters(self, units, &glyphs, units.count) || glyphs.first.map { $0 != 0 } == true
    }

    var windowsWeight: Int {
        let table = bytes(kCTFontTableOS2)
        return table.count > 5 ? Int(table[4]) << 8 | Int(table[5]) : 400
    }

    func goesBy(full name: String) -> Bool {
        (CTFontCopyPostScriptName(self) as String).caseInsensitiveCompare(name) == .orderedSame || windowsNames(4).contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// A file without a name for Windows goes by its usual family name.
    func goesBy(family name: String) -> Bool {
        let own = windowsNames(1)
        return (own.isEmpty ? [CTFontCopyFamilyName(self) as String] : own).contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Entries of the `name` table: 1 is the family and 4 the full name, in every language.
    private func windowsNames(_ kind: Int) -> [String] {
        let table = bytes(kCTFontTableName)
        func number(_ at: Int) -> Int { at + 1 < table.count ? Int(table[at]) << 8 | Int(table[at + 1]) : 0 }
        return (0..<number(2)).compactMap { entry in
            let at = 6 + entry * 12, start = number(4) + number(at + 10), end = start + number(at + 8)
            guard number(at) == 3, number(at + 6) == kind, end <= table.count else { return nil }
            return String(bytes: table[start..<end], encoding: .utf16BigEndian)
        }
    }

    private func bytes(_ table: Int) -> [UInt8] {
        CTFontCopyTable(self, CTFontTableTag(table), []).map { [UInt8]($0 as Data) } ?? []
    }
}
