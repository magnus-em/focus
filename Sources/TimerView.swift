import SwiftUI
import FocusCore

/// The popover's "Now" page (DESIGN.md, direction A+B). Shows only what
/// matters at this moment: what's running and for how long beside a small
/// goal ring, at most one line that needs you, and the controls. The day
/// strip, what the screen sees and today's log sit behind a Details button.
/// Category chips appear only when nothing is running, because then picking
/// one is the next thing to do.
struct TimerView: View {
    enum Detent: Int, CaseIterable { case small, large }

    struct MoreItem: Identifiable {
        let title: String
        let icon: String
        var badge: String? = nil
        var divider = false
        let action: () -> Void
        var id: String { title }
    }

    @ObservedObject var timer: TimerManager
    @ObservedObject var store: SessionStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var dayStore: DayStore
    @ObservedObject var health: HealthStore
    @ObservedObject var leetCode: LeetCodeStore
    var onOpenLeetCode: () -> Void
    @Binding var showDayReview: Bool
    @Binding var detent: Detent
    var onOpenDose: () -> Void = {}
    @ObservedObject private var syncMonitor = CloudSyncMonitor.shared
    @ObservedObject private var watcher = ScreenWatcher.shared
    @ObservedObject private var streak = FocusStreakStore.shared
    @ObservedObject private var attempts = LeetCodeAttemptStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var savedCategoryTotals: [String: Double] = [:]
    @State private var whereWasI: WhereWasI.Line?
    /// Minutes today the screen showed a life category during focus blocks.
    @State private var possibleDrift: Double = 0
    @StateObject private var story = DayStoryModel()
    @State private var selectedSegment: Date?
    @State private var hoveredSegment: Date?
    @State private var stripUndo: SessionStore.ReviewUndo?

    /// Free time's color: Break counts there (11/13).
    static let breakBlue = CategoryGroup.freeTime.color

    private var onBreak: Bool { timer.isActive && timer.isOnBreak }

    /// The running category's color: ring, primary button, wash.
    /// Neutral with nothing picked: the system blue reads as Math.
    var accent: Color {
        if onBreak { return Self.breakBlue }
        // Idle, nothing is chosen yet: the last block's colour read as if it were.
        if !timer.isActive && !timer.labelPickedByHand { return .primary }
        return timer.currentLabel.isEmpty ? .primary : categoryColor(timer.currentLabel)
    }

    private var isCountingUp: Bool {
        timer.isActive && FocusCategories.isOpenEnded(total: timer.totalTime)
            && FocusCategories.countdown(total: timer.totalTime) == 0
    }

    private var todayFocusMinutes: Double {
        todayFocusByCategory.values.reduce(0, +)
    }

    private var todayFocusByCategory: [String: Double] {
        todayCategoryTotals.filter { !settings.lifeTags.contains($0.key) }
    }

    private var todayCategoryTotals: [String: Double] {
        var totals = savedCategoryTotals
        let live = FocusStats.focusCategoryMinutes([], live: timer.currentInProgressSession,
                                                  on: Date(), through: Date(), lifeTags: [])
        for (label, minutes) in live { totals[label, default: 0] += minutes }
        return totals
    }

    private var running: String? { timer.isActive ? (onBreak ? "Break" : timer.currentLabel) : nil }

    private var showsLeetCodeContext: Bool {
        leetCode.workingOnProblem || (timer.isActive && !timer.isOnBreak && timer.currentLabel == FocusCategories.leetCode)
    }

    /// The stopwatch card already shows the problem, so Details skips the daily LeetCode card then.
    private var showsAttemptCard: Bool { PrepSprint.current() != nil || showsLeetCodeContext || attempts.isRunning }

