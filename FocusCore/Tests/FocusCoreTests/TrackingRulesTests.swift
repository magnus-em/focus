import XCTest
@testable import FocusCore

final class TrackingRulesTests: XCTestCase {
    override func tearDown() {
        TrackingRulesRegistry.reset()
        WorkspaceTaxonomy.resetToLegacyDefault()
        CoachCourse.setRoster(CoachCourse.defaultRoster, allowEmpty: false)
        super.tearDown()
    }

    func testRulePriorityUserBeatsRemoteAndDomainBeatsApp() {
        WorkspaceTaxonomy.apply(WorkspaceProfile.simpleFocus())

        let remoteApp = TrackingRule(matchKind: .app, pattern: "Google Chrome", action: .distraction(label: "Browser"), source: .remote)
        let remoteDomain = TrackingRule(matchKind: .domain, pattern: "arxiv.org", action: .focus(category: "Focus"), source: .remote)
        let userDomain = TrackingRule(matchKind: .domain, pattern: "arxiv.org", action: .distraction(label: "Reading Break"), source: .user)

        let ruleSet = TrackingRuleSet(userRules: [userDomain], remoteRules: [remoteDomain, remoteApp])
        let hit = ruleSet.match(
            app: "Google Chrome", bundle: "com.google.Chrome",
            title: "2501.01234 - arXiv", url: "https://arxiv.org/abs/2501.01234"
        )
        XCTAssertEqual(hit?.rule.id, userDomain.id)
        XCTAssertEqual(hit?.resolvedCategory, "Leisure")
        XCTAssertEqual(hit?.sourceTag, "user-rule")

        let remoteOnly = TrackingRuleSet(userRules: [], remoteRules: [remoteDomain, remoteApp])
        let hit2 = remoteOnly.match(
            app: "Google Chrome", bundle: "com.google.Chrome",
            title: "2501.01234 - arXiv", url: "https://arxiv.org/abs/2501.01234"
        )
        XCTAssertEqual(hit2?.rule.id, remoteDomain.id)
        XCTAssertEqual(hit2?.resolvedCategory, "Focus")
        XCTAssertEqual(hit2?.sourceTag, "remote-rule")
    }

    func testSuggestRuleNeverWhitelistsWholeYouTubeOrChrome() {
        // Specific work website → domain rule.
        let overleaf = TrackingRuleSet.suggestRule(
            app: "Google Chrome", bundle: "com.google.Chrome",
            title: "Quantum Paper - Overleaf", url: "https://www.overleaf.com/project/123",
            action: .focus(category: "Focus")
        )
        XCTAssertEqual(overleaf?.matchKind, .domain)
        XCTAssertEqual(overleaf?.pattern, "overleaf.com")

        // Educational YouTube video → scoped keyword rule, NOT blanket youtube.com.
        let ytLecture = TrackingRuleSet.suggestRule(
            app: "Google Chrome", bundle: "com.google.Chrome",
            title: "(2) MIT 8.04 Quantum Physics Lecture 5 - YouTube",
            url: "https://www.youtube.com/watch?v=abc123",
            action: .focus(category: "Focus")
        )
        XCTAssertEqual(ytLecture?.matchKind, .keyword)
        XCTAssertEqual(ytLecture?.pattern, "mit 8.04 quantum physics lecture 5")

        // Native Mac app → app rule using bundle ID.
        let mathematica = TrackingRuleSet.suggestRule(
            app: "Mathematica", bundle: "com.wolfram.Mathematica",
            title: "perturbation.nb", url: nil,
            action: .focus(category: "Focus")
        )
        XCTAssertEqual(mathematica?.matchKind, .app)
        XCTAssertEqual(mathematica?.pattern, "com.wolfram.mathematica")
    }

