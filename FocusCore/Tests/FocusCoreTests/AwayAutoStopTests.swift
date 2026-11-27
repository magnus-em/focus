import XCTest
@testable import FocusCore

final class AwayAutoStopTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_795_651_877) // 2026-11-25 17:11:17 -0700
    private let lifeTags = Set(FocusCategories.defaultLifeTags)

    private func min(_ m: Double) -> Date { base.addingTimeInterval(m * 60) }

    func testScreenOffStopsFocusBlockAfterFiveMinutes() {
        for reason: AwayReason in [.display, .lock, .sleep, .pmset] {
            let decision = AwayAutoStop.evaluate(.init(
                isFocusRunning: true,
                blockStart: base,
                label: FocusCategories.leetCode,
                awayStart: min(22),
                awayReason: reason,
                now: min(27),
                lifeTags: lifeTags
            ))
            XCTAssertNotNil(decision, "Expected \(reason) at 5m to stop LeetCode")
            XCTAssertEqual(decision?.stopAt, min(22))
            XCTAssertEqual(decision?.reason, reason)
        }
    }

    func testShortScreenOffUnderFiveMinutesDoesNotStop() {
        let decision = AwayAutoStop.evaluate(.init(
            isFocusRunning: true,
            blockStart: base,
            label: FocusCategories.leetCode,
            awayStart: min(22),
            awayReason: .lock,
            now: min(22).addingTimeInterval(4 * 60 + 59),
            lifeTags: lifeTags
        ))
        XCTAssertNil(decision)
    }

    func testLifeCategoriesNeverAutoStop() {
        for cat in ["Leisure", "Sleep", "Meals", "Class", "Exercise", "Admin", "Social"] {
            let decision = AwayAutoStop.evaluate(.init(
                isFocusRunning: true,
                blockStart: base,
                label: cat,
                awayStart: min(10),
                awayReason: .sleep,
                now: min(120),
                lifeTags: lifeTags
            ))
            XCTAssertNil(decision, "Life category \(cat) must never auto-stop")
        }
    }

    func testLitScreenIdleWaitsThirtyMinutes() {
        let at20 = AwayAutoStop.evaluate(.init(
            isFocusRunning: true,
            blockStart: base,
            label: "Math",
            awayStart: min(10),
            awayReason: .idle,
            now: min(30),
            lifeTags: lifeTags
        ))
        XCTAssertNil(at20, "20m idle on lit screen could be paper/reading")

        let at30 = AwayAutoStop.evaluate(.init(
            isFocusRunning: true,
            blockStart: base,
            label: "Math",
            awayStart: min(10),
            awayReason: .idle,
            now: min(40),
            lifeTags: lifeTags
        ))
        XCTAssertEqual(at30?.stopAt, min(10))
        XCTAssertEqual(at30?.reason, .idle)
    }

    func testBlockStartedOnAnotherDeviceAfterLeavingIsNeverStopped() {
        let decision = AwayAutoStop.evaluate(.init(
            isFocusRunning: true,
            blockStart: min(25),
            label: "Math",
            awayStart: min(22),
            awayReason: .sleep,
            now: min(60),
            lifeTags: lifeTags
        ))
        XCTAssertNil(decision)
    }

    func testOtherDeviceFocusStudySuppressesAutoStop() {
        let ipadStudy = DateInterval(start: min(24), end: min(40))
        let blocked = AwayAutoStop.evaluate(.init(
            isFocusRunning: true,
            blockStart: base,
            label: "Math",
            awayStart: min(22),
            awayReason: .sleep,
            now: min(45),
            otherDeviceStudy: [ipadStudy],
            lifeTags: lifeTags
        ))
        XCTAssertNil(blocked)

        let briefGlance = DateInterval(start: min(24), end: min(25))
        let allowed = AwayAutoStop.evaluate(.init(
            isFocusRunning: true,
            blockStart: base,
            label: "Math",
            awayStart: min(22),
            awayReason: .sleep,
            now: min(45),
            otherDeviceStudy: [briefGlance],
            lifeTags: lifeTags
        ))
        XCTAssertEqual(allowed?.stopAt, min(22))
    }

    func testDisabledSettingNeverStops() {
        let decision = AwayAutoStop.evaluate(.init(
            enabled: false,
            isFocusRunning: true,
            blockStart: base,
            label: FocusCategories.leetCode,
            awayStart: min(10),
            awayReason: .sleep,
            now: min(100),
            lifeTags: lifeTags
        ))
        XCTAssertNil(decision)
    }

    func testAwayReasonMergeUpgradesIdleToScreenOffNeverDowngrades() {
        XCTAssertEqual(AwayReason.merge(.idle, with: .display), .display)
        XCTAssertEqual(AwayReason.merge(.idle, with: .lock), .lock)
        XCTAssertEqual(AwayReason.merge(.idle, with: .sleep), .sleep)
        XCTAssertEqual(AwayReason.merge(.display, with: .sleep), .sleep)
        XCTAssertEqual(AwayReason.merge(.sleep, with: .display), .sleep)
        XCTAssertEqual(AwayReason.merge(.lock, with: .display), .lock)
        XCTAssertEqual(AwayReason.merge(.lock, with: .idle), .lock)
    }

    func testLiveTimerCoreStopForAwayReplaysNov25AndPreservesPhoneWins() {
        var mac = LiveTimerCore(deviceID: "mac")
        var phone = LiveTimerCore(deviceID: "phone")

        let start = base
        let sleepAt = start.addingTimeInterval(22 * 60 + 34)
        let phoneMealsAt = sleepAt.addingTimeInterval(69)
        let wakeAt = start.addingTimeInterval(110 * 60 + 58)

        let startFx = mac.begin(isBreak: false, label: FocusCategories.leetCode, kinds: [],
                                plannedSeconds: 25 * 60, at: start, now: start)
        let macRunning = startFx.compactMap { if case .publish(let s) = $0 { return s } else { return nil } }.first!
        _ = phone.reconcile(macRunning, now: start.addingTimeInterval(5))

        // Case 1: Mac wakes after 88m sleep without phone activity -> saves 22.57m LeetCode, idle stamped near sleepAt.
        var macNoPhone = mac
        let awayFx = macNoPhone.stopForAway(at: sleepAt, now: wakeAt)
        XCTAssertNil(macNoPhone.block)
        let saved = awayFx.compactMap { if case .save(let s) = $0 { return s } else { return nil } }
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved[0].label, FocusCategories.leetCode)
        XCTAssertEqual(saved[0].startTime, start)
        XCTAssertEqual(saved[0].durationMinutes, sleepAt.timeIntervalSince(start) / 60, accuracy: 0.01)

        let idleState = awayFx.compactMap { if case .publish(let s) = $0 { return s } else { return nil } }.first!
        XCTAssertEqual(idleState.phase, .idle)
        XCTAssertTrue(LiveState.precedes(macRunning, idleState))
        XCTAssertEqual(idleState.created.at, sleepAt.addingTimeInterval(1))
        XCTAssertEqual(idleState.sentAt, wakeAt)

        // Case 2: Phone switched to Meals while Mac slept, delivered after Mac auto-stopped on wake -> Phone wins.
        let phoneFx = phone.switchTo("Meals", at: phoneMealsAt, workSeconds: 25 * 60, now: phoneMealsAt)
        let phoneMeals = phoneFx.compactMap { if case .publish(let s) = $0 { return s } else { return nil } }.first!
        XCTAssertTrue(LiveState.precedes(idleState, phoneMeals))
        let adopted = macNoPhone.reconcile(phoneMeals, now: wakeAt.addingTimeInterval(4))
        XCTAssertNotNil(adopted)
        XCTAssertEqual(macNoPhone.block?.label, "Meals")

        // Case 3: Undo restores one unbroken LeetCode block from original start and clears the saved fragment.
        var macUndo = mac
        _ = macUndo.stopForAway(at: sleepAt, now: wakeAt)
        let undoFx = macUndo.switchTo(FocusCategories.leetCode, at: start, workSeconds: 25 * 60, now: wakeAt.addingTimeInterval(10))
        let cleared = undoFx.contains { if case .clear(let a, _) = $0 { return a == start } else { return false } }
        XCTAssertTrue(cleared)
        XCTAssertEqual(macUndo.block?.start, start)
        XCTAssertEqual(macUndo.block?.label, FocusCategories.leetCode)
    }

    func testLiveTimerCoreStopForAwayDiscardsSubMinuteBlockAndHandlesClockSkew() {
        var mac = LiveTimerCore(deviceID: "mac")
        let skewedCreated = base.addingTimeInterval(10)
        _ = mac.begin(isBreak: false, label: FocusCategories.leetCode, kinds: [],
                      plannedSeconds: 25 * 60, at: base, now: skewedCreated)
        let running = mac.currentState(at: skewedCreated)!

        let sleepAt = base.addingTimeInterval(30)
        let wakeAt = base.addingTimeInterval(30 * 60)
        let fx = mac.stopForAway(at: sleepAt, now: wakeAt)
        XCTAssertNil(mac.block)
        let saved = fx.compactMap { if case .save(let s) = $0 { return s } else { return nil } }
        XCTAssertTrue(saved.isEmpty, "Sub-minute focus block before sleep should be discarded")
        let idle = fx.compactMap { if case .publish(let s) = $0 { return s } else { return nil } }.first!
        XCTAssertTrue(LiveState.precedes(running, idle))
    }
}
