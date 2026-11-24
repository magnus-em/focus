import SwiftUI
import SwiftData
import FocusCore


/// Shared SwiftData container. CloudKit sync is on by default — the build
/// is properly entitled for `iCloud.com.magnus.focustracker` and we want
/// Mac ↔ iPad sync. The previous one-off async crash during
/// `NSCloudKitMirroringDelegate._performSetupRequest` was triggered by a
/// mass-delete from the practice-history Reset button burning through
/// CloudKit's setup queue all at once — a one-shot, not a structural
/// problem. We re-enable sync by default and also force-clear any
/// stale `cloudKitSyncEnabled = false` that the previous safety override
/// may have written to UserDefaults, so the iPad starts catching up on
/// the next launch.
private let focusContainer: ModelContainer = {
    // One-time recovery: previous builds force-disabled sync after the
    // crash. Force-clear that flag so this launch re-enables iCloud.
    // (Idempotent — removing a missing key is a no-op.)
    UserDefaults.standard.removeObject(forKey: "cloudKitSyncEnabled")

    let useCloud = UserDefaults.standard.object(forKey: "cloudKitSyncEnabled") as? Bool ?? true
    do {
        return try FocusModelContainer.make(cloudKitSync: useCloud)
    } catch {
        // Cloud setup can fail (no entitlement on a stripped build, no
        // iCloud login, network down at launch). Fall back to local-only
        // so the app still opens; sync resumes the next time it succeeds.
        print("[FocusContainer] CloudKit container init failed, falling back to local-only: \(error)")
        return try! FocusModelContainer.make(cloudKitSync: false)
    }
}()

private func runOneShotMigration() {
    let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    let appDir = appSupport.appendingPathComponent("Focus")
    try? FileManager.default.createDirectory(at: appDir, withIntermediateDirectories: true)
    let result = FocusMigration.migrateIfNeeded(container: focusContainer, appSupportDir: appDir)
    if !result.alreadyMigrated {
        print("[FocusMigration] sessions=\(result.sessions) problems=\(result.problems) homework=\(result.homework) days=\(result.dayRecords) scratch=\(result.scratch)")
    }
    // Strict dedup at startup — safe because the key includes whole-second
    // start, type, label, AND duration rounded to 0.01 min. Two genuinely
    // distinct sessions (even back-to-back 60-min Quant blocks) won't match
    // because their startTime seconds differ. Only byte-identical CloudKit
    // double-imports collapse.
    let removed = FocusMigration.dedupeWorkSessions(container: focusContainer)
    if removed > 0 { print("[FocusMigration] startup dedup removed \(removed) duplicate session(s)") }

    // Recover any local rows that lack CloudKit metadata — these are
    // invisible to NSPersistentCloudKit and won't sync. Re-inserts them
    // through the SwiftData API so the export pipeline picks them up.
    let recovered = FocusMigration.recoverOrphanSessions(container: focusContainer)
    if recovered > 0 { print("[FocusMigration] startup recovered \(recovered) orphan session(s) for CK sync") }
}

@main
struct FocusApp: App {
    @NSApplicationDelegateAdaptor(FocusAppDelegate.self) private var appDelegate
    @StateObject private var timerManager: TimerManager
    @StateObject private var sessionStore: SessionStore
    @StateObject private var settings: AppSettings
    @StateObject private var problemStore: ProblemStore
    @StateObject private var homeworkStore: HomeworkStore
    @StateObject private var scratchStore: ScratchStore
    @StateObject private var browserStore: BrowserStore
    @StateObject private var dayStore: DayStore
    @StateObject private var dashboardController: DashboardWindowController
    @StateObject private var onboardingController: OnboardingWindowController
    @StateObject private var practiceStore: PracticeStore
    @StateObject private var masteryStore: MasteryStore
    @StateObject private var answerOverridesStore: AnswerOverridesStore
    @StateObject private var practiceController: PracticeWindowController
    @StateObject private var zetamacStore: ZetamacStore
    @StateObject private var zetamacController: ZetamacWindowController
    @StateObject private var prepStore: PrepStore
    @StateObject private var recallStore: RecallStore
    @StateObject private var recallController: RecallWindowController

    init() {
        // Must observe before focusContainer (lazy) starts mirroring, or the setup event is missed.
        CloudSyncMonitor.shared.start()
        runOneShotMigration()
        StoreBackup.runDailyIfNeeded(container: focusContainer)
        // Menu-bar apps can stay open for days; re-check so each day still gets a backup.
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in
            DispatchQueue.global(qos: .utility).async {
                StoreBackup.runDailyIfNeeded(container: focusContainer)
            }
        }

        let store = SessionStore(container: focusContainer)
        let appSettings = AppSettings()
        let timer = TimerManager()
        timer.recoverPartialSession(into: store)
        timer.sessionStore = store
        store.runningSince = { [weak timer] in timer?.isActive == true ? timer?.sessionStartTime : nil }
        timer.settings = appSettings
        timer.applySettings()
        let stateSync = TimerStateSync(container: focusContainer)
        timer.stateSync = stateSync
        timer.localBroadcast = LocalTimerBroadcast(deviceID: stateSync.deviceID)

        // Construct stores that other stores depend on FIRST so we can
        // share one instance (rather than two HomeworkStores with separate
        // ModelContexts diverging on @Published caches).
        let homework = HomeworkStore(container: focusContainer)
        let mastery = MasteryStore(container: focusContainer)

