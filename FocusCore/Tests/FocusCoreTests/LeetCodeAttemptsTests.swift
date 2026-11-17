import XCTest
@testable import FocusCore

final class LeetCodeAttemptsTests: XCTestCase {
    func testStartStopRecordsAgainstTarget() {
        var a = LeetCodeAttempts()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        a.start(at: t0, title: "Course Schedule II", slug: "course-schedule-ii", difficulty: "Medium")
        XCTAssertEqual(a.elapsed(at: t0.addingTimeInterval(90)), 90)
        let first = a.stop(at: t0.addingTimeInterval(20 * 60))
        XCTAssertEqual(first?.withinTarget, true)
        XCTAssertNil(a.running)
        a.start(at: t0.addingTimeInterval(3600), title: nil, slug: nil, difficulty: "Hard")
        XCTAssertEqual(a.stop(at: t0.addingTimeInterval(3600 + 45 * 60))?.withinTarget, false)
        let s = a.summary(on: t0)
        XCTAssertEqual(s.count, 2)
        XCTAssertEqual(s.withinTarget, 1)
        XCTAssertEqual(s.medianSeconds, (20 * 60 + 45 * 60) / 2)
    }

    func testMisclickIsNotAnAttempt() {
        var a = LeetCodeAttempts()
        let t0 = Date()
        a.start(at: t0, title: nil, slug: nil, difficulty: nil)
        XCTAssertNil(a.stop(at: t0.addingTimeInterval(4)))
        XCTAssertTrue(a.done.isEmpty)
        XCTAssertEqual(LeetCodeAttempts.target(nil), 25)
        XCTAssertEqual(LeetCodeAttempts.clock(3725), "1:02:05")
        XCTAssertEqual(LeetCodeAttempts.clock(245), "4:05")
    }
}