    func testDriftNudgePolicyCopyAndGraceWindows() {
        let cfg = DriftConfig(nudgeAfterSeconds: 10, emailGraceSeconds: 60, nudgeCooldownSeconds: 300, worthProtectingSeconds: 180)
        XCTAssertEqual(DriftNudgePolicy.graceSeconds(for: .news, config: cfg), 10)
        XCTAssertEqual(DriftNudgePolicy.graceSeconds(for: .unrelatedYouTube, config: cfg), 10)
        XCTAssertEqual(DriftNudgePolicy.graceSeconds(for: .email, config: cfg), 60)

        let newsCard = DriftNudgePolicy.buildCard(
            DriftNudgePolicy.Input(
                blockCategory: "Focus",
                distractorName: "News",
                app: "Google Chrome",
                bundle: "com.google.Chrome",
                title: "Breaking News - The New York Times",
                url: "https://www.nytimes.com/2026/12/07/us/politics.html",
                streakMinutes: 12,
                bestStreakMinutes: 28,
                todayDistractorMinutes: 19,
                driftSeconds: 14
            )
        )
        XCTAssertEqual(newsCard.kind, .news)
        XCTAssertTrue(newsCard.subtitle.contains("12m"))
        XCTAssertTrue(newsCard.subtitle.lowercased().contains("news"))
        XCTAssertTrue(newsCard.detail.contains("19m on News today"))
        XCTAssertEqual(newsCard.backTitle, "Back to Focus")
        XCTAssertEqual(newsCard.breakTitle, "Switch to Break")

        let ytCard = DriftNudgePolicy.buildCard(
            DriftNudgePolicy.Input(
                blockCategory: "Coursework",
                distractorName: "YouTube",
                app: "Google Chrome",
                bundle: "com.google.Chrome",
                title: "Top 10 NBA Plays - YouTube",
                url: "https://www.youtube.com/watch?v=xyz",
                streakMinutes: 15,
                bestStreakMinutes: 15,
                todayDistractorMinutes: 24,
                driftSeconds: 12
            )
        )
        XCTAssertEqual(ytCard.kind, .unrelatedYouTube)
        XCTAssertTrue(ytCard.subtitle.contains("unrelated YouTube"))
        XCTAssertTrue(ytCard.detail.contains("24m on YouTube today"))

        let earlyDrift = DriftNudgePolicy.buildCard(
            DriftNudgePolicy.Input(
                blockCategory: "Quantum Mechanics",
                distractorName: "store.steampowered.com",
                app: "Google Chrome",
                bundle: "com.google.Chrome",
                title: "Steam Winter Sale",
                url: "https://store.steampowered.com/",
                streakMinutes: 0,
                bestStreakMinutes: 0,
                todayDistractorMinutes: 0,
                driftSeconds: 22
            )
        )
        XCTAssertEqual(earlyDrift.title, "Distracted by store.steampowered.com?")
        XCTAssertFalse(earlyDrift.subtitle.contains("1m"))
        XCTAssertFalse(earlyDrift.detail.contains("longest stretch"))
        XCTAssertTrue(earlyDrift.detail.contains("Jump back to Quantum Mechanics"))
    }

    func testFocusStreakLiveRespectsEmailGracePeriod() {
        var live = FocusStreak.Live()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let day = "2026-12-07"
        // 5 minutes of study (ticks every 15s < FocusStreak.maxGap)
        for sec in stride(from: 0, through: 300, by: 15) {
            _ = live.tick(t0.addingTimeInterval(Double(sec)), kind: .study, day: day)
        }
        // Drift to Email
        _ = live.tick(t0.addingTimeInterval(301), kind: .distraction("Email"), day: day, nudgeAfter: 60)
        let broke = live.tick(t0.addingTimeInterval(307), kind: .distraction("Email"), day: day, nudgeAfter: 60)
        if case .broke(let name, _) = broke {
            XCTAssertEqual(name, "Email")
        } else {
            XCTFail("Expected .broke for Email after 6s")
        }
        // At 20s and 40s of Email: should NOT nudge yet under 60s email grace.
        XCTAssertNil(live.tick(t0.addingTimeInterval(321), kind: .distraction("Email"), day: day, nudgeAfter: 60))
        XCTAssertNil(live.tick(t0.addingTimeInterval(341), kind: .distraction("Email"), day: day, nudgeAfter: 60))
        // At 62s of Email: should fire nudge.
        let at62s = live.tick(t0.addingTimeInterval(363), kind: .distraction("Email"), day: day, nudgeAfter: 60)
        if case .nudge(let name, _) = at62s {
            XCTAssertEqual(name, "Email")
        } else {
            XCTFail("Expected .nudge for Email after 60s grace")
        }
    }

    func testSimpleFocusProfileAndPromptsHaveZeroLegacyLeakage() {
        let simple = WorkspaceProfile.simpleFocus(userDescription: "Theoretical chemistry PhD at UC Berkeley")
        XCTAssertTrue(simple.isSimpleFocusMode)
        XCTAssertEqual(simple.focusTagNames, ["Focus"])
        XCTAssertFalse(simple.adaptiveCategoriesEnabled)

        WorkspaceTaxonomy.apply(simple)
        CoachCourse.setRoster([], allowEmpty: true)
        XCTAssertTrue(CoachEpisode.system.contains("Simple Focus mode"))
        XCTAssertFalse(CoachEpisode.system.contains("Yale"))
        XCTAssertFalse(CoachEpisode.system.contains("CPSC"))
    }

