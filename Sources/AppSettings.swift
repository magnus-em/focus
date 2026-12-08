import Foundation
import FocusCore

class AppSettings: ObservableObject {
    // MARK: - Synced settings (UserDefaults + iCloud KVS)

    @Published var countUpTimer: Bool {
        didSet { sd.set(countUpTimer, forKey: "countUpTimer") }
    }
    @Published var workMinutes: Double {
        didSet { sd.set(workMinutes, forKey: "workMinutes") }
    }
    @Published var shortBreakMinutes: Double {
        didSet { sd.set(shortBreakMinutes, forKey: "shortBreakMinutes") }
    }
    @Published var longBreakMinutes: Double {
        didSet { sd.set(longBreakMinutes, forKey: "longBreakMinutes") }
    }
    @Published var sessionsBeforeLongBreak: Int {
        didSet { sd.set(sessionsBeforeLongBreak, forKey: "sessionsBeforeLongBreak") }
    }
    @Published var dailyGoal: Int {
        didSet { sd.set(dailyGoal, forKey: "dailyGoalHours") }
    }
    @Published var autoStartBreaks: Bool {
        didSet { sd.set(autoStartBreaks, forKey: "autoStartBreaks") }
    }
    @Published var autoStartWork: Bool {
        didSet { sd.set(autoStartWork, forKey: "autoStartWork") }
    }
    @Published var soundEnabled: Bool {
        didSet { sd.set(soundEnabled, forKey: "soundEnabled") }
    }
    @Published var tags: [String] {
        didSet { sd.set(tags, forKey: "tags") }
    }
    /// Subset of `tags` that are life categories (tracked, not counted toward the goal).
    @Published var lifeTags: [String] {
        didSet { sd.set(lifeTags, forKey: FocusCategories.lifeTagsKey) }
    }
    /// Category the ⌃⌥⌘K quick-start hotkey tags a session with.
    @Published var quickStartTag: String {
        didSet { sd.set(quickStartTag, forKey: "quickStartTag") }
    }
    @Published var pauseGraceMinutes: Int {
        didSet { sd.set(pauseGraceMinutes, forKey: "pauseGraceMinutes") }
    }
    @Published var autoBreakEnabled: Bool {
        didSet { sd.set(autoBreakEnabled, forKey: "autoBreakEnabled") }
    }
    @Published var commitmentEnabled: Bool {
        didSet { sd.set(commitmentEnabled, forKey: "commitmentEnabled") }
    }
    @Published var lastCommitmentDateEpoch: Double {
        didSet { sd.set(lastCommitmentDateEpoch, forKey: "lastCommitmentDateEpoch") }
    }
    @Published var todayCommitment: String {
        didSet { sd.set(todayCommitment, forKey: "todayCommitment") }
    }
    @Published var leetCodeDailyGoal: Int {
        didSet { sd.set(leetCodeDailyGoal, forKey: "leetCodeDailyGoal") }
    }
    @Published var leetCodeMinutesGoal: Int {
        didSet { sd.set(leetCodeMinutesGoal, forKey: "leetCodeMinutesGoal") }
    }
    /// Unique LeetCode problems to reach by `leetCodeDeadline`.
    @Published var leetCodeTarget: Int {
        didSet { sd.set(leetCodeTarget, forKey: "leetCodeTarget") }
    }
    @Published var leetCodeDeadline: Date? {
        didSet { sd.set(leetCodeDeadline?.timeIntervalSince1970 ?? 0, forKey: "leetCodeDeadline") }
    }
    @Published var leetCodeNudge: Bool {
        didSet { sd.set(leetCodeNudge, forKey: "leetCodeNudge") }
    }
    /// Public LeetCode profile whose accepted submissions are logged here.
    @Published var leetCodeUsername: String {
        didSet { sd.set(leetCodeUsername, forKey: "leetCodeUsername") }
    }
    @Published var leetCodeNudgeMinutes: Int {
        didSet { sd.set(leetCodeNudgeMinutes, forKey: "leetCodeNudgeMinutes") }
    }
    @Published var commitmentReviewReminder: Bool {
        didSet { sd.set(commitmentReviewReminder, forKey: "commitmentReviewReminder") }
    }
    /// Minutes after midnight for the end-of-day "did you do it?" notification.
    @Published var commitmentReviewMinutes: Int {
        didSet { sd.set(commitmentReviewMinutes, forKey: "commitmentReviewMinutes") }
    }
    @Published var quantGoal: Int {
        didSet { sd.set(quantGoal, forKey: "quantGoal") }
    }
    @Published var quantWeeklyGoal: Int {
        didSet { sd.set(quantWeeklyGoal, forKey: "quantWeeklyGoal") }
    }
    @Published var sweGoal: Int {
        didSet { sd.set(sweGoal, forKey: "sweGoal") }
    }
    @Published var sweWeeklyGoal: Int {
        didSet { sd.set(sweWeeklyGoal, forKey: "sweWeeklyGoal") }
    }
    @Published var homeworkDailyGoal: Int {
        didSet { sd.set(homeworkDailyGoal, forKey: "homeworkDailyGoal") }
    }
    @Published var problemSources: [String] {
        didSet { sd.set(problemSources, forKey: "problemSources") }
    }
    /// Ask for a from-memory recall when a focus block of `recallMinMinutes`+ ends.
    @Published var recallAfterSession: Bool {
        didSet { sd.set(recallAfterSession, forKey: "recallAfterSession") }
    }
    @Published var recallMinMinutes: Int {
        didSet { sd.set(recallMinMinutes, forKey: "recallMinMinutes") }
    }
    /// Reconstruct yesterday before the timeline is shown, when opening the day.
    @Published var morningRecall: Bool {
        didSet { sd.set(morningRecall, forKey: "morningRecall") }
    }
    @Published var recallDailyCap: Int {
        didSet { sd.set(recallDailyCap, forKey: "recallDailyCap") }
    }
    /// Shortcut that receives the morning review and files it in Journal. Empty = don't send.
    @Published var journalShortcut: String {
        didSet { sd.set(journalShortcut, forKey: "journalShortcut") }
    }
    /// Capture + read the frontmost window every 30s (`ScreenWatcher`).
    @Published var screenWatch: Bool {
        didSet { sd.set(screenWatch, forKey: "screenWatch") }
    }
    /// Offer a backdated switch when the screen shows another category.
    @Published var screenSuggest: Bool {
        didSet { sd.set(screenSuggest, forKey: "screenSuggest") }
    }
    @Published var screenAutoSwitch: Bool {
        didSet { sd.set(screenAutoSwitch, forKey: "screenAutoSwitch") }
    }
    /// Testing: a card ~30s after every category change the screen sees.
    @Published var screenEverySwitch: Bool {
        didSet { sd.set(screenEverySwitch, forKey: "screenEverySwitch") }
    }
    /// Until when (epoch, 0 = off) every screen card switches on its own,
    /// with Undo, instead of asking (user, 10/30: "while I'm at my computer
    /// today it doesn't keep asking me what I'm working on, it auto switches").
    @Published var screenAutoAllUntil: Double {
        didSet { sd.set(screenAutoAllUntil, forKey: "screenAutoAllUntil") }
    }
    /// Every screen card switches on its own, with Undo, always (user, 11/9:
    /// "I never have to manually change the categories when I'm working on
    /// my Mac"). Leaving focus for a life category needs 8 min of it first;
    /// shorter side trips are counted as distractions instead.
    @Published var screenAutoAlways: Bool {
        didSet { sd.set(screenAutoAlways, forKey: "screenAutoAlways") }
    }
    /// A corner card offering to go back when a distraction ends a stretch of study.
    @Published var distractionNudge: Bool {
        didSet { sd.set(distractionNudge, forKey: "distractionNudge") }
    }
    /// Menu bar display style: dot + time (default), short label + time, or icon only.
    @Published var menuBarStyle: MenuBarStyle {
        didSet { sd.set(menuBarStyle.rawValue, forKey: "menuBarStyle") }
    }
    /// During focus, optionally append time without a distraction in the menu bar.
    @Published var menuBarStreak: Bool {
        didSet { sd.set(menuBarStreak, forKey: "menuBarStreak") }
    }
    /// Next to that count, optionally show what the screen makes of the window in front.
    @Published var menuBarReading: Bool {
        didSet { sd.set(menuBarReading, forKey: "menuBarReading") }
    }
    var screenAutoAll: Bool { screenAutoAlways || screenAutoAllUntil > Date().timeIntervalSince1970 }

