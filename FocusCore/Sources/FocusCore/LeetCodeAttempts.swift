import Foundation

/// A stopwatch you start and stop yourself for one LeetCode attempt (user,
/// 11/17: "a prominent timer displayed that i can easily start and stop to
/// see how i'm doing on my LC attempts"). Separate from the practice draft's
/// work clock, which fills in from screen evidence across days.
public struct LeetCodeAttempt: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var title: String?
    public var slug: String?
    /// "Easy", "Medium", "Hard"; nil when the problem wasn't known.
    public var difficulty: String?

    public init(id: UUID = UUID(), start: Date, end: Date, title: String?, slug: String?, difficulty: String?) {
        self.id = id; self.start = start; self.end = end; self.title = title; self.slug = slug; self.difficulty = difficulty
    }

    public var seconds: Double { max(0, end.timeIntervalSince(start)) }
    public var targetMinutes: Int { LeetCodeAttempts.target(difficulty) }
    public var withinTarget: Bool { seconds <= Double(targetMinutes * 60) }
}

public struct LeetCodeAttempts: Codable, Equatable, Sendable {
    public struct Running: Codable, Equatable, Sendable {
        public var start: Date
        public var title: String?
        public var slug: String?
        public var difficulty: String?
        public init(start: Date, title: String?, slug: String?, difficulty: String?) {
            self.start = start; self.title = title; self.slug = slug; self.difficulty = difficulty
        }
        public var targetMinutes: Int { LeetCodeAttempts.target(difficulty) }
    }

    public var running: Running?
    /// Oldest first, newest 300 kept.
    public var done: [LeetCodeAttempt]

    public init(running: Running? = nil, done: [LeetCodeAttempt] = []) { self.running = running; self.done = done }

    /// Interview pace: Easy 15, Medium 25, Hard 40 (unknown counts as Medium).
    public static func target(_ difficulty: String?) -> Int {
        switch difficulty?.lowercased() {
        case "easy": 15
        case "hard": 40
        default: 25
        }
    }

    public mutating func start(at: Date, title: String?, slug: String?, difficulty: String?) {
        running = Running(start: at, title: title, slug: slug, difficulty: difficulty)
    }

    /// Under 10 s is a mis-click, not an attempt.
    @discardableResult
    public mutating func stop(at: Date) -> LeetCodeAttempt? {
        guard let r = running else { return nil }
        running = nil
        guard at.timeIntervalSince(r.start) >= 10 else { return nil }
        let a = LeetCodeAttempt(start: r.start, end: at, title: r.title, slug: r.slug, difficulty: r.difficulty)
        done.append(a)
        if done.count > 300 { done.removeFirst(done.count - 300) }
        return a
    }

    public mutating func discard() { running = nil }

    public mutating func remove(_ id: UUID) { done.removeAll { $0.id == id } }

    /// Saves a problem picked after the fact onto a finished attempt.
    public mutating func replace(_ a: LeetCodeAttempt) {
        if let i = done.firstIndex(where: { $0.id == a.id }) { done[i] = a }
    }

    public func elapsed(at now: Date) -> Double { running.map { max(0, now.timeIntervalSince($0.start)) } ?? 0 }

    public struct Summary: Equatable, Sendable {
        public var count: Int
        public var withinTarget: Int
        public var medianSeconds: Double?
    }

    public func summary(on day: Date, calendar: Calendar = .current) -> Summary {
        let list = done.filter { calendar.isDate($0.start, inSameDayAs: day) }
        let sorted = list.map(\.seconds).sorted()
        let median: Double? = sorted.isEmpty ? nil
            : sorted.count % 2 == 1 ? sorted[sorted.count / 2] : (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2
        return Summary(count: list.count, withinTarget: list.filter(\.withinTarget).count, medianSeconds: median)
    }

    /// "4:05", "1:02:10".
    public static func clock(_ seconds: Double) -> String {
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }
}