    var body: some View {
        VStack(spacing: 14) {
            hero
            if !timer.isActive {
                if !FocusCategories.isLife(timer.currentLabel) { presets }
            }
            if showsAttemptCard {
                LeetCodeAttemptCard(store: attempts, problem: leetCode.workingOnProblem ? leetCode.activePractice.map {
                    ($0.title, leetCode.problem(for: $0).difficulty.rawValue)
                } : nil, history: attemptHistory,
                    unlogged: attempts.isRunning ? nil : attempts.state.done.last { Calendar.current.isDateInToday($0.start) && !leetCode.isLogged($0) },
                    log: { a in leetCode.logAttempt(a); onOpenLeetCode() },
                    logSolve: leetCode.workingOnProblem ? { leetCode.finishPractice(); onOpenLeetCode() } : nil)
            } else if showsLeetCodeContext && detent == .small {
                LeetCodeSessionRow(
                    title: leetCode.workingOnProblem ? leetCode.activePractice?.title : nil,
                    seconds: leetCode.activeSeconds,
                    choose: onOpenLeetCode,
                    done: { leetCode.finishPractice(); onOpenLeetCode() }
                )
            }
            if let sprint = PrepSprint.current() { prepRow(sprint) }
            attention
            controlBar
            detailsButton
            if detent == .large {
                focusTotals
                if !showsAttemptCard { LeetCodeDailyGoalRow(count: leetCode.todayCount, newCount: leetCode.todayNew, redoCount: leetCode.todayRedo,
                                    minutes: todayCategoryTotals[FocusCategories.leetCode] ?? 0,
                                    problemGoal: settings.leetCodeDailyGoal, minutesGoal: settings.leetCodeMinutesGoal,
                                    tracking: timer.isRunning && !timer.isOnBreak && timer.currentLabel == FocusCategories.leetCode,
                                    start: { timer.switchTo(FocusCategories.leetCode) }, open: onOpenLeetCode,
                                    activeTitle: leetCode.workingOnProblem ? leetCode.activePractice?.title : nil,
                                    activeSeconds: leetCode.activeSeconds,
                                    done: { leetCode.finishPractice(); onOpenLeetCode() }) }
                wellbeingTotals
                if let whereWasI { WhereWasIRow(line: whereWasI, color: categoryColor(timer.currentLabel)) }
                dayStrip
                if #available(macOS 26.0, *), LogCorrection.available {
                    LogFixView(timer: timer, store: store, categories: settings.tags)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 6)
        .onReceive(store.$sessions) { refreshFocusTotals($0) }
        .task {
            while !Task.isCancelled {
                refreshDrift()
                refreshStory()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task(id: running) {
            guard let running, running != "Break", !FocusCategories.isLife(running) else { whereWasI = nil; return }
            whereWasI = await CoachDayWorker.whereWasI(running: running)
        }
        .onChange(of: settings.lifeTags) { _, _ in refreshFocusTotals(store.sessions) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshFocusTotals(store.sessions) }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: detent)
    }

    /// Shown next to focus, never subtracted: the screen can mislabel, and
    /// paper or iPad study looks like nothing on the Mac.
    private func refreshDrift() {
        guard settings.screenWatch else { return possibleDrift = 0 }
        let now = Date()
        let day = Calendar.current.startOfDay(for: now)
        let live = [timer.currentInProgressSession].compactMap { $0 }
            .map { WorkSession(startTime: $0.startTime, durationMinutes: now.timeIntervalSince($0.startTime) / 60,
                               type: $0.type, label: $0.label) }
        let today = store.sessions.filter { TimeIntegrity.end(of: $0) > day } + live
        possibleDrift = watcher.drifts(sessions: today, from: day, to: now).reduce(0) { $0 + $1.minutes }
    }

    private func refreshStory() {
        let day = Calendar.current.startOfDay(for: Date())
        let live = [timer.currentInProgressSession, timer.currentInProgressBreak].compactMap { $0 }
            .map { WorkSession(startTime: $0.startTime, durationMinutes: Date().timeIntervalSince($0.startTime) / 60,
                               type: $0.type, label: $0.label) }
        story.refresh(day: day, sessions: store.sessions.filter { TimeIntegrity.end(of: $0) > day }, live: live,
                      focus: Set(settings.tags.filter { !settings.lifeTags.contains($0) }),
                      categories: Set(settings.tags + ["Break", "Sleep"]))
    }

    private func refreshFocusTotals(_ sessions: [WorkSession]) {
        savedCategoryTotals = FocusStats.focusCategoryMinutes(sessions, on: Date(), through: Date(), lifeTags: [])
    }

    /// Today's focus in its three groups (CATEGORIES.md), each with the
    /// categories inside on hover. LeetCode counts in Career here; its own
    /// card below is about problems.
    @ViewBuilder
    private var focusTotals: some View {
        let byGroup = todayFocusByCategory.filter { $0.value > 0.5 }
            .reduce(into: [CategoryGroup: [String: Double]]()) { $0[CategoryGroup.of($1.key, isLife: false), default: [:]][$1.key] = $1.value }
        let groups = [CategoryGroup.school, .career, .learning].filter { (byGroup[$0]?.values.reduce(0, +) ?? 0) > 2 }
        if groups.count > 1 || possibleDrift >= 1 {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Focus")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                    Spacer()
                    if possibleDrift >= 1 {
                        Text("\(hm(possibleDrift)) off-task")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            .help("The screen showed a non-focus category during focus blocks. Not taken off your focus time: the screen can be wrong, and work on paper or the iPad doesn't show here.")
                    }
                }
                if !groups.isEmpty { FlowLayout(spacing: 8) {
                    ForEach(groups, id: \.self) { g in
                        let parts = (byGroup[g] ?? [:]).sorted { $0.value > $1.value }
                        HStack(spacing: 6) {
                            Circle().fill(g.color).frame(width: 7, height: 7)
                            Text(g.rawValue).font(.system(size: 13, weight: .medium))
                            Text(hm(parts.reduce(0) { $0 + $1.value })).font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.secondaryText)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                        .accessibilityElement(children: .combine)
                        .help(parts.map { "\($0.key) \(hm($0.value))" }.joined(separator: " · "))
                    }
                } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var wellbeingTotals: some View {
        let labels = FocusCategories.wellbeingTags.filter {
            settings.tags.contains($0) && (todayCategoryTotals[$0] ?? 0) > 2
        }
        if !labels.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Wellbeing")
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                FlowLayout(spacing: 8) {
                    ForEach(labels, id: \.self) { label in
                        HStack(spacing: 6) {
                            Circle().fill(categoryColor(label)).frame(width: 7, height: 7)
                            Text(label).font(.system(size: 13, weight: .medium))
                            Text(hm(todayCategoryTotals[label] ?? 0))
                                .font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.secondaryText)
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Hero

    private var hero: some View {
        HStack(alignment: .center, spacing: 16) {
            goalRing
            VStack(alignment: .leading, spacing: 2) {
                categoryMenu
                whatLine
                TimerTicking(clock: timer.clock) {
                    Text(timer.timeString)
                        .font(.system(size: 46, weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        // No per-second roll: each animation frame relaid out the whole
                        // popover (~12 a second, 11/13 profile: 68% of the main thread).
                        .contentTransition(.numericText())
                    subline
                }
                streakLine
                doseLine
            }
            Spacer(minLength: 0)
        }
    }

    /// The ring measures focus, so it takes the running category's color only
    /// when that's a focus category; otherwise the day's main focus color, so a
    /// green Exercise ring never reads as "3h 57m of Exercise".
    private var ringColor: Color {
        let label = timer.currentLabel
        if timer.isActive, !timer.isOnBreak, !label.isEmpty, !FocusCategories.isLife(label) { return categoryColor(label) }
        if let top = todayFocusByCategory.max(by: { $0.value < $1.value })?.key { return categoryColor(top) }
        return Color.primary.opacity(0.5)
    }

    /// Secondary to the timer: small, in the category's color, with a
    /// check once the day's goal is met.
    private var goalRing: some View {
        let goal = Double(max(settings.dailyGoal, 1))
        let hours = todayFocusMinutes / 60
        let met = settings.dailyGoal > 0 && hours >= goal
        return ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 7)
            Circle()
                .trim(from: 0, to: min(1, hours / goal))
                .stroke(ringColor, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: hours)
            // Past the goal, a second, lighter lap keeps the ring meaningful.
            if met {
                Circle()
                    .trim(from: 0, to: min(1, hours / goal - 1))
                    .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 1) {
                Text(hm(todayFocusMinutes))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())
                if met {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Color.good)
                } else if settings.dailyGoal > 0 {
                    Text("of \(settings.dailyGoal)h goal").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: 72, height: 72)
        .help(met ? "Today's \(settings.dailyGoal)h goal is met" : "Focus today toward your \(settings.dailyGoal)h goal")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(hm(todayFocusMinutes)) focus today\(met ? ", goal met" : ", goal \(settings.dailyGoal) hours")")
    }

    /// Focus names what you're doing; this menu is for when it's wrong, or
    /// for the rare thing the screen can't see.
    private var categoryMenu: some View {
        CategoryMenu(title: title, accent: accent, renames: renamesRunning,
                     focus: settings.tags.filter { !settings.lifeTags.contains($0) },
                     wellbeing: FocusCategories.wellbeingTags.filter { settings.tags.contains($0) },
                     life: settings.tags.filter { settings.lifeTags.contains($0) && !FocusCategories.isWellbeing($0) },
                     pick: { pick($0) },
                     takeBreak: { if !onBreak { timer.startManualBreak(minutes: 0) } })
            .equatable()
    }

    /// Picking a study category while study runs renames the running block:
    /// it says Focus named it wrong, not that you switched.
    private var renamesRunning: Bool {
        timer.isActive && !onBreak && !timer.currentLabel.isEmpty && !FocusCategories.isLife(timer.currentLabel)
    }

    /// The group, not the category (CATEGORIES.md): "School", "Free time".
    private var title: String {
        if onBreak { return "Break" }
        if timer.isActive && !timer.currentLabel.isEmpty { return CategoryGroup.of(timer.currentLabel).rawValue }
        if timer.labelPickedByHand && !timer.currentLabel.isEmpty { return CategoryGroup.of(timer.currentLabel).rawValue }
        return "Ready to focus"
    }

    /// Under the group: the category, and what the screen sees right now
    /// when that's something else ("Math · on screen: Admin: Focus app…").
    @ViewBuilder
    private var whatLine: some View {
        let label = timer.currentLabel
        if timer.isActive, !onBreak, !label.isEmpty {
            let reading = streak.reading.flatMap { $0.category == WindowTimeline.privateCategory || $0.bundle.isEmpty ? nil : $0 }
            let seen = reading.map { r -> String in
                switch r.state {
                case .unread: return "on screen: \u{201C}\(r.detail)\u{201D} (not read yet)"
                case .unsure: return "on screen: \(r.detail) (unsure what it is)"
                case .labeled:
                    let head = r.course.map { r.category == label ? $0 : "\($0) (\(r.category ?? ""))" }
                        ?? (r.category == label ? "also\u{00A0}\(label)" : r.category ?? "no label")
                    return "on screen: \(head), \(r.detail)"
                }
            }
            HStack(alignment: .top, spacing: 8) {
                Text([label, seen].compactMap { $0 }.joined(separator: " · "))
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    .lineLimit(2, reservesSpace: true).truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .help("What Focus named this block, and what it reads on your screen now")
                if let reading, reading.state != .unread {
                    WrongMenu(window: reading.title.isEmpty ? reading.app : reading.title, category: reading.category,
                              course: reading.course,
                              study: settings.tags.filter { !settings.lifeTags.contains($0) },
                              other: settings.tags.filter { settings.lifeTags.contains($0) }) { category, course in
                        ReadingCorrection.apply(category: category, course: course, timer: timer, via: "popover")
                    }
                    .equatable()
                }
            }
        } else if !timer.isActive, timer.labelPickedByHand, !label.isEmpty {
            Text("\(label), picked by you").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
        }
    }

    /// One plain-words line: how long, against what, and whether sites are blocked.
    private var subline: some View {
        Group {
            if timer.pauseRemainingSeconds > 0 {
                let s = Int(timer.pauseRemainingSeconds.rounded(.up))
                Text("Paused · ends in \(s / 60):\(String(format: "%02d", s % 60))")
                    .foregroundStyle(.orange)
                    .help("Resume before this runs out, or the session is saved and ended")
            } else {
                Text(sublineText).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12))
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private var doseLine: some View {
        TimelineView(.everyMinute) { ctx in
            Button(action: onOpenDose) {
                let doses = health.doses(on: ctx.date, through: ctx.date)
                if !doses.isEmpty {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(doses, id: \.id) { dose in
                                Text("Med \(dose.kind.shortName) · \(durationText(minutes: (ctx.date.timeIntervalSince(dose.date) / 60).rounded(.down))) since \(dose.date.formatted(date: .omitted, time: .shortened))")
                            }
                        }
                    } icon: { Image(systemName: "pills") }
                        .help("Each med dose today and how long since. Click to log or edit a dose.")
                } else {
                    Label("Log a dose", systemImage: "pills")
                }
            }
            .buttonStyle(.plainHit)
            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// How long you've studied with nothing else in front (`FocusStreakStore`).
    @ViewBuilder
    private var streakLine: some View {
        if streak.focusing, streak.minutes >= 1, timer.isActive, !onBreak {
            let best = streak.bestMinutes > streak.minutes ? " · best today \(streak.bestMinutes)" : ""
            Label("\(streak.minutes) min without a distraction\(best)", systemImage: "scope")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                .lineLimit(1).minimumScaleFactor(0.85)
                .help("Study with nothing else in front. AI chats about the work count; Messages, feeds and other apps end it after 5 seconds.")
        }
    }

    private var sublineText: String {
        guard timer.isActive else { return "Press Start; Focus names it from your screen" }
        var parts: [String] = []
        if isCountingUp, let start = timer.sessionStartTime {
            parts.append("Since \(clock(start))")
        } else if let over = FocusCategories.overtime(total: timer.totalTime, remaining: timer.timeRemaining) {
            let target = Int(FocusCategories.countdown(total: timer.totalTime) / 60)
            parts.append("\(Int(over) / 60) min past your \(target == 60 ? "hour" : "\(target) min")")
        } else {
            parts.append("Until \(clock(Date().addingTimeInterval(timer.timeRemaining)))")
        }
        if timer.isBlockingActive { parts.append("Sites blocked") }
        return parts.joined(separator: " · ")
    }

    private var presets: some View {
        HStack(spacing: 6) {
            ForEach([15, 25, 45, 60], id: \.self) { mins in
                let selected = Int(timer.totalTime / 60) == mins
                Button { timer.setSessionDuration(Double(mins)) } label: {
                    Text("\(mins) min")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 32)
                        .background(Capsule().fill(selected ? accent.opacity(0.2) : Color.primary.opacity(0.06)))
                        .foregroundStyle(selected ? accent : .primary)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plainHit)
            }
        }
    }

    private func pick(_ tag: String) {
        if renamesRunning, !FocusCategories.isLife(tag) {
            guard tag != timer.currentLabel else { return }
            let from = timer.currentLabel
            timer.relabelRunning(tag)
            if let start = timer.sessionStartTime {
                ReadingCorrection.logRename(from: from, to: tag, windows: watcher.correct(from: from, to: tag, since: start), since: start)
            }
        } else if timer.isActive || FocusCategories.isLife(tag) {
            if !(timer.isActive && !timer.isOnBreak && timer.currentLabel == tag) { timer.switchTo(tag) }
        } else {
            timer.currentLabel = tag
            timer.labelPickedByHand = true
        }
    }

    // MARK: - The one line that needs you

    private enum Attention {
        case screen(category: String, since: Date)
        case storage(String)
        case sync(String)
        case fix(DayStory.Fix)
        case yesterday(Double)
    }

    /// Today's most important fix from the day story: a class tracked as
    /// something else, or a gap of 20 minutes or more. The running block's
    /// screen disagreement already has its own line.
    private var todayFix: DayStory.Fix? {
        let dismissed = Set(UserDefaults.standard.stringArray(forKey: DayStoryPage.dismissedKey) ?? [])
        return story.story?.fixes.first { f in
            guard !dismissed.contains(f.id), !f.running else { return false }
            switch f.kind {
            case .calendar: return true
            case .untracked: return f.minutes >= 20
            case .screenDiffers: return false
            }
        }
    }

    /// At most one, most urgent first. Yesterday's holes only in the morning:
    /// after noon they're in the End of Day review instead of nagging.
    private var currentAttention: Attention? {
        let now = Date()
        if store.saveError != nil { return .storage("Couldn't save your log. Is the disk full?") }
        if let gb = store.lowDiskGB { return .storage(String(format: "Disk almost full: %.1f GB left", gb)) }
        if let running, running != "Break", settings.screenWatch,
           let block = watcher.activities(from: Calendar.current.startOfDay(for: now), to: now)
               .last(where: { $0.device == nil && now.timeIntervalSince($0.end) < 90 }),
           let c = block.category, c != running, now.timeIntervalSince(block.start) >= 60 {
            return .screen(category: c, since: block.start)
        }
        if syncMonitor.health == .failing { return .sync("iCloud sync is failing. See Settings.") }
        if syncMonitor.health == .stale { return .sync("iCloud hasn't synced in 3 days.") }
        if let f = todayFix { return .fix(f) }
        let holes = store.untrackedMinutes(on: store.reviewWindow().from)
        if holes >= 15, Calendar.current.component(.hour, from: now) < 12 { return .yesterday(holes) }
        return nil
    }

    @ViewBuilder
    private var attention: some View {
        switch currentAttention {
        case .screen(let c, let since):
            attentionRow(color: categoryColor(c), icon: "eye", text: "Screen shows \(c) since \(clock(since))",
                         action: "Switch") { timer.switchTo(c, at: since) }
        case .storage(let text):
            attentionRow(color: .red, icon: "externaldrive.badge.exclamationmark", text: text, action: nil) {}
        case .sync(let text):
            attentionRow(color: .orange, icon: "exclamationmark.icloud", text: text, action: nil) {}
        case .fix(let f):
            attentionRow(color: .orange, icon: "exclamationmark.circle", text: fixText(f), action: "Review") {
                if let url = URL(string: "focus://dashboard") { NSWorkspace.shared.open(url) }
            }
        case .yesterday(let m):
            attentionRow(color: .orange, icon: "clock.badge.questionmark", text: "Fill in \(hm(m)) from yesterday",
                         action: "Review") { showDayReview = true }
        case nil:
            EmptyView()
        }
    }

    private var attemptHistory: String? {
        let running = attempts.state.running
        guard let slug = running?.slug ?? (leetCode.workingOnProblem ? leetCode.activePractice?.slug : nil) else { return nil }
        return leetCode.attemptHistory(slug: slug, times: attempts.state.done, excluding: running?.start)
    }

    private func prepRow(_ sprint: PrepSprint) -> some View {
        let now = Date()
        let today = Calendar.current.startOfDay(for: now)
        let todayMinutes = sprint.categories.reduce(0.0) { $0 + (todayCategoryTotals[$1] ?? 0) }
        var total = store.sessions.reduce(0.0) { acc, s in
            guard s.type == .work, sprint.counts(s.label) else { return acc }
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            return acc + max(0, end.timeIntervalSince(max(s.startTime, sprint.start))) / 60
        }
        if let live = timer.currentInProgressSession, live.type == .work, sprint.counts(live.label) {
            total += live.durationMinutes
        }
        let prepping = timer.isActive && !timer.isOnBreak && sprint.counts(timer.currentLabel)
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: sprint.start), to: today).day ?? 0
        var facts = ["Today \(hm(todayMinutes))", leetCode.todayCount == 1 ? "1 problem" : "\(leetCode.todayCount) problems"]
        if days > 0 { facts.append("\(hm(total)) since \(sprint.start.formatted(.dateTime.weekday(.abbreviated)))") }
        return PrepSprintRow(title: "\(sprint.title) · \(sprint.whenText)", left: "\(sprint.timeLeft(now: now)) left",
                             facts: facts.joined(separator: " · "), prepping: prepping,
                             start: { timer.switchTo(sprint.categories.first ?? FocusCategories.leetCode) })
    }

    private func fixText(_ f: DayStory.Fix) -> String {
        switch f.kind {
        case .calendar(let event): return "You tracked \(f.tracked ?? "something else") during \(event)"
        case .untracked: return "\(hm(f.minutes)) not logged at \(clock(f.start))"
        case .screenDiffers(let seen): return "Screen showed \(seen) at \(clock(f.start))"
        }
    }

    private func attentionRow(color: Color, icon: String, text: String, action: String?, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(color)
            Text(text).font(.system(size: 13)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let action {
                Button(action, action: perform)
                    .buttonStyle(.plainHit)
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(color.opacity(0.2)))
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(minHeight: 40)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.1)))
    }

    // MARK: - Behind the grabber

    private struct Block { let start: Date, end: Date, label: String }

    private var todayBlocks: [Block] {
        let cal = Calendar.current
        let day = cal.startOfDay(for: Date())
        let live = [timer.currentInProgressSession, timer.currentInProgressBreak].compactMap { $0 }
            .map { WorkSession(startTime: $0.startTime, durationMinutes: Date().timeIntervalSince($0.startTime) / 60,
                               type: $0.type, label: $0.label) }
        return (store.sessions + live).compactMap { s in
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard end > day, s.durationMinutes >= 1 else { return nil }
            return Block(start: max(s.startTime, day), end: end, label: s.type != .work ? "Break" : (s.label ?? "Focus"))
        }
        .sorted { $0.start < $1.start }
    }

    /// Back-to-back blocks of one category (a switch away and back, a
    /// relaunch) read as one row.
    private func merged(_ list: [Block]) -> [Block] {
        var out: [Block] = []
        for b in list {
            if let l = out.last, l.label == b.label, b.start.timeIntervalSince(l.end) < 120 {
                out[out.count - 1] = Block(start: l.start, end: max(l.end, b.end), label: l.label)
            } else { out.append(b) }
        }
        return out
    }

    /// Today's tracked blocks plus the untracked gaps (≥ 5 min) up to now,
    /// so every part of the bar can be clicked.
    private var stripSegments: [Block] {
        let day = Calendar.current.startOfDay(for: Date())
        let now = Date()
        var out: [Block] = []
        var cursor = day
        for b in merged(todayBlocks) {
            if b.start.timeIntervalSince(cursor) >= 300 { out.append(Block(start: cursor, end: b.start, label: "")) }
            out.append(b)
            cursor = max(cursor, b.end)
        }
        if now.timeIntervalSince(cursor) >= 300 { out.append(Block(start: cursor, end: now, label: "")) }
        return out
    }

    private func segmentColor(_ label: String) -> Color {
        label.isEmpty ? .clear : label == "Break" ? Self.breakBlue : categoryColor(label)
    }

    private func segmentFill(_ b: Block, isSelected: Bool, dim: Bool) -> Color {
        let hovered = hoveredSegment == b.start
        if b.label.isEmpty { return isSelected || hovered ? Color.primary.opacity(0.14) : .clear }
        return segmentColor(b.label).opacity(dim ? 0.4 : hovered ? 0.85 : 1)
    }

    private func segmentBar(_ b: Block, selected: Date?, width: CGFloat, day: Date) -> some View {
        let isSelected = b.start == selected
        let x = CGFloat(b.start.timeIntervalSince(day) / 86400) * width
        let w = max(2, CGFloat(b.end.timeIntervalSince(b.start) / 86400) * width)
        let tip = (b.label.isEmpty ? "Not tracked" : b.label) + " · \(clock(b.start))–\(clock(b.end))"
        return Rectangle()
            .fill(segmentFill(b, isSelected: isSelected, dim: selected != nil && !isSelected))
            .frame(width: w)
            .contentShape(Rectangle())
            .onTapGesture {
                selectedSegment = isSelected ? nil : b.start
                stripUndo = nil
            }
            .onHover { inside in
                if inside { hoveredSegment = b.start } else if hoveredSegment == b.start { hoveredSegment = nil }
            }
            .help(tip)
            .offset(x: x)
    }

    private var dayStrip: some View {
        let day = Calendar.current.startOfDay(for: Date())
        let frac = { (d: Date) in CGFloat(d.timeIntervalSince(day) / 86400) }
        let streak = store.currentStreak + (store.todayWorkMinutes < 1 && todayFocusMinutes >= 1 ? 1 : 0)
        let segments = stripSegments
        let selected = segments.first { $0.start == selectedSegment }
            ?? selectedSegment.flatMap { t in segments.first { $0.start <= t && t < $0.end } }
        return VStack(spacing: 6) {
            HStack {
                Text("Today")
                Spacer()
                if streak > 0 { Text("\(streak)-day streak") }
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06))
                    ForEach([6, 12, 18], id: \.self) { h in
                        Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 1)
                            .offset(x: CGFloat(h) / 24 * g.size.width)
                    }
                    ForEach(segments, id: \.start) { b in
                        segmentBar(b, selected: selected?.start, width: g.size.width, day: day)
                    }
                    if let s = selected {
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(Color.primary, lineWidth: 2)
                            .frame(width: max(6, (frac(s.end) - frac(s.start)) * g.size.width + 4), height: g.size.height + 4)
                            .offset(x: frac(s.start) * g.size.width - 2)
                            .allowsHitTesting(false)
                    }
                    Capsule().fill(Color.primary).frame(width: 2, height: g.size.height + 6)
                        .offset(x: frac(Date()) * g.size.width - 1).allowsHitTesting(false)
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .frame(height: 26)
            GeometryReader { g in
                ForEach([(0, "12 AM"), (6, "6 AM"), (12, "Noon"), (18, "6 PM"), (24, "12 AM")], id: \.0) { h, label in
                    Text(label)
                        .fixedSize()
                        .frame(width: 60, alignment: h == 0 ? .leading : h == 24 ? .trailing : .center)
                        .offset(x: CGFloat(h) / 24 * g.size.width - (h == 0 ? 0 : h == 24 ? 60 : 30))
                }
            }
            .frame(height: 14)
            .font(.system(size: 11))
            .foregroundStyle(Color.secondaryText)
            if let selected { segmentDetail(selected) }
        }
    }

    private func segmentDetail(_ b: Block) -> some View {
        let isRunning = timer.isActive && !b.label.isEmpty && Date().timeIntervalSince(b.end) < 90
        let storyBlocks = (story.story?.blocks ?? []).filter { $0.end > b.start && $0.start < b.end }
        let moments = storyBlocks.flatMap(\.moments)
            .filter { $0.end > b.start && $0.start < b.end && !$0.text.isEmpty }
            .reduce(into: [DayStory.Moment]()) { out, m in
                if !out.contains(where: { $0.text == m.text }) { out.append(m) }
            }
        let courses = Array(Set(storyBlocks.compactMap(\.course))).sorted()
        let events = Array(Set(storyBlocks.compactMap(\.event))).sorted()
        let fixes = storyBlocks.flatMap(\.fixes).filter { $0.end > b.start && $0.start < b.end }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if b.label.isEmpty {
                    Circle().strokeBorder(Color.secondaryText, style: StrokeStyle(lineWidth: 1, dash: [2, 2])).frame(width: 10, height: 10)
                } else {
                    Circle().fill(segmentColor(b.label)).frame(width: 10, height: 10)
                }
                Text(b.label.isEmpty ? "Not tracked" : b.label).font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 4)
                Text(hm(b.end.timeIntervalSince(b.start) / 60))
                    .font(.system(size: 13, weight: .medium).monospacedDigit())
            }
            Text(isRunning ? "Since \(clock(b.start))" : "\(clock(b.start)) – \(clock(b.end))")
                .font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.secondaryText)
            if !courses.isEmpty || !events.isEmpty {
                Text((events + courses.filter { !events.contains($0) }).joined(separator: " · "))
                    .font(.system(size: 12, weight: .medium))
            }
            if !moments.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(moments.suffix(5))) { m in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(clock(max(m.start, b.start))).font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText).frame(width: 58, alignment: .leading)
                            Text(DayStory.twelveHour(m.text)).font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if moments.count > 5 {
                        Text("+\(moments.count - 5) more")
                            .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    }
                }
            }
            ForEach(fixes) { f in
                Label(fixText(f), systemImage: "exclamationmark.circle")
                    .font(.system(size: 12)).foregroundStyle(.orange)
            }
            HStack(spacing: 8) {
                Menu {
                    ForEach(settings.tags.filter { $0 != b.label }, id: \.self) { tag in
                        Button(tag) { relabel(b, as: tag, running: isRunning) }
                    }
                    if b.label != "Break" && !isRunning { Button("Break") { relabel(b, as: nil, running: false) } }
                } label: {
                    Text(b.label.isEmpty ? "Fill in…" : "Change to…").font(.system(size: 12, weight: .medium))
                }
                .menuStyle(.button).buttonStyle(.bordered).controlSize(.small).fixedSize()
                if let undo = stripUndo {
                    Button("Undo") { _ = store.undoReview(undo); stripUndo = nil; refreshStory() }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                Spacer()
                Button("Open day") {
                    if let url = URL(string: "focus://dashboard") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.plainHit).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
            }
            .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(b.label.isEmpty ? Color.primary.opacity(0.05) : segmentColor(b.label).opacity(0.1)))
        .padding(.top, 4)
    }

    /// Past time is repainted (with Undo); the part inside the running
    /// block renames the timer from its start.
    private func relabel(_ b: Block, as label: String?, running: Bool) {
        if running, let label, let start = timer.sessionStartTime {
            if start.timeIntervalSince(b.start) >= 60 { _ = store.paintForReview(start: b.start, end: start, label: label) }
            timer.switchTo(label, at: start)
            stripUndo = nil
        } else {
            stripUndo = store.paintForReview(start: b.start, end: b.end, label: label)
        }
        selectedSegment = b.start
        refreshStory()
    }

    // MARK: - Controls

    private var controlBar: some View {
        FocusTransportControls(timer: timer, returnsFromBreak: true)
    }

    private var detailsButton: some View {
        Button { detent = detent == .small ? .large : .small } label: {
            Label(detent == .large ? "Hide details" : "Details", systemImage: detent == .large ? "chevron.up" : "chevron.down")
                .font(.system(size: 12, weight: .medium)).frame(minHeight: 36)
        }
        .buttonStyle(.plainHit)
        .foregroundStyle(Color.secondaryText)
        .help("Show or hide today's timeline and screen activity")
    }

    private func hm(_ minutes: Double) -> String {
        durationText(minutes: minutes)
    }

    private func clock(_ d: Date) -> String {
        d.formatted(date: .omitted, time: .shortened)
    }
}