        _sessionStore        = StateObject(wrappedValue: store)
        _settings            = StateObject(wrappedValue: appSettings)
        _timerManager        = StateObject(wrappedValue: timer)
        let problems = ProblemStore(container: focusContainer)
        _problemStore        = StateObject(wrappedValue: problems)
        _homeworkStore       = StateObject(wrappedValue: homework)
        let scratch = ScratchStore(container: focusContainer)
        _scratchStore        = StateObject(wrappedValue: scratch)
        let days = DayStore(container: focusContainer)
        let dashboard = DashboardWindowController()
        _dayStore            = StateObject(wrappedValue: days)
        _dashboardController = StateObject(wrappedValue: dashboard)
        let practice = PracticeStore(container: focusContainer, homeworkStore: homework)
        practice.attach(masteryStore: mastery)
        _practiceStore       = StateObject(wrappedValue: practice)
        _masteryStore        = StateObject(wrappedValue: mastery)
        let answerOverrides = AnswerOverridesStore()
        _answerOverridesStore = StateObject(wrappedValue: answerOverrides)
        let practiceCtrl = PracticeWindowController()
        _practiceController  = StateObject(wrappedValue: practiceCtrl)
        let zetamac = ZetamacStore()
        _zetamacStore        = StateObject(wrappedValue: zetamac)
        let zetamacCtrl = ZetamacWindowController()
        _zetamacController   = StateObject(wrappedValue: zetamacCtrl)
        let onboarding = OnboardingWindowController()
        _onboardingController = StateObject(wrappedValue: onboarding)
        let prep = PrepStore(lcCatalog: .shared, problemStore: problems, sessionStore: store, settings: appSettings)
        prep.timer = timer
        _prepStore           = StateObject(wrappedValue: prep)
        let recall = RecallStore(container: focusContainer)
        let recallCtrl = RecallWindowController()
        _recallStore         = StateObject(wrappedValue: recall)
        _recallController    = StateObject(wrappedValue: recallCtrl)
        timer.onFocusSegmentSaved = { session in
            guard appSettings.recallAfterSession, session.isFocus,
                  session.durationMinutes >= Double(appSettings.recallMinMinutes) else { return }
            DispatchQueue.main.async {
                RecallPanel.shared.show(session: session, store: recall, settings: appSettings)
            }
        }

        SiteBlocker.cleanupIfNeeded()

        let browser = BrowserStore(container: focusContainer)
        _browserStore        = StateObject(wrappedValue: browser)

        let openMain: (DashboardDestination?) -> Void = { section in
            dashboard.open(
                container: focusContainer,
                sessionStore: store,
                problemStore: problems,
                homeworkStore: homework,
                settings: appSettings,
                dayStore: days,
                timerManager: timer,
                browserStore: browser,
                prepStore: prep,
                scratchStore: scratch,
                recallStore: recall,
                section: section,
                openZetamac: { zetamacCtrl.open(store: zetamac) },
                openPractice: {
                    practiceCtrl.open(store: practice, homeworkStore: homework,
                                      masteryStore: mastery, answerOverridesStore: answerOverrides)
                },
                openRecall: { recallCtrl.open(store: recall, settings: appSettings, sessionStore: store) },
                openReview: {
                    EveningReviewWindowController.shared.open(store: store, days: days, settings: appSettings, timer: timer, recall: recall)
                },
                openOnboarding: { onboarding.open(settings: appSettings) }
            )
        }
        prep.openPrepHub = { openMain(.prep) }
        FocusAppDelegate.onReopen = { openMain(nil) }
        FocusAppDelegate.onOpenSection = { openMain($0) }

        BrowserBridge.shared.stateProvider = {
            BrowserBridge.State(
                blocking: timer.shouldBlockSites,
                domains: appSettings.blockedSites.map(SiteBlocker.cleanDomain).filter { !$0.isEmpty },
                label: timer.isOnBreak ? "Break" : timer.currentLabel,
                isFocus: timer.isFocusRunning,
                onBreak: timer.isActive && timer.isOnBreak,
                paused: timer.isActive && !timer.isRunning,
                bypassAllowed: !timer.isFocusRunning,
                sessionStart: timer.sessionStartTime.map { $0.timeIntervalSince1970 * 1000 },
                todayBlocked: browser.blockCount(since: Calendar.current.startOfDay(for: Date())),
                darkPages: .init(mode: appSettings.darkPagesMode, from: appSettings.darkPagesFrom, to: appSettings.darkPagesTo,
                                 brightness: appSettings.darkPagesBrightness, contrast: appSettings.darkPagesContrast),
                leetCodeAsk: prep.historyAsk
            )
        }
        BrowserBridge.shared.onEvents = { browser.ingest($0) }
        BrowserBridge.shared.onDarkPages = { dark in
            appSettings.darkPagesMode = dark.mode
            appSettings.darkPagesFrom = dark.from
            appSettings.darkPagesTo = dark.to
            appSettings.darkPagesBrightness = dark.brightness
            appSettings.darkPagesContrast = dark.contrast
        }
        BrowserBridge.shared.onReaderSave = { page in
            await ReaderStore.shared.save(page, label: timer.isOnBreak ? "Break" : timer.currentLabel, wasFocus: timer.isFocusRunning)
        }
        BrowserBridge.shared.onLeetCodeHistory = { prep.importHistory($0) }
        BrowserBridge.shared.observeDarkPages(appSettings)
        BrowserBridge.shared.start()

        CommitmentReminder.shared.install(dayStore: days, settings: appSettings) {
            EveningReviewWindowController.shared.open(store: store, days: days, settings: appSettings, timer: timer, recall: recall)
        }
        CommitmentReminder.shared.onOtherTap = { id in
            if id == PrepStore.nudgeID || id == "leetcode-nudge" {
                prep.openPrepHub?()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification,
            object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                if !appSettings.hasCompletedOnboarding {
                    onboarding.open(settings: appSettings)
                }
                // Restore windows that were open at the previous quit. The
                // active-problem snapshot (PracticeStore) and last-results
                // history (ZetamacStore) are already rehydrated from disk;
                // this just brings their windows back so the user lands
                // where they left off rather than having to navigate from
                // the popover every relaunch.
                if PracticeWindowController.wasOpenAtQuit {
                    practiceCtrl.open(store: practice,
                                      homeworkStore: homework,
                                      masteryStore: mastery,
                                      answerOverridesStore: answerOverrides)
                }
                if ZetamacWindowController.wasOpenAtQuit {
                    zetamacCtrl.open(store: zetamac)
                }
            }
        }

