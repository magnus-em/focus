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
    let appDir = FocusModelContainer.appSupportFocusDir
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
    if FocusModelContainer.hasCloudKitEntitlement {
        let recovered = FocusMigration.recoverOrphanSessions(container: focusContainer)
        if recovered > 0 { print("[FocusMigration] startup recovered \(recovered) orphan session(s) for CK sync") }
    }
    #if FOCUS_LOCAL
    if LocalFeatures.isEnabled {
        cleanLeakedSiblingTestRowsOnce(container: focusContainer)
    }
    #endif
}

#if FOCUS_LOCAL
private func cleanLeakedSiblingTestRowsOnce(container: ModelContainer) {
    let key = "didCleanSiblingTestLeakDec9_v1"
    guard !UserDefaults.standard.bool(forKey: key) else { return }
    let leakedSessionIDs: Set<UUID> = Set([
        "091A91E5-FDCD-455D-A14B-69AEB0E88796",
        "CED9EE29-EB55-473A-96F8-B9DA6168A6E7",
        "768B1105-18A9-4DDD-88F3-7CDFF180A480",
        "682F8A61-05C5-4F67-87A8-E42D5D1927D0",
        "B1532437-9A80-46E1-9963-296D09BE34BC",
        "A877F63D-2614-4BF6-A582-93EA4008554A",
        "18744F8C-83F4-42CB-A34C-BB4961D9276F",
        "B94FE1C4-4B9D-4530-9702-3B8EFE2114E7",
        "F55DEA34-6E5F-44A3-B42F-730A1EAAA225",
        "FA1A1A62-5289-41A0-80CC-B28FF2B39C9F",
        "383D2AA3-EB70-4826-B9E4-DEDDC6E5F418",
        "75BD4FC0-3F33-4931-B95C-43543BDB50A0",
        "7BE4218E-E40A-4A22-904D-BD2FB65707E3",
        "F0848247-D500-4DC5-84C9-CD0A507AFCAE",
        "C2E47B69-055C-41E7-B1B9-3ABF479524E4",
        "E2104CEB-DFEA-4A8D-8A24-E1566F4667D9",
        "865D9E7C-9EBC-4BF4-95EF-B1BC42200176",
        "9B52849C-161F-4432-85ED-10DFAA4FD748",
        "386A69AF-D1B9-4C64-A59C-1AB35870FB3F",
        "A4ED30CB-B532-4642-9CBD-BD404F431023",
        "1214AA2A-C62E-47B3-81AA-D26786BBC466",
        "BB45163A-0D64-42B7-9392-04D146DEDF86",
    ].compactMap(UUID.init(uuidString:)))
    let relabelMap: [UUID: String] = [
        UUID(uuidString: "DF8BDB67-9E0F-461A-83CF-7883966CDDFF")!: "HW",
        UUID(uuidString: "9C731544-CDA8-413C-A77C-C1A6D46BBE5B")!: "HW",
        UUID(uuidString: "7A4C1261-27C8-431B-9257-196C1391478A")!: "LeetCode",
        UUID(uuidString: "AA425680-2974-4B87-B362-2D0E12745647")!: "SWE",
        UUID(uuidString: "39DB7D22-B661-428A-B03A-A31258214416")!: "HW",
        UUID(uuidString: "A5953F21-E5E6-4C87-B99A-6F70AC6B6333")!: "SWE",
        UUID(uuidString: "F8BB7056-26FA-4CAC-8F4D-0E58B23D7AA0")!: "LeetCode",
    ]
    let ctx = ModelContext(container)
    do {
        let sessions = try ctx.fetch(FetchDescriptor<StoredWorkSession>())
        var changed = 0
        for s in sessions {
            if leakedSessionIDs.contains(s.id) {
                ctx.delete(s)
                changed += 1
            } else if let fixedLabel = relabelMap[s.id] {
                s.label = fixedLabel
                changed += 1
            }
        }
        let timerStates = try ctx.fetch(FetchDescriptor<StoredTimerState>())
        for ts in timerStates where ts.deviceID == "5679F092-2A77-4288-A7BA-317169CFBB2B" {
            ctx.delete(ts)
            changed += 1
        }
        if changed > 0 { try ctx.save() }
        UserDefaults.standard.set(true, forKey: key)
        if changed > 0 { print("[FocusMigration] cleaned \(changed) leaked test rows/labels via ModelContext") }
    } catch {
        print("[FocusMigration] cleanLeakedSiblingTestRowsOnce failed: \(error)")
    }
}
#endif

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
    @StateObject private var zetamacStore: ZetamacStore
    @StateObject private var zetamacController: ZetamacWindowController
    @StateObject private var prepStore: PrepStore
    @StateObject private var recallStore: RecallStore

    init() {
        // Initialize WorkspaceProfileStore first so fresh installs persist `isLegacyPersonalInstall = false`
        // before any other store initializes or writes disk state.
        _ = WorkspaceProfileStore.shared
        // Must observe before focusContainer (lazy) starts mirroring, or the setup event is missed.
        if FocusModelContainer.hasCloudKitEntitlement {
            CloudSyncMonitor.shared.start()
        }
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

        let homework = HomeworkStore(container: focusContainer)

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
        _recallStore         = StateObject(wrappedValue: recall)

        SiteBlocker.cleanupIfNeeded()

        let browser = BrowserStore(container: focusContainer)
        _browserStore        = StateObject(wrappedValue: browser)
        Task { @MainActor in CrossDeviceStore.shared.attach(sessionStore: store) }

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
                openReview: {
                    EveningReviewWindowController.shared.open(store: store, days: days, settings: appSettings, timer: timer, recall: recall)
                },
                openOnboarding: { onboarding.open(settings: appSettings, onFinish: { dest in FocusAppDelegate.onOpenSection?(dest) }) }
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
                leetCodeAsk: prep.historyAsk,
                leetCodeSyncEnabled: WorkspaceProfileStore.shared.isEnabled(.interviewPrep),
                mobileYouTubeSyncEnabled: LocalFeatures.isEnabled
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
        BrowserBridge.shared.onLeetCodeHistory = { data in
            guard WorkspaceProfileStore.shared.isEnabled(.interviewPrep) else { return }
            prep.importHistory(data)
        }
        BrowserBridge.shared.observeDarkPages(appSettings)
        BrowserBridge.shared.start()

        CommitmentReminder.shared.install(dayStore: days, settings: appSettings) {
            EveningReviewWindowController.shared.open(store: store, days: days, settings: appSettings, timer: timer, recall: recall)
        }
        CommitmentReminder.shared.onOtherTap = { id in
            if id == PrepStore.nudgeID || id == "leetcode-nudge" || id.hasPrefix(PrepStore.redoNotificationPrefix) {
                prep.openPrepHub?()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didFinishLaunchingNotification,
            object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                if AppUpdater.shared.promptMoveToApplicationsIfNeeded() {
                    return
                }
                let isQuietLaunch = CommandLine.arguments.contains("--quiet")
                if !appSettings.hasCompletedOnboarding {
                    if !isQuietLaunch {
                        onboarding.open(settings: appSettings, onFinish: { dest in
                            if !days.isDayStarted && !days.isDayEnded && !appSettings.commitmentEnabled {
                                days.startDay()
                            }
                            openMain(dest)
                        })
                    }
                } else if !isQuietLaunch && WorkspaceProfileStore.shared.profile.openWindowOnLaunch {
                    openMain(nil)
                }
                if ZetamacWindowController.wasOpenAtQuit {
                    zetamacCtrl.open(store: zetamac)
                }
                // Quietly auto-compile personal YouTube taste filter from feed-log.jsonl in the background.
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                await YouTubeFilterCompiler.shared.autoCompileIfNeeded()
            }
        }
        Timer.scheduledTimer(withTimeInterval: 24 * 3600, repeats: true) { _ in
            Task { @MainActor in await YouTubeFilterCompiler.shared.autoCompileIfNeeded() }
        }

        QuickSwitch.shared = QuickSwitch(timer: timer, settings: appSettings, days: days)
        QuickSwitch.shared?.openDashboard = { openMain(.day) }
        QuickSwitch.shared?.openSection = { openMain($0) }
        QuickSwitch.shared?.openOnboarding = { onboarding.open(settings: appSettings, onFinish: { dest in openMain(dest) }) }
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
        let profileStore = WorkspaceProfileStore.shared
        BrowserBridge.syncChromeExtensionIfInstalledOnVersionBump()
        if Bundle.main.bundleIdentifier == "com.seismos.focus" {
            XAIKey.persistBundledToKeychainIfNeeded()
        }
        SocialStore.shared.start(timerManager: timer, sessionStore: store, settings: appSettings)
        TrackingRulesStore.shared.start()
        TaxonomyEvolutionStore.shared.start(settings: appSettings)
        AppUpdater.shared.startBackgroundChecks { [weak timer, weak prep] in
            (timer?.isActive ?? false) || (prep?.isRunning ?? false) || (prep?.activeMock != nil)
        }
        FocusModes.shared.start(timer: timer)
        CoachDayWorker.shared.start(store: store, days: days, settings: appSettings)
        DayBriefPublisher.shared.start(store: store, timer: timer, settings: appSettings)
        if profileStore.isEnabled(.courses) {
            _ = CourseRosterStore.shared
            CourseHubStore.shared.refresh()
        }
        if profileStore.isEnabled(.recruiting) {
            RecruitingStore.shared.start()
        }
        LiveBriefingStore.shared.start(sessionStore: store, settings: appSettings, timerManager: timer)
        if profileStore.isEnabled(.strategist) {
            StrategistStore.shared.openSection = { openMain($0) }
            StrategistStore.shared.openZetamac = { zetamacCtrl.open(store: zetamac) }
            StrategistStore.shared.start(sessionStore: store, settings: appSettings, timerManager: timer, prepStore: prep)
        }
        if profileStore.isLegacyPersonalInstall {
            AgentHarnessBridge.shared.start(sessionStore: store, settings: appSettings, timerManager: timer, prepStore: prep)
        }
        QuickSwitch.shared?.openGallery = { name, dark in
            // "dashboard-calendar@2026-11-04~day-calendar": that day, in that layout, scrolled to that section.
            let scrollParts = name.split(separator: "~", maxSplits: 1).map(String.init)
            let parts = scrollParts[0].split(separator: "@", maxSplits: 1).map(String.init)
            let base = parts[0]
            let galleryDay = parts.count > 1 ? ISO8601DateFormatter.dayOnly.date(from: parts[1]) : nil
            let galleryScroll = scrollParts.count > 1 ? scrollParts[1] : nil
            switch base {
            case "dashboard-window":
                let view = DashboardView(
                    sessionStore: store, problemStore: problems, homeworkStore: homework, settings: appSettings,
                    dayStore: days, timerManager: timer, browserStore: browser,
                    prepStore: prep, scratchStore: scratch, recallStore: recall,
                    initialDestination: "Today"
                )
                .modelContainer(focusContainer)
                let realWindow = DashboardWindowController.makeWindow(rootView: view, autosave: false)
                DesignGallery.present(realWindow, name: name, dark: dark)
            case "dashboard", "dashboard-review", "dashboard-trends", "dashboard-week", "dashboard-calendar", "dashboard-classic",
                 "dashboard-circle", "dashboard-courses", "dashboard-recruiting",
                 "dashboard-insights", "dashboard-prep", "dashboard-ask", "dashboard-reader", "dashboard-notes",
                 "dashboard-words", "dashboard-words-practice", "dashboard-words-talk", "dashboard-settings":
                #if FOCUS_LOCAL
                if base == "dashboard-words" { WordsStore.shared.open(mode: .library) }
                else if base == "dashboard-words-practice" { WordsStore.shared.open(mode: .practice) }
                else if base == "dashboard-words-talk" { WordsStore.shared.open(mode: .talk) }
                #endif
                let dest: String = switch base {
                case "dashboard-trends", "dashboard-week": "Week"
                case "dashboard-circle": "Circle"
                case "dashboard-courses": "Courses"
                case "dashboard-recruiting": "Recruiting"
                case "dashboard-insights": "Insights"
                case "dashboard-prep": "Interview Prep"
                case "dashboard-ask": "Ask Focus"
                case "dashboard-reader": "Reading List"
                case "dashboard-notes": "Notes"
                case "dashboard-words", "dashboard-words-practice", "dashboard-words-talk": "Words"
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
            case "prep-today", "prep-targets", "prep-bank", "prep-readiness", "leetcode-stats", "leetcode-grind":
                let prepTab: PrepHubView.Tab = (base == "prep-readiness" || base == "leetcode-stats") ? .readiness
                    : base == "prep-targets" ? .targets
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
            case "onboarding", "onboarding-0", "onboarding-1", "onboarding-2", "onboarding-3", "onboarding-4", "onboarding-5":
                let stepNum = Int(name.split(separator: "-").last.map(String.init) ?? "") ?? 0
                DesignGallery.show(OnboardingView(settings: appSettings, initialStep: stepNum, onFinish: { _ in }),
                                   name: name, dark: dark, size: NSSize(width: 680, height: 715))
            case "reader":
                DesignGallery.show(ReaderView(), name: name, dark: dark, size: NSSize(width: 1180, height: 800))
            case "learned-labels":
                DesignGallery.show(ScrollView { LearnedLabelReviewView(preview: true).padding(16) },
                                   name: name, dark: dark, size: NSSize(width: 360, height: 650))
            case "popover-pomodoro-setup":
                DesignGallery.show(
                    PopoverContent(
                        timerManager: timer, sessionStore: store, settings: appSettings, problemStore: problems,
                        homeworkStore: homework, scratchStore: scratch, dayStore: days,
                        zetamacStore: zetamac,
                        prepStore: prep, recallStore: recall,
                        openSection: { _ in }, openOnboarding: {}, openZetamac: {},
                        initialTab: 0, initialDetent: .small, initialShowPomodoro: true
                    ).modelContainer(focusContainer),
                    name: name, dark: dark, size: NSSize(width: 360, height: 670))
            case "popover-add-rule":
                DesignGallery.show(
                    PopoverContent(
                        timerManager: timer, sessionStore: store, settings: appSettings, problemStore: problems,
                        homeworkStore: homework, scratchStore: scratch, dayStore: days,
                        zetamacStore: zetamac,
                        prepStore: prep, recallStore: recall,
                        openSection: { _ in }, openOnboarding: {}, openZetamac: {},
                        initialTab: 0, initialDetent: .small, initialShowAddRule: true
                    ).modelContainer(focusContainer),
                    name: name, dark: dark, size: NSSize(width: 360, height: 660))
            case "popover-pomodoro-active":
                let sampleCat: String = (timer.isActive && !timer.isOnBreak && !timer.currentLabel.isEmpty && !FocusCategories.isLife(timer.currentLabel))
                    ? timer.currentLabel
                    : (appSettings.tags.first(where: { !appSettings.lifeTags.contains($0) }) ?? "Quantum Mechanics")
                var samplePomo = PomodoroSession(
                    category: sampleCat,
                    plan: .defaultHourSplit,
                    now: Date().addingTimeInterval(-840)
                )
                _ = samplePomo.tick(
                    now: Date(),
                    timer: .init(isActive: true, isRunning: true, isOnBreak: false, label: sampleCat)
                )
                DesignGallery.show(
                    PopoverContent(
                        timerManager: timer, sessionStore: store, settings: appSettings, problemStore: problems,
                        homeworkStore: homework, scratchStore: scratch, dayStore: days,
                        zetamacStore: zetamac,
                        prepStore: prep, recallStore: recall,
                        openSection: { _ in }, openOnboarding: {}, openZetamac: {},
                        initialTab: 0, initialDetent: .small, previewPomodoro: samplePomo
                    ).modelContainer(focusContainer),
                    name: name, dark: dark, size: NSSize(width: 360, height: 590))
            case "pomodoro-card":
                let sampleCat = appSettings.tags.first(where: { !appSettings.lifeTags.contains($0) }) ?? "Quantum Mechanics"
                var samplePomo = PomodoroSession(
                    category: sampleCat,
                    plan: .defaultHourSplit,
                    now: Date().addingTimeInterval(-1800)
                )
                _ = samplePomo.tick(
                    now: Date(),
                    timer: .init(isActive: true, isRunning: true, isOnBreak: false, label: sampleCat)
                )
                let card = PomodoroPrompts.makeCard(
                    event: .roundCompleted(round: 1, totalRounds: 2, breakMinutes: 5),
                    session: samplePomo,
                    timer: timer,
                    tags: appSettings.tags
                )
                DesignGallery.show(AwayPromptView(model: card).padding(20), name: name, dark: dark, size: NSSize(width: 380, height: 220))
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
                        zetamacStore: zetamac,
                        prepStore: prep, recallStore: recall,
                        openSection: { _ in }, openOnboarding: {}, openZetamac: {},
                        initialTab: tab, initialDetent: detent
                    ).modelContainer(focusContainer),
                    name: name, dark: dark, size: NSSize(width: 360, height: tab == 0 ? (detent == .large ? 740 : 460) : 640))
            }
        }
        QuickSwitch.shared?.openReview = {
            EveningReviewWindowController.shared.open(store: store, days: days, settings: appSettings, timer: timer, recall: recall)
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
                zetamacStore: zetamacStore,
                prepStore: prepStore,
                recallStore: recallStore,
                openSection: { section in openMainWindow(section: section) },
                openOnboarding: { onboardingController.open(settings: settings) },
                openZetamac: { zetamacController.open(store: zetamacStore) }
            )
            .modelContainer(focusContainer)
        } label: {
            if timerManager.isActive || prepStore.isRunning || prepStore.activeMock != nil {
                if settings.menuBarStyle == .iconOnly {
                    MenuBarTitle(timer: timerManager, settings: settings, prep: prepStore)
                } else {
                    TimerTicking(clock: timerManager.clock) { tick in
                        MenuBarTitle(timer: timerManager, settings: settings, prep: prepStore, clockTick: tick)
                    }
                }
            } else {
                IdleMenuBarLabel()
            }
        }
        .menuBarExtraStyle(.window)
    }
}

