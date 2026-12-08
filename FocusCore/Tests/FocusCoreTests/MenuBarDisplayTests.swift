import XCTest
@testable import FocusCore

final class MenuBarDisplayTests: XCTestCase {
    func testMinimalRunningTimerOmitsLabelStreakAndReadingByDefault() {
        let p = MenuBarDisplay.formatTimer(
            style: .minimal,
            groupName: "Career",
            timeText: "52:23",
            isRunning: true,
            isOnBreak: false
        )
        XCTAssertEqual(p.indicator, .dot)
        XCTAssertEqual(p.text, "52:23")
        XCTAssertNil(p.streakSymbol)
        XCTAssertNil(p.streakText)
        XCTAssertEqual(p.accessibilityLabel, "Career, 52:23")
    }

    func testMinimalPausedAndBreakIndicators() {
        let paused = MenuBarDisplay.formatTimer(
            style: .minimal,
            groupName: "Career",
            timeText: "52:23",
            isRunning: false,
            isOnBreak: false
        )
        XCTAssertEqual(paused.indicator, .paused)
        XCTAssertEqual(paused.text, "52:23")
        XCTAssertEqual(paused.accessibilityLabel, "Career paused, 52:23")

        let brk = MenuBarDisplay.formatTimer(
            style: .minimal,
            groupName: "Free time",
            timeText: "04:12",
            isRunning: true,
            isOnBreak: true
        )
        XCTAssertEqual(brk.indicator, .ring)
        XCTAssertEqual(brk.text, "04:12")
        XCTAssertEqual(brk.accessibilityLabel, "Break, 04:12")
    }

    func testCompactShortensLongGroupNames() {
        XCTAssertEqual(MenuBarDisplay.shortGroupName("Learning & projects"), "Learning")
        XCTAssertEqual(MenuBarDisplay.shortGroupName("Career"), "Career")
        XCTAssertEqual(MenuBarDisplay.shortGroupName("School"), "School")
        XCTAssertEqual(MenuBarDisplay.shortGroupName("Free time"), "Free time")
        XCTAssertEqual(MenuBarDisplay.shortGroupName(""), "Focus")

        let p = MenuBarDisplay.formatTimer(
            style: .compact,
            groupName: "Learning & projects",
            timeText: "18:05",
            isRunning: true,
            isOnBreak: false,
            isCoop: true
        )
        XCTAssertEqual(p.indicator, .dot)
        XCTAssertEqual(p.text, "Learning 18:05 2×")
    }

    func testIconOnlySuppressesAllTextEvenWhenExtrasEnabled() {
        let p = MenuBarDisplay.formatTimer(
            style: .iconOnly,
            groupName: "Career",
            timeText: "52:23",
            isRunning: true,
            isOnBreak: false,
            showStreak: true,
            showReading: true,
            streakElapsed: 605,
            reading: .init(head: "unsure", detail: "Magnus is asked to brainstorm and evaluate")
        )
        XCTAssertEqual(p.indicator, .dot)
        XCTAssertNil(p.text)
        XCTAssertNil(p.streakSymbol)
        XCTAssertNil(p.streakText)
        XCTAssertEqual(p.accessibilityLabel, "Career, 52:23")
    }

    func testOptionalStreakAndCompactReading() {
        let streakOnly = MenuBarDisplay.formatTimer(
            style: .minimal,
            groupName: "Career",
            timeText: "52:23",
            isRunning: true,
            isOnBreak: false,
            showStreak: true,
            showReading: false,
            streakElapsed: 725,
            reading: .init(head: "unsure", detail: "Some long window title")
        )
        XCTAssertEqual(streakOnly.text, "52:23")
        XCTAssertEqual(streakOnly.streakSymbol, "flame.fill")
        XCTAssertEqual(streakOnly.streakText, "12:05")

        let withReading = MenuBarDisplay.formatTimer(
            style: .minimal,
            groupName: "Career",
            timeText: "52:23",
            isRunning: true,
            isOnBreak: false,
            showStreak: true,
            showReading: true,
            away: .init(name: "ChatGPT (Leisure)", elapsed: 34),
            reading: .init(head: "unsure", detail: "Magnus is asked to brainstorm and evaluate everything")
        )
        XCTAssertNil(withReading.streakSymbol)
        XCTAssertEqual(withReading.streakText, "ChatGPT 0:34 · unsure: Magnus is asked to brai…")
    }

    func testPrepStopwatchAndMockStayCompact() {
        let prepMin = MenuBarDisplay.formatPrepStopwatch(
            style: .minimal, trackName: "Quant", elapsedText: "12:34", targetMinutes: 25
        )
        XCTAssertEqual(prepMin.text, "12:34")

        let prepCompact = MenuBarDisplay.formatPrepStopwatch(
            style: .compact, trackName: "Quant", elapsedText: "12:34", targetMinutes: 25
        )
        XCTAssertEqual(prepCompact.text, "Quant 12:34/25m")

        let mockMin = MenuBarDisplay.formatMock(
            style: .minimal, elapsedText: "18:24", totalMinutes: 60
        )
        XCTAssertEqual(mockMin.text, "18:24")

        let mockAlert = MenuBarDisplay.formatMock(
            style: .minimal, elapsedText: "20:10", totalMinutes: 60,
            alertMinute: 20, alertTitle: "Finish brute force & start optimal"
        )
        XCTAssertEqual(mockAlert.text, "20:10 · 20m")

        let mockCompactAlert = MenuBarDisplay.formatMock(
            style: .compact, elapsedText: "20:10", totalMinutes: 60,
            alertMinute: 20, alertTitle: "Finish brute force & start optimal"
        )
        XCTAssertEqual(mockCompactAlert.text, "Mock 20:10 · Finish brute forc…")
    }

    func testPomodoroCountdownFormattingAndAccessibility() {
        let minimalRound = MenuBarDisplay.formatTimer(
            style: .minimal,
            groupName: "Quantum Mechanics",
            timeText: "15:38",
            isRunning: true,
            isOnBreak: false,
            showStreak: true,
            streakElapsed: 862,
            pomodoroBadge: "1/2",
            isPomodoroCountdown: true
        )
        XCTAssertEqual(minimalRound.text, "15:38 · 1/2")
        XCTAssertEqual(minimalRound.streakSymbol, "flame.fill")
        XCTAssertEqual(minimalRound.streakText, "14:22")
        XCTAssertEqual(
            minimalRound.accessibilityLabel,
            "Quantum Mechanics, 15:38 left, pomodoro 1/2, without a distraction 14:22"
        )

        let compactRound = MenuBarDisplay.formatTimer(
            style: .compact,
            groupName: "Quantum Mechanics",
            timeText: "15:38",
            isRunning: true,
            isOnBreak: false,
            pomodoroBadge: "1/2",
            isPomodoroCountdown: true
        )
        XCTAssertEqual(compactRound.text, "Quantum Mec… 15:38 · 1/2")

        let brk = MenuBarDisplay.formatTimer(
            style: .compact,
            groupName: "Break",
            timeText: "04:12",
            isRunning: true,
            isOnBreak: true,
            pomodoroBadge: nil,
            isPomodoroCountdown: true
        )
        XCTAssertEqual(brk.indicator, .ring)
        XCTAssertEqual(brk.text, "Break 04:12")
        XCTAssertEqual(brk.accessibilityLabel, "Break, 04:12 left")
    }
}
