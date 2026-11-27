import Foundation

/// Why nobody is at this Mac (`PresenceMonitor`). Ordered by strength so an
/// idle stretch that later turns the display off, locks, or sleeps upgrades
/// instead of staying tagged `"idle"`.
public enum AwayReason: String, Codable, Equatable, Sendable {
    case idle
    case display
    case lock
    case sleep
    case pmset

    public var isScreenOff: Bool { self != .idle }

    public var strength: Int {
        switch self {
        case .idle: return 0
        case .display: return 1
        case .pmset: return 2
        case .lock: return 2
        case .sleep: return 3
        }
    }

    public static func merge(_ current: AwayReason, with incoming: AwayReason) -> AwayReason {
        incoming.strength > current.strength ? incoming : current
    }

    public func phrase(minutes: Double) -> String {
        let total = max(1, Int(minutes.rounded()))
        let h = total / 60, m = total % 60
        let span = h > 0 ? (m > 0 ? "\(h)h \(m)m" : "\(h)h") : "\(m)m"
        switch self {
        case .display, .pmset: return "screen was off \(span)"
        case .lock: return "screen was locked \(span)"
        case .sleep: return "Mac was asleep \(span)"
        case .idle: return "idle \(span)"
        }
    }
}

/// Decides when a running Mac focus block (or prep stopwatch) should stop
/// automatically because the user is away from the laptop. Pure policy; the
/// Mac applies it backdated to `awayStart` with Undo.
public enum AwayAutoStop {
    /// Short screen-off / lock / sleep stretches (< 5 min) don't split a block.
    public static let screenOffGraceSeconds: TimeInterval = 5 * 60
    /// Lit-screen idle waits longer so reading or paper work beside the Mac
    /// isn't cut short, while forgotten display-sleep-disabled runs still end.
    public static let idleGraceSeconds: TimeInterval = 30 * 60
    /// Blocks started after you left were started on another device (phone/iPad).
    public static let blockStartSlackSeconds: TimeInterval = 60
    /// Focus study reported from iPad/iPhone suppresses Mac away auto-stop.
    public static let minOtherDeviceStudySeconds: TimeInterval = 2 * 60

    public struct Input: Equatable, Sendable {
        public var enabled: Bool
        public var isFocusRunning: Bool
        public var blockStart: Date
        public var label: String
        public var awayStart: Date
        public var awayReason: AwayReason
        public var now: Date
        public var otherDeviceStudy: [DateInterval]
        public var lifeTags: Set<String>

        public init(enabled: Bool = true, isFocusRunning: Bool, blockStart: Date, label: String,
                    awayStart: Date, awayReason: AwayReason, now: Date,
                    otherDeviceStudy: [DateInterval] = [],
                    lifeTags: Set<String> = FocusCategories.lifeTags) {
            self.enabled = enabled
            self.isFocusRunning = isFocusRunning
            self.blockStart = blockStart
            self.label = label
            self.awayStart = awayStart
            self.awayReason = awayReason
            self.now = now
            self.otherDeviceStudy = otherDeviceStudy
            self.lifeTags = lifeTags
        }
    }

    public struct Decision: Equatable, Sendable {
        public let stopAt: Date
        public let awaySeconds: TimeInterval
        public let reason: AwayReason
    }

    public static func evaluate(_ input: Input) -> Decision? {
        guard input.enabled, input.isFocusRunning, !input.label.isEmpty, !input.lifeTags.contains(input.label) else {
            return nil
        }
        guard input.blockStart <= input.awayStart.addingTimeInterval(blockStartSlackSeconds) else {
            return nil
        }
        let awaySeconds = input.now.timeIntervalSince(input.awayStart)
        let threshold = input.awayReason.isScreenOff ? screenOffGraceSeconds : idleGraceSeconds
        guard awaySeconds >= threshold else { return nil }

        let window = DateInterval(start: input.awayStart, end: input.now)
        let otherStudySeconds = input.otherDeviceStudy.reduce(0.0) { total, span in
            guard let overlap = window.intersection(with: span) else { return total }
            return total + overlap.duration
        }
        if otherStudySeconds >= minOtherDeviceStudySeconds { return nil }

        return Decision(
            stopAt: max(input.blockStart, input.awayStart),
            awaySeconds: awaySeconds,
            reason: input.awayReason
        )
    }
}
