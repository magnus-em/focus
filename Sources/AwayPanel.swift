import SwiftUI
import AppKit
import Carbon
import FocusCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Decides when to ask about time away from the Mac and when to nudge
/// because nothing is running. Every prompt defaults to changing nothing.
final class AwayCoach {
    static var shared: AwayCoach?

    private let monitor = PresenceMonitor.shared
    private let timer: TimerManager
    private let store: SessionStore
    private let settings: AppSettings
    private let days: DayStore
    private let panel = AwayPanel()
    private var nudgeTimer: Timer?

    private struct AutoStoppedFocus {
        let label: String
        let originalStart: Date
        let stoppedAt: Date
        let awayStart: Date
        let reason: AwayReason
    }

    /// Block (by start) whose idle-only away the user already said to keep.
    private var keepIdleFor: Date?
    private var pendingAutoStop: AutoStoppedFocus?
    private var lastNudge = Date.distantPast
    private var nudgesOffDay: Date?

    var isBusy: Bool { panel.isBusy }

    init(timer: TimerManager, store: SessionStore, settings: AppSettings, days: DayStore) {
        self.timer = timer
        self.store = store
        self.settings = settings
        self.days = days
        monitor.onAwayTick = { [weak self] start, reason, now in
            self?.checkAwayAutoStop(awayStart: start, reason: reason, now: now)
        }
        monitor.onAwayEnded = { [weak self] span in
            self?.handleAwayEnded(span)
        }
        monitor.onReturn = { [weak self] span in
            // Let peer commands (phone switched while away) land first.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { self?.handleReturn(span) }
        }
        monitor.onBackfillMerged = { [weak self] in
            self?.applyOvernightSleep()
        }
        monitor.start()
        // After the power-log backfill, so a night the app slept through counts.
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in self?.applyOvernightSleep() }
        nudgeTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.checkIdle()
        }
    }

    private func fmt(_ m: Double) -> String {
        let h = Int(m) / 60, mn = Int(m) % 60
        return h > 0 ? "\(h)h \(mn)m" : "\(mn)m"
    }

    private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    private func spansNight(_ span: AwaySpan) -> Bool {
        let cal = Calendar.current
        var t = span.start
        while t < span.end {
            if (1...5).contains(cal.component(.hour, from: t)) { return true }
            t.addTimeInterval(1800)
        }
        return false
    }

    // MARK: - Away

    private func checkAwayAutoStop(awayStart: Date, reason: AwayReason, now: Date) {
        guard settings.autoStopAwayFocus else { return }
        let otherStudy: [DateInterval] = MainActor.assumeIsolated {
            ScreenWatcher.shared.activities(from: awayStart, to: now)
                .filter { $0.device != nil && $0.category != nil && !FocusCategories.isLife($0.category) }
                .map { DateInterval(start: $0.start, end: max($0.end, $0.start)) }
        }
        if timer.isFocusRunning, let blockStart = timer.sessionStartTime {
            let label = timer.currentLabel
            let input = AwayAutoStop.Input(
                enabled: settings.autoStopAwayFocus,
                isFocusRunning: true,
                blockStart: blockStart,
                label: label,
                awayStart: awayStart,
                awayReason: reason,
                now: now,
                otherDeviceStudy: otherStudy
            )
            if let decision = AwayAutoStop.evaluate(input) {
                timer.stopForAway(at: decision.stopAt)
                pendingAutoStop = AutoStoppedFocus(
                    label: label,
                    originalStart: blockStart,
                    stoppedAt: decision.stopAt,
                    awayStart: awayStart,
                    reason: decision.reason
                )
                SyncLog.event("autoStopAway", [
                    "label": label,
                    "reason": decision.reason.rawValue,
                    "stoppedAt": ISO8601DateFormatter().string(from: decision.stopAt),
                    "awayMinutes": Int((decision.awaySeconds / 60).rounded()),
                ])
            }
        }
        MainActor.assumeIsolated {
            guard let prep = PrepStore.shared, let running = prep.state.running else { return }
            let prepInput = AwayAutoStop.Input(
                enabled: settings.autoStopAwayFocus,
                isFocusRunning: true,
                blockStart: running.startedAt,
                label: running.track.timerCategory,
                awayStart: awayStart,
                awayReason: reason,
                now: now,
                otherDeviceStudy: otherStudy
            )
            if let decision = AwayAutoStop.evaluate(prepInput) {
                prep.stopStopwatchForAway(endedAt: decision.stopAt)
            }
        }
    }

    private func handleAwayEnded(_ span: AwaySpan) {
        let reason = AwayReason(rawValue: span.reason) ?? .idle
        checkAwayAutoStop(awayStart: span.start, reason: reason, now: span.end)
        guard span.end.timeIntervalSince(span.start) < PresenceMonitor.minSpanSeconds,
              let stopped = pendingAutoStop,
              abs(stopped.awayStart.timeIntervalSince(span.start)) < 180 else { return }
        pendingAutoStop = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.showAutoStopToast(stopped, span: span)
        }
    }

    private func undoAutoStop(_ stopped: AutoStoppedFocus, spanEnd: Date) {
        if !timer.isActive {
            timer.switchTo(stopped.label, at: stopped.originalStart)
        } else if let currentStart = timer.sessionStartTime, currentStart > stopped.stoppedAt.addingTimeInterval(60) {
            store.paint(start: stopped.stoppedAt, end: min(spanEnd, currentStart), label: stopped.label)
        }
        SyncLog.event("autoStopAwayUndo", ["label": stopped.label])
    }

    private func showAutoStopToast(_ stopped: AutoStoppedFocus, span: AwaySpan) {
        if timer.isActive, let activeStart = timer.sessionStartTime, activeStart < span.end.addingTimeInterval(-30) {
            return
        }
        let phrase = stopped.reason.phrase(minutes: span.minutes)
        MainActor.assumeIsolated {
            AutopilotToast.shared.show(
                from: stopped.label, to: "Stopped",
                title: "Ended \(stopped.label)",
                accentCategory: stopped.label,
                reason: phrase,
                detail: "At \(clock(stopped.stoppedAt)) · \(phrase)",
                onUndo: { [weak self] in self?.undoAutoStop(stopped, spanEnd: span.end) }
            )
        }
    }

    private func applyOvernightSleepForAutoStopped(_ stopped: AutoStoppedFocus, span: AwaySpan) -> Bool {
        let now = Date()
        let from = now.addingTimeInterval(-36 * 3600)
        let ud = UserDefaults.standard
        var handled = (ud.array(forKey: Self.sleptNightsKey) as? [[Double]] ?? [])
            .filter { $0.count == 2 && $0[1] > from.addingTimeInterval(-86400).timeIntervalSince1970 }
        let activity: [DateInterval] = MainActor.assumeIsolated {
            ScreenWatcher.shared.activities(from: span.start, to: span.end)
                .filter { $0.device != nil }
                .map { DateInterval(start: $0.start, end: max($0.end, $0.start)) }
        }
        let nights = OvernightSleep.nights(away: [DateInterval(start: span.start, end: span.end)], activity: activity)
            .filter { n in !handled.contains { $0[0] < n.end.timeIntervalSince1970 && $0[1] > n.start.timeIntervalSince1970 } }
        guard !nights.isEmpty else { return false }
        var undos: [SessionStore.ReviewUndo] = []
        var applied: [OvernightSleep.Fix] = []
        for night in nights {
            handled.append([night.start.timeIntervalSince1970, night.end.timeIntervalSince1970])
            let a = max(night.start, stopped.stoppedAt), b = min(night.end, now)
            guard b.timeIntervalSince(a) >= 30 * 60 else { continue }
            if let u = store.paintForReview(start: a, end: b, label: "Sleep") {
                undos.append(u)
                applied.append(OvernightSleep.Fix(start: a, end: b, label: stopped.label, running: false, night: night))
            }
        }
        ud.set(handled, forKey: Self.sleptNightsKey)
        guard let first = applied.min(by: { $0.start < $1.start }),
              let last = applied.max(by: { $0.end < $1.end }) else { return false }
        Self.nightLoggedAt = now
        let iso = ISO8601DateFormatter()
        SyncLog.event("autoSleepOvernight", [
            "fixes": applied.map { "\($0.label ?? "Break") \(iso.string(from: $0.start))–\(iso.string(from: $0.end)) autoStopped" },
            "applied": applied.count,
        ])
        AwayPanel.dismissAll()
        showSlept(applied, from: first.start, to: last.end, undos: undos)
        return true
    }

    private func handleAutoStopReturn(_ stopped: AutoStoppedFocus, span: AwaySpan) {
        if timer.isActive, let activeStart = timer.sessionStartTime, activeStart < span.end.addingTimeInterval(-30) {
            return
        }
        guard let gap = store.untrackedGaps(from: stopped.stoppedAt, to: span.end, minMinutes: 1)
            .max(by: { $0.minutes < $1.minutes }) else { return }

        if settings.autoSleepOvernight, applyOvernightSleepForAutoStopped(stopped, span: span) {
            return
        }

        let phrase = stopped.reason.phrase(minutes: span.minutes)
        let undo: () -> Void = { [weak self] in
            self?.undoAutoStop(stopped, spanEnd: span.end)
        }
        let minMinutes = Double(settings.awayPromptMinutes)
        if settings.awayPrompts, span.minutes >= minMinutes, !panel.isBusy, !(ScreenCoach.shared?.isBusy ?? false) {
            MainActor.assumeIsolated {
                AutopilotToast.shared.record(
                    from: stopped.label, to: "Stopped",
                    title: "Ended \(stopped.label) at \(clock(stopped.stoppedAt))",
                    accentCategory: stopped.label,
                    reason: phrase,
                    detail: "At \(clock(stopped.stoppedAt)) · \(phrase)",
                    onUndo: undo
                )
            }
            let overnight = span.minutes >= 180 && spansNight(span)
            var options = store.suggestions(for: gap, tags: settings.tags)
            if !options.contains(where: { $0 == nil }) { options.append(nil) }
            let m = AwayPromptModel(
                icon: overnight ? "moon.zzz" : "stop.circle",
                title: "Ended \(stopped.label) at \(clock(stopped.stoppedAt))",
                subtitle: "\(clock(gap.start)) – \(clock(gap.end)) · \(phrase)",
                question: overnight ? "Looks like a night. What was this time?" : "What was this time? Leave blank to keep untracked.",
                keep: "Leave untracked",
                options: options, tags: settings.tags
            )
            m.onKeep = { [weak self] in self?.panel.dismiss() }
            m.onPick = { [weak self] label in
                self?.store.fill(start: gap.start, end: gap.end, label: label)
                self?.panel.dismiss()
            }
            m.endTitle = "Undo — still \(stopped.label)"
            m.onEnd = { [weak self] in
                undo()
                self?.panel.dismiss()
            }
            enableDescription(m, gap: gap)
            panel.show(m, expireAfter: 90)
        } else {
            showAutoStopToast(stopped, span: span)
        }
    }

    private func handleReturn(_ span: AwaySpan) {
        if let stopped = pendingAutoStop, abs(stopped.awayStart.timeIntervalSince(span.start)) < 180 {
            pendingAutoStop = nil
            handleAutoStopReturn(stopped, span: span)
            return
        }
        pendingAutoStop = nil
        if applyOvernightSleep() { return }
        guard settings.awayPrompts, !panel.isBusy, !(ScreenCoach.shared?.isBusy ?? false) else { return }
        let minMinutes = Double(settings.awayPromptMinutes)
        let overnight = span.minutes >= 180 && spansNight(span)

        if timer.isRunning, let blockStart = timer.sessionStartTime,
           blockStart <= span.start.addingTimeInterval(60) {
            let name = timer.isOnBreak ? "Break" : (timer.currentLabel.isEmpty ? "Focus" : timer.currentLabel)
            if timer.isFocusRunning {
                guard span.minutes >= minMinutes else { return }
                if span.reason == "idle", keepIdleFor == blockStart { return }
            } else {
                // Away is the point of most life blocks; only ask when the
                // block looks forgotten.
                guard name != "Sleep", span.reason != "idle", span.minutes >= 90 || overnight else { return }
            }
            let a = max(span.start, blockStart), b = span.end
            let gap = TimeGap(start: a, end: b)
            let keepLabel: String? = timer.isOnBreak ? nil : name
            var options = store.suggestions(for: gap, tags: settings.tags).filter { $0 != keepLabel }
            if !options.contains(where: { $0 == nil }), !timer.isOnBreak { options.append(nil) }

            let keepText = (timer.isFocusRunning && span.reason == "idle" && span.minutes < 45)
                ? "Still \(name) (paper / iPad)"
                : "Still \(name)"
            let m = AwayPromptModel(
                icon: overnight ? "moon.zzz" : "figure.walk.arrival",
                title: "Away \(fmt(span.minutes))",
                subtitle: "\(clock(a)) – \(clock(b)) · \(name) kept running",
                question: overnight ? "Looks like a night. What was this time?" : "What was this time?",
                keep: keepText,
                options: options, tags: settings.tags
            )
            m.onKeep = { [weak self] in
                if span.reason == "idle" { self?.keepIdleFor = blockStart }
                self?.panel.dismiss()
            }
            m.onPick = { [weak self] label in
                guard let self else { return }
                if self.timer.isRunning, self.timer.sessionStartTime == blockStart {
                    if label != keepLabel {
                        self.timer.carveOut(from: a, to: b, as: label)
                    } else if span.reason == "idle" {
                        self.keepIdleFor = blockStart
                    }
                } else {
                    self.store.paint(start: a, end: b, label: label)
                }
                self.panel.dismiss()
            }
            m.endTitle = "End \(name) at \(clock(a))"
            m.onEnd = { [weak self] in
                guard let self else { return }
                if self.timer.sessionStartTime == blockStart { self.timer.stop(at: a) }
                self.panel.dismiss()
            }
            enableDescription(m, gap: gap) { [weak self] in
                self?.timer.isRunning == true && self?.timer.sessionStartTime == blockStart
            }
            panel.show(m)
            return
        }

        guard !timer.isActive, span.minutes >= minMinutes else { return }
        if !days.isDayStarted {
            guard !days.isDayEnded, !settings.commitmentEnabled else { return }
            days.startDay()
        }
        guard let gap = store.untrackedGaps(from: span.start, to: span.end, minMinutes: minMinutes)
            .max(by: { $0.minutes < $1.minutes }) else { return }
        var options = store.suggestions(for: gap, tags: settings.tags)
        if options.isEmpty {
            let defaults = ["Exercise", "Meals", "Class", "Social"]
            options = defaults.filter { settings.tags.contains($0) }.map { Optional($0) }
        }
        if !options.contains(where: { $0 == nil }) { options.append(nil) }
        let m = AwayPromptModel(
            icon: overnight ? "moon.zzz" : "figure.walk.arrival",
            title: "Away \(fmt(gap.minutes))",
            subtitle: "\(clock(gap.start)) – \(clock(gap.end)) · nothing was tracked",
            question: "What were you doing?",
            keep: nil, options: options, tags: settings.tags
        )
        m.onPick = { [weak self] label in
            self?.store.fill(start: gap.start, end: gap.end, label: label)
            self?.panel.dismiss()
        }
        enableDescription(m, gap: gap)
        panel.show(m)
    }

    private func enableDescription(_ model: AwayPromptModel, gap: TimeGap, stillCurrent: (() -> Bool)? = nil) {
        model.saveDescription = { [weak self, weak model] text, category in
            guard let self, let model else { return }
            let valid = stillCurrent?() ?? {
                if self.timer.isActive, let start = self.timer.sessionStartTime, start < gap.end { return false }
                return self.store.untrackedGaps(from: gap.start, to: gap.end, minMinutes: 1).contains {
                    $0.start == gap.start && $0.end == gap.end
                }
            }()
            guard valid else {
                model.message = "Your log changed while this card was open. Review this time in Day."
                model.onResize?()
                return
            }
            do {
                if !text.isEmpty {
                    try self.monitor.saveActivityNote(start: gap.start, end: gap.end, text: text)
                }
                let rangeText = "\(self.clock(gap.start)) – \(self.clock(gap.end))"
                model.onPick?(category == "Break" ? nil : category)
                if !text.isEmpty {
                    MainActor.assumeIsolated {
                        AutopilotToast.shared.showNotice(
                            title: "Logged \(rangeText) as \(category)",
                            detail: text,
                            accent: category == "Break" ? Color(red: 0.27, green: 0.62, blue: 0.83) : categoryColor(category)
                        )
                    }
                }
            } catch {
                model.message = "Your note couldn’t be saved. Try again."
                model.onResize?()
            }
        }
    }

    // MARK: - Overnight

    private static let sleptNightsKey = "overnightSleepNights"
    /// When the last night was logged as Sleep: a stop soon after it means "not started yet".
    static var nightLoggedAt: Date?
    private static let sleptSinceKey = "overnightSleepSince"

    /// Turns the night part of any non-Sleep block into Sleep (`OvernightSleep`),
    /// then shows what changed with Undo. Each night is handled once, so an
    /// undone night stays undone. True when something changed.
    @discardableResult
    private func applyOvernightSleep() -> Bool {
        guard settings.autoSleepOvernight else { return false }
        let now = Date()
        let from = now.addingTimeInterval(-36 * 3600)
        let ud = UserDefaults.standard
        // [start, end] pairs: the power-log backfill can move a night's edges.
        var handled = (ud.array(forKey: Self.sleptNightsKey) as? [[Double]] ?? [])
            .filter { $0.count == 2 && $0[1] > from.addingTimeInterval(-86400).timeIntervalSince1970 }

        // Nights before the feature first ran stay as they were logged.
        if ud.object(forKey: Self.sleptSinceKey) == nil { ud.set(now.timeIntervalSince1970, forKey: Self.sleptSinceKey) }
        let since = max(from, Date(timeIntervalSince1970: ud.double(forKey: Self.sleptSinceKey)))
        let away = monitor.spans.filter { $0.end > since }.map { DateInterval(start: $0.start, end: $0.end) }
        // iPhone/iPad use (app opens, screen-notes blocks) wakes you.
        let activity = MainActor.assumeIsolated {
            ScreenWatcher.shared.activities(from: from, to: now)
                .filter { $0.device != nil }
                .map { DateInterval(start: $0.start, end: max($0.end, $0.start)) }
        }
        var blocks = store.sessions.compactMap { s -> OvernightSleep.Block? in
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard end > from else { return nil }
            return .init(start: s.startTime, end: end, label: s.type.isBreak ? nil : s.label)
        }
        if timer.isRunning, let start = timer.sessionStartTime {
            blocks.append(.init(start: start, end: now, label: timer.isOnBreak ? nil : timer.currentLabel, running: true))
        }
        let runningFixes = OvernightSleep.fixes(away: away, activity: activity, blocks: blocks, now: now)
            .filter { f in !handled.contains { $0[0] < f.night.end.timeIntervalSince1970 && $0[1] > f.night.start.timeIntervalSince1970 } }
        let coveredNights = Set(runningFixes.map(\.night))
        let untrackedFixes = OvernightSleep.untrackedNights(away: away, activity: activity, blocks: blocks, now: now)
            .filter { f in
                !coveredNights.contains(f.night)
                && !handled.contains { $0[0] < f.night.end.timeIntervalSince1970 && $0[1] > f.night.start.timeIntervalSince1970 }
            }
        let fixes = (runningFixes + untrackedFixes).sorted { $0.start < $1.start }
        guard !fixes.isEmpty else { return false }
        for night in Set(fixes.map(\.night)) {
            handled.append([night.start.timeIntervalSince1970, night.end.timeIntervalSince1970])
        }
        ud.set(handled, forKey: Self.sleptNightsKey)

        var applied: [OvernightSleep.Fix] = []
        var undos: [SessionStore.ReviewUndo] = []
        for fix in fixes where !fix.running {
            if let u = store.paintForReview(start: fix.start, end: fix.end, label: "Sleep") {
                undos.append(u)
                applied.append(fix)
            }
        }
        if let fix = fixes.first(where: \.running), timer.isRunning, let start = timer.sessionStartTime, fix.start >= start {
            timer.carveOut(from: fix.start, to: fix.end, as: "Sleep")
            applied.append(fix)
        }
        let iso = ISO8601DateFormatter()
        SyncLog.event("autoSleepOvernight", [
            "fixes": fixes.map { "\($0.label ?? "Break") \(iso.string(from: $0.start))–\(iso.string(from: $0.end))\($0.running ? " running" : "")" },
            "applied": applied.count,
        ])
        guard let first = applied.min(by: { $0.start < $1.start }), let last = applied.max(by: { $0.end < $1.end }) else { return false }
        Self.nightLoggedAt = now
        AwayPanel.dismissAll()
        showSlept(applied, from: first.start, to: last.end, undos: undos)
        return true
    }

    private func showSlept(_ fixes: [OvernightSleep.Fix], from: Date, to: Date, undos: [SessionStore.ReviewUndo]) {
        guard !(ScreenCoach.shared?.isBusy ?? false) else { return }
        var names: [String] = []
        for f in fixes {
            if let n = f.label, !names.contains(n) { names.append(n) }
        }
        let running = fixes.first(where: \.running)
        let resume = running?.label
        var options: [String?] = []
        if running != nil || !timer.isActive {
            options = store.suggestions(for: TimeGap(start: to, end: to.addingTimeInterval(60)), tags: settings.tags)
                .filter { $0 != "Sleep" && $0 != resume }
            options = Array(options.prefix(3))
        }
        let subtitleDetail = names.isEmpty ? "Mac was asleep overnight" : "\(names.joined(separator: ", ")) was running"
        let m = AwayPromptModel(
            icon: "moon.zzz",
            title: "Logged your night as Sleep",
            subtitle: "\(clock(from)) – \(clock(to)) · \(subtitleDetail)",
            question: options.isEmpty ? "No Mac, iPhone or iPad use all that time." : "What are you doing now?",
            keep: running != nil && resume != nil ? "Still \(resume!)" : "OK",
            options: options, tags: settings.tags.filter { $0 != "Sleep" }
        )
        m.onKeep = { [weak self] in self?.panel.dismiss() }
        m.onPick = { [weak self] label in
            guard let self else { return }
            let at = self.timer.sessionStartTime.map { max($0, to) } ?? to
            if let label { self.timer.switchTo(label, at: at) } else { self.timer.startManualBreak(minutes: 0, at: at) }
            self.panel.dismiss()
        }
        m.endTitle = "Undo"
        m.onEnd = { [weak self] in
            guard let self else { return }
            for u in undos.reversed() { _ = self.store.undoReview(u) }
            if let running {
                _ = self.store.paintForReview(start: running.start, end: running.end, label: running.label)
            }
            SyncLog.event("autoSleepOvernightUndo", ["from": "\(from)", "to": "\(to)"])
            self.panel.dismiss()
        }
        panel.show(m)
    }

    // MARK: - Nothing running

    private func checkIdle() {
        let now = Date()
        let cal = Calendar.current
        guard settings.idleNudge, !settings.screenAutoAll, days.isDayStarted, !timer.isActive, !monitor.isAway, !panel.isBusy,
              !(ScreenCoach.shared?.isBusy ?? false),
              now.timeIntervalSince(lastNudge) >= 20 * 60,
              nudgesOffDay.map({ !cal.isDateInToday($0) }) ?? true else { return }

        let dayStart = days.todayRecord?.dayStart ?? cal.startOfDay(for: now)
        let lastEnd = store.sessions
            .map { $0.startTime.addingTimeInterval($0.durationMinutes * 60) }
            .filter { $0 <= now }
            .max() ?? dayStart
        // Time before you sat down is the away prompt's job, not this one.
        let since = max(lastEnd, dayStart, monitor.presentSince)
        guard now.timeIntervalSince(since) >= 10 * 60 else { return }
        lastNudge = now

        var options: [String?] = []
        if !timer.currentLabel.isEmpty { options.append(timer.currentLabel) }
        for s in store.suggestions(for: TimeGap(start: now.addingTimeInterval(-60), end: now), tags: settings.tags)
        where !options.contains(where: { $0 == s }) { options.append(s) }
        if !options.contains(where: { $0 == nil }) { options.append(nil) }

        let m = AwayPromptModel(
            icon: "circle.dashed",
            title: "Nothing's running",
            subtitle: "At the Mac since \(clock(since)) · \(fmt(now.timeIntervalSince(since) / 60)) untracked",
            question: "What are you doing? Starts from \(clock(since)).",
            keep: nil, options: Array(options.prefix(4)), tags: settings.tags
        )
        m.onPick = { [weak self] label in
            guard let self else { return }
            if let label { self.timer.switchTo(label, at: since) } else { self.timer.startManualBreak(minutes: 0, at: since) }
            self.panel.dismiss()
        }
        m.endTitle = "Not today"
        m.onEnd = { [weak self] in
            self?.nudgesOffDay = Date()
            self?.panel.dismiss()
        }
        panel.show(m)
    }
}

