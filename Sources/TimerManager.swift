import Foundation
import FocusCore
import Combine
import UserNotifications
import AppKit

/// Fires on every whole-second tick. Only views that show the running clock
/// observe it, so the rest of the popover doesn't re-render every second.
final class TimerClock: ObservableObject {
    @Published private(set) var tick: UInt64 = 0

    func pulse() {
        tick &+= 1
    }
}

/// The Mac's timer: `LiveTimerCore` (the logic, shared with the phone) plus
/// the clock, site blocking, the completion panel, pause grace and the two
/// ways of reaching the other devices.
class TimerManager: ObservableObject {
    let clock = TimerClock()
    private var remaining: TimeInterval
    var timeRemaining: TimeInterval {
        get { remaining }
        set {
            guard newValue != remaining else { return }
            remaining = newValue
            clock.pulse()
            objectWillChange.send()
        }
    }
    @Published var totalTime: TimeInterval
    @Published var isRunning = false
    @Published var currentPhase: Phase = .work
    @Published var workSessionsCompleted: Int = 0
    @Published var isBlockingActive = false

    @Published var currentLabel: String = "" {
        didSet { if !isActive && currentLabel != oldValue { setIdleTime() } }
    }
    @Published var lastCompletedLabel: String? = nil
    @Published var currentBreakKinds: [BreakKind] = []

    @Published var pauseStartedAt: Date? = nil
    @Published var pauseRemainingSeconds: Double = 0
    private var pauseStaleSubscription: AnyCancellable?

    enum Phase {
        case work, shortBreak, longBreak
        var displayName: String { self == .work ? "Focus" : "Break" }
    }

    private var timer: AnyCancellable?
    private var liveTimerActivity: NSObjectProtocol?
    @Published private(set) var sessionStartTime: Date?
    private var core = LiveTimerCore(deviceID: TimerStateSync.persistedDeviceID())
    private var settingsSubscriptions = Set<AnyCancellable>()
    private let completionPanel = CompletionPanel()
    private let pomodoroPanel = AwayPanel()
    private var pomodoroState: PomodoroSession?
    private var lastPomodoroPersist = Date.distantPast
    private var tickCount = 0
    private var lastClockSecond = -1
    private var lastClockText = ""
    private static let legacyCheckpointKey = "timerCheckpoint"
    private static let pomodoroCheckpointKey = "pomodoroCheckpointV1"

    var sessionStore: SessionStore?
    /// Fired after a command from another device (phone Shortcut, etc.) is applied.
    var onCommandApplied: ((TimerCommand) -> Void)?
    /// Fired when the user manually starts, switches to, or relabels the running block as `Class`.
    var onManualClassStart: ((Date) -> Void)?
    /// Fired when a focus segment is saved because the user switched, stopped
    /// or took a break (not on auto-finalize or crash recovery).
    var onFocusSegmentSaved: ((WorkSession) -> Void)?
    var settings: AppSettings? {
        didSet {
            observeSettingsChanges()
            updateBlocking()
        }
    }

    /// Cross-device live-timer sync. Set externally after init.
    var stateSync: TimerStateSync? {
        didSet {
            guard let stateSync else { return }
            core.deviceID = stateSync.deviceID
            stateSync.onStatesChanged = { [weak self] states in self?.catchUp(states) }
            stateSync.onCommands = { [weak self] cmds in
                guard let self else { return }
                for c in cmds { self.apply(c) }
                if let last = cmds.last { self.onCommandApplied?(last) }
            }
            // Whatever happened elsewhere while Focus was closed. Nothing is
            // announced on resume: the restored state keeps its old stamp, so
            // it can't beat anything newer (10/29: reopened after a day, the
            // Mac re-sent Class from 9:25 the morning before as new).
            catchUp(stateSync.allStates())
            if let s = core.currentState(at: Date()), !stateSync.contains(s) { stateSync.publish(s) }
        }
    }
    var localBroadcast: LocalTimerBroadcast? {
        didSet {
            localBroadcast?.onMessage = { [weak self] msg in self?.receive(msg) }
            // A peer that just connected may have missed a start or a stop.
            localBroadcast?.onPeerConnected = { [weak self] in self?.sendCurrent() }
        }
    }

    private var workDuration: TimeInterval {
        (settings?.countUpTimer ?? true) ? FocusCategories.openEndedSeconds : (settings?.workMinutes ?? 25) * 60
    }

    init() {
        self.totalTime = FocusCategories.openEndedSeconds
        self.remaining = FocusCategories.openEndedSeconds
        requestNotificationPermission()
    }

