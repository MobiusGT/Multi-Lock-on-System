import Testing
@testable import MultiLockOnSystemKit

@Suite("DockIconPolicy")
struct DockIconPolicyTests {
    @Test("Closed app always resolves to standby regardless of mode")
    func closedAppAlwaysStandby() {
        for mode in DockIconMode.allCases {
            #expect(DockIconPolicy.resolvedState(mode: mode, isAppRunning: false, isExtracting: false) == .standby)
            #expect(DockIconPolicy.resolvedState(mode: mode, isAppRunning: false, isExtracting: true) == .standby)
        }
    }

    @Test("Active While Running switches to active whenever open")
    func activeWhileRunning() {
        #expect(DockIconMode.defaultMode == .activeWhileRunning)
        #expect(DockIconPolicy.resolvedState(mode: .activeWhileRunning, isAppRunning: true, isExtracting: false) == .active)
        #expect(DockIconPolicy.resolvedState(mode: .activeWhileRunning, isAppRunning: true, isExtracting: true) == .active)
    }

    @Test("Active During Extraction Only switches only when extracting")
    func activeDuringExtractionOnly() {
        #expect(DockIconPolicy.resolvedState(mode: .activeDuringExtraction, isAppRunning: true, isExtracting: false) == .standby)
        #expect(DockIconPolicy.resolvedState(mode: .activeDuringExtraction, isAppRunning: true, isExtracting: true) == .active)
    }

    @Test("Always Standby never activates runtime override")
    func alwaysStandby() {
        #expect(DockIconPolicy.resolvedState(mode: .alwaysStandby, isAppRunning: true, isExtracting: false) == .standby)
        #expect(DockIconPolicy.resolvedState(mode: .alwaysStandby, isAppRunning: true, isExtracting: true) == .standby)
    }
}
