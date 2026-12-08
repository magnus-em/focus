import Foundation

public struct PomodoroPlan: Codable, Equatable, Sendable {
    public var totalFocusMinutes: Int
    /// Minutes of focus per round before a break, or 0 for straight-through (no scheduled breaks).
    public var intervalMinutes: Int
    /// Length of each scheduled break in minutes (0 when no breaks).
    public var breakMinutes: Int

    public init(totalFocusMinutes: Int, intervalMinutes: Int = 30, breakMinutes: Int = 5) {
        let clampedTotal = max(5, min(240, totalFocusMinutes))
        let normalizedInterval = intervalMinutes <= 0 || intervalMinutes >= clampedTotal ? 0 : max(5, intervalMinutes)
        let normalizedBreak = normalizedInterval > 0 ? max(1, min(30, breakMinutes)) : 0
        self.totalFocusMinutes = clampedTotal
        self.intervalMinutes = normalizedInterval
        self.breakMinutes = normalizedBreak
    }

    public static let defaultHourSplit = PomodoroPlan(totalFocusMinutes: 60, intervalMinutes: 30, breakMinutes: 5)

    public var hasBreaks: Bool {
        intervalMinutes > 0 && intervalMinutes < totalFocusMinutes && breakMinutes > 0
    }

    public var totalFocusSeconds: TimeInterval { TimeInterval(totalFocusMinutes * 60) }
    public var intervalSeconds: TimeInterval { TimeInterval((hasBreaks ? intervalMinutes : totalFocusMinutes) * 60) }
    public var breakSeconds: TimeInterval { TimeInterval(breakMinutes * 60) }

    public var plannedRoundMinutes: [Int] {
        guard hasBreaks else { return [totalFocusMinutes] }
        var remaining = totalFocusMinutes
        var rounds: [Int] = []
        while remaining > 0 {
            let chunk = min(intervalMinutes, remaining)
            rounds.append(chunk)
            remaining -= chunk
        }
        return rounds
    }

    public var plannedRoundCount: Int { plannedRoundMinutes.count }

    public var shortSummary: String {
        guard hasBreaks else { return "\(Self.formatMinutes(totalFocusMinutes)) straight" }
        let rounds = plannedRoundMinutes
        if Set(rounds).count == 1 {
            return "\(rounds.count)×\(intervalMinutes)m · \(breakMinutes)m break"
        }
        return "\(intervalMinutes)m/\(breakMinutes)m · \(Self.formatMinutes(totalFocusMinutes))"
    }

    public var cadenceLabel: String {
        guard hasBreaks else { return "No breaks" }
        return "\(intervalMinutes)m work / \(breakMinutes)m break"
    }

    public var plainEnglishDescription: String {
        let total = Self.formatMinutes(totalFocusMinutes)
        guard hasBreaks else {
            return "Single \(total) countdown with no scheduled breaks. Your daily focus total keeps counting up normally."
        }
        let rounds = plannedRoundCount
        let breakCount = max(1, rounds - 1)
        let breakWord = breakCount == 1 ? "a \(breakMinutes)m break" : "\(breakMinutes)m breaks"
        return "\(rounds) rounds totaling \(total) with \(breakWord) every \(intervalMinutes)m. Your daily total keeps counting up normally."
    }

    public static func formatMinutes(_ minutes: Int) -> String {
        let m = max(0, minutes)
        if m == 90 { return "1.5h" }
        let h = m / 60
        let rem = m % 60
        if h > 0 && rem == 0 { return "\(h)h" }
        if h > 0 { return "\(h)h \(rem)m" }
        return "\(m)m"
    }
}

