import XCTest
@testable import FocusCore

final class ScreenAutoSwitchTests: XCTestCase {
    func testConvertRunningToOpenEndedPreservesElapsedAndFlipsToCountUp() {
        var core = LiveTimerCore(deviceID: "mac")
        let t0 = Date(timeIntervalSince1970: 1_796_590_000)
        _ = core.switchTo("SWE", at: t0, workSeconds: 3600, now: t0)
        XCTAssertFalse(FocusCategories.isOpenEnded(total: core.block!.totalTime))

        let t1 = t0.addingTimeInterval(690) // 11:30 elapsed
        let fx = core.convertRunningToOpenEnded(now: t1)
        XCTAssertFalse(fx.isEmpty)
        let block = try! XCTUnwrap(core.block)
        XCTAssertTrue(FocusCategories.isOpenEnded(total: block.totalTime))
        XCTAssertEqual(FocusCategories.countdown(total: block.totalTime), 0, accuracy: 0.001)
        XCTAssertEqual(block.elapsed(at: t1), 690, accuracy: 0.001)
        XCTAssertEqual(
            FocusCategories.timeString(total: block.totalTime, remaining: block.remaining(at: t1)),
            "11:30"
        )
        let t2 = t1.addingTimeInterval(15)
        XCTAssertEqual(
            FocusCategories.timeString(total: block.totalTime, remaining: block.remaining(at: t2)),
            "11:45"
        )
    }

    func testConvertRunningToOpenEndedIgnoresAlreadyOpenEndedAndBreaks() {
        var core = LiveTimerCore(deviceID: "mac")
        let t0 = Date(timeIntervalSince1970: 1_796_590_000)
        _ = core.switchTo("SWE", at: t0, workSeconds: FocusCategories.openEndedSeconds, now: t0)
        XCTAssertTrue(core.convertRunningToOpenEnded(now: t0.addingTimeInterval(10)).isEmpty)

        _ = core.startBreak(minutes: 10, label: "SWE", at: t0.addingTimeInterval(20), now: t0.addingTimeInterval(20))
        XCTAssertTrue(core.convertRunningToOpenEnded(now: t0.addingTimeInterval(30)).isEmpty)
    }

    func testActiveEngagementForHandsFreeLectureVideoAndReading() {
        // Hands-on <90s is always active
        XCTAssertTrue(ScreenAutoSwitchPolicy.isActivelyEngaged(
            idleSeconds: 45, app: "Finder", title: "Desktop", url: nil,
            visualFrameChanged: false, systemAudioPlaying: false
        ))

        // Hands-free watching a YouTube CS lecture for 5 minutes with audio / frame changes
        XCTAssertTrue(ScreenAutoSwitchPolicy.isActivelyEngaged(
            idleSeconds: 300, app: "Google Chrome",
            title: "(805) The Weird Way Linux Creates Processes - YouTube",
            url: "https://www.youtube.com/watch?v=SwIPOf2YAgI",
            visualFrameChanged: true, systemAudioPlaying: true
        ))

        // Chrome audible icon alone proves active video playback
        XCTAssertTrue(ScreenAutoSwitchPolicy.isActivelyEngaged(
            idleSeconds: 420, app: "Google Chrome",
            title: "(805) The Weird Way Linux Creates Processes - YouTube 🔊",
            url: nil, visualFrameChanged: false, systemAudioPlaying: false
        ))

        // Static PDF reading is active up to 3 minutes, not at 5 minutes
        XCTAssertTrue(ScreenAutoSwitchPolicy.isActivelyEngaged(
            idleSeconds: 150, app: "Preview", title: "paper_von_oswald.pdf", url: nil,
            visualFrameChanged: false, systemAudioPlaying: false
        ))
        XCTAssertFalse(ScreenAutoSwitchPolicy.isActivelyEngaged(
            idleSeconds: 240, app: "Preview", title: "paper_von_oswald.pdf", url: nil,
            visualFrameChanged: false, systemAudioPlaying: false
        ))

        // Background music over a static non-media window must NOT fake video watching
        XCTAssertFalse(ScreenAutoSwitchPolicy.isActivelyEngaged(
            idleSeconds: 300, app: "Terminal", title: "zsh", url: nil,
            visualFrameChanged: false, systemAudioPlaying: true
        ))
        XCTAssertFalse(ScreenAutoSwitchPolicy.shouldDeferIdleAway(
            idleSeconds: 700, app: "Terminal", title: "zsh", url: nil,
            systemAudioPlaying: true, recentVisualFrameChanged: false
        ))

        // Playing YouTube video defers idle away past 10m up to 45m cap
        XCTAssertTrue(ScreenAutoSwitchPolicy.shouldDeferIdleAway(
            idleSeconds: 900, app: "Google Chrome",
            title: "(805) The Weird Way Linux Creates Processes - YouTube",
            url: "https://www.youtube.com/watch?v=SwIPOf2YAgI",
            systemAudioPlaying: true, recentVisualFrameChanged: true
        ))
        XCTAssertFalse(ScreenAutoSwitchPolicy.shouldDeferIdleAway(
            idleSeconds: 50 * 60, app: "Google Chrome",
            title: "(805) The Weird Way Linux Creates Processes - YouTube",
            url: "https://www.youtube.com/watch?v=SwIPOf2YAgI",
            systemAudioPlaying: true, recentVisualFrameChanged: true
        ))
    }