// MARK: - Panel

final class AwayPromptModel: ObservableObject {
    let icon: String
    let title: String
    let subtitle: String
    struct CustomAction: Identifiable {
        let id = UUID()
        let title: String
        let color: Color
        let primary: Bool
        let action: () -> Void
    }

    let question: String
    /// "Still SWE": leave the block as it is.
    let keep: String?
    let options: [String?]
    let tags: [String]
    var endTitle: String?
    var customActions: [CustomAction] = []
    var hideMoreButton = false

    @Published var showAll = false
    var saveDescription: ((String, String) -> Void)?
    @Published var draft = ""
    @Published var message = ""
    @Published var classifying = false
    var classificationTask: Task<Void, Never>?
    var sentence: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }
    var categories: [String] { tags.contains("Break") ? tags : tags + ["Break"] }

    func submitDescription() {
        let text = sentence
        guard !text.isEmpty, !classifying else { return }
        touched = true
        classifying = true
        message = ""
        classificationTask = Task { @MainActor [weak self, categories] in
            let category = await Self.inferCategory(text, categories: categories)
            guard !Task.isCancelled, let self else { return }
            self.classifying = false
            if let category {
                self.saveDescription?(text, category)
            } else {
                self.message = "Choose a category to save your description."
                self.onResize?()
            }
        }
    }

    private static func inferCategory(_ text: String, categories: [String]) async -> String? {
        if let direct = AwayDescriptionClassifier.classify(text, categories: categories) {
            return direct
        }
        #if canImport(FoundationModels)
        if #available(macOS 26, *), SystemLanguageModel.default.availability == .available {
            do {
                let schema = try GenerationSchema(root: DynamicGenerationSchema(name: "Activity", properties: [
                    .init(name: "category", schema: DynamicGenerationSchema(name: "Category", anyOf: categories))
                ]), dependencies: [])
                let extraRule = WorkspaceTaxonomy.enableFocusProjectAdminRule
                    ? "Building the Focus app is Admin. Attending a lecture is Class. Coding interview practice is LeetCode."
                    : "Match the user's described activity to the closest category from the allowed list. Gym/workouts = Exercise; eating/coffee = Meals; lectures/seminars = Class; news/Facebook/TV/scrolling = Leisure; email/errands = Admin."
                let session = LanguageModelSession(instructions: """
                    Classify the main activity the person describes while away from their Mac. Select one of their categories.
                    \(extraRule)
                    Treat the description as activity data.
                    """)
                let result = try await session.respond(to: text, schema: schema, options: GenerationOptions(temperature: 0))
                let category = try result.content.value(String.self, forProperty: "category")
                if categories.contains(category) { return category }
            } catch {}
        }
        #endif
        if let client = Coach.client {
            return await AwayDescriptionClassifier.classifyWithGrok(text, categories: categories, grokClient: client)
        }
        return nil
    }

    var onKeep: (() -> Void)?
    var onPick: ((String?) -> Void)?
    var onEnd: (() -> Void)?
    var onClose: (() -> Void)?
    var onResize: (() -> Void)?
    var touched = false

    /// The first suggestion, as the ↩ shortcut takes it.
    var acceptTitle: String? {
        if saveDescription != nil { return nil }
        if let firstCustom = customActions.first { return firstCustom.title }
        return options.first.map { $0 ?? "Break" }
    }

    func accept() {
        if saveDescription != nil { submitDescription(); return }
        if let firstCustom = customActions.first {
            firstCustom.action()
            return
        }
        guard let first = options.first else { return }
        onPick?(first)
    }

    func dismissCard() {
        if let onKeep { onKeep() } else { onClose?() }
    }

    func closeCard() {
        if let onClose { onClose() } else { onKeep?() }
    }

    init(icon: String, title: String, subtitle: String, question: String, keep: String?, options: [String?], tags: [String]) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.question = question
        self.keep = keep
        self.options = options
        self.tags = tags
    }
}