/// Soft wash of the running category's color behind the popover's glass
/// (DESIGN.md idea 3); cross-fades when you switch.
struct CategoryWash: View {
    let color: Color
    var intensity: Double = 0.22

    var body: some View {
        ZStack {
            RadialGradient(colors: [color.opacity(intensity), .clear], center: .topLeading, startRadius: 0, endRadius: 320)
            RadialGradient(colors: [color.opacity(intensity * 0.6), .clear], center: .bottomTrailing, startRadius: 0, endRadius: 260)
        }
        .animation(.easeInOut(duration: 0.6), value: color)
        .allowsHitTesting(false)
    }
}

struct NativeGlassControl: ViewModifier {
    var prominent: Bool
    var tint: Color
    @Environment(\.colorScheme) private var colorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        Group {
            if #available(macOS 26.0, *) {
                if prominent { content.buttonStyle(.glassProminent).tint(tint) }
                else { content.buttonStyle(.glass) }
            } else {
                if prominent { content.buttonStyle(.borderedProminent).tint(tint) }
                else { content.buttonStyle(.bordered) }
            }
        }
        // On the light popover, plain glass matched the panel: Stop was a
        // floating square and Break a bare word (review 11/13).
        .overlay {
            if !prominent && colorScheme == .light {
                Capsule().strokeBorder(Color.black.opacity(0.12), lineWidth: 1).allowsHitTesting(false)
            }
        }
        .environment(\.controlActiveState, .active)
    }
}