        QuickSwitch.shared = QuickSwitch(timer: timer, settings: appSettings, days: days)
        QuickSwitch.shared?.openDashboard = { openMain(.day) }
        QuickSwitch.shared?.openSection = { openMain($0) }
        QuickSwitch.shared?.openZetamac = {
            zetamacCtrl.open(store: zetamac)
        }
        if appSettings.needsCommitmentToday, let text = days.todayRecord?.commitmentText, !text.isEmpty {
            appSettings.markCommitmentDone(text: text)
        }
        AwayCoach.shared = AwayCoach(timer: timer, store: store, settings: appSettings, days: days)
        ScreenCoach.shared = ScreenCoach(timer: timer, settings: appSettings, days: days)
        InsightsStore.shared.leetCodeProvider = { [weak problems, weak prep] in
            let fromPrep = (prep?.reps ?? []).filter { $0.track == .swe }.map(\.date)
            let legacy = (problems?.problems ?? []).filter {
                $0.domain == .swe && ($0.url.contains("leetcode.com/problems") || $0.source.caseInsensitiveCompare("LeetCode") == .orderedSame)
            }.map(\.date)
            var merged = fromPrep
            for d in legacy where !fromPrep.contains(where: { abs($0.timeIntervalSince(d)) < 300 }) {
                merged.append(d)
            }
            return merged
        }
        FocusModes.shared.start(timer: timer)
        CoachDayWorker.shared.start(store: store, days: days, settings: appSettings)
        DayBriefPublisher.shared.start(store: store, timer: timer, settings: appSettings)
        _ = CourseRosterStore.shared
        CourseHubStore.shared.refresh()
        RecruitingStore.shared.start()
        LiveBriefingStore.shared.start(sessionStore: store, settings: appSettings, timerManager: timer)
        StrategistStore.shared.openSection = { openMain($0) }
        StrategistStore.shared.openZetamac = { zetamacCtrl.open(store: zetamac) }
        StrategistStore.shared.start(sessionStore: store, settings: appSettings, timerManager: timer, prepStore: prep)
        AgentHarnessBridge.shared.start(sessionStore: store, settings: appSettings, timerManager: timer, prepStore: prep)
        CoachChatStore.shared.categoriesProvider = { [weak appSettings] in
            appSettings?.tags ?? ["Math", "SWE", "LeetCode", "AI", "HW", "Quant", "Recruiting", "Reading", "Class", "Admin", "Leisure"]
        }
        CoachChatStore.shared.todayLogProvider = { [weak store, weak timer] in
            let todayStart = Calendar.current.startOfDay(for: Date())
            var out: [(start: Date, end: Date, label: String)] = (store?.sessions ?? []).compactMap { s in
                let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
                guard end > todayStart else { return nil }
                return (max(s.startTime, todayStart), end, s.type == .work ? (s.label ?? "Focus") : "Break")
            }
            if let timer, timer.isActive, let start = timer.sessionStartTime {
                out.append((max(start, todayStart), Date(), timer.isOnBreak ? "Break" : timer.currentLabel))
            }
            return out.sorted { $0.start < $1.start }
        }
        CoachChatStore.shared.applyLogFix = { [weak store, weak timer] blocks in
            guard let store else { return [] }
            let runningStart = timer?.isActive == true ? timer?.sessionStartTime : nil
            let now = Date()
            var undos: [SessionStore.ReviewUndo] = []
            for b in blocks {
                let saved: String? = b.category
                if let rs = runningStart, b.end > rs {
                    if rs.timeIntervalSince(b.start) >= 60,
                       let u = store.paintForReview(start: b.start, end: rs, label: saved) { undos.append(u) }
                    if b.end >= now.addingTimeInterval(-60) {
                        if let label = saved {
                            timer?.switchTo(label, at: max(b.start, rs))
                        } else {
                            timer?.startManualBreak(minutes: 0, at: max(b.start, rs))
                        }
                    } else {
                        timer?.carveOut(from: max(b.start, rs), to: b.end, as: saved)
                    }
                } else if let u = store.paintForReview(start: b.start, end: b.end, label: saved) {
                    undos.append(u)
                }
            }
            return undos
        }
        CoachChatStore.shared.undoLogFix = { [weak store] undos in
            guard let store else { return }
            for u in undos.reversed() { _ = store.undoReview(u) }
        }
        QuickSwitch.shared?.openGallery = { name, dark in
            // "dashboard-calendar@2026-11-04~day-calendar": that day, in that layout, scrolled to that section.
            let scrollParts = name.split(separator: "~", maxSplits: 1).map(String.init)
            let parts = scrollParts[0].split(separator: "@", maxSplits: 1).map(String.init)
            let base = parts[0]
            let galleryDay = parts.count > 1 ? ISO8601DateFormatter.dayOnly.date(from: parts[1]) : nil
            let galleryScroll = scrollParts.count > 1 ? scrollParts[1] : nil
            switch base {
            case "dashboard", "dashboard-review", "dashboard-trends", "dashboard-week", "dashboard-calendar", "dashboard-classic",
                 "dashboard-courses", "dashboard-recruiting",
                 "dashboard-insights", "dashboard-prep", "dashboard-ask", "dashboard-reader", "dashboard-notes", "dashboard-settings":
                let dest: String = switch base {
                case "dashboard-trends", "dashboard-week": "Week"
                case "dashboard-courses": "Courses"
                case "dashboard-recruiting": "Recruiting"
                case "dashboard-insights": "Insights"
                case "dashboard-prep": "Interview Prep"
                case "dashboard-ask": "Ask Focus"
                case "dashboard-reader": "Reading List"
                case "dashboard-notes": "Notes"
                case "dashboard-settings": "Settings"
                default: "Today"
                }
                DesignGallery.show(
                    DashboardView(sessionStore: store, problemStore: problems, homeworkStore: homework, settings: appSettings,
                                  dayStore: days, timerManager: timer, browserStore: browser,
                                  prepStore: prep, scratchStore: scratch, recallStore: recall,
                                  initialDestination: dest,
                                  initialDay: galleryDay,
                                  initialLayout: base == "dashboard-calendar" ? "calendar" : base == "dashboard-classic" ? "classic" : nil,
                                  initialScroll: galleryScroll)
                    .modelContainer(focusContainer),
                    name: name, dark: dark, size: NSSize(width: 1240, height: 860))
            case "prep-today", "prep-bank", "prep-readiness", "leetcode-stats", "leetcode-grind":
                let prepTab: PrepHubView.Tab = (base == "prep-readiness" || base == "leetcode-stats") ? .readiness
                    : base == "prep-bank" ? .bank : .today
                DesignGallery.show(PrepHubView(store: prep, settings: appSettings, initialTab: prepTab),
                    name: name, dark: dark, size: NSSize(width: 1140, height: 960))
            case "prep-debrief":
                let sample = prep.catalog.first { $0.track == .ml } ?? prep.catalog.first
                let sw = CompletedStopwatch(
                    itemID: sample?.id, title: sample?.title ?? "Causal Multi-Head Attention",
                    track: sample?.track ?? .ml, difficulty: sample?.difficulty ?? .medium,
                    targetMinutes: sample?.targetMinutes ?? 25,
                    startedAt: Date().addingTimeInterval(-1240), endedAt: Date()
                )
                DesignGallery.show(PrepDebriefSheet(store: prep, item: sample, stopwatch: sw, previewRating: .solid),
                    name: name, dark: dark, size: NSSize(width: 510, height: 590))
            case "card":
                let m = AwayPromptModel(icon: "eye", title: "Looks like Math", subtitle: "since 8:41 PM · 1m on screen",
                                        question: "Reviewing posets and chains for the MATH 244 midterm.",
                                        keep: "Still SWE", options: ["Math"], tags: appSettings.tags)
                DesignGallery.show(AwayPromptView(model: m).padding(20), name: name, dark: dark, size: NSSize(width: 380, height: 220))
            case "wakeup-card":
                DesignGallery.show(WakeUpCardView(store: StrategistStore.shared, awayMinutes: 95, onDismiss: {}).padding(20),
                                   name: name, dark: dark, size: NSSize(width: 440, height: 430))
            case "review":
                DesignGallery.show(EveningReviewView(store: store, days: days, settings: appSettings, timer: timer, recall: recall) {},
                                   name: name, dark: dark, size: NSSize(width: 620, height: 900))
            case "commitment", "morning-correction":
                DesignGallery.show(CommitmentView(settings: appSettings, dayStore: days, store: store, timer: timer,
                                                  isShowing: .constant(true), preview: true),
                                   name: name, dark: dark, size: NSSize(width: 360, height: 850))
            case "yesterday-recall", "yesterday-recall-reveal":
                DesignGallery.show(YesterdayRecallView(
                    recall: recall, store: store, journalShortcut: "",
                    focusCategories: Set(appSettings.tags).subtracting(appSettings.lifeTags),
                    coursePrefixes: ClassCalendar.shared.coursePrefixes, onFillGaps: {}, onDone: {},
                    previewRecord: .galleryPreview, previewRevealed: name == "yesterday-recall-reveal"),
                    name: name, dark: dark, size: NSSize(width: 360, height: 760))
            case "next-block":
                DesignGallery.show(ScrollView {
                    NextBlockEditor(action: .constant(""), category: .constant("Math"), target: .constant(""),
                        tags: appSettings.tags, suggestion: .init(action: "Work through one example of a partial order",
                        category: "Math", source: "Your start-with note")).padding(16)
                }, name: name, dark: dark, size: NSSize(width: 360, height: 530))
            case "trust-scorecard":
                DesignGallery.show(ScrollView { TrustScorecardView(watcher: ScreenWatcher.shared, day: Date(), sessions: [], preview: true).padding(16) },
                                   name: name, dark: dark, size: NSSize(width: 620, height: 690))
            case "where-was-i":
                DesignGallery.show(VStack(alignment: .leading, spacing: 12) {
                    WhereWasIRow(line: .init(text: "Last time on MATH 244 (12:52 PM): Inclusion–exclusion for ball distributions; you asked: Why inclusion-exclusion on (b) but not (c)?", url: nil, bundle: "com.openai.chat", topic: "Inclusion–exclusion for ball distributions", end: Date().addingTimeInterval(-7200)), color: categoryColor("Math"))
                    WhereWasIRow(line: .init(text: "Last time on SWE (Tue 4:50 PM): Two Sum with a hash map", url: URL(string: "https://leetcode.com/problems/two-sum/"), bundle: "com.google.Chrome", topic: "Two Sum with a hash map", end: Date().addingTimeInterval(-3600)), color: categoryColor("SWE"))
                }.padding(16), name: name, dark: dark, size: NSSize(width: 360, height: 160))
            case "reader":
                DesignGallery.show(ReaderView(), name: name, dark: dark, size: NSSize(width: 1180, height: 800))
            case "learned-labels":
                DesignGallery.show(ScrollView { LearnedLabelReviewView(preview: true).padding(16) },
                                   name: name, dark: dark, size: NSSize(width: 360, height: 650))
            default:
                var spec = name.replacingOccurrences(of: "popover-", with: "")
                let detent: TimerView.Detent? = switch spec.last {
                case "s": .small
                case "l": .large
                default: nil
                }
                if detent != nil { spec.removeLast() }
                let tab = Int(spec) ?? 0
                DesignGallery.show(
                    PopoverContent(
                        timerManager: timer, sessionStore: store, settings: appSettings, problemStore: problems,
                        homeworkStore: homework, scratchStore: scratch, dayStore: days,
                        practiceStore: practice, homeworkStoreForPractice: homework, zetamacStore: zetamac,
                        prepStore: prep, recallStore: recall,
                        openSection: { _ in }, openOnboarding: {}, openPractice: {}, openZetamac: {},
                        openRecall: {}, initialTab: tab, initialDetent: detent
                    ).modelContainer(focusContainer),
                    name: name, dark: dark, size: NSSize(width: 360, height: tab == 0 ? (detent == .large ? 740 : 460) : 640))
            }
        }
        QuickSwitch.shared?.openReview = {
            EveningReviewWindowController.shared.open(store: store, days: days, settings: appSettings, timer: timer, recall: recall)
        }
        QuickSwitch.shared?.openRecall = {
            recallCtrl.open(store: recall, settings: appSettings, sessionStore: store)
        }
        QuickSwitch.shared?.openPrep = { openMain(.prep) }

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { _ in
            timer.saveOnQuit()
            MainActor.assumeIsolated { ScreenWatcher.shared.save(sync: true) }
            if SiteBlocker.hasStaleEntries() { SiteBlocker.unblockAll() }
        }
    }

    private func openMainWindow(section: DashboardDestination? = nil) {
        dashboardController.open(
            container: focusContainer,
            sessionStore: sessionStore,
            problemStore: problemStore,
            homeworkStore: homeworkStore,
            settings: settings,
            dayStore: dayStore,
            timerManager: timerManager,
            browserStore: browserStore,
            prepStore: prepStore,
            scratchStore: scratchStore,
            recallStore: recallStore,
            section: section,
            openZetamac: { zetamacController.open(store: zetamacStore) },
            openPractice: {
                practiceController.open(store: practiceStore,
                                        homeworkStore: homeworkStore,
                                        masteryStore: masteryStore,
                                        answerOverridesStore: answerOverridesStore)
            },
            openRecall: { recallController.open(store: recallStore, settings: settings, sessionStore: sessionStore) },
            openReview: {
                EveningReviewWindowController.shared.open(store: sessionStore, days: dayStore, settings: settings, timer: timerManager, recall: recallStore)
            },
            openOnboarding: { onboardingController.open(settings: settings) }
        )
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverContent(
                timerManager: timerManager,
                sessionStore: sessionStore,
                settings: settings,
                problemStore: problemStore,
                homeworkStore: homeworkStore,
                scratchStore: scratchStore,
                dayStore: dayStore,
                practiceStore: practiceStore,
                homeworkStoreForPractice: homeworkStore,
                zetamacStore: zetamacStore,
                prepStore: prepStore,
                recallStore: recallStore,
                openSection: { section in openMainWindow(section: section) },
                openOnboarding: { onboardingController.open(settings: settings) },
                openPractice: {
                    practiceController.open(store: practiceStore,
                                            homeworkStore: homeworkStore,
                                            masteryStore: masteryStore,
                                            answerOverridesStore: answerOverridesStore)
                },
                openZetamac: { zetamacController.open(store: zetamacStore) },
                openRecall: { recallController.open(store: recallStore, settings: settings, sessionStore: sessionStore) }
            )
            .modelContainer(focusContainer)
        } label: {
            if timerManager.isActive || prepStore.isRunning || prepStore.activeMock != nil {
                TimerTicking(clock: timerManager.clock) {
                    MenuBarTitle(timer: timerManager, settings: settings, prep: prepStore)
                }
            } else {
                Image(nsImage: MenuBarRing.mark)
            }
        }
        .menuBarExtraStyle(.window)
    }
}