    /// The end of today for "today" settings: the next 4 AM.
    static func nextFourAM(after now: Date = Date()) -> Date {
        let cal = Calendar.current
        let four = cal.date(bySettingHour: 4, minute: 0, second: 0, of: now)!
        return four > now ? four : cal.date(byAdding: .day, value: 1, to: four)!
    }
    @Published var screenSuggestMinutes: Int {
        didSet { sd.set(screenSuggestMinutes, forKey: "screenSuggestMinutes") }
    }
    /// On return from `awayPromptMinutes`+ away from the Mac, ask what it was.
    @Published var awayPrompts: Bool {
        didSet { sd.set(awayPrompts, forKey: "awayPrompts") }
    }
    @Published var awayPromptMinutes: Int {
        didSet { sd.set(awayPromptMinutes, forKey: "awayPromptMinutes") }
    }
    /// A block left running through the night becomes Sleep for the stretch
    /// no device was used (`OvernightSleep`), with Undo.
    @Published var autoSleepOvernight: Bool {
        didSet { sd.set(autoSleepOvernight, forKey: "autoSleepOvernight") }
    }
    /// Focus blocks stop automatically (backdated, with Undo) when the screen
    /// is off, locked, or asleep for 5+ min (or idle 30+ min).
    @Published var autoStopAwayFocus: Bool {
        didSet { sd.set(autoStopAwayFocus, forKey: "autoStopAwayFocus") }
    }
    /// Nudge when the day is open, you're at the Mac and nothing is running.
    @Published var idleNudge: Bool {
        didSet { sd.set(idleNudge, forKey: "idleNudge") }
    }
    @Published var interviewDate: Date? {
        didSet {
            sd.set(interviewDate?.timeIntervalSince1970 ?? 0, forKey: "interviewDate")
        }
    }

