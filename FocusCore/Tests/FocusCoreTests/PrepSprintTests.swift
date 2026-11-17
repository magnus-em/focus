import XCTest
@testable import FocusCore

final class PrepSprintTests: XCTestCase {
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    func testOnUntilTheInterview() {
        XCTAssertNotNil(PrepSprint.current(now: at(17, 15)))
        XCTAssertNotNil(PrepSprint.current(now: at(19, 17, 59)))
        XCTAssertNil(PrepSprint.current(now: at(19, 18)))
        XCTAssertNil(PrepSprint.current(now: at(16, 23)))
    }

    func testTimeLeft() {
        let s = PrepSprint.anduril
        XCTAssertEqual(s.timeLeft(now: at(17, 14)), "2d 4h")
        XCTAssertEqual(s.timeLeft(now: at(19, 12, 48)), "5h 12m")
        XCTAssertEqual(s.timeLeft(now: at(19, 17, 22)), "38 min")
        XCTAssertEqual(s.whenText, "Thu 6 PM")
    }

    func testPromptsOnlyChangeDuringIt() {
        XCTAssertEqual(PrepSprint.system("base", now: at(20, 9)), "base")
        XCTAssertTrue(PrepSprint.system("base", now: at(18, 9)).contains("Anduril"))
        XCTAssertTrue(PrepSprint.anduril.counts("LeetCode"))
        XCTAssertTrue(PrepSprint.anduril.counts("Recruiting"))
        XCTAssertFalse(PrepSprint.anduril.counts("HW"))
    }
}
