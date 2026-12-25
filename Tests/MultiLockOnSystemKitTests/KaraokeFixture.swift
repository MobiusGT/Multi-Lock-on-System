import Foundation
@testable import MultiLockOnSystemKit

/// A script built like those of fansubs. All of its words, templates and shapes were written for these tests, and they are free for
/// any use (CC0 1.0). It has no line of a real song.
enum KaraokeFixture {
    static let columns = "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"
    static let info = """
        [Script Info]
        ; Written for tests, CC0 1.0
        Title: Clouds
        ScriptType: v4.00+
        PlayResX: 1280
        PlayResY: 720
        WrapStyle: 0
        ScaledBorderAndShadow: yes
        """
    static let styles = """
        [V4+ Styles]
        \(ASSExporter.styleFormatLine)
        Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,30,1
        Style: OP Romaji,Arial,40,&H00F0E0D0,&H00A08060,&H00402010,&H80000000,-1,0,0,0,100,100,1,0,1,2,0,8,20,20,30,1
        Style: OP Kanji,Hiragino Sans,40,&H00F0E0D0,&H00A08060,&H00402010,&H80000000,0,0,0,0,100,100,0,0,1,2,0,2,20,20,30,1
        Style: ED Romaji,Georgia,36,&H00FFFFFF,&H00808080,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,0,2,20,20,30,1
        """

    static let templates = [
        #"Comment: 0,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,code once,glow = "&HC8FF40&"; dot = "m 0 0 l 6 0 l 6 6 l 0 6"; function drift(n) return _G.math.random(-n, n) end"#,
        #"Comment: 0,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,code once all,heart = "m 5 9 b 0 5 0 0 5 3 b 10 0 10 5 5 9"; _G.math.randomseed(12)"#,
        #"Comment: 0,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,code line,last = line.end_time - line.start_time"#,
        #"Comment: 0,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,code syl all,fxgroup.long = syl.duration >= 300"#,
        #"Comment: 1,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,template char noblank,!retime("start2syl", -200, 0)!{\an5\pos($center,$middle)\1c&H60A0FF&\fad(200,0)}"#,
        #"Comment: 2,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,template syl noblank,!retime("syl", 0, 0)!{\an5\pos($center,$middle)\1c!glow!\t(0,$dur,\fscx120\fscy120)}"#,
        #"Comment: 1,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,template syl noblank fxgroup long,!retime("syl2end", 0, 200)!{\an5\pos($center,$middle)\1c&H60A0FF&\fad(0,200)}"#,
        #"Comment: 5,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,template syl noblank notext loop 3,!retime("presyl", j * 20, 400)!{\an5\pos(!$center + drift(20)!,!$middle + drift(9)!)\bord0\1c&H60A0FF&\p1}!heart!"#,
        #"Comment: 6,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,template syl notext fx spark,!retime("syl", 0, 0)!{\an5\pos($center,$top)\p3\3c&HC8FF40&}!dot!"#,
        #"Comment: 3,0:00:00.00,0:00:00.00,OP Kanji,,0,0,0,template pre-line,{\an5\pos($center,$middle)\fad(100,100)}"#,
        #"Comment: 3,0:00:00.00,0:00:00.00,OP Kanji,,0,0,0,template furi,{\an5\pos($center,$middle)}"#,
    ]
    static let romaji = [
        #"Comment: 0,0:00:10.00,0:00:13.00,OP Romaji,Neko,0,0,0,karaoke,{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30\-none}i{\kf40}te{\kf0}"#,
        #"Comment: 0,0:00:14.00,0:00:16.00,OP Romaji,Neko,0,0,0,karaoke,{\k20}ne{\k25}ko {\ko15}ga {\k40}wa{\k30}ra{\k50}u"#,
    ]
    static let kanji = #"Comment: 0,0:00:10.00,0:00:13.00,OP Kanji,,0,0,0,karaoke,{\kf40}{\kf56}雲|くも{\kf24}を{\kf60}叩|たた{\kf30}い{\kf40}て"#
    static let ending = #"Comment: 0,0:20:00.00,0:20:02.00,ED Romaji,,0,0,0,karaoke,{\k50}a{\k50}me {\k50}da{\k50}ma"#
    static let endingTemplates = [
        #"Comment: 0,0:00:00.00,0:00:00.00,ED Romaji,,0,0,0,template pre-line both,!retime("line", -100, 100)!{\k10}"#,
        #"Comment: 0,0:00:00.00,0:00:00.00,ED Romaji,,0,0,0,template line both,{\k$kdur}"#,
    ]
    static let plain = [
        #"Dialogue: 0,0:00:01.00,0:00:03.00,Default,Cook,0,0,0,,The soup, again?"#,
        #"Dialogue: 0,0:21:00.00,0:21:02.00,Default,Cook,0,0,0,,{\i1}Soup.{\i0}"#,
    ]
    /// As if an older version of the templates had made them
    static let rows = [
        #"Dialogue: 1,0:00:09.80,0:00:10.40,OP Romaji,Neko,0,0,0,fx,{\an5\pos(500,50)}Old"#,
        #"Dialogue: 5,0:00:10.40,0:00:10.80,OP Romaji,Neko,0,0,0,fx,{\an5\pos(500,50)\p1}m 0 0 l 6 0 l 6 6 l 0 6"#,
        #"Dialogue: 0,0:20:00.00,0:20:02.00,ED Romaji,,0,0,0,fx,{\k5}a{\k5}me {\k5}da{\k5}ma"#,
    ]

    static func script(info: String = info, events: [String]) -> String { ([info, "", styles, "", "[Events]", columns] + events).joined(separator: "\n") + "\n" }

    static var complex: String { script(events: templates + endingTemplates + [plain[0]] + romaji + [kanji, ending] + rows + [plain[1]]) }
}
