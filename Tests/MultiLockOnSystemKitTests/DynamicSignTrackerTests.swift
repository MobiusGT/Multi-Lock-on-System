import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Signs outside the Crop Zones")
struct DynamicSignTrackerTests {
    private typealias Box = TypesetBoxObservation
    private static let zones = [NormalizedRect.defaultBottomZone, .defaultTopZone]
    private let storeRoom = NormalizedRect(x: 0.17, y: 0.30, width: 0.24, height: 0.05)

    /// Runs `seconds` of frames. `boxes` returns the text in the frame at a time in milliseconds.
    private func track(
        seconds: Int = 20, stepMs: Int = 500, zones: [NormalizedRect] = zones, filter: TypesetScriptFilter = .latinOnly,
        _ boxes: (Int) -> [(String, NormalizedRect)]
    ) -> [DynamicSign] {
        var tracker = DynamicSignTracker(stepMs: stepMs, zones: zones, scriptFilter: filter, aspectRatio: 4.0 / 3.0)
        for time in stride(from: 0, to: seconds * 1_000, by: stepMs) {
            tracker.consume(timestampMs: time, boxes: boxes(time).map {
                Box(timestampMs: time, text: $0.0, confidence: 0.9, boundingBox: $0.1)
            })
        }
        return tracker.finish()
    }