    deinit {
        if let token = liveTimerActivity {
            ProcessInfo.processInfo.endActivity(token)
        }
    }

    func applySettings() {
        if isActive {
            let noCoop = Thread.isMainThread ? MainActor.assumeIsolated { SocialStore.shared.activeCoop == nil } : true
            if settings?.countUpTimer ?? true, !isOnBreak, !FocusCategories.isOpenEnded(total: totalTime), noCoop {
                perform("countUp") { core, now in core.convertRunningToOpenEnded(now: now) }
            }
            return
        }
        setIdleTime()
    }

    // MARK: - Display

    var progress: Double { FocusCategories.progress(total: totalTime, remaining: timeRemaining) }

    var timeString: String { FocusCategories.timeString(total: totalTime, remaining: timeRemaining) }

    var pomodoro: PomodoroSession? { pomodoroState }
    var hasActivePomodoro: Bool { pomodoroState != nil }
    var isShowingPomodoroCountdown: Bool { pomodoroState?.showsCountdownInClock == true }
    var pomodoroMenuBarBadge: String? { pomodoroState?.menuBarBadge }

    /// Countdown when a Pomodoro round or scheduled break is actively counting down,
    /// otherwise Focus's continuous count-up elapsed clock.
    var primaryClockText: String {
        if let p = pomodoroState, p.showsCountdownInClock {
            return p.countdownClockText
        }
        return timeString
    }

    var isActive: Bool { core.isActive }
    var isOnBreak: Bool { currentPhase != .work }
    var stoppedAt: Date? { core.isActive ? nil : core.lastEnded?.end }

    var menuBarTimeText: String {
        isRunning ? primaryClockText : "⏸ \(primaryClockText)"
    }

    var currentElapsedSeconds: TimeInterval { core.block?.elapsed(at: Date()) ?? 0 }

    var currentInProgressSession: WorkSession? {
        guard isActive, currentPhase == .work, let start = sessionStartTime else { return nil }
        return WorkSession(
            startTime: start,
            durationMinutes: currentElapsedSeconds / 60.0,
            type: .work,
            label: currentLabel.isEmpty ? nil : currentLabel
        )
    }

    var currentInProgressBreak: WorkSession? {
        guard isActive, isOnBreak, let start = sessionStartTime else { return nil }
        return WorkSession(
            startTime: start,
            durationMinutes: currentElapsedSeconds / 60.0,
            type: .shortBreak,
            label: nil,
            breakKinds: currentBreakKinds.isEmpty ? nil : currentBreakKinds
        )
    }

    // MARK: - Controls

    /// True when the timer was stopped automatically because the user went away
    /// from the Mac, so `ScreenCoach.afterStopQuiet` doesn't block restarting on return.
    private(set) var lastStopWasAutoAway = false
    /// A focus category picked by hand while idle; Start uses it instead of
    /// what Focus would name.
    var labelPickedByHand = false

    /// Start focus without choosing (user, 11/13: "I just start it"). Focus
    /// names it: the last window you were in, if the screen read it as a
    /// focus category in the last 3 min, else your last focus category. The
    /// screen keeps switching it as you go (`screenAutoAlways`).
    func startFocus() {
        if !labelPickedByHand || currentLabel.isEmpty || FocusCategories.isLife(currentLabel) {
            currentLabel = autoLabel()
        }
        labelPickedByHand = false
        start()
    }

    /// Starts (or aligns) a focus countdown ending at `targetEnd` for Focus Together Co-Op sprints.
    func startFocus(until targetEnd: Date) {
        if !labelPickedByHand || currentLabel.isEmpty || FocusCategories.isLife(currentLabel) {
            currentLabel = autoLabel()
        }
        labelPickedByHand = false
        let seconds = max(60, min(4 * 3600, targetEnd.timeIntervalSinceNow.rounded()))
        totalTime = seconds
        lastStopWasAutoAway = false
        cancelPauseGrace()
        perform("coop-start") { core, now in
            core.begin(isBreak: false, label: currentLabel, kinds: [], plannedSeconds: seconds, at: now, now: now)
        }
    }

    func autoLabel() -> String {
        let tags = settings?.tags ?? []
        let focus = Set(tags.filter { !FocusCategories.isLife($0) })
        if let seen = MainActor.assumeIsolated({ ScreenWatcher.shared.recentFocusLabel(in: focus) }) { return seen }
        let last = sessionStore?.sessions.last(where: { $0.isFocus && focus.contains($0.label ?? "") })?.label
        if let last { return last }
        let quick = settings?.quickStartTag ?? ""
        return focus.contains(quick) ? quick : (tags.first { focus.contains($0) } ?? (WorkspaceTaxonomy.active.isLegacyPersonalInstall ? "HW" : "Deep Work"))
    }

