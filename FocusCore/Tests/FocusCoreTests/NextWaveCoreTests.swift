import XCTest
@testable import FocusCore

final class NextWaveCoreTests: XCTestCase {
    override func tearDown() {
        CoachCourse.resetRosterToDefault()
        super.tearDown()
    }

    // MARK: - Dynamic Course Roster

    func testDynamicCourseRosterSupportsNewSemesterAndCalendarDiscovery() {
        let spring = [
            CoachCourse.RosterEntry(code: "CPSC 4240", name: "Parallel Programming", category: "SWE", aliases: ["4240"], semester: "Spring 2027"),
            CoachCourse.RosterEntry(code: "STAT 3120", name: "Linear Models", category: "Math", aliases: ["Linear Models"], semester: "Spring 2027"),
        ]
        CoachCourse.setRoster(spring)
        XCTAssertEqual(CoachCourse.known.map(\.code), ["CPSC 4240", "STAT 3120"])
        XCTAssertEqual(CoachCourse.name(of: "CPSC 4240"), "Parallel Programming")
        XCTAssertEqual(CoachCourse.enrolledCourse(forCalendarTitle: "CS 4240 Lecture")?.code, "CPSC 4240")
        XCTAssertEqual(CoachCourse.enrolledCourse(forCalendarTitle: "Linear Models Exam 1")?.code, "STAT 3120")
        XCTAssertNil(CoachCourse.enrolledCourse(forCalendarTitle: "MATH 244 Lecture"))

        let discovered = CoachCourse.discoverCalendarCourses(
            titles: ["CPSC 4240 Lecture", "ECON 2510 Seminar", "MATH 350 Midterm"],
            existing: spring
        )
        XCTAssertEqual(discovered, ["ECON 2510", "MATH 350"])
    }

    // MARK: - Declarative Policy + Local Screen Classifier

    func testDeclarativePolicyTraceAndLocalClassifierRespectInvariants() {
        let trace = ScreenClassificationPolicy.evaluateWithTrace(
            category: "SWE", app: "Cursor", title: "DashboardView.swift — focus", text: "build Focus app", source: .model
        )
        XCTAssertEqual(trace.decision.category, "Admin")
        XCTAssertEqual(trace.ruleID, "focus-project-admin")

        let now = Date()
        let examples = [
            LocalScreenClassifier.Example(app: "Preview", title: "cpsc4585_hmc_notes.pdf", textExcerpt: "hamiltonian monte carlo posterior sampling", category: "HW", weight: 2.5, at: now),
            LocalScreenClassifier.Example(app: "Preview", title: "cpsc4585_vi_lecture.pdf", textExcerpt: "variational inference elbo probabilistic programming", category: "HW", weight: 2.5, at: now),
            LocalScreenClassifier.Example(app: "Preview", title: "math244_graph_coloring.pdf", textExcerpt: "chromatic number bipartite proof induction", category: "Math", weight: 2.5, at: now),
            LocalScreenClassifier.Example(app: "Preview", title: "math244_posets_chains.pdf", textExcerpt: "dilworth theorem antichain lattice proof", category: "Math", weight: 2.5, at: now),
        ]
        let clf = LocalScreenClassifier(examples: examples)
        let pred = clf.predict(app: "Preview", title: "cpsc4585_hmc_homework.pdf", text: "hamiltonian monte carlo sampling")
        XCTAssertEqual(pred?.category, "HW")

        // Hard invariant vetoes even if classifier examples point elsewhere: Focus project is ALWAYS Admin.
        let focusWorkExamples = [
            LocalScreenClassifier.Example(app: "Cursor", title: "FocusCore_ScreenWatcher.swift", category: "SWE", weight: 3.0, at: now),
            LocalScreenClassifier.Example(app: "Cursor", title: "FocusCore_DashboardView.swift", category: "SWE", weight: 3.0, at: now),
        ]
        let poisoned = LocalScreenClassifier(examples: focusWorkExamples)
        let guarded = poisoned.predict(app: "Cursor", title: "ScreenWatcher.swift — focus", text: "improve focus app")
        XCTAssertEqual(guarded?.category, "Admin")

        // A lone match must be one of your answers, not one of Grok's readings.
        let teacherOnly = LocalScreenClassifier(examples: [
            LocalScreenClassifier.Example(app: "Claude", title: "Weakest tower/sensor coverage", category: "Admin", weight: 0.65, at: now),
        ])
        XCTAssertNil(teacherOnly.predict(app: "Claude", title: "Weakest tower/sensor coverage", text: "binary search"))
        let yours = LocalScreenClassifier(examples: [
            LocalScreenClassifier.Example(app: "Claude", title: "Weakest tower/sensor coverage", category: "LeetCode", weight: 2.2, at: now),
        ])
        XCTAssertEqual(yours.predict(app: "Claude", title: "Weakest tower/sensor coverage", text: "binary search")?.category, "LeetCode")

        // A vote still needs the model's evidence: LeetCode in a chat needs a coding problem on screen.
        let prepChats = LocalScreenClassifier(examples: (1...7).map {
            LocalScreenClassifier.Example(app: "ChatGPT", title: "Anduril SWE prep \($0)", category: "LeetCode", weight: 2.2, at: now)
        })
        XCTAssertNil(prepChats.predict(app: "ChatGPT", title: "Anduril SWE Return Offers",
                                       text: "what are the odds of a return offer after the internship"))

        let report = ScreenClassificationReplay.evaluate(cases: [
            .init(app: "Preview", title: "cpsc4585_hmc_homework.pdf", text: "hamiltonian monte carlo", modelProposal: "Math", truth: "HW"),
            .init(app: "Cursor", title: "ScreenWatcher.swift — focus", text: "focus app", modelProposal: "SWE", truth: "Admin"),
        ], classifier: clf)
        XCTAssertEqual(report.correct, 2)
        XCTAssertEqual(report.wrong, 0)
    }

    // MARK: - Recruiting Pipeline

