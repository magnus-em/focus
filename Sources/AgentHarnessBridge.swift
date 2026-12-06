import AppKit
import Combine
import FocusCore
import Foundation

/// Two-way file bridge connecting Focus.app to any frontier AI agent (Gemini 4 Neon via MCP,
/// Claude Code, Codex):
/// - Outgoing (`Focus/agent/snapshot.json`): full structured telemetry exported atomically every 60s
///   and on major state changes (never requires external tools to touch SwiftData directly).
/// - Incoming (`Focus/agent/inbox.jsonl`): idempotently ingests structured debriefs, new fundamentals,
///   life-context updates, and Neon-authored Strategist plans into Focus's stores.
@MainActor
final class AgentHarnessBridge {
    static let shared = AgentHarnessBridge()

    private weak var sessionStore: SessionStore?
    private weak var settings: AppSettings?
    private weak var timerManager: TimerManager?
    private weak var prepStore: PrepStore?

    private var exportTimer: Timer?
    private var inboxTimer: Timer?
    private var exportWork: DispatchWorkItem?
    private var processedIDs: Set<String> = []
    private var started = false
    private let ioQueue = DispatchQueue(label: "focus.agent.harness.io", qos: .utility)

    private static let agentDir: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Focus/agent", isDirectory: true)

    private static let snapshotURL = agentDir.appendingPathComponent("snapshot.json")
    private static let inboxURL = agentDir.appendingPathComponent("inbox.jsonl")
    private static let processedURL = agentDir.appendingPathComponent("processed-ids.json")

    private init() {
        if let data = try? Data(contentsOf: Self.processedURL),
           let saved = try? JSONDecoder().decode([String].self, from: data) {
            processedIDs = Set(saved)
        }
    }

