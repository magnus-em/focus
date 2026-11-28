import XCTest
@testable import FocusCore

final class PrepCoreTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    // MARK: - URL extraction

    func testLeetCodeSlugRequiresActiveRegularHttpsHost() {
        XCTAssertEqual(PrepURL.leetCodeSlug(url: "https://leetcode.com/problems/merge-intervals/description/", privacy: .regular, active: true), "merge-intervals")
        XCTAssertNil(PrepURL.leetCodeSlug(url: "https://leetcode.com/problems/merge-intervals/", privacy: .incognito, active: true))
        XCTAssertNil(PrepURL.leetCodeSlug(url: "https://leetcode.com/problems/merge-intervals/", privacy: .regular, active: false))
        XCTAssertNil(PrepURL.leetCodeSlug(url: "https://leetcode.com.evil.example/problems/two-sum/", privacy: .regular, active: true))
        XCTAssertNil(PrepURL.leetCodeSlug(url: "http://leetcode.com/problems/two-sum/", privacy: .regular, active: true))
    }

    // MARK: - Spaced Repetition Scheduler

    func testSchedulerClimbsAndDropsLadderHonestly() {
        let t0 = day(2026, 11, 1)
        func rep(_ date: Date, _ rating: Confidence, seconds: Double? = 1200, help: Bool = false, unrated: Bool = false) -> PrepRep {
            PrepRep(itemID: "lc:merge-intervals", title: "Merge Intervals", track: .swe, topic: "Intervals",
                    difficulty: .medium, date: date, rating: rating, seconds: seconds, targetMinutes: 25,
                    usedHelp: help, unrated: unrated)
        }

        // First solve clean & fast (<= 70% of 25m = 1050s) jumps straight to 7d.
        let fastFirst = PrepScheduler.reviewState(for: [rep(t0, .solid, seconds: 900)], calendar: cal)!
        XCTAssertEqual(fastFirst.intervalDays, 7)
        XCTAssertEqual(fastFirst.mastery, .solid)

        // First solve clean & normal pace (20m <= 25m) schedules 3d.
        let normalFirst = PrepScheduler.reviewState(for: [rep(t0, .solid, seconds: 1200)], calendar: cal)!
        XCTAssertEqual(normalFirst.intervalDays, 3)

        // Clean but over target time (35m > 25m) caps at short fluency redo (2-3d).
        let slowFirst = PrepScheduler.reviewState(for: [rep(t0, .solid, seconds: 2100)], calendar: cal)!
        XCTAssertLessThanOrEqual(slowFirst.intervalDays, 3)

        // Used help resets/caps short even if rated Got it.
        let helped = PrepScheduler.reviewState(for: [rep(t0, .solid, seconds: 1000, help: true)], calendar: cal)!
        XCTAssertEqual(helped.intervalDays, 1)

        // Struggled always resets to 1 day.
        let struggledAfterSolid = PrepScheduler.reviewState(for: [
            rep(t0, .solid, seconds: 900),
            rep(day(2026, 11, 8), .struggled, seconds: 1800)
        ], calendar: cal)!
        XCTAssertEqual(struggledAfterSolid.intervalDays, 1)
        XCTAssertEqual(struggledAfterSolid.mastery, .shaky)

        // Unrated historical bulk imports don't create fake spaced-rep mastery.
        XCTAssertNil(PrepScheduler.reviewState(for: [rep(t0, .solid, seconds: nil, unrated: true)], calendar: cal))
    }

    func testDueQueueOrdersMostOverdueAndStruggledFirst() {
        let now = day(2026, 11, 20)
        let reps = [
            PrepRep(itemID: "lc:a", title: "A", track: .swe, topic: "Graphs", difficulty: .medium,
                    date: day(2026, 11, 18), rating: .shaky, seconds: 1500, targetMinutes: 25, usedHelp: false),
            PrepRep(itemID: "lc:b", title: "B", track: .swe, topic: "Graphs", difficulty: .medium,
                    date: day(2026, 11, 15), rating: .struggled, seconds: 1800, targetMinutes: 25, usedHelp: true),
            PrepRep(itemID: "lc:c", title: "C", track: .swe, topic: "Graphs", difficulty: .medium,
                    date: day(2026, 11, 19), rating: .solid, seconds: 900, targetMinutes: 25, usedHelp: false),
        ]
        let due = PrepScheduler.dueQueue(reps: reps, catalogByID: [:], now: now, calendar: cal)
        XCTAssertEqual(due.map(\.itemID), ["lc:b", "lc:a"])
    }

    // MARK: - Optimal Daily Planner

    func testPlannerBalancesTrackDeficitAndPrioritizesDueColdRedo() {
        let now = day(2026, 11, 20)
        let catalog: [PrepItem] = [
            PrepItem(id: "lc:two-sum", track: .swe, format: .algorithm, title: "Two Sum", topic: "Arrays & Hashing", difficulty: .easy, frequency: 5, lcSlug: "two-sum", lcListMask: 3),
            PrepItem(id: "lc:course-schedule", track: .swe, format: .algorithm, title: "Course Schedule", topic: "Graphs", difficulty: .medium, frequency: 5, lcSlug: "course-schedule", lcListMask: 3),
            PrepItem(id: "lc:bit-trick", track: .swe, format: .algorithm, title: "Niche Bit", topic: "Bit Manipulation", difficulty: .medium, frequency: 2, lcSlug: "bit-trick", lcListMask: 0),
        ] + PrepCatalog.builtInNonLC

        // User spent lots of ML time this week and zero Quant time -> Quant should lead new reps!
        let weekly: [ProblemDomain: Double] = [.swe: 60, .quant: 0, .ml: 180]
        // One overdue struggled SWE item -> should claim slot 0 as Cold Redo.
        let reps = [
            PrepRep(itemID: "lc:two-sum", title: "Two Sum", track: .swe, topic: "Arrays & Hashing",
                    difficulty: .easy, date: day(2026, 11, 18), rating: .struggled, seconds: 1200, targetMinutes: 15, usedHelp: true)
        ]

        let plan = PrepPlanner.plan(budgetMinutes: 90, config: PrepConfig(), catalog: catalog, reps: reps,
                                    weeklyTrackMinutes: weekly, todayDoneIDs: [], now: now, calendar: cal)

        XCTAssertFalse(plan.slots.isEmpty)
        XCTAssertEqual(plan.slots.first?.kind, .coldRedo)
        XCTAssertEqual(plan.slots.first?.item.id, "lc:two-sum")
        // Quant has the biggest deficit (0% vs 30%), so trackOrder puts Quant ahead of ML.
        XCTAssertEqual(plan.trackOrder.first, .quant)
        XCTAssertEqual(plan.trackOrder.last, .ml)
        // High-frequency Graphs curated item beats low-frequency Bit Manipulation.
        let sweSlot = plan.slots.first { $0.kind != .coldRedo && $0.item.track == .swe }
        XCTAssertEqual(sweSlot?.item.id, "lc:course-schedule")
    }

    func testUpcomingInterviewTiltsTrackWeights() {
        let now = day(2026, 11, 20)
        var config = PrepConfig(sweWeight: 45, quantWeight: 30, mlWeight: 25)
        config.upcomingInterview = UpcomingInterview(title: "Jane Street", date: day(2026, 11, 24), track: .quant)
        let weights = config.normalizedWeights(now: now)
        XCTAssertGreaterThan(weights[.quant] ?? 0, weights[.swe] ?? 0)
        XCTAssertEqual(weights.values.reduce(0, +), 1.0, accuracy: 0.0001)
    }

    func testSwapOffsetsDeterministicallyCycleCandidates() {
        let now = day(2026, 11, 20)
        let catalog = PrepCatalog.builtInNonLC
        let p0 = PrepPlanner.plan(budgetMinutes: 90, config: PrepConfig(), catalog: catalog, reps: [],
                                  weeklyTrackMinutes: [:], todayDoneIDs: [], swapOffsets: [:], now: now, calendar: cal)
        guard let firstSlot = p0.slots.first, firstSlot.candidateCount > 1 else {
            return XCTFail("Expected swappable slot")
        }
        let p1 = PrepPlanner.plan(budgetMinutes: 90, config: PrepConfig(), catalog: catalog, reps: [],
                                  weeklyTrackMinutes: [:], todayDoneIDs: [], swapOffsets: [firstSlot.id: 1], now: now, calendar: cal)
        XCTAssertNotEqual(p0.slots.first?.item.id, p1.slots.first?.item.id)
    }

    // MARK: - Honest Analytics

    func testAnalyticsExcludesUnratedAndTracksFailureModesAndRedos() {
        let now = day(2026, 11, 20)
        let reps = [
            // Unrated historical import must not inflate interview-ready share.
            PrepRep(itemID: "lc:old", title: "Old", track: .swe, topic: "Arrays & Hashing", difficulty: .easy,
                    date: day(2026, 11, 19), rating: .solid, seconds: nil, targetMinutes: 15, usedHelp: false, unrated: true),
            // Struggled first try -> clean fast redo.
            PrepRep(itemID: "lc:lru", title: "LRU Cache", track: .swe, topic: "Linked List", difficulty: .medium,
                    date: day(2026, 11, 16), rating: .struggled, seconds: 2000, targetMinutes: 25, usedHelp: true, failureMode: .implementation),
            PrepRep(itemID: "lc:lru", title: "LRU Cache", track: .swe, topic: "Linked List", difficulty: .medium,
                    date: day(2026, 11, 19), rating: .solid, seconds: 1100, targetMinutes: 25, usedHelp: false),
            // Clean but too slow -> clean = true, interviewReady = false!
            PrepRep(itemID: "quant:dice", title: "Dice", track: .quant, topic: "Expected Value", difficulty: .medium,
                    date: day(2026, 11, 19), rating: .solid, seconds: 1600, targetMinutes: 20, usedHelp: false, failureMode: .speed),
        ]

        let w = PrepAnalytics.lastSevenDays(reps, now: now, calendar: cal).now
        XCTAssertEqual(w.reps, 4)
        XCTAssertEqual(w.ratedReps, 3)
        XCTAssertEqual(w.clean, 2)
        XCTAssertEqual(w.interviewReady, 1)

        let failures = PrepAnalytics.failureModes(reps, days: 30, now: now, calendar: cal)
        XCTAssertEqual(failures.count, 2)

        let redos = PrepAnalytics.redos(reps)
        XCTAssertEqual(redos.count, 1)
        XCTAssertTrue(redos[0].improved)
        XCTAssertFalse(redos[0].worse)
    }

    // MARK: - Curated Bank Integrity

    func testBuiltInCatalogHasUniqueIDsAndCompleteContent() {
        let all = PrepCatalog.builtInNonLC
        XCTAssertGreaterThanOrEqual(all.count, 40)
        let ids = Set(all.map(\.id))
        XCTAssertEqual(ids.count, all.count, "Duplicate PrepItem IDs in PrepCatalog")
        XCTAssertTrue(all.contains { $0.track == .quant })
        XCTAssertTrue(all.contains { $0.track == .ml && $0.format == .mlCoding })
        XCTAssertTrue(all.contains { $0.track == .ml && $0.format == .mlTheory })
        XCTAssertTrue(all.contains { $0.track == .swe && $0.format == .practical })
        for item in all {
            XCTAssertFalse(item.title.isEmpty, item.id)
            XCTAssertFalse(item.prompt.isEmpty, item.id)
            XCTAssertFalse(item.answer.isEmpty, item.id)
            XCTAssertGreaterThan(item.targetMinutes, 0, item.id)
            XCTAssertTrue(item.track.categories.contains(item.topic), "Unknown topic \(item.topic) for \(item.id)")
        }
    }

    func testPrepAgentPromptRoutingAndCloudSyncTransientDetection() {
        let qMarket = PrepItem(id: "q:mm", track: .quant, format: .probability, title: "Coin Market Making",
                               topic: "Market Making", difficulty: .medium, targetMinutes: 20, prompt: "Make a market on sum of 3 dice.")
        let qMath = PrepItem(id: "q:svd", track: .quant, format: .mathDerivation, title: "SVD & Schur Complement",
                             topic: "Linear Algebra", difficulty: .hard, targetMinutes: 25)
        let mlItem = PrepItem(id: "ml:rope", track: .ml, format: .mlCoding, title: "RoPE From Scratch",
                              topic: "Transformers", difficulty: .medium, targetMinutes: 30)
        let csItem = PrepItem(id: "cs:vm", track: .swe, format: .csFundamentals, title: "Page Tables & TLB",
                              topic: "CS Fundamentals", difficulty: .medium, targetMinutes: 20)

        let builtQ = PrepAgentPrompt.build(item: qMarket)
        XCTAssertEqual(builtQ.skill, "jane-street-quant")
        XCTAssertTrue(builtQ.prompt.contains("focus_log_prep_rep"))
        XCTAssertEqual(PrepAgentPrompt.skill(for: qMath), "quant-research-math")
        XCTAssertEqual(PrepAgentPrompt.skill(for: mlItem), "frontier-ml-loop")
        XCTAssertEqual(PrepAgentPrompt.skill(for: csItem), "cs-systems-grill")

        let cancelled = NSError(domain: NSCocoaErrorDomain, code: 134419, userInfo: [NSLocalizedDescriptionKey: "Request cancelled"])
        XCTAssertTrue(CloudSyncMonitor.isTransient(cancelled))
        let hardErr = NSError(domain: "CKErrorDomain", code: 25, userInfo: [NSLocalizedDescriptionKey: "Quota exceeded"])
        XCTAssertFalse(CloudSyncMonitor.isTransient(hardErr))
    }
}

