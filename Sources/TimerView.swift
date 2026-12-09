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
    @ObservedObject var prep: PrepStore
    var onOpenApp: () -> Void
    var onOpenPrep: () -> Void
    var onOpenCircle: (() -> Void)? = nil
    @Binding var showDayReview: Bool
    @Binding var detent: Detent
    var initialShowPomodoro: Bool = false
    var initialShowAddRule: Bool = false
    var previewPomodoro: PomodoroSession? = nil
    @ObservedObject private var syncMonitor = CloudSyncMonitor.shared
    @ObservedObject private var streak = FocusStreakStore.shared
    @ObservedObject private var autopilot = AutopilotToast.shared
    @ObservedObject private var social = SocialStore.shared
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var rulesStore = TrackingRulesStore.shared
    @State private var showTeachBar = false
    @State private var showPomodoroComposer = false
    @State private var teachContextSnapshot: TeachingCompiler.ScreenContext? = nil
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false
    @State private var savedCategoryTotals: [String: Double] = [:]
    @State private var cachedScreenAttention: (category: String, since: Date)?
    @State private var cachedYesterdayHoles: Double = 0
    @State private var whereWasI: WhereWasI.Line?
    /// Minutes today the screen showed a life category during focus blocks.
    @State private var possibleDrift: Double = 0
    /// Minutes today the screen showed scrolling/social/Leisure windows (including pre-focus).
    @State private var todayScrollingMinutes: Double = 0
    @State private var topScrollCulprit: String? = nil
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

    private var showsPrepCardMain: Bool {
        guard profileStore.isEnabled(.interviewPrep) else { return false }
        return prep.isRunning || (timer.isActive && !timer.isOnBreak && [FocusCategories.leetCode, "Quant"].contains(timer.currentLabel))
    }

    @ViewBuilder
    private var circleAmbientRow: some View {
        if let friend = social.primaryLiveFriend, let pod = social.selectedPod {
            let mins = max(1, friend.elapsedSeconds(at: Date()) / 60)
            let alreadyInCoop = pod.activeCoop?.participantIds.contains(social.userId) == true
            HStack(spacing: 8) {
                Circle()
                    .fill(friend.status == .drifting ? Color.attention : Color.good)
                    .frame(width: 7, height: 7)
                Text("\(friend.displayName) · \(mins)m deep")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                if social.liveFocusingFriendsCount > 1 {
                    Text("+\(social.liveFocusingFriendsCount - 1)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 4)
                if !alreadyInCoop {
                    Button("Join") {
                        social.joinMemberBlock(friend, in: pod.id)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(CategoryGroup.school.color))
                    .buttonStyle(.plainHit)
                }
                Button {
                    onOpenCircle?()
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                }
                .buttonStyle(.plainHit)
                .help("Open Circle in Focus")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
        }
    }

    private var activePomodoro: PomodoroSession? {
        previewPomodoro ?? timer.pomodoro
    }

    var body: some View {
        VStack(spacing: 12) {
            topHeader
            hero
            if activePomodoro != nil {
                PomodoroStatusCard(timer: timer, previewSession: previewPomodoro)
            }
            quickActivityBar
            liveReadingBar
            autopilotAndPeepBar
            circleAmbientRow
            if !timer.isActive && activePomodoro == nil {
                if !settings.countUpTimer && !FocusCategories.isLife(timer.currentLabel) { presets }
            }
            if showsPrepCardMain {
                PrepPopoverCard(store: prep, openPrepHub: onOpenPrep)
            }
            attention
            controlBar
            if showPomodoroComposer && activePomodoro == nil {
                PomodoroComposerView(timer: timer, settings: settings) {
                    withAnimation(.easeInOut(duration: 0.16)) { showPomodoroComposer = false }
                }
            }
            if updater.isUpdaterAllowed, let staged = updater.stagedVersion {
                Button {
                    Task { await updater.installAvailableUpdate() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill").font(.system(size: 11, weight: .semibold))
                        Text("Focus \(staged) ready · Relaunch now")
                            .font(.system(size: 11.5, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(Color.good)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.good.opacity(0.11)))
                }
                .buttonStyle(.plainHit)
            }
            if showTeachBar {
                TeachFocusBar(
                    settings: settings,
                    runningBlock: running,
                    compact: true,
                    autoFocus: false,
                    showHeader: true,
                    onClose: { withAnimation(.easeInOut(duration: 0.16)) { showTeachBar = false } },
                    capturedContext: teachContextSnapshot
                )
                .padding(11)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                )
            }
            footerBar
            if detent == .large {
                Divider().opacity(0.45)
                focusTotals
                if !showsPrepCardMain && profileStore.isEnabled(.interviewPrep) {
                    PrepPopoverCard(store: prep, openPrepHub: onOpenPrep)
                }
                wellbeingTotals
                if let whereWasI { WhereWasIRow(line: whereWasI, color: categoryColor(timer.currentLabel)) }
                dayStrip
                if #available(macOS 26.0, *), LogCorrection.available {
                    LogFixView(timer: timer, store: store, categories: settings.tags)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .onAppear {
            isVisible = true
            if initialShowPomodoro { showPomodoroComposer = true }
            if initialShowAddRule { showTeachBar = true }
            teachContextSnapshot = rulesStore.currentScreenContext(runningBlock: running)
            refreshFocusTotals(store.sessions)
            refreshAttention()
        }
        .onDisappear {
            isVisible = false
            if !initialShowAddRule { showTeachBar = false }
            if !initialShowPomodoro { showPomodoroComposer = false }
        }
        .onReceive(store.$sessions) {
            refreshFocusTotals($0)
            if isVisible { refreshAttention() }
        }
        .onReceive(ScreenWatcher.shared.sampleDidRecord) {
            if isVisible { refreshAttention() }
        }
        .task(id: "\(isVisible)|\(detent.rawValue)") {
            guard isVisible, detent == .large else { return }
            while !Task.isCancelled {
                refreshDrift()
                refreshStory()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .task(id: running) {
            if isVisible { refreshAttention() }
            guard let running, running != "Break", !FocusCategories.isLife(running) else { whereWasI = nil; return }
            whereWasI = await CoachDayWorker.whereWasI(running: running)
        }
        .onChange(of: settings.lifeTags) { _, _ in refreshFocusTotals(store.sessions) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            refreshFocusTotals(store.sessions)
            if isVisible { refreshAttention() }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: detent)
    }

    private func refreshAttention() {
        let now = Date()
        cachedYesterdayHoles = Calendar.current.component(.hour, from: now) < 12
            ? store.untrackedMinutes(on: store.reviewWindow().from)
            : 0
        if let running, running != "Break", settings.screenWatch,
           let block = ScreenWatcher.shared.activities(from: Calendar.current.startOfDay(for: now), to: now)
               .last(where: { $0.device == nil && now.timeIntervalSince($0.end) < 90 }),
           let c = block.category, c != running, now.timeIntervalSince(block.start) >= 60 {
            cachedScreenAttention = (c, block.start)
        } else {
            cachedScreenAttention = nil
        }
    }

    /// Shown next to focus, never subtracted: the screen can mislabel, and
    /// paper or iPad study looks like nothing on the Mac.
    private func refreshDrift() {
        guard settings.screenWatch else {
            possibleDrift = 0
            todayScrollingMinutes = 0
            topScrollCulprit = nil
            return
        }
        let now = Date()
        let day = Calendar.current.startOfDay(for: now)
        let live = [timer.currentInProgressSession].compactMap { $0 }
            .map { WorkSession(startTime: $0.startTime, durationMinutes: now.timeIntervalSince($0.startTime) / 60,
                               type: $0.type, label: $0.label) }
        let today = store.sessions.filter { TimeIntegrity.end(of: $0) > day } + live
        possibleDrift = ScreenWatcher.shared.drifts(sessions: today, from: day, to: now).reduce(0) { $0 + $1.minutes }

        let spans = ScreenWatcher.shared.spans(from: day, to: now)
            .filter { !$0.bundleID.hasPrefix("ios:") && ScreenWatcher.userIgnored[$0.bundleID] == nil }
        var scrollMins = 0.0
        var byName: [String: Double] = [:]
        for s in spans {
            let start = max(s.start, day), end = min(s.end, now)
            let mins = end.timeIntervalSince(start) / 60
            guard mins > 0 else { continue }
            let isScroll = s.category == "Leisure"
                || ScreenClassificationPolicy.isSocialFeed(title: s.title)
                || ScreenClassificationPolicy.isYouTubeHome(title: s.title)
                || ScreenClassificationPolicy.isNewspaper(title: s.title)
                || ScreenClassificationPolicy.isPersonalMediaApp(app: s.app, bundle: s.bundleID)
            if isScroll {
                scrollMins += mins
                let name = FocusStreak.name(app: s.app, title: s.title, url: nil, category: s.category ?? "Leisure", labelSource: s.source)
                byName[name, default: 0] += mins
            }
        }
        todayScrollingMinutes = scrollMins
        topScrollCulprit = byName.max(by: { $0.value < $1.value })?.key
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
        let isLegacy = profileStore.isLegacyPersonalInstall
        let byGroup = todayFocusByCategory.filter { $0.value > 0.5 }
            .reduce(into: [CategoryGroup: [String: Double]]()) { $0[CategoryGroup.of($1.key, isLife: false), default: [:]][$1.key] = $1.value }
        let groups = [CategoryGroup.school, .career, .learning].filter { (byGroup[$0]?.values.reduce(0, +) ?? 0) > 2 }
        let directCats = todayFocusByCategory.filter { $0.value > 2 }.sorted { $0.value > $1.value }
        let hasFocusPills = isLegacy ? groups.count > 1 : !directCats.isEmpty
        if hasFocusPills || possibleDrift >= 1 || todayScrollingMinutes >= 1 {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Focus today")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                    Spacer()
                    if todayScrollingMinutes >= 1 {
                        let culprit = topScrollCulprit.flatMap { $0.hasSuffix(" browsing") ? nil : " · \($0)" } ?? ""
                        Text("\(hm(todayScrollingMinutes)) scrolling\(culprit)")
                            .font(.system(size: 12)).foregroundStyle(todayScrollingMinutes >= 30 ? Color.attention : Color.secondaryText)
                            .help("Screen-seen news, Facebook, social, and entertainment windows today.")
                    } else if possibleDrift >= 1 {
                        Text("\(hm(possibleDrift)) off-task")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            .help("The screen showed a non-focus category during focus blocks.")
                    }
                }
                if isLegacy {
                    if !groups.isEmpty { FlowLayout(spacing: 8) {
                        ForEach(groups, id: \.self) { g in
                            let parts = (byGroup[g] ?? [:]).sorted { $0.value > $1.value }
                            HStack(spacing: 6) {
                                Circle().fill(g.color).frame(width: 7, height: 7)
                                Text(g.displayName).font(.system(size: 13, weight: .medium))
                                Text(hm(parts.reduce(0) { $0 + $1.value })).font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.secondaryText)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Capsule().fill(Color.primary.opacity(0.05)))
                            .accessibilityElement(children: .combine)
                            .help(parts.map { "\($0.key) \(hm($0.value))" }.joined(separator: " · "))
                        }
                    } }
                } else if !directCats.isEmpty {
                    FlowLayout(spacing: 8) {
                        ForEach(directCats, id: \.key) { cat, mins in
                            HStack(spacing: 6) {
                                Circle().fill(categoryColor(cat)).frame(width: 7, height: 7)
                                Text(cat).font(.system(size: 13, weight: .medium))
                                Text(hm(mins)).font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.secondaryText)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(Capsule().fill(Color.primary.opacity(0.05)))
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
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

    // MARK: - Header & Hero

    private var topHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            categoryMenu
            Spacer(minLength: 8)
            Button(action: onOpenApp) {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow").font(.system(size: 11, weight: .semibold))
                    Text("Open").font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plainHit)
            .help("Open the full Focus app window")
            .accessibilityLabel("Open Focus")
        }
    }

    private var hero: some View {
        HStack(alignment: .center, spacing: 18) {
            goalRing
            VStack(alignment: .leading, spacing: 4) {
                TimerTicking(clock: timer.clock) {
                    Text(heroClockText)
                        .font(.system(size: 46, weight: .semibold, design: .rounded).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        // No per-second roll: each animation frame relaid out the whole
                        // popover (~12 a second, 11/13 profile: 68% of the main thread).
                        .contentTransition(.numericText())
                    subline
                }
                streakPill
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
    }

    private var heroClockText: String {
        if let p = previewPomodoro, p.showsCountdownInClock { return p.countdownClockText }
        return timer.primaryClockText
    }

    /// The ring measures focus, so it takes the running category's color only
    /// when that's a focus category; otherwise the day's main focus color, so a
    /// green Exercise ring never reads as "3h 57m of Exercise".
    private var ringColor: Color {
        let label = timer.currentLabel
        if timer.isActive, !timer.isOnBreak, !label.isEmpty, !FocusCategories.isLife(label) { return categoryColor(label) }
        if let top = todayFocusByCategory.max(by: { $0.value < $1.value })?.key { return categoryColor(top) }
        return Color.primary.opacity(0.45)
    }

    /// Secondary to the timer: clean Fitness-style ring, with a green check once met.
    private var goalRing: some View {
        TimelineView(.everyMinute) { _ in
            let goal = Double(max(settings.dailyGoal, 1))
            let hours = todayFocusMinutes / 60
            let met = settings.dailyGoal > 0 && hours >= goal
            ZStack {
                Circle().stroke(Color.primary.opacity(0.08), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: min(1, hours / goal))
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: hours)
                if met {
                    Circle()
                        .trim(from: 0, to: min(1, hours / goal - 1))
                        .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                VStack(spacing: 1) {
                    Text(hm(todayFocusMinutes))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                    if met {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(Color.good)
                    } else if settings.dailyGoal > 0 {
                        Text("of \(settings.dailyGoal)h").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    }
                }
            }
            .frame(width: 76, height: 76)
            .help(met
                  ? "Today's \(settings.dailyGoal)h goal is met\(settings.dailyGoal == DeepFocusGuidance.cognitiveCeilingHours ? " — near the ~4h cognitive limit for deep learning" : "")"
                  : (settings.dailyGoal == DeepFocusGuidance.cognitiveCeilingHours
                     ? "Focus today toward your 4h goal (~4h is the cognitive limit for deep learning)"
                     : "Focus today toward your \(settings.dailyGoal)h goal"))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(hm(todayFocusMinutes)) focus today\(met ? ", goal met" : ", goal \(settings.dailyGoal) hours")")
        }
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

    /// The group, not the category (CATEGORIES.md) on legacy installs; direct category name on custom adaptive workspaces.
    private var title: String {
        if onBreak { return "Break" }
        if timer.isActive && !timer.currentLabel.isEmpty {
            return profileStore.isLegacyPersonalInstall ? CategoryGroup.of(timer.currentLabel).displayName : timer.currentLabel
        }
        if timer.labelPickedByHand && !timer.currentLabel.isEmpty {
            return profileStore.isLegacyPersonalInstall ? CategoryGroup.of(timer.currentLabel).displayName : timer.currentLabel
        }
        return (settings.screenWatch && settings.screenAutoAlways) ? "Watching screen" : "Ready"
    }

    /// 1-click activity switcher right inside the menu bar popover — no dropdown hunting needed.
    private var quickActivityBar: some View {
        let focusTags = settings.tags.filter { !settings.lifeTags.contains($0) }
        let lifeTags = settings.tags.filter { settings.lifeTags.contains($0) }
        return FlowLayout(spacing: 6) {
            ForEach(focusTags, id: \.self) { tag in
                let isSelected = timer.isActive && !onBreak && timer.currentLabel == tag
                let c = categoryColor(tag)
                Button {
                    switchActivity(tag)
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(c)
                            .frame(width: 6, height: 6)
                        Text(tag)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? c : Color.primary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        Capsule()
                            .fill(isSelected ? c.opacity(0.16) : Color.primary.opacity(0.055))
                            .overlay(Capsule().strokeBorder(isSelected ? c.opacity(0.45) : .clear, lineWidth: 1))
                    )
                }
                .buttonStyle(.plainHit)
                .help(isSelected ? "Currently tracking \(tag)" : "Switch to \(tag) in 1 click")
            }

            Button {
                if !onBreak { timer.startManualBreak(minutes: 0) }
            } label: {
                HStack(spacing: 4) {
                    Circle().fill(Self.breakBlue).frame(width: 6, height: 6)
                    Text("Break").font(.system(size: 11.5, weight: onBreak ? .semibold : .medium))
                }
                .foregroundStyle(onBreak ? Self.breakBlue : Color.secondaryText)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    Capsule()
                        .fill(onBreak ? Self.breakBlue.opacity(0.16) : Color.primary.opacity(0.045))
                        .overlay(Capsule().strokeBorder(onBreak ? Self.breakBlue.opacity(0.4) : .clear, lineWidth: 1))
                )
            }
            .buttonStyle(.plainHit)
            .help("Take a break")

            if !lifeTags.isEmpty {
                let onScreen = lifeTags.filter { ["Admin", "Leisure", "Reading"].contains($0) }
                let awayLife = lifeTags.filter { !["Admin", "Leisure", "Reading"].contains($0) }
                Menu {
                    if !onScreen.isEmpty {
                        Section("On screen") {
                            ForEach(onScreen, id: \.self) { tag in
                                Button(lifeMenuLabel(tag)) { switchActivity(tag) }
                            }
                        }
                    }
                    if !awayLife.isEmpty {
                        Section("Away & everyday") {
                            ForEach(awayLife, id: \.self) { tag in
                                Button(tag) { switchActivity(tag) }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("Other")
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .foregroundStyle(Color.secondaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Color.primary.opacity(0.045)))
                }
                .menuStyle(.button)
                .buttonStyle(.plainHit)
                .menuIndicator(.hidden)
                .help("Switch to Admin, Leisure, Exercise, Meals, Class, Sleep…")
                .accessibilityLabel("Other categories")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func lifeMenuLabel(_ tag: String) -> String {
        switch tag {
        case "Admin": return "Admin (email & errands)"
        case "Leisure": return "Leisure (news, Facebook, browsing)"
        case "Reading": return "Reading (books & articles)"
        default: return tag
        }
    }

    private func switchActivity(_ tag: String) {
        if timer.isActive && !onBreak && timer.currentLabel == tag { return }
        let from = timer.isActive ? (onBreak ? "Break" : timer.currentLabel) : nil
        timer.switchTo(tag)
        ScreenCoach.shared?.recordManualNudge(from: from, to: tag, isRename: false, since: Date(), via: "popover-pill")
    }

    /// "What Focus thinks you're doing", always visible so the user can see the reasoning,
    /// tinted orange when the screen disagrees with the running focus block.
    @ViewBuilder
    private var liveReadingBar: some View {
        let label = timer.currentLabel
        let reading = streak.reading.flatMap { $0.category == WindowTimeline.privateCategory || $0.bundle.isEmpty ? nil : $0 }
        let runningFocus = timer.isActive && !onBreak && !label.isEmpty ? label : nil
        if let reading {
            let seenCategory = reading.state == .labeled ? reading.category : nil
            let offTask: Bool = {
                guard let runningFocus, let c = seenCategory, c != runningFocus else { return false }
                return FocusCategories.isLife(c) || c == "Break"
            }()
            let headline: String = {
                switch reading.state {
                case .unread: return "Reading your screen…"
                case .unsure: return "Not sure yet what this is"
                case .labeled:
                    guard let c = seenCategory else { return "Not sure yet what this is" }
                    if offTask { return "Looks like \(c), not \(runningFocus ?? c)" }
                    if let course = reading.course, course != c { return "Looks like \(c) · \(course)" }
                    return "Looks like \(c)"
                }
            }()
            let dot = offTask ? Color.attention : (seenCategory.map(categoryColor) ?? Color.secondaryText)
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: offTask ? "exclamationmark.triangle.fill" : "eye")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(dot)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(headline)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(offTask ? Color.attention : Color.primary)
                        .lineLimit(1)
                    Text(reading.detail.isEmpty ? reading.app : reading.detail)
                        .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                        .lineLimit(1).truncationMode(.tail)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .help("What Focus thinks you're doing right now, from the window in front. Wrong? teaches it.")
                if reading.state != .unread {
                    WrongMenu(window: reading.title.isEmpty ? reading.app : reading.title, category: reading.category,
                              course: reading.course,
                              study: settings.tags.filter { !settings.lifeTags.contains($0) },
                              other: settings.tags.filter { settings.lifeTags.contains($0) }) { category, course in
                        ReadingCorrection.apply(category: category, course: course, timer: timer, via: "popover")
                    }
                    .equatable()
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(offTask ? Color.attention.opacity(0.10) : Color.primary.opacity(0.05)))
        } else if !timer.isActive, timer.labelPickedByHand, !label.isEmpty {
            HStack(spacing: 6) {
                Circle().fill(categoryColor(label)).frame(width: 7, height: 7)
                Text("\(label) selected").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    @ViewBuilder
    private var autopilotAndPeepBar: some View {
        let now = Date()
        if let recent = autopilot.recentSwitches.first(where: { !$0.undone && now.timeIntervalSince($0.at) < 180 }) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(categoryColor(recent.accentCategory))
                Text(recent.headline)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                Spacer()
                Button("Undo") { autopilot.undo(id: recent.id) }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .buttonStyle(.plainHit)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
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
                Text(sublineText).foregroundStyle(Color.secondaryText)
            }
        }
        .font(.system(size: 12))
        .lineLimit(timer.isActive ? 1 : 2)
        .fixedSize(horizontal: false, vertical: true)
        .minimumScaleFactor(0.85)
    }

    /// How long you've studied with nothing else in front (`FocusStreakStore`).
    @ViewBuilder
    private var streakPill: some View {
        if streak.focusing, streak.minutes >= 1, timer.isActive, !onBreak {
            let best = streak.bestMinutes > streak.minutes ? " · best \(streak.bestMinutes)m" : ""
            HStack(spacing: 4) {
                Image(systemName: "flame.fill").font(.system(size: 10)).foregroundStyle(.orange)
                Text("\(streak.minutes)m focused\(best)").font(.system(size: 11, weight: .medium)).monospacedDigit()
            }
            .foregroundStyle(.primary.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .padding(.top, 2)
            .help("Study with nothing else in front. AI chats about the work count; Messages, feeds and other apps end it after 5 seconds.")
        }
    }

    private var sublineText: String {
        if let p = activePomodoro, (p.holdReason == nil || p.holdReason == .paused) {
            var parts: [String] = []
            switch p.phase {
            case .work:
                if p.plan.hasBreaks {
                    parts.append("Until \(p.plan.breakMinutes)m break")
                } else {
                    parts.append("Left of \(PomodoroPlan.formatMinutes(p.totalTargetMinutes))")
                }
                let workedMins = Int((timer.isActive ? timer.currentElapsedSeconds : p.roundElapsedSeconds) / 60)
                if workedMins >= 1 {
                    parts.append("\(workedMins)m worked")
                } else {
                    parts.append("Ends \(clock(Date().addingTimeInterval(p.roundRemainingSeconds)))")
                }
            case .awaitingBreak:
                parts.append("Round done")
            case .breakPhase:
                parts.append("\(p.plan.breakMinutes)m break · back at \(clock(Date().addingTimeInterval(p.breakRemainingSeconds)))")
            case .awaitingResume:
                parts.append("Break up")
            case .completed:
                parts.append("\(PomodoroPlan.formatMinutes(p.totalTargetMinutes)) hit")
            }
            if timer.isBlockingActive { parts.append("Sites blocked") }
            return parts.joined(separator: " · ")
        }
        guard timer.isActive else {
            return (settings.screenWatch && settings.screenAutoAlways)
                ? "Auto-starts when you work — or tap Start for paper/iPad"
                : "Pick a category or Pomodoro to start"
        }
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
                let windows = ScreenWatcher.shared.correct(from: from, to: tag, since: start)
                ReadingCorrection.logRename(from: from, to: tag, windows: windows, since: start)
                ScreenCoach.shared?.recordManualNudge(from: from, to: tag, isRename: true, since: start, via: "popover")
            }
        } else if timer.isActive || FocusCategories.isLife(tag) {
            if !(timer.isActive && !timer.isOnBreak && timer.currentLabel == tag) {
                let from = timer.isActive ? (timer.isOnBreak ? "Break" : timer.currentLabel) : nil
                timer.switchTo(tag)
                ScreenCoach.shared?.recordManualNudge(from: from, to: tag, isRename: false, since: Date(), via: "popover")
            }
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

    /// Today's highest-impact fix from the day story: a class tracked as
    /// something else (5m+), or a gap of 20 minutes or more. The running block's
    /// screen disagreement already has its own line.
    private var todayFix: DayStory.Fix? {
        let dismissed = Set(UserDefaults.standard.stringArray(forKey: DayStoryPage.dismissedKey) ?? [])
        return (story.story?.fixes ?? []).filter { f in
            guard !dismissed.contains(f.id), !f.running else { return false }
            switch f.kind {
            case .calendar: return f.minutes >= 5
            case .untracked: return f.minutes >= 20
            case .screenDiffers: return false
            }
        }
        .max { $0.minutes < $1.minutes }
    }

    /// At most one, most urgent first. Yesterday's holes only in the morning:
    /// after noon they're in the End of Day review instead of nagging.
    private var currentAttention: Attention? {
        if store.saveError != nil { return .storage("Couldn't save your log. Is the disk full?") }
        if let gb = store.lowDiskGB { return .storage(String(format: "Disk almost full: %.1f GB left", gb)) }
        if let screen = cachedScreenAttention {
            return .screen(category: screen.category, since: screen.since)
        }
        if syncMonitor.health == .failing { return .sync("iCloud sync is failing. See Settings.") }
        if syncMonitor.health == .stale { return .sync("iCloud hasn't synced in 3 days.") }
        if let f = todayFix { return .fix(f) }
        if cachedYesterdayHoles >= 15 { return .yesterday(cachedYesterdayHoles) }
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

    private var footerBar: some View {
        HStack(spacing: 6) {
            detailsButton
            if activePomodoro == nil {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        showPomodoroComposer.toggle()
                        if showPomodoroComposer { showTeachBar = false }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "timer")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Pomodoro")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(showPomodoroComposer ? Color.accentColor : Color.secondaryText)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(Capsule().fill(showPomodoroComposer ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plainHit)
                .help("Commit to a timed block with scheduled Pomodoro breaks")
            }
            Button {
                if !showTeachBar {
                    teachContextSnapshot = rulesStore.currentScreenContext(runningBlock: running)
                }
                withAnimation(.easeInOut(duration: 0.16)) {
                    showTeachBar.toggle()
                    if showTeachBar { showPomodoroComposer = false }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: showTeachBar ? "plus.circle.fill" : "plus.circle")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Add rule")
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(showTeachBar ? Color.accentColor : Color.secondaryText)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(Capsule().fill(showTeachBar ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plainHit)
            .help("Save a rule for what an app, website, or habit should count as")
        }
    }

    private var detailsButton: some View {
        Button { detent = detent == .small ? .large : .small } label: {
            HStack(spacing: 5) {
                Text(detent == .large ? "Hide timeline" : "Timeline & log")
                    .font(.system(size: 11.5, weight: .medium))
                Image(systemName: detent == .large ? "chevron.up" : "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHit)
        .foregroundStyle(Color.secondaryText)
        .help("Show or hide today's timeline and quick log fix")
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
    private var tint: Color {
        if timer.isActive && timer.isOnBreak && !returning { return TimerView.breakBlue }
        if !timer.isActive && !timer.labelPickedByHand { return .accentColor }
        return timer.currentLabel.isEmpty ? .accentColor : categoryColor(timer.currentLabel)
    }
    private var title: String {
        if returning { return "Back to \(timer.currentLabel)" }
        if timer.isRunning { return "Pause" }
        return timer.isActive ? "Resume" : "Start now"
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
/// Child `View` structs inside `content` must accept the `UInt64` tick value
/// (or observe `clock` directly), otherwise SwiftUI view-diffing skips their `body`.
struct TimerTicking<Content: View>: View {
    @ObservedObject var clock: TimerClock
    private let content: (UInt64) -> Content

    init(clock: TimerClock, @ViewBuilder content: @escaping (UInt64) -> Content) {
        self.clock = clock
        self.content = content
    }

    init(clock: TimerClock, @ViewBuilder content: @escaping () -> Content) {
        self.clock = clock
        self.content = { _ in content() }
    }

    var body: some View { content(clock.tick) }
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
                Text(timer.isActive ? (timer.isOnBreak ? "Break" : CategoryGroup.of(timer.currentLabel).displayName) : "Nothing running")
                    .font(.system(size: 14, weight: .semibold))
                if let start = timer.sessionStartTime, timer.isActive {
                    Text((timer.isOnBreak ? "" : "\(timer.currentLabel) · ") + "since \(start.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            TimerTicking(clock: timer.clock) {
                HStack(spacing: 6) {
                    Text(timer.primaryClockText)
                        .font(.system(size: 17, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                        .fixedSize()
                    if let badge = timer.pomodoroMenuBarBadge {
                        Text(badge)
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(accent)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.14)))
                    }
                }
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
                    Section(g.displayName) { ForEach(items, id: \.self) { t in Button(t) { pick(t) } } }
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
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Capsule().fill(Color.primary.opacity(0.09)))
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plainHit)
        .menuIndicator(.hidden)
        .fixedSize()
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


