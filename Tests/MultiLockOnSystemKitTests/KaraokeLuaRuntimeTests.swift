import CoreText
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// Runs of the closed Lua. Every text here was written for these tests (CC0).
private enum Lua {
    static let fast = KaraokeLuaLimits(time: .milliseconds(300))

    /// Runs Lua with the part of Aegisub before it, and gives what it logged.
    static func log(_ source: String, limits: KaraokeLuaLimits = .song, fonts: [SubtitleFontFile] = [], info: [String] = []) async throws -> [String] {
        let chunks = [KaraokeLuaScripts.Chunk(name: "=aegisub", source: KaraokeLuaScripts.aegisub), .init(name: "=karaskel", source: KaraokeLuaScripts.karaskel)]
        return try await KaraokeLuaRuntime.run(chunks + [.init(name: "=test", source: source)], input: .init(info: info), fonts: fonts, limits: limits).notes
    }

    static func value(_ expression: String) async throws -> String? { try await log("aegisub.log(tostring(\(expression)))").first }

    static let info = ["PlayResX: 1920", "PlayResY: 1080"]
    static let style = "Style: OP,Arial,60,&H00FFFFFF,&H000000FF,&H00202020,&H80000000,-1,0,0,0,100,100,0,0,1,3,1,8,40,40,50,1"

    /// Applies `Comment` lines written as `effect|text` to one karaoke line.
    static func rows(
        _ templates: [(effect: String, text: String)], line: String = #"{\k20}so{\k30}ra {\k0}{\k50}mi"#, style: String = Lua.style,
        info: [String] = Lua.info, limits: KaraokeLuaLimits = .song, video: KaraokeVideoShape = .init()
    ) async throws -> KaraokeLuaRuntime.Output {
        try await KaraokeLuaRuntime.apply(.init(
            info: info, styles: [style], templates: templates.map { .init(isComment: true, startMs: 0, endMs: 0, style: "OP", effect: $0.effect, text: $0.text) },
            lines: [.init(isComment: true, startMs: 1_000, endMs: 3_000, style: "OP", actor: "Singer", effect: "karaoke", text: line)], video: video
        ), limits: limits)
    }
}

// MARK: - Sandbox

@Suite("CLua51 sandbox") struct CLua51SandboxTests {
    @Test("Files, processes, debug access and loaders don't exist", arguments: [
        "os", "io", "debug", "package", "module", "dofile", "loadfile", "collectgarbage", "gcinfo", "newproxy", "print", "string.dump", "jit", "ffi",
    ])
    func missing(_ name: String) async throws {
        #expect(try await Lua.value(name) == "nil")
        // The same from inside of a template, where `_G` is the way to every global.
        let output = try await Lua.rows([("code once", "_G.aegisub.log(_G.tostring(_G.\(name)))"), ("template syl", "")])
        #expect(output.notes == ["nil"])
    }

    @Test("The rest of the library is there", arguments: ["string.format", "table.sort", "math.floor", "pcall", "setmetatable", "loadstring", "unpack", "next"])
    func present(_ name: String) async throws {
        #expect(try await Lua.value("type(\(name))") == "function")
    }

    @Test("`require` gives the helpers of Aegisub and nothing else") func require() async throws {
        #expect(try await Lua.value("type(require 'karaskel')") == "table")
        #expect(try await Lua.value("require('unicode').len('そら')") == "2")
        #expect(try await Lua.value("require('utils.lua') == require('aegisub.util')") == "true")
        for name in ["os", "ffi", "../../etc/passwd", "socket", "lfs"] {
            await #expect(throws: KaraokeLuaError.self) { try await Lua.log("require '\(name)'") }
        }
    }

    @Test("Bytecode is refused") func bytecode() async throws {
        #expect(try await Lua.log(#"local f, err = loadstring("\27Lua\81\0\1\4\8\4\8\0") aegisub.log(tostring(f) .. " " .. err)"#).first?.contains("not allowed") == true)
    }

