import XCTest
@testable import FocusCore

final class WorkContextTests: XCTestCase {
    private let categories = ["Quant", "SWE", "AI", "HW", "LeetCode", "Reading", "Math", "Recruiting", "Admin", "Leisure"]
    private let baseTime = Date(timeIntervalSince1970: 1_796_580_000) // Dec 6, 2026 afternoon

    override func setUp() {
        super.setUp()
        CoachCourse.resetRosterToDefault()
    }

    /// Replays today's exact real-world workflow (12/06):
    /// 1. Planning/review chat in Claude/Gemini (labeled Admin!) establishes Priority #1: CPSC 3231 PSet 8 (Shell).
    /// 2. Setting up `README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]` in VS Code (even if 3B guesses Admin)
    ///    resolves to `SWE` (`CPSC 3231`).
    /// 3. Watching `(805) The Weird Way Linux Creates Processes - YouTube` 45 minutes later (even after a lock/break
    ///    and even if 3B guesses `Leisure`) rescues to `SWE` (`CPSC 3231`).
    /// 4. Watching `(805) Travellers Caught With 8 Lbs Of Cocaine In The Mountains - YouTube` stays `Leisure`.
    /// 5. Checking Airbnb / Laguna Beach / GPA policy stays `Admin`.
    func testPlanningToPSetSetupToLinuxProcessesVideoFlow() {
        var graph = WorkContext.Graph()

        // Step 1: Finals catch-up & priority audit in Claude (classified as Admin!)
        let planned = graph.ingest(
            WorkContext.Signal(
                app: "Claude",
                title: "Class catch-up and study plan",
                text: "First priority is CPSC 3231: PSet 8 (08_PSet_Shell mini-shell using fork, exec, wait) has a 7-day late cliff. Then MATH 244 discrete math final.",
                summary: "End-of-term study plan prioritizing CPSC 3231 PSet 8 and MATH 244",
                topic: "End-of-term study plan prioritizing CPSC 3231 PSet 8",
                course: nil,
                category: "Admin",
                concepts: ["fork", "exec", "wait", "mini-shell"],
                activity: "admin",
                at: baseTime,
                source: .episode
            ),
            allowedCategories: categories
        )
        XCTAssertFalse(planned.isEmpty, "Planning chat should seed planned work threads even when labeled Admin")
        let top = graph.rankedActiveThreads(at: baseTime).first
        XCTAssertEqual(top?.category, "SWE")
        XCTAssertEqual(top?.course, "CPSC 3231")
        XCTAssertEqual(top?.state, .planned)
        XCTAssertEqual(top?.priority, 1)

        // Step 2: Opening `README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]` in VS Code 20 min later
        let t2 = baseTime.addingTimeInterval(20 * 60)
        let editorMatch = graph.match(
            app: "Code",
            title: "README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]",
            text: "This PSET consists of part0 (Process API: fork, wait, exec), optional part1, and part2 (mini-shell). Avoid fork bombs using ulimit -u.",
            proposedCategory: "Admin",
            proposedUncertain: false,
            proposedSource: .model,
            allowedCategories: categories,
            at: t2
        )
        XCTAssertEqual(editorMatch?.category, "SWE")
        XCTAssertEqual(editorMatch?.course, "CPSC 3231")
        XCTAssertEqual(editorMatch?.rescuedLifeLabel, true)

        // Active work promotes the planned thread to `.active` and captures artifacts
        graph.ingest(
            WorkContext.Signal(
                app: "Code",
                title: "README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]",
                text: "Mini-shell part0 Process API fork() exec() wait() ulimit -u",
                summary: "PSET 08 Shell implementation logistics",
                topic: "CPSC 3231 Shell PSET: fork() and fork bomb warnings",
                course: "CPSC 3231",
                category: "SWE",
                concepts: ["fork", "exec", "wait", "process", "pid"],
                activity: "reading",
                at: t2,
                source: .episode
            ),
            allowedCategories: categories
        )
        let activeTop = graph.rankedActiveThreads(at: t2).first
        XCTAssertEqual(activeTop?.state, .active)
        XCTAssertTrue(activeTop?.artifacts.contains("08_pset_shell") == true)
        XCTAssertTrue(activeTop?.artifacts.contains("node.zoo.cs.yale.edu") == true)

        // Step 3: 55 minutes later (survives a 37-minute lock!), watching Linux Processes video on YouTube
        let t3 = t2.addingTimeInterval(55 * 60)
        let videoMatch = graph.match(
            app: "Google Chrome",
            title: "(805) The Weird Way Linux Creates Processes - YouTube",
            url: "https://www.youtube.com/watch?v=abc123",
            text: "Core Dumped\nParent process P1 spawns child process P2 using fork(). Each process has its own PID and memory address space. pstree output.",
            proposedCategory: "Leisure",
            proposedUncertain: false,
            proposedSource: .model,
            allowedCategories: categories,
            at: t3
        )
        XCTAssertEqual(videoMatch?.category, "SWE")
        XCTAssertEqual(videoMatch?.course, "CPSC 3231")
        XCTAssertEqual(videoMatch?.rescuedLifeLabel, true)

        // Step 4: Entertainment YouTube video MUST stay Leisure (no rescue)
        let bodycamMatch = graph.match(
            app: "Google Chrome",
            title: "(805) Travellers Caught With 8 Lbs Of Cocaine In The Mountains - YouTube",
            url: "https://www.youtube.com/watch?v=xyz789",
            text: "Police bodycam highway traffic stop in the mountains.",
            proposedCategory: "Leisure",
            proposedUncertain: false,
            proposedSource: .model,
            allowedCategories: categories,
            at: t3
        )
        XCTAssertNil(bodycamMatch)

        // Step 5: Genuine Admin (Airbnb, GPA/Cr/D/F chat, Focus app dev) MUST stay Admin
        let airbnbMatch = graph.match(
            app: "Google Chrome",
            title: "Laguna Beach Sublets, Short Term Airbnb",
            url: "https://www.airbnb.com/s/Laguna-Beach--CA/homes",
            text: "Monthly stay May 25 - Aug 13, 2027. Request to book.",
            proposedCategory: "Admin",
            proposedUncertain: false,
            proposedSource: .model,
            allowedCategories: categories,
            at: t3
        )
        XCTAssertNil(airbnbMatch)

        let gpaMatch = graph.match(
            app: "Gemini",
            title: "",
            text: "Yale Cr/D/F credit/d/fail cumulative GPA conversion and grade strategy for CPSC 3231.",
            proposedCategory: "Admin",
            proposedUncertain: false,
            proposedSource: .model,
            allowedCategories: categories,
            at: t3
        )
        XCTAssertNil(gpaMatch)

        let focusDevMatch = graph.match(
            app: "Antigravity",
            title: "Social Focus App Concept",
            text: "FocusCore ScreenWatcher.swift deploy.sh fix 08_PSet_Shell tracking",
            proposedCategory: "Admin",
            proposedUncertain: false,
            proposedSource: .model,
            allowedCategories: categories,
            at: t3
        )
        XCTAssertNil(focusDevMatch)
    }