/// "School  24:13" (the group) and, during focus, the stretch without a distraction
/// counting up ("🔥 12:05"), or what ended it and for how long ("Messages 0:34").
struct MenuBarTitle: View {
    @ObservedObject var timer: TimerManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var prep: PrepStore
    @ObservedObject private var streak = FocusStreakStore.shared

    var body: some View {
        if let m = prep.activeMock, m.finishedAt == nil {
            let elapsed = PrepClock.format(m.elapsedTotal(at: prep.now))
            let cpText: String = {
                if let alert = m.activeCheckpointAlert(at: prep.now) {
                    return "  ·  \(alert.title)"
                }
                if let next = m.nextCheckpoint(at: prep.now) {
                    return "  ·  @\(next.minute)m \(next.title)"
                }
                return " / \(m.preset.totalMinutes):00"
            }()
            let t = "Mock \(elapsed)\(cpText)"
            Text(t).accessibilityLabel("Timed mock interview \(t)")
        } else if let r = prep.state.running {
            let t = "\(r.track.rawValue)  \(PrepClock.format(r.elapsed(at: prep.now))) / \(r.targetMinutes):00"
            Text(t).accessibilityLabel("Interview prep attempt \(t)")
        } else {
            main
        }
    }

    @ViewBuilder
    private var main: some View {
        let name = timer.isOnBreak ? "Break" : timer.currentLabel.isEmpty ? "Focus" : CategoryGroup.of(timer.currentLabel).rawValue
        let title = "\(name)  \(timer.menuBarTimeText)"
        if let extra {
            Image(nsImage: Self.image(title, symbol: extra.symbol, extra.text))
                .accessibilityLabel("\(title), \(extra.symbol == nil ? "" : "without a distraction ")\(extra.text)")
        } else {
            Text(title)
        }
    }