    func testWorkDigestGroupsAndCleansFocusTopics() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let spans: [WorkDigest.SpanInput] = [
            .init(start: base, end: base.addingTimeInterval(20 * 60), app: "Preview", bundle: "com.apple.Preview",
                  title: "Sakurai_Quantum_Mechanics.pdf", summary: "Quantum mechanics", category: "Focus"),
            .init(start: base.addingTimeInterval(25 * 60), end: base.addingTimeInterval(40 * 60), app: "Preview", bundle: "com.apple.Preview",
                  title: "Sakurai_Quantum_Mechanics.pdf", summary: "Quantum mechanics", category: "Focus"),
            .init(start: base.addingTimeInterval(45 * 60), end: base.addingTimeInterval(65 * 60), app: "Cursor", bundle: "com.todesktop.cursor",
                  title: "hamiltonian.py — pyscf-bench", summary: "Python simulation", category: "Focus"),
            .init(start: base.addingTimeInterval(70 * 60), end: base.addingTimeInterval(85 * 60), app: "Google Chrome", bundle: "com.google.Chrome",
                  title: "Breaking News - The New York Times", summary: "News", category: "Leisure"),
        ]
        let items = WorkDigest.build(from: spans, focusCategories: ["Focus"], minMinutes: 2, limit: 6)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].title, "Sakurai_Quantum_Mechanics.pdf")
        XCTAssertEqual(Int(items[0].minutes.rounded()), 35)
        XCTAssertEqual(items[1].title, "pyscf-bench")
        XCTAssertEqual(Int(items[1].minutes.rounded()), 20)
    }

    func testRemoteConfigPayloadForcesRemoteSource() throws {
        let json = """
        {
          "version": 4,
          "minRecommendedVersion": "2.3.1",
          "driftConfig": {
            "nudgeAfterSeconds": 12,
            "emailGraceSeconds": 75,
            "nudgeCooldownSeconds": 240,
            "worthProtectingSeconds": 180
          },
          "rules": [
            {
              "id": "r1",
              "matchKind": "domain",
              "pattern": "bcourses.berkeley.edu",
              "action": { "focus": { "category": null } },
              "source": "user",
              "createdAt": "2026-12-07T20:00:00Z"
            }
          ]
        }
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let payload = try dec.decode(RemoteConfigPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.version, 4)
        XCTAssertEqual(payload.minRecommendedVersion, "2.3.1")
        XCTAssertEqual(payload.driftConfig.emailGraceSeconds, 75)
        XCTAssertEqual(payload.rules.count, 1)
        XCTAssertEqual(payload.rules[0].source, .remote)
    }

    func testTeachingCompilerDeicticContextAndNegationAndPromptInjection() {
        let profile = WorkspaceProfile.forPreset(.researcher)
        WorkspaceTaxonomy.apply(profile)
        CoachCourse.setRoster([], allowEmpty: true)

        let overleafCtx = TeachingCompiler.ScreenContext(
            app: "Google Chrome",
            bundle: "com.google.Chrome",
            title: "Quantum Paper - Overleaf",
            url: "https://www.overleaf.com/project/abc",
            summary: "LaTeX draft",
            currentCategory: "Admin",
            runningBlock: "Writing"
        )
        let deictic = TeachingCompiler.compileHeuristic(
            instruction: "when I'm doing stuff like this that means I'm doing Writing",
            context: overleafCtx,
            categories: profile.tagNames,
            focusCategories: profile.focusTagNames
        )
        XCTAssertEqual(deictic.targetCategory, "Writing")
        XCTAssertEqual(deictic.relabelCurrentAs, "Writing")
        XCTAssertEqual(deictic.rules.first?.matchKind, .domain)
        XCTAssertEqual(deictic.rules.first?.pattern, "overleaf.com")

        // Negation ("not Leisure") must NOT mis-target Leisure, and must NOT whitelist all of youtube.com.
        let ytTeaching = TeachingCompiler.compileHeuristic(
            instruction: "watching quantum mechanics lectures on youtube.com is Literature, not Leisure",
            context: nil,
            categories: profile.tagNames,
            focusCategories: profile.focusTagNames
        )
        XCTAssertEqual(ytTeaching.targetCategory, "Literature")
        XCTAssertTrue(ytTeaching.rules.isEmpty, "Must not create blanket youtube.com focus rule")

        // Explicit distraction domain compiles cleanly.
        let newsTeaching = TeachingCompiler.compileHeuristic(
            instruction: "nytimes.com is always distraction",
            context: nil,
            categories: profile.tagNames,
            focusCategories: profile.focusTagNames
        )
        XCTAssertEqual(newsTeaching.targetCategory, "Leisure")
        XCTAssertEqual(newsTeaching.rules.first?.pattern, "nytimes.com")
        XCTAssertTrue(newsTeaching.rules.first?.action.isDistraction == true)

        // Active teachings are injected into Grok & local prompt builders.
        let saved = UserTeaching(
            rawText: "Quantum YouTube lectures are Literature",
            promptInstruction: "YouTube lectures on quantum mechanics count as Literature, not Leisure."
        )
        TrackingRulesRegistry.apply(TrackingRuleSet(teachings: [saved]))
        XCTAssertTrue(CoachEpisode.system.contains("quantum mechanics"))
        XCTAssertTrue(SessionContinuity.visionDisambiguationSystem.contains("quantum mechanics"))
        XCTAssertTrue(CoachDay.system.contains("quantum mechanics"))
    }
}