public struct PomodoroPreset: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let plan: PomodoroPlan

    public init(id: String, title: String, subtitle: String, plan: PomodoroPlan) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.plan = plan
    }

    public static let defaults: [PomodoroPreset] = [
        PomodoroPreset(
            id: "30-5-60",
            title: "30/5 · 1h",
            subtitle: "2×30m",
            plan: PomodoroPlan(totalFocusMinutes: 60, intervalMinutes: 30, breakMinutes: 5)
        ),
        PomodoroPreset(
            id: "25-5-50",
            title: "25/5 · 50m",
            subtitle: "2×25m",
            plan: PomodoroPlan(totalFocusMinutes: 50, intervalMinutes: 25, breakMinutes: 5)
        ),
        PomodoroPreset(
            id: "45-5-90",
            title: "45/5 · 1.5h",
            subtitle: "2×45m",
            plan: PomodoroPlan(totalFocusMinutes: 90, intervalMinutes: 45, breakMinutes: 5)
        ),
        PomodoroPreset(
            id: "60-straight",
            title: "1h straight",
            subtitle: "No breaks",
            plan: PomodoroPlan(totalFocusMinutes: 60, intervalMinutes: 0, breakMinutes: 0)
        ),
    ]
}

public enum PomodoroPhase: String, Codable, Equatable, Sendable {
    case work
    case awaitingBreak
    case breakPhase
    case awaitingResume
    case completed
}

public enum PomodoroHoldReason: Codable, Equatable, Sendable {
    case paused
    case switchedCategory(String)
    case unscheduledBreak
    case away
}

public enum PomodoroEvent: Equatable, Sendable {
    case roundCompleted(round: Int, totalRounds: Int, breakMinutes: Int)
    case breakCompleted(nextRound: Int, totalRounds: Int)
    case commitmentCompleted(totalMinutes: Int, roundsCompleted: Int)
}

/// Orthogonal Pomodoro commitment state machine that rides alongside Focus's
/// continuous count-up `LiveTimerCore`, so timed commitments with scheduled breaks
/// never conflict with accurate elapsed logging or daily totals.
public struct PomodoroSession: Codable, Equatable, Sendable {
    public struct TimerSnapshot: Equatable, Sendable {
        public let isActive: Bool
        public let isRunning: Bool
        public let isOnBreak: Bool
        public let label: String

        public init(isActive: Bool, isRunning: Bool, isOnBreak: Bool, label: String) {
            self.isActive = isActive
            self.isRunning = isRunning
            self.isOnBreak = isOnBreak
            self.label = label
        }
    }

    public struct RoundSegment: Identifiable, Equatable, Sendable {
        public let index: Int
        public let progress: Double
        public let isCurrent: Bool
        public let isDone: Bool
        public var id: Int { index }
    }

    public let id: UUID
    public var category: String
    public var plan: PomodoroPlan
    public private(set) var phase: PomodoroPhase
    public private(set) var holdReason: PomodoroHoldReason?
    public private(set) var totalTargetSeconds: TimeInterval
    public private(set) var completedFocusSeconds: TimeInterval
    public private(set) var roundIndex: Int
    public private(set) var roundElapsedSeconds: TimeInterval
    public private(set) var currentRoundTargetSeconds: TimeInterval
    public private(set) var breakElapsedSeconds: TimeInterval
    public private(set) var breakTargetSeconds: TimeInterval
    public private(set) var overtimeSeconds: TimeInterval
    public private(set) var breaksTaken: Int
    public let startedAt: Date
    public private(set) var lastTickAt: Date

    public init(
        id: UUID = UUID(),
        category: String,
        plan: PomodoroPlan,
        initialCompletedFocusSeconds: TimeInterval = 0,
        now: Date = Date()
    ) {
        self.id = id
        self.category = category
        self.plan = plan
        let total = plan.totalFocusSeconds
        let initial = max(0, min(total - 60, initialCompletedFocusSeconds))
        self.totalTargetSeconds = total
        self.completedFocusSeconds = initial
        let remaining = max(60, total - initial)
        self.roundIndex = 1
        self.roundElapsedSeconds = 0
        self.currentRoundTargetSeconds = plan.hasBreaks ? min(plan.intervalSeconds, remaining) : remaining
        self.breakElapsedSeconds = 0
        self.breakTargetSeconds = plan.breakSeconds
        self.overtimeSeconds = 0
        self.breaksTaken = 0
        self.phase = .work
        self.holdReason = nil
        self.startedAt = now
        self.lastTickAt = now
    }