private struct IdleMenuBarLabel: View {
    @ObservedObject private var social = SocialStore.shared

    var body: some View {
        if social.menuBarPodIndicator && social.liveFocusingFriendsCount > 0 {
            HStack(spacing: 4) {
                Image(nsImage: MenuBarRing.mark)
                Text("\(social.liveFocusingFriendsCount)")
                    .monospacedDigit()
            }
            .accessibilityLabel("Focus · \(social.liveFocusingFriendsCount) focusing in Circle")
        } else {
            Image(nsImage: MenuBarRing.mark)
        }
    }
}

/// Compact menu bar display: category color dot + monospaced time by default,
/// with optional label + time or icon-only styles in Settings → General.
struct MenuBarTitle: View {
    @ObservedObject var timer: TimerManager
    @ObservedObject var settings: AppSettings
    @ObservedObject var prep: PrepStore
    /// Value-type tick token so SwiftUI does not diff-skip `MenuBarTitle.body` when only `TimerClock` fires.
    var clockTick: UInt64 = 0

    var body: some View {
        let _ = clockTick
        if let m = prep.activeMock, m.finishedAt == nil {
            let elapsed = PrepClock.format(m.elapsedTotal(at: prep.now))
            let alert = m.activeCheckpointAlert(at: prep.now)
            let p = MenuBarDisplay.formatMock(
                style: settings.menuBarStyle,
                elapsedText: elapsed,
                totalMinutes: m.preset.totalMinutes,
                alertMinute: alert?.minute,
                alertTitle: alert?.title
            )
            render(p, colorKey: "mock", color: CategoryGroup.career.color)
        } else if let r = prep.state.running {
            let p = MenuBarDisplay.formatPrepStopwatch(
                style: settings.menuBarStyle,
                trackName: r.track.rawValue,
                elapsedText: PrepClock.format(r.elapsed(at: prep.now)),
                targetMinutes: r.targetMinutes
            )
            render(p, colorKey: "prep-\(r.track.rawValue)", color: r.track.color)
        } else if settings.menuBarStreak && settings.menuBarStyle != .iconOnly && timer.isRunning && !timer.isOnBreak {
            MenuBarTitleWithStreak(timer: timer, settings: settings, clockTick: clockTick)
        } else {
            let (p, key, color) = Self.timerPresentation(timer: timer, settings: settings, streak: nil)
            render(p, colorKey: key, color: color)
        }
    }

