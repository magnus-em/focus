import XCTest
@testable import FocusCore

final class PomodoroEngineTests: XCTestCase {
    func testDefaultHourSplitAndPlanSummaries() {
        let hourSplit = PomodoroPlan.defaultHourSplit
        XCTAssertTrue(hourSplit.hasBreaks)
        XCTAssertEqual(hourSplit.plannedRoundMinutes, [30, 30])
        XCTAssertEqual(hourSplit.plannedRoundCount, 2)
        XCTAssertEqual(hourSplit.shortSummary, "2×30m · 5m break")

        let uneven = PomodoroPlan(totalFocusMinutes: 60, intervalMinutes: 25, breakMinutes: 5)
        XCTAssertEqual(uneven.plannedRoundMinutes, [25, 25, 10])
        XCTAssertEqual(uneven.shortSummary, "25m/5m · 1h")

        let straight = PomodoroPlan(totalFocusMinutes: 60, intervalMinutes: 0, breakMinutes: 5)
        XCTAssertFalse(straight.hasBreaks)
        XCTAssertEqual(straight.breakMinutes, 0)
        XCTAssertEqual(straight.plannedRoundMinutes, [60])
        XCTAssertEqual(straight.shortSummary, "1h straight")

        let normalized = PomodoroPlan(totalFocusMinutes: 30, intervalMinutes: 30, breakMinutes: 5)
        XCTAssertFalse(normalized.hasBreaks)
        XCTAssertEqual(normalized.intervalMinutes, 0)
    }