    @Test("Loops that never end are stopped, also behind `pcall` and in C", arguments: [
        "while true do end",
        "local dur = 1 while dur > 0 do dur = dur + 1 end",
        "while true do pcall(function() while true do end end) end",
        "local function again() return again() end again()",
        "while true do pcall(error) end",
        #"string.find(string.rep("a", 60) .. "b", string.rep("a-", 60) .. "c")"#,
        "local t = {} for i = 1, 5e4 do t[i] = i end while true do table.insert(t, 1, 0) table.remove(t, 1) end",
        "coroutine.wrap(function() while true do end end)()",
        "setmetatable(_G, {__index = function(_, k) while true do end end}) return missing",
        // Lua calls the handler of an `xpcall` with its hooks off when a hook raises the error.
        "xpcall(error, function() while true do end end)",
        "xpcall(function() while true do end end, function() while true do end end)",
        "while true do xpcall(function() while true do end end, function(e) return e end) end",
        "local s = string.rep(' ', 4e6) while true do loadstring(s) end",
        "local s = string.rep(' ', 4e6) load(function() return s end)",
    ])
    func endless(_ source: String) async {
        let start = ContinuousClock.now
        await #expect(throws: KaraokeLuaError.outOfTime(seconds: 0.3)) { try await Lua.log(source, limits: Lua.fast) }
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test("The limit of steps works without a clock") func instructions() async {
        await #expect(throws: KaraokeLuaError.outOfInstructions) { try await Lua.log("while true do end", limits: .init(instructions: 1_000_000)) }
    }

    @Test("Memory has a ceiling", arguments: [
        "local t = {} while true do t[#t + 1] = string.rep('x', 1e5) .. #t end",
        "local s = 'x' while true do s = s .. s end",
        "string.rep('x', 1e9)",
        "local t = {} while true do pcall(function() while true do t[#t + 1] = {} end end) end",
    ])
    func memory(_ source: String) async {
        await #expect(throws: KaraokeLuaError.outOfMemory(megabytes: 8)) { try await Lua.log(source, limits: .init(memoryBytes: 8 << 20)) }
    }

    @Test("Deep calls end in an error and not in a crash", arguments: [
        "local function f() return 1 + f() end f()",
        "string.rep('a', 10):gsub('a', function() local function g() return ('a'):gsub('a', g) end return g() end)",
        #"loadstring("return " .. string.rep("(", 1e5))() "#,
        "local t = setmetatable({}, {}) getmetatable(t).__index = t return t.x",
        "table.concat({{}})",
    ])
    func deep(_ source: String) async {
        await #expect(throws: KaraokeLuaError.self) { try await Lua.log(source) }
    }

    @Test("A cancelled task stops its template") func cancellation() async throws {
        let task = Task { try await Lua.log("while true do end", limits: .init(time: .seconds(60), instructions: .max)) }
        try await Task.sleep(for: .milliseconds(50))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test("The number of lines has a limit") func output() async {
        await #expect(throws: KaraokeLuaError.tooManyLines(100)) { try await Lua.rows([("template syl loop 1000000", "")], limits: .init(rows: 100)) }
        await #expect(throws: KaraokeLuaError.tooManyLines(150_000)) {
            try await Lua.rows([("template syl loop 1000", "!_G.string.rep('x', 1000)!")], limits: .init(textBytes: 100_000))
        }
    }

    @Test("Every run starts from nothing") func separate() async throws {
        #expect(try await Lua.log("leaked = 1 string.format = nil aegisub.log('a')") == ["a"])
        #expect(try await Lua.value("leaked") == "nil")
        #expect(try await Lua.value("string.format('%d', 3)") == "3")
    }

    @Test("Random numbers are the same in every run") func random() async throws {
        #expect(try await Lua.value("('%.14f'):format(math.random())") == "0.79420629243124")
        let seeded = "(function() math.randomseed(7) return math.random(1, 1000) .. ' ' .. math.random(1, 1000) end)()"
        let first = try await Lua.value(seeded)
        #expect(try await Lua.value(seeded) == first)
        #expect(try await Lua.value(seeded.replacing("seed(7)", with: "seed(8)")) != first)
    }

    @Test("A line can't make other lines out of its text") func injection() async throws {
        let output = try await Lua.rows([("template line", #"!"a\nDialogue: 0,0:00:00.00,0:00:01.00,OP,,0,0,0,,b"!"#), ("code syl", #"line.actor = "x,y\nz""#)])
        #expect(output.rows.count == 1)
        #expect(output.rows[0].line.contains("\n") == false)
        #expect(KaraokeScriptEvent(line: output.rows[0].line) == output.rows[0])
    }
}

// MARK: - kara-templater

@Suite("Karaoke Templater") struct KaraokeTemplaterTests {
    private func texts(_ templates: [(effect: String, text: String)], line: String = #"{\k20}so{\k30}ra {\k0}{\k50}mi"#) async throws -> [String] {
        try await Lua.rows(templates, line: line).rows.map(\.text)
    }

    @Test("The variables of a syllable") func syllableVariables() async throws {
        let values = try await texts([("template syl noblank notext", "$start,$end,$dur,$kdur,$mid|$i/$syln|$sstart $lstart $ldur $lend|$style $actor $li")])
        #expect(values == [
            "0,200,200,20,100|1/3|0 1000 2000 3000|OP Singer 1", "200,500,300,30,350|2/3|200 1000 2000 3000|OP Singer 1",
            "500,1000,500,50,750|3/3|500 1000 2000 3000|OP Singer 1",
        ])
    }

    @Test("The places are those of libass for the style") func places() async throws {
        let rows = try await texts([("template syl noblank notext", "$left $center $right $width $top $middle $bottom $height $x $y")])
        var measurer = ScriptTextMeasurer(attached: .none, playRes: (1_920, 1_080), layoutRes: (0, 0))
        let style = ScriptTextMeasurer.Style(fontName: "Arial", fontSize: 60, bold: true)
        var width: [String: Double] = [:]
        for text in ["so", "ra", " ", "mi", "sora mi"] { width[text] = measurer.extents(of: text, style: style).width }
        let line = try #require(width["sora mi"]), space = try #require(width[" "])
        var x = 40 + (1_920 - 80 - line) / 2
        for (row, text) in zip(rows, ["so", "ra", "mi"]) {
            let own = try #require(width[text]), values = row.split(separator: " ").compactMap { Double($0) }
            let expected: [Double] = [x, x + own / 2, x + own, own].map { ($0 + 0.5).rounded(.down) }
            let all: [Double] = expected + [50, 80, 110, 60, expected[1], 50]
            #expect(values == all)
            x += own + (text == "ra" ? space : 0)
        }
    }

    @Test("`template line` writes all syllables into one row, and `pre-line` goes before them") func lines() async throws {
        #expect(try await texts([("template line", "{$kdur}")]) == ["{20}so{30}ra {50}mi"])
        #expect(try await texts([("template pre-line", #"{\fad(9,9)}"#)]) == [#"{\fad(9,9)}sora mi"#])
        #expect(try await texts([("template pre-line song", "{p}"), ("template line song", "{$si}")]) == ["{p}{1}so{2}ra {3}mi"])
        #expect(try await texts([("template line keeptags", "")]) == [#"{\k20}so{\k30}ra {\k0}{\k50}mi"#])
    }

    @Test("`char`, `noblank` and `notext`") func letters() async throws {
        #expect(try await texts([("template char noblank", "$si")]) == ["1s", "1o", "2r", "2a", "3m", "3i"])
        #expect(try await texts([("template char noblank notext", "!syl.text!-")]) == ["s-", "o-", "r-", "a-", "m-", "i-"])
        // Aegisub gives the empty syllable before the first one a row too.
        #expect(try await texts([("template syl", "$si")]) == ["0", "1so", "2ra ", "3mi"])
    }

    @Test("Loops, and `maxloop` inside of them", arguments: [
        ("template syl noblank notext loop 2", "!j!/!maxj!", ["1/2", "2/2"]), ("template syl noblank notext repeat 2", "!j!", ["1", "2"]),
        ("template syl noblank notext loop 9", "!maxloop(3)!!j!", ["1", "2", "3"]), ("template syl noblank notext", "!maxloops(2)!!j!", ["1", "2"]),
    ])
    func loops(effect: String, text: String, expected: [String]) async throws {
        #expect(try await texts([(effect, text)], line: #"{\k20}a"#) == expected)
    }

    @Test("`fx` takes the syllables with its mark, and `fxgroup` can be switched") func groups() async throws {
        let line = #"{\k10\-one}a{\k10}b{\k10\-two}c"#
        #expect(try await texts([("template syl noblank fx one", "1"), ("template syl noblank fx two", "2")], line: line) == ["1a", "1b", "2c"])
        #expect(try await texts([("code syl", "fxgroup.odd = syl.i % 2 == 1"), ("template syl noblank fxgroup odd", "")], line: line) == ["a", "c"])
    }

    @Test("`retime`", arguments: [
        ("syl", 1_510, 1_850), ("presyl", 1_510, 1_550), ("postsyl", 1_810, 1_850), ("line", 1_010, 3_050), ("preline", 1_010, 1_050),
        ("postline", 3_010, 3_050), ("start2syl", 1_010, 1_550), ("syl2end", 1_810, 3_050), ("set", 10, 50), ("sylpct", 1_530, 1_650),
    ])
    func retime(mode: String, start: Int, end: Int) async throws {
        let output = try await Lua.rows([("template syl noblank fx x", "!retime('\(mode)', 10, 50)!")], line: #"{\kf50}a{\kf30\-x}b"#)
        let row = try #require(output.rows.first)
        #expect(output.rows.count == 1)
        #expect(row.startMs == start && row.endMs == end)
    }

    @Test("Code runs once, for each line and for each syllable") func code() async throws {
        let rows = try await texts([
            ("code once", "count = 0; function next() count = count + 1 return count end"), ("code line", "count = count + 100"), ("code syl", "last = syl.i"),
            ("template syl noblank notext", "!next()!:!last!"),
        ])
        #expect(rows == ["101:1", "102:2", "103:3"])
    }

    @Test("`all` is for every style, and a template of another style is for none") func all() async throws {
        let line = KaraokeScriptEvent(isComment: true, startMs: 0, endMs: 1_000, style: "OP", effect: "karaoke", text: #"{\k10}a"#)
        func template(_ effect: String, _ style: String) -> KaraokeScriptEvent {
            .init(isComment: true, layer: 4, startMs: 0, endMs: 0, style: style, effect: effect, text: effect.hasPrefix("code") ? "mark = 'x'" : "!mark!")
        }
        let output = try await KaraokeLuaRuntime.apply(.init(
            info: Lua.info, styles: [Lua.style], templates: [template("code line all", "ED"), template("template syl noblank all", "ED"), template("template syl", "ED")],
            lines: [line]
        ))
        #expect(output.rows.map(\.text) == ["xa"])
        #expect(output.rows.map(\.layer) == [4])
        let none = try await KaraokeLuaRuntime.apply(.init(info: Lua.info, styles: [Lua.style], templates: [template("template syl", "ED")], lines: [line]))
        #expect(none.rows.isEmpty)
        #expect(none.notes == ["No template is for the style OP."])
    }

    @Test("Furigana gets rows of its own above the kanji, with a style of half the size") func furigana() async throws {
        let output = try await Lua.rows(
            [("template furi", "$left $top $height|"), ("template syl noblank", "$left $top|")], line: #"{\k10}漢|かんかん{\k20}字{\k10}語|!ご"#
        )
        #expect(output.rows.map(\.style) == ["OP", "OP", "OP", "OP-furigana", "OP-furigana"])
        let parts: [[String]] = output.rows.map { $0.text.components(separatedBy: "|") }
        #expect(parts.map(\.last) == ["漢", "字", "語", "かんかん", "ご"])
        let places: [[Double]] = parts.map { $0[0].split(separator: " ").compactMap { Double($0) } }
        #expect(places[3] == [places[0][0], 20, 30])
        // The reading of the first kanji is wider than it and sticks out over the next one. The short one is in the middle.
        #expect(places[4][0] > places[2][0])
        #expect(places[1][0] < places[2][0])
    }

    @Test("`#` sings the same letters again for `multi`") func highlights() async throws {
        let line = #"{\k10}漢|か{\k20}#|ん{\k30}字"#
        #expect(try await texts([("template syl noblank multi", "$start-$end ")], line: line) == ["0-100 漢", "100-300 漢", "300-600 字"])
        #expect(try await texts([("template syl noblank", "$start-$end ")], line: line) == ["0-300 漢", "300-600 字"])
    }

    @Test("The helpers of Aegisub", arguments: [
        ("_G.unicode.len('そら')", "2"), ("_G.ass_alpha(128)", "&H80&"), ("_G.ass_color(1, 2, 3)", "&H030201&"),
        ("_G.interpolate_color(0.5, '&H000000&', '&HFF8040&')", "&H7F4020&"), ("_G.interpolate_alpha(0.5, '&H00&', '&HFF&')", "&H7F&"),
        ("_G.color_from_style(line.styleref.color3)", "&H202020&"), ("_G.alpha_from_style(line.styleref.color4)", "&H80&"), ("meta.res_x", "1920"),
        ("_G.HSV_to_RGB(120, 1, 1)", "0"), ("('a b'):headtail()", "a"), ("remember('w', 5) + recall.w", "10"), ("math.floor(2.7)", "2"),
        ("line.styleref.fontname", "Arial"), ("_G.aegisub.video_size() or 'none'", "none"),
    ])
    func helpers(expression: String, expected: String) async throws {
        #expect(try await texts([("template syl noblank notext", "!\(expression)!")], line: #"{\k10}a"#) == [expected])
    }

    @Test("A template knows the size and frames of the video") func video() async throws {
        let output = try await Lua.rows(
            [("template syl noblank notext", "!_G.aegisub.video_size()! !_G.aegisub.frame_from_ms(1001)! !_G.aegisub.ms_from_frame(24)!")], line: #"{\k10}a"#,
            video: .init(width: 1_280, height: 720, framesPerSecond: 24_000.0 / 1_001)
        )
        #expect(output.rows.map(\.text) == ["1280 24 1001"])
    }

    @Test("`relayer` and `restyle`") func relayer() async throws {
        let row = try #require(try await Lua.rows([("template syl noblank", "!relayer(7)!!restyle('OP-furigana')!")], line: #"{\k10}a"#).rows.first)
        #expect(row.layer == 7)
        #expect(row.style == "OP-furigana")
        #expect(row.actor == "Singer")
        #expect(row.effect == "fx")
    }

    @Test("A mistake names its template", arguments: [
        ("code syl", "x = = 1", "can't be read"), ("code line", "local x = nothing.at.all", "failed"), ("template syl", "!1 +!", "can't be read"),
        ("template syl", "!nothing.x!", "failed"), ("template syl", "!{}!", "gives a table"),
    ])
    func mistakes(effect: String, text: String, message: String) async {
        let error = await #expect(throws: KaraokeLuaError.self) { try await Lua.rows([(effect, text), ("template syl", "")]) }
        #expect(error?.localizedDescription.contains(message) == true)
        #expect(error?.localizedDescription.contains(text) == true)
    }

    @Test("An unknown variable stays in the text, with a note") func unknownVariable() async throws {
        let output = try await Lua.rows([("template syl noblank notext", "$nothing")], line: #"{\k10}a"#)
        #expect(output.rows.map(\.text) == ["$nothing"])
        #expect(output.notes.count == 1)
    }

    @Test("Marks of a template in the lyrics are only letters") func lyricsAreNoCode() async throws {
        #expect(try await texts([("template syl noblank", "")], line: #"{\k10}!os.exit()! {\k10}$left"#) == ["!os.exit()! ", "$left"])
    }
}

// MARK: - Fonts

@Suite("Text sizes for karaoke templates") struct KaraokeTextExtentsTests {
    /// Courier New under a name that no Mac has. All of its letters are equally wide.
    private static let attached: SubtitleFontFile? = {
        guard var data = try? Data(contentsOf: URL(filePath: "/System/Library/Fonts/Supplemental/Courier New.ttf")) else { return nil }
        for encoding in [String.Encoding.ascii, .utf16BigEndian] {
            guard let old = "Courier".data(using: encoding), let new = "Qwzxvjk".data(using: encoding) else { return nil }
            var place = data.startIndex
            while let found = data.range(of: old, in: place..<data.endIndex) {
                data.replaceSubrange(found, with: new)
                place = found.upperBound
            }
        }
        return SubtitleFontFile(name: "attached.ttf", data: data)
    }()

    private func output(
        style: String = Lua.style, info: [String] = Lua.info, fonts: [SubtitleFontFile] = [], video: KaraokeVideoShape = .init(), text: String = "$width $height"
    ) async throws -> KaraokeLuaRuntime.Output {
        try await KaraokeLuaRuntime.apply(.init(
            info: info, styles: [style], templates: [.init(isComment: true, startMs: 0, endMs: 0, style: "OP", effect: "template syl noblank notext", text: text)],
            lines: [.init(isComment: true, startMs: 0, endMs: 1_000, style: "OP", effect: "karaoke", text: #"{\k10}iii{\k10}mmm"#)], video: video
        ), fonts: fonts)
    }

    @Test("An attached font is used without being installed") func attachedFont() async throws {
        let font = try #require(Self.attached), style = Lua.style.replacing("Arial", with: "Qwzxvjk New")
        let without = try await output(style: style)
        #expect(without.missingFonts == ["Qwzxvjk New"])
        #expect(without.rows[0].text != without.rows[1].text)
        let with = try await output(style: style, fonts: [font])
        #expect(with.missingFonts.isEmpty)
        #expect(with.rows[0].text == with.rows[1].text)
        let real = try await output(style: Lua.style.replacing("Arial", with: "Courier New"))
        #expect(with.rows.map(\.text) == real.rows.map(\.text))
        // It is gone again after the run.
        #expect(try await output(style: style).missingFonts == ["Qwzxvjk New"])
    }

    @Test("A font that only a tag names is missing too") func fontOfTag() async throws {
        #expect(try await output(text: #"{\fnNo Such Font\b1}"#).missingFonts == ["No Such Font"])
        #expect(try await output(text: #"{\fnArial}"#).missingFonts.isEmpty)
    }

    @Test("Letters keep their shape on a layout of another shape") func layout() async throws {
        func width(_ info: [String], _ video: KaraokeVideoShape = .init()) async throws -> Double {
            try #require(Double(try await output(info: Lua.info + info, video: video, text: "!syl.width!").rows[1].text))
        }
        let plain = try await width([])
        #expect(try await abs(width(["LayoutResX: 1920", "LayoutResY: 1080"]) - plain) < 1e-6)
        #expect(try await abs(width(["LayoutResX: 640", "LayoutResY: 480"]) - plain * 4 / 3) < 1e-6)
        // Without a layout, the video decides.
        #expect(try await abs(width([], .init(width: 640, height: 480)) - plain * 4 / 3) < 1e-6)
        #expect(try await abs(width(["LayoutResX: 1920", "LayoutResY: 1080"], .init(width: 640, height: 480)) - plain) < 1e-6)
    }

    @Test("`Bold` is on for -1, 1 and a weight") func bold() async throws {
        func text(_ bold: String) async throws -> String { try await output(style: Lua.style.replacing(",-1,", with: ",\(bold),")).rows[1].text }
        let on = try await text("-1")
        #expect(try await text("1") == on)
        #expect(try await text("700") == on)
        #expect(try await text("0") != on)
    }

    @Test("`ScaleX`, `ScaleY` and `Spacing`") func scale() async throws {
        func value(_ columns: String, _ expression: String) async throws -> Double {
            try #require(Double(try await output(style: Lua.style.replacing("100,100,0,0", with: columns), text: "!\(expression)!").rows[1].text))
        }
        let width = try await value("100,100,0,0", "syl.width")
        #expect(try await abs(value("50,200,0,0", "syl.width") - width / 2) < 1e-6)
        #expect(try await value("50,200,0,0", "syl.height") == 120)
        #expect(try await abs(value("100,100,5,0", "syl.width") - (width + 15)) < 1e-6)
        #expect(try await abs(value("50,100,5,0", "syl.width") - (width + 15) / 2) < 1e-6)
    }

    @Test("A script without a size has the one of Aegisub", arguments: [
        ([], "384 288"), (["PlayResX: 1280"], "1280 1024"), (["PlayResY: 480"], "640 480"), (["PlayResX: 1920", "PlayResY: 1080"], "1920 1080"),
    ])
    func size(info: [String], expected: String) async throws {
        #expect(try await output(info: info, text: "!meta.res_x! !meta.res_y!").rows[0].text == expected)
    }
}
