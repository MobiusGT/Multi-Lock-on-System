import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// Pictures that were drawn for these tests (CC0 1.0).
private func svg(_ inside: String, box: String = "0 0 100 100") -> Data { Data(##"<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" viewBox="\##(box)">\##(inside)</svg>"##.utf8) }

private func drawn(_ inside: String) throws -> CompositeVectorIcon { try KaraokeSVGImporter.icon(from: svg(inside), name: "Test").icon }

private let square = "m -100 -100 l 100 -100 l 100 100 l -100 100"

@Suite("Icons of several colors") struct CompositeVectorIconTests {
    // MARK: Limits

    @Test("Twelve layers and 400 vertices are the most") func caps() throws {
        let layers = (0..<20).compactMap { CompositeVectorIcon.Layer(drawing: square, colorHex: String(format: "#%02X0000", $0 * 10)) }
        #expect(try #require(CompositeVectorIcon(name: " Many ", layers: layers)).layers.count == 12)
        let comb = "m -100 100 " + (0..<100).map { "l \($0 * 2 - 100) -100 l \($0 * 2 - 99) 100" }.joined(separator: " ")
        let heavy = try #require(CompositeVectorIcon(name: "Comb", layers: (0..<4).compactMap { _ in .init(drawing: comb, colorHex: "#FFFFFF") }))
        #expect(heavy.vertexCount <= 400 && heavy.layers.count >= 1)
        #expect(CompositeVectorIcon(name: "Nothing", layers: []) == nil && CompositeVectorIcon.Layer(drawing: "m 0 0", colorHex: "") == nil && CompositeVectorIcon.Layer(drawing: "nonsense", colorHex: "") == nil)
    }

    @Test("A file can't get around them, and a broken layer costs only itself") func decoding() throws {
        let layer = ##"{"drawing":"\##(square)","colorHex":"#ff0000","opacity":9}"##
        let json = ##"{"name":"\##(String(repeating: "x", count: 300))","layers":[\##(Array(repeating: layer, count: 40).joined(separator: ",")),{"drawing":7}]}"##
        let icon = try JSONDecoder().decode(CompositeVectorIcon.self, from: Data(json.utf8))
        #expect(icon.layers.count == 12 && icon.name.count == 80 && icon.colors == ["#FF0000"] && icon.layers[0].opacity == 1)
        #expect(try JSONDecoder().decode(CompositeVectorIcon.self, from: JSONEncoder().encode(icon)) == icon)
        #expect(throws: (any Error).self) { try JSONDecoder().decode(CompositeVectorIcon.self, from: Data(##"{"name":"x","layers":[{"drawing":"m"}]}"##.utf8)) }
        let injected = try JSONDecoder().decode(CompositeVectorIcon.self, from: Data(##"{"layers":[{"drawing":"\##(square)}{\\pos(1,1)","colorHex":"}{\\b1"}]}"##.utf8))
        #expect(injected.layers[0].colorHex.isEmpty && !injected.layers[0].drawing.contains { "{}\\".contains($0) }, "Tags in a drawing are no drawing")
    }

    @Test("All layers have the same box around the middle, so a player stacks them") func box() throws {
        let icon = try drawn(##"<rect width="100" height="100" fill="#112233"/><circle cx="80" cy="20" r="10" fill="#ffcc00"/>"##), inks = icon.inks()
        #expect(inks.count == 2 && inks.allSatisfy { $0.drawing.hasPrefix("m 0 0 l 0 0 m 200 200 l 200 200 m ") })
        #expect(inks.map(\.color) == ["&H332211&", "&H00CCFF&"].map { $0 } || inks.compactMap(\.color).count == 2)
        for layer in icon.layers { #expect(layer.path.boundingBoxOfPath.insetBy(dx: 0.5, dy: 0.5).isContained(in: CGRect(x: -100, y: -100, width: 200, height: 200))) }
        #expect(icon.inks(limit: 1).count == 1)
    }

    @Test("A layer can take the color of the line") func follow() throws {
        var icon = try drawn(##"<circle cx="50" cy="50" r="40" fill="currentColor"/><circle cx="50" cy="50" r="10" fill="white"/>"##)
        #expect(icon.layers.map(\.colorHex) == ["", "#FFFFFF"] && icon.inks()[0].color == nil && icon.colors == ["#FFFFFF"])
        icon.setColor("#abcdef", ofLayer: 0)
        icon.setColor("nonsense", ofLayer: 1)
        icon.setColor("#000000", ofLayer: 9)
        #expect(icon.layers.map(\.colorHex) == ["#ABCDEF", "#FFFFFF"])
    }

    // MARK: SVG

    @Test("Every shape becomes a layer in its color", arguments: [
        (##"<path d="M10 10H90V90H10Z" fill="#ff0000"/>"##, "#FF0000"), (##"<circle cx="50" cy="50" r="40" fill="blue"/>"##, "#0000FF"),
        (##"<rect x="10" y="10" width="80" height="80" rx="10" fill="rgb(0,255,0)"/>"##, "#00FF00"), (##"<polygon points="50,0 100,100 0,100" style="fill:#0f0"/>"##, "#00FF00"),
        (##"<ellipse cx="50" cy="50" rx="50" ry="20" fill="hsl(0, 100%, 50%)"/>"##, "#FF0000"), (##"<polyline points="0,0 100,0 50,80" fill="#123456"/>"##, "#123456"),
        (##"<line x1="0" y1="50" x2="100" y2="50" stroke="#654321" stroke-width="10"/>"##, "#654321"), (##"<g fill="#ffffff"><path d="m0 0l100 0l-50 100z"/></g>"##, "#FFFFFF"),
        (##"<style>.a{fill:#c0ffee}</style><path class="a" d="M0 0C0 50 100 50 100 0Z"/>"##, "#C0FFEE"), (##"<path d="M0 50A50 50 0 0 1 100 50Z"/>"##, "#000000"),
    ])
    func shapes(_ inside: String, _ hex: String) throws {
        let icon = try drawn(inside), box = try #require(icon.layers.first).path.boundingBoxOfPath
        #expect(icon.layers.count == 1 && icon.colors == [hex] && abs(max(box.width, box.height) - 200) < 2 && abs(box.midX) < 1.5 && abs(box.midY) < 1.5)
    }

    @Test("Fill and stroke are two layers, and groups move what is in them") func strokes() throws {
        let both = try drawn(##"<circle cx="50" cy="50" r="30" fill="#ff0000" stroke="#0000ff" stroke-width="10"/>"##)
        #expect(both.colors == ["#FF0000", "#0000FF"])
        let moved = try drawn(##"<rect width="100" height="100" fill="#000"/><g transform="translate(50 50) scale(2)"><rect width="10" height="10" fill="#fff"/></g>"##)
        let box = moved.layers[1].path.boundingBoxOfPath
        #expect(abs(box.minX) < 1 && abs(box.width - 40) < 1.5, "\(box)")
        let faint = try drawn(##"<rect width="10" height="10" fill="#fff" opacity="0.5"/><rect width="10" height="10" y="20" fill="none"/>"##)
        #expect(faint.layers.count == 1 && faint.layers[0].opacity == 0.5)
    }

    @Test("A picture that is too much is simplified, and says so") func large() throws {
        let rows = (0..<30).map { ##"<rect x="\##($0 * 3)" width="3" height="90" fill="#\##(String(format: "%02X%02X40", $0 * 8, 255 - $0 * 8))"/>"## }.joined()
        let many = try KaraokeSVGImporter.icon(from: svg(rows), name: "Rainbow")
        #expect(many.icon.layers.count <= 12 && many.icon.vertexCount <= 400 && many.notes.contains { $0.contains("30") })
        let star = "M" + (0..<1_500).map { let angle = Double($0) / 1_500 * 2 * .pi, r = $0.isMultiple(of: 2) ? 50.0 : 47; return "\(50 + r * cos(angle)) \(50 + r * sin(angle))" }.joined(separator: "L") + "Z"
        let detailed = try KaraokeSVGImporter.icon(from: svg(##"<path d="\##(star)" fill="#fff"/>"##), name: "Star")
        #expect(detailed.icon.vertexCount <= 400 && !detailed.notes.isEmpty)
    }

    @Test("What an icon can't have is named") func notes() throws {
        let picture = ##"<defs><linearGradient id="g"><stop offset="0" stop-color="#ff0000"/><stop offset="1" stop-color="#0000ff"/></linearGradient></defs><rect width="9" height="9" fill="url(#g)"/><text>hi</text><image href="x.png"/>"##
        let imported = try KaraokeSVGImporter.icon(from: svg(picture), name: "Mixed")
        #expect(imported.icon.colors == ["#7F007F"] || imported.icon.colors == ["#800080"])
        #expect(imported.notes.count >= 2, "\(imported.notes)")
    }

    @Test("Other files and traps are refused", arguments: [
        ("not a picture", KaraokeSVGError.notSVG), ("<html><body/></html>", .notSVG), ("", .notSVG),
        (##"<!DOCTYPE svg [<!ENTITY a "aaaa"><!ENTITY b "&a;&a;&a;">]><svg><path d="M0 0H9V9Z"/>&b;</svg>"##, .notSVG), (##"<svg xmlns="http://www.w3.org/2000/svg"><text>only text</text></svg>"##, .noShapes),
    ])
    func refused(_ text: String, _ error: KaraokeSVGError) { #expect(throws: error) { try KaraokeSVGImporter.icon(from: Data(text.utf8), name: "x") } }

    @Test("Nesting and size have limits") func limits() {
        let deep = String(repeating: "<g>", count: 300) + ##"<path d="M0 0H9V9Z"/>"## + String(repeating: "</g>", count: 300)
        #expect(throws: KaraokeSVGError.tooLarge) { try KaraokeSVGImporter.icon(from: svg(deep), name: "x") }
        #expect(throws: KaraokeSVGError.tooLarge) { try KaraokeSVGImporter.icon(from: Data(count: KaraokeSVGImporter.maxBytes + 1), name: "x") }
        for path in ["M", "M0", "M0 0L", "M0 0A1 1 0 0 0", "Mnan nanL1 1", "M1e999 0L5 5 9 9Z", "L5 5"] { _ = try? drawn(##"<path d="\##(path)"/>"##) }
    }

    // MARK: In karaoke

    static let icon = CompositeVectorIcon(name: "Star", layers: [
        .init(drawing: square, colorHex: "#FF8800")!, .init(drawing: "m -50 -50 l 50 -50 l 0 50", colorHex: "")!, .init(drawing: "m -10 -10 l 10 -10 l 0 10", colorHex: "#112233", opacity: 0.5)!,
    ])!

    @Test("Particles, shapes behind syllables and the guide show it in its own colors") func slots() {
        let particles = Song.events(Song.karaoke(KaraokeAnimation(particles: KaraokeParticleLayer(density: 0.5, icon: Self.icon)))).filter(\.isShape)
        let backdrop = Song.events(Song.karaoke(KaraokeAnimation(backdrop: BehindSyllableBackdrop(icon: Self.icon)))).filter(\.isShape)
        let guide = Song.events(Song.karaoke(KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: Self.icon))).filter(\.isShape)
        for events in [particles, backdrop, guide] {
            #expect(!events.isEmpty && events.allSatisfy { Song.problems($0, end: 400) == [] })
            let text = events.map(\.text).joined()
            #expect(text.contains("&H0088FF&") && text.contains("&H332211&"), "Both colors are there")
            #expect(events.allSatisfy { $0.text.contains("m 0 0 l 0 0 m 200 200 l 200 200") })
        }
        // The three layers of a shape are at the same place at the same time.
        #expect(Dictionary(grouping: backdrop) { "\($0.start) \($0.end) \($0.numbers("pos")) \($0.numbers("move"))" }.values.allSatisfy { $0.count.isMultiple(of: 3) })
        // Without one, nothing is drawn in another way.
        #expect(Song.events(Song.karaoke(KaraokeAnimation(fillEffect: .bouncingBallGuide))).filter(\.isShape).allSatisfy { !$0.text.contains("200 200") })
    }

    @Test("Icons in every slot keep to the limits of a line", arguments: [7, 60]) func budget(_ syllables: Int) {
        let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, particles: KaraokeParticleLayer(density: 1, icon: Self.icon), backdrop: BehindSyllableBackdrop(icon: Self.icon), guideIcon: Self.icon)
        let karaoke = CueKaraoke(syllables: (0..<syllables).map { _ in .init(text: "ka ", durationCs: 5) }, style: KaraokeStyle(animation: animation)), events = Song.events(karaoke, end: 8_000)
        #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.count(where: \.isShape) > 0, "\(events.count)")
    }

    @Test("An animation keeps its icons, and one without them is the file of before") func storage() throws {
        let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, particles: KaraokeParticleLayer(icon: Self.icon), backdrop: BehindSyllableBackdrop(icon: Self.icon), guideIcon: Self.icon)
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: JSONEncoder().encode(animation)) == animation)
        let plain = String(decoding: try JSONEncoder().encode(KaraokeAnimation(particles: KaraokeParticleLayer(), backdrop: BehindSyllableBackdrop())), as: UTF8.self)
        #expect(!plain.lowercased().contains("icon"))
    }
}

private extension CGRect {
    func isContained(in other: CGRect) -> Bool { other.contains(self) }
}
