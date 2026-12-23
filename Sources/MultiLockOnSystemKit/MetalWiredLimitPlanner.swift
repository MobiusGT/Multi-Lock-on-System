import Darwin
import Foundation

/// 18g: how much memory macOS lets the GPU keep resident (`sysctl iogpu.wired_limit_mb`), the value that Experimental Mode
/// asks for while a job runs, and the commands for it. Nothing in here runs a command.
///
/// All values are MiB, the unit of the kernel setting. `0` is the setting for the macOS default.
public enum MetalWiredLimitPlanner: Sendable {
    public static let sysctlName = "iogpu.wired_limit_mb"

    /// Memory that stays with macOS, the window server and the other apps, by installed RAM.
    static let reserves: [(upToMB: Int, reserveMB: Int)] = [
        (24_576, 4_096), (36_864, 5_120), (49_152, 6_144), (65_536, 8_192), (98_304, 10_240), (.max, 16_384),
    ]

    public static func megabytes(_ bytes: UInt64) -> Int { Int(bytes / 1_048_576) }

    /// What macOS allows when nobody has set a limit. A limit that is set also shows up in Metal's own value, so that one
    /// counts only without a limit. Otherwise three quarters, a little less than macOS 27 allows (78% on a 32 GB Mac).
    public static func defaultLimitMB(physicalMB: Int, metalWorkingSetMB: Int?, currentLimitMB: Int) -> Int {
        guard currentLimitMB == 0, let metalWorkingSetMB, metalWorkingSetMB > 0 else { return physicalMB / 4 * 3 }
        return min(metalWorkingSetMB, physicalMB)
    }

    /// The limit for Experimental Mode in whole GB: the installed RAM without the reserve, at most 90% of the RAM, and
    /// never below the macOS default.
    public static func experimentalLimitMB(physicalMB: Int, defaultLimitMB: Int) -> Int {
        var limit = 0
        for tier in reserves {
            // More RAM never means a lower limit, also right after a step to a larger reserve.
            limit = max(limit, min(physicalMB, tier.upToMB) - tier.reserveMB)
            if physicalMB <= tier.upToMB { break }
        }
        let bounded = min(limit, physicalMB / 10 * 9)
        return max(bounded / 1_024 * 1_024, defaultLimitMB)
    }

    public enum Decision: Equatable, Sendable {
        /// The job runs with the limit that is there.
        case keep
        /// Raise the limit for the job, then set `restoreMB` again: 0, or what the user had set by hand.
        case raise(toMB: Int, restoreMB: Int)
    }

    /// - Parameter modelRAMGB: Estimated peak RAM of the local MLX models of the job. Nil without one.
    public static func decision(
        mode: MemoryBudgetMode, modelRAMGB: Double?, safeBudgetGB: Double,
        physicalMB: Int, defaultLimitMB: Int, currentLimitMB: Int
    ) -> Decision {
        guard mode == .experimental, let modelRAMGB, modelRAMGB > safeBudgetGB + 0.05 else { return .keep }
        let target = experimentalLimitMB(physicalMB: physicalMB, defaultLimitMB: defaultLimitMB)
        guard (currentLimitMB == 0 ? defaultLimitMB : currentLimitMB) < target else { return .keep }
        return .raise(toMB: target, restoreMB: currentLimitMB)
    }

    /// The command for Terminal. `0` is the macOS default.
    public static func command(limitMB: Int) -> String { "sudo sysctl \(sysctlName)=\(max(0, limitMB))" }

    /// 27648 → `27 GB (27,648 MB)`
    public static func label(limitMB: Int) -> String {
        let gigabytes = Double(limitMB) / 1_024
        let short = gigabytes == gigabytes.rounded() ? "\(Int(gigabytes))" : String(format: "%.1f", gigabytes)
        return "\(short) GB (\(limitMB.formatted(.number.locale(Locale(identifier: "en_US")))) MB)"
    }

    /// The live setting. Nil on a Mac without it.
    public static func currentLimitMB() -> Int? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname(sysctlName, &value, &size, nil, 0) == 0 else { return nil }
        // The kernel fills 4 or 8 bytes. The rest stays 0, and Apple Silicon is little-endian.
        return Int(clamping: value)
    }

    // MARK: Script

    /// Runs once as root after the user has agreed. It sets the limit and leaves a watcher behind that sets `restoreMB`
    /// again within a second of the lease file or the app being gone, so ending the job needs no second password.
    ///
    /// It only looks whether the lease file is there: root never reads or writes a file that belongs to the user. The start
    /// time of the app tells it from a later process with the same number. A limit that somebody else has set meanwhile stays.
    public static func leaseScript(
        limitMB: Int, restoreMB: Int, leasePath: String, appPID: Int32, sysctlPath: String = "/usr/sbin/sysctl"
    ) -> String {
        """
        LEASE=\(quoted(leasePath)); APP=\(appPID); SYSCTL=\(quoted(sysctlPath)); NAME=\(sysctlName)
        [ -f "$LEASE" ] || exit 3
        BORN=$(/bin/ps -o lstart= -p "$APP")
        [ -n "$BORN" ] || exit 3
        "$SYSCTL" -w "$NAME=\(max(0, limitMB))" >/dev/null || exit 4
        (
          trap '' HUP
          while [ -f "$LEASE" ] && /bin/kill -0 "$APP" && [ "$(/bin/ps -o lstart= -p "$APP")" = "$BORN" ]; do /bin/sleep 1; done
          [ "$("$SYSCTL" -n "$NAME")" = "\(max(0, limitMB))" ] && "$SYSCTL" -w "$NAME=\(max(0, restoreMB))"
        ) >/dev/null 2>&1 </dev/null &
        """
    }

    public static func resetScript(sysctlPath: String = "/usr/sbin/sysctl") -> String {
        "\(quoted(sysctlPath)) -w \(sysctlName)=0 >/dev/null"
    }

    private static func quoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
