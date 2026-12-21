/// Monotonic scan deadlines. Vision compiles independent fast and accurate models on first use.
/// Callers supply clock readings so a startup notification cannot renew an allowance indefinitely.
public struct Stage1Watchdog: Sendable {
    public enum Event: Sendable, Equatable {
        case message, accurateStartup, progress
    }

    public private(set) var deadline: ContinuousClock.Instant?
    public private(set) var allowance: Duration
    private var beganAccurate = false

    public init(now: ContinuousClock.Instant, usesVision: Bool = true) {
        allowance = usesVision ? .seconds(120) : .seconds(30)
        deadline = now + allowance
    }

    public mutating func observe(_ event: Event, now: ContinuousClock.Instant) {
        guard let deadline, now < deadline else { return }
        switch event {
        case .message: return
        case .accurateStartup:
            guard !beganAccurate else { return }
            beganAccurate = true
            allowance = .seconds(120)
        case .progress:
            allowance = .seconds(30)
        }
        self.deadline = now + allowance
    }

    public func expired(now: ContinuousClock.Instant) -> Bool {
        deadline.map { now >= $0 } ?? false
    }

    public mutating func cancel() { deadline = nil }
}
