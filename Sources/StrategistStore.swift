import AppKit
import Combine
import FocusCore
import SwiftUI

/// Multi-horizon Strategist powering both the calm Wake-Up Card and Today's Strategist card.
/// Precomputes a 5-bucket Contingency Ladder (`30m / 60m / 90m / 120m / 240m`) using xAI Grok 4.7
/// (with automatic failover to Claude Opus) before the Mac sleeps, periodically while awake, and on
/// life-context updates — plus seamlessly displays plans published directly by Gemini 4 Neon via MCP.
@MainActor
final class StrategistStore: ObservableObject {
    static let shared = StrategistStore()

    @Published var northStar: Strategist.NorthStar
    @Published var lifeContext: Strategist.LifeContext
    @Published private(set) var calendarWindow: Strategist.CalendarWindow = Strategist.CalendarWindow()
    @Published private(set) var plan: Strategist.ContingencyPlan
    @Published var selectedBudgetMinutes: Int = 90
    @Published private(set) var refreshingAI = false
    @Published private(set) var aiError: String?

    private weak var sessionStore: SessionStore?
    private weak var settings: AppSettings?
    private weak var timerManager: TimerManager?
    private weak var prepStore: PrepStore?
    var openSection: ((DashboardDestination) -> Void)?
    var openZetamac: (() -> Void)?

    private var periodicTimer: Timer?
    private var lastWakeCardAt = Date.distantPast
    private var lastPrecomputeAt = Date.distantPast
    private var started = false

    private static let baseDir: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Focus/strategist", isDirectory: true)

    private static let northStarURL = baseDir.appendingPathComponent("north-star.json")
    private static let lifeContextURL = baseDir.appendingPathComponent("life-context.json")
    private static let planURL = baseDir.appendingPathComponent("plan.json")

    private init() {
        let now = Date()
        let isLegacy = WorkspaceProfileStore.shared.isLegacyPersonalInstall
        let defaultStar: Strategist.NorthStar = isLegacy
            ? Strategist.NorthStar.defaultSeed(now: now)
            : Strategist.NorthStar(
                headline: "Build deep, consistent focus habits",
                targetOutcome: "Protect daily deep work and follow through on what matters most.",
                graduationPlan: "",
                activeSpike: "",
                guardrails: ["Protect unbroken focus stretches before checking messages or feeds."],
                milestones: [],
                updatedAt: now
            )
        let defaultLife: Strategist.LifeContext = isLegacy
            ? Strategist.LifeContext.defaultSeed(now: now)
            : Strategist.LifeContext(updatedAt: now)
        let loadedStar = Self.decode(Strategist.NorthStar.self, from: Self.northStarURL) ?? defaultStar
        let loadedLife = Self.decode(Strategist.LifeContext.self, from: Self.lifeContextURL) ?? defaultLife
        self.northStar = loadedStar
        self.lifeContext = loadedLife
        if let savedPlan = Self.decode(Strategist.ContingencyPlan.self, from: Self.planURL) {
            self.plan = savedPlan
        } else {
            self.plan = Strategist.deterministicPlan(.init(now: now, lifeContext: loadedLife))
        }
        Self.encode(loadedStar, to: Self.northStarURL)
        Self.encode(loadedLife, to: Self.lifeContextURL)
    }

    func start(sessionStore: SessionStore, settings: AppSettings, timerManager: TimerManager, prepStore: PrepStore) {
        self.sessionStore = sessionStore
        self.settings = settings
        self.timerManager = timerManager
        self.prepStore = prepStore
        guard !started else { return }
        started = true

        refreshDeterministic(selectRecommendedBucket: true)
        let todayDoneIDs = Set(prepStore.todayReps.map(\.itemID))
        let hasCompletedStep = !todayDoneIDs.isEmpty && plan.buckets.contains { b in
            b.steps.contains { step in step.itemID.map { todayDoneIDs.contains($0) } ?? false }
        }
        if hasCompletedStep {
            notifyPrepProgressChanged(forceRefresh: true)
        }

        PresenceMonitor.shared.addAwayListener { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshDeterministic(selectRecommendedBucket: false)
                if Date().timeIntervalSince(self.lastPrecomputeAt) > 90 * 60 {
                    await self.refreshAIPlan(reason: "pre-away")
                }
            }
        }