    func start() {
        let startingFreshClass = core.block == nil && currentLabel == "Class"
        lastStopWasAutoAway = false
        cancelPauseGrace()
        perform("start") { core, now in
            if core.block != nil { return core.resume(now: now) }
            let planned = (settings?.countUpTimer ?? true) || FocusCategories.isLife(currentLabel)
                ? FocusCategories.openEndedSeconds
                : totalTime
            return core.begin(isBreak: false, label: currentLabel, kinds: [], plannedSeconds: planned, at: now, now: now)
        }
        if startingFreshClass, let start = sessionStartTime {
            onManualClassStart?(start)
        }
    }

    func pause() {
        perform("pause") { core, now in core.pause(now: now) }
        if currentPhase == .work && sessionStartTime != nil && !isRunning { startPauseGrace() }
    }

    /// Rename the running block without splitting it (undo of a screen
    /// auto-switch). Focus ↔ focus only, so the countdown stays as it is.
    func relabelRunning(_ label: String, automatic: Bool = false) {
        guard isActive, currentPhase == .work, label != currentLabel else { return }
        let oldLabel = currentLabel
        perform("relabel \(label)") { core, now in core.relabel(label, workSeconds: workDuration, now: now) }
        if var p = pomodoroState, p.category.caseInsensitiveCompare(oldLabel) == .orderedSame, !FocusCategories.isLife(label) {
            p.relabel(to: label)
            setPomodoro(p, publish: true, persist: true)
        }
        if !automatic, label == "Class", let start = sessionStartTime {
            onManualClassStart?(start)
        }
    }

    /// Split the timeline at `date`: whatever was running is saved up to
    /// then, and focus on `label` runs from then. A focus segment under a
    /// minute is relabeled rather than saved.
    func switchTo(_ label: String, at requested: Date = Date(), automatic: Bool = false) {
        lastStopWasAutoAway = false
        AwayPanel.dismissAll()
        cancelPauseGrace()
        perform("switch \(label)", notify: true) { core, now in
            let seconds = pomodoroState != nil ? FocusCategories.openEndedSeconds : workDuration
            return core.switchTo(label, at: requested, workSeconds: seconds, now: now)
        }
        if !automatic, label == "Class", let start = sessionStartTime {
            onManualClassStart?(start)
        }
    }

    /// Hand [from, to) of the running block to `label` (nil = break): the
    /// block is saved up to `from`, the span is logged, and the same
    /// category carries on from `to`.
    func carveOut(from: Date, to: Date, as label: String?) {
        lastStopWasAutoAway = false
        cancelPauseGrace()
        perform("carveOut") { core, now in
            core.carveOut(from: from, to: to, as: label, workSeconds: workDuration, now: now)
        }
    }

    func stop(at date: Date) {
        lastStopWasAutoAway = false
        AwayPanel.dismissAll()
        pomodoroPanel.dismiss()
        if pomodoroState != nil {
            setPomodoro(nil, publish: true, persist: true)
        }
        cancelPauseGrace()
        perform("stop", notify: true, checkOvertime: false) { core, now in core.stop(at: date, now: now) }
    }

    /// Auto-stop a running focus block when the user is away from the Mac.
    /// Stamps the idle state near `date` so remote phone switches still win.
    func stopForAway(at date: Date) {
        if var p = pomodoroState {
            _ = p.tick(now: date, timer: currentPomodoroSnapshot())
            p.markAway(at: date)
            setPomodoro(p, publish: true, persist: true)
        }
        AwayPanel.dismissAll()
        pomodoroPanel.dismiss()
        cancelPauseGrace()
        lastStopWasAutoAway = true
        perform("autoStopAway", notify: false, checkOvertime: false) { core, now in
            core.stopForAway(at: date, now: now)
        }
    }

    func apply(_ command: TimerCommand) {
        lastStopWasAutoAway = false
        perform("command \(command.action.rawValue)", notify: true) { core, now in
            switch command.action {
            case .switchTo:
                guard !command.label.isEmpty else { return [] }
                return core.switchTo(command.label, at: command.createdAt, workSeconds: workDuration,
                                     now: now, id: command.id)
            case .stop:
                return core.stop(at: command.createdAt, now: now)
            case .startBreak:
                return core.startBreak(minutes: command.minutes, label: currentLabel, at: command.createdAt,
                                       now: now, id: command.id)
            }
        }
        if command.action == .switchTo, command.label == "Class", let start = sessionStartTime {
            onManualClassStart?(start)
        }
    }