final class PrepRedoSoonTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    private func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))!
    }

    private func rep(_ date: Date, _ rating: Confidence = .solid, seconds: Double? = 1200,
                     mode: PrepRepMode = .timed, redo: PrepRedoSoon? = nil, focus: String? = nil,
                     followUp: String? = nil) -> PrepRep {
        PrepRep(itemID: "lc:course-schedule", title: "Course Schedule", track: .swe, topic: "Graphs",
                difficulty: .medium, date: date, rating: rating, seconds: seconds, targetMinutes: 25,
                usedHelp: false, mode: mode, approaches: ["3-state DFS"],
                followUpID: followUp, redoAt: redo.map { $0.date(after: date, calendar: cal) }, redoFocus: focus)
    }

    func testRedoDates() {
        let logged = at(26, 14, 10)
        XCTAssertEqual(PrepRedoSoon.inAnHour.date(after: logged, calendar: cal), at(26, 15, 10))
        XCTAssertEqual(PrepRedoSoon.laterToday.date(after: logged, calendar: cal), at(26, 17, 10))
        XCTAssertEqual(PrepRedoSoon.tomorrow.date(after: logged, calendar: cal), at(27, 0))
        XCTAssertEqual(PrepRedoSoon.inTwoDays.date(after: logged, calendar: cal), at(28, 0))
        XCTAssertEqual(PrepRedoSoon(agentValue: "later_today"), .laterToday)
        XCTAssertEqual(PrepRedoSoon(agentValue: "in_2_days"), .inTwoDays)
        XCTAssertNil(PrepRedoSoon(agentValue: "someday"))
    }

    func testRequestedRedoBecomesDueAtItsTimeNotBefore() {
        let explore = rep(at(26, 14), .shaky, seconds: 5400, mode: .explore, redo: .laterToday, focus: "redo with Kahn's BFS")
        let state = PrepScheduler.reviewState(for: [explore], calendar: cal)!
        XCTAssertEqual(state.requestedRedoAt, at(26, 17))
        XCTAssertEqual(state.requestedRedoFocus, "redo with Kahn's BFS")
        XCTAssertFalse(state.isDue(at: at(26, 16, 59), calendar: cal))
        XCTAssertTrue(state.isRequestedRedoPending(at: at(26, 16, 59)))
        XCTAssertTrue(state.isDue(at: at(26, 17), calendar: cal))

        let queue = PrepScheduler.dueQueue(reps: [explore], catalogByID: [:], now: at(26, 17, 30), calendar: cal)
        XCTAssertEqual(queue.map(\.itemID), ["lc:course-schedule"])
    }

    func testNoRedoKeepsItemOutOfTheQueueUntilLoggedAgain() {
        var easy = rep(at(26, 14))
        easy.noRedo = true
        let state = PrepScheduler.reviewState(for: [easy], calendar: cal)!
        XCTAssertTrue(state.noRedo)
        XCTAssertFalse(state.isDue(at: at(26, 14).addingTimeInterval(200 * 86400), calendar: cal))
        XCTAssertTrue(PrepScheduler.dueQueue(reps: [easy], catalogByID: [:], now: at(26, 14).addingTimeInterval(200 * 86400), calendar: cal).isEmpty)

        let again = rep(at(27, 14))
        let resumed = PrepScheduler.reviewState(for: [easy, again], calendar: cal)!
        XCTAssertFalse(resumed.noRedo)
        XCTAssertTrue(resumed.isDue(at: at(27, 14).addingTimeInterval(60 * 86400), calendar: cal))
    }

    func testAnyLaterRepAnswersTheRequest() {
        let explore = rep(at(26, 14), mode: .explore, redo: .inAnHour)
        let redo = rep(at(26, 15, 30))
        let state = PrepScheduler.reviewState(for: [explore, redo], calendar: cal)!
        XCTAssertNil(state.requestedRedoAt)
        XCTAssertFalse(state.isDue(at: at(26, 20), calendar: cal))

        let followUp = rep(at(26, 15, 30), followUp: "fu-1")
        XCTAssertNil(PrepScheduler.reviewState(for: [explore, followUp], calendar: cal)!.requestedRedoAt)
    }

    func testSameDayRedoDoesNotClimbTheLadderOrCountAsSecondDay() {
        // Clean timed first solve → 3d. A clean same-day redo can't push it to 7d.
        let first = rep(at(26, 10))
        let sameDay = rep(at(26, 15), seconds: 700)
        let state = PrepScheduler.reviewState(for: [first, sameDay], calendar: cal)!
        XCTAssertEqual(state.intervalDays, 3)
        XCTAssertEqual(state.distinctCleanDays, 1)
        XCTAssertEqual(PrepScheduler.previewNextDays(existingReps: [first], rating: .solid, usedHelp: false,
                                                     seconds: 700, targetMinutes: 25,
                                                     now: at(26, 15), calendar: cal), 3)
        // A same-day failure still drops it.
        let flop = rep(at(26, 15), .struggled)
        XCTAssertEqual(PrepScheduler.reviewState(for: [first, flop], calendar: cal)!.intervalDays, 1)
        // The next day climbs normally.
        let nextDay = rep(at(27, 10), seconds: 700)
        XCTAssertEqual(PrepScheduler.reviewState(for: [first, nextDay], calendar: cal)!.intervalDays, 14)
    }

    func testPlannerPutsRipeRequestedRedoFirstEvenIfDoneToday() {
        let item = PrepItem(id: "lc:course-schedule", track: .swe, format: .algorithm, title: "Course Schedule",
                            topic: "Graphs", difficulty: .medium, targetMinutes: 25)
        let explore = rep(at(26, 14), .shaky, seconds: 5400, mode: .explore, redo: .inAnHour, focus: "Kahn's BFS")
        let plan = PrepPlanner.plan(budgetMinutes: 60, config: PrepConfig(), catalog: [item], reps: [explore],
                                    weeklyTrackMinutes: [:], todayDoneIDs: ["lc:course-schedule"],
                                    now: at(26, 15, 30), calendar: cal)
        XCTAssertEqual(plan.slots.first?.item.id, "lc:course-schedule")
        XCTAssertEqual(plan.slots.first?.kind, .coldRedo)
        XCTAssertTrue(plan.slots.first?.reason.contains("You asked to redo") ?? false)

        let early = PrepPlanner.plan(budgetMinutes: 60, config: PrepConfig(), catalog: [item], reps: [explore],
                                     weeklyTrackMinutes: [:], todayDoneIDs: ["lc:course-schedule"],
                                     now: at(26, 14, 30), calendar: cal)
        XCTAssertFalse(early.slots.contains { $0.item.id == "lc:course-schedule" })
    }

    func testDetectRedoRequestFromNotes() {
        XCTAssertEqual(PrepNoteParser.detectRedoRequest(in: "spent forever on the DFS coloring, want to redo it tonight from blank"), .laterToday)
        XCTAssertEqual(PrepNoteParser.detectRedoRequest(in: "Do it again in an hour"), .inAnHour)
        XCTAssertEqual(PrepNoteParser.detectRedoRequest(in: "I'll try this again tomorrow with Kahn's"), .tomorrow)
        XCTAssertEqual(PrepNoteParser.detectRedoRequest(in: "redo in 2 days"), .inTwoDays)
        XCTAssertEqual(PrepNoteParser.detectRedoRequest(in: "should redo this soon"), .laterToday)
        XCTAssertNil(PrepNoteParser.detectRedoRequest(in: "no need to redo, clean. tomorrow is graphs"))
        XCTAssertNil(PrepNoteParser.detectRedoRequest(in: "tomorrow I'll start heaps"))
        XCTAssertEqual(PrepNoteParser.parseSingleRules("got it, 3-state DFS. redo later today").redo, .laterToday)
    }
}