        PresenceMonitor.shared.addReturnListener { [weak self] span in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshDeterministic(selectRecommendedBucket: true)
                guard span.minutes >= 25 else { return }
                let now = Date()
                guard now.timeIntervalSince(self.lastWakeCardAt) >= 45 * 60 else { return }
                try? await Task.sleep(for: .seconds(12))
                guard !PresenceMonitor.shared.isAway,
                      !(AwayCoach.shared?.isBusy ?? false),
                      !(ScreenCoach.shared?.isBusy ?? false),
                      !(self.timerManager?.isFocusRunning ?? false) else { return }
                self.lastWakeCardAt = Date()
                WakeUpCardController.shared.show(awayMinutes: Int(span.minutes.rounded()))
            }
        }

        periodicTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !PresenceMonitor.shared.isAway else { return }
                self.refreshDeterministic(selectRecommendedBucket: false)
                if Date().timeIntervalSince(self.plan.generatedAt) > 3 * 3600 {
                    await self.refreshAIPlan(reason: "periodic")
                }
            }
        }

        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(15))
            guard let self else { return }
            if self.plan.model == "deterministic" || Date().timeIntervalSince(self.plan.generatedAt) > 3 * 3600 {
                await self.refreshAIPlan(reason: "launch")
            }
        }
    }

    var currentBucket: Strategist.BucketPlan? {
        plan.bucket(for: selectedBudgetMinutes)
    }

    func updateLifeContext(note: String, mode: Strategist.LifeMode? = nil,
                           energy: Strategist.EnergyLevel? = nil,
                           untilDate: Date? = nil, availableMinutesOverride: Int? = nil,
                           triggerAI: Bool = true) {
        lifeContext.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let mode { lifeContext.mode = mode }
        if let energy { lifeContext.energy = energy }
        if let untilDate { lifeContext.untilDate = untilDate }
        lifeContext.availableMinutesOverride = availableMinutesOverride
        lifeContext.updatedAt = Date()
        Self.encode(lifeContext, to: Self.lifeContextURL)
        if let override = availableMinutesOverride {
            selectedBudgetMinutes = Strategist.standardBuckets.min { abs($0 - override) < abs($1 - override) } ?? 90
        }
        refreshDeterministic(selectRecommendedBucket: availableMinutesOverride == nil)
        AgentHarnessBridge.shared.requestExport()
        if triggerAI {
            Task { await refreshAIPlan(reason: "life-context") }
        }
    }

    func applyExternalPlan(_ external: Strategist.ContingencyPlan) {
        plan = external
        Self.encode(external, to: Self.planURL)
        AgentHarnessBridge.shared.requestExport()
    }

    func refreshDeterministic(selectRecommendedBucket: Bool) {
        let now = Date()
        calendarWindow = ClassCalendar.shared.nextBusyWindow(from: now)
        if selectRecommendedBucket {
            if let ov = lifeContext.availableMinutesOverride {
                selectedBudgetMinutes = Strategist.standardBuckets.min { abs($0 - ov) < abs($1 - ov) } ?? 90
            } else {
                selectedBudgetMinutes = calendarWindow.recommendedBucketMinutes
            }
        }
        if plan.model == "deterministic" || !Calendar.current.isDateInToday(plan.generatedAt) {
            let det = Strategist.deterministicPlan(buildInputs(now: now))
            plan = det
            Self.encode(det, to: Self.planURL)
        }
    }

    /// Invalidates a stale AI/deterministic plan when a planned problem is logged today
    /// or when the target list / interview date changes, so Today's plan never stays frozen.
    func notifyPrepProgressChanged(loggedItemID: String? = nil, forceRefresh: Bool = false) {
        let now = Date()
        let referencesLogged = loggedItemID.map { id in
            plan.buckets.contains { b in b.steps.contains { $0.itemID == id } }
        } ?? false
        let isStale = forceRefresh
            || referencesLogged
            || plan.model == "deterministic"
            || !Calendar.current.isDateInToday(plan.generatedAt)
        guard isStale else { return }

        let det = Strategist.deterministicPlan(buildInputs(now: now))
        plan = det
        Self.encode(det, to: Self.planURL)
        AgentHarnessBridge.shared.requestExport()

        if !refreshingAI && Date().timeIntervalSince(lastPrecomputeAt) >= 90 {
            Task { @MainActor [weak self] in
                await self?.refreshAIPlan(reason: forceRefresh ? "target-update" : "rep-logged")
            }
        }
    }

    func refreshAIPlan(reason: String) async {
        guard !refreshingAI else { return }
        guard Coach.client != nil || RecallCoach.isConfigured else {
            refreshDeterministic(selectRecommendedBucket: false)
            return
        }
        refreshingAI = true
        aiError = nil
        defer { refreshingAI = false }

        let now = Date()
        calendarWindow = ClassCalendar.shared.nextBusyWindow(from: now)
        let inputs = buildInputs(now: now)
        let prompt = buildAIPrompt(inputs: inputs, reason: reason)

        var lastErr: Error?
        if let client = Coach.client {
            do {
                let model = XAIClient.Model.strong
                let est = XAIClient.estimateUSD(model: model, text: Strategist.system + prompt,
                                                images: 0, maxOutputTokens: 2400, reasoningEffort: "low")
                let reply = try await Coach.budget.run(estimateUSD: est, model: model, purpose: "strategist:\(reason)") {
                    try await client.complete(model: model, system: Strategist.system, text: prompt,
                                              schema: Strategist.schema, reasoningEffort: "low",
                                              maxOutputTokens: 2400, timeout: 120)
                }
                if let parsed = Strategist.parsePlan(reply.json, model: reply.model, at: now) {
                    plan = parsed
                    lastPrecomputeAt = now
                    Self.encode(parsed, to: Self.planURL)
                    AgentHarnessBridge.shared.requestExport()
                    return
                }
            } catch {
                lastErr = error
            }
        }

        if RecallCoach.isConfigured {
            do {
                let reply = try await RecallCoach.insights(system: Strategist.system, user: prompt, schema: Strategist.schema)
                if let parsed = Strategist.parsePlan(reply.json, model: RecallCoach.model, at: now) {
                    plan = parsed
                    lastPrecomputeAt = now
                    Self.encode(parsed, to: Self.planURL)
                    AgentHarnessBridge.shared.requestExport()
                    return
                }
            } catch {
                lastErr = error
            }
        }

        if let err = lastErr {
            aiError = CoachDayWorker.describe(err)
        }
    }

    func launchStep(_ step: Strategist.PlanStep) {
        if step.kind == .breakStep {
            timerManager?.startManualBreak(minutes: Double(step.minutes))
            return
        }
        if step.kind == .calibration {
            timerManager?.switchTo("Quant")
            openZetamac?()
            return
        }
        if step.kind == .agentGrill {
            timerManager?.switchTo(step.category)
            let skill = step.skillName ?? "jane-street-quant"
            let prompt = "Use the \(skill) skill and check my Focus state first. I have \(step.minutes) minutes — run a live zero-hint grill on: \(step.title). (\(step.detail))"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(prompt, forType: .string)
            AutopilotToast.shared.showNotice(
                title: "Neon grill prompt copied",
                detail: "Paste into Antigravity (Neon) — \(step.category) timer is running",
                accent: categoryColor(step.category)
            )
            return
        }
        if let itemID = step.itemID, let prep = prepStore, let item = prep.item(for: itemID) {
            prep.start(item: item)
            if item.supportsVSCode { prep.openStarterInIDE(for: item) }
            openSection?(.prep)
            return
        }
        timerManager?.switchTo(step.category)
        switch step.kind {
        case .coldPrep: openSection?(.prep)
        case .coursework: openSection?(.courses)
        case .recruiting: openSection?(.recruiting)
        default: break
        }
    }

    func copyNeonBriefingPrompt() {
        let win = calendarWindow.summaryLine
        let prompt = "Use the focus-briefing skill to pull my live Focus state. Give me a clear, honest breakdown of what's going on, what I'm avoiding, my Cold-Unassisted % and Focus-Admin ratio, and update my Focus Strategist plan for today (\(win))."
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt, forType: .string)
        AutopilotToast.shared.showNotice(
            title: "Ask Neon prompt copied",
            detail: "Paste in Antigravity (Neon) — Focus MCP connects automatically",
            accent: .accentColor
        )
    }

    func zeroStudyStreakDays(now: Date = Date()) -> Int {
        guard let sessions = sessionStore?.sessions else { return 0 }
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var streak = 0
        for offset in 1...7 {
            guard let d = cal.date(byAdding: .day, value: -offset, to: today),
                  let next = cal.date(byAdding: .day, value: 1, to: d) else { break }
            let mins = FocusStats.focusCategoryMinutes(sessions, live: nil, on: d, through: next, lifeTags: FocusCategories.lifeTags).values.reduce(0, +)
            if mins < 20 { streak += 1 } else { break }
        }
        return streak
    }

    func todayFocusAndAdmin(now: Date = Date()) -> (focus: Double, admin: Double, byCat: [String: Double]) {
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        var byCat: [String: Double] = [:]
        var focus = 0.0
        var admin = 0.0
        for s in sessionStore?.sessions ?? [] {
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard end > start else { continue }
            let clipped = max(0, min(end, now).timeIntervalSince(max(s.startTime, start))) / 60
            guard clipped > 0, s.type == .work, let label = s.label else { continue }
            byCat[label, default: 0] += clipped
            if label == "Admin" { admin += clipped }
            if s.isFocus { focus += clipped }
        }
        if let tm = timerManager, tm.isActive, !tm.isOnBreak, let sStart = tm.sessionStartTime, !tm.currentLabel.isEmpty {
            let clipped = max(0, now.timeIntervalSince(max(sStart, start))) / 60
            byCat[tm.currentLabel, default: 0] += clipped
            if tm.currentLabel == "Admin" { admin += clipped }
            if !FocusCategories.isLife(tm.currentLabel) { focus += clipped }
        }
        return (focus, admin, byCat)
    }

    private func buildInputs(now: Date) -> Strategist.Inputs {
        let totals = todayFocusAndAdmin(now: now)
        let activeTarget = prepStore?.activeTargetList
        let ranked = activeTarget.flatMap { prepStore?.rankedTargets(for: $0, respectTodayState: true, now: now) } ?? []
        let topRanked = ranked.first
        let topHints: [Strategist.TargetHint] = ranked.prefix(4).map {
            .init(itemID: $0.item.id, title: $0.item.title, reason: $0.reason)
        }
        let targetPaceSummary: String? = activeTarget.flatMap { list in
            guard let prog = prepStore?.targetProgress(for: list, now: now) else { return nil }
            return "\(list.company): \(prog.paceLine) · Bases cold \(prog.tier1BasesCold)/\(prog.tier1Total) · 2nd-day \(prog.tier1SecondDayVerified)/\(prog.tier1Total) · Follow-ups \(prog.tier1FollowUpsCoded)/\(prog.tier1FollowUpsTotal) (\(prog.phase.guidance))"
        }
        let todayLoggedTitles = (prepStore?.todayReps ?? []).map { "\($0.title) (\($0.rating.rawValue))" }
        let dueFirst = prepStore?.focusedDueQueue.first
        let dueItem = dueFirst.flatMap { prepStore?.item(for: $0.itemID) }
        let urgentCourse = CourseHubStore.shared.courses.first
        let recToday = (totals.byCat["Recruiting"] ?? 0) < 10 && RecruitingStore.shared.applications.filter { Calendar.current.isDateInToday($0.at) }.isEmpty

        return Strategist.Inputs(
            now: now,
            focusMinutesToday: totals.focus,
            adminMinutesToday: totals.admin,
            zeroStudyStreakDays: zeroStudyStreakDays(now: now),
            coldUnassistedRate: prepStore?.habitsSummary.coldRate,
            activeTargetCompany: activeTarget?.company,
            topTargetItemID: topRanked?.item.id,
            topTargetTitle: topRanked?.item.title,
            topTargetReason: topRanked?.reason,
            topTargets: topHints,
            targetPaceSummary: targetPaceSummary,
            todayLoggedTitles: todayLoggedTitles,
            dueRedoItemID: dueItem?.id,
            dueRedoTitle: dueItem?.title,
            dueRedoCategory: dueItem?.track.timerCategory,
            urgentCourseCode: urgentCourse?.entry.code,
            urgentCourseCategory: urgentCourse?.entry.category,
            urgentCourseAction: urgentCourse?.recommendedAction,
            urgentCourseDays: urgentCourse?.daysUntilExam,
            recruitingUntouchedToday: recToday,
            lifeContext: lifeContext,
            calendarWindow: calendarWindow
        )
    }

    private func buildAIPrompt(inputs: Strategist.Inputs, reason: String) -> String {
        let allowedCats = (settings?.tags ?? ["Math", "SWE", "LeetCode", "AI", "HW", "Quant", "Recruiting", "Reading", "Admin"]) + ["Break"]
        let goals = GoalsStore.shared.active.map { g in
            "- \(g.title)\(g.avoided ? " [PUT OFF]" : ""): \(g.why) (daily min \(Int(g.dailyMinutes ?? 0))m)"
        }.joined(separator: "\n")
        let courses = CourseHubStore.shared.courses.prefix(4).map { c in
            let exam = c.daysUntilExam.map { "exam in \($0)d" } ?? "no exam"
            let shaky = c.shaky.filter { !$0.isSolid }.prefix(2).map(\.text).joined(separator: "; ")
            return "- \(c.entry.code) (\(c.entry.category), \(exam)): \(c.openShakyCount) shaky [\(shaky)]"
        }.joined(separator: "\n")
        let coldPct = inputs.coldUnassistedRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "no reps yet"
        let prepCtx = PrepStore.agentContextSummary() ?? ""
        let lifeLine = lifeContext.isNoteActive(at: inputs.now) ? "\(lifeContext.mode.rawValue) (\(lifeContext.energy.rawValue) energy): \(lifeContext.note)" : "Normal (\(lifeContext.energy.rawValue) energy)"
        let topTargetsBlock = inputs.topTargets.isEmpty
            ? "Top priority target itemID: \(inputs.topTargetItemID ?? "none") (\(inputs.topTargetTitle ?? "none")) — \(inputs.topTargetReason ?? "")"
            : "Top ranked targets (rotate across these — do NOT repeat one problem across all buckets):\n"
                + inputs.topTargets.enumerated().map { idx, t in
                    "  \(idx + 1). \(t.itemID) (\(t.title)) — \(t.reason)"
                }.joined(separator: "\n")
        let todayDoneLine = inputs.todayLoggedTitles.isEmpty
            ? "Logged today: none yet"
            : "Already logged today (DO NOT re-assign today): \(inputs.todayLoggedTitles.joined(separator: "; "))"
        let activeWork = WorkContextStore.shared.promptSummary(limit: 5, characterBudget: 550)

        return """
        Trigger: \(reason) · Local time: \(inputs.now.formatted(date: .abbreviated, time: .shortened))
        Allowed categories: \(allowedCats.joined(separator: ", "))

        NORTH STAR:
        \(northStar.headline)
        Graduation plan: \(northStar.graduationPlan)
        Active spike: \(northStar.activeSpike)

        REAL-LIFE CONTEXT & CALENDAR:
        Life context: \(lifeLine)
        Calendar window: \(calendarWindow.summaryLine) (recommended bucket: \(calendarWindow.recommendedBucketMinutes)m)
        Consecutive prior off-days (<20m focus): \(inputs.zeroStudyStreakDays)
        Today so far: \(Int(inputs.focusMinutesToday.rounded()))m focus, \(Int(inputs.adminMinutesToday.rounded()))m Admin (Focus tinkering), Cold-unassisted rate (28d): \(coldPct)
        \(activeWork.isEmpty ? "" : "\nACTIVE WORKING CONTEXT (recent planning priorities & live workstreams):\n\(activeWork)\n")
        GOALS:
        \(goals)

        COURSES:
        \(courses)

        INTERVIEW PREP & TARGETS:
        \(prepCtx)
        \(inputs.targetPaceSummary.map { "Company Final Countdown: \($0)" } ?? "")
        \(todayDoneLine)
        \(topTargetsBlock)

        RECRUITING:
        Applied this week: \(RecruitingStore.shared.stats.appliedThisWeek) · Interviewing: \(RecruitingStore.shared.stats.interviewing) · Stale follow-ups: \(RecruitingStore.shared.stats.staleCount)
        """
    }

    private static func decode<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(type, from: data)
    }

    private static func encode<T: Encodable>(_ value: T, to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