    @ViewBuilder
    fileprivate func render(_ p: MenuBarDisplay.Presentation, colorKey: String, color: Color) -> some View {
        Self.renderedView(p, colorKey: colorKey, color: color)
    }

    static func timerPresentation(
        timer: TimerManager,
        settings: AppSettings,
        streak: FocusStreakStore?
    ) -> (MenuBarDisplay.Presentation, String, Color) {
        let group: CategoryGroup = timer.isOnBreak
            ? .freeTime
            : (timer.currentLabel.isEmpty ? .school : CategoryGroup.of(timer.currentLabel))
        let colorKey = timer.isOnBreak ? "break" : "group-\(group.rawValue)"
        let color = timer.isOnBreak ? CategoryGroup.freeTime.color : (timer.currentLabel.isEmpty ? CategoryGroup.school.color : categoryColor(timer.currentLabel))

        let now = Date()
        let streakElapsed = streak?.since.map { now.timeIntervalSince($0) }
        let awayInfo = streak?.away.map { MenuBarDisplay.AwayInfo(name: $0.name, elapsed: now.timeIntervalSince($0.since)) }
        let readingInfo: MenuBarDisplay.ReadingInfo? = {
            guard let r = streak?.reading, r.category != WindowTimeline.privateCategory else { return nil }
            let head: String
            switch r.state {
            case .unread: head = "not read yet"
            case .unsure: head = "unsure"
            case .labeled: head = r.course ?? r.category ?? "no label"
            }
            return MenuBarDisplay.ReadingInfo(head: head, detail: r.detail)
        }()

        let isLegacy = MainActor.assumeIsolated { WorkspaceProfileStore.shared.isLegacyPersonalInstall }
        let displayGroupName: String = if timer.isOnBreak {
            "Break"
        } else if timer.currentLabel.isEmpty {
            "Focus"
        } else {
            isLegacy ? group.displayName : timer.currentLabel
        }

        let p = MenuBarDisplay.formatTimer(
            style: settings.menuBarStyle,
            groupName: displayGroupName,
            timeText: timer.primaryClockText,
            isRunning: timer.isRunning,
            isOnBreak: timer.isOnBreak,
            isCoop: SocialStore.shared.activeCoop != nil,
            showStreak: settings.menuBarStreak,
            showReading: settings.menuBarReading,
            streakElapsed: streakElapsed,
            away: awayInfo,
            reading: readingInfo,
            pomodoroBadge: timer.pomodoroMenuBarBadge,
            isPomodoroCountdown: timer.isShowingPomodoroCountdown
        )
        return (p, colorKey, color)
    }