    func testAsymmetricAutoSwitchThresholds() {
        // Entering focus (Leisure -> SWE) is fast: 45s / 3 hits
        let enterFocus = ScreenAutoSwitchPolicy.runRequirement(
            running: "Leisure", candidate: "SWE",
            allProjectAdmin: false, allHardRule: false, allLearned: false, allHighConfidence: false,
            screenEverySwitch: false, screenAutoAll: true, suggestMinutes: 2
        )
        XCTAssertEqual(enterFocus, .init(seconds: 45, minHits: 3))

        // Leaving focus for life (SWE -> Leisure) stays patient: 180s / 4 hits
        let leaveFocus = ScreenAutoSwitchPolicy.runRequirement(
            running: "SWE", candidate: "Leisure",
            allProjectAdmin: false, allHardRule: false, allLearned: true, allHighConfidence: true,
            screenEverySwitch: false, screenAutoAll: true, suggestMinutes: 2
        )
        XCTAssertEqual(leaveFocus, .init(seconds: 180, minHits: 4))

        // Even a deterministic life-category hard rule waits 180s before breaking focus (only Focus-project Admin is 45s)
        let leaveFocusHardRule = ScreenAutoSwitchPolicy.runRequirement(
            running: "SWE", candidate: "Leisure",
            allProjectAdmin: false, allHardRule: true, allLearned: true, allHighConfidence: true,
            screenEverySwitch: false, screenAutoAll: true, suggestMinutes: 2
        )
        XCTAssertEqual(leaveFocusHardRule, .init(seconds: 180, minHits: 4))

        // Focus-project Admin rule overrides even during focus: 45s / 3 hits
        let projectAdmin = ScreenAutoSwitchPolicy.runRequirement(
            running: "SWE", candidate: "Admin",
            allProjectAdmin: true, allHardRule: false, allLearned: false, allHighConfidence: true,
            screenEverySwitch: false, screenAutoAll: true, suggestMinutes: 2
        )
        XCTAssertEqual(projectAdmin, .init(seconds: 45, minHits: 3))

        // Working Context focus->focus switch is fast: 45s / 3 hits
        let contextSwitch = ScreenAutoSwitchPolicy.runRequirement(
            running: "Math", candidate: "SWE",
            allProjectAdmin: false, allHardRule: false, allLearned: false, allHighConfidence: true,
            screenEverySwitch: false, screenAutoAll: true, suggestMinutes: 2
        )
        XCTAssertEqual(contextSwitch, .init(seconds: 45, minHits: 3))

        // Raw unverified model focus->focus switch stays conservative (120s / 4 hits)
        let rawFocusFlip = ScreenAutoSwitchPolicy.runRequirement(
            running: "Math", candidate: "SWE",
            allProjectAdmin: false, allHardRule: false, allLearned: false, allHighConfidence: false,
            screenEverySwitch: false, screenAutoAll: true, suggestMinutes: 2
        )
        XCTAssertEqual(rawFocusFlip, .init(seconds: 120, minHits: 4))

        // Starting from idle with automatic tracking on kicks in fast (45s / 3 hits), even on Admin
        let idleAdminStart = ScreenAutoSwitchPolicy.runRequirement(
            running: nil, candidate: "Admin",
            allProjectAdmin: false, allHardRule: false, allLearned: false, allHighConfidence: false,
            screenEverySwitch: false, screenAutoAll: true, suggestMinutes: 2
        )
        XCTAssertEqual(idleAdminStart, .init(seconds: 45, minHits: 3))
    }