struct FocusTransportControls: View {
    @ObservedObject var timer: TimerManager
    var returnsFromBreak = false
    var labeledBreak = true
    @Namespace private var glassNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var returning: Bool { returnsFromBreak && timer.isActive && timer.isOnBreak && !timer.currentLabel.isEmpty }
    private var tint: Color { timer.isActive && timer.isOnBreak && !returning ? TimerView.breakBlue : categoryColor(timer.currentLabel) }
    private var title: String {
        if returning { return "Back to \(timer.currentLabel)" }
        if timer.isRunning { return "Pause" }
        return timer.isActive ? "Resume" : "Start"
    }

    var body: some View {
        Group {
            if #available(macOS 26.0, *) { GlassEffectContainer(spacing: 8) { buttons } }
            else { buttons }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: timer.isActive)
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: timer.isOnBreak)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            if timer.isActive {
                control(id: "stop", prominent: false) {
                    Button { timer.reset() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 13)).frame(width: 36, height: 36)
                    }
                    .buttonBorderShape(.circle)
                    .help("Stop and save this session").accessibilityLabel("Stop")
                }
            }
            control(id: "playback", prominent: true) {
                Button {
                    if returning { timer.switchTo(timer.currentLabel) }
                    else if timer.isRunning { timer.pause() }
                    else if timer.isActive { timer.start() }
                    else { timer.startFocus() }
                } label: {
                    Label {
                        Text(title).lineLimit(1).minimumScaleFactor(0.8)
                    } icon: {
                        Image(systemName: returning ? "arrow.uturn.backward" : timer.isRunning ? "pause.fill" : "play.fill")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(colorScheme == .dark ? Color.white : Color.black)
                    .frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonBorderShape(.capsule).help(title)
            }
            if timer.isActive && !timer.isOnBreak {
                control(id: "break", prominent: false) {
                    Button { timer.startManualBreak(minutes: 0) } label: {
                        if labeledBreak {
                            Label("Break", systemImage: "cup.and.saucer").font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 4).frame(height: 36)
                        } else {
                            Image(systemName: "cup.and.saucer").font(.system(size: 14)).frame(width: 36, height: 36)
                        }
                    }
                    .buttonBorderShape(labeledBreak ? .capsule : .circle)
                    .help("Take a break").accessibilityLabel("Take a break")
                }
            }
        }
    }

    @ViewBuilder
    private func control<V: View>(id: String, prominent: Bool, @ViewBuilder content: () -> V) -> some View {
        if #available(macOS 26.0, *) {
            content().modifier(NativeGlassControl(prominent: prominent, tint: tint))
                .glassEffectID(id, in: glassNamespace)
        } else { content().modifier(NativeGlassControl(prominent: prominent, tint: tint)) }
    }
}