    private var extra: (symbol: String?, text: String)? {
        guard settings.menuBarStreak, timer.isRunning, !timer.isOnBreak else { return nil }
        let now = Date()
        var out: (symbol: String?, text: String)
        if let since = streak.since {
            out = ("flame.fill", Self.clock(now.timeIntervalSince(since)))
        } else if let away = streak.away {
            out = (nil, "\(Self.short(away.name)) \(Self.clock(now.timeIntervalSince(away.since)))")
        } else {
            return nil
        }
        if settings.menuBarReading, let r = streak.reading, r.category != WindowTimeline.privateCategory {
            out.text += "   ·   " + Self.describe(r)
        }
        return out
    }

    /// "HW: hw2.ipynb — hw2", "unsure: Downloads", "not read yet: Walk through…".
    static func describe(_ r: FocusStreakStore.Reading) -> String {
        let head: String
        switch r.state {
        case .unread: head = "not read yet"
        case .unsure: head = "unsure"
        case .labeled: head = r.course ?? r.category ?? "no label"
        }
        let d = r.detail.count > 36 ? r.detail.prefix(35).trimmingCharacters(in: .whitespaces) + "…" : r.detail
        return "\(head): \(d)"
    }

    @MainActor private static var imageCacheKey = ""
    @MainActor private static var imageCacheValue: NSImage?
    @MainActor private static var symbolCache: [String: NSImage] = [:]

