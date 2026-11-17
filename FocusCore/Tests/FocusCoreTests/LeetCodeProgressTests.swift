import XCTest
@testable import FocusCore

final class LeetCodeProgressTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))!
    }

    private func rep(_ slug: String, _ d: Int, _ r: Confidence, _ sec: Double?, help: Bool = false,
                     diff: ProblemDifficulty = .medium, pattern: String = "Intervals") -> LeetCodeProgress.Rep {
        .init(slug: slug, title: slug, difficulty: diff, pattern: pattern, date: day(d), rating: r, seconds: sec, usedHelp: help)
    }

    func testRedoImprovesOnRatingOrSpeed() {
        let reps = [
            rep("merge-intervals", 10, .struggled, 32 * 60, help: true),
            rep("merge-intervals", 17, .solid, 573),
            rep("two-sum", 11, .solid, 600),
            rep("two-sum", 16, .solid, 400),
            rep("lru-cache", 12, .solid, 900),
            rep("lru-cache", 16, .shaky, 800),
            rep("one-off", 16, .solid, 300),
        ]
        let redos = LeetCodeProgress.redos(reps)
        XCTAssertEqual(redos.map(\.slug), ["merge-intervals", "lru-cache", "two-sum"])
        XCTAssertTrue(redos[0].improved)
        XCTAssertTrue(redos[2].improved)
        XCTAssertFalse(redos[1].improved)
        XCTAssertTrue(redos[1].worse)
    }

    func testWeeksAndLastSevenDays() {
        let reps = [
            rep("a", 17, .solid, 20 * 60),
            rep("b", 16, .shaky, 30 * 60),
            rep("c", 12, .solid, nil),
            rep("d", 5, .struggled, 40 * 60, help: true),
        ]
        let weeks = LeetCodeProgress.weeks(reps, now: day(17), count: 3, calendar: cal)
        XCTAssertEqual(weeks.map(\.reps), [2, 1, 1])
        XCTAssertEqual(weeks[0].clean, 1)
        XCTAssertEqual(weeks[0].onPace, 1)
        XCTAssertEqual(weeks[0].timed, 2)
        XCTAssertEqual(weeks[0].medianMediumSeconds, 25 * 60)
        let s = LeetCodeProgress.lastSevenDays(reps, now: day(17), calendar: cal)
        XCTAssertEqual(s.now.reps, 3)
        XCTAssertEqual(s.before.reps, 1)
        XCTAssertEqual(s.before.cleanShare, 0)
    }

    func testPatternsWeakestFirst() {
        let reps = [
            rep("a", 17, .solid, 600, pattern: "Graphs"),
            rep("b", 17, .struggled, 900, pattern: "DP"),
            rep("c", 16, .solid, 600, pattern: "DP"),
        ]
        let p = LeetCodeProgress.patterns(reps)
        XCTAssertEqual(p.map(\.name), ["DP", "Graphs"])
        XCTAssertEqual(p[0].problems, 2)
        XCTAssertEqual(p[0].medianSeconds, 750)
        XCTAssertEqual(LeetCodeProgress.days(reps, calendar: cal).map(\.reps.count), [2, 1])
    }
}