    func start(sessionStore: SessionStore, settings: AppSettings, timerManager: TimerManager, prepStore: PrepStore) {
        self.sessionStore = sessionStore
        self.settings = settings
        self.timerManager = timerManager
        self.prepStore = prepStore
        guard !started else { return }
        started = true

        try? FileManager.default.createDirectory(at: Self.agentDir, withIntermediateDirectories: true)

        ingestInbox()
        exportSnapshot()

        exportTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.exportSnapshot() }
        }
        inboxTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.ingestInbox() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.ingestInbox()
                self?.requestExport()
            }
        }
    }

    func requestExport() {
        exportWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in self?.exportSnapshot() }
        }
        exportWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    // MARK: - Outgoing Snapshot

    func exportSnapshot() {
        guard let sessionStore, let settings, let timerManager, let prepStore else { return }
        let now = Date()
        let cal = Calendar.current
        let strategist = StrategistStore.shared
        let totals = strategist.todayFocusAndAdmin(now: now)

        let dayFmt = DateFormatter()
        dayFmt.calendar = cal
        dayFmt.timeZone = cal.timeZone
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.dateFormat = "yyyy-MM-dd"

        var recent7: [String: Double] = [:]
        let todayStart = cal.startOfDay(for: now)
        for offset in 0..<7 {
            guard let d = cal.date(byAdding: .day, value: -offset, to: todayStart),
                  let next = cal.date(byAdding: .day, value: 1, to: d) else { continue }
            let isToday = offset == 0
            let mins = FocusStats.focusCategoryMinutes(
                sessionStore.sessions,
                live: isToday ? timerManager.currentInProgressSession : nil,
                on: d,
                through: isToday ? now : next,
                lifeTags: FocusCategories.lifeTags
            ).values.reduce(0, +)
            recent7[dayFmt.string(from: d)] = (mins * 10).rounded() / 10
        }

        let liveElapsed: Double = {
            guard timerManager.isActive, let start = timerManager.sessionStartTime else { return 0 }
            return max(0, now.timeIntervalSince(start)) / 60
        }()
        let liveReading = FocusStreakStore.shared.reading.map { r in
            [r.course, r.category, r.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let timerState = AgentHarness.Snapshot.TimerState(
            active: timerManager.isActive,
            onBreak: timerManager.isOnBreak,
            paused: timerManager.isActive && !timerManager.isRunning,
            category: timerManager.isOnBreak ? "Break" : timerManager.currentLabel,
            elapsedMinutes: (liveElapsed * 10).rounded() / 10,
            streakMinutes: FocusStreakStore.shared.minutes,
            bestStreakToday: FocusStreakStore.shared.bestMinutes,
            liveReading: liveReading
        )

        let todaySummary = AgentHarness.Snapshot.TodaySummary(
            day: dayFmt.string(from: now),
            focusMinutes: (totals.focus * 10).rounded() / 10,
            dailyGoalMinutes: Double(settings.dailyGoal) * 60,
            adminMinutes: (totals.admin * 10).rounded() / 10,
            byCategoryMinutes: totals.byCat.mapValues { ($0 * 10).rounded() / 10 },
            topAccomplishments: LiveBriefingStore.shared.snapshot?.topAccomplishments ?? [],
            zeroStudyStreakDays: strategist.zeroStudyStreakDays(now: now),
            recent7DayFocusMinutes: recent7
        )

        let goals: [AgentHarness.Snapshot.GoalStatus] = GoalsStore.shared.active.map { g in
            let done = g.categories.reduce(0.0) { $0 + (totals.byCat[$1] ?? 0) }
            return .init(
                title: g.title,
                why: g.why,
                avoided: g.avoided,
                todayMinutes: (done * 10).rounded() / 10,
                dailyMinimum: g.dailyMinutes,
                weeklyHoursTarget: g.weeklyHours
            )
        }

        let habits = prepStore.habitsSummary
        let weekTrack = Dictionary(uniqueKeysWithValues: prepStore.weeklyTrackMinutes(now: now).map { ($0.key.rawValue, ($0.value * 10).rounded() / 10) })
        let dueSource = prepStore.focusedDueQueue.isEmpty ? prepStore.dueQueue : prepStore.focusedDueQueue
        let dueItems: [AgentHarness.Snapshot.PrepDigest.DueItem] = dueSource.prefix(12).compactMap { st in
            guard let item = prepStore.item(for: st.itemID) else { return nil }
            return .init(
                itemID: item.id,
                title: item.displayTitle,
                track: item.track.rawValue,
                topic: item.topic,
                lastRating: st.lastRating.rawValue,
                failureMode: st.lastFailureMode?.rawValue
            )
        }
        let weakTopics: [String] = ProblemDomain.allCases.flatMap { tr in
            PrepAnalytics.topics(prepStore.reps, track: tr).prefix(3).map {
                "\(tr.rawValue) · \($0.topic) (\(Int(($0.readyShare * 100).rounded()))% ready)"
            }
        }
        let topFM = PrepAnalytics.failureModes(prepStore.reps, days: 30, now: now).prefix(4).map {
            "\($0.mode.rawValue) (\($0.count)×)"
        }
        let recentReps: [AgentHarness.Snapshot.PrepDigest.RecentRep] = prepStore.reps.filter { !$0.unrated }.suffix(15).reversed().map { r in
            .init(
                date: r.date,
                itemID: r.itemID,
                title: r.title,
                track: r.track.rawValue,
                topic: r.topic,
                rating: r.rating.rawValue,
                minutes: r.seconds.map { (($0 / 60) * 10).rounded() / 10 },
                coldUnassisted: r.isColdUnassisted,
                aiAssisted: r.isAIAssisted,
                hintLevel: r.effectiveHintLevel,
                failureMode: r.failureMode?.rawValue,
                notes: r.notes,
                mode: r.mode.rawValue,
                approaches: r.approaches.isEmpty ? nil : r.approaches,
                redoAt: r.redoAt == nil ? nil : prepStore.requestedRedo(for: r.itemID)
            )
        }
        let activeTarget = prepStore.activeTargetList
        let activeTargetSummary: String? = activeTarget.map { list in
            let prog = prepStore.targetProgress(for: list, now: now)
            return "\(list.company) \(list.role): \(prog.paceLine) · \(prog.tier1BasesCold)/\(prog.tier1Total) bases cold, \(prog.tier1SecondDayVerified)/\(prog.tier1Total) 2nd-day verified, \(prog.tier1FollowUpsCoded)/\(prog.tier1FollowUpsTotal) Tier-1 follow-ups coded"
        }
        let todayLoggedReps: [AgentHarness.Snapshot.PrepDigest.RecentRep] = prepStore.todayReps.map { r in
            .init(
                date: r.date,
                itemID: r.itemID,
                title: r.title,
                track: r.track.rawValue,
                topic: r.topic,
                rating: r.rating.rawValue,
                minutes: r.seconds.map { (($0 / 60) * 10).rounded() / 10 },
                coldUnassisted: r.isColdUnassisted,
                aiAssisted: r.isAIAssisted,
                hintLevel: r.effectiveHintLevel,
                failureMode: r.failureMode?.rawValue,
                notes: r.notes,
                mode: r.mode.rawValue,
                approaches: r.approaches.isEmpty ? nil : r.approaches,
                redoAt: r.redoAt == nil ? nil : prepStore.requestedRedo(for: r.itemID)
            )
        }
        let todayDetectedUnlogged: [AgentHarness.Snapshot.PrepDigest.DetectedUnlogged] = prepStore.todayDetectedActivity.map { d in
            .init(
                itemID: d.item.id,
                title: d.item.displayTitle,
                activeMinutes: d.activeMinutes,
                lastSeen: d.lastSeen,
                sourceHint: d.sourceHint
            )
        }

        let prepDigest = AgentHarness.Snapshot.PrepDigest(
            todayMinutes: (prepStore.todayPrepMinutes * 10).rounded() / 10,
            dailyTargetMinutes: prepStore.state.config.dailyTargetMinutes,
            weekTrackMinutes: weekTrack,
            coldUnassistedRate28d: habits.coldRate,
            coldUnassistedCount28d: habits.coldUnassistedCount,
            aiAssistedCount28d: habits.aiAssistedCount,
            assertsFirstRate28d: habits.assertsRate,
            zeroHintRate28d: habits.zeroHintRate,
            activeTargetCompany: activeTarget?.company,
            activeTargetSummary: activeTargetSummary,
            topDueRedos: dueItems,
            weakestTopics: weakTopics,
            topFailureModes: topFM,
            recentReps: recentReps,
            todayLoggedReps: todayLoggedReps,
            todayDetectedUnlogged: todayDetectedUnlogged
        )

        let courses: [AgentHarness.Snapshot.CourseDigest] = CourseHubStore.shared.courses.map { c in
            .init(
                code: c.entry.code,
                name: c.entry.name,
                category: c.entry.category,
                daysUntilExam: c.daysUntilExam,
                nextExamKind: c.nextExam?.kind,
                recentMinutes7d: (c.recentMinutes7d * 10).rounded() / 10,
                openShaky: c.shaky.filter { !$0.isSolid }.prefix(6).map(\.text),
                recommendedAction: c.recommendedAction
            )
        }

        let recStore = RecruitingStore.shared
        let upcomingRec: [String] = recStore.entries.compactMap { e in
            guard let d = e.nextDate, d >= now else { return nil }
            return "\(e.company) (\(e.role)) — \(e.stage.rawValue) on \(d.formatted(date: .abbreviated, time: .shortened))"
        }.prefix(8).map { $0 }
        let recDigest = AgentHarness.Snapshot.RecruitingDigest(
            appliedThisWeek: recStore.stats.appliedThisWeek,
            interviewingCount: recStore.stats.interviewing,
            staleFollowUps: recStore.stats.staleCount,
            upcomingEvents: upcomingRec
        )

        let topDist: [String] = (InsightsStore.shared.summary?.attention.distractors ?? []).prefix(5).map {
            "\($0.name) (\($0.count)×)"
        }

        let snapshot = AgentHarness.Snapshot(
            generatedAt: now,
            timer: timerState,
            today: todaySummary,
            calendar: strategist.calendarWindow,
            lifeContext: strategist.lifeContext,
            northStar: strategist.northStar,
            strategistPlan: strategist.plan,
            goals: goals,
            prep: prepDigest,
            courses: courses,
            recruiting: recDigest,
            topDistractors7d: topDist,
            workingContext: WorkContextStore.shared.agentDigests(at: now)
        )

        let url = Self.snapshotURL
        ioQueue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(snapshot) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    // MARK: - Incoming Inbox Ingestion

    func ingestInbox() {
        guard let text = try? String(contentsOf: Self.inboxURL, encoding: .utf8), !text.isEmpty else { return }
        let commands = AgentHarness.parseInboxLines(text)
        var newlyProcessed = 0

        for cmd in commands {
            guard !processedIDs.contains(cmd.id) else { continue }
            processedIDs.insert(cmd.id)
            newlyProcessed += 1

            switch cmd.kind {
            case .logPrepRep:
                if let payload = cmd.logPrep {
                    prepStore?.ingestAgentRep(payload, at: cmd.at, sourceAgent: cmd.sourceAgent)
                    AutopilotToast.shared.showNotice(
                        title: "Logged from \(cmd.sourceAgent)",
                        detail: "\(payload.title) · \(payload.rating)",
                        accent: .good
                    )
                }
            case .addFundamental:
                if let payload = cmd.addFundamental {
                    _ = prepStore?.ingestAgentFundamental(payload)
                    AutopilotToast.shared.showNotice(
                        title: "Added fundamental",
                        detail: payload.title,
                        accent: .accentColor
                    )
                }
            case .setLifeContext:
                if let payload = cmd.lifeContext {
                    let mode = payload.mode.flatMap(Strategist.LifeMode.init(rawValue:))
                    let energy = payload.energy.flatMap(Strategist.EnergyLevel.init(rawValue:))
                    StrategistStore.shared.updateLifeContext(
                        note: payload.note,
                        mode: mode,
                        energy: energy,
                        untilDate: payload.untilDate,
                        availableMinutesOverride: payload.availableMinutesOverride,
                        triggerAI: false
                    )
                }
            case .publishPlan:
                if let plan = cmd.plan {
                    StrategistStore.shared.applyExternalPlan(plan)
                    AutopilotToast.shared.showNotice(
                        title: "Strategist plan updated",
                        detail: "By \(plan.model) · \(plan.buckets.count) time windows ready",
                        accent: .accentColor
                    )
                }
            case .updateTargetList:
                if let payload = cmd.updateTargetList {
                    prepStore?.ingestTargetListUpdate(payload)
                    AutopilotToast.shared.showNotice(
                        title: "Interview targets updated",
                        detail: "Synced by \(cmd.sourceAgent)",
                        accent: .accentColor
                    )
                }
            case .paintSessions:
                if let payload = cmd.paintSessions {
                    let clearNotes = payload.clearBadNoteTitles ?? []
                    for span in payload.spans {
                        sessionStore?.paint(start: span.start, end: span.end, label: span.label)
                        if span.relabelScreenSpans ?? true {
                            ScreenWatcher.shared.relabelSpansAndNotes(
                                start: span.start, end: span.end,
                                category: span.label, course: span.course,
                                clearBadNoteTitles: clearNotes
                            )
                        }
                    }
                    if !clearNotes.isEmpty && payload.spans.isEmpty {
                        ScreenWatcher.shared.relabelSpansAndNotes(
                            start: Date.distantPast, end: Date.distantFuture,
                            category: nil, course: nil, clearBadNoteTitles: clearNotes
                        )
                    }
                    SocialStore.shared.refreshMyRibbonAndPresence(forceEdge: true)
                    if let dayStr = payload.rewriteDayDate {
                        let f = DateFormatter()
                        f.dateFormat = "yyyy-MM-dd"
                        if let day = f.date(from: dayStr) {
                            CoachDayWorker.shared.ensure(day, force: true)
                        }
                    }
                    SyncLog.event("agentPaintSessions", ["count": payload.spans.count, "agent": cmd.sourceAgent])
                    AutopilotToast.shared.showNotice(
                        title: "Updated today's timeline",
                        detail: payload.note ?? "\(payload.spans.count) blocks repaired",
                        accent: .good
                    )
                }
            case .updateWorkContext:
                if let payload = cmd.updateWorkContext {
                    WorkContextStore.shared.applyAgentUpdate(payload, at: cmd.at)
                }
            }
        }

        if newlyProcessed > 0 {
            let trimmed = Array(processedIDs.suffix(500))
            let url = Self.processedURL
            ioQueue.async {
                if let data = try? JSONEncoder().encode(trimmed) {
                    try? data.write(to: url, options: .atomic)
                }
            }
            requestExport()
        }
    }
}
