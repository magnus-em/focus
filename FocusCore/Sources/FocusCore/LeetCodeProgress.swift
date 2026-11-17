import Foundation

/// How LeetCode practice is going over time, from every logged rep (user, 11/17:
/// "stats to see over time how I'm doing", no graphs). A rep is one logged go at a
/// problem: Got it / Shaky / Struggled, its time, and whether hints or AI helped.
public enum LeetCodeProgress {
    public struct Rep: Equatable, Identifiable, Sendable {
        public var id: UUID
        public var slug: String
        public var title: String
        public var difficulty: ProblemDifficulty
        public var pattern: String
        public var date: Date
        public var rating: Confidence
        public var seconds: Double?
        public var usedHelp: Bool
        public var notes: String

        public init(id: UUID = UUID(), slug: String, title: String, difficulty: ProblemDifficulty, pattern: String,
                    date: Date, rating: Confidence, seconds: Double?, usedHelp: Bool, notes: String = "") {
            self.id = id; self.slug = slug; self.title = title; self.difficulty = difficulty; self.pattern = pattern
            self.date = date; self.rating = rating; self.seconds = seconds; self.usedHelp = usedHelp; self.notes = notes
        }

        /// Got it without hints or AI: you could do it in an interview.
        public var clean: Bool { rating == .solid && !usedHelp }
        public var targetSeconds: Double { Double(LeetCodeAttempts.target(difficulty.rawValue) * 60) }
        public var onPace: Bool? { seconds.map { $0 <= targetSeconds } }
        var score: Int { rating == .solid ? 2 : rating == .shaky ? 1 : 0 }
    }

    public struct Period: Equatable, Sendable {
        public var start: Date
        public var reps: Int
        public var problems: Int
        public var clean: Int
        public var timed: Int
        public var onPace: Int
        public var medianMediumSeconds: Double?

        public var cleanShare: Double? { reps == 0 ? nil : Double(clean) / Double(reps) }
        public var onPaceShare: Double? { timed == 0 ? nil : Double(onPace) / Double(timed) }
    }

    static func period(_ reps: [Rep], start: Date) -> Period {
        let timed = reps.filter { $0.seconds != nil }
        return Period(start: start, reps: reps.count, problems: Set(reps.map(\.slug)).count,
                      clean: reps.filter(\.clean).count, timed: timed.count,
                      onPace: timed.filter { $0.onPace == true }.count,
                      medianMediumSeconds: median(reps.filter { $0.difficulty == .medium }.compactMap(\.seconds)))
    }

    /// The last `count` weeks (Monday starts), newest first, empty weeks included.
    public static func weeks(_ reps: [Rep], now: Date, count: Int = 6, calendar: Calendar = .current) -> [Period] {
        var cal = calendar
        cal.firstWeekday = 2
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        return (0..<count).compactMap { i in
            guard let start = cal.date(byAdding: .weekOfYear, value: -i, to: thisWeek),
                  let end = cal.date(byAdding: .weekOfYear, value: 1, to: start) else { return nil }
            return period(reps.filter { $0.date >= start && $0.date < end }, start: start)
        }
    }

    /// The last 7 days vs the 7 before, so Monday morning isn't an empty week.
    public static func lastSevenDays(_ reps: [Rep], now: Date, calendar: Calendar = .current) -> (now: Period, before: Period) {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -6, to: today)!
        let prior = calendar.date(byAdding: .day, value: -7, to: start)!
        return (period(reps.filter { $0.date >= start }, start: start),
                period(reps.filter { $0.date >= prior && $0.date < start }, start: prior))
    }

    public struct Redo: Equatable, Identifiable, Sendable {
        public var slug: String
        public var title: String
        public var difficulty: ProblemDifficulty
        /// Oldest first.
        public var reps: [Rep]
        public var id: String { slug }

        /// Better rating, or the same rating clean and at least 10% faster.
        public var improved: Bool {
            guard let first = reps.first, let last = reps.last, reps.count > 1 else { return false }
            if last.usedHelp && !first.usedHelp { return false }
            if last.score != first.score { return last.score > first.score }
            if !first.usedHelp, last.usedHelp == first.usedHelp, let a = first.seconds, let b = last.seconds { return b <= a * 0.9 }
            return first.usedHelp && !last.usedHelp
        }
        public var worse: Bool {
            guard let first = reps.first, let last = reps.last, reps.count > 1 else { return false }
            return last.score < first.score || (!first.usedHelp && last.usedHelp)
        }
    }

    /// Problems done more than once, most recently done first.
    public static func redos(_ reps: [Rep]) -> [Redo] {
        Dictionary(grouping: reps, by: \.slug).values
            .filter { $0.count > 1 }
            .map { list in
                let sorted = list.sorted { $0.date < $1.date }
                let last = sorted.last!
                return Redo(slug: last.slug, title: last.title, difficulty: last.difficulty, reps: sorted)
            }
            .sorted { ($0.reps.last!.date, $1.slug) > ($1.reps.last!.date, $0.slug) }
    }

    public struct Pattern: Equatable, Identifiable, Sendable {
        public var name: String
        public var problems: Int
        public var reps: Int
        public var clean: Int
        public var medianSeconds: Double?
        public var last: Date
        public var id: String { name }
        public var cleanShare: Double { Double(clean) / Double(max(reps, 1)) }
    }

    /// Patterns you've practised, weakest first: lowest Got-it share, then fewest reps.
    public static func patterns(_ reps: [Rep]) -> [Pattern] {
        Dictionary(grouping: reps.filter { !$0.pattern.isEmpty }, by: \.pattern).map { name, list in
            Pattern(name: name, problems: Set(list.map(\.slug)).count, reps: list.count, clean: list.filter(\.clean).count,
                    medianSeconds: median(list.compactMap(\.seconds)), last: list.map(\.date).max()!)
        }
        .sorted { ($0.cleanShare, $0.reps, $0.name) < ($1.cleanShare, $1.reps, $1.name) }
    }

    /// Reps grouped by calendar day, newest day first and newest rep first.
    public static func days(_ reps: [Rep], calendar: Calendar = .current) -> [(day: Date, reps: [Rep])] {
        Dictionary(grouping: reps) { calendar.startOfDay(for: $0.date) }
            .map { ($0.key, $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.0 > $1.0 }
    }

    static func median(_ xs: [Double]) -> Double? {
        let s = xs.sorted()
        guard !s.isEmpty else { return nil }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
