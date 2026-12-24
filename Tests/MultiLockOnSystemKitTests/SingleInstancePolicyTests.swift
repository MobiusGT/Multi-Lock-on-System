import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("18k Only one copy of the app runs, and test runs and Shortcuts are left alone")
struct SingleInstancePolicyTests {
    typealias Instance = SingleInstancePolicy.Instance

    private func kind(_ environment: [String: String] = [:], _ arguments: [String] = [], isRegular: Bool = true) -> SingleInstancePolicy.LaunchKind {
        SingleInstancePolicy.launchKind(environment: environment, arguments: ["MultiLockOnSystem"] + arguments, isRegularApp: isRegular)
    }

    private func instance(_ id: Int32, _ seconds: TimeInterval?, isRegular: Bool = true, isTerminated: Bool = false) -> Instance {
        Instance(processID: id, launchDate: seconds.map(Date.init(timeIntervalSinceReferenceDate:)), isRegular: isRegular, isTerminated: isTerminated)
    }

    @Test("Test runs, snapshots and benchmarks are isolated, whatever else is set")
    func isolatedLaunches() {
        #expect(kind(["MLS_ISOLATED_INSTANCE": "1"]) == .isolated)
        #expect(kind(["APP_STORE": "/tmp/x.store"]) == .isolated)
        #expect(kind(["APP_SNAPSHOT": "/tmp/shots"]) == .isolated)
        #expect(kind([:], ["--selftest"]) == .isolated)
        #expect(kind([:], ["--benchmark-24m", "/tmp/a.mkv"]) == .isolated)
        #expect(kind(["MLS_ISOLATED_INSTANCE": "1"], isRegular: false) == .isolated)
    }

    @Test("A normal launch is interactive, and one by macOS without a Dock icon is not")
    func normalLaunches() {
        #expect(kind() == .interactive)
        #expect(kind(["MLS_ISOLATED_INSTANCE": "0", "APP_STORE": "", "APP_SNAPSHOT": ""], ["-AppleLanguages", "(en)"]) == .interactive)
        #expect(kind(isRegular: false) == .automation)
    }

    @Test("A second copy hands over to the one that already runs")
    func handsOver() {
        let first = instance(100, 10), second = instance(200, 20)
        #expect(SingleInstancePolicy.instanceToActivate(for: .interactive, current: second, running: [second, first]) == first)
        #expect(SingleInstancePolicy.instanceToActivate(for: .interactive, current: first, running: [first]) == nil, "Not to itself")
        #expect(SingleInstancePolicy.instanceToActivate(for: .interactive, current: first, running: []) == nil)
        let third = instance(300, 30)
        #expect(SingleInstancePolicy.instanceToActivate(for: .interactive, current: third, running: [second, third, first]) == first)
    }

    @Test("Isolated runs and Shortcuts go on beside a running copy", arguments: [SingleInstancePolicy.LaunchKind.isolated, .automation])
    func goesOn(_ kind: SingleInstancePolicy.LaunchKind) {
        let first = instance(100, 10), second = instance(200, 20)
        #expect(SingleInstancePolicy.instanceToActivate(for: kind, current: second, running: [first, second]) == nil)
    }

    @Test("A copy that has quit or has no Dock icon is no place to hand over to")
    func skipsHiddenCopies() {
        let current = instance(200, 20)
        let running = [instance(100, 10, isTerminated: true), instance(101, 11, isRegular: false), current]
        #expect(SingleInstancePolicy.instanceToActivate(for: .interactive, current: current, running: running) == nil)
    }

    @Test("Of two copies that start together, exactly one stays")
    func breaksTies() {
        for (one, two) in [(instance(100, 10), instance(200, 10)), (instance(100, nil), instance(200, 10)), (instance(100, nil), instance(200, nil))] {
            #expect(SingleInstancePolicy.instanceToActivate(for: .interactive, current: one, running: [one, two]) == nil)
            #expect(SingleInstancePolicy.instanceToActivate(for: .interactive, current: two, running: [one, two]) == one)
        }
    }
}
