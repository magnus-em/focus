import XCTest
@testable import FocusCore

final class ClassAutopilotPolicyTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_796_302_800) // 2026-12-03 08:00 EST

    private func at(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        base.addingTimeInterval(TimeInterval((hour - 8) * 3600 + minute * 60 + second))
    }

    private func lecture(_ title: String, _ sh: Int, _ sm: Int, _ eh: Int, _ em: Int) -> ClassAutopilotPolicy.ClassWindow {
        let s = at(sh, sm)
        return .init(key: "\(title)@\(Int(s.timeIntervalSince1970))", title: title, start: s, end: at(eh, em))
    }

    func testReplayDec3WaitsAt22035ThenAutoExitsToRecruitingAt223() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let prob = lecture("Probabilistic Programming", 16, 0, 17, 15)

        // 2:20:35 PM (35s after Discrete Math ended): post-class run is not ready yet;
        // autopilot must WAIT instead of immediately popping a manual exit card.
        let at22035 = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 20, 35),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete, prob],
            postClassRun: nil
        ))
        XCTAssertEqual(at22035, .waitForPostClassEvidence(ended: discrete))

        // 2:23:31 PM: 2+ min of Recruiting observed since 2:21:30 -> auto-exit backdated to 2:20 PM.
        let run = ClassAutopilotPolicy.ScreenEvidence(category: "Recruiting", start: at(14, 21, 30))
        let at223 = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 23, 31),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete, prob],
            postClassRun: run
        ))
        XCTAssertEqual(
            at223,
            .autoExitClassToCategory(ended: discrete, evidence: run, classEnd: at(14, 20), switchAt: at(14, 20), gapSplit: false)
        )
    }

    func testPostClassLifeCategoryAutoExitsToo() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let leisure = ClassAutopilotPolicy.ScreenEvidence(category: "Leisure", start: at(14, 21, 0))
        let decision = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 23, 30),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            postClassRun: leisure
        ))
        XCTAssertEqual(
            decision,
            .autoExitClassToCategory(ended: discrete, evidence: leisure, classEnd: at(14, 20), switchAt: at(14, 20), gapSplit: false)
        )
    }

    func testFragmentedPostClassFallsBackToDominantAfterGrace() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let dom = ClassAutopilotPolicy.ScreenEvidence(category: "Recruiting", start: at(14, 21, 0))
        let decision = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 25, 10),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            postClassRun: nil,
            postClassDominant: dom
        ))
        XCTAssertEqual(
            decision,
            .autoExitClassToCategory(ended: discrete, evidence: dom, classEnd: at(14, 20), switchAt: at(14, 20), gapSplit: false)
        )
    }

    func testLongGapAfterClassEndSplitsInsteadOfBackdatingWorkIntoGap() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let run = ClassAutopilotPolicy.ScreenEvidence(category: "Recruiting", start: at(14, 50, 0))
        let decision = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 52, 30),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            postClassRun: run
        ))
        XCTAssertEqual(
            decision,
            .autoExitClassToCategory(ended: discrete, evidence: run, classEnd: at(14, 20), switchAt: at(14, 50), gapSplit: true)
        )
    }

    func testAwayOrSleepingAfterClassEndStopsClassAtCalendarEnd() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let decision = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 21, 0),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            isAwayOrSleeping: true
        ))
        XCTAssertEqual(decision, .autoStopEndedClass(ended: discrete, stopAt: at(14, 20)))
    }

    func testTwoSeparateClassesNeverMergeAcrossGap() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let prob = lecture("Probabilistic Programming", 16, 0, 17, 15)

        // Mac slept from 2:15 PM until 4:05 PM while Class (started 1:05 PM) kept running.
        let decision = ClassAutopilotPolicy.evaluate(.init(
            now: at(16, 5),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete, prob],
            isAwayOrSleeping: true
        ))
        XCTAssertEqual(decision, .splitEndedClassForNext(ended: discrete, next: prob, enterNext: true))
    }

    func testBackToBackClassesStayContiguous() {
        let first = lecture("Discrete Math", 13, 5, 14, 20)
        let second = lecture("Section", 14, 30, 15, 20) // 10 min gap < 15 min
        let owned = ClassAutopilotPolicy.ownedClass(blockStart: at(13, 5), in: [first, second])
        XCTAssertEqual(owned?.end, at(15, 20))
        XCTAssertEqual(owned?.key, second.key)

        let midSecond = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 45),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [first, second]
        ))
        XCTAssertEqual(midSecond, .stayInClass(reason: "In Section"))
    }

    func testManualOverridesAreRespected() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        // 1. User manually started Class outside calendar hours (3:00 PM).
        let manualBlock = ClassAutopilotPolicy.evaluate(.init(
            now: at(15, 15),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(15, 0),
            classes: [discrete],
            manualOverrideKeys: [ClassAutopilotPolicy.blockOverrideKey(at(15, 0))]
        ))
        XCTAssertEqual(manualBlock, .stayInClass(reason: "You chose Class"))

        // 2. User clicked Undo on post-class exit (ended override).
        let undidExit = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 30),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            manualOverrideKeys: [ClassAutopilotPolicy.endedOverrideKey(discrete.key)],
            postClassRun: .init(category: "Recruiting", start: at(14, 22))
        ))
        XCTAssertEqual(undidExit, .stayInClass(reason: "You chose to stay in Class"))

        // 3. User pinned Class during a lecture -> stays Class during lecture, STILL exits after lecture ends.
        let contra = ClassAutopilotPolicy.ScreenEvidence(category: "Recruiting", start: at(13, 15))
        let duringPinned = ClassAutopilotPolicy.evaluate(.init(
            now: at(13, 30),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            manualOverrideKeys: [ClassAutopilotPolicy.lectureOverrideKey(discrete.key)],
            duringClassContradiction: contra
        ))
        XCTAssertEqual(duringPinned, .stayInClass(reason: "In Discrete Math"))

        let afterPinned = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 23),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            manualOverrideKeys: [ClassAutopilotPolicy.lectureOverrideKey(discrete.key)],
            postClassRun: .init(category: "Recruiting", start: at(14, 21))
        ))
        XCTAssertEqual(
            afterPinned,
            .autoExitClassToCategory(
                ended: discrete,
                evidence: .init(category: "Recruiting", start: at(14, 21)),
                classEnd: at(14, 20),
                switchAt: at(14, 20),
                gapSplit: false
            )
        )
    }

    func testManualPromptModeNeverTrapsInClassAfterDismissal() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        // Before asking (and after 2m delay): prompt once.
        let prompt = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 22, 30),
            autoAlways: false,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete]
        ))
        XCTAssertEqual(prompt, .promptClassExit(ended: discrete))

        // After user closed the card without clicking "Still in Class": fall through to screen AI.
        let afterClose = ClassAutopilotPolicy.evaluate(.init(
            now: at(14, 25),
            autoAlways: false,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete],
            exitAskedKeys: [discrete.key]
        ))
        XCTAssertEqual(afterClose, .fallThroughToScreenAI)
    }

    func testSustainedNonLectureWorkOverridesAutoEnteredClassButCourseworkStaysInClass() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let prob = lecture("Probabilistic Programming", 16, 0, 17, 15)

        // Recruiting during Discrete Math for 10+ min -> overrides Class.
        let recruiting = ClassAutopilotPolicy.ScreenEvidence(category: "Recruiting", start: at(13, 15))
        let overrideDecision = ClassAutopilotPolicy.evaluate(.init(
            now: at(13, 26),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(13, 5),
            classes: [discrete, prob],
            duringClassContradiction: recruiting
        ))
        XCTAssertEqual(overrideDecision, .autoOverrideActiveClass(lecture: discrete, evidence: recruiting))

        // Coursework (Math / HW / AI) during Probabilistic Programming -> NOT a contradiction -> stays Class.
        let quiz = ClassAutopilotPolicy.ScreenEvidence(category: "Math", start: at(16, 10))
        let staysInProb = ClassAutopilotPolicy.evaluate(.init(
            now: at(16, 25),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(16, 0),
            classes: [discrete, prob],
            duringClassContradiction: quiz
        ))
        XCTAssertEqual(staysInProb, .stayInClass(reason: "In Probabilistic Programming"))
    }

    func testActivePreClassRecruitingIsNotHijackedByCalendarClass() {
        let discrete = lecture("Discrete Math", 13, 5, 14, 20)
        let skipped = ClassAutopilotPolicy.evaluate(.init(
            now: at(13, 8),
            autoAlways: true,
            runningLabel: "Recruiting",
            blockStart: at(12, 40),
            classes: [discrete],
            activeNonLecturePreClass: true
        ))
        XCTAssertEqual(skipped, .fallThroughToScreenAI)

        // Stale pre-class LeetCode with NO active screen confirmation still enters Class.
        let stale = ClassAutopilotPolicy.evaluate(.init(
            now: at(13, 16),
            autoAlways: true,
            runningLabel: "LeetCode",
            blockStart: at(11, 21),
            classes: [discrete],
            activeNonLecturePreClass: false
        ))
        XCTAssertEqual(stale, .autoEnterClass(lecture: discrete))
    }

    func testStaleClassWithNoCalendarEventFallsThroughToScreenAI() {
        let decision = ClassAutopilotPolicy.evaluate(.init(
            now: at(15, 0),
            autoAlways: true,
            runningLabel: "Class",
            blockStart: at(10, 0),
            classes: []
        ))
        XCTAssertEqual(decision, .fallThroughToScreenAI)
    }
}
