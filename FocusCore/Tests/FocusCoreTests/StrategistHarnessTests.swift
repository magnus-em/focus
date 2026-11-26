import XCTest
@testable import FocusCore

final class StrategistHarnessTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12, minute: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute))!
    }

    // MARK: - Cold-Unassisted Enforcement

    func testAIAssistedRepBlocksCleanAndMasteredAndDropsSpacing() {
        let d1 = day(2026, 11, 20)
        let d2 = day(2026, 11, 23)
        let d3 = day(2026, 11, 24)

        let cold1 = PrepRep(itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
                            difficulty: .medium, date: d1, rating: .solid, seconds: 900, targetMinutes: 25,
                            usedHelp: false, aiAssisted: false, aiWindowSeconds: 0)
        XCTAssertTrue(cold1.isColdUnassisted)
        XCTAssertTrue(cold1.isClean)

        // Even with rating == .solid and hintLevel == 0, opening AI blocks isClean and drops spacing to 1d.
        let assisted = PrepRep(itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
                               difficulty: .medium, date: d2, rating: .solid, seconds: 900, targetMinutes: 25,
                               usedHelp: false, hintLevel: 0, aiAssisted: true, aiWindowSeconds: 45)
        XCTAssertTrue(assisted.isAIAssisted)
        XCTAssertFalse(assisted.isColdUnassisted)
        XCTAssertFalse(assisted.isClean)

        let state = PrepScheduler.reviewState(for: [cold1, assisted], calendar: cal)!
        XCTAssertEqual(state.distinctCleanDays, 1)
        XCTAssertNotEqual(state.mastery, .mastered)
        XCTAssertLessThan(state.intervalDays, 7)

        // Implicit AI detection via aiWindowSeconds >= 10 also blocks clean.
        let implicitAI = PrepRep(itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
                                 difficulty: .medium, date: d3, rating: .solid, seconds: 900, targetMinutes: 25,
                                 usedHelp: false, aiWindowSeconds: 18)
        XCTAssertTrue(implicitAI.isAIAssisted)
        XCTAssertFalse(implicitAI.isClean)

        let habits = PrepAnalytics.habits([cold1, assisted, implicitAI], days: 28, now: d3, calendar: cal)
        XCTAssertEqual(habits.totalLogged, 3)
        XCTAssertEqual(habits.coldUnassistedCount, 1)
        XCTAssertEqual(habits.aiAssistedCount, 2)
        XCTAssertEqual(habits.coldRate ?? 0, 1.0 / 3.0, accuracy: 0.001)
    }

    func testBackwardCompatibleStopwatchDecodeDefaultsAIWindowSecondsToZero() throws {
        let legacyJSON = """
        {
          "id": "11111111-1111-4111-8111-111111111111",
          "itemID": "lc:two-sum",
          "title": "Two Sum",
          "track": "SWE",
          "difficulty": "Easy",
          "targetMinutes": 15,
          "startedAt": 1000,
          "endedAt": 1600,
          "peekedHelp": false
        }
        """
        let sw = try JSONDecoder().decode(CompletedStopwatch.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(sw.aiWindowSeconds, 0)
        XCTAssertFalse(sw.detectedAIAssist)
    }

    // MARK: - Fundamentals Catalog

    func testFundamentalsCatalogCountsAndUniqueIDs() {
        XCTAssertGreaterThanOrEqual(PrepCatalog.csFundamentals.count, 12)
        XCTAssertGreaterThanOrEqual(PrepCatalog.mathFundamentals.count, 12)
        XCTAssertGreaterThanOrEqual(PrepCatalog.quantModeling.count, 8)
        let all = PrepCatalog.builtInNonLC
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for item in PrepCatalog.csFundamentals + PrepCatalog.mathFundamentals + PrepCatalog.quantModeling {
            XCTAssertFalse(item.prompt.isEmpty)
            XCTAssertFalse(item.answer.isEmpty)
            XCTAssertTrue(item.format.isFundamental)
        }
    }

    // MARK: - Strategist Calendar Window & Contingency Ladder

    func testCalendarWindowSelectsFittingBucket() {
        let now = day(2026, 11, 24, hour: 13, minute: 0)
        let events = [
            Strategist.BusyEvent(title: "Family Dinner", start: day(2026, 11, 24, hour: 14, minute: 10), end: day(2026, 11, 24, hour: 16, minute: 0)),
            Strategist.BusyEvent(title: "Evening Call", start: day(2026, 11, 24, hour: 19, minute: 0), end: day(2026, 11, 24, hour: 19, minute: 30)),
        ]
        let win = Strategist.CalendarWindow.compute(from: events, now: now, calendar: cal)
        XCTAssertNil(win.currentlyBusyTitle)
        XCTAssertEqual(win.freeMinutesUntilNext, 70)
        XCTAssertEqual(win.nextEventTitle, "Family Dinner")
        XCTAssertEqual(win.recommendedBucketMinutes, 60)
        XCTAssertEqual(win.remainingBusyCountToday, 2)
    }

    func testDeterministicStrategistCoversAllFiveBucketsAndFlagsAdminAndRecovery() {
        let now = day(2026, 11, 24, hour: 12, minute: 0)
        let plan = Strategist.deterministicPlan(.init(
            now: now,
            focusMinutesToday: 10,
            adminMinutesToday: 60,
            zeroStudyStreakDays: 3,
            coldUnassistedRate: 0.5,
            activeTargetCompany: "Anduril (Lattice)",
            topTargetItemID: "lc:number-of-islands",
            topTargetTitle: "Number of Islands",
            urgentCourseCode: "CPSC 3231",
            urgentCourseCategory: "SWE",
            urgentCourseDays: 14,
            recruitingUntouchedToday: true,
            lifeContext: Strategist.LifeContext.defaultSeed(now: now)
        ))
        XCTAssertEqual(plan.buckets.map(\.budgetMinutes), [30, 60, 90, 120, 240])
        XCTAssertTrue(plan.headline.contains("3 off-days"))
        XCTAssertTrue(plan.blindSpot.contains("Admin"))
        XCTAssertEqual(plan.bucket(for: 90)?.budgetMinutes, 90)
        XCTAssertEqual(plan.bucket(for: 100)?.budgetMinutes, 90)
    }

    func testStrategistPlanJSONParser() {
        let json = """
        {
          "headline": "Mexico recovery day — hit Anduril #1 cold",
          "coachingNote": "You have 2h before dinner.",
          "blindSpot": "Don't open ChatGPT during timed mocks.",
          "buckets": [
            {
              "budgetMinutes": 30,
              "theme": "Fast cold win",
              "steps": [
                {"kind": "cold_prep", "category": "LeetCode", "title": "Number of Islands", "detail": "Asserts first", "minutes": 25, "itemID": "lc:number-of-islands", "skillName": null},
                {"kind": "calibration", "category": "Quant", "title": "5m calibration", "detail": "90% CI drill", "minutes": 5, "itemID": null, "skillName": null}
              ]
            },
            {
              "budgetMinutes": 60,
              "theme": "Cold + Jane Street grill",
              "steps": [
                {"kind": "cold_prep", "category": "LeetCode", "title": "Number of Islands", "detail": "Base + UF", "minutes": 25, "itemID": "lc:number-of-islands", "skillName": null},
                {"kind": "agent_grill", "category": "Quant", "title": "Jane Street MM grill", "detail": "Run with Neon", "minutes": 35, "itemID": null, "skillName": "jane-street-quant"}
              ]
            }
          ]
        }
        """
        let parsed = Strategist.parsePlan(Data(json.utf8), model: "Gemini 4 Neon")
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.model, "Gemini 4 Neon")
        XCTAssertEqual(parsed?.buckets.count, 2)
        XCTAssertEqual(parsed?.bucket(for: 60)?.steps.last?.skillName, "jane-street-quant")
    }

    // MARK: - Agent Harness Inbox Decoding

    func testAgentInboxParsesCommandsAndSkipsBadLines() {
        let raw = """
        {"id":"cmd-1","at":"2026-11-24T19:00:00Z","sourceAgent":"Gemini 4 Neon","kind":"log_prep_rep","logPrep":{"title":"Glosten-Milgrom Market Making","track":"Quant","format":"Quant Problem","rating":"Got it","seconds":1140,"hintLevel":0,"aiAssisted":false,"notes":"Derived spread = 100*alpha cold"}}
        not valid json
        {"id":"cmd-2","at":"2026-11-24T19:05:00Z","sourceAgent":"Gemini 4 Neon","kind":"set_life_context","lifeContext":{"note":"In Mexico till Sunday","mode":"Travel / Break","energy":"High"}}
        {"id":"cmd-3","at":"2026-11-25T19:30:00Z","sourceAgent":"Gemini 4 Neon","kind":"update_target_list","updateTargetList":{"interviewDate":"2026-12-01T19:00:00Z","items":[{"itemID":"lc:pacific-atlantic-water-flow","tier":1,"rank":4,"followUps":[{"id":"pawf-flow","status":"Coded"}]}]}}
        """
        let cmds = AgentHarness.parseInboxLines(raw)
        XCTAssertEqual(cmds.count, 3)
        XCTAssertEqual(cmds[0].kind, .logPrepRep)
        XCTAssertEqual(cmds[0].logPrep?.aiAssisted, false)
        XCTAssertEqual(cmds[1].kind, .setLifeContext)
        XCTAssertEqual(cmds[1].lifeContext?.note, "In Mexico till Sunday")
        XCTAssertEqual(cmds[2].kind, .updateTargetList)
        XCTAssertEqual(cmds[2].updateTargetList?.items?.first?.tier, 1)
        XCTAssertEqual(cmds[2].updateTargetList?.items?.first?.followUps?.first?.status, "Coded")
    }

    // MARK: - Quant Drills & Calibration

    func testCalibrationStatsDetectsOverconfidenceAndCalibration() {
        let q = QuantDrills.calibrationBank[0]
        let entries = [
            QuantDrills.CalibrationEntry(questionID: q.id, low: 15, high: 16.5, trueValue: q.trueValue),
            QuantDrills.CalibrationEntry(questionID: q.id, low: 1, high: 2, trueValue: 10),
            QuantDrills.CalibrationEntry(questionID: q.id, low: 1, high: 2, trueValue: 10),
            QuantDrills.CalibrationEntry(questionID: q.id, low: 1, high: 2, trueValue: 10),
            QuantDrills.CalibrationEntry(questionID: q.id, low: 1, high: 2, trueValue: 10),
        ]
        let stats = QuantDrills.CalibrationStats.compute(entries)
        XCTAssertEqual(stats.hits, 1)
        XCTAssertEqual(stats.total, 5)
        XCTAssertTrue(stats.verdict.contains("Overconfident"))

        let flash = QuantDrills.randomFlash(seed: 42)
        XCTAssertTrue(flash.isCorrect(flash.exactAnswer))
    }
}