/// Floating glass capsule at the bottom of big windows, like Podcasts' Now
/// Playing bar: what's running, for how long, and the three controls.
/// Re-renders `content` on every timer tick; keep what's inside small.
struct TimerTicking<Content: View>: View {
    @ObservedObject var clock: TimerClock
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

struct NowPlayingBar: View {
    @ObservedObject var timer: TimerManager

    private var accent: Color {
        if timer.isActive && timer.isOnBreak { return TimerView.breakBlue }
        return timer.currentLabel.isEmpty ? .accentColor : categoryColor(timer.currentLabel)
    }

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(accent).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(timer.isActive ? (timer.isOnBreak ? "Break" : CategoryGroup.of(timer.currentLabel).rawValue) : "Nothing running")
                    .font(.system(size: 14, weight: .semibold))
                if let start = timer.sessionStartTime, timer.isActive {
                    Text((timer.isOnBreak ? "" : "\(timer.currentLabel) · ") + "since \(start.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            TimerTicking(clock: timer.clock) {
                Text(timer.timeString)
                    .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                    .contentTransition(.numericText())
                    .fixedSize()
            }
            FocusTransportControls(timer: timer).frame(minWidth: 250, maxWidth: 270)
        }
        .padding(.leading, 18)
        .padding(.trailing, 8)
        .frame(minHeight: 60)
        .frame(maxWidth: 580)
        .modifier(FloatingGlass())
        .padding(.bottom, 14)
    }
}