    func testPersistenceRoundTripAndPromptSummary() throws {
        var graph = WorkContext.Graph()
        graph.ingestCommitment(action: "Finish CPSC 3231 PSet 8 part0 fork and exec", category: "SWE", allowedCategories: categories, at: baseTime)

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(graph.state)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(WorkContext.State.self, from: data)
        let restored = WorkContext.Graph(state: decoded)

        XCTAssertEqual(restored.rankedActiveThreads(at: baseTime).count, 1)
        let summary = restored.promptSummary(at: baseTime)
        XCTAssertTrue(summary.contains("SWE | CPSC 3231"))
        XCTAssertTrue(summary.contains("PSet 8"))
    }

    func testGenericNonStudentWorkstreamWorksWithoutCourses() {
        CoachCourse.setRoster([], allowEmpty: true)
        defer { CoachCourse.resetRosterToDefault() }

        let genericCategories = ["Coding", "Writing", "Research", "Admin", "Leisure"]
        var graph = WorkContext.Graph()
        graph.ingest(
            WorkContext.Signal(
                app: "Code",
                title: "server.ts — billing-engine",
                url: "https://github.com/acme/billing-engine",
                text: "Stripe webhook idempotency retry ledger transaction",
                summary: "Implementing webhook idempotency in billing-engine",
                topic: "billing-engine webhook idempotency",
                course: nil,
                category: "Coding",
                concepts: ["webhook", "idempotency", "ledger"],
                activity: "coding",
                at: baseTime,
                source: .liveScreen
            ),
            allowedCategories: genericCategories
        )

        // Later, an uncertain Terminal window or docs page referencing billing-engine matches automatically
        let terminalMatch = graph.match(
            app: "Terminal",
            title: "billing-engine — zsh",
            text: "pytest webhook idempotency ledger",
            proposedCategory: nil,
            proposedUncertain: true,
            allowedCategories: genericCategories,
            at: baseTime.addingTimeInterval(3600)
        )
        XCTAssertEqual(terminalMatch?.category, "Coding")
        XCTAssertEqual(terminalMatch?.rescuedLifeLabel, false)
    }