    @Test("A still sign gets one tight box for as long as it shows", arguments: [250, 500, 1_000])
    func stillSign(stepMs: Int) throws {
        let signs = track(stepMs: stepMs) { (4_000..<9_000).contains($0) ? [("Store room 03", storeRoom)] : [] }
        let sign = try #require(signs.first)
        #expect(signs.count == 1 && sign.text == "Store room 03")
        #expect(sign.startMs == 4_000 && sign.endMs == 9_000 - stepMs)
        #expect(abs(sign.bounds.x - 0.17) < 0.001 && abs(sign.bounds.y - 0.30) < 0.001)
        let crop = sign.cropRect
        #expect(crop.x < storeRoom.x && crop.y < storeRoom.y && crop.maxX > storeRoom.maxX && crop.maxY > storeRoom.maxY)
        #expect(crop.width * crop.height < 0.045)
        #expect(sign.clusteredCue(stepMs: stepMs).readings.allSatisfy { reading in
            reading.textBoxes.allSatisfy { $0.x > 0 && $0.y > 0 && $0.maxX < 1 && $0.maxY < 1 }
        })
    }

    @Test("Misread and partly read frames stay one sign")
    func unsteadyReadings() throws {
        let signs = track { time in
            switch time / 500 % 5 {
            case 0: [("Store room 03", storeRoom)]
            case 1: [("Store room O3", storeRoom)]
            case 2: [("Store room", NormalizedRect(x: 0.17, y: 0.30, width: 0.18, height: 0.05))]
            case 3: [("Store", NormalizedRect(x: 0.17, y: 0.30, width: 0.09, height: 0.05)),
                     ("room 03", NormalizedRect(x: 0.28, y: 0.30, width: 0.13, height: 0.05))]
            default: [("Store room 03", storeRoom.moved(dx: 0.002, dy: 0.002))]
            }
        }
        #expect(signs.map(\.text) == ["Store room 03"])
        #expect(abs(try #require(signs.first).bounds.width - 0.24) < 0.01)
    }

    @Test("Two lines make one sign, and a sign that changes in place makes two")
    func linesAndChanges() {
        let lines = track { _ in [
            ("Employees", NormalizedRect(x: 0.40, y: 0.40, width: 0.20, height: 0.05)),
            ("only", NormalizedRect(x: 0.46, y: 0.46, width: 0.08, height: 0.05)),
        ] }
        #expect(lines.map(\.text) == ["Employees\nonly"])
        let rooms = track { [($0 < 6_000 ? "Store room 03" : "Store room 04", storeRoom)] }
        #expect(rooms.map(\.text) == ["Store room 03", "Store room 04"])
        #expect(rooms.map(\.startMs) == [0, 6_000])
    }

    @Test("Dialogue in a zone or continuing above it is never a sign")
    func dialogue() {
        let signs = track { _ in [
            ("This is the first of three lines", NormalizedRect(x: 0.2, y: 0.72, width: 0.6, height: 0.05)),
            ("and the second one sits in the zone", NormalizedRect(x: 0.2, y: 0.785, width: 0.6, height: 0.05)),
            ("like the third", NormalizedRect(x: 0.35, y: 0.85, width: 0.3, height: 0.05)),
            ("Kono te de tsukamu", NormalizedRect(x: 0.3, y: 0.06, width: 0.4, height: 0.05)),
            ("Store room 03", storeRoom),
        ] }
        #expect(signs.map(\.text) == ["Store room 03"])
    }

    @Test("The crop of a sign near a zone stops at the zone")
    func cropAvoidsZone() throws {
        let signs = track { _ in [("Tokyo Station", NormalizedRect(x: 0.1, y: 0.71, width: 0.3, height: 0.06))] }
        let crop = try #require(signs.first).cropRect
        #expect(crop.maxY <= NormalizedRect.defaultBottomZone.y + 1e-9 && crop.maxY >= 0.77)
    }

    @Test("Pans, flashes and changing noise give no sign")
    func movingAndNoisy() {
        #expect(track { time in [("POLICE", storeRoom.moved(dx: Double(time) / 1_000 * 0.03, dy: 0))] }.isEmpty)
        #expect(track { time in [("Station Hotel", storeRoom.moved(dx: 0, dy: Double(time) / 1_000 * 0.02))] }.isEmpty)
        #expect(track { $0 == 5_000 ? [("BANG WHAM", storeRoom)] : [] }.isEmpty)
        let grain = ["Wave line", "Tor Quill", "mesh ax", "Ruin vol", "Zebra op", "kilo jam", "vane"]
        #expect(track { [(grain[$0 / 500 % 7], storeRoom)] }.isEmpty)
    }

    @Test("Japanese credits give no sign", arguments: TypesetScriptFilter.allCases)
    func credits(filter: TypesetScriptFilter) {
        let signs = track(zones: [.defaultBottomZone], filter: filter) { _ in [
            ("企画プロデューサー", NormalizedRect(x: 0.35, y: 0.30, width: 0.3, height: 0.05)),
            ("山田太郎 AIC", NormalizedRect(x: 0.38, y: 0.36, width: 0.24, height: 0.05)),
            ("音楽監督", NormalizedRect(x: 0.80, y: 0.20, width: 0.04, height: 0.30)),
            ("鈴木一郎", NormalizedRect(x: 0.86, y: 0.20, width: 0.04, height: 0.30)),
            ("田中花子", NormalizedRect(x: 0.10, y: 0.52, width: 0.2, height: 0.04)),
            ("佐藤次郎", NormalizedRect(x: 0.10, y: 0.57, width: 0.2, height: 0.04)),
            ("高橋三郎", NormalizedRect(x: 0.10, y: 0.62, width: 0.2, height: 0.04)),
        ] }
        #expect(signs.isEmpty, "\(signs.map(\.text))")
    }

    @Test("A corner logo gives no sign, but a short sign in the corner does")
    func cornerLogo() {
        let corner = NormalizedRect(x: 0.86, y: 0.04, width: 0.1, height: 0.04)
        #expect(track(seconds: 120, zones: [.defaultBottomZone]) { _ in [("ANIMAX", corner)] }.isEmpty)
        #expect(track(seconds: 120, zones: [.defaultBottomZone]) { $0 % 30_000 < 8_000 ? [("ANIMAX", corner)] : [] }.isEmpty)
        #expect(track(zones: [.defaultBottomZone]) { $0 < 4_000 ? [("Room 7B", corner)] : [] }.count == 1)
    }
}