    enum QuickToggleResult { case started(String), stopped(minutes: Int, label: String) }

    /// One-key start/stop for when opening the popover is too much friction.
    /// Idle or on a break → start focus (keeping a chosen category, else `tag`).
    /// Focus active → stop and save.
    func quickToggle(tag: String) -> QuickToggleResult {
        if currentPhase == .work && isActive {
            let label = currentLabel
            let minutes = Int(currentElapsedSeconds / 60)
            reset()
            return .stopped(minutes: minutes, label: label)
        }
        let keep = (isActive || labelPickedByHand) && !currentLabel.isEmpty && !FocusCategories.isLife(currentLabel)
        let label = keep ? currentLabel : autoLabel()
        labelPickedByHand = false
        switchTo(label)
        return .started(label)
    }

    func toggleRunPause() {
        if isRunning { pause() }
        else if isActive { start() }
    }

    func reset() {
        stop(at: Date())
    }

    func skip() {
        lastStopWasAutoAway = false
        pomodoroPanel.dismiss()
        if pomodoroState != nil {
            setPomodoro(nil, publish: true, persist: true)
        }
        cancelPauseGrace()
        perform("skip", checkOvertime: false) { core, now in core.stop(at: now, now: now) }
    }

    func startManualBreak(minutes: Double, kinds: [BreakKind] = [], at requested: Date = Date()) {
        lastStopWasAutoAway = false
        AwayPanel.dismissAll()
        cancelPauseGrace()
        perform("break", notify: true) { core, now in
            core.startBreak(minutes: minutes, kinds: kinds, label: currentLabel, at: requested, now: now)
        }
    }

    func adjustDuration(by minutes: Double) {
        perform("adjust") { core, now in core.adjustDuration(by: minutes * 60, now: now) }
    }

    func setSessionDuration(_ minutes: Double) {
        guard !isActive else { return }
        totalTime = minutes * 60
        timeRemaining = minutes * 60
    }

    // MARK: - Pomodoro commitments

    /// Starts a timed Pomodoro commitment layered cleanly over continuous count-up
    /// tracking so daily totals and session history stay unbroken.
    func startPomodoro(category: String, plan: PomodoroPlan, includeCurrentElapsed: Bool = false) {
        let trimmed = category.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetCategory = trimmed.isEmpty || FocusCategories.isLife(trimmed) ? autoLabel() : trimmed
        settings?.savePomodoroDefaults(plan)

        let now = Date()
        let initialCredit: TimeInterval
        if includeCurrentElapsed, isActive, !isOnBreak,
           currentLabel.caseInsensitiveCompare(targetCategory) == .orderedSame {
            initialCredit = min(currentElapsedSeconds, max(0, plan.totalFocusSeconds - 60))
        } else {
            initialCredit = 0
        }

        lastStopWasAutoAway = false
        AwayPanel.dismissAll()
        pomodoroPanel.dismiss()
        cancelPauseGrace()

        if isActive, !isOnBreak, currentLabel.caseInsensitiveCompare(targetCategory) == .orderedSame {
            if !isRunning {
                perform("pomodoro-resume-same") { core, now in core.resume(now: now) }
            }
            if !FocusCategories.isOpenEnded(total: totalTime) {
                perform("pomodoro-open-ended") { core, now in core.convertRunningToOpenEnded(now: now) }
            }
        } else {
            perform("pomodoro-start", notify: true) { core, now in
                core.switchTo(targetCategory, at: now, workSeconds: FocusCategories.openEndedSeconds, now: now)
            }
        }

        let session = PomodoroSession(
            category: targetCategory,
            plan: plan,
            initialCompletedFocusSeconds: initialCredit,
            now: now
        )
        setPomodoro(session, publish: true, persist: true)
        SyncLog.event("pomodoroStart", [
            "category": targetCategory,
            "totalMinutes": plan.totalFocusMinutes,
            "intervalMinutes": plan.intervalMinutes,
            "breakMinutes": plan.breakMinutes,
            "includedSeconds": Int(initialCredit),
        ])
    }

    func startPomodoroBreak() {
        guard var p = pomodoroState else {
            startManualBreak(minutes: 0)
            return
        }
        let now = Date()
        pomodoroPanel.dismiss()
        p.beginBreak(now: now)
        setPomodoro(p, publish: true, persist: true)
        // Underlying break stays open-ended in LiveTimerCore so Pomodoro drives the
        // single countdown + corner prompt without duplicate break notifications.
        startManualBreak(minutes: 0, at: now)
    }

