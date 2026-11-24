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
        let prep = CoachChatStore.prepContext() ?? ""
        let recruiting = "Recruiting: \(RecruitingStore.shared.stats.appliedThisWeek) applied this week, \(RecruitingStore.shared.stats.interviewing) interviewing."
        let goals = GoalsStore.shared.active.map { g in
            "\(g.title)\(g.avoided ? " [put off]" : ""): \(g.why) (daily min \(Int(g.dailyMinutes ?? 0))m)"
        }.joined(separator: "\n")
        let courses = CourseHubStore.shared.courses.prefix(4).map { c in
            "\(c.entry.code): \(c.daysUntilExam.map { "exam in \($0)d" } ?? "no exam"), \(c.openShakyCount) shaky"
        }.joined(separator: "; ")

        let prompt = """
        Time now: \(Date().formatted(date: .abbreviated, time: .shortened))
        Allowed categories: \(settings.tags.joined(separator: ", "))
        Focus today: \(Int((snapshot?.focusMinutesToday ?? 0).rounded()))m / \(Int((snapshot?.dailyGoalMinutes ?? 240).rounded()))m goal · Best distraction-free stretch: \(FocusStreakStore.shared.bestMinutes)m

        Goals:
        \(goals)

        Courses: \(courses)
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

/// Compact, high-signal "Shoulder Observer" card placed on Today inside the main window.
struct LiveBriefingCard: View {
    @ObservedObject private var store = LiveBriefingStore.shared
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var timerManager: TimerManager
    var openAsk: (String, String?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "eye.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.accentColor)
                Text("Live synthesis")
                    .font(.system(size: 14, weight: .semibold))
                if let snap = store.snapshot, snap.autoSwitchesToday > 0 {
                    Text("· \(snap.autoSwitchesToday) autopilot switch\(snap.autoSwitchesToday == 1 ? "" : "es") today")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button {
                    Task { await store.refreshAICheckIn(sessionStore: sessionStore, settings: settings, timerManager: timerManager) }
                } label: {
                    if store.refreshingAI {
                        ProgressView().controlSize(.small)
                    } else {
                        Label(store.checkIn == nil ? "Synthesize today" : "Refresh check-in", systemImage: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 10).frame(height: 26)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                }
                .buttonStyle(.plainHit)
                .disabled(store.refreshingAI)
            }

            if let ai = store.checkIn {
                VStack(alignment: .leading, spacing: 8) {
                    Text(ai.headline)
                        .font(.system(size: 13.5, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Working well")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.good)
                            Text(ai.clicking)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Watch out for")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.orange)
                            Text(ai.blindSpot)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    HStack(spacing: 10) {
                        Button {
                            timerManager.switchTo(ai.nextBlockCategory)
                        } label: {
                            Label("Start \(ai.nextBlockCategory) (\(ai.nextBlockMinutes)m): \(ai.nextBlockAction)", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(categoryColor(ai.nextBlockCategory)))
                        }
                        .buttonStyle(.plainHit)
                        Spacer()
                        Text("As of \(ai.writtenAt.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                    }
                }
            } else if let snap = store.snapshot {
                if !snap.goalPulses.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(snap.goalPulses) { g in
                            HStack(spacing: 6) {
                                Circle().fill(g.met ? Color.good : (g.avoided ? Color.orange : Color.secondaryText)).frame(width: 7, height: 7)
                                Text(g.title).font(.system(size: 12, weight: .medium))
                                Text("\(Int(g.doneMinutes.rounded()))/\(Int(g.dailyMinimum.rounded()))m")
                                    .font(.system(size: 11.5).monospacedDigit())
                                    .foregroundStyle(g.met ? Color.good : Color.secondaryText)
                            }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(Color.primary.opacity(0.05)))
                        }
                        Spacer()
                    }
                }
                if let nextCat = snap.suggestedNextCategory, let reason = snap.suggestedNextReason {
                    HStack(spacing: 10) {
                        Text(reason)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button {
                            timerManager.switchTo(nextCat)
                        } label: {
                            Text("Start \(nextCat)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11).frame(height: 28)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(categoryColor(nextCat)))
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }

            if let err = store.aiError {
                Text(err).font(.system(size: 11.5)).foregroundStyle(.orange)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
        .onAppear {
            store.refresh(sessionStore: sessionStore, settings: settings, timerManager: timerManager)
        }
    }
}