    // MARK: - Derived metrics

    public var remainingTotalFocusSeconds: TimeInterval {
        max(0, totalTargetSeconds - completedFocusSeconds)
    }

    public var roundRemainingSeconds: TimeInterval {
        max(0, currentRoundTargetSeconds - roundElapsedSeconds)
    }

    public var breakRemainingSeconds: TimeInterval {
        max(0, breakTargetSeconds - breakElapsedSeconds)
    }

    public var overallProgress: Double {
        guard totalTargetSeconds > 0 else { return 1 }
        return min(1, max(0, completedFocusSeconds / totalTargetSeconds))
    }

    public var totalTargetMinutes: Int {
        max(1, Int((totalTargetSeconds / 60).rounded()))
    }

    public var completedFocusMinutes: Int {
        Int((completedFocusSeconds / 60).rounded(.down))
    }

    public var isHeld: Bool { holdReason != nil }

    public var isBreakPhase: Bool {
        phase == .breakPhase || phase == .awaitingResume
    }

    public var totalRoundsEstimate: Int {
        guard plan.hasBreaks else { return 1 }
        let interval = max(60, plan.intervalSeconds)
        switch phase {
        case .completed:
            return max(1, roundIndex)
        case .work:
            let afterCurrent = max(0, totalTargetSeconds - completedFocusSeconds - roundRemainingSeconds)
            let extra = afterCurrent > 5 ? Int(ceil(afterCurrent / interval)) : 0
            return max(1, roundIndex + extra)
        case .awaitingBreak, .breakPhase, .awaitingResume:
            let rem = remainingTotalFocusSeconds
            let extra = rem > 5 ? Int(ceil(rem / interval)) : 0
            return max(roundIndex, roundIndex + extra)
        }
    }

    public var roundSegments: [RoundSegment] {
        let count = totalRoundsEstimate
        return (1...count).map { idx in
            switch phase {
            case .completed:
                return RoundSegment(index: idx, progress: 1, isCurrent: false, isDone: true)
            case .work:
                if idx < roundIndex {
                    return RoundSegment(index: idx, progress: 1, isCurrent: false, isDone: true)
                } else if idx == roundIndex {
                    let frac = min(1, max(0, roundElapsedSeconds / max(1, currentRoundTargetSeconds)))
                    return RoundSegment(index: idx, progress: frac, isCurrent: true, isDone: false)
                } else {
                    return RoundSegment(index: idx, progress: 0, isCurrent: false, isDone: false)
                }
            case .awaitingBreak:
                if idx <= roundIndex {
                    return RoundSegment(index: idx, progress: 1, isCurrent: idx == roundIndex, isDone: true)
                } else {
                    return RoundSegment(index: idx, progress: 0, isCurrent: false, isDone: false)
                }
            case .breakPhase, .awaitingResume:
                if idx <= roundIndex {
                    return RoundSegment(index: idx, progress: 1, isCurrent: false, isDone: true)
                } else {
                    return RoundSegment(index: idx, progress: 0, isCurrent: false, isDone: false)
                }
            }
        }
    }

    /// Whether the big hero clock and menu bar should display the Pomodoro countdown
    /// instead of the underlying count-up timer.
    public var showsCountdownInClock: Bool {
        if let hold = holdReason, hold != .paused { return false }
        return phase == .work || phase == .breakPhase
    }

    public var countdownClockText: String {
        switch phase {
        case .work: return Self.formatCountdown(roundRemainingSeconds)
        case .breakPhase: return Self.formatCountdown(breakRemainingSeconds)
        case .awaitingBreak, .awaitingResume, .completed: return Self.formatCountdown(0)
        }
    }