    func resumePomodoroWork() {
        guard var p = pomodoroState else { return }
        let now = Date()
        let target = p.category
        pomodoroPanel.dismiss()
        p.resumeWork(now: now)
        setPomodoro(p, publish: true, persist: true)

        lastStopWasAutoAway = false
        AwayPanel.dismissAll()
        cancelPauseGrace()
        if isActive, !isOnBreak, currentLabel.caseInsensitiveCompare(target) == .orderedSame {
            if !isRunning {
                perform("pomodoro-resume-work") { core, now in core.resume(now: now) }
            }
        } else {
            perform("pomodoro-switch-work", notify: true) { core, now in
                core.switchTo(target, at: now, workSeconds: FocusCategories.openEndedSeconds, now: now)
            }
        }
    }

    func skipPomodoroBreak() {
        guard var p = pomodoroState else { return }
        let now = Date()
        let target = p.category
        pomodoroPanel.dismiss()
        p.skipBreak(now: now)
        setPomodoro(p, publish: true, persist: true)

        if !isActive || isOnBreak || currentLabel.caseInsensitiveCompare(target) != .orderedSame {
            lastStopWasAutoAway = false
            AwayPanel.dismissAll()
            cancelPauseGrace()
            perform("pomodoro-skip-break", notify: true) { core, now in
                core.switchTo(target, at: now, workSeconds: FocusCategories.openEndedSeconds, now: now)
            }
        } else if !isRunning {
            start()
        }
    }

    func extendPomodoroInterval(minutes: Int = 5) {
        guard var p = pomodoroState else { return }
        pomodoroPanel.dismiss()
        p.extendWorkInterval(minutes: minutes, now: Date())
        setPomodoro(p, publish: true, persist: true)
    }

    func extendPomodoroBreak(minutes: Int = 2) {
        guard var p = pomodoroState else { return }
        pomodoroPanel.dismiss()
        p.extendBreak(minutes: minutes, now: Date())
        setPomodoro(p, publish: true, persist: true)
    }

    /// Drops the Pomodoro overlay cleanly while leaving the underlying count-up timer running.
    func endPomodoro() {
        pomodoroPanel.dismiss()
        guard pomodoroState != nil else { return }
        setPomodoro(nil, publish: true, persist: true)
        SyncLog.event("pomodoroEnd", [:])
    }

    func finishPomodoroAndKeepCountingUp() {
        endPomodoro()
    }

    func finishPomodoroAndTakeBreak() {
        pomodoroPanel.dismiss()
        setPomodoro(nil, publish: true, persist: true)
        startManualBreak(minutes: 0)
    }

    func finishPomodoroAndStop() {
        pomodoroPanel.dismiss()
        setPomodoro(nil, publish: true, persist: true)
        reset()
    }

    private func currentPomodoroSnapshot() -> PomodoroSession.TimerSnapshot {
        PomodoroSession.TimerSnapshot(
            isActive: isActive,
            isRunning: isRunning,
            isOnBreak: isOnBreak,
            label: currentLabel
        )
    }

    private func setPomodoro(_ next: PomodoroSession?, publish: Bool, persist: Bool) {
        pomodoroState = next
        if persist { savePomodoroCheckpoint() }
        clock.pulse()
        if publish { objectWillChange.send() }
    }

    private func syncPomodoro(at now: Date, fromTick: Bool) {
        guard var p = pomodoroState else { return }
        if p.isStale(at: now) {
            pomodoroPanel.dismiss()
            setPomodoro(nil, publish: true, persist: true)
            return
        }
        let snap = currentPomodoroSnapshot()
        if p.phase == .completed, (!snap.isActive || (!snap.isOnBreak && snap.label.caseInsensitiveCompare(p.category) != .orderedSame)) {
            pomodoroPanel.dismiss()
            setPomodoro(nil, publish: true, persist: true)
            return
        }
        let prevPhase = p.phase
        let prevHold = p.holdReason
        let prevRound = p.roundIndex
        let prevCompletedMin = p.completedFocusMinutes
        let event = p.tick(now: now, timer: snap)
        let structuralChange = p.phase != prevPhase || p.holdReason != prevHold || p.roundIndex != prevRound
        let minuteChanged = p.completedFocusMinutes != prevCompletedMin
        let shouldPersist = structuralChange || !fromTick || now.timeIntervalSince(lastPomodoroPersist) >= 30
        pomodoroState = p
        if shouldPersist { savePomodoroCheckpoint() }
        if structuralChange || minuteChanged {
            objectWillChange.send()
        }
        if let event {
            handlePomodoroEvent(event, session: p)
        }
    }