    func testFullOneHour30Over5LifecycleWithOvertimeCredit() {
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let workSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: false, label: "Quantum Mechanics")
        let breakSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: true, label: "Quantum Mechanics")

        var s = PomodoroSession(category: "Quantum Mechanics", plan: .defaultHourSplit, now: t0)
        XCTAssertEqual(s.phase, .work)
        XCTAssertEqual(s.totalRoundsEstimate, 2)
        XCTAssertTrue(s.showsCountdownInClock)
        XCTAssertEqual(s.countdownClockText, "30:00")
        XCTAssertEqual(s.menuBarBadge, "1/2")

        // 15 minutes of focus
        let e1 = s.tick(now: t0.addingTimeInterval(15 * 60), timer: workSnap)
        XCTAssertNil(e1)
        XCTAssertEqual(s.roundRemainingSeconds, 15 * 60, accuracy: 0.1)
        XCTAssertEqual(s.countdownClockText, "15:00")
        XCTAssertEqual(s.completedFocusMinutes, 15)

        // Hit 30 minutes -> round 1 complete, waiting for break
        let e2 = s.tick(now: t0.addingTimeInterval(30 * 60), timer: workSnap)
        XCTAssertEqual(e2, .roundCompleted(round: 1, totalRounds: 2, breakMinutes: 5))
        XCTAssertEqual(s.phase, .awaitingBreak)
        XCTAssertFalse(s.showsCountdownInClock)
        XCTAssertEqual(s.menuBarBadge, "break")

        // Keep working 3 extra minutes before clicking break -> honest credit toward 1h total!
        let e3 = s.tick(now: t0.addingTimeInterval(33 * 60), timer: workSnap)
        XCTAssertNil(e3)
        XCTAssertEqual(s.completedFocusSeconds, 33 * 60, accuracy: 0.1)
        XCTAssertEqual(s.overtimeSeconds, 3 * 60, accuracy: 0.1)

        // Start 5m break
        let tBreakStart = t0.addingTimeInterval(33 * 60)
        s.beginBreak(now: tBreakStart)
        XCTAssertEqual(s.phase, .breakPhase)
        XCTAssertTrue(s.showsCountdownInClock)
        XCTAssertEqual(s.countdownClockText, "05:00")
        XCTAssertEqual(s.breaksTaken, 1)

        // 2m into break
        XCTAssertNil(s.tick(now: tBreakStart.addingTimeInterval(2 * 60), timer: breakSnap))
        XCTAssertEqual(s.countdownClockText, "03:00")

        // 5m break finishes
        let e4 = s.tick(now: tBreakStart.addingTimeInterval(5 * 60), timer: breakSnap)
        XCTAssertEqual(e4, .breakCompleted(nextRound: 2, totalRounds: 2))
        XCTAssertEqual(s.phase, .awaitingResume)
        XCTAssertEqual(s.menuBarBadge, "back")

        // Resume Round 2 -> automatically trimmed to the remaining 27m of the 1h commitment!
        let tRound2Start = tBreakStart.addingTimeInterval(5 * 60)
        s.resumeWork(now: tRound2Start)
        XCTAssertEqual(s.phase, .work)
        XCTAssertEqual(s.roundIndex, 2)
        XCTAssertEqual(s.currentRoundTargetSeconds, 27 * 60, accuracy: 0.1)
        XCTAssertEqual(s.totalRoundsEstimate, 2)
        XCTAssertEqual(s.menuBarBadge, "2/2")

        // Finish remaining 27m -> full 1h commitment complete!
        let e5 = s.tick(now: tRound2Start.addingTimeInterval(27 * 60), timer: workSnap)
        XCTAssertEqual(e5, .commitmentCompleted(totalMinutes: 60, roundsCompleted: 2))
        XCTAssertEqual(s.phase, .completed)
        XCTAssertEqual(s.completedFocusMinutes, 60)
        XCTAssertEqual(s.menuBarBadge, "done")
        XCTAssertFalse(s.showsCountdownInClock)
    }

    func testStraightThroughCommitmentAndUnscheduledBreakHold() {
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let workSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: false, label: "Writing")
        let breakSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: true, label: "Writing")

        var s = PomodoroSession(
            category: "Writing",
            plan: PomodoroPlan(totalFocusMinutes: 45, intervalMinutes: 0, breakMinutes: 0),
            now: t0
        )
        XCTAssertNil(s.menuBarBadge)
        XCTAssertEqual(s.totalRoundsEstimate, 1)

        // Work 20m
        XCTAssertNil(s.tick(now: t0.addingTimeInterval(20 * 60), timer: workSnap))
        XCTAssertEqual(s.completedFocusMinutes, 20)

        // Take an unscheduled break for 5m -> holds without fabricating a Pomodoro break countdown
        XCTAssertNil(s.tick(now: t0.addingTimeInterval(25 * 60), timer: breakSnap))
        XCTAssertEqual(s.phase, .work)
        XCTAssertEqual(s.holdReason, .unscheduledBreak)
        XCTAssertEqual(s.completedFocusMinutes, 20)

        // Return to Writing for remaining 25m -> completes commitment cleanly
        XCTAssertNil(s.tick(now: t0.addingTimeInterval(25 * 60 + 1), timer: workSnap))
        XCTAssertNil(s.holdReason)
        let done = s.tick(now: t0.addingTimeInterval(50 * 60), timer: workSnap)
        XCTAssertEqual(done, .commitmentCompleted(totalMinutes: 45, roundsCompleted: 1))
        XCTAssertEqual(s.phase, .completed)
    }

    func testSwitchingCategoryPausesAndAutoResumesOnReturn() {
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let qmSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: false, label: "Quantum Mechanics")
        let adminSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: false, label: "Admin")

        var s = PomodoroSession(category: "Quantum Mechanics", plan: .defaultHourSplit, now: t0)
        XCTAssertNil(s.tick(now: t0.addingTimeInterval(10 * 60), timer: qmSnap))
        XCTAssertEqual(s.completedFocusSeconds, 600, accuracy: 0.1)

        // Switch to Admin for 4m -> holds cleanly, shows Admin's count-up instead of Quantum countdown
        XCTAssertNil(s.tick(now: t0.addingTimeInterval(14 * 60), timer: adminSnap))
        XCTAssertEqual(s.holdReason, .switchedCategory("Admin"))
        XCTAssertFalse(s.showsCountdownInClock)
        XCTAssertEqual(s.completedFocusSeconds, 600, accuracy: 0.1)

        // Switch back to Quantum Mechanics -> automatically resumes right where we left off!
        XCTAssertNil(s.tick(now: t0.addingTimeInterval(19 * 60), timer: qmSnap))
        XCTAssertNil(s.holdReason)
        XCTAssertTrue(s.showsCountdownInClock)
        XCTAssertEqual(s.completedFocusSeconds, 900, accuracy: 0.1)
    }

    func testEarlyReturnFromBreakStartsNextWorkRound() {
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let qmSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: false, label: "Quantum Mechanics")
        let breakSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: true, label: "Quantum Mechanics")

        var s = PomodoroSession(category: "Quantum Mechanics", plan: .defaultHourSplit, now: t0)
        _ = s.tick(now: t0.addingTimeInterval(30 * 60), timer: qmSnap)
        s.beginBreak(now: t0.addingTimeInterval(30 * 60))
        _ = s.tick(now: t0.addingTimeInterval(32 * 60), timer: breakSnap)
        XCTAssertEqual(s.phase, .breakPhase)

        // User jumps back into Quantum Mechanics after 2m of a 5m break
        _ = s.tick(now: t0.addingTimeInterval(32 * 60 + 5), timer: qmSnap)
        XCTAssertEqual(s.phase, .work)
        XCTAssertEqual(s.roundIndex, 2)
        XCTAssertNil(s.holdReason)
    }

    func testExtensionsSkipAndExistingCredit() {
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        // Start 1h with 12m already worked
        var s = PomodoroSession(
            category: "Coding",
            plan: .defaultHourSplit,
            initialCompletedFocusSeconds: 12 * 60,
            now: t0
        )
        XCTAssertEqual(s.completedFocusMinutes, 12)
        XCTAssertEqual(s.remainingTotalFocusSeconds, 48 * 60, accuracy: 0.1)
        XCTAssertEqual(s.currentRoundTargetSeconds, 30 * 60, accuracy: 0.1)

        // Extend Round 1 by +5m -> pushes break out to 35m while keeping total at 1h!
        s.extendWorkInterval(minutes: 5, now: t0)
        XCTAssertEqual(s.currentRoundTargetSeconds, 35 * 60, accuracy: 0.1)
        XCTAssertEqual(s.totalTargetSeconds, 60 * 60, accuracy: 0.1)

        // Relabel running block
        s.relabel(to: "Stat Mech")
        XCTAssertEqual(s.category, "Stat Mech")

        // Skip break after Round 1
        let workSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: false, label: "Stat Mech")
        let ev = s.tick(now: t0.addingTimeInterval(35 * 60), timer: workSnap)
        XCTAssertEqual(ev, .roundCompleted(round: 1, totalRounds: 2, breakMinutes: 5))
        s.skipBreak(now: t0.addingTimeInterval(35 * 60))
        XCTAssertEqual(s.phase, .work)
        XCTAssertEqual(s.roundIndex, 2)
        XCTAssertEqual(s.currentRoundTargetSeconds, 13 * 60, accuracy: 0.1)

        // Extending the final round expands total commitment too!
        s.extendWorkInterval(minutes: 5, now: t0.addingTimeInterval(35 * 60))
        XCTAssertEqual(s.currentRoundTargetSeconds, 18 * 60, accuracy: 0.1)
        XCTAssertEqual(s.totalTargetSeconds, 65 * 60, accuracy: 0.1)
    }

    func testCodableRoundTripAndStaleness() throws {
        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        var s = PomodoroSession(category: "Math", plan: .defaultHourSplit, now: t0)
        let workSnap = PomodoroSession.TimerSnapshot(isActive: true, isRunning: true, isOnBreak: false, label: "Math")
        _ = s.tick(now: t0.addingTimeInterval(600), timer: workSnap)
        s.markAway(at: t0.addingTimeInterval(600))

        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(PomodoroSession.self, from: data)
        XCTAssertEqual(decoded, s)
        XCTAssertFalse(decoded.isStale(at: t0.addingTimeInterval(600 + 30 * 60)))
        XCTAssertTrue(decoded.isStale(at: t0.addingTimeInterval(600 + 95 * 60)))
    }
}