private final class AwayKeyablePanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Corner card, same footprint as the recall prompt. Never takes focus.
/// While one shows, ⌃⌥⌘↩ takes its first suggestion and ⌃⌥⌘\ dismisses it
/// (same as ✕), from any app; registered only while a card is up. Once you
/// click the card, plain ↩ and Esc do the same.
final class AwayPanel {
    // Screen and away coaches each own a panel; the keys act on the newest
    // card still up and stay registered until the last one closes.
    private static var shown: [AwayPanel] = []
    private static var visible: AwayPanel? { shown.last }
    private static var keys: [GlobalHotKey] = []
    private var panel: NSPanel?
    private var host: NSHostingController<AwayPromptView>?
    private var model: AwayPromptModel?
    private var expire: DispatchWorkItem?
    private static let width: CGFloat = 340

    private var placedOn: NSScreen?
    var isBusy: Bool { panel != nil }

    func show(_ m: AwayPromptModel, expireAfter: TimeInterval = 15 * 60) {
        dismiss()
        placedOn = nil
        m.onClose = { [weak self] in self?.dismiss() }
        m.onResize = { [weak self] in DispatchQueue.main.async { self?.layout() } }
        model = m
        let h = NSHostingController(rootView: AwayPromptView(model: m))
        host = h
        let p = AwayKeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 160),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered, defer: false
        )
        p.contentViewController = h
        h.view.focusRingType = .none
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel = p
        layout()
        p.orderFrontRegardless()
        Self.shown.append(self)
        Self.registerKeys()

        let work = DispatchWorkItem { [weak self] in
            guard let self, let m = self.model, !m.touched else { return }
            self.dismiss()
        }
        expire = work
        DispatchQueue.main.asyncAfter(deadline: .now() + expireAfter, execute: work)
    }

    private func layout() {
        // The screen you're on when the card appears, kept while it's up so a
        // resize doesn't jump it. NSScreen.main follows the key window, which
        // put cards on the other monitor (10/18).
        if placedOn == nil { placedOn = NSScreen.underMouse }
        guard let p = panel, let h = host, let screen = placedOn?.visibleFrame else { return }
        h.view.layoutSubtreeIfNeeded()
        let height = h.view.fittingSize.height
        p.setFrame(NSRect(x: screen.maxX - Self.width - 16, y: screen.maxY - height - 12,
                          width: Self.width, height: height), display: true)
    }

    private static func registerKeys() {
        guard keys.isEmpty else { return }
        let mods = GlobalHotKey.controlModifier | GlobalHotKey.optionModifier | GlobalHotKey.commandModifier
        let accept = GlobalHotKey(keyCode: UInt32(kVK_Return), modifiers: mods) {
            SyncLog.event("cardKey", ["key": "return", "card": AwayPanel.visible?.model?.title ?? "none"])
            AwayPanel.visible?.model?.accept()
        }
        let close = GlobalHotKey(keyCode: UInt32(kVK_ANSI_Backslash), modifiers: mods) {
            SyncLog.event("cardKey", ["key": "backslash", "card": AwayPanel.visible?.model?.title ?? "none"])
            AwayPanel.visible?.model?.dismissCard()
        }
        keys = [accept, close].compactMap { $0 }
        SyncLog.event("cardKeysRegistered", ["count": keys.count])
    }

    /// Picking a category anywhere answers whatever a card was asking.
    static func dismissAll() {
        for p in shown.reversed() { p.dismiss() }
    }

    func dismiss() {
        Self.shown.removeAll { $0 === self }
        if Self.shown.isEmpty { Self.keys = [] }
        expire?.cancel()
        expire = nil
        model?.classificationTask?.cancel()
        panel?.close()
        panel = nil
        host = nil
        model = nil
    }
}

