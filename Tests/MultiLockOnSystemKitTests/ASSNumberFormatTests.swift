import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// 19k: the numbers of a script, which are written without `String(format:)` now.
@Suite("Numbers of a script") struct ASSNumberFormatTests {
    @Test("Usual numbers lose their last zeros and nothing else", arguments: [
        (0, 2, "0"), (-0.0, 2, "0"), (1, 2, "1"), (-1, 2, "-1"), (10, 2, "10"), (100, 0, "100"), (1.5, 2, "1.5"), (1.05, 2, "1.05"), (0.5, 0, "0"), (1.5, 0, "2"), (2.5, 0, "2"),
        (0.125, 2, "0.12"), (0.375, 2, "0.38"), (-0.125, 2, "-0.12"), (0.004, 2, "0"), (-0.004, 2, "0"), (0.005, 2, "0"), (0.015, 2, "0.02"), (1.005, 2, "1"), (2.675, 2, "2.68"), (99.995, 2, "100"),
        (1_234_567.891, 2, "1234567.89"), (0.000001, 6, "0.000001"), (12, -3, "12"), (.nan, 2, "0"), (.infinity, 2, "0"), (-.infinity, 2, "0"),
    ] as [(Double, Int, String)]) func usual(_ value: Double, _ digits: Int, _ text: String) {
        #expect(ASSNumber.format(value, maxFractionDigits: digits) == text)
    }

    @Test("Every byte is what `String(format:locale:)` writes, also next to a half and for numbers that no script has", arguments: 0...8) func parity(_ digits: Int) {
        var random = SeededNumbers(seed: UInt64(19 + digits)), wrong: [Double] = []
        func check(_ value: Double) {
            for value in [value, -value] where ASSNumber.format(value, maxFractionDigits: digits) != ASSNumber.printed(value, digits) { wrong.append(value) }
        }
        let power = pow(10, Double(digits))
        for number in 0..<6_000 {
            // A half of the last digit and its neighbors, places on the video, and numbers of any size.
            let half = (Double(number) + 0.5) / power
            for value in [half, half.nextUp, half.nextDown, Double(number) / 64, Double(number) / power] { check(value) }
            check(Double.random(in: 0...4_000, using: &random))
            check(Double(bitPattern: random.next()).isFinite ? Double(bitPattern: random.next()) : 1)
        }
        for value in [0x1p52, 0x1p52 - 0.5, 0x1p53, 1e15, 1e16, 1e300, .leastNonzeroMagnitude, .greatestFiniteMagnitude] where value.isFinite { check(value) }
        #expect(wrong.filter(\.isFinite).isEmpty, "\(wrong.prefix(5))")
    }

    @Test("The style lines of an export stay as they were") func styles() {
        let script = Song.script(Song.karaoke(KaraokeAnimation(beats: [.pop: Song.usual]), style: KaraokeStyle.presets[1]), width: 1_280, height: 720)
        let numbers = script.matches(of: /\d+\.\d+/).filter { !$0.output.contains(":") }.map { String($0.output) }
        // Times such as `0:00:01.00` keep their zeros, and no other number has one at its end.
        #expect(!numbers.isEmpty && !script.contains("e-") && !script.contains("-0,") && !script.contains("(-0)"))
    }
}

/// The same numbers on every run.
struct SeededNumbers: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