    /// The menu bar drops symbols inside a Text, so this line is drawn as one template image.
    /// Memoized on its exact string + symbol inputs so redundant SwiftUI passes skip CoreText allocation.
    @MainActor
    static func image(_ title: String, symbol: String?, _ text: String) -> NSImage {
        let pointSize = NSFont.menuBarFont(ofSize: 0).pointSize
        let key = "\(title)|\(symbol ?? "")|\(text)|\(pointSize)"
        if key == imageCacheKey, let cached = imageCacheValue { return cached }
        let font = NSFont.monospacedDigitSystemFont(ofSize: pointSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let line = NSMutableAttributedString(string: title + "   ", attributes: attrs)
        if let symbol {
            let symKey = "\(symbol)|\(pointSize)"
            let img: NSImage? = symbolCache[symKey] ?? {
                let created = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: font.pointSize - 1, weight: .regular))
                if let created { symbolCache[symKey] = created }
                return created
            }()
            if let img {
                let a = NSTextAttachment()
                a.image = img
                a.bounds = NSRect(x: 0, y: (font.capHeight - img.size.height) / 2, width: img.size.width, height: img.size.height)
                line.append(NSAttributedString(attachment: a))
                line.append(NSAttributedString(string: " ", attributes: attrs))
            }
        }
        line.append(NSAttributedString(string: text, attributes: attrs))
        let size = line.size()
        let img = NSImage(size: NSSize(width: ceil(size.width), height: ceil(size.height)), flipped: false) { rect in
            line.draw(in: rect)
            return true
        }
        img.isTemplate = true
        imageCacheKey = key
        imageCacheValue = img
        return img
    }

    static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// "Leisure browsing" → "Leisure", "ChatGPT (Leisure)" → "ChatGPT".
    static func short(_ name: String) -> String {
        var n = name
        if let i = n.range(of: " (") { n = String(n[..<i.lowerBound]) }
        if n.hasSuffix(" browsing") { n = String(n.dropLast(" browsing".count)) }
        return n
    }
}

struct PopoverContent: View {
    @ObservedObject var timerManager: TimerManager
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var problemStore: ProblemStore
    @ObservedObject var homeworkStore: HomeworkStore
    @ObservedObject var scratchStore: ScratchStore
    @ObservedObject var dayStore: DayStore
    @ObservedObject var practiceStore: PracticeStore
    @ObservedObject var homeworkStoreForPractice: HomeworkStore
    @ObservedObject var zetamacStore: ZetamacStore
    @ObservedObject var prepStore: PrepStore
    @ObservedObject var recallStore: RecallStore
    let openSection: (DashboardDestination?) -> Void
    let openOnboarding: () -> Void
    let openPractice: () -> Void
    let openZetamac: () -> Void
    let openRecall: () -> Void
    /// Gallery screenshots open a given page and sheet size.
    var initialTab: Int? = nil
    var initialDetent: TimerView.Detent? = nil

    @State private var selectedTab = 0
    @AppStorage("quickPanelDetails") private var expandedStored = false
    @AppStorage("quickPanelCompactResetV2") private var didResetToCompact = false
    /// Gallery shots set this instead of the stored size, so a screenshot
    /// never changes how your own popover opens.
    @State private var detentOverride: TimerView.Detent?
    @State private var showYesterdayRecall = false
    @State private var showCommitment = false
    @State private var reviewTarget: DayRecord? = nil
    @State private var showDayReview = false
    // Prevents onAppear re-triggering commitment (and microphone requests) after each session end
    @AppStorage("lastCommitmentPromptDay") private var lastCommitmentPromptDay: Double = 0

    /// The content's own height, measured once per change. A fixed frame means
    /// AppKit's per-frame min/max size checks don't lay out the whole popover
    /// again (11/13 profile: the Break/Back animations got a few frames each).
    @State private var contentHeight: CGFloat = 460