    func testPinCompleteAndDecayLifecycle() {
        var graph = WorkContext.Graph()
        graph.ingestCommitment(action: "Prepare MATH 244 discrete math proofs", category: "Math", allowedCategories: categories, at: baseTime)
        let id = try! XCTUnwrap(graph.rankedActiveThreads(at: baseTime).first?.id)

        graph.setPinned(id, pinned: true, at: baseTime)
        XCTAssertTrue(graph.rankedActiveThreads(at: baseTime.addingTimeInterval(5 * 86400)).contains { $0.id == id })

        graph.setState(id, state: .completed, at: baseTime.addingTimeInterval(3600))
        XCTAssertTrue(graph.rankedActiveThreads(at: baseTime.addingTimeInterval(3600)).isEmpty)
    }

    func testPersonalMediaAppsAndGenericLiveScreenGuessesNeverPoisonWorkContext() {
        var graph = WorkContext.Graph()
        graph.ingestCommitment(action: "Finish CPSC 3231 PSet 8 comparison harness", category: "SWE", allowedCategories: categories, at: baseTime)

        // Photos hallucinated as SWE must never be ingested into working-context.json
        let photosAdded = graph.ingest(
            WorkContext.Signal(
                app: "Photos",
                title: "Search",
                text: "Search\nResults for: november 2023\nLibrary\nCollections\nAlbums\nComparison",
                summary: "Search for November 2023 photos in the Photos app.",
                topic: "Search for November 2023 photos in the Photos app.",
                course: nil,
                category: "SWE",
                concepts: [],
                activity: nil,
                at: baseTime.addingTimeInterval(60),
                source: .liveScreen
            ),
            allowedCategories: categories
        )
        XCTAssertTrue(photosAdded.isEmpty)

        // Generic unanchored liveScreen view titles ("Search") must not mint durable threads either
        let genericAdded = graph.ingest(
            WorkContext.Signal(
                app: "SomeUnknownViewer",
                title: "Search",
                text: "random search results november 2023",
                summary: "Searching items",
                topic: "Searching items",
                course: nil,
                category: "SWE",
                concepts: [],
                activity: nil,
                at: baseTime.addingTimeInterval(90),
                source: .liveScreen
            ),
            allowedCategories: categories
        )
        XCTAssertTrue(genericAdded.isEmpty)

        // Photos must never match or be rescued into an active SWE workstream
        let match = graph.match(
            app: "Photos",
            title: "Search",
            text: "CPSC 3231 PSet 8 comparison harness albums",
            proposedCategory: nil,
            proposedUncertain: true,
            allowedCategories: categories,
            at: baseTime.addingTimeInterval(120)
        )
        XCTAssertNil(match)
    }

    func testPlanningChatTitleDoesNotPolluteCourseThreadsAndCareerPagesStayOut() {
        var graph = WorkContext.Graph()
        graph.ingest(
            WorkContext.Signal(
                app: "Claude",
                title: "Class catch-up and study plan",
                text: "First priority is MATH 244: discrete math final, protect your GPA floor. Then CPSC 3231 PSet 8.",
                summary: "Chat discussing implications of Anduril, OpenAI research, quant internships for course priorities",
                topic: "End-of-term study plan weighing Anduril internships",
                course: nil,
                category: "Admin",
                concepts: [],
                activity: "admin",
                at: baseTime,
                source: .episode
            ),
            allowedCategories: categories
        )
        let math = graph.rankedActiveThreads(at: baseTime).first { $0.course == "MATH 244" }
        XCTAssertNotNil(math)
        XCTAssertFalse(math?.keywords.contains("anduril") ?? true)
        XCTAssertFalse(math?.keywords.contains("internships") ?? true)

        var polluted = graph
        if var t = math {
            t.keywords += ["anduril", "quant", "offer"]
            polluted.upsert(t, at: baseTime)
        }
        let match = polluted.match(
            app: "Claude",
            title: "Anduril full-time offer negotiation",
            text: "Comparing Anduril's levels against quant offers. Total comp and salary bands for new grad.",
            proposedCategory: nil,
            proposedUncertain: true,
            allowedCategories: categories,
            at: baseTime.addingTimeInterval(600)
        )
        XCTAssertNotEqual(match?.category, "Math")
    }
}