struct FloatingGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        } else {
            content.background(Capsule().fill(.regularMaterial)).shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }
}


/// "class 1–1:40, then leisure" → a preview of the blocks → Apply. Past
/// stretches are repainted (Undo restores them); a part reaching into what's
/// running now switches or carves the running block, which Undo can't revert,
/// so the preview says so.
@available(macOS 26.0, *)
struct LogFixView: View {
    /// Not observed: the timer publishes every second, which redrew this and
    /// relaid out the Day page around it. Apply re-checks the running block.
    let timer: TimerManager
    @ObservedObject var store: SessionStore
    let categories: [String]

    /// What the preview was computed against; Apply refuses if it moved.
    private struct Basis: Equatable {
        let rows: [String]
        let running: String
    }

    private struct Proposal {
        let blocks: [LogCorrection.Block]
        let basis: Basis
    }

    private enum Step {
        case typing(String?)
        case reading
        /// `whole` is the range as said when `shown` stops short of what's running.
        case preview(Proposal, whole: (Proposal, keeps: String)?, note: String?)
        case done([SessionStore.ReviewUndo], changedRunning: Bool, failed: Bool)
    }
    @State private var text = ""
    @State private var step: Step = .typing(nil)
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch step {
            case .typing(let note):
                HStack(spacing: 8) {
                    Image(systemName: "text.bubble").foregroundStyle(Color.secondaryText)
                    TextField("Fix the log", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .onSubmit { read() }
                }
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(Color.secondaryText) }
            case .reading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading “\(text)”…").font(.system(size: 12)).foregroundStyle(Color.secondaryText).lineLimit(1)
                }
            case .preview(let shown, let whole, let note):
                let blocks = shown.blocks
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(Color.secondaryText) }
                Text("“\(text)”").font(.system(size: 12)).foregroundStyle(Color.secondaryText).lineLimit(2)
                ForEach(blocks, id: \.start) { b in
                    HStack(spacing: 8) {
                        Text("\(clock(b.start))–\(clock(b.end))").font(.system(size: 12).monospacedDigit())
                            .frame(width: 128, alignment: .leading)
                        Circle().fill(b.category.map(categoryColor) ?? TimerView.breakBlue).frame(width: 8, height: 8)
                        Text(b.category ?? "Break").font(.system(size: 13, weight: .medium))
                        if touchesRunning(b) {
                            Text("now").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                        }
                    }
                }
                if let whole {
                    HStack(spacing: 6) {
                        Text("Keeps \(whole.keeps).")
                        Button("Change it too") { step = .preview(whole.0, whole: nil, note: nil) }
                            .buttonStyle(.plainHit).foregroundStyle(.primary).fontWeight(.semibold)
                    }
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                }
                if blocks.contains(where: touchesRunning) {
                    Text("This changes what's running now too; Undo won't revert that part.")
                        .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack {
                    Button("Apply") { apply(shown) }.keyboardShortcut(.defaultAction)
                    Button("Cancel") { step = .typing(nil) }
                }
            case .done(let undos, let changedRunning, let failed):
                HStack {
                    Label(failed ? "Partly fixed" : "Fixed", systemImage: failed ? "exclamationmark.circle" : "checkmark.circle.fill")
                        .foregroundStyle(failed ? .orange : .green)
                    Spacer()
                    if !undos.isEmpty && !changedRunning {
                        Button("Undo") {
                            let ok = undos.reversed().allSatisfy { store.undoReview($0) }
                            step = .typing(ok ? nil : "Couldn't undo all of it: the log changed since.")
                        }
                    }
                    Button("New") { text = ""; step = .typing(nil) }
                }
                .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(scheme == .dark ? .white.opacity(0.07) : .white.opacity(0.5)))
    }

    private func clock(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }

    private func touchesRunning(_ b: LogCorrection.Block) -> Bool {
        guard timer.isActive, let start = timer.sessionStartTime else { return false }
        return b.end.timeIntervalSince(max(b.start, start)) >= 60
    }

    private func read(note: String? = nil) {
        let said = text.trimmingCharacters(in: .whitespaces)
        guard !said.isEmpty else { return }
        step = .reading
        let now = Date()
        let live = [timer.currentInProgressSession, timer.currentInProgressBreak].compactMap { $0 }
            .map { WorkSession(startTime: $0.startTime, durationMinutes: now.timeIntervalSince($0.startTime) / 60,
                               type: $0.type, label: $0.label) }
        let log = (store.sessions + live)
            .filter { TimeIntegrity.end(of: $0) > now.addingTimeInterval(-24 * 3600) }
            .sorted { $0.startTime < $1.startTime }
            .map { (start: $0.startTime, end: TimeIntegrity.end(of: $0), label: $0.type.isBreak ? "Break" : ($0.label ?? "Focus")) }
        Task { @MainActor in
            let cloud: (@Sendable (String, String) async -> Data?)? = Coach.client.map { client in
                { @Sendable system, prompt in
                    let model = XAIClient.Model.fast
                    let schema = LogCorrection.cloudSchema(categories: categories)
                    let estimate = XAIClient.estimateUSD(model: model, text: system + prompt, images: 0, maxOutputTokens: 800)
                    return try? await Coach.budget.run(estimateUSD: estimate, model: model, purpose: "fix-log") {
                        try await client.complete(model: model, system: system, text: prompt, schema: schema,
                                                  maxOutputTokens: 800, timeout: 30)
                    }.json
                }
            }
            let blocks = await LogCorrection.propose(said, log: log, now: now, categories: categories, cloud: cloud)
            guard let blocks else { return step = .typing("Couldn't read that. Try times like 1:00–1:40.") }
            guard !blocks.isEmpty else { return step = .typing("Didn't find any times in that. Try “Class 1–1:40, then Leisure”.") }
            let label: String? = timer.isOnBreak ? nil : timer.currentLabel
            let running: (start: Date, category: String?)? = timer.isActive ? timer.sessionStartTime.map { ($0, label) } : nil
            let kept = LogCorrection.sparing(blocks, running: running, now: now)
            let whole = Proposal(blocks: blocks, basis: basis(for: blocks))
            if kept != blocks, let running {
                let keeps = "\(running.category ?? "Break") running since \(clock(running.start))"
                step = .preview(Proposal(blocks: kept, basis: basis(for: kept)), whole: (whole, keeps), note: note)
            } else {
                step = .preview(whole, whole: nil, note: note)
            }
        }
    }

    /// Saved rows the blocks touch, plus what's running and how.
    private func basis(for blocks: [LogCorrection.Block]) -> Basis {
        let lo = blocks.map(\.start).min() ?? Date(), hi = blocks.map(\.end).max() ?? Date()
        let rows = store.sessions.filter { TimeIntegrity.end(of: $0) > lo && $0.startTime < hi }
            .map { "\($0.id)|\($0.startTime.timeIntervalSince1970)|\($0.durationMinutes)|\($0.label ?? "")|\($0.type)" }
        let running = "\(timer.isActive)|\(timer.isRunning)|\(timer.isOnBreak)|\(timer.currentLabel)|\(timer.sessionStartTime?.timeIntervalSince1970 ?? 0)"
        return Basis(rows: rows.sorted(), running: running)
    }

    private func apply(_ proposal: Proposal) {
        let blocks = proposal.blocks
        // Something started or was saved since the preview (11/14: LeetCode
        // started on its own mid-sentence): read it again against the new log.
        guard basis(for: blocks) == proposal.basis else {
            return read(note: "The log changed while this was open, so this was read again. Check it, then Apply.")
        }
        var undos: [SessionStore.ReviewUndo] = []
        var changedRunning = false
        var failed = false
        let now = Date()
        for b in blocks.sorted(by: { $0.start < $1.start }) {
            let runStart = timer.isActive ? timer.sessionStartTime : nil
            let savedEnd = min(b.end, runStart ?? b.end)
            if savedEnd.timeIntervalSince(b.start) >= 60 {
                guard let u = store.paintForReview(start: b.start, end: savedEnd, label: b.category) else {
                    failed = true
                    break
                }
                undos.append(u)
            }
            guard let rs = runStart, b.end.timeIntervalSince(max(b.start, rs)) >= 60 else { continue }
            let from = max(b.start, rs)
            let running: String? = timer.isOnBreak ? nil : timer.currentLabel
            if b.end >= now.addingTimeInterval(-90) {
                guard b.category != running || from.timeIntervalSince(rs) > 60 else { continue }
                if let c = b.category { timer.switchTo(c, at: from) } else { timer.startManualBreak(minutes: 0, at: from) }
                changedRunning = true
            } else if timer.isRunning {
                timer.carveOut(from: from, to: b.end, as: b.category)
                changedRunning = true
            } else {
                failed = true
            }
        }
        step = .done(undos, changedRunning: changedRunning, failed: failed)
    }
}