    func testRecruitingPipelineReconcilePrecedenceAndUpcomingInterview() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let app = RecruitingEvidence.Application(at: now.addingTimeInterval(-86400), company: "Jane Street", site: "janestreet.com", source: "page", title: "Thank you for applying to Jane Street")
        let futureInterview = RecruitingPipeline.CalendarEvent(title: "Jane Street Quant Technical Phone Screen", start: now.addingTimeInterval(3 * 86400), end: now.addingTimeInterval(3 * 86400 + 3600))
        let classEvent = RecruitingPipeline.CalendarEvent(title: "MATH 244 Exam 1", start: now.addingTimeInterval(2 * 86400), end: now.addingTimeInterval(2 * 86400 + 3600))

        var doc = RecruitingPipeline.Document(entries: [
            RecruitingPipeline.Entry(id: "manual-1", company: "Jane Street", role: "Quant Trading Intern", track: .quant, stage: .target, url: "https://janestreet.com/careers")
        ])
        doc = RecruitingPipeline.reconcile(doc: doc, applications: [app], calendarEvents: [futureInterview, classEvent], now: now)
        XCTAssertEqual(doc.entries.count, 1)
        XCTAssertEqual(doc.entries[0].stage, .phone)
        XCTAssertEqual(doc.entries[0].track, .quant)
        XCTAssertEqual(doc.entries[0].nextDate, futureInterview.start)

        let upcoming = RecruitingPipeline.nearestUpcomingInterview(in: doc.entries, now: now)
        XCTAssertEqual(upcoming?.track, .quant)
        XCTAssertEqual(upcoming?.date, futureInterview.start)

