/// Normalized input; the caller establishes region validity and context identity.
public struct SwipeEvent {
    public enum Phase { case began, changed, ended, cancelled }
    public let phase: Phase
    public let x: Double
    public let y: Double
    public let eligible: Bool
    public let context: String
    public let momentum: Bool
    public init(phase: Phase, x: Double, y: Double, eligible: Bool, context: String, momentum: Bool = false) {
        self.phase = phase; self.x = x; self.y = y; self.eligible = eligible; self.context = context; self.momentum = momentum
    }
}

public enum SwipeDirection: Equatable { case next, previous }

public struct SwipeRecognizer {
    public struct Configuration {
        public var threshold: Double
        public var horizontalRatio: Double
        /// Mapping of positive normalized X to a group direction; calibrate at the input boundary.
        public var positiveX: SwipeDirection
        public init(threshold: Double = 50, horizontalRatio: Double = 2, positiveX: SwipeDirection = .previous) {
            precondition(threshold > 0 && threshold.isFinite && horizontalRatio >= 1 && horizontalRatio.isFinite)
            self.threshold = threshold; self.horizontalRatio = horizontalRatio; self.positiveX = positiveX
        }
    }
    private enum State { case idle, tracking(String, Double, Double), rejected, triggered }
    private var state: State = .idle
    public let configuration: Configuration
    public init(configuration: Configuration = .init()) { self.configuration = configuration }
    public mutating func reset() { state = .idle }
    public mutating func consume(_ event: SwipeEvent) -> SwipeDirection? {
        if event.momentum { return nil }
        if event.phase == .cancelled { reset(); return nil }
        if event.phase == .began {
            state = event.eligible ? .tracking(event.context, 0, 0) : .rejected
        }
        defer { if event.phase == .ended { reset() } }
        guard case let .tracking(context, oldX, oldY) = state else { return nil }
        guard event.eligible, event.context == context, event.x.isFinite, event.y.isFinite else { state = .rejected; return nil }
        let x = oldX + event.x, y = oldY + event.y
        guard x.isFinite, y.isFinite else { state = .rejected; return nil }
        if abs(y) >= configuration.threshold && abs(x) < abs(y) * configuration.horizontalRatio { state = .rejected; return nil }
        if abs(x) >= configuration.threshold {
            guard abs(x) >= abs(y) * configuration.horizontalRatio else { state = .rejected; return nil }
            state = .triggered
            return x > 0 ? configuration.positiveX : (configuration.positiveX == .next ? .previous : .next)
        }
        state = .tracking(context, x, y)
        return nil
    }
}