    var body: some View {
        popoverBody
            .frame(width: 360)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                if abs(h - contentHeight) > 0.5 { contentHeight = h }
            }
            .frame(width: 360, height: contentHeight, alignment: .top)
            .background(PopoverWindowFitter())
            .popoverPanel(tint: washColor)
            .onAppear {
                if let initialTab { selectedTab = initialTab }
                if let initialDetent { detentOverride = initialDetent }
                if initialDetent == nil && !didResetToCompact {
                    expandedStored = false
                    didResetToCompact = true
                }
                // Force "today"-scoped views to re-evaluate every time the
                // popover opens. Without this, a menu-bar app that's been
                // running since yesterday would still display yesterday's
                // dayStart, today-focus minutes, etc. — the underlying
                // computeds are correct, but SwiftUI doesn't know to call
                // them again until an @Published fires.
                sessionStore.touchForToday()
                dayStore.touchForToday()

                // Backfill today's DayRecord with settings.todayCommitment
                // for installs that committed before commitment history was
                // tracked per-day. Idempotent: only runs if the record has
                // no text yet.
                if !settings.needsCommitmentToday,
                   !settings.todayCommitment.isEmpty,
                   (dayStore.todayRecord?.commitmentText ?? "").isEmpty {
                    dayStore.setCommitment(text: settings.todayCommitment)
                }

                // The reverse: today's record has the commitment (made here or
                // on the iPad) but the synced date says otherwise. Re-mark it,
                // which also pushes the right date to the other devices.
                if settings.needsCommitmentToday,
                   let text = dayStore.todayRecord?.commitmentText, !text.isEmpty {
                    settings.markCommitmentDone(text: text)
                }

                let todayStart = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
                if dayStore.isDayStarted && settings.needsCommitmentToday
                    && lastCommitmentPromptDay < todayStart {
                    lastCommitmentPromptDay = todayStart
                    showCommitment = true
                }
                // Catch unreviewed past commitments — surfaces a Yes/No prompt
                // for yesterday (or earlier) so the streak stays honest. Only
                // when the morning commitment isn't currently in the way.
                if settings.commitmentEnabled, !showCommitment, let pending = dayStore.pendingReviewDay() {
                    reviewTarget = pending
                }
            }
    }

    private var practiceElapsedShort: String {
        let s = Int(practiceStore.elapsedSeconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    /// MM:SS countdown for the active Math Sprint, surfaced on the
    /// popover button so the user can see at a glance the game is alive
    /// (without reopening the window).
    private var zetamacLiveTimeShort: String {
        let s = zetamacStore.liveSecondsLeft
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    private var washColor: Color {
        guard dayState == .open, selectedTab == 0 else { return .clear }
        if timerManager.isActive && timerManager.isOnBreak { return TimerView.breakBlue }
        return timerManager.currentLabel.isEmpty ? .clear : categoryColor(timerManager.currentLabel)
    }

    private var moreItems: [TimerView.MoreItem] {
        return [
            .init(title: "Open Focus", icon: "macwindow") { openSection(nil) },
            .init(title: "Courses", icon: "books.vertical") { openSection(.courses) },
            .init(title: "Recruiting", icon: "briefcase") { openSection(.recruiting) },
            .init(title: "Insights", icon: "chart.line.uptrend.xyaxis") { openSection(.insights) },
            .init(title: "Ask Focus", icon: "bubble.left.and.text.bubble.right") { openSection(.ask) },
            .init(title: "Reading List", icon: "book", badge: readerInbox > 0 ? "\(readerInbox)" : nil) {
                openSection(.reader)
            },
            .init(title: "Math Sprint", icon: "plus.forwardslash.minus",
                  badge: zetamacStore.isGameActive ? zetamacLiveTimeShort : (zetamacStore.bestScore > 0 ? "best \(zetamacStore.bestScore)" : nil),
                  divider: true,
                  action: openZetamac),
            .init(title: "Stat 110 Practice", icon: "scope",
                  badge: practiceStore.isActive ? practiceElapsedShort : (dueReviewBadge > 0 ? "\(dueReviewBadge) due" : nil),
                  action: openPractice),
            .init(title: "Recall", icon: "brain.head.profile", badge: recallDue > 0 ? "\(recallDue) due" : nil, action: openRecall),
            .init(title: "Settings…", icon: "gearshape", divider: true) { openSection(.settings) },
            .init(title: "End Day", icon: "moon") {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { dayStore.endDay() }
                if dayStore.todayCommitmentNeedsReview, let r = dayStore.todayRecord {
                    reviewTarget = r
                }
                openSection(.day)
            },
            .init(title: "Quit Focus", icon: "power") { NSApplication.shared.terminate(nil) },
        ]
    }

    private var dueReviewBadge: Int { homeworkStoreForPractice.dueForReview.count }
    private var recallDue: Int { recallStore.dueCount(cap: settings.recallDailyCap) }
    private var readerInbox: Int { ReaderStore.shared.inboxCount }

    private var needsYesterdayRecall: Bool {
        settings.morningRecall && recallStore.needsYesterdayRecall(sessionStore: sessionStore)
    }

    private var dayState: DayGateState {
        if dayStore.isDayEnded { return .closed }
        if dayStore.isDayStarted { return .open }
        return .unopened
    }

    private var popoverBody: some View {
        ZStack {
            Group {
                switch dayState {
                case .unopened:
                    DayOpenCoverView(
                        dayStore: dayStore,
                        settings: settings,
                        sessionStore: sessionStore,
                        onReviewYesterday: {
                            if needsYesterdayRecall { showYesterdayRecall = true } else { showDayReview = true }
                        },
                        onBegin: {
                            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
                                dayStore.startDay()
                            }
                            if needsYesterdayRecall {
                                showYesterdayRecall = true
                            } else if settings.commitmentEnabled && settings.needsCommitmentToday {
                                showCommitment = true
                            }
                        }
                    )
                    .frame(height: 600)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .closed:
                    DayClosedCoverView(
                        dayStore: dayStore,
                        sessionStore: sessionStore,
                        settings: settings,
                        onReopen: {
                            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) {
                                dayStore.reopenDay()
                            }
                        }
                    )
                    .frame(height: 600)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                case .open:
                    openBookContent
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                }
            }
            .animation(.spring(response: 0.55, dampingFraction: 0.85), value: dayState)
            .onChange(of: showDayReview) { _, open in
                if !open && dayStore.isDayStarted && settings.commitmentEnabled && settings.needsCommitmentToday {
                    showCommitment = true
                }
            }

            if showCommitment {
                CommitmentView(settings: settings, dayStore: dayStore, store: sessionStore, timer: timerManager,
                               isShowing: $showCommitment)
                    .transition(.opacity.animation(.easeInOut(duration: 0.2)))
                    .zIndex(10)
            }

            if showDayReview {
                DayReviewView(store: sessionStore, settings: settings, timer: timerManager, isShowing: $showDayReview)
                    .transition(.opacity.animation(.easeInOut(duration: 0.15)))
                    .zIndex(12)
            }

            if showYesterdayRecall {
                YesterdayRecallView(
                    recall: recallStore,
                    store: sessionStore,
                    journalShortcut: settings.journalShortcut,
                    focusCategories: Set(settings.tags).subtracting(settings.lifeTags),
                    coursePrefixes: ClassCalendar.shared.coursePrefixes,
                    onFillGaps: {
                        showYesterdayRecall = false
                        showDayReview = true
                    },
                    onDone: {
                        showYesterdayRecall = false
                        if dayStore.isDayStarted && settings.commitmentEnabled && settings.needsCommitmentToday {
                            showCommitment = true
                        }
                    }
                )
                .transition(.opacity.animation(.easeInOut(duration: 0.15)))
                .zIndex(13)
            }

            if let target = reviewTarget {
                CommitmentReviewView(
                    dayStore: dayStore,
                    day: target,
                    isShowing: Binding(
                        get: { reviewTarget != nil },
                        set: { if !$0 { reviewTarget = nil } }
                    )
                )
                .transition(.opacity.animation(.easeInOut(duration: 0.2)))
                .zIndex(11)
            }

            // On the covers there's no More menu, so Quit sits in the corner.
            if dayState != .open { VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button("Quit Focus") {
                        NSApplication.shared.terminate(nil)
                    }
                    .buttonStyle(.plainHit)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            } }
        }
    }

    private var pageTitle: String {
        switch selectedTab {
        case 1: "Stats"
        case 2: "Interview Prep"
        case 3: "Notes"
        default: "Settings"
        }
    }

    private var destinationForSelectedTab: DashboardDestination {
        switch selectedTab {
        case 1: .week
        case 2: .prep
        case 3: .notes
        case 4: .settings
        default: .day
        }
    }

    private var openAppPill: some View {
        Button { openSection(destinationForSelectedTab) } label: {
            HStack(spacing: 5) {
                Image(systemName: "macwindow").font(.system(size: 11, weight: .semibold))
                Text("Open").font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plainHit)
        .help("Open \(pageTitle) in Focus")
    }

    private var openBookContent: some View {
        VStack(spacing: 0) {
            if selectedTab != 0 {
                HStack {
                    Text(pageTitle).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    openAppPill
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 8)
                Divider().opacity(0.45)
            }
            if selectedTab == 0 {
                TimerView(
                    timer: timerManager, store: sessionStore, settings: settings, dayStore: dayStore,
                    prep: prepStore,
                    onOpenApp: { openSection(.day) },
                    onOpenPrep: { openSection(.prep) },
                    showDayReview: $showDayReview,
                    detent: Binding(get: { detentOverride ?? (expandedStored ? .large : .small) },
                                    set: { if detentOverride != nil { detentOverride = $0 } else { expandedStored = $0 == .large } })
                )
            } else {
                Group {
                    switch selectedTab {
                    case 1: StatsView(store: sessionStore, settings: settings)
                    case 2: PrepPopoverTab(store: prepStore, openPrepHub: { openSection(.prep) }, openZetamac: openZetamac)
                    case 3: ScratchpadView(store: scratchStore)
                    default: SettingsView(settings: settings, timer: timerManager, store: sessionStore, prep: prepStore, openOnboarding: openOnboarding)
                    }
                }
                .frame(height: 520)
            }
            PageBar(selected: $selectedTab, more: moreItems)
        }
    }
}

