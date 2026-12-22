/// Monotonic scan deadlines. Vision compiles independent fast and accurate models on first use.
/// Callers supply clock readings so a startup notification cannot renew an allowance indefinitely.
///
/// The clock stops while the Mac sleeps, so closing the lid during a scan does not count as a stall.
public struct Stage1Watchdog: Sendable {
    public typealias Instant = SuspendingClock.Instant

    public enum Event: Sendable, Equatable {
        case message, accurateStartup, modelReload, progress
    }

    /// How long a scan may stay silent.
    public struct Limits: Sendable, Equatable {
        /// While Vision loads a text model.
        public var startup: Duration
        /// Between two signs of progress.
        public var steady: Duration

        public init(startup: Duration = .seconds(120), steady: Duration = .seconds(30)) {
            self.startup = startup
            self.steady = steady
        }
    }

    public private(set) var deadline: Instant?
    public private(set) var allowance: Duration
    private let limits: Limits
    private var beganAccurate = false
    private var reloadedModel = false

    public init(now: Instant, usesVision: Bool = true, limits: Limits = Limits()) {
        self.limits = limits
        allowance = usesVision ? limits.startup : limits.steady
        deadline = now + allowance
    }

    public mutating func observe(_ event: Event, now: Instant) {
        // Progress that arrives late still proves the scan is alive. A startup notice does not.
        guard let deadline, now < deadline || event == .progress else { return }
        switch event {
        case .message: return
        case .accurateStartup:
            guard !beganAccurate else { return }
            beganAccurate = true
            allowance = limits.startup
        case .modelReload:
            guard !reloadedModel else { return }
            reloadedModel = true
            allowance = limits.startup
        case .progress:
            allowance = limits.steady
        }
        self.deadline = now + allowance
    }

    /// How long to wait once more before stopping an expired scan. Progress reported while the main
    /// thread was busy is still queued behind the timer, and it lands during this pause.
    public var lastCheck: Duration { allowance / 20 }

    public func expired(now: Instant) -> Bool {
        deadline.map { now >= $0 } ?? false
    }

    public mutating func cancel() { deadline = nil }
}
