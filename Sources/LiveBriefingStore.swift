import Combine
import FocusCore
import SwiftUI

/// Drives the continuous "Over-the-Shoulder" Live Daily Briefing & Mid-Day/Evening AI Check-In.
@MainActor
final class LiveBriefingStore: ObservableObject {
    static let shared = LiveBriefingStore()

    @Published private(set) var snapshot: LiveBriefing.DeterministicSnapshot?
    @Published private(set) var checkIn: LiveBriefing.AICheckIn?
    @Published private(set) var refreshingAI = false
    @Published private(set) var aiError: String?

    private static let cacheURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Focus/coach/live-briefing.json")

    private var timer: Timer?
    private var lastAutoHour: Int = -1
    private weak var boundSessions: SessionStore?
    private weak var boundSettings: AppSettings?
    private weak var boundTimer: TimerManager?

    private init() {
        loadCachedCheckIn()
    }

    func start(sessionStore: SessionStore, settings: AppSettings, timerManager: TimerManager) {
        boundSessions = sessionStore
        boundSettings = settings
        boundTimer = timerManager
        refresh(sessionStore: sessionStore, settings: settings, timerManager: timerManager)
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let s = self.boundSessions, let st = self.boundSettings, let tm = self.boundTimer else { return }
                self.refresh(sessionStore: s, settings: st, timerManager: tm)
                self.autoCheckInIfDue(sessionStore: s, settings: st, timerManager: tm)
            }
        }
    }

    func refresh(sessionStore: SessionStore, settings: AppSettings, timerManager: TimerManager) {
        let now = Date()
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        var byCat: [String: Double] = [:]
        var focusTotal = 0.0

        for s in sessionStore.sessions {
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard end > todayStart else { continue }
            let clipped = max(0, min(end, now).timeIntervalSince(max(s.startTime, todayStart))) / 60
            guard clipped > 0 else { continue }
            if s.type == .work, let label = s.label {
                byCat[label, default: 0] += clipped
                if s.isFocus { focusTotal += clipped }
            }
        }
        if timerManager.isActive, !timerManager.isOnBreak, let start = timerManager.sessionStartTime,
           !timerManager.currentLabel.isEmpty {
            let clipped = max(0, now.timeIntervalSince(max(start, todayStart))) / 60
            byCat[timerManager.currentLabel, default: 0] += clipped
            if !FocusCategories.isLife(timerManager.currentLabel) { focusTotal += clipped }
        }

        // Gather real accomplishments today from activities, Prep reps, Recruiting, and Reading
        var accomplishments: [String] = []
        let acts = ScreenWatcher.shared.activities(from: todayStart, to: now)
            .filter { ($0.category.map { !FocusCategories.isLife($0) } ?? false) && $0.minutes >= 10 }
            .sorted { $0.minutes > $1.minutes }
        for a in acts.prefix(3) {
            let title = ScreenWatcher.shared.name(for: a)
            accomplishments.append("\(a.category ?? "Focus") (\(Int(a.minutes.rounded()))m): \(title)")
        }
        if let prep = PrepStore.shared, prep.todayRatedCount > 0 {
            accomplishments.append("Interview Prep: \(prep.todayRatedCount) rep\(prep.todayRatedCount == 1 ? "" : "s") rated (\(PrepClock.minutesLabel(prep.todayPrepMinutes)))")
        }
        let todayApps = RecruitingStore.shared.applications.filter { $0.at >= todayStart }.count
        if todayApps > 0 {
            accomplishments.append("Recruiting: \(todayApps) application\(todayApps == 1 ? "" : "s") sent today")
        }

        let upcomingExam = CourseHubStore.shared.courses.first(where: { ($0.daysUntilExam ?? 99) <= 21 })
            .map { (category: $0.entry.category, reason: $0.recommendedAction) }

        let baselineHalf = InsightsStore.shared.summary?.attention.halfTimeMinutes ?? 15
        let topDist = InsightsStore.shared.summary?.attention.distractors.first

        snapshot = LiveBriefing.buildSnapshot(
            focusMinutesToday: focusTotal,
            dailyGoalMinutes: Double(settings.dailyGoal) * 60,
            bestStreakToday: FocusStreakStore.shared.bestMinutes,
            baselineHalfTimeMinutes: baselineHalf,
            topDistractorToday: topDist?.name,
            topDistractorCount: topDist?.count ?? 0,
            goals: GoalsStore.shared.active,
            minutesByCategoryToday: byCat,
            recentAccomplishments: accomplishments,
            upcomingExamHint: upcomingExam,
            autoSwitchesToday: AutopilotToast.shared.todaySwitchCount,
            now: now
        )
    }

    private func autoCheckInIfDue(sessionStore: SessionStore, settings: AppSettings, timerManager: TimerManager) {
        guard Coach.client != nil || RecallCoach.isConfigured else { return }
        let now = Date()
        let hour = Calendar.current.component(.hour, from: now)
        // Automatic over-the-shoulder check-ins around 2 PM and 8 PM once real study has happened
        guard (hour == 14 || hour == 20), hour != lastAutoHour else { return }
        guard (snapshot?.focusMinutesToday ?? 0) >= 30 else { return }
        if let existing = checkIn, Calendar.current.isDateInToday(existing.writtenAt),
           now.timeIntervalSince(existing.writtenAt) < 3 * 3600 {
            return
        }
        lastAutoHour = hour
        Task { await refreshAICheckIn(sessionStore: sessionStore, settings: settings, timerManager: timerManager) }
    }

    func refreshAICheckIn(sessionStore: SessionStore, settings: AppSettings, timerManager: TimerManager) async {
        guard !refreshingAI else { return }
        refresh(sessionStore: sessionStore, settings: settings, timerManager: timerManager)
        guard Coach.client != nil || RecallCoach.isConfigured else {
            aiError = "Turn on Cloud AI (Settings → Tracking → Cloud AI) for live AI check-ins."
            return
        }
        refreshingAI = true
        aiError = nil
        defer { refreshingAI = false }

        let evidence = await CoachDayWorker.shared.todayEvidence() ?? "(no screen evidence yet)"
        let prep = PrepStore.agentContextSummary() ?? ""
        let recruiting = "Recruiting: \(RecruitingStore.shared.stats.appliedThisWeek) applied this week, \(RecruitingStore.shared.stats.interviewing) interviewing."
        let goals = GoalsStore.shared.active.map { g in
            "\(g.title)\(g.avoided ? " [put off]" : ""): \(g.why) (daily min \(Int(g.dailyMinutes ?? 0))m)"
        }.joined(separator: "\n")
        let courses = CourseHubStore.shared.courses.prefix(4).map { c in
            "\(c.entry.code): \(c.daysUntilExam.map { "exam in \($0)d" } ?? "no exam"), \(c.openShakyCount) shaky"
        }.joined(separator: "; ")
        let activeWork = WorkContextStore.shared.promptSummary(limit: 5, characterBudget: 500)

        let prompt = """
        Time now: \(Date().formatted(date: .abbreviated, time: .shortened))
        Allowed categories: \(settings.tags.joined(separator: ", "))
        Focus today: \(Int((snapshot?.focusMinutesToday ?? 0).rounded()))m / \(Int((snapshot?.dailyGoalMinutes ?? 240).rounded()))m goal · Best distraction-free stretch: \(FocusStreakStore.shared.bestMinutes)m

        Goals:
        \(goals)

        Courses: \(courses)
        \(activeWork.isEmpty ? "" : "\nPersisted active working context (from recent planning & work):\n\(activeWork)\n")
        \(recruiting)
        \(prep)

        Today's screen & timer evidence:
        \(evidence)
        """

        do {
            let replyData: Data
            let modelName: String
            if let client = Coach.client {
                let model = XAIClient.Model.strong
                let est = XAIClient.estimateUSD(model: model, text: LiveBriefing.checkInSystem + prompt,
                                                images: 0, maxOutputTokens: 1200, reasoningEffort: "low")
                let reply = try await Coach.budget.run(estimateUSD: est, model: model, purpose: "live-briefing") {
                    try await client.complete(model: model, system: LiveBriefing.checkInSystem, text: prompt,
                                              schema: LiveBriefing.checkInSchema, reasoningEffort: "low",
                                              maxOutputTokens: 1200, timeout: 120)
                }
                replyData = reply.json
                modelName = reply.model
            } else {
                let r = try await RecallCoach.insights(system: LiveBriefing.checkInSystem, user: prompt, schema: LiveBriefing.checkInSchema)
                replyData = r.json
                modelName = RecallCoach.model
            }
            if let parsed = LiveBriefing.parseCheckIn(replyData, model: modelName) {
                checkIn = parsed
                saveCachedCheckIn(parsed)
            }
        } catch {
            aiError = CoachDayWorker.describe(error)
        }
    }

    private func loadCachedCheckIn() {
        guard let data = try? Data(contentsOf: Self.cacheURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let decoded = try? dec.decode(LiveBriefing.AICheckIn.self, from: data),
           Calendar.current.isDateInToday(decoded.writtenAt) {
            checkIn = decoded
        }
    }

    private func saveCachedCheckIn(_ item: LiveBriefing.AICheckIn) {
        let url = Self.cacheURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(item) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

/// Compact, high-signal "Executive Strategist & Live Synthesis" card placed on Today inside the main window.
struct LiveBriefingCard: View {
    @ObservedObject private var store = LiveBriefingStore.shared
    @ObservedObject private var strategist = StrategistStore.shared
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var timerManager: TimerManager
    var openAsk: (String, String?) -> Void

    @State private var editingLife = false
    @State private var draftLifeNote = ""
    @State private var draftMode: Strategist.LifeMode = .normal
    @State private var draftEnergy: Strategist.EnergyLevel = .normal

    var body: some View {
        let bucket = strategist.currentBucket
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "scope")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.accentColor)
                Text("Strategist · What to do next")
                    .font(.system(size: 14.5, weight: .semibold))
                Text("· \(strategist.calendarWindow.summaryLine)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                Spacer()

                Button {
                    strategist.copyNeonBriefingPrompt()
                } label: {
                    Label("Ask Neon", systemImage: "sparkles")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plainHit)
                .help("Copy a live Focus briefing prompt for Antigravity (Neon)")

                Button {
                    Task { await strategist.refreshAIPlan(reason: "manual") }
                } label: {
                    if strategist.refreshingAI {
                        ProgressView().controlSize(.small).frame(width: 28, height: 28)
                    } else {
                        Label("Replan", systemImage: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                }
                .buttonStyle(.plainHit)
                .disabled(strategist.refreshingAI)
                .help("Recompute 5-window plan with Grok 4.7 / Claude fallback")
            }

            // Editable 1-line life context bar
            if editingLife {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Life context (e.g. Mexico break till Sun, heavy study around family meals)", text: $draftLifeNote)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .onSubmit { saveLife() }
                    HStack(spacing: 8) {
                        Picker("Mode", selection: $draftMode) {
                            ForEach(Strategist.LifeMode.allCases) { Text($0.rawValue).tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                        Picker("Energy", selection: $draftEnergy) {
                            ForEach(Strategist.EnergyLevel.allCases) { Text("Energy: \($0.rawValue)").tag($0) }
                        }
                        .labelsHidden()
                        .frame(width: 135)
                        Spacer()
                        Button("Cancel") { editingLife = false }
                            .controlSize(.small)
                        Button("Save & replan") { saveLife() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
            } else {
                HStack(spacing: 8) {
                    Button {
                        draftLifeNote = strategist.lifeContext.note
                        draftMode = strategist.lifeContext.mode
                        draftEnergy = strategist.lifeContext.energy
                        editingLife = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "location.circle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                            Text(strategist.lifeContext.isNoteActive()
                                 ? "\(strategist.lifeContext.mode.rawValue) · \(strategist.lifeContext.note)"
                                 : "Set life context (travel, break, energy, schedule constraints)")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text("Edit")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.045)))
                    }
                    .buttonStyle(.plainHit)
                }
            }

            // Headline + Watch-out
            VStack(alignment: .leading, spacing: 4) {
                Text(strategist.plan.headline)
                    .font(.system(size: 13.5, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !strategist.plan.blindSpot.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.orange)
                            .padding(.top, 2)
                        Text(strategist.plan.blindSpot)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            // 5 time-budget buckets
            HStack(spacing: 6) {
                Text("Window:")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                ForEach(Strategist.standardBuckets, id: \.self) { mins in
                    let sel = strategist.selectedBudgetMinutes == mins
                    let label = mins >= 60 && mins % 60 == 0 ? "\(mins / 60)h" : "\(mins)m"
                    Button {
                        strategist.selectedBudgetMinutes = mins
                    } label: {
                        Text(label)
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(sel ? Color.white : Color.primary)
                            .padding(.horizontal, 11).frame(height: 26)
                            .background(Capsule().fill(sel ? Color.accentColor : Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plainHit)
                }
                Spacer()
                Text("\(strategist.plan.model) · \(strategist.plan.generatedAt.formatted(date: .omitted, time: .shortened))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.secondaryText)
            }

            // Ordered steps for chosen bucket
            if let bucket {
                VStack(spacing: 6) {
                    ForEach(Array(bucket.steps.enumerated()), id: \.element.id) { idx, step in
                        HStack(spacing: 10) {
                            Text("\(idx + 1)")
                                .font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(categoryColor(step.category)))
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(step.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                    Text(step.kind.label)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(categoryColor(step.category))
                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                        .background(Capsule().fill(categoryColor(step.category).opacity(0.14)))
                                }
                                Text(step.detail)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.secondaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Text("\(step.minutes)m")
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                            Button {
                                strategist.launchStep(step)
                            } label: {
                                Text(step.kind == .agentGrill ? "Grill" : "Start")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(idx == 0 ? Color.white : Color.primary)
                                    .padding(.horizontal, 10).frame(height: 26)
                                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(idx == 0 ? categoryColor(step.category) : Color.primary.opacity(0.08)))
                            }
                            .buttonStyle(.plainHit)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.035)))
                    }
                }
            }

            if let snap = store.snapshot, !snap.goalPulses.isEmpty {
                HStack(spacing: 8) {
                    ForEach(snap.goalPulses) { g in
                        HStack(spacing: 5) {
                            Circle().fill(g.met ? Color.good : (g.avoided ? Color.orange : Color.secondaryText)).frame(width: 6, height: 6)
                            Text(g.title).font(.system(size: 11.5, weight: .medium))
                            Text("\(Int(g.doneMinutes.rounded()))/\(Int(g.dailyMinimum.rounded()))m")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(g.met ? Color.good : Color.secondaryText)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(Color.primary.opacity(0.045)))
                    }
                    Spacer()
                }
            }

            if let err = strategist.aiError ?? store.aiError {
                Text(err).font(.system(size: 11.5)).foregroundStyle(.orange)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
        .onAppear {
            store.refresh(sessionStore: sessionStore, settings: settings, timerManager: timerManager)
            strategist.refreshDeterministic(selectRecommendedBucket: false)
        }
    }

    private func saveLife() {
        editingLife = false
        strategist.updateLifeContext(note: draftLifeNote, mode: draftMode, energy: draftEnergy, triggerAI: true)
    }
}
