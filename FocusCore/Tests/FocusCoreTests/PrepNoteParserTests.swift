import XCTest
@testable import FocusCore

final class PrepNoteParserTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    private var sampleCatalog: [PrepItem] {
        [
            PrepItem(id: "lc:heaters", track: .swe, format: .algorithm, title: "Heaters",
                     topic: "Binary Search", difficulty: .medium, frequency: 4,
                     lcNumber: 475, lcSlug: "heaters", lcListMask: 0),
            PrepItem(id: "lc:course-schedule", track: .swe, format: .algorithm, title: "Course Schedule",
                     topic: "Graphs", difficulty: .medium, frequency: 5,
                     lcNumber: 207, lcSlug: "course-schedule", lcListMask: 3),
            PrepItem(id: "lc:course-schedule-ii", track: .swe, format: .algorithm, title: "Course Schedule II",
                     topic: "Graphs", difficulty: .medium, frequency: 5,
                     lcNumber: 210, lcSlug: "course-schedule-ii", lcListMask: 6),
            PrepItem(id: "lc:lru-cache", track: .swe, format: .algorithm, title: "LRU Cache",
                     topic: "Linked List", difficulty: .medium, frequency: 5,
                     lcNumber: 146, lcSlug: "lru-cache", lcListMask: 3),
        ]
    }

    func testMultiProblemDeepDiveReflectionSplitsAndExtractsApproaches() {
        let text = """
        i just spent like almost three hours on heaters and course schedule but that's because i was trying some new approaches. \
        like with course schedule i figured out how to do a dfs three state instead of khans and used an ipad to visually think thru graphs.
        """
        let entries = PrepNoteParser.parseSessionRules(text, catalog: sampleCatalog)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.map(\.matchedItemID), ["lc:heaters", "lc:course-schedule"])

        let heaters = entries[0]
        XCTAssertEqual(heaters.parsed.mode, .explore)
        XCTAssertEqual(heaters.parsed.minutes, 85)

        let cs = entries[1]
        XCTAssertEqual(cs.parsed.mode, .explore)
        XCTAssertEqual(cs.parsed.rating, .solid)
        XCTAssertEqual(cs.parsed.minutes, 85)
        XCTAssertTrue(cs.parsed.approaches.contains("3-state DFS"))
        XCTAssertTrue(cs.parsed.approaches.contains("Kahn's BFS"))
        XCTAssertTrue(cs.parsed.approaches.contains("Visual diagramming"))
        XCTAssertNil(cs.parsed.assertsFirst, "Unmentioned habits must remain nil")
        XCTAssertNil(cs.parsed.statedComplexity, "Unmentioned habits must remain nil")
    }

    func testTimedReflectionExtractsHabitsWithoutForcingExplore() {
        let text = "Timed rep under the clock, took 28 min. Wrote asserts first, caught a bug myself before running, stated complexity clean, no AI."
        let parsed = PrepNoteParser.parseSingleRules(text, item: sampleCatalog[1])
        XCTAssertEqual(parsed.mode, .timed)
        XCTAssertEqual(parsed.minutes, 28)
        XCTAssertEqual(parsed.assertsFirst, true)
        XCTAssertEqual(parsed.statedComplexity, true)
        XCTAssertEqual(parsed.selfCaughtBugs, 1)
        XCTAssertEqual(parsed.aiAssisted, false)
    }

    func testCloudSingleJSONDecoderHandlesSentinelsAndStripsSpeedFailureOnExplore() throws {
        let payload: [String: Any] = [
            "mode": "Deep dive",
            "rating": "Got it",
            "minutes": 95,
            "hintLevel": 0,
            "aiAssisted": "no",
            "failureMode": "Too slow",
            "assertsFirst": "unknown",
            "statedComplexity": "yes",
            "selfCaughtBugs": -1,
            "externalBugs": -1,
            "approaches": ["3-state DFS", "Kahn's BFS", "iPad graph sketch"],
            "takeaway": "Use 0/1/2 coloring in DFS for directed cycle detection.",
            "followUpStatus": "none",
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let parsed = try XCTUnwrap(PrepNoteParser.decodeSingleCloudJSON(data))
        XCTAssertEqual(parsed.mode, .explore)
        XCTAssertEqual(parsed.rating, .solid)
        XCTAssertEqual(parsed.minutes, 95)
        XCTAssertEqual(parsed.hintLevel, 0)
        XCTAssertEqual(parsed.aiAssisted, false)
        XCTAssertNil(parsed.failureMode, "Deep dive should never be tagged Too slow")
        XCTAssertNil(parsed.assertsFirst)
        XCTAssertEqual(parsed.statedComplexity, true)
        XCTAssertNil(parsed.selfCaughtBugs)
        XCTAssertEqual(parsed.approaches, ["3-state DFS", "Kahn's BFS", "iPad graph sketch"])
        XCTAssertEqual(parsed.takeaway, "Use 0/1/2 coloring in DFS for directed cycle detection.")
    }

    func testExploreModeDoesNotPollutePaceOrDemoteExistingMastery() {
        let t0 = day(2026, 11, 1)
        let t1 = day(2026, 11, 10)
        let t2 = day(2026, 11, 20)
        let t3 = day(2026, 11, 24)

        let deepNew = PrepRep(
            itemID: "lc:heaters", title: "Heaters", track: .swe, topic: "Binary Search",
            difficulty: .medium, date: t3, rating: .solid, seconds: 5400, targetMinutes: 25,
            usedHelp: false, mode: .explore, approaches: ["Binary search", "Two pointers"]
        )
        XCTAssertNil(deepNew.onPace)
        XCTAssertTrue(deepNew.isClean)
        XCTAssertFalse(deepNew.isInterviewReady, "Deep dive alone doesn't count as timed speed proof")

        let deepState = PrepScheduler.reviewState(for: [deepNew], calendar: cal)!
        XCTAssertEqual(deepState.intervalDays, 3)

        // Analytics median SWE Medium ignores deep-dive reps.
        let timedFast = PrepRep(
            itemID: "lc:lru-cache", title: "LRU Cache", track: .swe, topic: "Linked List",
            difficulty: .medium, date: t3, rating: .solid, seconds: 1000, targetMinutes: 25,
            usedHelp: false, mode: .timed
        )
        let window = PrepAnalytics.window([deepNew, timedFast])
        XCTAssertEqual(window.timed, 1)
        XCTAssertEqual(window.medianSWEMediumSeconds, 1000)

        // Already-mastered problem keeps mastery after exploring an alternate approach.
        let masteredThenExplored: [PrepRep] = [
            PrepRep(itemID: "lc:course-schedule", title: "Course Schedule", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: t0, rating: .solid, seconds: 900, targetMinutes: 25, usedHelp: false),
            PrepRep(itemID: "lc:course-schedule", title: "Course Schedule", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: t1, rating: .solid, seconds: 900, targetMinutes: 25, usedHelp: false),
            PrepRep(itemID: "lc:course-schedule", title: "Course Schedule", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: t2, rating: .solid, seconds: 900, targetMinutes: 25, usedHelp: false),
            PrepRep(itemID: "lc:course-schedule", title: "Course Schedule", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: t3, rating: .solid, seconds: 5400, targetMinutes: 25,
                    usedHelp: false, mode: .explore, approaches: ["3-state DFS"]),
        ]
        let state = PrepScheduler.reviewState(for: masteredThenExplored, calendar: cal)!
        XCTAssertGreaterThanOrEqual(state.intervalDays, 30)
        XCTAssertEqual(state.mastery, .mastered)
    }

    func testShortlistCandidatesFindsExactTitleAndNumberMatches() {
        let hits = PrepNoteParser.shortlistCandidates(in: "Worked on #146 and course schedule today", catalog: sampleCatalog)
        let ids = Set(hits.map(\.id))
        XCTAssertTrue(ids.contains("lc:lru-cache"))
        XCTAssertTrue(ids.contains("lc:course-schedule"))
    }
}