        // Tombstones prevent deleted passive applications from reappearing.
        let stripeApp = RecruitingEvidence.Application(at: now, company: "Stripe", site: "stripe.com", source: "email", title: "Application received")
        doc.tombstones.insert(stripeApp.id)
        let after = RecruitingPipeline.reconcile(doc: doc, applications: [stripeApp], calendarEvents: [], now: now)
        XCTAssertFalse(after.entries.contains { $0.company == "Stripe" })
    }

    // MARK: - Course Hub & Finals Drill

    func testCourseHubAggregatesShakyAndInterleavesDrills() {
        let cal = Calendar(identifier: .gregorian)
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 13))!
        let examDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!

        let rec = CoachDay.Record(
            day: "2026-11-22",
            content: CoachDay.Content(
                headline: "Discrete Math proofs and Systems cache labs",
                timeline: [],
                study: [
                    CoachDay.Study(course: "MATH 244", category: "Math", topics: ["Dilworth's theorem", "PSet 8 schedule"],
                                   digest: "Worked through poset chain decompositions.",
                                   shaky: ["Proving the inductive step of Dilworth's theorem", "The screen did not show enough"]),
                ],
                questions: [
                    CoachDay.Question(course: "MATH 244", topic: "Posets", question: "State Dilworth's theorem.", answer: "Max antichain = min chain cover.", source: "11/22"),
                    CoachDay.Question(course: "MATH 244", topic: "Graphs", question: "When is a graph bipartite?", answer: "No odd cycles.", source: "11/22"),
                ],
                other: [], planVsActual: nil, observations: []
            ),
            generatedAt: now, model: "grok-4.7", costUSD: 0.05, images: 2, promptVersion: 4
        )

        let exams = ExamPrep.exams(in: [ExamPrep.Event(title: "MATH 244 Final", start: examDate, busy: true)])
        let summaries = CourseHub.build(roster: CoachCourse.defaultRoster, records: [rec], exams: exams, now: now, calendar: cal)
        let math = try! XCTUnwrap(summaries.first { $0.entry.code == "MATH 244" })

        XCTAssertEqual(math.daysUntilExam, 17)
        XCTAssertEqual(math.topics.map(\.name), ["Dilworth's theorem"]) // PSet schedule logistics filtered
        XCTAssertEqual(math.shaky.count, 1) // "not show enough" filtered
        XCTAssertEqual(math.openShakyCount, 1)
        XCTAssertEqual(math.drillQuestions.count, 3) // 2 questions + 1 shaky self-explanation

        // Marking shaky solid removes it from open count
        let prog = CourseHub.Progress(solidShakyIDs: [math.shaky[0].id])
        let updated = CourseHub.build(roster: CoachCourse.defaultRoster, records: [rec], exams: exams, progress: prog, now: now, calendar: cal)
        let math2 = try! XCTUnwrap(updated.first { $0.entry.code == "MATH 244" })
        XCTAssertEqual(math2.openShakyCount, 0)
    }

    // MARK: - Comms Gate

    func testCommsGateDeflectPeepAndExpiryFlow() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var engine = CommsGate.Engine()
        let cfg = CommsGate.Config(enabled: true, gatedBundles: ["com.apple.MobileSMS"], peepSeconds: 120)

        let a1 = engine.tick(frontBundle: "com.apple.MobileSMS", frontAppName: "Messages", isFocusing: true,
                             focusCategory: "Math", streakSeconds: 300, config: cfg, now: t0)
        XCTAssertEqual(a1, .showGate(bundle: "com.apple.MobileSMS", appName: "Messages", focusCategory: "Math"))

        engine.grantPeep(bundle: "com.apple.MobileSMS", appName: "Messages", seconds: 120, now: t0)
        let a2 = engine.tick(frontBundle: "com.apple.MobileSMS", frontAppName: "Messages", isFocusing: true,
                             focusCategory: "Math", streakSeconds: 360, config: cfg, now: t0.addingTimeInterval(60))
        XCTAssertEqual(a2, .none)

        let a3 = engine.tick(frontBundle: "com.apple.MobileSMS", frontAppName: "Messages", isFocusing: true,
                             focusCategory: "Math", streakSeconds: 430, config: cfg, now: t0.addingTimeInterval(125))
        XCTAssertEqual(a3, .showPeepExpired(bundle: "com.apple.MobileSMS", appName: "Messages", focusCategory: "Math"))

        // Returning to study app dismisses cleanly
        let a4 = engine.tick(frontBundle: "com.apple.Preview", frontAppName: "Preview", isFocusing: true,
                             focusCategory: "Math", streakSeconds: 435, config: cfg, now: t0.addingTimeInterval(130))
        XCTAssertEqual(a4, .dismiss)
    }

    // MARK: - YouTube Filter Compiler

    func testYouTubeFilterTrainerAndProfileIntegration() throws {
        let log = """
        {"event":"hide","id":"v1","title":"INSANE NBA Drama Tonight","channel":"SportsTalk","at":"2026-11-15T10:00:00Z"}
        {"event":"hide","id":"v2","title":"NBA Trade Rumors Crazy","channel":"SportsTalk","at":"2026-11-15T10:05:00Z"}
        {"event":"open","id":"v3","title":"FlashAttention Explained Clearly","channel":"DeepDiveML","at":"2026-11-15T11:00:00Z"}
        {"event":"hideChannel","channel":"ClickbaitDaily","at":"2026-11-15T12:00:00Z"}
        """
        let rows = YouTubeFilterTrainer.parseLog(log)
        let ds = YouTubeFilterTrainer.buildDataset(from: rows)
        XCTAssertEqual(ds.hiddenVideos.count, 2)
        XCTAssertEqual(ds.openedVideos.count, 1)
        XCTAssertEqual(ds.hiddenChannels, ["ClickbaitDaily"])

        let compiledJSON = Data("""
        {
          "rubric": "Keep ML and systems talks; hide sports drama.",
          "hideChannels": [{"channel": "SportsTalk", "why": "sports"}, {"channel": "DeepDiveML", "why": "mistake"}],
          "keepChannels": ["DeepDiveML"],
          "hideMarks": [{"mark": "nba", "why": "sports"}],
          "keepMarks": ["flashattention"]
        }
        """.utf8)
        let profile = try YouTubeFilterTrainer.parseCompiled(compiledJSON, model: "grok-4.7", dataset: ds)
        // Guard prevented hiding a channel the user opened!
        XCTAssertNil(profile.hideChannels[YouTubeFeed.channelKey("DeepDiveML")])
        XCTAssertEqual(profile.hideChannels[YouTubeFeed.channelKey("SportsTalk")], "sports")

        let verdict = YouTubeFeed.quick(.init(id: "v9", title: "NBA Finals Recap", channel: "Random"), rules: [:], profile: profile)
        XCTAssertEqual(verdict?.keep, false)
        XCTAssertEqual(verdict?.why, "sports")

        let bt = YouTubeFilterTrainer.backtest(profile: profile, holdout: ds)
        XCTAssertEqual(bt.caughtHides, 2)
        XCTAssertEqual(bt.falsePositives.count, 0)
    }

    // MARK: - arXiv URLs, CoachChat Agent & Prep Mocks

    func testArxivURLParsing() {
        XCTAssertEqual(ReadingURL.arxivID("https://arxiv.org/abs/2312.00752v2"), "2312.00752v2")
        XCTAssertEqual(ReadingURL.arxivID("https://arxiv.org/pdf/2205.14135.pdf"), "2205.14135")
        XCTAssertEqual(ReadingURL.ar5ivURL(arxivID: "2205.14135")?.absoluteString, "https://ar5iv.labs.arxiv.org/html/2205.14135")
        XCTAssertNil(ReadingURL.arxivID("https://example.com/abs/1234.56789"))
    }

    func testCoachChatAgentResponseParsing() throws {
        let raw = Data("""
        {"toolCalls":[{"tool":"course_status","query":"MATH 244","days":null}],"answer":null}
        """.utf8)
        let parsed = try CoachChat.parseAgentResponse(raw)
        XCTAssertEqual(parsed.toolCalls.count, 1)
        XCTAssertEqual(parsed.toolCalls[0].tool, "course_status")
        XCTAssertNil(parsed.answer)
    }

    func testPrepMockPlannerAndExpandedCatalog() {
        let items = PrepCatalog.quantClassics + PrepCatalog.mlCoding + PrepCatalog.mlTheory + PrepCatalog.practicalSWE
        XCTAssertGreaterThanOrEqual(PrepCatalog.quantClassics.count, 30)
        XCTAssertGreaterThanOrEqual(PrepCatalog.mlCoding.count, 20)
        XCTAssertGreaterThanOrEqual(PrepCatalog.mlTheory.count, 20)
        XCTAssertGreaterThanOrEqual(PrepCatalog.practicalSWE.count, 14)

        var mock = PrepMockPlanner.build(preset: .ml45, catalog: items, solvedIDs: [], dueQueue: [])
        XCTAssertEqual(mock.slots.count, 3)
        XCTAssertEqual(mock.slots[0].format, .mlCoding)
        XCTAssertEqual(mock.slots[1].format, .mlTheory)

        let t0 = mock.startedAt
        mock.switchSlot(to: 1, at: t0.addingTimeInterval(600))
        XCTAssertEqual(mock.slots[0].elapsedSeconds, 600, accuracy: 0.1)
        mock.finish(at: t0.addingTimeInterval(1200))
        XCTAssertNotNil(mock.finishedAt)
        XCTAssertEqual(mock.slots[1].elapsedSeconds, 600, accuracy: 0.1)

        XCTAssertEqual(PrepURL.practiceSlug(url: "https://www.hackerrank.com/challenges/two-strings/problem", privacy: .regular, active: true), "hr:two-strings")
        let starter = PrepStarterGenerator.pythonStarter(for: PrepCatalog.mlCoding[0])
        XCTAssertTrue(starter.contains("import torch"))
    }

    // MARK: - Session Continuity & Live Briefing

    func testSessionContinuityInheritsActiveWorkThreadWithoutBreakingHardInvariants() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var continuity = SessionContinuity()
        continuity.observeConfirmed(
            category: "AI",
            course: "CPSC 7770",
            title: "flashattention_kernel.py — Cursor",
            text: "scaled dot product attention softmax tiling sram backpropagation",
            at: t0
        )

        // Helper terminal opened 1 min later inherits AI + CPSC 7770
        let term = continuity.infer(app: "Terminal", title: "zsh — pytest", text: "running test_tiling", runningCategory: "AI", at: t0.addingTimeInterval(60))
        XCTAssertEqual(term?.category, "AI")
        XCTAssertEqual(term?.course, "CPSC 7770")

        // Reference page with matching terms inherits AI
        let docs = continuity.infer(app: "Google Chrome", title: "PyTorch Documentation — scaled_dot_product_attention", text: "softmax tiling sram attention", runningCategory: "AI", at: t0.addingTimeInterval(120))
        XCTAssertEqual(docs?.category, "AI")

        // Hard invariants are NEVER overridden by active work thread
        XCTAssertNil(continuity.infer(app: "Google Chrome", title: "Home / X", text: "softmax attention tweet", runningCategory: "AI", at: t0.addingTimeInterval(130)))
        XCTAssertNil(continuity.infer(app: "Cursor", title: "ScreenWatcher.swift — focus", text: "build focus app attention", runningCategory: "AI", at: t0.addingTimeInterval(135)))

        // Expired thread (>15 min) returns nil
        XCTAssertNil(continuity.infer(app: "Terminal", title: "zsh", text: "softmax attention", runningCategory: "AI", at: t0.addingTimeInterval(16 * 60)))

        // Vision judgment JSON parsing
        let raw = Data(#"{"category":"AI","course":"CPSC 7770","what":"Debugging FlashAttention kernel","confidence":"high"}"#.utf8)
        let parsed = SessionContinuity.parseVisionJudgment(raw)
        XCTAssertEqual(parsed?.category, "AI")
        XCTAssertEqual(parsed?.course, "CPSC 7770")
        XCTAssertEqual(parsed?.confidence, "high")
    }

    func testLiveBriefingSnapshotAndCheckInParsing() {
        let g1 = Goals.Goal(title: "Daily recruiting", why: "Land summer internship", categories: ["Recruiting"], dailyMinutes: 30, avoided: true)
        let g2 = Goals.Goal(title: "Math depth", why: "Ace 244", categories: ["Math"], dailyMinutes: 60, avoided: false)

        let snap = LiveBriefing.buildSnapshot(
            focusMinutesToday: 135,
            dailyGoalMinutes: 300,
            bestStreakToday: 42,
            baselineHalfTimeMinutes: 18,
            topDistractorToday: "Messages",
            topDistractorCount: 4,
            goals: [g1, g2],
            minutesByCategoryToday: ["Math": 90, "Recruiting": 0],
            recentAccomplishments: ["Finished MATH 244 poset proof", "Solved 2 LeetCode mediums"],
            upcomingExamHint: ("Math", "MATH 244 Final in 10d"),
            autoSwitchesToday: 5
        )
        // Put-off untouched goal takes top priority over exam hint
        XCTAssertEqual(snap.suggestedNextCategory, "Recruiting")
        XCTAssertEqual(snap.goalPulses.count, 2)
        XCTAssertFalse(snap.goalPulses[0].met)
        XCTAssertTrue(snap.goalPulses[1].met)

        let raw = Data(#"{"headline":"Strong Math block, Recruiting untouched.","clicking":"42m deep streak on posets.","blindSpot":"Zero minutes on Recruiting.","nextBlockCategory":"Recruiting","nextBlockAction":"Submit 2 quant applications.","nextBlockMinutes":30}"#.utf8)
        let checkIn = LiveBriefing.parseCheckIn(raw, model: "grok-4.7")
        XCTAssertEqual(checkIn?.nextBlockCategory, "Recruiting")
        XCTAssertEqual(checkIn?.nextBlockMinutes, 30)
    }

    // MARK: - Company Target Mode, Follow-Ups, Habits & CSV Importer

    func testCompanyTargetModeRanksByFrequencyAndNeedAndSkipsAlreadyAsked() {
        let cal = Calendar(identifier: .gregorian)
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 15))!
        let seed = PrepTargetSeeds.andurilFinal(now: now)

        let catalog: [PrepItem] = [
            PrepItem(id: "lc:number-of-islands", track: .swe, format: .algorithm, title: "Number of Islands", topic: "Graphs", difficulty: .medium, frequency: 5, lcNumber: 200, lcSlug: "number-of-islands", lcListMask: 3),
            PrepItem(id: "lc:course-schedule-ii", track: .swe, format: .algorithm, title: "Course Schedule II", topic: "Graphs", difficulty: .medium, frequency: 5, lcNumber: 210, lcSlug: "course-schedule-ii", lcListMask: 3),
            PrepItem(id: "lc:video-stitching", track: .swe, format: .algorithm, title: "Video Stitching", topic: "Greedy", difficulty: .medium, frequency: 4, lcNumber: 1024, lcSlug: "video-stitching", lcListMask: 0),
            PrepItem(id: "lc:heaters", track: .swe, format: .algorithm, title: "Heaters", topic: "Binary Search", difficulty: .medium, frequency: 3, lcNumber: 475, lcSlug: "heaters", lcListMask: 0),
            PrepItem(id: "lc:shortest-word-distance", track: .swe, format: .algorithm, title: "Shortest Word Distance", topic: "Arrays & Hashing", difficulty: .easy, frequency: 3, lcNumber: 243, lcSlug: "shortest-word-distance", lcPaidOnly: true, lcListMask: 0),
        ]

        let plan = PrepPlanner.plan(
            budgetMinutes: 90,
            config: PrepConfig(hidePremium: true),
            catalog: catalog,
            reps: [],
            weeklyTrackMinutes: [:],
            todayDoneIDs: [],
            activeTargetList: seed,
            now: now,
            calendar: cal
        )

        // Heaters was already asked in real screen -> excluded!
        XCTAssertFalse(plan.slots.contains { $0.item.id == "lc:heaters" })
        // Number of Islands (#1 REDO) takes slot 0!
        XCTAssertEqual(plan.slots.first?.item.id, "lc:number-of-islands")
        XCTAssertEqual(plan.slots.first?.kind, .companyTarget)
        // Premium problem explicitly on target list is NOT hidden by hidePremium!
        let ranked = PrepTargetPlanner.rankedQueue(list: seed, catalogByID: Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) }), reps: [], states: [:], now: now, calendar: cal)
        XCTAssertTrue(ranked.contains { $0.item.id == "lc:shortest-word-distance" })
    }

    func testHabitsAnalyticsCSVImporterAndSwe60Checkpoints() {
        let cal = Calendar(identifier: .gregorian)
        let d1 = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 14))!
        let d2 = cal.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 14))!

        let reps = [
            PrepRep(itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: d1, rating: .solid, seconds: 1000, targetMinutes: 25, usedHelp: false,
                    assertsFirst: false, hintLevel: 1, selfCaughtBugs: 1, externalBugs: 2, statedComplexity: false),
            PrepRep(itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: d2, rating: .solid, seconds: 900, targetMinutes: 25, usedHelp: false,
                    assertsFirst: true, hintLevel: 0, selfCaughtBugs: 2, externalBugs: 0, statedComplexity: true),
        ]

        // Rep 1 had hintLevel: 1 -> usedHelp auto-forced true -> NOT clean -> only 1 distinct clean day so far!
        let state = PrepScheduler.reviewState(for: reps, calendar: cal)!
        XCTAssertEqual(state.distinctCleanDays, 1)
        XCTAssertFalse(state.hasDistinctDayCleanRedo)

        let habits = PrepAnalytics.habits(reps, days: 28, now: d2, calendar: cal)
        XCTAssertEqual(habits.assertsRate ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(habits.zeroHintRate ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(habits.selfCaughtBugShare ?? -1, 0.6, accuracy: 0.001)
        XCTAssertEqual(habits.cleanComplexityRate ?? -1, 0.5, accuracy: 0.001)

        // CSV importer
        let csv = """
        LC #,Problem,Tier,Rank,Status,Notes,Follow-ups
        200,"Number of Islands",1,1,REDO,"Union-find crashed","Land appears over time; 8-dir diagonals"
        475,Heaters,1,5,Asked in screen,"Solved with bisect","Tower covering most crossings"
        """
        let catalog = [
            PrepItem(id: "lc:number-of-islands", track: .swe, format: .algorithm, title: "Number of Islands", topic: "Graphs", difficulty: .medium, lcNumber: 200, lcSlug: "number-of-islands"),
            PrepItem(id: "lc:heaters", track: .swe, format: .algorithm, title: "Heaters", topic: "Binary Search", difficulty: .medium, lcNumber: 475, lcSlug: "heaters"),
        ]
        let imported = PrepTargetImporter.parseCSV(csv, company: "Anduril", catalog: catalog)
        XCTAssertEqual(imported.matchedCount, 2)
        XCTAssertEqual(imported.list.items[0].followUps.count, 2)
        XCTAssertTrue(imported.list.items[1].alreadyAsked)

        // 60m final mock checkpoints
        let mock = PrepMockSession(preset: .swe60, startedAt: d2, slots: [PrepMockSlot(item: catalog[0], allocatedMinutes: 60)])
        XCTAssertEqual(mock.nextCheckpoint(at: d2.addingTimeInterval(60))?.minute, 5)
        XCTAssertEqual(mock.activeCheckpointAlert(at: d2.addingTimeInterval(5 * 60 + 15))?.minute, 5)
        XCTAssertEqual(mock.activeCheckpointAlert(at: d2.addingTimeInterval(20 * 60 + 10))?.minute, 20)
    }

    func testVSCodeBlankStarterNeetCodeLinksAndFocusPrepClassification() {
        let islands = PrepItem(
            id: "lc:number-of-islands", track: .swe, format: .algorithm, title: "Number of Islands",
            topic: "Graphs", difficulty: .medium, url: "https://leetcode.com/problems/number-of-islands/",
            lcNumber: 200, lcSlug: "number-of-islands", lcListMask: 31
        )
        let course2 = PrepItem(
            id: "lc:course-schedule-ii", track: .swe, format: .algorithm, title: "Course Schedule II",
            topic: "Graphs", difficulty: .medium, url: "https://leetcode.com/problems/course-schedule-ii/",
            lcNumber: 210, lcSlug: "course-schedule-ii", lcListMask: 22
        )
        let video = PrepItem(
            id: "lc:video-stitching", track: .swe, format: .algorithm, title: "Video Stitching",
            topic: "Greedy", difficulty: .medium, url: "https://leetcode.com/problems/video-stitching/",
            lcNumber: 1024, lcSlug: "video-stitching", lcListMask: 0
        )

        XCTAssertTrue(islands.supportsVSCode)
        XCTAssertEqual(islands.leetCodeURL, "https://leetcode.com/problems/number-of-islands/")
        XCTAssertEqual(islands.neetCodeURL, "https://neetcode.io/problems/count-number-of-islands")
        XCTAssertEqual(course2.neetCodeURL, "https://neetcode.io/problems/course-schedule-ii")
        XCTAssertNil(video.neetCodeURL)

        let baseStarter = PrepStarterGenerator.pythonStarter(for: islands)
        XCTAssertTrue(baseStarter.contains("200. Number of Islands (Target: 25m)"))
        XCTAssertTrue(baseStarter.contains("https://leetcode.com/problems/number-of-islands/"))
        // Zero-spoiler guarantee: no topic tag, no target notes, no follow-up dump in base starter.
        XCTAssertFalse(baseStarter.contains("Graphs"))
        XCTAssertFalse(baseStarter.contains("Notes:"))
        XCTAssertFalse(baseStarter.contains("Follow-ups:"))
        XCTAssertTrue(baseStarter.contains("if __name__ == \"__main__\":"))
        XCTAssertFalse(baseStarter.contains("class Solution"))
        XCTAssertFalse(baseStarter.contains("def solve"))

        let fuStarter = PrepStarterGenerator.pythonStarter(
            for: islands,
            activeFollowUp: "Start with an empty water grid. Land cells now appear one at a time via add_land(r, c). Return island count after each addition.",
            followUpMinutes: 20
        )
        XCTAssertTrue(fuStarter.contains("Follow-up (Target: 20m)"))
        XCTAssertTrue(fuStarter.contains("add_land(r, c)"))
        XCTAssertFalse(fuStarter.contains("Graphs"))
        XCTAssertFalse(fuStarter.contains("Notes:"))

        let appendix = PrepStarterGenerator.followUpAppendix(
            prompt: "Each traversable cell now has a positive integer traversal cost.",
            targetMinutes: 20
        )
        XCTAssertTrue(appendix.contains("# --- Follow-up (Target: 20m) ---"))
        XCTAssertTrue(appendix.contains("# Each traversable cell now has a positive integer traversal cost."))

        // Guard against algorithm spoilers leaking back into seeded Tier-1 follow-up prompts.
        let seeded = PrepTargetSeeds.andurilFinal()
        let forbiddenSpoilers = ["Dijkstra", "Union-Find", "parent pointers", "bisect_right", "iterate 2n", "BFS over"]
        for item in seeded.tier1Items {
            for fu in item.followUps {
                for bad in forbiddenSpoilers {
                    XCTAssertFalse(
                        fu.prompt.localizedCaseInsensitiveContains(bad),
                        "Follow-up prompt for \(item.title) leaked spoiler '\(bad)': \(fu.prompt)"
                    )
                }
            }
        }

        let cal = Calendar(identifier: .gregorian)
        let day = cal.date(from: DateComponents(year: 2026, month: 11, day: 24))!
        XCTAssertEqual(PrepStarterGenerator.freshFileName(for: islands, existingNames: [], date: day, calendar: cal), "number_of_islands.py")
        XCTAssertEqual(PrepStarterGenerator.freshFileName(for: islands, existingNames: ["number_of_islands.py"], date: day, calendar: cal), "number_of_islands_2026-11-24.py")
        XCTAssertEqual(PrepStarterGenerator.freshFileName(for: islands, existingNames: ["number_of_islands.py", "number_of_islands_2026-11-24.py"], date: day, calendar: cal), "number_of_islands_2026-11-24_2.py")

        XCTAssertTrue(ScreenClassificationPolicy.isLeetCodePractice(title: "number_of_islands.py — focus-prep"))
        XCTAssertTrue(ScreenClassificationPolicy.isLeetCodePractice(title: "video_stitching.py — focus-prep — Visual Studio Code"))
        XCTAssertFalse(ScreenClassificationPolicy.isFocusProjectWork(title: "number_of_islands.py — focus-prep", text: "~/Code/focus-prep/number_of_islands.py"))
    }

    func testCountdownPhasesRankNonMonopolyCooldownAndSeedV2Merge() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Denver")!
        let nov25 = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 12))!
        let nov14 = cal.date(from: DateComponents(year: 2026, month: 11, day: 14, hour: 16))!
        let nov24 = cal.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 16))!

        let seed = PrepTargetSeeds.andurilFinal(now: nov25, calendar: cal)
        XCTAssertEqual(seed.seedVersion, PrepTargetSeeds.currentAndurilSeedVersion)
        XCTAssertEqual(seed.daysUntilInterview(at: nov25, calendar: cal), 6)
        let activeT1 = seed.tier1Items.filter { !$0.alreadyAsked }
        XCTAssertEqual(activeT1.count, 12)
        XCTAssertTrue(activeT1.contains { $0.itemID == "lc:pacific-atlantic-water-flow" })
        XCTAssertTrue(activeT1.contains { $0.itemID == "lc:design-circular-queue" })
        XCTAssertFalse(activeT1.contains { $0.itemID == "lc:course-schedule" })
        XCTAssertFalse(activeT1.contains { $0.itemID == "lc:brace-expansion" })

        let catalog: [PrepItem] = [
            PrepItem(id: "lc:number-of-islands", track: .swe, format: .algorithm, title: "Number of Islands", topic: "Graphs", difficulty: .medium, targetMinutes: 25, frequency: 5, lcNumber: 200, lcSlug: "number-of-islands"),
            PrepItem(id: "lc:pacific-atlantic-water-flow", track: .swe, format: .algorithm, title: "Pacific Atlantic Water Flow", topic: "Graphs", difficulty: .medium, targetMinutes: 25, frequency: 5, lcNumber: 417, lcSlug: "pacific-atlantic-water-flow"),
            PrepItem(id: "lc:video-stitching", track: .swe, format: .algorithm, title: "Video Stitching", topic: "Greedy", difficulty: .medium, targetMinutes: 25, frequency: 4, lcNumber: 1024, lcSlug: "video-stitching"),
            PrepItem(id: "lc:rotting-oranges", track: .swe, format: .algorithm, title: "Rotting Oranges", topic: "Graphs", difficulty: .medium, targetMinutes: 25, frequency: 5, lcNumber: 994, lcSlug: "rotting-oranges"),
        ]
        let byID = Dictionary(uniqueKeysWithValues: catalog.map { ($0.id, $0) })

        // Number of Islands was solved at 26m (1m over 25m target) -> near-pace, so untouched Pacific Atlantic & Shaky Video Stitching outrank it!
        let reps = [
            PrepRep(itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: nov14, rating: .solid, seconds: 26 * 60, targetMinutes: 25, usedHelp: false),
            PrepRep(itemID: "lc:rotting-oranges", title: "Rotting Oranges", track: .swe, topic: "Graphs",
                    difficulty: .medium, date: nov24, rating: .solid, seconds: 18 * 60, targetMinutes: 25, usedHelp: false),
        ]
        let states = PrepScheduler.allStates(reps, calendar: cal)
        let ranked = PrepTargetPlanner.rankedQueue(list: seed, catalogByID: byID, reps: reps, states: states, now: nov25, calendar: cal)
        XCTAssertNotEqual(ranked.first?.item.id, "lc:number-of-islands")
        // Yesterday's clean Rotting Oranges is cooled down below untouched Pacific Atlantic & Video Stitching.
        XCTAssertEqual(ranked.last?.item.id, "lc:rotting-oranges")

        let prog = PrepTargetPlanner.progress(for: seed, reps: reps, states: states, now: nov25, calendar: cal)
        XCTAssertEqual(prog.phase, .firstColdPass)
        XCTAssertEqual(prog.daysUntilInterview, 6)
        XCTAssertTrue(prog.paceLine.contains("6d left"))

        // Non-destructive V2 merge preserves user's already-coded follow-ups & custom follow-ups.
        var legacy = seed
        legacy.seedVersion = nil
        legacy.interviewDate = cal.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 12))
        if let idx = legacy.items.firstIndex(where: { $0.itemID == "lc:number-of-islands" }) {
            legacy.items[idx].followUps[0].status = .coded
            legacy.items[idx].followUps.append(PrepFollowUp(id: "custom-fu", prompt: "Custom island follow-up", status: .canExplain))
        }
        let merged = PrepTargetSeeds.mergeSeedV2(into: legacy, now: nov25, calendar: cal)
        XCTAssertEqual(merged.seedVersion, PrepTargetSeeds.currentAndurilSeedVersion)
        XCTAssertEqual(merged.daysUntilInterview(at: nov25, calendar: cal), 6)
        let noi = try! XCTUnwrap(merged.items.first { $0.itemID == "lc:number-of-islands" })
        XCTAssertEqual(noi.followUps.first(where: { $0.id == "noi-uf" })?.status, .coded)
        XCTAssertTrue(noi.followUps.contains { $0.id == "custom-fu" && $0.status == .canExplain })
    }

    func testPrepScreenActivityMatchesBrowserAndVSCodeAndFiltersNoise() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let catalog = [
            PrepItem(id: "lc:video-stitching", track: .swe, format: .algorithm, title: "Video Stitching", topic: "Greedy", difficulty: .medium, lcNumber: 1024, lcSlug: "video-stitching"),
            PrepItem(id: "lc:maximum-number-of-visible-points", track: .swe, format: .algorithm, title: "Maximum Number of Visible Points", topic: "Sliding Window", difficulty: .hard, lcNumber: 1610, lcSlug: "maximum-number-of-visible-points"),
            PrepItem(id: "lc:number-of-islands", track: .swe, format: .algorithm, title: "Number of Islands", topic: "Graphs", difficulty: .medium, lcNumber: 200, lcSlug: "number-of-islands"),
            PrepItem(id: "lc:house-robber", track: .swe, format: .algorithm, title: "House Robber", topic: "Dynamic Programming", difficulty: .medium, lcNumber: 198, lcSlug: "house-robber"),
        ]
        let obs: [PrepScreenActivity.Observation] = [
            .init(app: "Google Chrome", title: "Video Stitching - LeetCode", durationSeconds: 900, lastSeen: now.addingTimeInterval(-60)),
            .init(app: "Code", title: "video_stitching_2026-11-25.py — focus-prep", durationSeconds: 600, lastSeen: now),
            .init(app: "Google Chrome", title: "Maximum Number of Visible Points - LeetCode", durationSeconds: 1800, lastSeen: now.addingTimeInterval(-3600)),
            .init(app: "Google Chrome", title: "House Robber - LeetCode", durationSeconds: 30, lastSeen: now.addingTimeInterval(-120)),
            .init(app: "Google Chrome", title: "Problems - LeetCode", durationSeconds: 300, lastSeen: now),
            .init(app: "Code", title: "number_of_islands.py — focus-prep", durationSeconds: 420, lastSeen: now.addingTimeInterval(-300)),
        ]

        let detected = PrepScreenActivity.detectUnlogged(
            observations: obs,
            catalog: catalog,
            loggedTodayIDs: ["lc:maximum-number-of-visible-points"],
            pendingSyncSlugs: [],
            dismissedIDs: ["lc:number-of-islands"],
            minSeconds: 60
        )

        XCTAssertEqual(detected.count, 1)
        XCTAssertEqual(detected[0].item.id, "lc:video-stitching")
        XCTAssertEqual(detected[0].activeMinutes, 25)
        XCTAssertEqual(detected[0].sourceHint, "Browser + VS Code")
    }

    func testFollowUpStopwatchRoundTripAndBackwardCompatibility() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let running = RunningPrepAttempt(
            itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe,
            difficulty: .medium, targetMinutes: 20, startedAt: now,
            followUpID: "noi-uf", followUpPrompt: "Land appears one cell at a time (Union-Find)"
        )
        XCTAssertTrue(running.isFollowUp)
        let rData = try JSONEncoder().encode(running)
        let rDecoded = try JSONDecoder().decode(RunningPrepAttempt.self, from: rData)
        XCTAssertEqual(rDecoded.followUpID, "noi-uf")
        XCTAssertEqual(rDecoded.followUpPrompt, "Land appears one cell at a time (Union-Find)")

        let done = CompletedStopwatch(
            itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe,
            difficulty: .medium, targetMinutes: 20, startedAt: now, endedAt: now.addingTimeInterval(900),
            followUpID: "noi-uf", followUpPrompt: "Land appears one cell at a time (Union-Find)"
        )
        XCTAssertTrue(done.isFollowUp)
        let cData = try JSONEncoder().encode(done)
        let cDecoded = try JSONDecoder().decode(CompletedStopwatch.self, from: cData)
        XCTAssertEqual(cDecoded.followUpID, "noi-uf")
        XCTAssertEqual(cDecoded.withinTarget, true)
    }

    func testHabitsZeroHintCountsAIAssistAndUsedHelp() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let clean = PrepRep(
            itemID: "lc:daily-temperatures", title: "Daily Temperatures", track: .swe, topic: "Stack",
            difficulty: .medium, date: now.addingTimeInterval(-3600), rating: .solid, seconds: 720,
            targetMinutes: 25, usedHelp: false, hintLevel: 0, aiAssisted: false
        )
        let aiUsedWithZeroHintLevel = PrepRep(
            itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
            difficulty: .medium, date: now, rating: .shaky, seconds: 1440,
            targetMinutes: 25, usedHelp: true, hintLevel: 0, aiAssisted: true
        )
        let h = PrepAnalytics.habits([clean, aiUsedWithZeroHintLevel], days: 28, now: now)
        XCTAssertEqual(h.hintLogged, 2)
        XCTAssertEqual(h.zeroHintCount, 1)
        XCTAssertEqual(h.zeroHintRate ?? -1, 0.5, accuracy: 0.001)
    }

    func testTargetItemStatusSeparatesFollowUpsBaseRegressionsAndUnratedLC() {
        let cal = Calendar(identifier: .gregorian)
        let nov24 = cal.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 12))!
        let nov26 = cal.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 12))!

        let targetA = PrepTargetItem(
            itemID: "lc:daily-temperatures", rank: 11, tier: 1, title: "Daily Temperatures",
            seedStatus: .done, followUps: [PrepFollowUp(id: "dt-circ", prompt: "Circular array")]
        )
        let cleanBase = PrepRep(
            itemID: "lc:daily-temperatures", title: "Daily Temperatures", track: .swe, topic: "Stack",
            difficulty: .medium, date: nov24, rating: .solid, seconds: 720,
            targetMinutes: 25, usedHelp: false, aiAssisted: false
        )
        let shakyFollowUp = PrepRep(
            itemID: "lc:daily-temperatures", title: "Daily Temperatures", track: .swe, topic: "Stack",
            difficulty: .medium, date: nov26, rating: .shaky, seconds: 1100,
            targetMinutes: 20, usedHelp: false, aiAssisted: false,
            followUpID: "dt-circ", followUpPrompt: "Circular array"
        )
        let statesA = PrepScheduler.allStates([cleanBase, shakyFollowUp], calendar: cal)
        let statusA = PrepTargetPlanner.itemStatus(for: targetA, reps: [cleanBase, shakyFollowUp], state: statesA[targetA.itemID], now: nov26, calendar: cal)
        // Shaky follow-up must NOT regress a clean base solve.
        XCTAssertEqual(statusA.stage, .baseCold)
        XCTAssertEqual(statusA.badgeText, "Base cold")
        XCTAssertTrue(statusA.loggedToday)

        // Base regression AFTER an older clean base MUST be detected.
        let targetB = PrepTargetItem(itemID: "lc:number-of-islands", rank: 1, tier: 1, title: "Number of Islands", seedStatus: .redo)
        let oldClean = PrepRep(
            itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
            difficulty: .medium, date: nov24, rating: .solid, seconds: 1100,
            targetMinutes: 25, usedHelp: false, aiAssisted: false
        )
        let regressedBase = PrepRep(
            itemID: "lc:number-of-islands", title: "Number of Islands", track: .swe, topic: "Graphs",
            difficulty: .medium, date: nov26, rating: .shaky, seconds: 1440,
            targetMinutes: 25, usedHelp: true, aiAssisted: true
        )
        let statesB = PrepScheduler.allStates([oldClean, regressedBase], calendar: cal)
        let statusB = PrepTargetPlanner.itemStatus(for: targetB, reps: [oldClean, regressedBase], state: statesB[targetB.itemID], now: nov26, calendar: cal)
        XCTAssertEqual(statusB.stage, .needsWork)
        XCTAssertEqual(statusB.badgeText, "AI help")

        // Unrated LeetCode accept surfaces honestly instead of pretending untouched.
        let targetC = PrepTargetItem(itemID: "lc:making-a-large-island", rank: 5, tier: 1, title: "Making A Large Island", seedStatus: .attempted)
        let unratedLC = PrepRep(
            itemID: "lc:making-a-large-island", title: "Making A Large Island", track: .swe, topic: "Graphs",
            difficulty: .hard, date: nov24, rating: .solid, seconds: 5160,
            targetMinutes: 35, usedHelp: false, unrated: true
        )
        let statusC = PrepTargetPlanner.itemStatus(for: targetC, reps: [unratedLC], state: nil, now: nov26, calendar: cal)
        XCTAssertEqual(statusC.stage, .untouched)
        XCTAssertEqual(statusC.badgeText, "LC unrated")
        XCTAssertTrue(statusC.hasUnratedAccept)
    }

    func testDeterministicStrategistUsesCompanyTargetsInsteadOfQuantFlash() {
        let inputs = Strategist.Inputs(
            activeTargetCompany: "Anduril (Lattice)",
            topTargetItemID: "lc:pacific-atlantic-water-flow",
            topTargetTitle: "Pacific Atlantic Water Flow",
            topTargetReason: "Anduril #4 · not attempted yet",
            topTargets: [
                .init(itemID: "lc:pacific-atlantic-water-flow", title: "Pacific Atlantic Water Flow", reason: "Anduril #4"),
                .init(itemID: "lc:design-circular-queue", title: "Design Circular Queue", reason: "Anduril #8"),
                .init(itemID: "lc:rotting-oranges", title: "Rotting Oranges", reason: "Anduril #7"),
            ]
        )
        let plan = Strategist.deterministicPlan(inputs)
        let b60 = plan.bucket(for: 60)
        XCTAssertNotNil(b60)
        let itemIDs = b60?.steps.compactMap(\.itemID) ?? []
        XCTAssertEqual(itemIDs, ["lc:pacific-atlantic-water-flow", "lc:design-circular-queue"])
        XCTAssertFalse(b60?.steps.contains { $0.category == "Quant" } ?? true)
    }
}