    @ViewBuilder
    @MainActor
    static func renderedView(_ p: MenuBarDisplay.Presentation, colorKey: String, color: Color) -> some View {
        if let text = p.text {
            if let streakText = p.streakText, let symbol = p.streakSymbol {
                Image(nsImage: templateLine(text, symbol: symbol, streakText))
                    .accessibilityLabel(p.accessibilityLabel)
            } else {
                let fullText = p.streakText.map { "\(text) · \($0)" } ?? text
                HStack(spacing: 4) {
                    Image(nsImage: indicatorImage(p.indicator, key: colorKey, color: color, standalone: false))
                        .renderingMode(.original)
                    Text(fullText)
                        .monospacedDigit()
                }
                .accessibilityLabel(p.accessibilityLabel)
            }
        } else {
            Image(nsImage: indicatorImage(p.indicator, key: colorKey, color: color, standalone: true))
                .renderingMode(.original)
                .accessibilityLabel(p.accessibilityLabel)
        }
    }

    @MainActor private static var indicatorCache: [String: NSImage] = [:]
    @MainActor private static var imageCacheKey = ""
    @MainActor private static var imageCacheValue: NSImage?
    @MainActor private static var symbolCache: [String: NSImage] = [:]

    @MainActor
    static func indicatorImage(_ kind: MenuBarIndicator, key: String, color: Color, standalone: Bool) -> NSImage {
        let cacheKey = "\(kind)|\(key)|\(standalone)"
        if let cached = indicatorCache[cacheKey] { return cached }
        let width: CGFloat = standalone ? 14 : 10
        let img = NSImage(size: NSSize(width: width, height: 16), flipped: false) { rect in
            let isDark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let fill = NSColor(color)
            let edge = isDark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.15)
            switch kind {
            case .dot:
                let d: CGFloat = standalone ? 9.5 : 8.0
                let oval = NSBezierPath(ovalIn: NSRect(x: rect.midX - d / 2, y: rect.midY - d / 2, width: d, height: d))
                fill.setFill()
                oval.fill()
                edge.setStroke()
                oval.lineWidth = 0.5
                oval.stroke()
            case .ring:
                let d: CGFloat = standalone ? 9.0 : 7.5
                let oval = NSBezierPath(ovalIn: NSRect(x: rect.midX - d / 2, y: rect.midY - d / 2, width: d, height: d))
                edge.setStroke()
                oval.lineWidth = 2.4
                oval.stroke()
                fill.setStroke()
                oval.lineWidth = 1.75
                oval.stroke()
            case .paused:
                let w: CGFloat = standalone ? 2.6 : 2.3
                let h: CGFloat = standalone ? 9.5 : 8.5
                let gap: CGFloat = standalone ? 2.4 : 2.0
                let leftX = rect.midX - gap / 2 - w
                let rightX = rect.midX + gap / 2
                let y = rect.midY - h / 2
                for x in [leftX, rightX] {
                    let bar = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: 1.0, yRadius: 1.0)
                    fill.setFill()
                    bar.fill()
                    edge.setStroke()
                    bar.lineWidth = 0.4
                    bar.stroke()
                }
            }
            return true
        }
        img.isTemplate = false
        indicatorCache[cacheKey] = img
        return img
    }

    /// The menu bar drops symbols inside a Text, so optional streak + flame lines render as one template image.
    /// Memoized on its exact string + symbol inputs so redundant SwiftUI passes skip CoreText allocation.
    @MainActor
    static func templateLine(_ title: String, symbol: String?, _ text: String) -> NSImage {
        let pointSize = NSFont.menuBarFont(ofSize: 0).pointSize
        let key = "\(title)|\(symbol ?? "")|\(text)|\(pointSize)"
        if key == imageCacheKey, let cached = imageCacheValue { return cached }
        let font = NSFont.monospacedDigitSystemFont(ofSize: pointSize, weight: .regular)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
        let line = NSMutableAttributedString(string: title + "  ", attributes: attrs)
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
}

