import Testing
@testable import MultiLockOnSystemKit

@Suite("DockIconPolicy")
struct DockIconPolicyTests {
    @Test("Closed or idle app always resolves to dark green standby")
    func closedOrIdleAlwaysStandby() {
        #expect(DockIconPolicy.resolvedState(isAppRunning: false, isExtracting: false) == .standby)
        #expect(DockIconPolicy.resolvedState(isAppRunning: false, isExtracting: true) == .standby)
        #expect(DockIconPolicy.resolvedState(isAppRunning: true, isExtracting: false) == .standby)
    }

    @Test("Active extraction while running switches Dock icon to active lock-on")
    func activeOnlyDuringExtraction() {
        #expect(DockIconPolicy.resolvedState(isAppRunning: true, isExtracting: true) == .active)
    }
}