/// The title and its menu, kept apart from TimerView: the popover redraws
/// every second (timer, screen readings), and each redraw rebuilt the open
/// menu, so its submenus flickered shut before you could click (11/14).
/// Redrawn only when what it shows changes. One level, no submenus: a
/// section per group, every category one click away.
struct CategoryMenu: View, Equatable {
    let title: String
    let accent: Color
    let renames: Bool
    let focus: [String]
    let wellbeing: [String]
    let life: [String]
    let pick: (String) -> Void
    let takeBreak: () -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.title == b.title && a.accent == b.accent && a.renames == b.renames
            && a.focus == b.focus && a.wellbeing == b.wellbeing && a.life == b.life
    }

    var body: some View {
        Menu {
            Text(renames ? "Rename this block to…" : "Focus on…")
            ForEach([CategoryGroup.school, .career, .learning], id: \.self) { g in
                let items = focus.filter { CategoryGroup.of($0, isLife: false) == g }
                if !items.isEmpty {
                    Section(g.rawValue) { ForEach(items, id: \.self) { t in Button(t) { pick(t) } } }
                }
            }
            if !wellbeing.isEmpty {
                Section("Wellbeing") { ForEach(wellbeing, id: \.self) { t in Button(t) { pick(t) } } }
            }
            if !life.isEmpty {
                Section("Life") { ForEach(life, id: \.self) { t in Button(t) { pick(t) } } }
            }
            Divider()
            Button("Break") { takeBreak() }
        } label: {
            HStack(spacing: 6) {
                Circle().fill(accent).frame(width: 10, height: 10)
                Text(title).font(.system(size: 22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plainHit)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(renames ? "Not what you're doing? Pick what it is (renames this block)" : "Pick what to focus on, or press Start and Focus names it")
    }
}

/// "Wrong?" beside what Focus reads in front: name its class (which also
/// sets its category) or its category. Equatable for the same reason as
/// `CategoryMenu`: a per-second redraw would close the open menu.
struct WrongMenu: View, Equatable {
    let window: String
    let category: String?
    let course: String?
    let study: [String]
    let other: [String]
    let pick: (String?, String?) -> Void

    static func == (a: Self, b: Self) -> Bool {
        a.window == b.window && a.category == b.category && a.course == b.course && a.study == b.study && a.other == b.other
    }

    var body: some View {
        Menu {
            Text("What's in front: \(window.prefix(50))")
            Section("Which class?") {
                ForEach(CoachCourse.known, id: \.code) { c in
                    item([c.code, CoachCourse.name(of: c.code)].compactMap { $0 }.joined(separator: " · "), current: c.code == course) {
                        pick(nil, c.code)
                    }
                }
                item("Not a class", current: false) { pick(nil, ScreenCourse.notAClass) }
            }
            Section("Or a category") {
                ForEach(study, id: \.self) { t in item(t, current: t == category) { pick(t, conflicting(t)) } }
            }
            Section("Something else") {
                ForEach(other, id: \.self) { t in item(t, current: t == category) { pick(t, conflicting(t)) } }
            }
        } label: {
            Text(question)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minHeight: 22)
                .background(Capsule().fill(Color.primary.opacity(0.1)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
                .frame(minHeight: 36)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plainHit)
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.vertical, -7)
        .padding(.trailing, -16)
        .help("Focus read this window wrong? Tell it the class or category and it learns the window. Or press ⌃⌥⌘ and the ' key from anywhere.")
    }

    /// About the window, not the block: "Not MATH 244?", "Not Admin?".
    private var question: String {
        guard let name = course ?? category else { return "What is it?" }
        return "Not \(name)?"
    }

    /// A category the window's class doesn't count toward means the class was wrong too.
    private func conflicting(_ category: String) -> String? {
        guard let course, ScreenCourse.category(of: course) != category else { return nil }
        return ScreenCourse.notAClass
    }

    @ViewBuilder
    private func item(_ title: String, current: Bool, _ action: @escaping () -> Void) -> some View {
        if current {
            Button(action: action) { Label(title, systemImage: "checkmark") }
        } else {
            Button(title, action: action)
        }
    }
}

/// Where the running subject was left last time; a tap reopens the page or app.
struct WhereWasIRow: View {
    let line: WhereWasI.Line
    let color: Color

    var body: some View {
        Button {
            if let url = line.url {
                NSWorkspace.shared.open(url)
            } else if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: line.bundle) {
                NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.forward.circle.fill").font(.system(size: 15)).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(line.topic.isEmpty ? line.text : line.topic)
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if let end = line.end {
                        Text("Continue from \(end.formatted(date: .omitted, time: .shortened))")
                            .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHit)
        .help(line.text + (line.url == nil ? "" : "\nOpens the page you were on"))
    }
}

struct LeetCodeSessionRow: View {
    let title: String?
    let seconds: Double
    let choose: () -> Void
    let done: () -> Void

    private var color: Color { categoryColor(FocusCategories.leetCode) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "curlybraces")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title ?? "LeetCode")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(title == nil ? "Choose the problem you're working on" : String(format: "%02d:%02d work time", Int(seconds) / 60, Int(seconds) % 60))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: 4)
            Button(title == nil ? "Choose" : "Done", action: title == nil ? choose : done)
                .buttonStyle(.plainHit)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .frame(height: 30)
                .background(Capsule().fill(color.opacity(0.16)))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

/// Start/stop stopwatch for one LeetCode attempt against the interview pace
/// for its difficulty (`LeetCodeAttempts`); ⌃⌥⌘] does the same from anywhere.
struct LeetCodeAttemptCard: View {
    @ObservedObject var store: LeetCodeAttemptStore
    /// The problem on screen now (title, difficulty), for an attempt not yet started.
    let problem: (title: String, difficulty: String)?
    /// "Solved 2× before · best 9:33" for this problem.
    var history: String? = nil
    /// Today's latest attempt that never made it into the solve log.
    var unlogged: LeetCodeAttempt? = nil
    var log: (LeetCodeAttempt) -> Void = { _ in }
    /// Log the problem on screen without timing it (the old Done).
    var logSolve: (() -> Void)? = nil

    private var color: Color { categoryColor(FocusCategories.leetCode) }

    var body: some View {
        let running = store.state.running
        let title = running.map { $0.title ?? "LeetCode attempt" } ?? problem?.title ?? "LeetCode attempt"
        let difficulty = running?.difficulty ?? problem?.difficulty
        let target = LeetCodeAttempts.target(difficulty)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "stopwatch").font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
                Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                if let difficulty { Text(difficulty).font(.system(size: 11)).foregroundStyle(Color.secondaryText) }
                Spacer(minLength: 4)
                Text("target \(target):00").font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.secondaryText)
            }
            HStack(alignment: .center, spacing: 12) {
                clock(running == nil ? 0 : store.state.elapsed(at: store.now), target: target)
                Spacer(minLength: 4)
                if running != nil {
                    Button { store.discard() } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.secondaryText)
                            .iconTarget()
                    }
                    .buttonStyle(.plainHit)
                    .help("Drop this attempt")
                }
                Button { store.toggle() } label: {
                    Label(running == nil ? "Start" : "Stop", systemImage: running == nil ? "play.fill" : "stop.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 16)
                        .frame(height: 34)
                        .background(Capsule().fill(running == nil ? color.opacity(0.2) : Color.red.opacity(0.18)))
                }
                .buttonStyle(.plainHit)
            }
            if history != nil || (logSolve != nil && store.state.running == nil && unlogged == nil) {
                HStack(spacing: 6) {
                    Text(history ?? "").font(.system(size: 11, weight: .medium).monospacedDigit()).lineLimit(1)
                    Spacer(minLength: 4)
                    if let logSolve, store.state.running == nil, unlogged == nil {
                        Button("Log solve", action: logSolve)
                            .buttonStyle(.plainHit)
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Capsule().fill(color.opacity(0.16)))
                    }
                }
            }
            if let u = unlogged {
                HStack(spacing: 6) {
                    Text("\(u.title ?? "Last attempt") in \(LeetCodeAttempts.clock(u.seconds)) isn't logged")
                        .font(.system(size: 11)).lineLimit(1)
                    Spacer(minLength: 4)
                    Button("Log it") { log(u) }
                        .buttonStyle(.plainHit)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(Capsule().fill(color.opacity(0.16)))
                }
            }
            Text(footer).font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.secondaryText).lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.08)))
    }

    private func clock(_ seconds: Double, target: Int) -> some View {
        let over = seconds > Double(target * 60)
        return VStack(alignment: .leading, spacing: 4) {
            Text(LeetCodeAttempts.clock(seconds))
                .font(.system(size: 34, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(store.isRunning ? (over ? Color.red : Color.primary) : Color.secondaryText)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(over ? Color.red : color)
                        .frame(width: g.size.width * min(1, seconds / Double(target * 60)))
                }
            }
            .frame(width: 120, height: 4)
        }
    }

    private var footer: String {
        let s = store.state.summary(on: Date())
        var parts: [String] = []
        if s.count == 0 { parts.append("No attempts today") } else {
            parts.append(s.count == 1 ? "1 attempt today" : "\(s.count) attempts today")
            parts.append("\(s.withinTarget) in time")
            if let m = s.medianSeconds { parts.append("median \(LeetCodeAttempts.clock(m))") }
        }
        return parts.joined(separator: " · ") + "  ·  ⌃⌥⌘]"
    }
}