    private func handlePomodoroEvent(_ event: PomodoroEvent, session: PomodoroSession) {
        if settings?.soundEnabled ?? true { NSSound(named: "Glass")?.play() }
        let tags = settings?.tags ?? []
        let card = PomodoroPrompts.makeCard(event: event, session: session, timer: self, tags: tags)
        pomodoroPanel.show(card, expireAfter: 180)
        SyncLog.event("pomodoroEvent", [
            "category": session.category,
            "phase": session.phase.rawValue,
            "round": session.roundIndex,
            "completedMinutes": session.completedFocusMinutes,
        ])
    }

    private func savePomodoroCheckpoint() {
        lastPomodoroPersist = Date()
        let ud = UserDefaults.standard
        if let p = pomodoroState, let data = try? JSONEncoder().encode(p) {
            ud.set(data, forKey: Self.pomodoroCheckpointKey)
        } else {
            ud.removeObject(forKey: Self.pomodoroCheckpointKey)
        }
    }

    private func restorePomodoroCheckpoint() {
        let ud = UserDefaults.standard
        guard let data = ud.data(forKey: Self.pomodoroCheckpointKey),
              var saved = try? JSONDecoder().decode(PomodoroSession.self, from: data) else { return }
        let now = Date()
        if saved.isStale(at: now) || (!isActive && saved.holdReason != .away) {
            ud.removeObject(forKey: Self.pomodoroCheckpointKey)
            return
        }
        saved.reconcileAfterRelaunch(now: now, timer: currentPomodoroSnapshot())
        setPomodoro(saved, publish: true, persist: true)
    }

    // MARK: - Core

    /// Catch up with what's stored first, so an action is never taken on a
    /// block another device already replaced. `notify`: focus segments this
    /// logs count as finished blocks (the recall prompt).
    private func perform(_ what: String, notify: Bool = false, checkOvertime: Bool = true,
                         _ body: (inout LiveTimerCore, Date) -> [LiveEffect]) {
        let now = Date()
        let fx = core.catchUp(stateSync?.allStates() ?? [], now: now)
        if checkOvertime, core.extendIfNeeded(now: now) { countdownFinished() }
        let local = body(&core, now)
        SyncLog.event("liveAction", ["what": what])
        run(fx, notify: false)
        run(local, notify: notify)
        let ms = Int(Date().timeIntervalSince(now) * 1000)
        if ms >= 30 { SyncLog.event("slowAction", ["what": what, "ms": ms]) }
    }

    private func catchUp(_ states: [LiveState]) {
        let now = Date()
        let before = core.currentState(at: now)
        let fx = core.catchUp(states, now: now)
        guard let after = core.currentState(at: now), before.map({ !Self.same($0, after) }) ?? true else { return }
        lastStopWasAutoAway = false
        SyncLog.event("liveAdopt", TimerStateSync.describe(after))
        run(fx, notify: false)
    }

    private func receive(_ msg: LocalTimerBroadcast.Message) {
        guard let s = msg.state else { return }
        let now = Date()
        if let fx = core.reconcile(s, now: now) {
            lastStopWasAutoAway = false
            SyncLog.event("liveAdoptMp", TimerStateSync.describe(s))
            run(fx, notify: false)
        } else if let mine = core.currentState(at: now), LiveState.precedes(s, mine), let id = stateSync?.deviceID {
            // It's behind: send it ours.
            localBroadcast?.send(.init(deviceID: id, live: mine))
        }
    }

    private func sendCurrent() {
        guard let s = core.currentState(at: Date()), let id = stateSync?.deviceID else { return }
        localBroadcast?.send(.init(deviceID: id, live: s))
    }

    private static func same(_ a: LiveState, _ b: LiveState) -> Bool {
        !LiveState.precedes(a, b) && !LiveState.precedes(b, a)
    }

    private func run(_ fx: [LiveEffect], notify: Bool) {
        for e in fx {
            switch e {
            case .save(let s):
                sessionStore?.addSession(s)
                if notify, s.type == .work { onFocusSegmentSaved?(s) }
            case .publish(let s):
                if let id = stateSync?.deviceID { localBroadcast?.send(.init(deviceID: id, live: s)) }
                stateSync?.publishAsync(s)
            case .clear(let start, let end):
                sessionStore?.clear(start: start, end: end)
            case .fill(let start, let end, let label):
                sessionStore?.fill(start: start, end: end, label: label)
            }
        }
        LiveCheckpoint.saveAsync(core)
        mirror()
    }