/// The popover's tab bar (iOS style: icon over a caption), keeping the menu-bar
/// remote focused on Now, Prep, Stats, Notes, and a compact More menu.
struct PageBar: View {
    @Binding var selected: Int
    let more: [TimerView.MoreItem]
    @Namespace private var selectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pages: [(tag: Int, title: String, icon: String)] = [
        (0, "Now", "timer"),
        (2, "Prep", "chevron.left.forwardslash.chevron.right"),
        (1, "Stats", "chart.bar"),
        (3, "Notes", "square.and.pencil"),
    ]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(pages, id: \.tag) { p in
                Button { selected = p.tag } label: { item(p.title, p.icon, on: selected == p.tag) }
                    .buttonStyle(.plainHit)
                    .help(p.title)
            }
            Menu {
                ForEach(more) { m in
                    if m.divider { Divider() }
                    Button { m.action() } label: {
                        Label(m.badge.map { "\(m.title)  \($0)" } ?? m.title, systemImage: m.icon)
                    }
                }
            } label: {
                item("More", "ellipsis.circle", on: selected == 4)
            }
            .menuStyle(.button)
            .buttonStyle(.plainHit)
            .menuIndicator(.hidden)
            .help("Open Focus, Insights, Ask Focus, Reading List, Settings, End Day")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .overlay(alignment: .top) { Divider().opacity(0.6) }
        .animation(reduceMotion ? nil : .smooth(duration: 0.25), value: selected)
    }

    private func item(_ title: String, _ icon: String, on: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: on ? icon + (icon.hasSuffix(".circle") ? ".fill" : "") : icon)
                .font(.system(size: 16, weight: on ? .semibold : .regular))
                .frame(height: 20)
            Text(title).font(.system(size: 11, weight: on ? .semibold : .regular))
        }
        .foregroundStyle(on ? Color.primary : Color.secondaryText)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background {
            if on {
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.primary.opacity(0.06))
                    .matchedGeometryEffect(id: "selected-page", in: selectionNamespace)
            }
        }
        .contentShape(Rectangle())
    }
}

enum MenuBarRing {
    /// The app icon's mark (an eye looking down at three tape cells, the middle one solid),
    /// as a template for the idle menu bar. Drawn on a 100-unit grid, y down.
    static let mark: NSImage = {
        let img = NSImage(size: NSSize(width: 18, height: 16), flipped: true) { rect in
            let u: CGFloat = 0.205
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                NSPoint(x: rect.midX + (x - 50) * u, y: rect.midY + (y - 52.5) * u)
            }
            func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
                NSRect(origin: p(x, y), size: NSSize(width: w * u, height: h * u))
            }
            let eye = NSBezierPath()
            eye.move(to: p(14, 36))
            eye.curve(to: p(86, 36), controlPoint1: p(28, 16), controlPoint2: p(72, 16))
            eye.curve(to: p(14, 36), controlPoint1: p(72, 56), controlPoint2: p(28, 56))
            eye.close()
            eye.lineWidth = 8 * u
            eye.lineJoinStyle = .round
            NSColor.black.setStroke()
            eye.stroke()
            NSColor.black.setFill()
            NSBezierPath(ovalIn: box(40.5, 32, 19, 19)).fill()
            for (x, alpha) in [(CGFloat(13), 0.38), (39, 1), (65, 0.38)] {
                NSColor.black.withAlphaComponent(alpha).setFill()
                NSBezierPath(roundedRect: box(x, 68, 22, 20), xRadius: 5.5 * u, yRadius: 5.5 * u).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }()
}

extension ISO8601DateFormatter {
    /// "2026-11-04" in the Mac's time zone.
    static let dayOnly: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withFullDate]
        f.timeZone = .current
        return f
    }()
}