/// The countdown to the interview the prep sprint is for (`PrepSprint`).
struct PrepSprintRow: View {
    let title: String
    let left: String
    let facts: String
    let prepping: Bool
    let start: () -> Void

    private var color: Color { categoryColor(FocusCategories.leetCode) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "flag.checkered")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(left).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(color)
                }
                Text("Prep: \(facts)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
            }
            if !prepping {
                Button("Prep", action: start)
                    .buttonStyle(.plainHit)
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule().fill(color.opacity(0.16)))
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 46)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(color.opacity(0.08)))
    }
}

struct LeetCodeDailyGoalRow: View {
    let count: Int
    let newCount: Int
    let redoCount: Int
    let minutes: Double
    let problemGoal: Int
    let minutesGoal: Int
    let tracking: Bool
    let start: () -> Void
    let open: () -> Void
    var activeTitle: String? = nil
    var activeSeconds: Double = 0
    var done: () -> Void = {}

    private var met: Bool {
        LeetCodeDailyGoal.isMet(problems: count, minutes: minutes, problemGoal: problemGoal, minutesGoal: minutesGoal)
    }
    private var color: Color { categoryColor(FocusCategories.leetCode) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: met ? "checkmark.circle.fill" : "curlybraces")
                    .foregroundStyle(met ? Color.good : color)
                Text(met ? "LeetCode · daily goal met" : "LeetCode today")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
            }
            progress("Problems", value: "\(count) solved · goal \(max(1, problemGoal))", fraction: Double(count) / Double(max(1, problemGoal)))
            if minutesGoal > 0 {
                progress("Focused time", value: "\(durationText(minutes: minutes)) / \(durationText(minutes: Double(minutesGoal)))",
                         fraction: minutes / Double(minutesGoal))
            }
            if let activeTitle {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(activeTitle).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("Work time").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                        Text(String(format: "%02d:%02d", Int(activeSeconds) / 60, Int(activeSeconds) % 60))
                            .font(.system(size: 13)).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            // Minutes count in the Career total above; this card is about problems.
            Text("\(newCount) new · \(redoCount) redo · from your log")
                .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            HStack(spacing: 12) {
                if activeTitle != nil {
                    Button(action: done) {
                        Text("Done with problem").font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Capsule().fill(color.opacity(0.16)))
                    }
                    .buttonStyle(.plainHit).frame(minHeight: 36)
                } else if tracking {
                    Label("Tracking LeetCode", systemImage: "timer")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                } else {
                    Button("Start LeetCode", action: start)
                        .font(.system(size: 12, weight: .semibold))
                        .buttonStyle(.plainHit).foregroundStyle(.primary)
                        .frame(minHeight: 36)
                }
                Spacer(minLength: 0)
                Button(action: open) {
                    Text(tracking && activeTitle == nil ? "Choose problem" : "Choose / log").font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plainHit).frame(minHeight: 36)
                    .help("Choose a problem or log a solve in LeetCode")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.primary.opacity(0.05)))
    }

    private func progress(_ title: String, value: String, fraction: Double) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).foregroundStyle(Color.secondaryText)
                Spacer()
                Text(value).monospacedDigit()
            }
            .font(.system(size: 12))
            // Drawn by hand: ProgressView's tint is ignored here and a met goal looked empty.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule().fill(fraction >= 1 ? Color.good : color)
                        .frame(width: max(6, geo.size.width * CGFloat(min(1, max(0, fraction)))))
                }
            }
            .frame(height: 6)
            .accessibilityElement().accessibilityLabel(title + ": " + value)
        }
    }
}