    /// Copies the core's block into the published properties.
    private func mirror() {
        let now = Date()
        if let b = core.block {
            let nextPhase: Phase = b.isBreak ? .shortBreak : .work
            if currentPhase != nextPhase { currentPhase = nextPhase }
            if currentLabel != b.label { currentLabel = b.label }
            if currentBreakKinds != b.breakKinds { currentBreakKinds = b.breakKinds }
            if totalTime != b.totalTime { totalTime = b.totalTime }
            let nextRemaining = max(0, b.remaining(at: now))
            if remaining != nextRemaining {
                remaining = nextRemaining
                clock.pulse()
            }
            if sessionStartTime != b.start { sessionStartTime = b.start }
            if isRunning != b.isRunning { isRunning = b.isRunning }
        } else {
            let wasActive = sessionStartTime != nil
            if currentPhase != .work { currentPhase = .work }
            if !currentBreakKinds.isEmpty { currentBreakKinds = [] }
            if sessionStartTime != nil { sessionStartTime = nil }
            if isRunning { isRunning = false }
            if wasActive { setIdleTime() }
        }
        if pauseStartedAt != nil && (isRunning || core.block == nil || currentPhase != .work) { cancelPauseGrace() }
        if isRunning, timer == nil {
            tickCount = 0
            lastClockSecond = -1
            lastClockText = ""
            // Focus is a regular Dock app, so App Nap throttles RunLoop timers to ~10s+
            // whenever the main window is closed/occluded unless an activity token is held.
            if liveTimerActivity == nil {
                liveTimerActivity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep,
                    reason: "Live menu bar timer"
                )
            }
            timer = Timer.publish(every: 0.5, tolerance: 0.05, on: .main, in: .common)
                .autoconnect()
                .sink { [weak self] _ in self?.tick() }
        } else if !isRunning {
            timer?.cancel()
            timer = nil
            if let token = liveTimerActivity {
                ProcessInfo.processInfo.endActivity(token)
                liveTimerActivity = nil
            }
        }
        syncPomodoro(at: now, fromTick: false)
        updateBlocking()
    }

    // MARK: - Pause grace

    private var pauseGraceSeconds: Double {
        Double(max(1, settings?.pauseGraceMinutes ?? 10)) * 60
    }

    private func startPauseGrace() {
        pauseStartedAt = Date()
        pauseRemainingSeconds = pauseGraceSeconds
        pauseStaleSubscription = Timer.publish(every: 1.0, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.tickPauseGrace() }
    }

    private func tickPauseGrace() {
        guard let started = pauseStartedAt else { return }
        let elapsed = Date().timeIntervalSince(started)
        pauseRemainingSeconds = max(0, pauseGraceSeconds - elapsed)
        if pauseRemainingSeconds <= 0 { finalizeStalePause() }
    }

    private func cancelPauseGrace() {
        pauseStaleSubscription?.cancel()
        pauseStaleSubscription = nil
        pauseStartedAt = nil
        pauseRemainingSeconds = 0
    }

    private func finalizeStalePause() {
        cancelPauseGrace()
        guard let b = core.block, !b.isRunning, !b.isBreak else { return }
        perform("pauseGrace") { core, now in core.stop(at: now, now: now) }
        sendStaleEndedNotification()
    }

    private func sendStaleEndedNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Focus"
        content.body = "Paused too long — session ended and saved."
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        )
    }

    // MARK: - Timer logic

    private func tick() {
        let now = Date()
        if !(isFocusRunning && PresenceMonitor.shared.isAway), core.extendIfNeeded(now: now) {
            LiveCheckpoint.save(core)
            countdownFinished()
        }
        guard let b = core.block else { return }
        if totalTime != b.totalTime { totalTime = b.totalTime }
        remaining = max(0, b.remaining(at: now))
        syncPomodoro(at: now, fromTick: true)
        // Timer fires at 2 Hz for low-drift countdown rollover, but views only
        // display whole seconds; suppress duplicate redraws within the same second.
        let sec = Int(now.timeIntervalSince1970)
        let text = primaryClockText
        let needsWallSecond = settings?.menuBarStreak == true
        if text != lastClockText || (needsWallSecond && sec != lastClockSecond) {
            lastClockSecond = sec
            lastClockText = text
            clock.pulse()
        }
        tickCount += 1
        // Live day totals elsewhere read the running block; refreshing them
        // every 30s is plenty.
        if tickCount % 60 == 0 { objectWillChange.send() }
    }

    /// Nothing ends on its own: a finished countdown rolls into overtime and
    /// keeps tracking until the user switches or stops.
    private func countdownFinished() {
        guard let b = core.block else { return }
        totalTime = b.totalTime
        if settings?.soundEnabled ?? true { NSSound(named: "Glass")?.play() }
        if !b.isBreak {
            workSessionsCompleted += 1
            lastCompletedLabel = b.label.isEmpty ? nil : b.label
            completionPanel.show(label: lastCompletedLabel) { [weak self] action in
                guard let self, action == .takeBreak else { return }
                self.startManualBreak(minutes: 0)
            }
        } else {
            let content = UNMutableNotificationContent()
            content.title = "Focus"
            content.body = "Break's up — still tracking it until you switch."
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            )
        }
    }

    private func setIdleTime() {
        totalTime = FocusCategories.isLife(currentLabel) ? FocusCategories.openEndedSeconds : workDuration
        timeRemaining = totalTime
    }

    private func unblockIfNeeded() {
        guard isBlockingActive else { return }
        isBlockingActive = false
        DispatchQueue.global(qos: .userInitiated).async { SiteBlocker.unblockAll() }
    }

    // MARK: - Site blocking

    private func observeSettingsChanges() {
        settingsSubscriptions.removeAll()
        guard let settings else { return }

        settings.$blockedSites
            .dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(800), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reapplyBlockingIfNeeded() }
            .store(in: &settingsSubscriptions)

        settings.$siteBlockingEnabled
            .dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reapplyBlockingIfNeeded() }
            .store(in: &settingsSubscriptions)

        settings.$blockDuringBreaks
            .dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.reapplyBlockingIfNeeded() }
            .store(in: &settingsSubscriptions)
    }

    private func reapplyBlockingIfNeeded() {
        guard isActive else { return }
        if isBlockingActive { isBlockingActive = false }
        updateBlocking()
    }

    /// Shared by the /etc/hosts blocker and the Chrome extension (`BrowserBridge`).
    var shouldBlockSites: Bool {
        guard let settings, settings.siteBlockingEnabled, !settings.blockedSites.isEmpty else { return false }
        return isOnBreak ? (settings.blockDuringBreaks && isActive)
            : isFocusRunning && !FocusCategories.neverBlocks.contains(currentLabel)
    }

    var isFocusRunning: Bool { isActive && !isOnBreak && !FocusCategories.isLife(currentLabel) }

    func updateBlocking() {
        guard let settings else { unblockIfNeeded(); return }
        let shouldBlock = shouldBlockSites
        if shouldBlock && !isBlockingActive {
            isBlockingActive = true
            let domains = settings.blockedSites
            DispatchQueue.global(qos: .userInitiated).async { SiteBlocker.block(domains: domains) }
        } else if !shouldBlock && isBlockingActive {
            unblockIfNeeded()
        }
    }

    // MARK: - Checkpoint

    func saveOnQuit() {
        sessionStore?.flushPendingWrites(recompute: false)
        LiveCheckpoint.save(core)
        savePomodoroCheckpoint()
        UserDefaults.standard.synchronize()
    }

    /// Brings back what was running when Focus last quit or crashed. Elapsed
    /// time includes the time it was closed, as if it had kept running.
    func recoverPartialSession(into store: SessionStore) {
        if let saved = LiveCheckpoint.load() {
            core = saved
        } else if let data = UserDefaults.standard.dictionary(forKey: Self.legacyCheckpointKey),
                  let startEpoch = data["sessionStartTime"] as? Double,
                  let elapsed0 = data["elapsedBeforePause"] as? Double,
                  let total = data["totalTime"] as? Double {
            let now = Date()
            let resume = (data["lastResumeTime"] as? Double).map { Date(timeIntervalSince1970: $0) }
            let isBreak = (data["currentPhase"] as? String ?? "work") != "work"
            core.restoreLegacy(start: Date(timeIntervalSince1970: startEpoch),
                               elapsedBeforePause: elapsed0 + (resume.map { now.timeIntervalSince($0) } ?? 0),
                               totalTime: total, label: data["currentLabel"] as? String ?? "", isBreak: isBreak,
                               kinds: ((data["currentBreakKinds"] as? [String]) ?? []).compactMap(BreakKind.init(rawValue:)),
                               wasRunning: resume != nil, now: now)
            LiveCheckpoint.save(core)
        }
        UserDefaults.standard.removeObject(forKey: Self.legacyCheckpointKey)
        core.deviceID = TimerStateSync.persistedDeviceID()
        _ = core.extendIfNeeded(now: Date())
        mirror()
        restorePomodoroCheckpoint()
    }

    // MARK: - Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }
}
