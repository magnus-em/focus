import XCTest
@testable import FocusCore

final class ExamPrepTests: XCTestCase {
    let cal = Calendar.current

    func date(_ day: Int, _ hour: Int = 13, month: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    /// The calendar on 11/16: two free prep reminders and the exam for CPSC 3231, the
    /// Discrete Math final with a placeholder time, and exams for courses not taken.
    var semester: [ExamPrep.Event] {
        [
            .init(title: "3231 Final — review begins", start: date(2, 19), busy: false),
            .init(title: "3231 Final — final review / charge laptop", start: date(8, 19), busy: false),
            .init(title: "3231 Final exam", start: date(9), busy: true),
            .init(title: "Data Structures Exam 3", start: date(10, 14), busy: true),
            .init(title: "CPSC 4880 — Final project presentations (extended)", start: date(2, 14), busy: true),
            .init(title: "Discrete Math Final — 2 PM (start-time placeholder)", start: date(18, 14), busy: true),
            .init(title: "CPSC 3231: Computer Systems 1: Foundations", start: date(7), busy: true),
        ]
    }

    func testOneRowPerExamWithItsPlan() {
        let exams = ExamPrep.exams(in: semester)
        XCTAssertEqual(exams.map(\.name), ["Computer Systems final", "Discrete Math final"])
        XCTAssertEqual(exams[0].course.code, "CPSC 3231")
        XCTAssertEqual(exams[0].date, date(9))
        XCTAssertEqual(exams[0].plan.map(\.what), ["Review begins", "Final review / charge laptop"])
        XCTAssertTrue(exams[0].timeConfirmed)
        XCTAssertEqual(exams[1].course.code, "MATH 244")
        XCTAssertFalse(exams[1].timeConfirmed)
        XCTAssertTrue(exams[1].plan.isEmpty)
    }

    func testKinds() {
        XCTAssertEqual(ExamPrep.kind(in: "MATH 244 Midterm 1"), "Midterm 1")
        XCTAssertEqual(ExamPrep.kind(in: "MATH 244 Midterm Exam 2"), "Midterm 2")
        XCTAssertEqual(ExamPrep.kind(in: "3231 Exam 1"), "Exam 1")
        XCTAssertEqual(ExamPrep.kind(in: "3231 Final exam"), "Final")
        XCTAssertNil(ExamPrep.kind(in: "CPSC 7770 Final project"))
        XCTAssertNil(ExamPrep.kind(in: "CPSC 3231: Computer Systems 1: Foundations"))
    }

    /// A free exam with nothing busy beside it is still the exam; two midterms
    /// of the same name each take the prep before them.
    func testFreeExamAndRepeatedKinds() {
        let exams = ExamPrep.exams(in: [
            .init(title: "MATH 244 Midterm", start: date(10, 13, month: 10), busy: false),
            .init(title: "MATH 244 Midterm — study", start: date(8, 13, month: 11), busy: false),
            .init(title: "MATH 244 Midterm", start: date(12, 13, month: 11), busy: true),
        ])
        XCTAssertEqual(exams.count, 1)
        XCTAssertEqual(exams[0].date, date(12, 13, month: 11))
        let both = ExamPrep.exams(in: [
            .init(title: "MATH 244 Midterm", start: date(10, 13, month: 10), busy: true),
            .init(title: "MATH 244 Midterm — prep", start: date(8, 13, month: 11), busy: false),
            .init(title: "MATH 244 Midterm", start: date(12, 13, month: 11), busy: true),
        ])
        XCTAssertEqual(both.map(\.plan.count), [0, 1])
    }

    func testCoverageSkipsLinesThatOnlySayTheScreenWasUnclear() {
        let exam = ExamPrep.exams(in: semester)[0]
        func record(_ day: String, _ study: [CoachDay.Study]) -> CoachDay.Record {
            CoachDay.Record(day: day, content: .init(headline: "", timeline: [], study: study, questions: [], other: [],
                                                     planVsActual: nil, observations: []),
                            generatedAt: Date(), model: "", costUSD: 0, images: 0, promptVersion: 1)
        }
        let records = [
            record("2026-10-19", [.init(course: "CPSC 3231", category: "HW", topics: ["Caches"], digest: "",
                                        shaky: ["Which problem or concept you worked is unclear from the screen."])]),
            record("2026-11-13", [.init(course: "CPSC 323", category: "SWE",
                                        topics: ["MMU address translation", "caches", "PSet 06 compiler schedule", "std.string in D for PSET05"],
                                        digest: "",
                                        shaky: ["You asked why a conflict miss isn't a capacity miss.",
                                                "No answer is visible to the dangling-pointer question the chat posed.",
                                                "The chat itself said allocator work and calls had not been practiced yet."]),
                                  .init(course: "MATH 244", category: "Math", topics: ["Trees"], digest: "", shaky: [])]),
        ]
        let c = ExamPrep.coverage(of: exam, records: records)
        XCTAssertEqual(c.topics.map(\.text), ["MMU address translation", "caches"])
        XCTAssertEqual(c.stuck.map(\.text), ["You asked why a conflict miss isn't a capacity miss."])
        XCTAssertEqual(c.days, 2)
        XCTAssertEqual(c.lastDay, date(13, 0, month: 11))
    }

    func testWeeksEndOnTheLastDay() {
        let exam = ExamPrep.exams(in: semester)[0]
        func course(_ code: String, _ minutes: Double) -> DayStory.Course {
            DayStory.Course(code: code, category: "SWE", minutes: minutes, topics: [], shaky: [], digest: nil, activity: [:])
        }
        let today = date(16, 0, month: 11)
        let days = [
            ExamPrep.Day(date: date(13, 0, month: 11), courses: [course("CPSC 3231", 153), course("MATH 244", 40)], seen: true),
            ExamPrep.Day(date: date(10, 0, month: 11), courses: [course("CPSC 323", 30)], seen: true),
            ExamPrep.Day(date: date(9, 0, month: 11), courses: [], seen: true),
            ExamPrep.Day(date: date(20, 0, month: 10), courses: [], seen: false),
        ]
        let weeks = ExamPrep.weeks(of: exam, days: days, endingOn: today)
        XCTAssertEqual(weeks.map(\.minutes), [0, 0, 0, 183])
        XCTAssertEqual(weeks.map(\.seen), [false, false, true, true])
        XCTAssertEqual(weeks.last?.start, date(10, 0, month: 11))
    }
}