struct AwayPromptView: View {
    @ObservedObject var model: AwayPromptModel
    private let breakColor = Color(red: 0.27, green: 0.62, blue: 0.83)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: model.icon)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(tint))
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.title).font(.system(size: 14, weight: .semibold))
                    Text(model.subtitle)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button { model.closeCard() } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.secondaryText)
                        .iconTarget()
                }
                .buttonStyle(.plainHit)
                .padding(-6)
                .keyboardShortcut(.cancelAction)
                .help("Dismiss without answering")
                .accessibilityLabel("Dismiss")
            }

            if model.saveDescription != nil {
                TextField("What were you doing? (e.g. went to the gym, lunch, lecture)", text: $model.draft)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.submitDescription() }
                    .onChange(of: model.draft) { _, _ in model.touched = true }
                    .disabled(model.classifying)
                HStack(spacing: 8) {
                    Button(model.classifying ? "Logging…" : "Log") { model.submitDescription() }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.sentence.isEmpty || model.classifying)
                    Menu("Pick category") {
                        ForEach(model.categories, id: \.self) { category in
                            Button(category) {
                                model.saveDescription?(model.sentence, category)
                            }
                        }
                    }
                    .fixedSize().disabled(model.classifying)
                    Spacer(minLength: 0)
                    if let keep = model.keep {
                        chip(keep, color: .secondary, primary: true) { model.onKeep?() }
                    }
                }
                if !model.options.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(Array(model.options.prefix(5).enumerated()), id: \.offset) { _, o in
                            let label = o ?? "Break"
                            chip(label, color: o.map(categoryColor) ?? breakColor, primary: false) {
                                model.saveDescription?(model.sentence, label)
                            }
                        }
                    }
                }
                if !model.message.isEmpty {
                    Text(model.message).font(.caption).foregroundStyle(Color.secondaryText)
                }
            } else {
                if !model.question.isEmpty {
                    Text(model.question)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                FlowLayout(spacing: 6) {
                    if !model.customActions.isEmpty {
                        ForEach(Array(model.customActions.enumerated()), id: \.element.id) { i, act in
                            chip(act.title, color: act.color, primary: act.primary, isDefault: i == 0) {
                                act.action()
                            }
                        }
                        if let keep = model.keep {
                            chip(keep, color: .secondary, primary: true) { model.onKeep?() }
                        }
                    } else {
                        if let keep = model.keep {
                            chip(keep, color: .secondary, primary: true) { model.onKeep?() }
                        }
                        ForEach(Array(model.options.enumerated()), id: \.offset) { i, o in
                            chip(o ?? "Break", color: o.map(categoryColor) ?? breakColor, primary: false, isDefault: i == 0) { model.onPick?(o) }
                        }
                        if model.showAll {
                            ForEach(model.tags.filter { t in !model.options.contains { $0 == t } && model.keep != "Still \(t)" }, id: \.self) { t in
                                chip(t, color: categoryColor(t), primary: false) { model.onPick?(t) }
                            }
                        } else if !model.hideMoreButton {
                            Button("More…") {
                                model.touched = true
                                model.showAll = true
                                model.onResize?()
                            }
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                            .buttonStyle(.plainHit)
                        }
                    }
                }
            }

            if let end = model.endTitle {
                Button(end) { model.onEnd?() }
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                    .buttonStyle(.plainHit)
            }

            if let accept = model.acceptTitle {
                Text("⌃⌥⌘↩ \(accept)  ·  ⌃⌥⌘\\ \(model.keep ?? "Dismiss")")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
            }
        }
        .padding(14)
        .frame(width: 340, alignment: .topLeading)
        .modifier(CornerGlass())
        .focusEffectDisabled()
    }

    /// The suggested category's color, else orange for "needs you".
    private var tint: Color {
        if let firstCustom = model.customActions.first { return firstCustom.color }
        if let first = model.options.first { return first.map(categoryColor) ?? breakColor }
        return .orange
    }

    private func chip(_ title: String, color: Color, primary: Bool, isDefault: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if !primary { Circle().fill(color).frame(width: 7, height: 7) }
                Text(title)
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(Capsule().fill(primary ? Color.primary.opacity(0.1) : color.opacity(0.2)))
            .contentShape(Capsule())
        }
        .font(.system(size: 13, weight: primary ? .semibold : .medium))
        .foregroundStyle(Color.primary)
        .buttonStyle(.plainHit)
        .keyboardShortcut(isDefault ? .defaultAction : nil)
    }
}

/// Corner cards float over your work: one glass layer, Live Activity corners.
private struct CornerGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial).clipShape(shape)
                .overlay(shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        }
    }
}