    /// Compact suffix for the menu bar (e.g. "1/2", "break", "back", "done"),
    /// or nil when no badge is needed.
    public var menuBarBadge: String? {
        if let hold = holdReason, hold != .paused { return nil }
        switch phase {
        case .work:
            return totalRoundsEstimate > 1 ? "\(roundIndex)/\(totalRoundsEstimate)" : nil
        case .awaitingBreak:
            return "break"
        case .breakPhase:
            return nil
        case .awaitingResume:
            return "back"
        case .completed:
            return "done"
        }
    }

    public var activeBreakIndex: Int? {
        guard isBreakPhase else { return nil }
        return roundIndex
    }

    public static func formatCountdown(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(ceil(seconds)))
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        }
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    public func isStale(at now: Date, maxHeldSeconds: TimeInterval = 90 * 60, maxCompletedSeconds: TimeInterval = 30 * 60) -> Bool {
        let idle = now.timeIntervalSince(lastTickAt)
        if phase == .completed { return idle > maxCompletedSeconds }
        if holdReason != nil { return idle > maxHeldSeconds }
        return false
    }

    // MARK: - Transitions

    @discardableResult
    public mutating func tick(now: Date, timer: TimerSnapshot) -> PomodoroEvent? {
        let dt = max(0, now.timeIntervalSince(lastTickAt))
        lastTickAt = now

        let matchesWork = timer.isActive && !timer.isOnBreak && matchesCategory(timer.label)

        switch phase {
        case .work, .awaitingBreak:
            if !timer.isActive {
                if holdReason == nil { holdReason = .away }
                return nil
            }
            if timer.isOnBreak {
                if plan.hasBreaks {
                    enterBreak(now: now, incrementBreaksTaken: true)
                    if !timer.isRunning { holdReason = .paused }
                } else {
                    holdReason = .unscheduledBreak
                }
                return nil
            }
            if !matchesWork {
                holdReason = .switchedCategory(timer.label)
                return nil
            }
            if !timer.isRunning {
                holdReason = .paused
                return nil
            }

            holdReason = nil
            completedFocusSeconds += dt
            roundElapsedSeconds += dt

            if completedFocusSeconds >= totalTargetSeconds - 0.5 {
                completedFocusSeconds = totalTargetSeconds
                phase = .completed
                overtimeSeconds = 0
                return .commitmentCompleted(totalMinutes: totalTargetMinutes, roundsCompleted: roundIndex)
            }

            if phase == .work, plan.hasBreaks, roundElapsedSeconds >= currentRoundTargetSeconds - 0.5 {
                phase = .awaitingBreak
                overtimeSeconds = 0
                return .roundCompleted(round: roundIndex, totalRounds: totalRoundsEstimate, breakMinutes: plan.breakMinutes)
            }

            if phase == .awaitingBreak {
                overtimeSeconds += dt
            }
            return nil

        case .breakPhase, .awaitingResume:
            if !timer.isActive {
                if holdReason == nil { holdReason = .away }
                return nil
            }
            if matchesWork {
                startNextWorkRound(now: now)
                if !timer.isRunning { holdReason = .paused }
                return nil
            }
            if !timer.isOnBreak {
                holdReason = .switchedCategory(timer.label)
                return nil
            }
            if !timer.isRunning {
                holdReason = .paused
                return nil
            }

            holdReason = nil
            breakElapsedSeconds += dt

            if phase == .breakPhase, breakElapsedSeconds >= breakTargetSeconds - 0.5 {
                phase = .awaitingResume
                overtimeSeconds = 0
                return .breakCompleted(nextRound: roundIndex + 1, totalRounds: totalRoundsEstimate)
            }

            if phase == .awaitingResume {
                overtimeSeconds += dt
            }
            return nil

        case .completed:
            if matchesWork && timer.isRunning {
                holdReason = nil
                overtimeSeconds += dt
            } else if !timer.isRunning {
                holdReason = .paused
            }
            return nil
        }
    }

    public mutating func beginBreak(now: Date) {
        lastTickAt = now
        enterBreak(now: now, incrementBreaksTaken: true)
    }

    public mutating func resumeWork(now: Date) {
        lastTickAt = now
        switch phase {
        case .breakPhase, .awaitingResume, .awaitingBreak:
            startNextWorkRound(now: now)
        case .work:
            holdReason = nil
        case .completed:
            break
        }
    }

    public mutating func skipBreak(now: Date) {
        lastTickAt = now
        guard phase == .awaitingBreak || phase == .breakPhase || phase == .awaitingResume else { return }
        startNextWorkRound(now: now)
    }

    /// Extends the active work round by `minutes`. On the final round (or single-block
    /// plan), also expands the total commitment so the extra minutes aren't cut short.
    public mutating func extendWorkInterval(minutes: Int, now: Date) {
        let extra = TimeInterval(max(1, minutes) * 60)
        lastTickAt = now
        let isFinalRound = !plan.hasBreaks || (completedFocusSeconds + roundRemainingSeconds >= totalTargetSeconds - 5)
        if phase == .awaitingBreak {
            currentRoundTargetSeconds = roundElapsedSeconds + extra
            phase = .work
            overtimeSeconds = 0
        } else if phase == .work {
            currentRoundTargetSeconds += extra
        } else {
            return
        }
        let neededTotal = completedFocusSeconds + max(0, currentRoundTargetSeconds - roundElapsedSeconds)
        if isFinalRound || neededTotal > totalTargetSeconds {
            totalTargetSeconds = max(totalTargetSeconds + (isFinalRound ? extra : 0), neededTotal)
            if isFinalRound {
                plan.totalFocusMinutes = max(plan.totalFocusMinutes, Int((totalTargetSeconds / 60).rounded()))
            }
        }
    }

    public mutating func extendBreak(minutes: Int, now: Date) {
        let extra = TimeInterval(max(1, minutes) * 60)
        lastTickAt = now
        guard phase == .breakPhase || phase == .awaitingResume else { return }
        if phase == .awaitingResume {
            breakTargetSeconds = breakElapsedSeconds + extra
            phase = .breakPhase
            overtimeSeconds = 0
        } else {
            breakTargetSeconds += extra
        }
    }

    public mutating func relabel(to newCategory: String) {
        let trimmed = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !FocusCategories.isLife(trimmed) else { return }
        category = trimmed
        if case .switchedCategory(let switched) = holdReason, switched.caseInsensitiveCompare(trimmed) == .orderedSame {
            holdReason = nil
        }
    }

    public mutating func markAway(at date: Date) {
        lastTickAt = date
        holdReason = .away
    }

    /// Brings a restored checkpoint forward when Focus relaunches while running.
    public mutating func reconcileAfterRelaunch(now: Date, timer: TimerSnapshot) {
        let dt = now.timeIntervalSince(lastTickAt)
        if dt <= 0 {
            lastTickAt = now
            return
        }
        if dt > 3600 {
            lastTickAt = now
            holdReason = timer.isRunning ? nil : .paused
            return
        }
        _ = tick(now: now, timer: timer)
    }

    // MARK: - Private

    private func matchesCategory(_ label: String) -> Bool {
        !label.isEmpty && label.caseInsensitiveCompare(category) == .orderedSame
    }

    private mutating func enterBreak(now: Date, incrementBreaksTaken: Bool) {
        phase = .breakPhase
        holdReason = nil
        breakElapsedSeconds = 0
        breakTargetSeconds = plan.breakSeconds > 0 ? plan.breakSeconds : 5 * 60
        overtimeSeconds = 0
        if incrementBreaksTaken { breaksTaken += 1 }
        lastTickAt = now
    }

    private mutating func startNextWorkRound(now: Date) {
        let rem = remainingTotalFocusSeconds
        if rem <= 5 {
            phase = .completed
            holdReason = nil
            overtimeSeconds = 0
            lastTickAt = now
            return
        }
        roundIndex += 1
        roundElapsedSeconds = 0
        currentRoundTargetSeconds = plan.hasBreaks ? min(plan.intervalSeconds, rem) : rem
        breakElapsedSeconds = 0
        overtimeSeconds = 0
        phase = .work
        holdReason = nil
        lastTickAt = now
    }
}