    // MARK: - Device-local (Mac-specific)

    @Published var siteBlockingEnabled: Bool {
        didSet { UserDefaults.standard.set(siteBlockingEnabled, forKey: "siteBlockingEnabled") }
    }
    @Published var blockDuringBreaks: Bool {
        didSet { UserDefaults.standard.set(blockDuringBreaks, forKey: "blockDuringBreaks") }
    }
    @Published var blockedSites: [String] {
        didSet { UserDefaults.standard.set(blockedSites, forKey: "blockedSites") }
    }
    /// Chrome extension's dark pages: "off", "night", "system" or "always".
    @Published var darkPagesMode: String {
        didSet { UserDefaults.standard.set(darkPagesMode, forKey: "darkPagesMode") }
    }
    @Published var darkPagesFrom: Int {
        didSet { UserDefaults.standard.set(darkPagesFrom, forKey: "darkPagesFrom") }
    }
    @Published var darkPagesTo: Int {
        didSet { UserDefaults.standard.set(darkPagesTo, forKey: "darkPagesTo") }
    }
    @Published var darkPagesBrightness: Int {
        didSet { UserDefaults.standard.set(darkPagesBrightness, forKey: "darkPagesBrightness") }
    }
    @Published var darkPagesContrast: Int {
        didSet { UserDefaults.standard.set(darkPagesContrast, forKey: "darkPagesContrast") }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: "hasCompletedOnboarding") }
    }
    @Published var pomodoroTotalMinutes: Int {
        didSet { UserDefaults.standard.set(pomodoroTotalMinutes, forKey: "pomodoroTotalMinutes") }
    }
    @Published var pomodoroIntervalMinutes: Int {
        didSet { UserDefaults.standard.set(pomodoroIntervalMinutes, forKey: "pomodoroIntervalMinutes") }
    }
    @Published var pomodoroBreakMinutes: Int {
        didSet { UserDefaults.standard.set(pomodoroBreakMinutes, forKey: "pomodoroBreakMinutes") }
    }

    var defaultPomodoroPlan: PomodoroPlan {
        PomodoroPlan(
            totalFocusMinutes: pomodoroTotalMinutes,
            intervalMinutes: pomodoroIntervalMinutes,
            breakMinutes: pomodoroBreakMinutes
        )
    }

    func savePomodoroDefaults(_ plan: PomodoroPlan) {
        if pomodoroTotalMinutes != plan.totalFocusMinutes { pomodoroTotalMinutes = plan.totalFocusMinutes }
        if pomodoroIntervalMinutes != plan.intervalMinutes { pomodoroIntervalMinutes = plan.intervalMinutes }
        if pomodoroBreakMinutes != plan.breakMinutes { pomodoroBreakMinutes = plan.breakMinutes }
    }

    private let sd = SyncedDefaults.shared

    var needsCommitmentToday: Bool {
        guard commitmentEnabled else { return false }
        if lastCommitmentDateEpoch == 0 { return true }
        return !Calendar.current.isDateInToday(Date(timeIntervalSince1970: lastCommitmentDateEpoch))
    }

    func markCommitmentDone(text: String) {
        todayCommitment = text
        lastCommitmentDateEpoch = Date().timeIntervalSince1970
    }

    init() {
        let d = UserDefaults.standard
        let isLegacy = WorkspaceProfileStore.detectExistingLegacyInstall()

        if !d.bool(forKey: "hasCompletedOnboarding") {
            let priorState = isLegacy
                || d.double(forKey: "lastCommitmentDateEpoch") > 0
                || (d.string(forKey: "todayCommitment")?.isEmpty == false)
            if priorState { d.set(true, forKey: "hasCompletedOnboarding") }
        }

        d.register(defaults: [
            "countUpTimer": true,
            "workMinutes": 25.0,
            "shortBreakMinutes": 10.0,
            "longBreakMinutes": 15.0,
            "sessionsBeforeLongBreak": 4,
            "dailyGoalHours": 4,
            "autoStartBreaks": true,
            "autoStartWork": false,
            "soundEnabled": true,
            "siteBlockingEnabled": false,
            "blockDuringBreaks": false,
            "darkPagesMode": isLegacy ? "night" : "off",
            "darkPagesFrom": 19 * 60,
            "darkPagesTo": 7 * 60,
            "darkPagesBrightness": 100,
            "darkPagesContrast": 100,
            "pauseGraceMinutes": 10,
            "autoBreakEnabled": true,
            "commitmentEnabled": false,
            "commitmentReviewReminder": true,
            "leetCodeDailyGoal": 1,
            "leetCodeMinutesGoal": 0,
            "leetCodeTarget": 150,
            "leetCodeNudge": false,
            "leetCodeNudgeMinutes": 20 * 60,
            "commitmentReviewMinutes": 21 * 60,
            "quantGoal": 0,
            "quantWeeklyGoal": 0,
            "sweGoal": 0,
            "sweWeeklyGoal": 0,
            "homeworkDailyGoal": 0,
            "problemSources": [String](),
            "recallAfterSession": false,
            "recallMinMinutes": 20,
            "morningRecall": false,
            "recallDailyCap": 12,
            "journalShortcut": "",
            "leetCodeUsername": "",
            "awayPrompts": true,
            "screenWatch": true,
            "screenSuggest": true,
            "screenSuggestMinutes": 2,
            "screenAutoSwitch": true,
            "screenAutoAlways": true,
            "distractionNudge": true,
            "menuBarStyle": MenuBarStyle.minimal.rawValue,
            "menuBarStreak": !isLegacy,
            "menuBarReading": false,
            "screenEverySwitch": false,
            "screenAutoAllUntil": 0.0,
            "awayPromptMinutes": 15,
            "idleNudge": true,
            "autoSleepOvernight": true,
            "autoStopAwayFocus": true,
            "pomodoroTotalMinutes": 60,
            "pomodoroIntervalMinutes": 30,
            "pomodoroBreakMinutes": 5,
        ])
        countUpTimer = d.bool(forKey: "countUpTimer")
        workMinutes = d.double(forKey: "workMinutes")
        shortBreakMinutes = d.double(forKey: "shortBreakMinutes")
        longBreakMinutes = d.double(forKey: "longBreakMinutes")
        sessionsBeforeLongBreak = d.integer(forKey: "sessionsBeforeLongBreak")
        dailyGoal = d.integer(forKey: "dailyGoalHours")
        autoStartBreaks = d.bool(forKey: "autoStartBreaks")
        autoStartWork = d.bool(forKey: "autoStartWork")
        soundEnabled = d.bool(forKey: "soundEnabled")
        siteBlockingEnabled = d.bool(forKey: "siteBlockingEnabled")
        blockDuringBreaks = d.bool(forKey: "blockDuringBreaks")
        blockedSites = d.stringArray(forKey: "blockedSites") ?? []
        darkPagesMode = d.string(forKey: "darkPagesMode") ?? "night"
        darkPagesFrom = d.integer(forKey: "darkPagesFrom")
        darkPagesTo = d.integer(forKey: "darkPagesTo")
        darkPagesBrightness = d.integer(forKey: "darkPagesBrightness")
        darkPagesContrast = d.integer(forKey: "darkPagesContrast")
        tags = d.stringArray(forKey: "tags") ?? []
        lifeTags = d.stringArray(forKey: FocusCategories.lifeTagsKey) ?? []
        quickStartTag = d.string(forKey: "quickStartTag") ?? (isLegacy ? "HW" : "Deep Work")
        pauseGraceMinutes = d.integer(forKey: "pauseGraceMinutes")
        autoBreakEnabled = d.bool(forKey: "autoBreakEnabled")
        commitmentEnabled = d.bool(forKey: "commitmentEnabled")
        lastCommitmentDateEpoch = d.double(forKey: "lastCommitmentDateEpoch")
        todayCommitment = d.string(forKey: "todayCommitment") ?? ""
        commitmentReviewReminder = d.bool(forKey: "commitmentReviewReminder")
        commitmentReviewMinutes = d.integer(forKey: "commitmentReviewMinutes")
        leetCodeDailyGoal = d.integer(forKey: "leetCodeDailyGoal")
        leetCodeMinutesGoal = d.integer(forKey: "leetCodeMinutesGoal")
        leetCodeTarget = d.integer(forKey: "leetCodeTarget")
        let lcDeadline = d.double(forKey: "leetCodeDeadline")
        leetCodeDeadline = lcDeadline > 0 ? Date(timeIntervalSince1970: lcDeadline) : nil
        leetCodeNudge = d.bool(forKey: "leetCodeNudge")
        leetCodeNudgeMinutes = d.integer(forKey: "leetCodeNudgeMinutes")
        quantGoal = d.integer(forKey: "quantGoal")
        quantWeeklyGoal = d.integer(forKey: "quantWeeklyGoal")
        sweGoal = d.integer(forKey: "sweGoal")
        sweWeeklyGoal = d.integer(forKey: "sweWeeklyGoal")
        homeworkDailyGoal = d.integer(forKey: "homeworkDailyGoal")
        problemSources = d.stringArray(forKey: "problemSources") ?? []
        recallAfterSession = d.bool(forKey: "recallAfterSession")
        recallMinMinutes = d.integer(forKey: "recallMinMinutes")
        morningRecall = d.bool(forKey: "morningRecall")
        recallDailyCap = d.integer(forKey: "recallDailyCap")
        journalShortcut = d.string(forKey: "journalShortcut") ?? ""
        leetCodeUsername = d.string(forKey: "leetCodeUsername") ?? ""
        awayPrompts = d.bool(forKey: "awayPrompts")
        screenWatch = d.bool(forKey: "screenWatch")
        screenSuggest = d.bool(forKey: "screenSuggest")
        screenSuggestMinutes = d.integer(forKey: "screenSuggestMinutes")
        screenAutoSwitch = d.bool(forKey: "screenAutoSwitch")
        screenAutoAlways = d.bool(forKey: "screenAutoAlways")
        distractionNudge = d.bool(forKey: "distractionNudge")
        menuBarStyle = MenuBarStyle(rawValue: d.string(forKey: "menuBarStyle") ?? "") ?? .minimal
        menuBarStreak = d.bool(forKey: "menuBarStreak")
        menuBarReading = d.bool(forKey: "menuBarReading")
        screenEverySwitch = d.bool(forKey: "screenEverySwitch")
        screenAutoAllUntil = d.double(forKey: "screenAutoAllUntil")
        awayPromptMinutes = d.integer(forKey: "awayPromptMinutes")
        idleNudge = d.bool(forKey: "idleNudge")
        autoSleepOvernight = d.bool(forKey: "autoSleepOvernight")
        autoStopAwayFocus = d.bool(forKey: "autoStopAwayFocus")
        let epoch = d.double(forKey: "interviewDate")
        interviewDate = epoch > 0 ? Date(timeIntervalSince1970: epoch) : nil
        hasCompletedOnboarding = d.bool(forKey: "hasCompletedOnboarding")
        pomodoroTotalMinutes = d.integer(forKey: "pomodoroTotalMinutes")
        pomodoroIntervalMinutes = d.integer(forKey: "pomodoroIntervalMinutes")
        pomodoroBreakMinutes = d.integer(forKey: "pomodoroBreakMinutes")

        let isFreshInstall = !hasCompletedOnboarding && !isLegacy
        if isFreshInstall || tags.isEmpty {
            let starter = WorkspaceProfile.forPreset(.general)
            if tags.isEmpty { tags = starter.tagNames }
            if lifeTags.isEmpty { lifeTags = starter.lifeTagNames }
            if d.string(forKey: "quickStartTag") == nil {
                quickStartTag = starter.focusTagNames.first ?? "Deep Work"
            }
        }

        if isLegacy && !d.bool(forKey: "didAddHWChoresTags") {
            for t in ["HW", "Chores"] where !tags.contains(t) { tags.append(t) }
            sd.set(tags, forKey: "tags")
            d.set(true, forKey: "didAddHWChoresTags")
        }

        if isLegacy && !d.bool(forKey: "didAddLifeCategories") {
            let order = ["Quant", "SWE", "AI", "HW", "Class", "Meals", "Leisure", "Sleep", "Chores",
                         "Exercise", "Social", "Commute", "Admin"]
            tags = order.filter { tags.contains($0) || !["Quant", "SWE", "AI", "HW"].contains($0) }
                + tags.filter { !order.contains($0) }
            lifeTags = FocusCategories.defaultLifeTags
            d.set(true, forKey: "didAddLifeCategories")
        }
        if isLegacy && !d.bool(forKey: "didAddJournalingCategory") {
            if !tags.contains("Journaling") { tags.append("Journaling") }
            d.set(true, forKey: "didAddJournalingCategory")
        }
        if isLegacy && !d.bool(forKey: "didAddWellbeingGroup") {
            for tag in FocusCategories.wellbeingTags {
                if !tags.contains(tag) { tags.append(tag) }
                if !lifeTags.contains(tag) { lifeTags.append(tag) }
            }
            d.set(true, forKey: "didAddWellbeingGroup")
        }
        if isLegacy && !d.bool(forKey: "didAddRecruitingCategory") {
            if !tags.contains(FocusCategories.recruiting) { tags.append(FocusCategories.recruiting) }
            lifeTags.removeAll { $0 == FocusCategories.recruiting }
            d.set(true, forKey: "didAddRecruitingCategory")
        }
        // didSet doesn't fire in init, so the migrations above only wrote locally.
        if isLegacy && !d.bool(forKey: "didAddLeetCodeSubcategory") {
            if !tags.contains(FocusCategories.leetCode) { tags.append(FocusCategories.leetCode) }
            lifeTags.removeAll { $0 == FocusCategories.leetCode }
            d.set(true, forKey: "didAddLeetCodeSubcategory")
        }
        if !isFreshInstall {
            sd.set(tags, forKey: "tags")
            sd.set(lifeTags, forKey: FocusCategories.lifeTagsKey)
        }

        // Paused 11/3 (user: never used the morning commitment, the morning
        // recall of yesterday or the recall card after focus). Code and Settings
        // switches stay; turning one back on there sticks.
        if !d.bool(forKey: "didPauseDailyPrompts") {
            commitmentEnabled = false
            recallAfterSession = false
            morningRecall = false
            sd.set(false, forKey: "commitmentEnabled")
            sd.set(false, forKey: "recallAfterSession")
            sd.set(false, forKey: "morningRecall")
            d.set(true, forKey: "didPauseDailyPrompts")
        }

        if tags.contains("AI/ML") {
            tags = tags.map { $0 == "AI/ML" ? "AI" : $0 }
            sd.set(tags, forKey: "tags")
        }

        // When another device updates synced settings, refresh from defaults.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(reloadFromDefaults),
            name: SyncedDefaults.didImportRemoteChanges,
            object: nil
        )
    }

    @objc private func reloadFromDefaults() {
        sd.isReloading = true
        defer { sd.isReloading = false }
        let d = UserDefaults.standard
        countUpTimer = d.bool(forKey: "countUpTimer")
        workMinutes = d.double(forKey: "workMinutes")
        shortBreakMinutes = d.double(forKey: "shortBreakMinutes")
        longBreakMinutes = d.double(forKey: "longBreakMinutes")
        sessionsBeforeLongBreak = d.integer(forKey: "sessionsBeforeLongBreak")
        dailyGoal = d.integer(forKey: "dailyGoalHours")
        autoStartBreaks = d.bool(forKey: "autoStartBreaks")
        autoStartWork = d.bool(forKey: "autoStartWork")
        soundEnabled = d.bool(forKey: "soundEnabled")
        tags = d.stringArray(forKey: "tags") ?? tags
        lifeTags = d.stringArray(forKey: FocusCategories.lifeTagsKey) ?? lifeTags
        pauseGraceMinutes = d.integer(forKey: "pauseGraceMinutes")
        autoBreakEnabled = d.bool(forKey: "autoBreakEnabled")
        commitmentEnabled = d.bool(forKey: "commitmentEnabled")
        lastCommitmentDateEpoch = d.double(forKey: "lastCommitmentDateEpoch")
        todayCommitment = d.string(forKey: "todayCommitment") ?? todayCommitment
        commitmentReviewReminder = d.bool(forKey: "commitmentReviewReminder")
        commitmentReviewMinutes = d.integer(forKey: "commitmentReviewMinutes")
        leetCodeDailyGoal = d.integer(forKey: "leetCodeDailyGoal")
        leetCodeMinutesGoal = d.integer(forKey: "leetCodeMinutesGoal")
        leetCodeTarget = d.integer(forKey: "leetCodeTarget")
        let lcDeadline = d.double(forKey: "leetCodeDeadline")
        leetCodeDeadline = lcDeadline > 0 ? Date(timeIntervalSince1970: lcDeadline) : nil
        leetCodeNudge = d.bool(forKey: "leetCodeNudge")
        leetCodeNudgeMinutes = d.integer(forKey: "leetCodeNudgeMinutes")
        quantGoal = d.integer(forKey: "quantGoal")
        quantWeeklyGoal = d.integer(forKey: "quantWeeklyGoal")
        sweGoal = d.integer(forKey: "sweGoal")
        sweWeeklyGoal = d.integer(forKey: "sweWeeklyGoal")
        homeworkDailyGoal = d.integer(forKey: "homeworkDailyGoal")
        problemSources = d.stringArray(forKey: "problemSources") ?? problemSources
        recallAfterSession = d.bool(forKey: "recallAfterSession")
        recallMinMinutes = d.integer(forKey: "recallMinMinutes")
        morningRecall = d.bool(forKey: "morningRecall")
        recallDailyCap = d.integer(forKey: "recallDailyCap")
        journalShortcut = d.string(forKey: "journalShortcut") ?? ""
        leetCodeUsername = d.string(forKey: "leetCodeUsername") ?? ""
        awayPrompts = d.bool(forKey: "awayPrompts")
        screenWatch = d.bool(forKey: "screenWatch")
        screenSuggest = d.bool(forKey: "screenSuggest")
        screenSuggestMinutes = d.integer(forKey: "screenSuggestMinutes")
        screenAutoSwitch = d.bool(forKey: "screenAutoSwitch")
        screenAutoAlways = d.bool(forKey: "screenAutoAlways")
        distractionNudge = d.bool(forKey: "distractionNudge")
        menuBarStyle = MenuBarStyle(rawValue: d.string(forKey: "menuBarStyle") ?? "") ?? .minimal
        menuBarStreak = d.bool(forKey: "menuBarStreak")
        menuBarReading = d.bool(forKey: "menuBarReading")
        screenEverySwitch = d.bool(forKey: "screenEverySwitch")
        screenAutoAllUntil = d.double(forKey: "screenAutoAllUntil")
        awayPromptMinutes = d.integer(forKey: "awayPromptMinutes")
        idleNudge = d.bool(forKey: "idleNudge")
        autoSleepOvernight = d.bool(forKey: "autoSleepOvernight")
        autoStopAwayFocus = d.bool(forKey: "autoStopAwayFocus")
        let epoch = d.double(forKey: "interviewDate")
        interviewDate = epoch > 0 ? Date(timeIntervalSince1970: epoch) : nil
    }
}