    func testManualNudgeCoordinatesWithAutopilotWithoutFightingOrFreezing() {
        let t0 = Date(timeIntervalSince1970: 1_796_590_000)
        let nudge = ScreenAutoSwitchPolicy.ManualNudgeState(
            category: "SWE",
            at: t0,
            anchorKeys: ["com.google.Chrome|linux processes - youtube"]
        )

        // Same anchor window: never fights the user, even if misread as Leisure
        let sameWindow = ScreenAutoSwitchPolicy.manualNudgeDecision(
            nudge: nudge, running: "SWE", candidate: "Leisure",
            runKeys: ["com.google.Chrome|linux processes - youtube"],
            isProjectAdmin: false, now: t0.addingTimeInterval(300)
        )
        XCTAssertNotEqual(sameWindow, .allow)

        // Within 90s settle grace: don't immediately revert to Leisure while user transitions tabs
        let settling = ScreenAutoSwitchPolicy.manualNudgeDecision(
            nudge: nudge, running: "SWE", candidate: "Leisure",
            runKeys: ["com.google.Chrome|surfing - youtube"],
            isProjectAdmin: false, now: t0.addingTimeInterval(40)
        )
        XCTAssertNotEqual(settling, .allow)

        // After settling, genuinely different windows resume autopilot cleanly
        let movedOn = ScreenAutoSwitchPolicy.manualNudgeDecision(
            nudge: nudge, running: "SWE", candidate: "Leisure",
            runKeys: ["com.google.Chrome|surfing - youtube"],
            isProjectAdmin: false, now: t0.addingTimeInterval(240)
        )
        XCTAssertEqual(movedOn, .allow)

        // Moving to a different focus workstream immediately resumes autopilot
        let newFocus = ScreenAutoSwitchPolicy.manualNudgeDecision(
            nudge: nudge, running: "SWE", candidate: "AI",
            runKeys: ["com.google.Chrome|overleaf transformer paper"],
            isProjectAdmin: false, now: t0.addingTimeInterval(60)
        )
        XCTAssertEqual(newFocus, .allow)
    }

    func testManualSwitchTeachingNeverPoisonsUnrelatedEntertainmentTabs() {
        // Screen already agreed it's SWE -> safe to reinforce/teach
        XCTAssertTrue(ScreenAutoSwitchPolicy.shouldTeachManualSwitch(
            pickedCategory: "SWE",
            lastApp: "Google Chrome",
            lastTitle: "(805) The Weird Way Linux Creates Processes - YouTube",
            lastCategory: "SWE",
            lastUncertain: false,
            lastSource: "context",
            isGenericTitle: false
        ))

        // Screen was a surfing YouTube video labeled Leisure ("about to switch to SWE") -> DO NOT poison
        XCTAssertFalse(ScreenAutoSwitchPolicy.shouldTeachManualSwitch(
            pickedCategory: "SWE",
            lastApp: "Google Chrome",
            lastTitle: "JAWS EDDIE AIKAU SWELL - YouTube",
            lastCategory: "Leisure",
            lastUncertain: false,
            lastSource: "model",
            isGenericTitle: false
        ))

        // VS Code PSet workspace misread as weak model Admin -> safe to teach as SWE
        XCTAssertTrue(ScreenAutoSwitchPolicy.shouldTeachManualSwitch(
            pickedCategory: "SWE",
            lastApp: "Code",
            lastTitle: "README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]",
            lastCategory: "Admin",
            lastUncertain: false,
            lastSource: "model",
            isGenericTitle: false
        ))
    }
}