private struct MenuBarTitleWithStreak: View {
    @ObservedObject var timer: TimerManager
    @ObservedObject var settings: AppSettings
    @ObservedObject private var streak = FocusStreakStore.shared
    var clockTick: UInt64 = 0

    var body: some View {
        let _ = clockTick
        let (p, key, color) = MenuBarTitle.timerPresentation(timer: timer, settings: settings, streak: streak)
        MenuBarTitle.renderedView(p, colorKey: key, color: color)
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
    @ObservedObject var zetamacStore: ZetamacStore
    @ObservedObject var prepStore: PrepStore
    @ObservedObject var recallStore: RecallStore
    let openSection: (DashboardDestination?) -> Void
    let openOnboarding: () -> Void
    let openZetamac: () -> Void
    /// Gallery screenshots open a given page and sheet size.
    var initialTab: Int? = nil
    var initialDetent: TimerView.Detent? = nil
    var initialShowPomodoro: Bool = false
    var initialShowAddRule: Bool = false
    var previewPomodoro: PomodoroSession? = nil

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

                if !dayStore.isDayStarted && !dayStore.isDayEnded
                    && !settings.commitmentEnabled && !needsYesterdayRecall {
                    dayStore.startDay()
                }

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
        let p = WorkspaceProfileStore.shared
        let liveFriends = SocialStore.shared.liveFocusingFriendsCount
        var items: [TimerView.MoreItem] = [
            .init(title: "Open Focus", icon: "macwindow") { openSection(nil) },
            .init(title: "Circle", icon: "person.2.fill", badge: liveFriends > 0 ? "\(liveFriends) live" : nil) { openSection(.circle) },
        ]
        if p.isEnabled(.courses) {
            items.append(.init(title: "Courses", icon: "books.vertical") { openSection(.courses) })
        }
        if p.isEnabled(.recruiting) {
            items.append(.init(title: "Recruiting", icon: "briefcase") { openSection(.recruiting) })
        }
        items.append(.init(title: "Insights", icon: "chart.line.uptrend.xyaxis") { openSection(.insights) })
        if p.isEnabled(.reader) {
            items.append(.init(title: "Reading List", icon: "book", badge: readerInbox > 0 ? "\(readerInbox)" : nil) {
                openSection(.reader)
            })
        }
        if p.isEnabled(.interviewPrep) {
            items.append(.init(title: "Math Sprint", icon: "plus.forwardslash.minus",
                               badge: zetamacStore.isGameActive ? zetamacLiveTimeShort : (zetamacStore.bestScore > 0 ? "best \(zetamacStore.bestScore)" : nil),
                               divider: true,
                               action: openZetamac))
        }
        items.append(.init(title: "Settings…", icon: "gearshape", divider: true) { openSection(.settings) })
        items.append(.init(title: "End Day", icon: "moon") {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.85)) { dayStore.endDay() }
            if dayStore.todayCommitmentNeedsReview, let r = dayStore.todayRecord {
                reviewTarget = r
            }
            openSection(.day)
        })
        items.append(.init(title: "Quit Focus", icon: "power") { NSApplication.shared.terminate(nil) })
        return items
    }

    private var readerInbox: Int { ReaderStore.shared.inboxCount }

    private var needsYesterdayRecall: Bool {
        settings.morningRecall && recallStore.needsYesterdayRecall(sessionStore: sessionStore)
    }

    private var dayState: DayGateState {
        if dayStore.isDayEnded { return .closed }
        if dayStore.isDayStarted { return .open }
        if !settings.commitmentEnabled && !needsYesterdayRecall { return .open }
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
                    onOpenCircle: { openSection(.circle) },
                    showDayReview: $showDayReview,
                    detent: Binding(get: { detentOverride ?? (expandedStored ? .large : .small) },
                                    set: { if detentOverride != nil { detentOverride = $0 } else { expandedStored = $0 == .large } }),
                    initialShowPomodoro: initialShowPomodoro,
                    initialShowAddRule: initialShowAddRule,
                    previewPomodoro: previewPomodoro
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
/// remote focused on Now, optional Prep/Notes, and a compact More menu.
struct PageBar: View {
    @Binding var selected: Int
    let more: [TimerView.MoreItem]
    @Namespace private var selectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @ObservedObject private var profileStore = WorkspaceProfileStore.shared

    private var pages: [(tag: Int, title: String, icon: String)] {
        var list: [(tag: Int, title: String, icon: String)] = [(0, "Now", "timer")]
        if profileStore.isEnabled(.interviewPrep) {
            list.append((2, "Prep", "chevron.left.forwardslash.chevron.right"))
        }
        if profileStore.isEnabled(.notes) {
            list.append((3, "Notes", "square.and.pencil"))
        }
        return list
    }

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
