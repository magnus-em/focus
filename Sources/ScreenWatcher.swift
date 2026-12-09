import AppKit
import SwiftUI
import NaturalLanguage
import CloudKit
import Combine
import EventKit
import FoundationModels
import FocusCore
import ScreenCaptureKit
import Vision

/// What the frontmost window showed over a stretch of time. Device-local;
/// Review images are retained separately in the bounded local evidence store.
struct ScreenSpan: Codable, Equatable, Identifiable, Sendable {
    var start: Date
    var end: Date
    var app: String
    var bundleID: String
    var title: String
    var summary: String
    var category: String?
    /// Keyboard/mouse in use at some snapshot in this span (nil in old data).
    var active: Bool?
    /// Where the label came from: "you" (your earlier answer), "model",
    /// "held" (kept by window stickiness), "focus" (time in Focus). nil in old data.
    var source: String?
    var reason: String?
    var uncertain: Bool?
    var testMode: Bool? = nil
    /// The course this reading belongs to (`ScreenCourse`), and where that
    /// came from: "you", "model", "title", "calendar", "window". nil in old data.
    var course: String? = nil
    var courseBasis: String? = nil
    var id: Date { start }
}

/// High-churn live capture diagnostics kept off `ScreenWatcher`'s main publisher
/// so views observing spans or status don't re-render four times per sample.
@MainActor
final class ScreenInspector: ObservableObject {
    @Published var stage = ""
    @Published var lastSnapshot: ScreenWatcher.Snapshot?
    @Published var coachStatus = ""
}

/// Every 15s (and on every app switch) while you're at the Mac: capture the frontmost window, read it
/// with Vision, label it (your past choices first, then the on-device Apple
/// Intelligence model), and let `ScreenCoach` suggest a backdated switch.
@MainActor
final class ScreenWatcher: ObservableObject {
    static let shared = ScreenWatcher()

    @Published private(set) var spans: [ScreenSpan] = []
    @Published private(set) var status = "Off"
    let inspector = ScreenInspector()
    let sampleDidRecord = PassthroughSubject<Void, Never>()
    private let ioQueue = DispatchQueue(label: "focus.screen.io", qos: .utility)

    private func setStatus(_ next: String) {
        if status != next { status = next }
    }

    static let interval: TimeInterval = 15
    private static let keepDays = 30
    /// Never captured; logged as "Private".
    static let privateApps: Set<String> = [
        "com.apple.Passwords", "com.apple.keychainaccess", "com.apple.MobileSMS", "com.apple.mail",
        "net.whatsapp.WhatsApp", "ru.keepcoder.Telegram", "com.dashlane.dashlanephonefinal",
        "org.torproject.torbrowser", "com.apple.FaceTime",
    ]
    private static let ignoredApps: Set<String> = [
        "com.apple.loginwindow", "com.apple.ScreenSaver.Engine",
    ]
    /// Time in Focus itself is logged (not read: its own text would feed the
    /// model "SWE 1:58:50"), labeled with what's running, and never counts as
    /// evidence for a switch. Includes both local dev and public release bundle IDs.
    nonisolated static let ownBundle: String = Bundle.main.bundleIdentifier ?? "com.magnus.focus"
    nonisolated static let ownBundles: Set<String> = Set([
        "com.magnus.focus",
        "com.seismos.focus",
        "com.seismos.focus.sandbox",
        Bundle.main.bundleIdentifier,
    ].compactMap { $0 })
    nonisolated static func isOwnBundle(_ bundle: String) -> Bool { ownBundles.contains(bundle) }

    /// Apps you've told it to skip (ATV Remote, a music player): never
    /// sampled, and dropped from the log, notes and off-task counts, past ones too.
    static let userIgnoredKey = "screenIgnoredApps"
    static var userIgnored: [String: String] {
        UserDefaults.standard.dictionary(forKey: userIgnoredKey) as? [String: String] ?? [:]
    }
    func setIgnored(_ bundle: String, name: String, _ on: Bool) {
        var m = Self.userIgnored
        m[bundle] = on ? name : nil
        UserDefaults.standard.set(m, forKey: Self.userIgnoredKey)
        if on {
            resetEvidence()
            ScreenEvidenceStore.shared.delete(bundle: bundle)
        }
        objectWillChange.send()
    }

    /// What the last snapshot read, for Settings → Screen → "What it sees".
    struct Snapshot {
        var date: Date
        var app: String
        var bundle: String
        var title: String
        var text: String
        var others: [(window: String, text: String)]
        var category: String?
        var summary: String
        var source: String
        var active: Bool
        var seconds: Double
        var reason: String = ""
        var uncertain = false
    }
    var lastSnapshot: Snapshot? {
        get { inspector.lastSnapshot }
        set { inspector.lastSnapshot = newValue }
    }
    /// Why the coach did or didn't show a card after the last snapshot.
    var coachStatus: String {
        get { inspector.coachStatus }
        set { if inspector.coachStatus != newValue { inspector.coachStatus = newValue } }
    }
    private var labelSource = ""
    private var labelReason = ""
    private var labelUncertain = false
    private var taskContext = LocalTaskContext()
    private var sessionContinuity = SessionContinuity()
    private var continuityCourseHint: String?
    private var lastVisionDisambiguationAt = Date.distantPast
    private var visionDisambiguating = false

    /// Life categories done away from the Mac: while one runs the screen says
    /// nothing about what you're doing, so watching pauses.
    static let offScreenCategories: Set<String> = ["Sleep", "Meals", "Exercise", "Commute", "Chores"]
    /// Set by `ScreenCoach`: the running category, nil when nothing runs.
    var runningCategory: () -> String? = { nil }

    struct PracticeObservation {
        let at: Date
        let slug: String?
    }
    let practiceObservations = PassthroughSubject<PracticeObservation, Never>()
    var onSample: ((ScreenSample) -> Void)?
    private(set) var samples: [ScreenSample] = []

    /// The focus category of the last window you were in (not Focus itself),
    /// read in the last `within` seconds. Nil when that window was something
    /// else or unsure: then Start falls back on your last focus category.
    func recentFocusLabel(in focus: Set<String>, within: TimeInterval = 180, now: Date = Date()) -> String? {
        for s in samples.reversed() {
            if now.timeIntervalSince(s.date) > within { return nil }
            if Self.isOwnBundle(s.bundleID) && s.source != "in-app" { continue }
            guard let c = s.category, !s.uncertain else { return nil }
            return focus.contains(c) ? c : nil
        }
        return nil
    }
    private var settings: AppSettings?
    private var tick: Timer?
    private var busy = false
    private var sampleGeneration = 0
    private var journalWindowID: CGWindowID?
    private var journalWindowChangedAt = Date()
    private var watchSetting: AnyCancellable?
    /// OCR sometimes drops a space in a chat's title ("Activitycategory
    /// naming"), splitting one chat into two windows; the spaced spelling wins.
    private var chatTitles: [String: String] = [:]
    /// Windows that last showed a coding-interview problem (an editor or chat).
    private(set) var codingProblemWindows: [String: Date] = [:]

    private func canonicalChatTitle(_ t: String, bundle: String) -> String {
        let key = bundle + "|" + t.lowercased().filter { !$0.isWhitespace }
        // 11/19: the title's dropdown chevron OCR'd as "v g'", "v Д", "vg", "v kg"…, one chat as six windows.
        if chatTitles[key] == nil, let known = chatTitles.values.first(where: { known in
            known.count >= 6 && t.hasPrefix(known)
                && t.dropFirst(known.count).range(of: #"^\s*[Vv⌄]\s?\S{0,2}'?$"#, options: .regularExpression) != nil
        }) { return known }
        let spaces = { (x: String) in x.filter(\.isWhitespace).count }
        if let known = chatTitles[key], spaces(known) >= spaces(t) { return known }
        if chatTitles.count > 300 { chatTitles.removeAll() }
        chatTitles[key] = t
        return t
    }
    /// What the watcher is doing right now, for the live line on the Dashboard.
    var stage: String {
        get { inspector.stage }
        set { if inspector.stage != newValue { inspector.stage = newValue } }
    }
    var nextSnapshotAt: Date? { tick?.fireDate }
    private struct CachedLabel {
        var category: String?
        var summary: String
        var reason: String
        var uncertain: Bool
    }
    private var cache: [String: CachedLabel] = [:]
    private var recentWindowLabel: [String: (label: CachedLabel, at: Date)] = [:]
    /// The small model flips between neighbors (Math/Reading) on the same
    /// window; a window's label only changes after 3 disagreements in a row.
    private var windowLabel: [String: (category: String, against: Int)] = [:]
    private var unsavedSamples = 0
    private var lastSampleAt = Date.distantPast
    private var lastSampled = ""
    private var lastVisualChangeAt = Date.distantPast
    private var lastFrontMediaState: (app: String, title: String, url: String?, at: Date)?
    private var titleWatch: Timer?
    private var lastSeenTitle = ""
    private var otherScreensReadAt: [String: Date] = [:]
    private struct Read {
        let fingerprint: [UInt8]
        let width: Int, height: Int
        let skipTop: CGFloat, includeSidebar: Bool
        let result: (text: String, fullText: String, header: String?)
        let at: Date
        var imageID: UUID?
    }
    /// Last OCR per window. A window that hasn't visibly changed reuses it for
    /// up to `readReuseSeconds`: Vision's accurate pass on every 3600px capture
    /// kept a core busy all day (10/22: load average 112, beach balls).
    private var lastRead: [CGWindowID: Read] = [:]
    private static let readReuseSeconds: TimeInterval = 60
    private var activationObserver: NSObjectProtocol?
    /// Study notes per activity block, keyed by block start.
    @Published private(set) var activityNotes: [Date: ActivityNotes] = [:]
    private var noting = false
    /// Distinct page text from the last few hours, in memory only: the notes
    /// are written from it and it's never saved.
    private var pageTexts: [PageText] = []

    struct ActivityNotes: Codable, Sendable {
        var title: String
        var bullets: [String]
        var updatedAt: Date
        /// Newest page text already folded into the notes.
        var textThrough: Date
        /// The block these notes were written for. Blocks' edges move as
        /// snapshots smooth, so notes are matched by overlap, not by key.
        var start: Date?
        var end: Date?
    }

    private struct PageText {
        let date: Date
        let window: String
        let text: String
    }

    private let fileURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("screen.json")
    }()

    /// iPhone/iPad app opens and screen-broadcast blocks, from iCloud.
    @Published private(set) var deviceActivities: [DeviceActivity] = []
    private var devicePoll: Timer?
    private var devicesURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("devices.json") }
    private static let deviceTokenKey = "deviceActivityToken"

    private var notesURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("screen-notes.json") }

    private init() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([ScreenSpan].self, from: data) {
            // A course belongs only on study (or unlabeled) readings; 11/14's first
            // Wrong? stamped one on Leisure spans of other windows.
            spans = saved.map { s in
                var s = s
                if let c = s.category, !CoachCourse.studyCategories.contains(c) { s.course = nil; s.courseBasis = nil }
                return s
            }
        }
        if let data = try? Data(contentsOf: devicesURL),
           let saved = try? JSONDecoder().decode([DeviceActivity].self, from: data) {
            deviceActivities = saved
        }
        if let data = try? Data(contentsOf: notesURL),
           let saved = try? JSONDecoder().decode([Date: ActivityNotes].self, from: data) {
            activityNotes = saved
        }
    }

    func start(settings: AppSettings) {
        self.settings = settings
        WorkContextStore.shared.start(settings: settings)
        CrossDeviceStore.shared.start(settings: settings)
        #if FOCUS_LOCAL
        if LocalFeatures.isEnabled { MobileFootprintCollector.shared.start() }
        #endif
        CoachEpisodeStore.shared.start()
        WindowTimelineRecorder.shared.start(settings: settings)
        AIChatStore.shared.start(settings: settings)
        RecruitingStore.shared.start()
        InsightsStore.shared.start()
        InsightsWindowController.shared.registerHotKey()
        PresenceMonitor.shared.isActivelyWatchingMedia = { [weak self] in
            guard let self else { return false }
            return MainActor.assumeIsolated { self.isActivelyWatchingMedia(idle: PresenceMonitor.idleSeconds) }
        }
        guard tick == nil else { return }
        watchSetting = settings.$screenWatch.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] enabled in
            if !enabled { self?.resetEvidence(); ScreenJournalStore.shared.invalidate() }
        }
        if settings.screenWatch, !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        tick = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.sample() }
        }
        devicePoll = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.pollDevices() }
        }
        Task { await pollDevices() }
        // A new tab or document in the same app doesn't activate anything;
        // window titles are cheap to read, so check them between ticks. Only
        // a title that held for one check counts: spinners and streaming
        // output in terminal/agent titles change every second and kept a full
        // capture running every 4s.
        titleWatch = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier else { return }
                let pid = app.processIdentifier
                let title: String
                if let cached = WindowTimelineRecorder.shared.latestRawTitle,
                   cached.pid == pid, Date().timeIntervalSince(cached.at) < 3 {
                    title = cached.title
                } else {
                    guard let fetched = await Task.detached(priority: .utility, operation: { Self.frontTitle(pid: pid) }).value else { return }
                    title = fetched
                }
                let seen = "\(bundle)|\(title)"
                defer { self.lastSeenTitle = seen }
                guard !self.busy, Date().timeIntervalSince(self.lastSampleAt) > 4,
                      seen == self.lastSeenTitle, seen != self.lastSampled else { return }
                await self.sample()
            }
        }
        // Catch app switches right away instead of waiting for the next tick.
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.journalWindowID = nil
                self?.journalWindowChangedAt = Date()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                Task { @MainActor in
                    guard let self, Date().timeIntervalSince(self.lastSampleAt) > 3 else { return }
                    await self.sample()
                }
            }
        }
    }

    // MARK: - Your checks

    /// ✓/✗ on activity blocks: the accuracy score, and labels to learn from.
    struct BlockCheck: Codable {
        var start: Date
        var end: Date
        var said: String?
        var right: Bool
        var actual: String?
        var at: Date
        var disposition: String? = nil
        var testMode: Bool? = nil
    }
    @Published private(set) var checks: [BlockCheck] = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/screen-checks.json")
        return (try? JSONDecoder().decode([BlockCheck].self, from: Data(contentsOf: url))) ?? []
    }()
    private var checksURL: URL { fileURL.deletingLastPathComponent().appendingPathComponent("screen-checks.json") }

    var checkChoices: [String] { (settings?.tags ?? []).filter { !FocusCategories.notFromScreen.contains($0) } }
    var reviewChoices: [String] { settings?.tags ?? [] }

    func check(for a: ScreenActivity) -> BlockCheck? {
        checks.last { min($0.end, a.end) > max($0.start, a.start) }
    }

    private static func checkMode(_ activity: ScreenActivity) -> Bool? {
        let modes = activity.spans.map(\.testMode)
        guard !modes.isEmpty, let first = modes.first!, modes.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    func setCheck(_ a: ScreenActivity, right: Bool, actual: String? = nil) {
        checks.removeAll { min($0.end, a.end) > max($0.start, a.start) }
        checks.append(BlockCheck(start: a.start, end: a.end, said: a.category, right: right, actual: actual, at: Date(),
                                 testMode: Self.checkMode(a)))
        checks.removeAll { $0.end < Date().addingTimeInterval(-60 * 86400) }
        if let data = try? JSONEncoder().encode(checks) { try? data.write(to: checksURL, options: .atomic) }
        let label = right ? a.category : actual
        if a.device == nil, let label, !FocusCategories.notFromScreen.contains(label) {
            let keys = Set(a.spans.filter { !Self.isGeneric(title: $0.title, app: $0.app) }
                .map { Self.memoryKey(bundle: $0.bundleID, title: $0.title) })
            Self.learn(keys, as: label)
            if !FocusCategories.isLife(label), let topSpan = a.spans.first(where: { !Self.isGeneric(title: $0.title, app: $0.app) }) {
                WorkContextStore.shared.ingestUserCorrection(
                    app: topSpan.app, title: topSpan.title, category: label, course: topSpan.course, at: Date()
                )
            }
        }
    }

    func setReviewDisposition(_ a: ScreenActivity, disposition: String) {
        guard ["unsure", "mixed"].contains(disposition) else { return }
        checks.removeAll { min($0.end, a.end) > max($0.start, a.start) }
        checks.append(BlockCheck(start: a.start, end: a.end, said: a.category, right: false,
                                 actual: nil, at: Date(), disposition: disposition))
        checks.removeAll { $0.end < Date().addingTimeInterval(-60 * 86400) }
        if let data = try? JSONEncoder().encode(checks) { try? data.write(to: checksURL, options: .atomic) }
    }

    func checkScore(days: Int = 7) -> (right: Int, total: Int) {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
        let recent = checks.filter { $0.end > cutoff && $0.disposition == nil }
        return (recent.filter(\.right).count, recent.count)
    }

    /// `focus://screen-debug`: the last snapshot, recent samples and the coach's
    /// reasoning as JSON in `Focus/screen-debug.json`, for Claude to read.
    func dumpDebug() {
        let iso = ISO8601DateFormatter()
        var d: [String: Any] = ["episodeStatus": CoachEpisodeStore.shared.status, "episodeError": CoachEpisodeStore.shared.lastError ?? "", "episodeDryRun": CoachEpisodeStore.shared.dryRun, "journalError": ScreenJournalStore.shared.lastError ?? "", "status": status, "coach": coachStatus, "ignored": Self.userIgnored,
                                "modelError": { if #available(macOS 26.0, *) { return ScreenLabeler.lastError ?? "" }; return "" }()]
        if let x = lastSnapshot {
            d["snapshot"] = ["at": iso.string(from: x.date), "app": x.app, "bundle": x.bundle, "title": x.title,
                             "category": x.category ?? "none", "summary": x.summary, "source": x.source,
                             "active": x.active, "seconds": x.seconds, "text": x.text,
                             "reason": x.reason, "uncertain": x.uncertain,
                             "otherScreens": x.others.map { ["window": $0.window, "text": $0.text] }]
        }
        d["samples"] = samples.suffix(40).map {
            ["at": iso.string(from: $0.date), "app": $0.app, "title": $0.title, "category": $0.category ?? "none",
             "summary": $0.summary, "active": $0.active, "learned": $0.learned,
             "reason": $0.reason ?? "", "uncertain": $0.uncertain] as [String: Any]
        }
        d["memory"] = Self.memory
        d["recentTasks"] = taskContext.promptContext()
        d["workingContext"] = WorkContextStore.shared.debugSnapshot()
        d["windows"] = DashboardWindowController.debugWindowsJSON()
        if let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: fileURL.deletingLastPathComponent().appendingPathComponent("screen-debug.json"))
        }
    }

    /// Apps seen in the last week, for the ignore picker.
    func recentApps() -> [(bundle: String, name: String)] {
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        var seen: [String: String] = [:]
        for sp in spans where sp.end > cutoff { seen[sp.bundleID] = sp.app }
        return seen.map { ($0.key, $0.value) }.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    func spans(from: Date, to: Date) -> [ScreenSpan] {
        let ignored = Self.userIgnored
        return spans.filter { $0.end > from && $0.start < to && ignored[$0.bundleID] == nil }
    }

    static var modelAvailable: Bool {
        if #available(macOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        return false
    }

    // MARK: - Sampling

    private func isActivelyWatchingMedia(idle: TimeInterval) -> Bool {
        guard let front = lastFrontMediaState, Date().timeIntervalSince(front.at) < 120 else { return false }
        let recentFrameChange = Date().timeIntervalSince(lastVisualChangeAt) < 90
        return ScreenAutoSwitchPolicy.shouldDeferIdleAway(
            idleSeconds: idle,
            app: front.app,
            title: front.title,
            url: front.url,
            systemAudioPlaying: PresenceMonitor.isSystemAudioOutputRunning(),
            recentVisualFrameChanged: recentFrameChange
        )
    }

    private func sample() async {
        guard let settings, settings.screenWatch else { setStatus("Off"); taskContext.clear(); return }
        guard settings.hasCompletedOnboarding else { setStatus("Finishing setup"); taskContext.clear(); return }
        guard !busy else { return }
        guard !PresenceMonitor.shared.isAway else { setStatus("Paused while you're away"); taskContext.clear(); return }
        let idle = PresenceMonitor.idleSeconds
        let watchingMedia = isActivelyWatchingMedia(idle: idle)
        guard idle < PresenceMonitor.idleAwaySeconds || watchingMedia else {
            setStatus("Paused, no keyboard or mouse for 10 min"); taskContext.clear(); return
        }
        // Reading without touching anything still counts as being here (you
        // only count as away at 10 min), just sampled once a minute unless a video is playing.
        if idle >= 300, !watchingMedia, Date().timeIntervalSince(lastSampleAt) < 60 { return }
        // During Chores etc. a lit screen says nothing, but hands on the
        // keyboard/mouse mean you're back, so watch (and suggest) again.
        if let c = runningCategory(), Self.offScreenCategories.contains(c), idle > 30 {
            setStatus("Paused during \(c) until you use the Mac")
            return
        }
        guard CGPreflightScreenCaptureAccess() else { setStatus("Needs Screen Recording permission"); return }
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier,
              !Self.ignoredApps.contains(bundle) else { return }
        if Self.userIgnored[bundle] != nil {
            taskContext.clear()
            sessionContinuity.clear()
            setStatus("Skipping \(app.localizedName ?? bundle) (ignored)")
            return
        }
        let appName = app.localizedName ?? bundle
        let now = Date()
        let generation = sampleGeneration
        let journalToken = ScreenJournalStore.shared.token
        let trackedAtCapture = runningCategory()

        if Self.isOwnBundle(bundle) {
            let window = NSApp.keyWindow?.title ?? ""
            lastSampleAt = now
            if let inApp = FocusActivityTracker.shared.active, idle < 90 {
                lastSampled = "\(bundle)|\(inApp.source)|\(inApp.title)"
                sessionContinuity.observeConfirmed(category: inApp.category, course: inApp.course,
                                                   title: inApp.title, text: inApp.summary, at: now)
                record(ScreenSample(date: now, app: "Focus", bundleID: bundle, title: inApp.title,
                                    summary: inApp.summary, category: inApp.category,
                                    active: true, learned: true, source: "in-app",
                                    reason: "Active study inside Focus", uncertain: false,
                                    course: inApp.course, courseBasis: inApp.course != nil ? "in-app" : nil))
                return
            }
            lastSampled = "\(bundle)|\(window)"
            record(ScreenSample(date: now, app: "Focus", bundleID: bundle, title: window.isEmpty ? "Focus" : window,
                                summary: "Checking Focus", category: runningCategory().flatMap { $0 == "Break" ? nil : $0 },
                                active: idle < 90, source: "focus"))
            return
        }

        if Self.privateApps.contains(bundle) {
            practiceObservations.send(.init(at: now, slug: nil))
            // Keep taskContext and sessionContinuity intact across brief Messages/private glances;
            // they expire naturally on TTL and reset on away/sleep/lock (`resetEvidence()`).
            // Apple Mail stays completely private (zero capture/OCR/title) while still resolving cleanly to Admin.
            let privateCategory: String? = (bundle == "com.apple.mail" && candidateCategories().contains("Admin")) ? "Admin" : nil
            record(ScreenSample(date: now, app: appName, bundleID: bundle, title: "", summary: "Private", category: privateCategory,
                                active: idle < 90, source: privateCategory != nil ? "app-rule" : nil,
                                reason: privateCategory != nil ? "Email (private, not captured)" : nil))
            return
        }

        busy = true
        lastSampleAt = now
        stage = "Capturing \(appName)"
        defer { busy = false; stage = "" }
        // Other monitors' windows are re-read at most once a minute each.
        otherScreensReadAt = otherScreensReadAt.filter { now.timeIntervalSince($0.value) < 3600 }
        let recentOthers = Set(otherScreensReadAt.filter { now.timeIntervalSince($0.value) < 60 }.keys)
        guard let capture = await Self.captureWindows(pid: app.processIdentifier, skipOthers: recentOthers) else { return }
        guard canRecordSample(generation: generation, bundle: bundle) else { return }
        let shot = capture.front
        let capturedAt = Date()
        if journalWindowID != shot.windowID {
            journalWindowID = shot.windowID
            journalWindowChangedAt = capturedAt
        }
        let focusReportAtCapture = BrowserBridge.shared.focusReport
        let browserTabAtCapture = BrowserBridge.shared.activeTab
        let windowChangedAtCapture = journalWindowChangedAt
        let skip = Self.chromeFraction(shot, bundle: bundle)
        stage = "Reading text in \(appName)"
        let includeSidebar = !Self.chatApps.contains(bundle)
        let print = await Task.detached(priority: .utility) { Self.fingerprint(shot.image) }.value
        let reused = lastRead[shot.windowID].flatMap { r in
            r.width == shot.image.width && r.height == shot.image.height && r.skipTop == skip
                && r.includeSidebar == includeSidebar && now.timeIntervalSince(r.at) < Self.readReuseSeconds
                && Self.looksSame(r.fingerprint, print) ? r : nil
        }
        let read = if let reused { reused.result } else {
            await Task.detached(priority: .utility) {
                Self.recognize(shot.image, skipTop: skip, includeSidebar: includeSidebar)
            }.value
        }
        let visualFrameChanged = reused == nil
        if visualFrameChanged {
            lastVisualChangeAt = now
            lastRead = lastRead.filter { now.timeIntervalSince($0.value.at) < Self.readReuseSeconds }
            lastRead[shot.windowID] = Read(fingerprint: print, width: shot.image.width, height: shot.image.height,
                                           skipTop: skip, includeSidebar: includeSidebar, result: read, at: now)
        }
        let text = read.text
        guard canRecordSample(generation: generation, bundle: bundle) else { return }
        var title = shot.title
        if Self.chatApps.contains(bundle), Self.isGeneric(title: title, app: appName), let h = read.header,
           !Self.isGeneric(title: h, app: appName) {
            title = canonicalChatTitle(h, bundle: bundle)
        }
        // Fullscreen browser videos often expose an empty CGWindowName; recover the
        // regular tab title when Chrome's extension confirms a fresh non-incognito focus report.
        if Self.browsers.contains(bundle), title.isEmpty,
           let report = focusReportAtCapture, !report.incognito, report.windowID >= 0,
           capturedAt.timeIntervalSince(report.at) >= 0, capturedAt.timeIntervalSince(report.at) <= 45,
           !report.title.isEmpty {
            title = report.title
        }
        let imageID: UUID?
        if let id = reused?.imageID, ScreenEvidenceStore.shared.enabled, !ScreenEvidenceStore.shared.deleting {
            imageID = id
        } else {
            imageID = await ScreenEvidenceStore.shared.record(image: shot.image, at: now, bundle: bundle, title: title)
            if let imageID, lastRead[shot.windowID]?.at == (reused?.at ?? now) { lastRead[shot.windowID]?.imageID = imageID }
        }
        guard canRecordSample(generation: generation, bundle: bundle) else { return }
        // The Chrome extension knows the tab's address; the picture doesn't.
        var url: String?
        if Self.browsers.contains(bundle), let tab = browserTabAtCapture,
           now.timeIntervalSince(tab.at) < 300, !tab.title.isEmpty,
           BrowserWindowPrivacy.sameTab(windowTitle: title, tabTitle: tab.title)
            || title.hasPrefix(tab.title) || tab.title.hasPrefix(title) {
            url = tab.url
        }
        lastFrontMediaState = (app: appName, title: title, url: url, at: now)
        keepPageText(text, window: title.isEmpty ? appName : "\(appName): \(title)", at: now)
        var otherTexts: [(window: String, text: String)] = []
        for (otherApp, other, otherBundle) in capture.others where Self.userIgnored[otherBundle] == nil {
            let key = "\(otherApp): \(other.title)"
            otherScreensReadAt[key] = now
            let otherSkip = Self.chromeFraction(other, bundle: otherBundle)
            let otherText = await Task.detached(priority: .utility) { Self.recognizeText(other.image, skipTop: otherSkip) }.value
            keepPageText(otherText, window: "\(key) (other screen)", at: now)
            otherTexts.append((key, otherText))
        }
        guard canRecordSample(generation: generation, bundle: bundle) else { return }
        stage = "Labeling \(title.isEmpty ? appName : title)"
        let (category, summary) = await classify(app: appName, bundle: bundle, title: title, text: text, url: url)
        guard canRecordSample(generation: generation, bundle: bundle) else { return }
        setStatus(Self.modelAvailable ? "Watching" : "Watching · Apple Intelligence off, learning from your choices only")
        lastSampled = "\(bundle)|\(shot.title)"
        let learned = category != nil && !Self.isGeneric(title: title, app: appName)
            && Self.memory[Self.memoryKey(bundle: bundle, title: title)] == category
            && Self.usableMemoryKey(Self.memoryKey(bundle: bundle, title: title))
            && !labelUncertain
        let currentIdle = PresenceMonitor.idleSeconds
        let activelyEngaged = ScreenAutoSwitchPolicy.isActivelyEngaged(
            idleSeconds: currentIdle,
            idleAwaySeconds: isActivelyWatchingMedia(idle: currentIdle)
                ? ScreenAutoSwitchPolicy.mediaAwayCapSeconds
                : PresenceMonitor.idleAwaySeconds,
            app: appName,
            title: title,
            url: url,
            visualFrameChanged: visualFrameChanged,
            systemAudioPlaying: PresenceMonitor.isSystemAudioOutputRunning(),
            isOffScreenCategory: runningCategory().map(Self.offScreenCategories.contains) ?? false
        )
        lastSnapshot = Snapshot(date: now, app: appName, bundle: bundle, title: url.map { "\(title) · \($0)" } ?? title,
                                text: text, others: otherTexts,
                                category: category, summary: summary, source: labelSource,
                                active: activelyEngaged, seconds: Date().timeIntervalSince(now),
                                reason: labelReason, uncertain: labelUncertain)
        if activelyEngaged {
            taskContext.record(app: appName, title: title, category: category, summary: summary, text: text,
                               confirmed: learned, uncertain: labelUncertain, at: now)
        }
        let source: String? = labelSource.hasPrefix("your earlier answer") ? "you"
            : labelSource == "your rule" ? "user-rule"
            : labelSource == "remote rule" ? "remote-rule"
            : labelSource == "your Focus project rule" ? "rule"
            : (labelSource == "personal media app" || labelSource == "news site" || labelSource == "social feed" || labelSource == "email rule") ? "app-rule"
            : ["LeetCode practice site", "coding practice site", "journal app", "visible ML study rule"].contains(labelSource) ? "hard-rule"
            : labelSource.hasPrefix("working context") ? "context"
            : labelSource.hasPrefix("active work thread") ? "thread"
            : labelSource.hasPrefix("learned classifier") ? "knn"
            : labelSource.hasPrefix("kept") ? "held"
            : labelSource.hasPrefix("cloud") ? "cloud"
            : labelSource.contains("model") ? "model" : nil
        let browser = Self.browsers.contains(bundle)
        let privateMarker = (title + "\n" + read.fullText).range(of: #"(?i)\b(incognito|private browsing)\b"#, options: .regularExpression) != nil
        let privacy: ScreenJournal.Privacy = browser ? (privateMarker ? .incognito : BrowserWindowPrivacy.decide(
            report: focusReportAtCapture, capturedTitle: title, windowChangedAt: windowChangedAtCapture,
            capturedAt: capturedAt, nativeWindowMatches: Self.frontWindowID(pid: app.processIdentifier) == shot.windowID,
            isChrome: bundle == "com.google.Chrome")) : .notBrowser
        practiceObservations.send(.init(at: now, slug: PrepURL.practiceSlug(
            url: url, privacy: privacy, active: activelyEngaged && category != "Admin")))
        ScreenJournalStore.shared.record(.init(at: now, end: now.addingTimeInterval(Self.interval),
            app: appName, bundle: bundle, windowID: "\(app.processIdentifier):\(shot.windowID)", title: title,
            url: privacy == .incognito ? nil : url, category: category, trackedCategory: trackedAtCapture, active: activelyEngaged,
            idleSeconds: currentIdle, privacy: privacy, evidenceImageID: imageID, text: read.fullText), token: journalToken)
        let course = courseReading(app: appName, bundle: bundle, title: title, url: privacy == .incognito ? nil : url,
                                   category: labelUncertain ? nil : category, at: now)
        let resolvedCourse = course?.course ?? continuityCourseHint
        let resolvedCourseBasis = course?.basis.rawValue ?? (continuityCourseHint != nil ? "window" : nil)
        if let category, !labelUncertain, activelyEngaged, source != "thread" {
            sessionContinuity.observeConfirmed(category: category, course: resolvedCourse, app: appName, title: title, text: text, at: now)
        }
        if activelyEngaged, privacy != .incognito {
            WorkContextStore.shared.ingestLocalSample(
                app: appName, title: title, url: privacy == .incognito ? nil : url,
                text: text, summary: summary,
                category: labelUncertain ? nil : category,
                course: resolvedCourse, at: now,
                allowedCategories: candidateCategories()
            )
        }
        if ScreenClassificationPolicy.showsInterviewProblem(app: appName, title: title, text: text) {
            codingProblemWindows[Self.memoryKey(bundle: bundle, title: title)] = now
        }
        record(ScreenSample(date: now, app: appName, bundleID: bundle, title: title,
                            summary: summary, category: category, active: activelyEngaged,
                            learned: learned, source: source, reason: labelReason, uncertain: labelUncertain,
                            course: resolvedCourse, courseBasis: resolvedCourseBasis))
        if shouldRunLiveGrokVision(windowKey: "\(bundle)|\(title)", category: category, source: source,
                                   app: appName, title: title, privacy: privacy, text: text,
                                   activelyEngaged: activelyEngaged, now: now) {
            let shotImage = shot.image
            let safeURL = privacy == .incognito ? nil : url
            Task { [weak self] in
                await self?.disambiguateWithVision(image: shotImage, app: appName, bundle: bundle, title: title,
                                                   url: safeURL, ocr: text, at: now, running: trackedAtCapture)
            }
        }
    }

    private func canRecordSample(generation: Int, bundle: String) -> Bool {
        let idle = PresenceMonitor.idleSeconds
        return generation == sampleGeneration && settings?.screenWatch == true && !PresenceMonitor.shared.isAway
            && (idle < PresenceMonitor.idleAwaySeconds || isActivelyWatchingMedia(idle: idle))
            && !Self.privateApps.contains(bundle) && Self.userIgnored[bundle] == nil
    }

    private func record(_ s: ScreenSample) {
        samples.append(s)
        if samples.count > 240 { samples.removeFirst(samples.count - 240) }

        let end = s.date.addingTimeInterval(Self.interval)
        let testMode = settings?.screenEverySwitch ?? false
        // A reading that ran late (labeling, a skipped tick) leaves a hole
        // after the previous span; the second-by-second window log says
        // whether that window stayed in front through it.
        let recorder = WindowTimelineRecorder.shared
        let continuous = { (last: ScreenSpan) in
            s.date.timeIntervalSince(last.end) < Self.interval
                || (s.date.timeIntervalSince(last.end) < 180
                    && recorder.wasFront(bundle: s.bundleID, from: last.end, to: s.date))
        }
        if var last = spans.last, last.bundleID == s.bundleID, last.title == s.title, last.category == s.category,
           last.course == s.course,
           (last.uncertain ?? false) == s.uncertain, last.testMode == testMode, continuous(last) {
            last.end = end
            last.summary = s.summary
            last.active = (last.active ?? false) || s.active
            last.source = s.source ?? last.source
            last.reason = s.reason
            last.uncertain = s.uncertain
            last.courseBasis = s.courseBasis ?? last.courseBasis
            spans[spans.count - 1] = last
        } else {
            var start = s.date
            if let last = spans.last, last.end > s.date { spans[spans.count - 1].end = s.date }
            else if let last = spans.last, last.end < s.date, s.date.timeIntervalSince(last.end) < 180 {
                // Fill the hole from both sides: the previous window until it
                // left the front, this one from when it came to the front.
                let since = recorder.front?.bundle == s.bundleID ? recorder.frontSince : s.date
                let switchAt = min(s.date, max(last.end, since))
                if last.bundleID != s.bundleID, recorder.wasFront(bundle: last.bundleID, from: last.end, to: switchAt) {
                    spans[spans.count - 1].end = switchAt
                }
                if switchAt < s.date, recorder.wasFront(bundle: s.bundleID, from: switchAt, to: s.date) {
                    start = max(spans[spans.count - 1].end, switchAt)
                }
            }
            spans.append(ScreenSpan(start: start, end: end, app: s.app, bundleID: s.bundleID,
                                    title: s.title, summary: s.summary, category: s.category, active: s.active,
                                    source: s.source, reason: s.reason, uncertain: s.uncertain, testMode: testMode,
                                    course: s.course, courseBasis: s.courseBasis))
        }
        unsavedSamples += 1
        if unsavedSamples >= 4 { save() }
        sampleDidRecord.send()
        onSample?(s)
        Task { await updateNotes() }
    }

    /// After sleep, lid close, lock or display off the old evidence is stale.
    func resetEvidence() {
        practiceObservations.send(.init(at: Date(), slug: nil))
        sampleGeneration &+= 1
        samples.removeAll()
        taskContext.clear()
        sessionContinuity.clear()
        continuityCourseHint = nil
        cache.removeAll()
        lastRead.removeAll()
        visionCheckedAt.removeAll()
    }

    func save(sync: Bool = false) {
        unsavedSamples = 0
        let cutoff = Date().addingTimeInterval(-Double(Self.keepDays) * 86400)
        let expired = spans.filter { $0.end < cutoff }
        let expiredNotes = activityNotes.filter { $0.key < cutoff }
        let snapshotSpans = spans
        let snapshotNotes = activityNotes
        let spansURL = fileURL
        let notesFileURL = notesURL
        let work: @Sendable () -> Void = { [weak self] in
            var keptSpans = snapshotSpans
            var keptNotes = snapshotNotes
            var pruned = false
            // Old rows move to a monthly archive for long-range insights; if that
            // write fails they stay here and are tried again next save.
            if !expired.isEmpty || !expiredNotes.isEmpty {
                if ScreenArchive.append(spans: expired, notes: expiredNotes) {
                    keptSpans.removeAll { $0.end < cutoff }
                    keptNotes = keptNotes.filter { $0.key >= cutoff }
                    pruned = true
                }
            }
            if let data = try? JSONEncoder().encode(keptSpans) { try? data.write(to: spansURL, options: .atomic) }
            if let data = try? JSONEncoder().encode(keptNotes) { try? data.write(to: notesFileURL, options: .atomic) }
            if pruned {
                Task { @MainActor [weak self] in
                    self?.spans.removeAll { $0.end < cutoff }
                    self?.activityNotes = self?.activityNotes.filter { $0.key >= cutoff } ?? [:]
                }
            }
        }
        if sync { ioQueue.sync(execute: work) } else { ioQueue.async(execute: work) }
    }

    // MARK: - iPhone / iPad

    private func pollDevices() async {
        let d = UserDefaults.standard
        let token = d.data(forKey: Self.deviceTokenKey).flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        guard let (changes, newToken) = try? await DeviceActivityCloud.changes(since: token) else { return }
        if let newToken, let data = try? NSKeyedArchiver.archivedData(withRootObject: newToken, requiringSecureCoding: true) {
            d.set(data, forKey: Self.deviceTokenKey)
        }
        guard !changes.isEmpty else { return }
        var byID = Dictionary(deviceActivities.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for var c in changes {
            if c.kind == .open, c.category == nil { c.category = await categoryForApp(c.app, device: c.device) }
            byID[c.id] = c
        }
        let cutoff = Date().addingTimeInterval(-Double(Self.keepDays) * 86400)
        deviceActivities = byID.values.filter { $0.date > cutoff }.sorted { $0.date < $1.date }
        let snapshotDevices = deviceActivities
        let targetURL = devicesURL
        ioQueue.async {
            if let data = try? JSONEncoder().encode(snapshotDevices) { try? data.write(to: targetURL, options: .atomic) }
        }
        CrossDeviceStore.shared.refreshToday()
    }

    private func categoryForApp(_ app: String, device: String) async -> String? {
        let candidates = candidateCategories()
        if let known = Self.memory[Self.memoryKey(bundle: "ios", title: app)], candidates.contains(known) {
            let decision = ScreenClassificationPolicy.evaluate(category: known, app: app, title: "", text: "", source: .learned)
            if !decision.uncertain { return known }
        }
        guard #available(macOS 26.0, *), Self.modelAvailable else { return nil }
        return await ScreenLabeler.classify(app: app, title: "\(app) app on an \(device)", text: "", categories: candidates)?.0
    }

    /// App opens become anti-inflation spans via `CrossDeviceFusion.cleanAppSpans`
    /// (debouncing Control Center bounces, clipping on active Mac input, rejecting
    /// sleep/workout ghosts, and bounding unclosed opens).
    private func deviceBlocks(from: Date, to: Date) -> [ScreenActivity] {
        var out: [ScreenActivity] = []
        let inRange = deviceActivities.filter { ($0.end ?? $0.date) > from && $0.date < to }
        for b in inRange where b.kind == .block {
            let end = b.end ?? b.date
            let span = ScreenSpan(start: b.date, end: end, app: "\(b.device) screen", bundleID: "ios:\(b.device):screen",
                                  title: "", summary: b.title, category: b.category)
            var a = ScreenActivity(start: b.date, end: end, category: b.category, spans: [span])
            a.device = b.device
            a.deviceNotes = ActivityNotes(title: b.title, bullets: b.bullets, updatedAt: end, textThrough: end)
            out.append(a)
        }
        let macActive = spans(from: from, to: to)
            .filter { $0.active ?? true }
            .map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
        let sessions = ScreenCoach.shared?.sessions ?? []
        let sleepIntervals: [DateInterval] = sessions.compactMap { s in
            guard s.type == .work, s.label == "Sleep" else { return nil }
            let sEnd = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard sEnd > from && s.startTime < to else { return nil }
            return DateInterval(start: s.startTime, end: sEnd)
        }
        let workoutIntervals: [DateInterval] = sessions.compactMap { s in
            guard s.type == .work, s.label == "Exercise" else { return nil }
            let sEnd = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard sEnd > from && s.startTime < to else { return nil }
            return DateInterval(start: s.startTime, end: sEnd)
        }
        let cleanSpans = CrossDeviceFusion.cleanAppSpans(
            deviceActivities: deviceActivities,
            macActive: macActive,
            sleepIntervals: sleepIntervals,
            workoutIntervals: workoutIntervals,
            from: from, to: to, now: Date()
        )
        for cs in cleanSpans {
            let span = ScreenSpan(start: cs.start, end: cs.end, app: "\(cs.device) · \(cs.app)",
                                  bundleID: "ios:\(cs.device):\(cs.app)", title: "", summary: cs.app, category: cs.category)
            var a = ScreenActivity(start: cs.start, end: cs.end, category: cs.category, spans: [span])
            a.device = cs.device
            out.append(a)
        }
        return out
    }

    // MARK: - Activities

    /// Spans grouped into stretches of one kind of work. Blips under a minute
    /// between two spans of the same category don't split a block.
    /// Mac blocks and iPhone/iPad blocks, oldest first.
    /// While an iPad screen-notes block runs, Mac snapshots with no keyboard or
    /// mouse input are just a lit screen nobody's looking at: drop them so the
    /// same time isn't logged twice. Used-at-the-same-time stays.
    func activities(from: Date, to: Date) -> [ScreenActivity] {
        let devices = deviceBlocks(from: from, to: to)
        let watched = devices.filter { $0.deviceNotes != nil }.map { DateInterval(start: $0.start, end: max($0.end, $0.start)) }
        let mac = macActivities(from: from, to: to, excluding: watched)
        return (mac + devices).sorted { $0.start < $1.start }
    }

    private func macActivities(from: Date, to: Date, excluding watched: [DateInterval] = []) -> [ScreenActivity] {
        let list = spans(from: from, to: to).sorted { $0.start < $1.start }.filter { s in
            s.active != false || !watched.contains { $0.intersects(DateInterval(start: s.start, end: max(s.end, s.start))) }
        }
        var smoothed = list.map(\.category)
        if list.count >= 3 {
            for i in 1..<(list.count - 1) {
                let d = list[i].end.timeIntervalSince(list[i].start)
                if d < 60, smoothed[i - 1] == smoothed[i + 1], smoothed[i] != smoothed[i - 1] { smoothed[i] = smoothed[i - 1] }
            }
        }
        var out: [ScreenActivity] = []
        for (i, span) in list.enumerated() {
            let c = smoothed[i]
            if var last = out.last, last.category == c, span.start.timeIntervalSince(last.end) < 5 * 60 {
                last.end = max(last.end, span.end)
                last.spans.append(span)
                out[out.count - 1] = last
            } else {
                out.append(ScreenActivity(start: span.start, end: span.end, category: c, spans: [span]))
            }
        }
        return out
    }

    /// Block edges can move a little as new snapshots smooth older ones, so
    /// notes keyed anywhere inside the block still belong to it.
    func notes(for a: ScreenActivity) -> ActivityNotes? {
        if let n = a.deviceNotes { return n }
        if a.device != nil { return nil }
        return notesEntry(for: a)?.value
    }

    /// The notes overlapping this block most. Keying by exact start lost them
    /// whenever the start moved, and the writer then re-noted old blocks
    /// forever and never reached the live one (10/13: no notes after noon).
    private func notesEntry(for a: ScreenActivity) -> (key: Date, value: ActivityNotes)? {
        var best: (key: Date, value: ActivityNotes, overlap: TimeInterval)?
        for (k, n) in activityNotes {
            let s = n.start ?? k, e = n.end ?? k.addingTimeInterval(60)
            let o = min(e, a.end).timeIntervalSince(max(s, a.start))
            guard o > 0 || (s >= a.start && s < a.end) else { continue }
            if best == nil || o > best!.overlap { best = (k, n, max(o, 0)) }
        }
        return best.map { ($0.key, $0.value) }
    }

    func name(for a: ScreenActivity) -> String { notes(for: a)?.title ?? a.topTitle }

    /// Distinct page text read since `date` (in memory only; the prompt log
    /// copies it out on purpose).
    func pages(since date: Date) -> [(date: Date, window: String, text: String)] {
        pageTexts.filter { $0.date >= date }.map { ($0.date, $0.window, $0.text) }
    }

    private func keepPageText(_ text: String, window: String, at date: Date) {
        guard text.count >= 40 else { return }
        if pageTexts.suffix(40).contains(where: { $0.window == window && $0.text == text }) { return }
        pageTexts.append(PageText(date: date, window: window, text: text))
        pageTexts.removeAll { date.timeIntervalSince($0.date) > 4 * 3600 }
    }

    /// One model call per sample at most: first a just-finished block gets its
    /// last pages folded in, then the live block every 5 min as new pages appear
    /// (was 90s; with the 15s labels it kept Apple's model busy all day).
    private func updateNotes() async {
        guard !noting, #available(macOS 26.0, *), Self.modelAvailable else { return }
        let now = Date()
        let blocks = macActivities(from: now.addingTimeInterval(-4 * 3600), to: now)
            .filter { $0.end.timeIntervalSince($0.start) >= 90 }
        func fresh(_ b: ScreenActivity) -> [PageText] {
            let since = notes(for: b)?.textThrough ?? .distantPast
            return pageTexts.filter { $0.date >= b.start && $0.date < b.end && $0.date > since }
        }
        let live = blocks.last.flatMap { now.timeIntervalSince($0.end) < 60 ? $0 : nil }
        let liveDue = live.flatMap { b in
            !fresh(b).isEmpty && now.timeIntervalSince(notes(for: b)?.updatedAt ?? .distantPast) >= 300 ? b : nil
        }
        // Live block first, then the newest finished block with unread pages.
        let target = liveDue ?? blocks.reversed().first { $0.id != live?.id && !fresh($0).isEmpty }
        guard let b = target else { return }
        let pages = fresh(b)
        noting = true
        stage = "Writing notes for \(b.category ?? "this block")"
        defer { noting = false; if stage.hasPrefix("Writing notes") { stage = "" } }
        let previous = notes(for: b)
        // Filter out stray <20s glanced windows when dominant windows exist in the block
        // (12/6: a 6s ChatGPT "Caesar Salad Recipe" glance hijacked the title of a 14m CPSC 3231 PSet block).
        let spanDurations: [String: TimeInterval] = b.spans.reduce(into: [:]) { acc, sp in
            let w = sp.title.isEmpty ? sp.app : "\(sp.app): \(sp.title)"
            acc[w, default: 0] += max(0, sp.end.timeIntervalSince(sp.start))
        }
        let dominantPages = pages.filter { (spanDurations[$0.window] ?? 30) >= 20 }
        let selectedPages = dominantPages.isEmpty ? pages : dominantPages
        let blockCourse = b.spans.compactMap(\.course).first
        let contextHint = WorkContextStore.shared.activeThreadTitle(forCategory: b.category, course: blockCourse)
        if let (title, bullets) = await ScreenLabeler.studyNotes(
            category: b.category ?? "Unlabeled", windows: b.distinctTitles,
            previous: previous.map { ($0.title, $0.bullets) },
            pages: selectedPages.map { ($0.window, $0.text) },
            contextHint: contextHint
        ) {
            for (k, n) in activityNotes {
                let s = n.start ?? k, e = n.end ?? k
                if (s >= b.start && s < b.end) || (e > b.start && s < b.end) { activityNotes[k] = nil }
            }
            activityNotes[b.start] = ActivityNotes(title: title, bullets: bullets, updatedAt: now,
                                                   textThrough: pages.map(\.date).max() ?? now,
                                                   start: b.start, end: b.end)
        }
    }

    // MARK: - Capture + OCR

    private struct Shot: @unchecked Sendable {
        let image: CGImage
        let title: String
        let heightPoints: CGFloat
        let windowID: CGWindowID
    }

    /// Their tab strip and bookmarks bar OCR first and filled the 1500-char
    /// budget (godbolt read as "Ask Gemini / 3231 Study Guides / …" → Math).
    nonisolated static let browsers: Set<String> = [
        "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser",
    ]
    nonisolated private static let browserChromePoints: CGFloat = 120

    private struct Capture {
        let front: Shot
        /// Top window on each other display: context for notes, not the label.
        let others: [(app: String, shot: Shot, bundle: String)]
    }

    /// Off-main-thread builder for Day/Week screen lanes from a snapshot of spans and notes.
    nonisolated static func macScreen(spans allSpans: [ScreenSpan], notes allNotes: [Date: ActivityNotes],
                                      ignored: Set<String>, from: Date, to: Date) -> (screen: [DayStory.Screen], notes: [DayStory.Note]) {
        guard to > from else { return ([], []) }
        let list = allSpans
            .filter { $0.end > from && $0.start < to && !ignored.contains($0.bundleID) }
            .sorted { $0.start < $1.start }
        var smoothed = list.map(\.category)
        if list.count >= 3 {
            for i in 1..<(list.count - 1) {
                let d = list[i].end.timeIntervalSince(list[i].start)
                if d < 60, smoothed[i - 1] == smoothed[i + 1], smoothed[i] != smoothed[i - 1] { smoothed[i] = smoothed[i - 1] }
            }
        }
        var blocks: [(start: Date, end: Date, category: String?)] = []
        for (i, span) in list.enumerated() {
            let c = smoothed[i]
            if var last = blocks.last, last.category == c, span.start.timeIntervalSince(last.end) < 5 * 60 {
                last.end = max(last.end, span.end)
                blocks[blocks.count - 1] = last
            } else {
                blocks.append((span.start, span.end, c))
            }
        }
        let screen = blocks.map { DayStory.Screen(start: $0.start, end: $0.end, category: $0.category) }
        let notes: [DayStory.Note] = blocks.compactMap { a in
            var best: (title: String, overlap: TimeInterval)?
            for (k, n) in allNotes {
                let s = n.start ?? k, e = n.end ?? k.addingTimeInterval(60)
                let o = min(e, a.end).timeIntervalSince(max(s, a.start))
                guard o > 0 || (s >= a.start && s < a.end) else { continue }
                if best == nil || o > best!.overlap { best = (n.title, max(o, 0)) }
            }
            return best.map { DayStory.Note(start: a.start, end: a.end, title: $0.title) }
        }
        return (screen, notes)
    }

    private nonisolated static func frontTitle(pid: pid_t) -> String? {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return info.first {
            ($0[kCGWindowLayer as String] as? Int) == 0 && ($0[kCGWindowOwnerPID as String] as? Int32) == pid
        }.map { $0[kCGWindowName as String] as? String ?? "" }
    }

    private static func frontWindowID(pid: pid_t) -> CGWindowID? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.first { window in
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  (window[kCGWindowOwnerPID as String] as? Int32) == pid,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            return rect.width > 200 && rect.height > 150
        }?[kCGWindowNumber as String] as? CGWindowID
    }

    private static func captureWindows(pid: pid_t, skipOthers: Set<String>) async -> Capture? {
        // CGWindowList is front-to-back; SCShareableContent isn't ordered.
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let windows: [(id: CGWindowID, pid: pid_t, bounds: CGRect, name: String)] = info.compactMap { w in
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let owner = w[kCGWindowOwnerPID as String] as? Int32,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict),
                  b.width > 200, b.height > 150 else { return nil }
            return (id, owner, b, w[kCGWindowName as String] as? String ?? "")
        }
        guard let front = windows.first(where: { $0.pid == pid }),
              let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true),
              let frontShot = await shoot(front.id, in: content, fallbackTitle: front.name) else { return nil }

        var ids = [CGDirectDisplayID](repeating: 0, count: 8)
        var count: UInt32 = 0
        CGGetActiveDisplayList(8, &ids, &count)
        // 0xF0C5: the design gallery's virtual display (DesignGallery.swift).
        let displays = ids.prefix(Int(count)).filter { CGDisplayVendorNumber($0) != 0xF0C5 }.map { CGDisplayBounds($0) }
        let center = { (r: CGRect) in CGPoint(x: r.midX, y: r.midY) }
        var others: [(String, Shot, String)] = []
        for d in displays where !d.contains(center(front.bounds)) {
            guard let top = windows.first(where: { d.contains(center($0.bounds)) }),
                  let app = NSRunningApplication(processIdentifier: top.pid),
                  let bundle = app.bundleIdentifier,
                  !privateApps.contains(bundle), !ignoredApps.contains(bundle), !isOwnBundle(bundle) else { continue }
            let name = app.localizedName ?? bundle
            guard !skipOthers.contains("\(name): \(top.name)"),
                  let shot = await shoot(top.id, in: content, fallbackTitle: top.name) else { continue }
            others.append((name, shot, bundle))
        }
        return Capture(front: frontShot, others: others)
    }

    private static func shoot(_ id: CGWindowID, in content: SCShareableContent, fallbackTitle: String) async -> Shot? {
        guard let window = content.windows.first(where: { $0.windowID == id }) else { return nil }
        let config = SCStreamConfiguration()
        // Big external monitors: keep enough pixels for small text to OCR.
        let scale = min(2, 3600 / max(window.frame.width, window.frame.height))
        config.width = Int(window.frame.width * scale)
        config.height = Int(window.frame.height * scale)
        config.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: config
        ) else { return nil }
        return Shot(image: image, title: window.title ?? fallbackTitle, heightPoints: window.frame.height, windowID: id)
    }

    /// 96×96 grayscale thumbnail, enough to tell whether a window changed.
    nonisolated private static func fingerprint(_ image: CGImage) -> [UInt8] {
        let side = 96
        var px = [UInt8](repeating: 0, count: side * side)
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return px
    }

    /// A blinking caret or one typed character moves a cell or two; new
    /// text, scrolling or a page change moves many.
    nonisolated static func looksSame(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var changed = 0
        for i in a.indices where abs(Int(a[i]) - Int(b[i])) > 12 {
            changed += 1
            if changed > 2 { return false }
        }
        return true
    }

    nonisolated private static func recognizeText(_ image: CGImage, skipTop: CGFloat = 0) -> String {
        recognize(image, skipTop: skipTop).text
    }

    /// Chat apps title every window with the app's name; the conversation's
    /// own title sits in the top bar, so it's read from there instead.
    static let chatApps: Set<String> = ["com.openai.chat", "com.openai.codex", "com.anthropic.claudefordesktop"]

    /// Text plus the longest main-column line in the title bar (a chat's title).
    nonisolated private static func recognize(_ image: CGImage, skipTop: CGFloat = 0,
                                            includeSidebar: Bool = true) -> (text: String, fullText: String, header: String?) {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        // Main column first, then a left sidebar: sorted by height alone, chat
        // apps interleaved "Projects / Artifacts / Routines" into every paragraph.
        let boxes = (request.results ?? []).filter { $0.boundingBox.maxY <= 1 - skipTop }
        let isSidebar = { (o: VNRecognizedTextObservation) in o.boundingBox.maxX < 0.24 }
        let ordered = boxes.filter { !isSidebar($0) }.sorted { $0.boundingBox.minY > $1.boundingBox.minY }
            + (includeSidebar ? boxes.filter(isSidebar).sorted { $0.boundingBox.minY > $1.boundingBox.minY } : [])
        let lines = ordered.compactMap { $0.topCandidates(1).first?.string }
        // Title bar only (ChatGPT's sits at 0.97): content scrolls up to ~0.94.
        let header = boxes.filter { !isSidebar($0) && $0.boundingBox.minY > 0.955 }
            .compactMap { $0.topCandidates(1).first?.string }
            .map { $0.replacingOccurrences(of: #"\s+[VvY⌄]$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: CharacterSet(charactersIn: " v⌄›>•")) }
            // Text scrolled under the translucent bar reads as sentences; titles don't.
            .filter { (6...60).contains($0.count) && !$0.contains(". ") && !$0.hasSuffix(".") && !Self.isToolbarLine($0) }
            .max { $0.count < $1.count }
        let fullLines = (request.results ?? []).compactMap { observation -> ScreenTextLayout.Line? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox
            return .init(text: text, minX: box.minX, maxX: box.maxX, minY: box.minY, maxY: box.maxY)
        }
        let fullText = ScreenTextLayout.ordered(fullLines).joined(separator: "\n")
        return (String(lines.joined(separator: "\n").prefix(2500)), fullText, header)
    }

    /// 11/19: Claude's toolbar ("≔4 Share") was the chat's title for 26 min.
    nonisolated private static func isToolbarLine(_ line: String) -> Bool {
        line.range(of: #"(?i)\bshare$"#, options: .regularExpression) != nil
    }

    nonisolated private static func chromeFraction(_ shot: Shot, bundle: String?) -> CGFloat {
        guard let bundle, browsers.contains(bundle), shot.heightPoints > 300 else { return 0 }
        return browserChromePoints / shot.heightPoints
    }

    // MARK: - Classification

    /// "ChatGPT", "Claude", "": one window for every chat, so a learned label
    /// would stick to all of them.
    nonisolated static func isGeneric(title: String, app: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespaces).lowercased()
        return t.isEmpty || t == app.lowercased() || app.lowercased().hasPrefix(t)
            || ["new chat", "new conversation", "untitled", "untitled chat", "google gemini", "gemini", "chatgpt", "claude",
                "search", "library", "recents", "favorites"].contains(t)
    }

    nonisolated static func memoryKey(bundle: String, title: String) -> String {
        bundle + "|" + title.lowercased().trimmingCharacters(in: .whitespaces)
    }

    private static let memoryDefaultsKey = "screenMemory"
    private static let keptMemoryDefaultsKey = "screenMemoryKeptTitles"

    static var memory: [String: String] {
        UserDefaults.standard.dictionary(forKey: memoryDefaultsKey) as? [String: String] ?? [:]
    }

    struct SuspiciousLabel: Identifiable {
        let key: String
        let title: String
        let category: String
        let reason: String
        var id: String { key }
    }

    private static var keptTitles: [String: String] {
        UserDefaults.standard.dictionary(forKey: keptMemoryDefaultsKey) as? [String: String] ?? [:]
    }

    private static func titleInMemoryKey(_ key: String) -> String? {
        guard let bar = key.firstIndex(of: "|") else { return nil }
        return String(key[key.index(after: bar)...])
    }

    static func usableMemoryKey(_ key: String) -> Bool {
        guard let title = titleInMemoryKey(key) else { return false }
        if LearnedTitlePolicy.reason(title) == nil { return true }
        guard let category = memory[key] else { return false }
        return keptTitles[key] == category
    }

    static var suspiciousLabels: [SuspiciousLabel] {
        memory.compactMap { key, category in
            let title = titleInMemoryKey(key) ?? key
            guard let reason = titleInMemoryKey(key) == nil ? "Has no app/window separator" : LearnedTitlePolicy.reason(title),
                  keptTitles[key] != category else { return nil }
            return SuspiciousLabel(key: key, title: title, category: category, reason: reason)
        }.sorted { $0.key < $1.key }
    }

    static func reviewLearnedLabel(_ entry: SuspiciousLabel, keep: Bool) -> Bool {
        var labels = memory
        guard labels[entry.key] == entry.category else { return false }
        var kept = keptTitles
        if keep {
            kept[entry.key] = entry.category
        } else {
            labels.removeValue(forKey: entry.key)
            kept.removeValue(forKey: entry.key)
            UserDefaults.standard.set(labels, forKey: memoryDefaultsKey)
        }
        UserDefaults.standard.set(kept, forKey: keptMemoryDefaultsKey)
        shared.objectWillChange.send()
        return true
    }

    // MARK: - Few-shot examples

    private lazy var titleEmbedding = NLEmbedding.sentenceEmbedding(for: .english)
    private var titleVectors: [String: [Double]] = [:]

    /// Up to 4 windows you've labeled whose titles mean something close to
    /// this one ("Plan MATH 244 midterm prep" for "MATH 244 problem set 6").
    private func examples(like title: String, among categories: [String]) -> [(title: String, category: String)] {
        let subject = LearnedTitlePolicy.subject(title)
        guard let emb = titleEmbedding, subject.count >= 4, let q = emb.vector(for: subject) else { return [] }
        var scored: [(sim: Double, title: String, category: String)] = []
        for (key, label) in Self.memory where categories.contains(label) {
            guard let bar = key.firstIndex(of: "|") else { continue }
            let t = String(key[key.index(after: bar)...])
            guard t.count >= 4, t != title.lowercased(), LearnedTitlePolicy.reason(t) == nil else { continue }
            let ts = LearnedTitlePolicy.subject(t)
            guard ts.count >= 4, let v = titleVectors[ts] ?? emb.vector(for: ts) else { continue }
            titleVectors[ts] = v
            let sim = Self.cosine(q, v)
            scored.append((LearnedTitlePolicy.sharesWord(subject, ts) ? sim : min(sim, 0.79), t, label))
        }
        let top = scored.filter { $0.sim >= 0.55 }.sorted { $0.sim > $1.sim }.prefix(4)
        if let best = top.first, best.sim >= 0.8, top.dropFirst().allSatisfy({ $0.sim < 0.8 || $0.category == best.category }) {
            nearMatch = best
        }
        return top.map { ($0.title, $0.category) }
    }

    /// Set by `examples(like:)`: a window you labeled that's nearly the same
    /// title (0.8+), whose label is used without asking the model.
    private var nearMatch: (sim: Double, title: String, category: String)?

    private static func cosine(_ a: [Double], _ b: [Double]) -> Double {
        var dot = 0.0, na = 0.0, nb = 0.0
        for i in 0..<min(a.count, b.count) { dot += a[i] * b[i]; na += a[i] * a[i]; nb += b[i] * b[i] }
        return na > 0 && nb > 0 ? dot / (na.squareRoot() * nb.squareRoot()) : 0
    }

    /// "Not this" in the popover: the running block was named `from` but is
    /// `to`. The windows the screen read as `from` since `since` learn `to`,
    /// so the next readings don't switch it straight back.
    @discardableResult
    func correct(from: String, to: String, since: Date) -> Set<String> {
        let matching = samples.filter { $0.date >= since && $0.category == from && !Self.isOwnBundle($0.bundleID) && !Self.privateApps.contains($0.bundleID) }
        let keys = Set(matching.filter { !Self.isGeneric(title: $0.title, app: $0.app) }.map(\.memoryKey))
        Self.learn(keys, as: to)
        let now = Date()
        if !FocusCategories.isLife(to) {
            if let anchor = matching.last(where: { !Self.isGeneric(title: $0.title, app: $0.app) }) {
                WorkContextStore.shared.ingestUserCorrection(
                    app: anchor.app, title: anchor.title, category: to, course: anchor.course, at: now
                )
                sessionContinuity.observeConfirmed(
                    category: to, course: anchor.course, app: anchor.app, title: anchor.title, text: anchor.summary, at: now
                )
            }
        }
        SyncLog.event("notThis", ["from": from, "to": to, "windows": keys.count])
        return keys
    }

    func observeManualFocusIntent(category: String, app: String, title: String, course: String?, summary: String, at now: Date = Date()) {
        guard !FocusCategories.isLife(category) else { return }
        sessionContinuity.observeConfirmed(category: category, course: course, app: app, title: title, text: summary, at: now)
    }

    func relabelRecentSample(memoryKey: String, to category: String, since: Date) {
        for i in samples.indices where samples[i].date >= since && samples[i].memoryKey == memoryKey {
            samples[i].category = category
            samples[i].uncertain = false
            samples[i].learned = true
            samples[i].source = "you"
            samples[i].reason = "your manual switch"
        }
    }

    // MARK: Courses

    /// Your answer for a window's course ("" = not a class), by memory key.
    private static let courseMemoryKey = "screenCourseMemory"
    static var courseMemory: [String: String] {
        UserDefaults.standard.dictionary(forKey: courseMemoryKey) as? [String: String] ?? [:]
    }
    /// What each window got from direct evidence today, lent to its later readings.
    private var windowCourses: [String: (reading: ScreenCourse.Reading, at: Date)] = [:]
    /// The course a cloud reading named for a window, for 30 min.
    private var cloudCourses: [String: (course: String, at: Date)] = [:]
    private var courseContextCache: (made: Date, context: CoachCourse.Context)?

    private func courseContext(_ now: Date) -> CoachCourse.Context {
        if let c = courseContextCache, now.timeIntervalSince(c.made) < 600, Calendar.current.isDate(c.made, inSameDayAs: now) {
            return c.context
        }
        let calendar = ClassCalendar.shared
        let context = CoachCourse.Context(coursePrefixes: calendar.coursePrefixes, classes: calendar.classes(on: now).map {
            CoachCourse.ClassEvent(start: $0.start, end: $0.end, title: $0.title)
        })
        courseContextCache = (now, context)
        return context
    }

    private func courseReading(app: String, bundle: String, title: String, url: String?, category: String?, at now: Date) -> ScreenCourse.Reading? {
        let key = Self.memoryKey(bundle: bundle, title: title)
        // A chat titled with the app's name is every chat: no answer sticks to it.
        let generic = Self.isGeneric(title: title, app: app)
        let earlier = generic ? nil : windowCourses[key].flatMap { now.timeIntervalSince($0.at) < 4 * 3600 ? $0.reading : nil }
        let r = ScreenCourse.resolve(
            category: category, title: title, url: url, at: now,
            taught: generic ? nil : Self.courseMemory[key],
            cloud: cloudCourses[key].flatMap { now.timeIntervalSince($0.at) < 1800 ? $0.course : nil },
            earlier: earlier, context: courseContext(now))
        if let r, !generic { windowCourses[key] = (r.basis == .window ? earlier ?? r : r, now) }
        if windowCourses.count > 400 { windowCourses = windowCourses.filter { now.timeIntervalSince($0.value.at) < 4 * 3600 } }
        return r
    }

    /// A cloud reading named this window's course: its recent readings that
    /// had none (or only borrowed one) take it, and so do the next 30 min.
    func cloudCourse(_ course: String, for row: ScreenJournal.Row) {
        guard !ScreenClassificationPolicy.showsNoTask(app: row.app, title: row.title),
              !Self.isGeneric(title: row.title, app: row.app) else { return }
        let key = Self.memoryKey(bundle: row.bundle, title: row.title)
        guard Self.courseMemory[key] == nil else { return }
        let code = CoachCourse.codes(in: course, context: courseContext(row.at)).first ?? course
        cloudCourses[key] = (code, Date())
        cloudCourses = cloudCourses.filter { Date().timeIntervalSince($0.value.at) < 1800 }
        windowCourses[key] = (ScreenCourse.Reading(course: code, basis: .model), Date())
        let weak: Set<String?> = [nil, ScreenCourse.Basis.window.rawValue]
        func fits(_ category: String?) -> Bool { category.map(CoachCourse.studyCategories.contains) ?? true }
        for i in samples.indices where samples[i].memoryKey == key && samples[i].date >= row.at.addingTimeInterval(-1)
            && weak.contains(samples[i].courseBasis) && fits(samples[i].category) {
            samples[i].course = code
            samples[i].courseBasis = ScreenCourse.Basis.model.rawValue
        }
        for i in spans.indices.reversed() {
            if spans[i].end < row.at { break }
            guard Self.memoryKey(bundle: spans[i].bundleID, title: spans[i].title) == key,
                  weak.contains(spans[i].courseBasis), fits(spans[i].category) else { continue }
            spans[i].course = code
            spans[i].courseBasis = ScreenCourse.Basis.model.rawValue
        }
    }

    /// "Wrong?": the window in front is `category` and/or `course` ("" = not
    /// a class). It learns that. With `wholeBlock` (the window was read as the
    /// block's own category, so it's what named the block), so does every
    /// window read the same way since `since`; a side trip teaches only itself
    /// (11/14: correcting one Gemini chat read as Leisure also taught a YouTube
    /// video and Gemini's home page, the other Leisure readings that block). Live readings change at once;
    /// saved readings keep their category (so the accuracy numbers can tell
    /// the reading was wrong) but take the course. Returns the windows taught.
    @discardableResult
    func teach(bundle: String, app: String, title: String, readAs: (category: String?, course: String?), wholeBlock: Bool,
               since: Date, category: String?, course: String?) -> Set<String> {
        let front = Self.memoryKey(bundle: bundle, title: title)
        var all: Set<String> = [front]
        for s in samples where wholeBlock && s.date >= since && !Self.isOwnBundle(s.bundleID) && !Self.privateApps.contains(s.bundleID)
            && s.category == readAs.category && s.course == readAs.course {
            all.insert(s.memoryKey)
        }
        let teachable = Set(samples.filter { all.contains($0.memoryKey) && !Self.isGeneric(title: $0.title, app: $0.app) }.map(\.memoryKey))
            .union(Self.isGeneric(title: title, app: app) ? [] : [front])
        if let course, !teachable.isEmpty {
            var m = Self.courseMemory
            for k in teachable { m[k] = course }
            if m.count > 800 {
                let others = m.filter { !teachable.contains($0.key) }.sorted { $0.key < $1.key }.prefix(max(0, 800 - teachable.count))
                m = m.filter { teachable.contains($0.key) }.merging(others.map { ($0.key, $0.value) }) { a, _ in a }
            }
            UserDefaults.standard.set(m, forKey: Self.courseMemoryKey)
            for k in teachable { windowCourses[k] = nil }
        }
        if let category {
            Self.learn(teachable, as: category)
            if !FocusCategories.isLife(category) {
                WorkContextStore.shared.ingestUserCorrection(
                    app: app, title: title, category: category,
                    course: course.flatMap { $0 == ScreenCourse.notAClass ? nil : $0 },
                    at: Date()
                )
            }
        }
        let courseValue = course.flatMap { $0 == ScreenCourse.notAClass ? nil : $0 }
        let basis = ScreenCourse.Basis.you.rawValue
        for i in samples.indices where samples[i].date >= since && all.contains(samples[i].memoryKey) {
            if let category {
                samples[i].category = category
                samples[i].uncertain = false
                samples[i].source = "you"
                samples[i].reason = "your answer just now"
            }
            if course != nil {
                samples[i].course = courseValue
                samples[i].courseBasis = courseValue == nil ? nil : basis
            }
        }
        if course != nil {
            for i in spans.indices.reversed() {
                if spans[i].end < since { break }
                guard all.contains(Self.memoryKey(bundle: spans[i].bundleID, title: spans[i].title)),
                      spans[i].category.map(CoachCourse.studyCategories.contains) ?? true else { continue }
                spans[i].course = courseValue
                spans[i].courseBasis = courseValue == nil ? nil : basis
            }
        }
        save()
        objectWillChange.send()
        SyncLog.event("readingCorrected", ["category": category ?? "", "course": course ?? "-", "windows": all.count])
        return all
    }

    /// `Focus/screen-corrections.jsonl`, one line per "Wrong?" answer (90 days).
    nonisolated static let correctionsURL: URL = PromptLog.url.deletingLastPathComponent().appendingPathComponent("screen-corrections.jsonl")

    static func logCorrection(_ c: ReadingAccuracy.Correction) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard var data = try? enc.encode(c) else { return }
        data.append(0x0A)
        if let h = try? FileHandle(forWritingTo: correctionsURL) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: correctionsURL)
        }
        shared.localClassifierCache = nil
    }

    nonisolated static func corrections(from: Date, to: Date) -> [ReadingAccuracy.Correction] {
        guard let raw = try? String(contentsOf: correctionsURL, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return raw.split(separator: "\n").compactMap { try? dec.decode(ReadingAccuracy.Correction.self, from: Data($0.utf8)) }
            .filter { $0.at >= from && $0.at < to }
    }

    /// The user's answer for these windows beats the model next time.
    static func learn(_ keys: Set<String>, as category: String) {
        let accepted = keys.filter { titleInMemoryKey($0).map { LearnedTitlePolicy.reason($0) == nil } ?? false }
        guard !accepted.isEmpty else { return }
        var m = memory
        for k in accepted { m[k] = category }
        if m.count > 800 {
            let protected = m.filter { titleInMemoryKey($0.key).map { LearnedTitlePolicy.reason($0) != nil } ?? true }
            let ordinary = m.filter { protected[$0.key] == nil }.sorted {
                if accepted.contains($0.key) != accepted.contains($1.key) { return accepted.contains($0.key) }
                return $0.key < $1.key
            }
            let retained = ordinary.prefix(max(0, 800 - protected.count)).map { ($0.key, $0.value) }
            m = protected.merging(Dictionary(uniqueKeysWithValues: retained)) { a, _ in a }
        }
        UserDefaults.standard.set(m, forKey: memoryDefaultsKey)
        shared.localClassifierCache = nil
        shared.objectWillChange.send()
    }

    private var localClassifierCache: (builtAt: Date, classifier: LocalScreenClassifier)?

    private func trainedLocalClassifier() -> LocalScreenClassifier {
        let now = Date()
        if let cached = localClassifierCache, now.timeIntervalSince(cached.builtAt) < 300 {
            return cached.classifier
        }
        var examples: [LocalScreenClassifier.Example] = []
        // 1. User's learned window memory (high trust)
        for (key, cat) in Self.memory where Self.usableMemoryKey(key) {
            let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            examples.append(.init(app: "", bundle: parts[0], title: parts[1], category: cat, weight: 2.2, at: now))
        }
        // 2. Explicit "Wrong?" corrections (highest trust)
        let since = now.addingTimeInterval(-90 * 86400)
        for c in Self.corrections(from: since, to: now) {
            guard let cat = c.toCategory, !cat.isEmpty else { continue }
            if !c.title.isEmpty {
                examples.append(.init(app: c.app, bundle: c.bundle, title: c.title, category: cat, weight: 2.8, at: c.at))
            }
            for w in c.windows {
                let parts = w.split(separator: "|", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                examples.append(.init(app: "", bundle: parts[0], title: parts[1], category: cat, weight: 2.4, at: c.at))
            }
        }
        // 3. Verified user checks on recent activity blocks
        for chk in checks where chk.disposition == nil && chk.end >= since {
            let cat = chk.right ? (chk.said ?? "") : (chk.actual ?? "")
            guard !cat.isEmpty else { continue }
            for sp in spans where sp.end > chk.start && sp.start < chk.end && !Self.isGeneric(title: sp.title, app: sp.app) {
                examples.append(.init(app: sp.app, bundle: sp.bundleID, title: sp.title, category: cat, weight: 2.0, at: chk.at))
            }
        }
        // 4. Weak-supervision teacher-student distillation from repeated cloud consensus (weight 0.65 << user 2.2-2.8)
        let distURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/screen-cloud-disagreements.jsonl")
        if let raw = try? String(contentsOf: distURL, encoding: .utf8) {
            let lines = raw.split(separator: "\n").suffix(400).map(String.init)
            let cloudSince = now.addingTimeInterval(-30 * 86400)
            examples.append(contentsOf: LocalScreenClassifier.distilledExamples(
                fromDisagreementLines: lines, since: cloudSince, now: now, minConsensus: 2, teacherWeight: 0.65
            ))
        }
        let clf = LocalScreenClassifier(examples: examples)
        localClassifierCache = (now, clf)
        return clf
    }

    /// Grok's reading of a window (`CoachEpisodeStore` ~20 s after capture, or
    /// `disambiguateWithVision` live) fills blank/uncertain samples and upgrades
    /// unverified local 3B `model`/`held`/`thread` guesses so categories & auto-switch
    /// work reliably during bootstrap and unfamiliar tasks. Never overrides user
    /// answers (`you`) or deterministic rules.
    private var cloudLabels: [String: (category: String, at: Date)] = [:]
    private var visionCheckedAt: [String: Date] = [:]

    private static func isSoftModelSource(_ source: String?) -> Bool {
        source == nil || source == "model" || source == "held" || source == "thread"
    }

    private var isBootstrapSensingPeriod: Bool {
        if Self.memory.count < 40 { return true }
        let profileStore = WorkspaceProfileStore.shared
        return !profileStore.isLegacyPersonalInstall
            && Date().timeIntervalSince(profileStore.profile.updatedAt) < 7 * 86400
    }

    private func shouldRunLiveGrokVision(windowKey: String, category: String?, source: String?, app: String, title: String,
                                         privacy: ScreenJournal.Privacy, text: String, activelyEngaged: Bool, now: Date) -> Bool {
        guard Coach.client != nil, activelyEngaged,
              (privacy == .notBrowser || privacy == .regular),
              !ScreenClassificationPolicy.showsNoTask(app: app, title: title),
              !CoachEpisode.containsSecret(text),
              !visionDisambiguating else { return false }
        let bootstrap = isBootstrapSensingPeriod
        let minGap: TimeInterval = bootstrap ? 45 : 90
        guard now.timeIntervalSince(lastVisionDisambiguationAt) >= minGap else { return false }
        if category == nil || labelUncertain { return true }
        guard Self.isSoftModelSource(source) else { return false }
        if let checked = visionCheckedAt[windowKey] {
            return bootstrap && now.timeIntervalSince(checked) >= 1200
        }
        return true
    }

    private func applyCloudCorrection(category: String, course: String? = nil, reason: String,
                                      bundle: String, title: String, since: Date,
                                      disagreementRow: ScreenJournal.Row? = nil) {
        var changed = false
        for i in samples.indices where samples[i].bundleID == bundle && samples[i].title == title
            && samples[i].date >= since {
            let old = samples[i].category
            if old == nil || samples[i].uncertain || Self.isSoftModelSource(samples[i].source) {
                if let row = disagreementRow, let old, old != category, samples[i].date.timeIntervalSince(since) < 2 {
                    Self.logDisagreement(row: row, local: old, cloud: category)
                }
                if old != category || samples[i].uncertain {
                    samples[i].category = category
                    samples[i].uncertain = false
                    samples[i].reason = reason
                    changed = true
                }
                if samples[i].source != "cloud" {
                    samples[i].source = "cloud"
                    changed = true
                }
            } else if let row = disagreementRow, let old, old != category, samples[i].date.timeIntervalSince(since) < 2 {
                Self.logDisagreement(row: row, local: old, cloud: category)
            }
            if let course, samples[i].course == nil {
                samples[i].course = course
                samples[i].courseBasis = ScreenCourse.Basis.model.rawValue
            }
        }
        for i in spans.indices.reversed() {
            guard spans[i].end > since else { break }
            if spans[i].bundleID == bundle, spans[i].title == title,
               spans[i].category == nil || spans[i].uncertain == true || Self.isSoftModelSource(spans[i].source) {
                if spans[i].category != category || spans[i].uncertain == true || spans[i].source != "cloud" {
                    spans[i].category = category
                    spans[i].uncertain = false
                    spans[i].source = "cloud"
                    changed = true
                }
                if let course, spans[i].course == nil {
                    spans[i].course = course
                    spans[i].courseBasis = ScreenCourse.Basis.model.rawValue
                }
            }
        }
        if changed, let snap = lastSnapshot, snap.date >= since,
           (snap.title == title || snap.title.hasPrefix("\(title) · ")) {
            lastSnapshot = Snapshot(
                date: snap.date, app: snap.app, bundle: snap.bundle, title: snap.title,
                text: snap.text, others: snap.others, category: category, summary: snap.summary,
                source: "cloud reading", active: snap.active, seconds: snap.seconds,
                reason: reason, uncertain: false
            )
        }
        if changed, let last = samples.last { onSample?(last) }
    }

    func cloudLabel(_ category: String, for row: ScreenJournal.Row) {
        // 11/10: an alumni transfer panel on Zoom became 88 min of Recruiting from Grok
        // after the on-device rules had rightly left the call blank.
        guard !ScreenClassificationPolicy.showsNoTask(app: row.app, title: row.title),
              !ScreenClassificationPolicy.isEmptyAssistantScreen(app: row.app, title: row.title, text: row.text ?? ""),
              ScreenClassificationPolicy.cloudLabelFits(category: category, app: row.app, title: row.title, text: row.text ?? "") else { return }
        let key = "\(row.bundle)|\(row.title)"
        cloudLabels[key] = (category, Date())
        cloudLabels = cloudLabels.filter { Date().timeIntervalSince($0.value.at) < 1800 }
        applyCloudCorrection(
            category: category,
            reason: "Grok's reading of this window",
            bundle: row.bundle,
            title: row.title,
            since: row.at.addingTimeInterval(-1),
            disagreementRow: row
        )
    }

    /// Relabels saved screen spans overlapping `[start, end)` and clears mismatched study notes,
    /// used when repairing misclassified intervals via Focus's own stores.
    func relabelSpansAndNotes(start: Date, end: Date, category: String?, course: String?, clearBadNoteTitles: [String] = []) {
        guard end > start else { return }
        var dirty = false
        for i in spans.indices where spans[i].end > start && spans[i].start < end {
            guard !Self.isOwnBundle(spans[i].bundleID), !Self.privateApps.contains(spans[i].bundleID) else { continue }
            if let category {
                spans[i].category = category
                spans[i].uncertain = false
                spans[i].source = "you"
                spans[i].reason = "Corrected from screen evidence"
                dirty = true
            }
            if let course, !course.isEmpty, category.map(CoachCourse.studyCategories.contains) ?? true {
                spans[i].course = course
                spans[i].courseBasis = ScreenCourse.Basis.you.rawValue
                dirty = true
            }
        }
        if !clearBadNoteTitles.isEmpty {
            let needles = clearBadNoteTitles.map { $0.lowercased() }
            for (k, n) in activityNotes {
                if needles.contains(where: { n.title.lowercased().contains($0) }) {
                    activityNotes[k] = nil
                    dirty = true
                }
            }
        }
        if dirty {
            save(sync: true)
            objectWillChange.send()
        }
    }

    private static func logDisagreement(row: ScreenJournal.Row, local: String, cloud: String) {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/screen-cloud-disagreements.jsonl")
        let line: [String: Any] = ["at": ISO8601DateFormatter().string(from: row.at), "app": row.app, "title": row.title,
                                   "url": row.url ?? "", "local": local, "cloud": cloud, "tracked": row.trackedCategory ?? ""]
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd(); try? h.write(contentsOf: data + Data("\n".utf8)); try? h.close()
        } else { try? (data + Data("\n".utf8)).write(to: url) }
    }

    private func classify(app: String, bundle: String, title: String, text: String, url: String? = nil) async -> (String?, String) {
        continuityCourseHint = nil
        let result = await classifyOnDevice(app: app, bundle: bundle, title: title, text: text, url: url)
        let candidates = candidateCategories()
        let now = Date()
        let onDevicePolicySource: ScreenClassificationPolicy.Source =
            (labelSource.hasPrefix("your earlier answer")
             || labelSource == "your rule" || labelSource == "remote rule"
             || labelSource == "your Focus project rule"
             || labelSource == "personal media app" || labelSource == "news site"
             || labelSource == "social feed" || labelSource == "email rule"
             || ["LeetCode practice site", "coding practice site", "journal app", "visible ML study rule"].contains(labelSource)
             || labelSource.hasPrefix("learned classifier"))
            ? .learned
            : (labelSource.hasPrefix("kept") ? .held : .model)

        // 1. Persisted Working Context Graph: fills uncertain/blank windows AND rescues lazy 3B model
        // `Admin`/`Leisure` false positives (e.g. a Linux processes YouTube video or `README.md — 08_PSet_Shell`
        // in VS Code matching a planned/active CPSC 3231 PSet 8 thread).
        if let ctxMatch = WorkContextStore.shared.match(
            app: app, title: title, url: url, text: text,
            proposedCategory: result.0, proposedUncertain: labelUncertain,
            proposedSource: onDevicePolicySource, allowedCategories: candidates, at: now
        ) {
            continuityCourseHint = ctxMatch.course
            labelSource = "working context (\(ctxMatch.threadTitle))"
            labelReason = ctxMatch.reason
            labelUncertain = false
            return (ctxMatch.category, result.1)
        }

        // 2. Recent Grok cloud reading (fills blank/uncertain OR overrides unverified local model/held guesses).
        let cloudCanUpgrade = result.0 == nil || labelUncertain || onDevicePolicySource != .learned
        if cloudCanUpgrade, !ScreenClassificationPolicy.showsNoTask(app: app, title: title),
           !ScreenClassificationPolicy.isEmptyAssistantScreen(app: app, title: title, text: text),
           let cloud = cloudLabels["\(bundle)|\(title)"],
           now.timeIntervalSince(cloud.at) < 1800, candidates.contains(cloud.category),
           ScreenClassificationPolicy.cloudLabelFits(category: cloud.category, app: app, title: title, text: text) {
            labelSource = "cloud reading of this window"
            labelReason = "Grok's reading of this window"
            labelUncertain = false
            return (cloud.category, result.1)
        }

        // 3. Short-term 15-minute SessionContinuity fallback for uncertain helper windows.
        if result.0 == nil || labelUncertain,
           let inherited = sessionContinuity.infer(app: app, title: title, text: text, runningCategory: runningCategory(), at: now),
           candidates.contains(inherited.category) {
            continuityCourseHint = inherited.course
            labelSource = "active work thread (\(inherited.reason))"
            labelReason = inherited.reason
            labelUncertain = false
            return (inherited.category, result.1)
        }
        return result
    }

    /// Fast `grok-4.3` visual tie-breaker when on-device OCR/model + 15m work thread
    /// still cannot confidently identify a real active window. Rate-limited to at most
    /// once per 90s and governed by `Coach.budget`.
    private func disambiguateWithVision(image: CGImage, app: String, bundle: String, title: String,
                                        url: String?, ocr: String, at now: Date, running: String?) async {
        guard let client = Coach.client else { return }
        visionDisambiguating = true
        lastVisionDisambiguationAt = Date()
        defer { visionDisambiguating = false }

        let jpeg: Data? = await Task.detached(priority: .utility) {
            Self.downscaledJPEG(image, maxDimension: 1024, quality: 0.72)
        }.value
        guard let jpeg else { return }

        let candidates = candidateCategories()
        let prompt = SessionContinuity.visionPrompt(
            app: app, title: title, url: url, categories: candidates,
            running: running, thread: sessionContinuity.activeThread, ocrExcerpt: ocr,
            workContext: WorkContextStore.shared.promptSummary()
        )
        let estimate = XAIClient.estimateUSD(model: XAIClient.Model.fast, text: prompt, images: 1, maxOutputTokens: 320)
        let reply: XAIClient.Reply
        do {
            reply = try await Coach.budget.run(estimateUSD: estimate, model: XAIClient.Model.fast, purpose: "live-vision") {
                try await client.complete(
                    model: XAIClient.Model.fast,
                    system: SessionContinuity.visionDisambiguationSystem,
                    text: prompt,
                    images: [jpeg],
                    schema: SessionContinuity.visionSchema,
                    maxOutputTokens: 320,
                    timeout: 25
                )
            }
        } catch { return }

        let key = "\(bundle)|\(title)"
        guard let judgment = SessionContinuity.parseVisionJudgment(reply.json) else { return }
        visionCheckedAt[key] = Date()
        if visionCheckedAt.count > 400 {
            visionCheckedAt = visionCheckedAt.filter { Date().timeIntervalSince($0.value) < 1800 }
        }
        guard judgment.confidence != "low",
              let cat = judgment.category, candidates.contains(cat),
              ScreenClassificationPolicy.cloudLabelFits(category: cat, app: app, title: title, text: ocr) else { return }

        cloudLabels[key] = (cat, Date())
        cloudLabels = cloudLabels.filter { Date().timeIntervalSince($0.value.at) < 1800 }

        var resolvedCourse: String?
        if let rawCourse = judgment.course?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines), !rawCourse.isEmpty {
            resolvedCourse = CoachCourse.codes(in: rawCourse, context: courseContext(now)).first ?? rawCourse
            if let resolvedCourse, !Self.isGeneric(title: title, app: app) {
                let memKey = Self.memoryKey(bundle: bundle, title: title)
                cloudCourses[memKey] = (resolvedCourse, Date())
            }
        }

        let summaryReason = judgment.what.isEmpty ? "Grok vision check" : judgment.what
        sessionContinuity.observeConfirmed(category: cat, course: resolvedCourse, app: app, title: title, text: judgment.what + " " + ocr, at: Date())
        applyCloudCorrection(
            category: cat,
            course: resolvedCourse,
            reason: summaryReason,
            bundle: bundle,
            title: title,
            since: now.addingTimeInterval(-1)
        )
    }

    nonisolated private static func downscaledJPEG(_ image: CGImage, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard w > 0, h > 0 else { return nil }
        let scale = min(1.0, maxDimension / max(w, h))
        let tw = max(1, Int((w * scale).rounded()))
        let th = max(1, Int((h * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: tw, height: th))
        guard let scaled = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: scaled)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: quality])
    }

    private func classifyOnDevice(app: String, bundle: String, title: String, text: String, url: String? = nil) async -> (String?, String) {
        let generation = sampleGeneration
        let fallbackSummary = title.isEmpty ? app : "\(app): \(title)"
        let candidates = candidateCategories()
        let generic = Self.isGeneric(title: title, app: app)
        labelReason = ""
        labelUncertain = false
        if let ruleMatch = TrackingRulesRegistry.match(app: app, bundle: bundle, title: title, url: url) {
            let isUser = ruleMatch.rule.source == .user
            labelSource = isUser ? "your rule" : "remote rule"
            labelReason = "\(isUser ? "Your rule" : "Focus update rule"): \(ruleMatch.rule.pattern) → \(ruleMatch.rule.action.shortLabel)"
            switch ruleMatch.rule.action {
            case .focus:
                if let cat = ruleMatch.resolvedCategory, candidates.contains(cat) {
                    return (cat, fallbackSummary)
                }
            case .distraction:
                if candidates.contains("Leisure") {
                    return ("Leisure", fallbackSummary)
                }
            case .ignore:
                labelUncertain = true
                return (nil, fallbackSummary)
            }
        }
        if WorkspaceTaxonomy.enableFocusProjectAdminRule, candidates.contains("Admin"),
           ScreenClassificationPolicy.isFocusProjectWork(title: title, text: text) {
            labelSource = "your Focus project rule"
            labelReason = "Your rule: work on the Focus project is Admin"
            return ("Admin", fallbackSummary)
        }
        if candidates.contains("Leisure"),
           ScreenClassificationPolicy.isNewspaper(title: title, url: url)
            || ScreenClassificationPolicy.isNewsVideo(title: title, text: text) {
            labelSource = "news site"
            labelReason = "News site, article, or broadcast"
            return ("Leisure", fallbackSummary)
        }
        if candidates.contains("Leisure"),
           ScreenClassificationPolicy.isSocialFeed(title: title)
            || Tier0ScreenClassifier.isDistractionURL(url)
            || ScreenClassificationPolicy.isYouTubeHome(title: title) {
            labelSource = "social feed"
            labelReason = "Social feed or browsing site"
            return ("Leisure", fallbackSummary)
        }
        if candidates.contains("Admin"),
           ScreenClassificationPolicy.isMailThread(app: app, title: title, url: url),
           !(candidates.contains("Recruiting") && ScreenClassificationPolicy.showsInterviewInvite(title: title, text: text)) {
            labelSource = "email rule"
            labelReason = "Email"
            return ("Admin", fallbackSummary)
        }
        if candidates.contains(FocusCategories.leetCode), ScreenClassificationPolicy.isLeetCodePractice(title: title, url: url) {
            labelSource = "LeetCode practice site"
            labelReason = "LeetCode or NeetCode interview practice"
            return (FocusCategories.leetCode, fallbackSummary)
        }
        if candidates.contains("SWE"), ScreenClassificationPolicy.isCodingPractice(title: title, url: url) {
            labelSource = "coding practice site"
            labelReason = "A coding practice site"
            return ("SWE", fallbackSummary)
        }
        if candidates.contains("Journaling"), ScreenClassificationPolicy.isJournalApp(app: app, bundle: bundle) {
            labelSource = "journal app"
            labelReason = "A journal app"
            return ("Journaling", fallbackSummary)
        }
        if candidates.contains("Leisure"), ScreenClassificationPolicy.isPersonalMediaApp(app: app, bundle: bundle) {
            labelSource = "personal media app"
            labelReason = "Personal media or entertainment app"
            return ("Leisure", fallbackSummary)
        }
        if candidates.contains("AI"), !ScreenClassificationPolicy.isSocialFeed(title: title),
           ScreenClassificationPolicy.supportsMLStudy(title: title,
               text: ScreenClassificationPolicy.isGenericAssistantWindow(app: app, title: title) ? "" : text) {
            labelSource = "visible ML study rule"
            labelReason = "Visible ML/deep-learning study or research material"
            return ("AI", fallbackSummary)
        }
        if !generic, Self.usableMemoryKey(Self.memoryKey(bundle: bundle, title: title)),
           let known = Self.memory[Self.memoryKey(bundle: bundle, title: title)], candidates.contains(known) {
            let decision = ScreenClassificationPolicy.evaluate(category: known, app: app, title: title, text: text, source: .learned)
            if decision.category == known {
                labelSource = "your earlier answer for this window"
                labelReason = decision.reason.isEmpty ? "You labeled this conversation or window \(known)" : decision.reason
                return (known, cache[cacheKey(bundle, title, text)]?.summary ?? fallbackSummary)
            }
        }
        let key = cacheKey(bundle, title, text)
        // Same window, text changing (maps, feeds, typing): ask the model at most
        // once a minute. A new title or tab still asks at once.
        let windowKey = "\(runningCategory() ?? "")|\(bundle)|\(title)"
        if !generic, let recent = recentWindowLabel[windowKey], Date().timeIntervalSince(recent.at) < 60 {
            let decision = ScreenClassificationPolicy.evaluate(category: recent.label.category, app: app, title: title, text: text)
            if !decision.uncertain, decision.category == recent.label.category {
                labelSource = "model (same window, under a minute ago)"
                labelReason = recent.label.reason
                return (recent.label.category, recent.label.summary)
            }
        }
        if let hit = cache[key], !hit.uncertain {
            let decision = ScreenClassificationPolicy.evaluate(category: hit.category, app: app, title: title, text: text)
            if !decision.uncertain, decision.category == hit.category {
                labelSource = "model (same page as before)"
                labelReason = hit.reason
                return (hit.category, hit.summary)
            }
        }
        if !generic, let pred = trainedLocalClassifier().predict(app: app, bundle: bundle, title: title, text: text,
                                                                 allowedCategories: Set(candidates)) {
            labelSource = "learned classifier (similar to \"\(pred.topMatchTitle)\", \(Int(pred.confidence * 100))%)"
            labelReason = "Matched \(pred.votes) verified window\(pred.votes == 1 ? "" : "s") for \(pred.category)"
            return (pred.category, cache[key]?.summary ?? fallbackSummary)
        }
        guard #available(macOS 26.0, *), Self.modelAvailable, !text.isEmpty || !title.isEmpty else {
            if let tier0 = Tier0ScreenClassifier.classify(app: app, title: title, url: url, text: text, availableCategories: candidates) {
                labelSource = "workflow rule"
                labelReason = tier0.reason
                labelUncertain = false
                return (tier0.category, fallbackSummary)
            }
            labelSource = "nothing to go on"
            labelReason = "No available local model or matching app rule for this task"
            labelUncertain = true
            return (nil, fallbackSummary)
        }
        labelSource = "on-device model"
        let window = Self.memoryKey(bundle: bundle, title: title)
        nearMatch = nil
        let shots = generic || LearnedTitlePolicy.reason(title) != nil ? [] : examples(like: title, among: candidates)
        if let near = nearMatch {
            let decision = ScreenClassificationPolicy.evaluate(category: near.category, app: app, title: title, text: text, source: .learned)
            if !decision.uncertain {
                labelSource = "your earlier answer for a similar window (\"\(near.title)\", \(Int(near.sim * 100))% alike)"
                labelReason = decision.reason.isEmpty ? "Similar to your \(near.category) label for \(near.title)" : decision.reason
                return (near.category, cache[key]?.summary ?? fallbackSummary)
            }
        }
        if !shots.isEmpty { labelSource = "on-device model, with \(shots.count) of your labels as examples" }
        guard let classification = await ScreenLabeler.classifyDetailed(app: app, title: title, text: text, categories: candidates,
                                                        current: runningCategory(), examples: shots,
                                                        taskContext: taskContext.promptContext(), url: url,
                                                        workContext: WorkContextStore.shared.promptSummary()) else {
            // The model threw (often its rate limit for background apps): keep
            // this window's last label instead of leaving a hole in the log.
            let held = generic ? samples.last { $0.bundleID == bundle }?.category : windowLabel[window]?.category
            labelSource = "kept \(held ?? "nothing"): the model failed (\(ScreenLabeler.lastError ?? "unknown"))"
            let decision = ScreenClassificationPolicy.evaluate(category: held, app: app, title: title, text: text, source: .held)
            labelReason = "Local model unavailable; previous label is unverified for this screen"
            labelUncertain = true
            return (decision.category, fallbackSummary)
        }
        guard generation == sampleGeneration else {
            labelReason = "This observation expired while the local model was working"
            labelUncertain = true
            return (nil, fallbackSummary)
        }
        var result = (classification.category, classification.summary)
        labelReason = classification.reason
        labelUncertain = classification.uncertain
        if let c = result.0, !generic, !labelUncertain {
            if let held = windowLabel[window], held.category != c, candidates.contains(held.category),
               !ScreenClassificationPolicy.evaluate(category: held.category, app: app, title: title, text: text, source: .held).uncertain {
                if held.against + 1 >= (settings?.screenEverySwitch == true ? 2 : 3) {
                    windowLabel[window] = (c, 0)
                } else {
                    windowLabel[window] = (held.category, held.against + 1)
                    labelSource = "kept \(held.category): model said \(c), \(held.against + 1) of \(settings?.screenEverySwitch == true ? 2 : 3) disagreements to switch"
                    result.0 = held.category
                    labelReason = "Waiting for consistent evidence of \(c). \(classification.reason)"
                    labelUncertain = true
                }
            } else {
                windowLabel[window] = (c, 0)
            }
            if windowLabel.count > 300 { windowLabel.removeAll() }
        }
        if cache.count > 400 { cache.removeAll() }
        if !labelUncertain {
            cache[key] = CachedLabel(category: result.0, summary: result.1, reason: labelReason, uncertain: false)
            if !generic {
                if recentWindowLabel.count > 200 { recentWindowLabel.removeAll() }
                recentWindowLabel[windowKey] = (CachedLabel(category: result.0, summary: result.1, reason: labelReason, uncertain: false), Date())
            }
        }
        return result
    }

    private func cacheKey(_ bundle: String, _ title: String, _ text: String) -> String {
        "\(runningCategory() ?? "")|\(bundle)|\(title)|\(text.prefix(300).hashValue)"
    }

    /// Categories you could plausibly be doing on a screen.
    private func candidateCategories() -> [String] {
        return (settings?.tags ?? []).filter { !FocusCategories.notFromScreen.contains($0) }
    }
}

struct ScreenActivity: Identifiable {
    var start: Date
    var end: Date
    var category: String?
    var spans: [ScreenSpan]
    /// nil = this Mac; "iPhone" / "iPad" otherwise.
    var device: String? = nil
    /// Notes written on the device (screen broadcast).
    var deviceNotes: ScreenWatcher.ActivityNotes? = nil
    var id: String { "\(device ?? "mac")-\(start.timeIntervalSince1970)" }
    var minutes: Double { end.timeIntervalSince(start) / 60 }

    /// Most frequent first; ties keep first-seen order so redraws don't reshuffle.
    private func ranked(_ values: [String]) -> [String] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for v in values where !v.isEmpty {
            if counts[v] == nil { order.append(v) }
            counts[v, default: 0] += 1
        }
        return order.enumerated().sorted {
            counts[$0.element]! != counts[$1.element]! ? counts[$0.element]! > counts[$1.element]! : $0.offset < $1.offset
        }.map(\.element)
    }
    var distinctSummaries: [String] { Array(ranked(spans.map(\.summary)).prefix(10)) }
    var distinctTitles: [String] { Array(ranked(spans.map { $0.title.isEmpty ? $0.app : "\($0.app): \($0.title)" }).prefix(6)) }
    var apps: [String] { ranked(spans.map(\.app)) }
    var topTitle: String {
        let t = distinctTitles.first ?? "Unknown"
        guard let s = spans.first(where: { ($0.title.isEmpty ? $0.app : "\($0.app): \($0.title)") == t }),
              ScreenWatcher.isGeneric(title: s.title, app: s.app) else { return t }
        return distinctSummaries.first { !$0.hasPrefix("\(s.app):") && $0 != s.app } ?? t
    }
}

struct ScreenSample {
    let date: Date
    let app: String
    let bundleID: String
    let title: String
    let summary: String
    var category: String?
    /// Keyboard/mouse used in the last 90s: only these count as evidence for
    /// a suggestion (a PDF left open while you walk away isn't "doing Math").
    var active = true
    /// Label came from your own earlier answer, not the model.
    var learned = false
    var source: String? = nil
    var reason: String? = nil
    var uncertain = false
    var course: String? = nil
    var courseBasis: String? = nil
    var memoryKey: String { ScreenWatcher.memoryKey(bundle: bundleID, title: title) }
}

// MARK: - Suggestions

/// Suggests switching when the screen has shown another category for a few
/// minutes, backdated to when it started. Never switches on its own.
@MainActor
final class ScreenCoach {
    nonisolated(unsafe) static var shared: ScreenCoach?

    private let watcher = ScreenWatcher.shared
    private let timer: TimerManager
    private let settings: AppSettings
    private let days: DayStore
    private let panel = AwayPanel()
    private var snoozed: [String: Date] = [:]

    private var observers: [NSObjectProtocol] = []

    static let acceptedKey = "screenSuggest.accepted"
    static let declinedKey = "screenSuggest.declined"

    var sessions: [WorkSession] { timer.sessionStore?.sessions ?? [] }
    var appSettings: AppSettings { settings }
    /// The focus category running unpaused, nil for life time, breaks, Class or nothing.
    var focusBlock: String? {
        guard timer.isActive, timer.isRunning, !timer.isOnBreak, !timer.currentLabel.isEmpty,
              timer.currentLabel != "Class", !FocusCategories.isLife(timer.currentLabel) else { return nil }
        return timer.currentLabel
    }

    // MARK: - Back to it

    /// When Messages, a feed or anything else the screen calls life time has
    /// been in front 10 s and ended a stretch of 3+ min of study, one corner
    /// card offers to go back (user, 11/10: "I want to stop going to Messages
    /// etc. while focused"). Nothing switches: the timer keeps running the
    /// study; the card goes away by itself when you're back. At most every
    /// 10 min; Not now quiets it for 30. Answers in `Focus/insights/nudges.jsonl`.
    private var distractionCardShowing = false
    private var lastDistractionCard = Date.distantPast
    private var distractionQuietUntil = Date.distantPast

    func distractionNudge(
        name: String,
        minutes: Double,
        best: Double,
        todayDistractorMinutes: Double = 0,
        driftStart: Date = Date(),
        driftSeconds: TimeInterval = 10,
        frontApp: String = "",
        frontBundle: String = "",
        frontTitle: String = "",
        frontURL: String? = nil,
        returnTo: NSRunningApplication?
    ) {
        let cooldown = TrackingRulesRegistry.current.driftConfig.nudgeCooldownSeconds
        guard settings.distractionNudge, let block = focusBlock, !panel.isBusy, !(AwayCoach.shared?.isBusy ?? false),
              Date() > distractionQuietUntil,
              Date().timeIntervalSince(lastDistractionCard) > cooldown, ClassCalendar.shared.currentClass() == nil else { return }
        lastDistractionCard = Date()
        let m = Int(minutes.rounded())
        let input = DriftNudgePolicy.Input(
            blockCategory: block,
            distractorName: name,
            app: frontApp,
            bundle: frontBundle,
            title: frontTitle,
            url: frontURL,
            streakMinutes: minutes,
            bestStreakMinutes: best,
            todayDistractorMinutes: todayDistractorMinutes,
            driftSeconds: driftSeconds
        )
        let copy = DriftNudgePolicy.buildCard(input)
        let card = AwayPromptModel(
            icon: copy.icon,
            title: copy.title,
            subtitle: copy.subtitle,
            question: copy.detail,
            keep: "Snooze 30m",
            options: [block],
            tags: settings.tags
        )
        card.hideMoreButton = true
        func log(_ answer: String) {
            Self.logNudge([
                "kind": "distraction",
                "driftKind": copy.kind.rawValue,
                "by": name,
                "block": block,
                "streakMinutes": m,
                "todayDistractorMinutes": Int(todayDistractorMinutes.rounded()),
                "answer": answer,
            ])
        }
        log("shown")
        var actions: [AwayPromptModel.CustomAction] = [
            AwayPromptModel.CustomAction(title: copy.backTitle, color: categoryColor(block), primary: false) { [weak self] in
                log("back")
                returnTo?.activate()
                self?.distractionCardShowing = false
                self?.panel.dismiss()
            },
            AwayPromptModel.CustomAction(title: copy.breakTitle, color: Color(red: 0.27, green: 0.62, blue: 0.83), primary: false) { [weak self] in
                guard let self else { return }
                log("switch-break")
                self.timer.startManualBreak(minutes: Double(self.settings.shortBreakMinutes), at: driftStart)
                self.distractionCardShowing = false
                self.panel.dismiss()
            },
        ]
        if let allowTitle = copy.allowFocusTitle,
           let suggested = TrackingRuleSet.suggestRule(
                app: frontApp,
                bundle: frontBundle,
                title: frontTitle,
                url: frontURL,
                action: .focus(category: block)
           ) {
            actions.append(
                AwayPromptModel.CustomAction(title: allowTitle, color: Color.good, primary: false) { [weak self] in
                    guard let self else { return }
                    log("allow-focus-rule")
                    TrackingRulesStore.shared.addUserRule(suggested)
                    if !frontBundle.isEmpty && !ScreenWatcher.isGeneric(title: frontTitle, app: frontApp) {
                        let key = ScreenWatcher.memoryKey(bundle: frontBundle, title: frontTitle)
                        ScreenWatcher.learn([key], as: block)
                        self.watcher.relabelRecentSample(memoryKey: key, to: block, since: driftStart.addingTimeInterval(-60))
                    }
                    FocusStreakStore.shared.healDistraction()
                    self.distractionCardShowing = false
                    self.panel.dismiss()
                    AutopilotToast.shared.showNotice(
                        title: "Saved Focus rule",
                        detail: "\(suggested.pattern) now counts as \(block).",
                        accent: Color.good
                    )
                }
            )
        }
        card.customActions = actions
        card.onKeep = { [weak self] in
            log("not now")
            self?.distractionQuietUntil = Date().addingTimeInterval(30 * 60)
            self?.distractionCardShowing = false
            self?.panel.dismiss()
        }
        AutopilotToast.playChime()
        panel.show(card)
        distractionCardShowing = true
        let close = card.onClose
        card.onClose = { [weak self] in
            log("closed")
            self?.distractionCardShowing = false
            close?()
        }
    }

    /// You came back on your own: the card has nothing left to ask.
    func distractionEnded() {
        guard distractionCardShowing else { return }
        distractionCardShowing = false
        Self.logNudge(["kind": "distraction", "answer": "came back"])
        panel.dismiss()
    }

    private static func logNudge(_ fields: [String: Any]) {
        var line = fields
        line["at"] = ISO8601DateFormatter().string(from: Date())
        let url = InsightsStore.directory.appendingPathComponent("nudges.jsonl")
        try? FileManager.default.createDirectory(at: InsightsStore.directory, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd(); try? h.write(contentsOf: data + Data("\n".utf8)); try? h.close()
        } else { try? (data + Data("\n".utf8)).write(to: url) }
    }

    /// What the timer is counting right now, from when.
    var runningBlock: (start: Date, label: String)? {
        guard timer.isActive, let start = timer.sessionStartTime else { return nil }
        return (start, timer.isOnBreak ? "Break" : timer.currentLabel)
    }

    init(timer: TimerManager, settings: AppSettings, days: DayStore) {
        self.timer = timer
        self.settings = settings
        self.days = days
        watcher.onSample = { [weak self] _ in self?.consider() }
        watcher.runningCategory = { [weak timer] in
            guard let timer, timer.isActive, !timer.isOnBreak, !timer.currentLabel.isEmpty else { return nil }
            return timer.currentLabel
        }
        timer.onManualClassStart = { [weak self] blockStart in
            Task { @MainActor in self?.recordManualClassStart(blockStart: blockStart) }
        }
        PresenceMonitor.shared.addAwayListener { [weak self] _ in
            Task { @MainActor in self?.checkClassExpiry(isAway: true) }
        }
        PresenceMonitor.shared.addReturnListener { [weak self] _ in
            Task { @MainActor in self?.checkClassExpiry(isAway: false) }
        }
        watcher.start(settings: settings)
        ClassCalendar.shared.start()
        startClassExpiryChecks()
        let reset: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                self?.watcher.resetEvidence()
                self?.panel.dismiss()
                self?.checkClassExpiry(isAway: true)
            }
        }
        let wake: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor in
                self?.checkClassExpiry(isAway: true)
            }
        }
        let ws = NSWorkspace.shared.notificationCenter
        observers = [
            ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main, using: reset),
            ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main, using: reset),
            ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main, using: wake),
            DistributedNotificationCenter.default().addObserver(
                forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main, using: reset),
        ]
    }

    /// AwayCoach checks this from main-thread timers that aren't actor-annotated.
    nonisolated var isBusy: Bool { MainActor.assumeIsolated { panel.isBusy } }

    private struct Run {
        let category: String
        let start: Date
        let keys: Set<String>
        let summary: String
        /// Every snapshot's label came from your own answers.
        let trusted: Bool
        let projectAdmin: Bool
        let inChat: Bool
        /// Every window of the run showed a coding-interview problem.
        let codingProblem: Bool
    }

    /// The model labeled the window, or you did earlier: your own label needs
    /// less proof, so a window you've answered for before is suggested in 45s.
    private static let learnedRunSeconds: TimeInterval = 45

    /// Focus work on screen while Break runs means the break is over (user,
    /// 11/14: "when i get back from a break … and i start doing focus stuff it
    /// should auto turn off the break"). It switches after 45 s, not 2 min.
    /// Life categories (Messages, Admin, a feed) don't end a break this way.
    private static func endsBreak(running: String?, category: String) -> Bool {
        running == "Break" && !FocusCategories.isLife(category) && category != "Class"
    }
    private static let afterStopQuiet: TimeInterval = 20 * 60
    private static let afterWakeStopQuiet: TimeInterval = 25 * 60
    /// Undoing a start from nothing says "don't track this right now" (11/20: after
    /// stopping LeetCode, Math, Recruiting, Math and AI were each started and undone
    /// within the hour). Each undo in the last 3 h quiets starts from nothing 30 min, up to 1 h.
    private var idleStartUndos: [Date] = []
    private func idleStartQuietUntil(_ now: Date) -> Date? {
        idleStartUndos.removeAll { now.timeIntervalSince($0) > 3 * 3600 }
        guard let last = idleStartUndos.last else { return nil }
        let until = last.addingTimeInterval(min(Double(idleStartUndos.count) * 30 * 60, 60 * 60))
        return until > now ? until : nil
    }
    /// The last switch made without asking: a switch straight back to what it
    /// left is two windows of one task disagreeing, not a change of task.
    private var lastAuto: (from: String, to: String, at: Date)?
    /// The last explicit manual category pick/rename, so autopilot never fights the
    /// user's anchor window and smoothly resumes once they move to different windows.
    private var manualNudge: ScreenAutoSwitchPolicy.ManualNudgeState?
    private static let flipBackQuiet: TimeInterval = 15 * 60
    private static let autoLeaveFocusSeconds: TimeInterval = ScreenAutoSwitchPolicy.autoLeaveFocusSeconds

    /// Coordinates an explicit manual pick/rename (popover, sidebar, QuickSwitch)
    /// with autopilot, window memory, and the persistent Working Context Graph.
    @MainActor
    func recordManualNudge(from: String?, to: String, isRename: Bool, since: Date, via: String) {
        let now = Date()
        snoozed[to] = nil
        stopAsking = stopAsking.filter { !$0.hasSuffix("|\(to)") }

        let recentWindowFloor = now.addingTimeInterval(-60)
        let recentNonFocus = watcher.samples.filter {
            $0.date >= recentWindowFloor && !ScreenWatcher.isOwnBundle($0.bundleID)
                && !ScreenWatcher.privateApps.contains($0.bundleID) && $0.summary != "Private"
        }
        var anchorKeys = Set(recentNonFocus.filter { !ScreenWatcher.isGeneric(title: $0.title, app: $0.app) }.map(\.memoryKey))
        if let reading = FocusStreakStore.shared.reading, !reading.bundle.isEmpty,
           !ScreenWatcher.isOwnBundle(reading.bundle), reading.category != WindowTimeline.privateCategory,
           !ScreenWatcher.isGeneric(title: reading.title, app: reading.app) {
            anchorKeys.insert(ScreenWatcher.memoryKey(bundle: reading.bundle, title: reading.title))
        }
        manualNudge = ScreenAutoSwitchPolicy.ManualNudgeState(category: to, at: now, anchorKeys: anchorKeys)

        if !isRename, !FocusCategories.isLife(to) {
            if let recent = recentNonFocus.last {
                let generic = ScreenWatcher.isGeneric(title: recent.title, app: recent.app)
                if ScreenAutoSwitchPolicy.shouldTeachManualSwitch(
                    pickedCategory: to,
                    lastApp: recent.app,
                    lastTitle: recent.title,
                    lastCategory: recent.category,
                    lastUncertain: recent.uncertain,
                    lastSource: recent.source,
                    isGenericTitle: generic
                ) {
                    ScreenWatcher.learn([recent.memoryKey], as: to)
                    watcher.relabelRecentSample(memoryKey: recent.memoryKey, to: to, since: recentWindowFloor)
                    WorkContextStore.shared.ingestUserCorrection(
                        app: recent.app, title: recent.title, category: to, course: recent.course, at: now
                    )
                    FocusStreakStore.shared.corrected(category: to, course: recent.course)
                    watcher.observeManualFocusIntent(
                        category: to, app: recent.app, title: recent.title,
                        course: recent.course, summary: recent.summary, at: now
                    )
                } else {
                    watcher.observeManualFocusIntent(
                        category: to, app: "", title: to, course: nil, summary: "Manually switched to \(to)", at: now
                    )
                }
            }
        }
        SyncLog.event("manualNudge", ["from": from ?? "idle", "to": to, "rename": isRename, "anchors": anchorKeys.count, "via": via])
    }

    /// Trailing stretch where ≥ 80% of labeled active samples say the same category.
    /// Isolated uncertain/blank frames (e.g. brief new-tab or fullscreen glitches) are
    /// skipped up to `maxConsecutiveUncertainSkips` without resetting a real run;
    /// two confident different-category samples in a row or a 90s hole end it.
    private func trailingRun(notBefore floor: Date?, running: String?) -> Run? {
        let samples = watcher.samples.filter { (!ScreenWatcher.isOwnBundle($0.bundleID) || $0.source == "in-app") && $0.summary != "Private" }
        guard let last = samples.last, last.active, !last.uncertain, let c = last.category else { return nil }
        var start = last.date, hits = 0, total = 0, missStreak = 0, uncertainSkips = 0
        var keyCounts: [String: Int] = [:]
        var allLearned = true
        var allHardRule = true
        var allHighConfidence = true
        var allProjectAdmin = WorkspaceTaxonomy.enableFocusProjectAdminRule && c == "Admin"
        var allChat = true
        var allProblem = true
        var newer = last.date
        for s in samples.reversed() {
            // 90s gap tolerance (was 60s): OCR reuse holds steady windows up to 60s,
            // and brief glances at Private apps (Messages) shouldn't reset a genuine run.
            if newer.timeIntervalSince(s.date) > 90 { break }
            if let floor, s.date < floor { break }
            newer = s.date
            guard s.active else { continue }
            if s.category == nil || s.uncertain {
                uncertainSkips += 1
                if uncertainSkips > ScreenAutoSwitchPolicy.maxConsecutiveUncertainSkips { break }
                continue
            }
            uncertainSkips = 0
            total += 1
            if s.category == c {
                hits += 1; missStreak = 0; start = s.date
                if !ScreenWatcher.isGeneric(title: s.title, app: s.app) && s.source != "in-app" { keyCounts[s.memoryKey, default: 0] += 1 }
                let isHardRule = s.source == "hard-rule" || s.source == "user-rule" || s.source == "remote-rule"
                let isHighConf = s.learned || s.source == "in-app" || isHardRule
                    || s.source == "rule" || s.source == "context" || s.source == "cloud" || s.source == "you"
                allHardRule = allHardRule && isHardRule
                allLearned = allLearned && (s.learned || s.source == "in-app" || isHardRule)
                allHighConfidence = allHighConfidence && isHighConf
                allProjectAdmin = allProjectAdmin && s.source == "rule"
                allChat = allChat && ScreenWatcher.chatApps.contains(s.bundleID)
                allProblem = allProblem && watcher.codingProblemWindows[s.memoryKey].map { s.date.timeIntervalSince($0) < 30 * 60 } == true
            } else {
                missStreak += 1
                if missStreak >= 2 { total -= 2; break }
            }
        }
        let req = ScreenAutoSwitchPolicy.runRequirement(
            running: running,
            candidate: c,
            allProjectAdmin: allProjectAdmin,
            allHardRule: allHardRule,
            allLearned: allLearned,
            allHighConfidence: allHighConfidence,
            screenEverySwitch: settings.screenEverySwitch,
            screenAutoAll: settings.screenAutoAll,
            suggestMinutes: settings.screenSuggestMinutes
        )
        guard hits >= req.minHits, Double(hits) / Double(max(total, 1)) >= 0.8,
              last.date.timeIntervalSince(start) >= req.seconds else { return nil }
        // Your answer teaches the windows the run was made of, not one stray
        // snapshot of another window the model happened to call the same
        // (10/13: accepting Math taught this Claude chat "Math").
        let keys = Set(keyCounts.filter { $0.value >= 2 && Double($0.value) >= Double(hits) * 0.25 }.keys)
        return Run(category: c, start: start, keys: keys, summary: last.summary,
                   trusted: allLearned, projectAdmin: allProjectAdmin, inChat: allChat,
                   codingProblem: allProblem)
    }

    /// Plain-language reason no card fired, from the recent snapshots.
    private func evidenceStatus(running: String?) -> String {
        let floor = timer.isActive ? timer.sessionStartTime : nil
        let recent = watcher.samples.filter { s in
            Date().timeIntervalSince(s.date) < 600 && s.date >= (floor ?? .distantPast)
                && (!ScreenWatcher.isOwnBundle(s.bundleID) || s.source == "in-app") && s.summary != "Private"
        }
        guard let last = recent.last else { return "No snapshots since you picked \(running ?? "this")" }
        guard !last.uncertain else { return last.reason ?? "Not enough evidence to suggest a switch" }
        guard last.active else { return "You've been idle, so snapshots don't count" }
        guard let c = last.category else { return "Last snapshot had no label" }
        if c == running { return "Screen agrees with \(c)" }
        var start = last.date
        var skips = 0
        for s in recent.reversed() where s.active {
            if s.category == nil || s.uncertain {
                skips += 1
                if skips > ScreenAutoSwitchPolicy.maxConsecutiveUncertainSkips { break }
                continue
            }
            skips = 0
            if s.category == c { start = s.date } else { break }
        }
        let have = Int(last.date.timeIntervalSince(start))
        let isHighConf = last.learned || last.source == "in-app" || last.source == "hard-rule"
            || last.source == "rule" || last.source == "context" || last.source == "cloud" || last.source == "you"
        let req = ScreenAutoSwitchPolicy.runRequirement(
            running: running,
            candidate: c,
            allProjectAdmin: c == "Admin" && last.source == "rule",
            allHardRule: last.source == "hard-rule",
            allLearned: last.learned || last.source == "in-app" || last.source == "hard-rule",
            allHighConfidence: isHighConf,
            screenEverySwitch: settings.screenEverySwitch,
            screenAutoAll: settings.screenAutoAll,
            suggestMinutes: settings.screenSuggestMinutes
        )
        return "Screen says \(c) for \(have)s; a switch needs \(Int(req.seconds))s of mostly \(c)"
    }

    private func consider() {
        let say = { [watcher] (s: String) in watcher.coachStatus = s }
        guard settings.screenSuggest else { return say("Suggestions are off") }
        // Switching without asking includes opening the day once activity shows.
        // Focus work starts the day at any hour; Admin/Leisure start the day during daytime hours (5 AM+) when no morning gate is on.
        if !days.isDayStarted, settings.screenAutoAlways, !days.isDayEnded,
           let run = trailingRun(notBefore: nil, running: nil) {
            let hour = Calendar.current.component(.hour, from: Date())
            let allowLifeAutoStart = !settings.commitmentEnabled && hour >= 5
            if !FocusCategories.isLife(run.category) || allowLifeAutoStart {
                days.startDay()
                SyncLog.event("autoStartDay", ["category": run.category])
            }
        }
        guard days.isDayStarted else { return say("Day not started") }
        // A passive "Back to X?" distraction nudge must NOT block autonomous task switching
        // (11/24: the distraction card froze ScreenCoach.consider() until "Not now" was clicked).
        guard (!panel.isBusy || distractionCardShowing), !(AwayCoach.shared?.isBusy ?? false) else {
            return say("A card is already showing")
        }
        if handleClassAutopilot(isAway: false) {
            return
        }
        let running: String? = timer.isActive ? (timer.isOnBreak ? "Break" : timer.currentLabel) : nil
        guard let run = trailingRun(notBefore: timer.isActive ? timer.sessionStartTime : nil, running: running) else {
            return say(evidenceStatus(running: running))
        }
        if timer.isActive && !timer.isRunning { return say("Timer paused") }
        guard running != run.category else { return say("Screen agrees with \(run.category)") }
        // Stopping X says you're done with X for now, whatever the screen
        // still shows (10/18–11/1: "Looks like X" within 15 min of stopping X
        // was declined or ignored 6 of 7 times).
        if running == nil, !timer.lastStopWasAutoAway, run.category == timer.currentLabel, let stopped = timer.stoppedAt,
           Date().timeIntervalSince(stopped) < Self.afterStopQuiet {
            return say("You stopped \(run.category) at \(stopped.formatted(date: .omitted, time: .shortened)), so no card to restart it")
        }
        // 10/25–11/8: "Looks like Leisure" with nothing running was declined or ignored 9 of 9 times.
        if running == nil, run.category == "Leisure", !settings.screenAutoAll {
            return say("Nothing running: Leisure doesn't get a card")
        }
        // Stopping what the night carried on, soon after waking, says the day hasn't
        // started (11/21, 11/22: the next start from nothing, 6–11 min later, was undone
        // both times; the same category 30–40 min later was kept).
        if running == nil, let stopped = timer.stoppedAt, let night = AwayCoach.nightLoggedAt,
           stopped >= night, stopped.timeIntervalSince(night) < 15 * 60,
           Date().timeIntervalSince(stopped) < Self.afterWakeStopQuiet {
            return say("You stopped the timer after waking, so no start from nothing until \(stopped.addingTimeInterval(Self.afterWakeStopQuiet).formatted(date: .omitted, time: .shortened))")
        }
        if running == nil, let until = idleStartQuietUntil(Date()) {
            return say("You undid a start from nothing, so none until \(until.formatted(date: .omitted, time: .shortened))")
        }
        if let until = snoozed[run.category], until > Date() {
            return say("\(run.category) snoozed until \(until.formatted(date: .omitted, time: .shortened)) (you said Still)")
        }
        let declineKey = declineKey(run.category, running: running)
        if stopAsking.contains(declineKey) {
            return say("Not asking about \(run.category) again during this \(running ?? "stretch"): you said no")
        }
        if run.projectAdmin {
            say("Switched to Admin: your Focus project rule")
            return autoSwitch(from: running, to: run)
        }
        if case .hold(let reason) = ScreenAutoSwitchPolicy.manualNudgeDecision(
            nudge: manualNudge,
            running: running,
            candidate: run.category,
            runKeys: run.keys,
            isProjectAdmin: run.projectAdmin,
            now: Date()
        ) {
            return say(reason)
        }
        // Browsing in bed with Sleep running isn't a switch (10/14: four
        // Reading/Admin cards after midnight, none taken). Work still asks.
        if let running, ScreenWatcher.offScreenCategories.contains(running), FocusCategories.isLife(run.category) {
            return say("During \(running), only focus work gets a card")
        }
        // 10/23: a ChatGPT chat on C++ syntax ("Find a faster approach") was SWE mid-LeetCode.
        if running == FocusCategories.leetCode, run.category == "SWE", run.inChat {
            return say("Coding help in a chat is part of LeetCode practice")
        }
        // 11/19 prep sprint: mock interview problems in VS Code (mock4.py, heaters.py, dij.py) and the
        // interview-prep chat flipped LeetCode → SWE four times (one undone), splitting one practice day.
        if running == FocusCategories.leetCode, run.category == "SWE", run.codingProblem {
            return say("An interview problem in an editor or chat is LeetCode practice")
        }
        if Self.endsBreak(running: running, category: run.category), settings.screenAutoSwitch {
            say("Back from your break: switched to \(run.category)")
            return autoSwitch(from: "Break", to: run)
        }
        if let running, let start = timer.sessionStartTime, !FocusCategories.isLife(running), running != "Break",
           !FocusCategories.isLife(run.category) {
            // Homework in a subject is that subject (11/10: Math → HW on the Pluck notebook, undone).
            if run.category == "HW" {
                return say("Homework while \(running) runs counts as \(running)")
            }
            // 11/10 10:25 PM: SWE picked on the Pluck notebook, switched back to Math 75 s later
            // from its old label, undone. The window in front when you picked is yours.
            if lastAuto?.to != running || lastAuto.map({ abs($0.at.timeIntervalSince(start)) > 120 }) ?? true {
                let picked = Set(watcher.samples.filter { $0.date >= start.addingTimeInterval(-30) && $0.date <= start.addingTimeInterval(10) }
                    .map(\.memoryKey))
                if !run.keys.isEmpty, run.keys.isSubset(of: picked) {
                    return say("You picked \(running) with this window in front")
                }
            }
            // 11/10 11:24–11:33: SWE → Math → SWE → Math between the Pluck notebook and its chat.
            if let last = lastAuto, last.to == running, last.from == run.category,
               Date().timeIntervalSince(last.at) < Self.flipBackQuiet {
                return say("Just switched from \(run.category) to \(running): not flipping back")
            }
        }
        // Focus → focus on windows you've labeled yourself: just switch, with
        // Undo. Anything involving a life category stays a question.
        if settings.screenAutoSwitch, run.trusted, let from = running, from != "Break",
           !FocusCategories.isLife(from), !FocusCategories.isLife(run.category) {
            say("Switched to \(run.category): windows you've labeled \(run.category) before")
            return autoSwitch(from: from, to: run)
        }
        if settings.screenAutoAll {
            say("Switched to \(run.category): \(settings.screenAutoAlways ? "switching without asking" : "switching without asking until 4 AM")")
            return autoSwitch(from: running, to: run)
        }
        guard !panel.isBusy else { return say("A card is already showing") }
        say("Showing a card: \(run.category) since \(run.start.formatted(date: .omitted, time: .shortened))")

        let minutes = Date().timeIntervalSince(run.start) / 60
        let m = AwayPromptModel(
            icon: "eye",
            title: "Looks like \(run.category)",
            subtitle: "since \(run.start.formatted(date: .omitted, time: .shortened)) · \(Int(minutes))m on screen",
            question: run.summary,
            keep: running.map { "Still \($0)" },
            options: [run.category], tags: settings.tags
        )
        let logID = PromptLog.screenPrompt(model: m, running: running, suggested: run.category, since: run.start,
                                           samples: watcher.samples, pages: watcher.pages(since: run.start))
        m.onPick = { [weak self] label in
            guard let self else { return }
            PromptLog.answer(logID, "switched to \(label ?? "Break")")
            if let label {
                self.timer.switchTo(label, at: run.start)
                // Picking HW on a "Looks like Leisure" card over a YouTube clip
                // means "I'm starting HW", not "that clip was HW" (10/14).
                if !FocusCategories.isLife(label), label == run.category || !FocusCategories.isLife(run.category) {
                    ScreenWatcher.learn(run.keys, as: label)
                }
            } else {
                self.timer.startManualBreak(minutes: 0, at: run.start)
            }
            Self.bump(Self.acceptedKey)
            self.panel.dismiss()
        }
        m.onKeep = { [weak self] in
            guard let self else { return }
            PromptLog.answer(logID, "kept \(running ?? "nothing")")
            // Only focus-vs-focus answers say what a window is (Compiler
            // Explorer is SWE, not Math). "Still SWE" over Shortcuts or YouTube
            // means a side trip, which the distraction log counts instead.
            // Except chat windows: "Still Math" while asking Claude about
            // something else is a side trip, and taught that chat "Math" (10/13).
            if let running, running != "Break", !FocusCategories.isLife(running), !FocusCategories.isLife(run.category) {
                let keys = run.keys.filter { k in !ScreenWatcher.chatApps.contains { k.hasPrefix($0 + "|") } }
                ScreenWatcher.learn(keys, as: running)
            }
            self.decline(run.category, key: declineKey, lifeToLife: FocusCategories.isLife(running) && FocusCategories.isLife(run.category))
        }
        panel.show(m)
        let close = m.onClose
        m.onClose = { [weak self] in
            PromptLog.answer(logID, "closed")
            self?.decline(run.category, key: declineKey, lifeToLife: FocusCategories.isLife(running) && FocusCategories.isLife(run.category))
            close?()
        }
    }

    // MARK: - Calendar class expiry

    private var classExpiryTimer: Timer?

    private func startClassExpiryChecks() {
        guard classExpiryTimer == nil else { return }
        classExpiryTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkClassExpiry(isAway: PresenceMonitor.shared.isAway || PresenceMonitor.idleSeconds >= 300)
            }
        }
    }

    /// `from` nil: nothing was running, so Undo stops it again.
    private func autoSwitch(from: String?, to run: Run) {
        if distractionCardShowing {
            distractionCardShowing = false
            panel.dismiss()
        }
        timer.switchTo(run.category, at: run.start)
        manualNudge = nil
        lastAuto = from.map { ($0, run.category, run.start) }
        let why = from == "Break" && Self.endsBreak(running: from, category: run.category) ? "back from your break"
            : run.projectAdmin ? "your Focus project rule"
            : run.trusted ? "windows you've labeled \(run.category)" : "what's on screen"
        let clock = run.start.formatted(date: .omitted, time: .shortened)
        let headline: String = {
            if from == "Break" { return "Back from break · \(run.category)" }
            if let from { return "\(from) → \(run.category)" }
            return "Started tracking \(run.category)"
        }()
        let seen = run.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        let toastDetail = seen.isEmpty ? "Since \(clock) · \(why)" : "Since \(clock) · \(seen)"
        let logModel = AwayPromptModel(
            icon: "arrow.triangle.swap",
            title: "Switched to \(run.category)",
            subtitle: "since \(clock) · \(why)",
            question: run.summary,
            keep: from.map { "Undo, still \($0)" } ?? "Undo",
            options: [], tags: settings.tags
        )
        let logID = PromptLog.screenPrompt(model: logModel, running: from, suggested: run.category, since: run.start,
                                           samples: watcher.samples, pages: watcher.pages(since: run.start),
                                           reason: "auto-switch")
        Self.bump(Self.acceptedKey)
        var answered = false
        AutopilotToast.shared.show(
            from: from, to: run.category,
            title: headline,
            reason: why,
            detail: toastDetail,
            categories: settings.tags,
            chime: true,
            onCorrect: { [weak self] picked in
                guard let self else { return }
                answered = true
                PromptLog.answer(logID, "corrected to \(picked)")
                self.timer.relabelRunning(picked)
                if let r = FocusStreakStore.shared.reading, !r.bundle.isEmpty {
                    let windows = ScreenWatcher.shared.teach(
                        bundle: r.bundle, app: r.app, title: r.title,
                        readAs: (run.category, r.course), wholeBlock: true, since: run.start,
                        category: picked, course: nil
                    )
                    ScreenWatcher.learn(run.keys, as: picked)
                    FocusStreakStore.shared.corrected(category: picked, course: nil)
                    ScreenWatcher.logCorrection(.init(
                        at: Date(), app: r.app, bundle: r.bundle, title: r.title,
                        windows: windows.union(run.keys).sorted(), since: run.start,
                        wasCategory: run.category, wasCourse: r.course, wasSource: "autopilot",
                        toCategory: picked, toCourse: nil, block: run.category, renamedTo: picked,
                        via: "autopilot toast"
                    ))
                } else {
                    ScreenWatcher.learn(run.keys, as: picked)
                }
                Self.bump(Self.declinedKey)
                self.snoozed[run.category] = Date().addingTimeInterval(20 * 60)
            }
        ) { [weak self] in
            guard let self else { return }
            answered = true
            PromptLog.answer(logID, "undid, kept \(from ?? "nothing")")
            switch from {
            case nil:
                self.timer.stop(at: run.start)
                self.idleStartUndos.append(Date())
            case "Break": self.timer.startManualBreak(minutes: 0, at: run.start)
            case let label?: self.timer.relabelRunning(label)
            }
            // Only focus-vs-focus says what a window is (as "Still X" on a card).
            if let from, from != "Break", !FocusCategories.isLife(from), !FocusCategories.isLife(run.category) {
                ScreenWatcher.learn(run.keys, as: from)
            }
            Self.bump(Self.declinedKey)
            self.snoozed[run.category] = Date().addingTimeInterval(20 * 60)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) {
            guard !answered else { return }
            PromptLog.answer(logID, "kept the switch")
        }
    }

    /// Persisted: a relaunch mid-class asked about the same lecture twice (10/13).
    private var classPrompted = loadClassKeys("screenClassPrompted") {
        didSet { Self.saveClassKeys(classPrompted, "screenClassPrompted") }
    }
    private var classDeclined = loadClassKeys("screenClassDeclined") {
        didSet { Self.saveClassKeys(classDeclined, "screenClassDeclined") }
    }
    private var classExitAsked = loadClassKeys("screenClassExitAsked") {
        didSet { Self.saveClassKeys(classExitAsked, "screenClassExitAsked") }
    }
    /// Explicit user Class overrides (manual Class start outside calendar, Undo on auto-exit/override,
    /// or clicking "Still in Class"). Persisted 24h so relaunches keep user intent.
    private var manualClassOverrides = loadClassKeys("screenClassManualOverrides") {
        didSet { Self.saveClassKeys(manualClassOverrides, "screenClassManualOverrides") }
    }

    func recordManualClassStart(blockStart: Date) {
        let now = Date()
        let windows = ClassCalendar.shared.todayWindows(at: now)
        if let current = ClassAutopilotPolicy.currentClass(at: now, in: windows) {
            manualClassOverrides.insert(ClassAutopilotPolicy.lectureOverrideKey(current.key))
            classDeclined.remove(current.key)
        } else {
            manualClassOverrides.insert(ClassAutopilotPolicy.blockOverrideKey(blockStart))
        }
    }

    /// Periodic / wake / away guard so an ended calendar Class block never bleeds
    /// across idle, sleep, or the gap into a later lecture.
    func checkClassExpiry(isAway: Bool) {
        guard settings.screenSuggest,
              timer.isActive, !timer.isOnBreak, timer.currentLabel == "Class" else { return }
        _ = handleClassAutopilot(isAway: isAway)
    }

    private func screenEvidence(from run: Run) -> ClassAutopilotPolicy.ScreenEvidence {
        ClassAutopilotPolicy.ScreenEvidence(
            category: run.category,
            start: run.start,
            summary: run.summary,
            keys: run.keys,
            trusted: run.trusted,
            projectAdmin: run.projectAdmin
        )
    }

    private func dominantPostClassEvidence(from classEnd: Date, to now: Date) -> ClassAutopilotPolicy.ScreenEvidence? {
        let samples = watcher.samples.filter {
            $0.date >= classEnd && $0.date <= now && $0.active && !$0.uncertain && $0.category != nil
                && (!ScreenWatcher.isOwnBundle($0.bundleID) || $0.source == "in-app")
                && $0.summary != "Private"
        }
        guard !samples.isEmpty else { return nil }
        var secondsByCategory: [String: TimeInterval] = [:]
        var firstAtByCategory: [String: Date] = [:]
        var lastSummaryByCategory: [String: String] = [:]
        var keysByCategory: [String: Set<String>] = [:]
        var allRuleByCategory: [String: Bool] = [:]
        var total: TimeInterval = 0
        for i in samples.indices {
            let s = samples[i]
            guard let cat = s.category else { continue }
            let nextDate = i + 1 < samples.count ? samples[i + 1].date : now
            let dur = max(5, min(30, nextDate.timeIntervalSince(s.date)))
            secondsByCategory[cat, default: 0] += dur
            if firstAtByCategory[cat] == nil { firstAtByCategory[cat] = s.date }
            lastSummaryByCategory[cat] = s.summary
            if !ScreenWatcher.isGeneric(title: s.title, app: s.app) && s.source != "in-app" {
                keysByCategory[cat, default: []].insert(s.memoryKey)
            }
            allRuleByCategory[cat] = (allRuleByCategory[cat] ?? (WorkspaceTaxonomy.enableFocusProjectAdminRule && cat == "Admin")) && (s.source == "rule")
            total += dur
        }
        guard total >= 60,
              let best = secondsByCategory.max(by: { $0.value < $1.value }),
              best.value >= 60,
              best.value / total >= 0.6 else { return nil }
        return ClassAutopilotPolicy.ScreenEvidence(
            category: best.key,
            start: firstAtByCategory[best.key] ?? classEnd,
            summary: lastSummaryByCategory[best.key] ?? "",
            keys: keysByCategory[best.key] ?? [],
            trusted: false,
            projectAdmin: allRuleByCategory[best.key] ?? false
        )
    }

    private func nonLectureContradiction(notBefore floor: Date) -> ClassAutopilotPolicy.ScreenEvidence? {
        let samples = watcher.samples.filter {
            (!ScreenWatcher.isOwnBundle($0.bundleID) || $0.source == "in-app") && $0.summary != "Private"
        }
        guard let last = samples.last, last.active, !last.uncertain, let c = last.category else { return nil }
        let isProjectAdmin = WorkspaceTaxonomy.enableFocusProjectAdminRule && c == "Admin" && last.source == "rule"
        guard isProjectAdmin || ClassAutopilotPolicy.nonLectureCategories.contains(c) else { return nil }
        var start = last.date, hits = 0, total = 0, missStreak = 0
        var keyCounts: [String: Int] = [:]
        var allLearned = true
        var allProjectAdmin = isProjectAdmin
        var newer = last.date
        for s in samples.reversed() {
            if newer.timeIntervalSince(s.date) > 120 { break }
            if s.date < floor { break }
            newer = s.date
            guard s.active else { continue }
            total += 1
            let matches = s.category == c && !s.uncertain && (!isProjectAdmin || s.source == "rule")
            if matches {
                hits += 1; missStreak = 0; start = s.date
                if !ScreenWatcher.isGeneric(title: s.title, app: s.app) && s.source != "in-app" {
                    keyCounts[s.memoryKey, default: 0] += 1
                }
                allLearned = allLearned && (s.learned || s.source == "in-app" || s.source == "hard-rule")
                allProjectAdmin = allProjectAdmin && s.source == "rule"
            } else {
                missStreak += 1
                if missStreak >= 2 { total -= 2; break }
            }
        }
        guard hits >= 8,
              Double(hits) / Double(max(total, 1)) >= 0.8,
              last.date.timeIntervalSince(start) >= ClassAutopilotPolicy.contradictionSeconds else { return nil }
        let keys = Set(keyCounts.filter { $0.value >= 2 && Double($0.value) >= Double(hits) * 0.25 }.keys)
        return ClassAutopilotPolicy.ScreenEvidence(
            category: c,
            start: start,
            summary: last.summary,
            keys: keys,
            trusted: allLearned,
            projectAdmin: allProjectAdmin
        )
    }

    private func activeNonLecturePreClass(lectureStart: Date, running: String?, blockStart: Date?) -> Bool {
        guard let running, let blockStart, blockStart < lectureStart,
              ClassAutopilotPolicy.nonLectureCategories.contains(running) else { return false }
        let confirmed = watcher.samples.filter {
            $0.date >= lectureStart && $0.active && !$0.uncertain && $0.category == running
        }
        return confirmed.count >= 2
    }

    /// Runs `ClassAutopilotPolicy`. Returns `true` when calendar class logic handled
    /// this tick (do not fall through to general screen switching).
    private func handleClassAutopilot(isAway: Bool) -> Bool {
        let say = { [watcher] (s: String) in watcher.coachStatus = s }
        let now = Date()
        let windows = ClassCalendar.shared.todayWindows(at: now)
        let running: String? = timer.isActive ? (timer.isOnBreak ? "Break" : timer.currentLabel) : nil
        let blockStart = timer.isActive ? timer.sessionStartTime : nil
        let owned = (running == "Class" && blockStart != nil)
            ? ClassAutopilotPolicy.ownedClass(blockStart: blockStart!, in: windows)
            : nil
        let current = ClassAutopilotPolicy.currentClass(at: now, in: windows)

        var postRun: ClassAutopilotPolicy.ScreenEvidence?
        var postDom: ClassAutopilotPolicy.ScreenEvidence?
        if let owned, now >= owned.end {
            if let r = trailingRun(notBefore: owned.end, running: "Class") {
                postRun = screenEvidence(from: r)
            }
            postDom = dominantPostClassEvidence(from: owned.end, to: now)
        }

        let contradiction: ClassAutopilotPolicy.ScreenEvidence? =
            (running == "Class" && current != nil)
            ? nonLectureContradiction(notBefore: max(blockStart ?? current!.start, current!.start))
            : nil

        let preClassActive = current.map {
            activeNonLecturePreClass(lectureStart: $0.start, running: running, blockStart: blockStart)
        } ?? false

        let decision = ClassAutopilotPolicy.evaluate(.init(
            now: now,
            autoAlways: settings.screenAutoAll,
            runningLabel: running,
            blockStart: blockStart,
            classes: windows,
            promptedKeys: classPrompted,
            declinedKeys: classDeclined,
            exitAskedKeys: classExitAsked,
            manualOverrideKeys: manualClassOverrides,
            isAwayOrSleeping: isAway || PresenceMonitor.shared.isAway || PresenceMonitor.idleSeconds >= 300,
            postClassRun: postRun,
            postClassDominant: postDom,
            duringClassContradiction: contradiction,
            activeNonLecturePreClass: preClassActive
        ))

        let clock = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }

        switch decision {
        case .stayInClass(let reason):
            say(reason)
            return true

        case .waitForPostClassEvidence(let ended):
            say("\(ended.title) ended at \(clock(ended.end)): watching what's next")
            return true

        case .autoExitClassToCategory(let ended, let evidence, let classEnd, let switchAt, let gapSplit):
            dismissDistractionIfNeeded()
            classExitAsked.insert(ended.key)
            if gapSplit {
                timer.stopForAway(at: classEnd)
                timer.switchTo(evidence.category, at: switchAt, automatic: true)
            } else {
                timer.switchTo(evidence.category, at: switchAt, automatic: true)
            }
            lastAuto = ("Class", evidence.category, switchAt)
            SyncLog.event("classAutoExit", [
                "class": ended.title,
                "to": evidence.category,
                "classEnd": ISO8601DateFormatter().string(from: classEnd),
                "switchAt": ISO8601DateFormatter().string(from: switchAt),
                "gapSplit": gapSplit,
            ])
            say("Class ended at \(clock(classEnd)): switched to \(evidence.category)")
            let reason = "\(ended.title) ended at \(clock(classEnd))"
            let detail = gapSplit
                ? "Ended Class at \(clock(classEnd)) · \(evidence.category) since \(clock(switchAt))"
                : "Switched from Class since \(clock(classEnd))"
            AutopilotToast.shared.show(
                from: "Class",
                to: evidence.category,
                reason: reason,
                detail: detail,
                categories: settings.tags,
                onCorrect: { [weak self] picked in
                    self?.applyToastCorrection(picked: picked, from: evidence.category, since: switchAt, keys: evidence.keys)
                },
                onUndo: { [weak self] in
                    guard let self else { return }
                    self.manualClassOverrides.insert(ClassAutopilotPolicy.endedOverrideKey(ended.key))
                    if gapSplit {
                        self.timer.sessionStore?.paint(start: classEnd, end: switchAt, label: "Class")
                    }
                    self.timer.relabelRunning("Class", automatic: true)
                    if let start = self.timer.sessionStartTime {
                        self.manualClassOverrides.insert(ClassAutopilotPolicy.blockOverrideKey(start))
                    }
                    self.snoozed[evidence.category] = Date().addingTimeInterval(20 * 60)
                }
            )
            return true

        case .autoStopEndedClass(let ended, let stopAt):
            dismissDistractionIfNeeded()
            classExitAsked.insert(ended.key)
            timer.stopForAway(at: stopAt)
            SyncLog.event("classAutoEnd", [
                "class": ended.title,
                "endedAt": ISO8601DateFormatter().string(from: stopAt),
                "away": isAway,
            ])
            say("\(ended.title) ended at \(clock(stopAt))")
            let title = "Ended Class"
            let reason = "\(ended.title) ended at \(clock(stopAt))"
            let detail = "Ended Class at \(clock(stopAt)) · calendar"
            let undo: () -> Void = { [weak self] in
                guard let self else { return }
                self.manualClassOverrides.insert(ClassAutopilotPolicy.endedOverrideKey(ended.key))
                self.timer.switchTo("Class", at: stopAt, automatic: true)
                if let start = self.timer.sessionStartTime {
                    self.manualClassOverrides.insert(ClassAutopilotPolicy.blockOverrideKey(start))
                }
            }
            if isAway || PresenceMonitor.shared.isAway {
                AutopilotToast.shared.record(from: "Class", to: "Stopped", title: title, accentCategory: "Class",
                                             reason: reason, detail: detail, onUndo: undo)
            } else {
                AutopilotToast.shared.show(from: "Class", to: "Stopped", title: title, accentCategory: "Class",
                                           reason: reason, detail: detail, onUndo: undo)
            }
            return true

        case .splitEndedClassForNext(let ended, let next, let enterNext):
            dismissDistractionIfNeeded()
            classExitAsked.insert(ended.key)
            timer.stopForAway(at: ended.end)
            if enterNext && settings.tags.contains("Class") {
                classPrompted.insert(next.key)
                timer.switchTo("Class", at: next.start, automatic: true)
            }
            SyncLog.event("classAutoSplit", [
                "ended": ended.title,
                "endedAt": ISO8601DateFormatter().string(from: ended.end),
                "next": next.title,
                "enteredNext": enterNext,
            ])
            say("Split \(ended.title) at \(clock(ended.end)) before \(next.title)")
            let reason = "\(ended.title) ended at \(clock(ended.end))"
            let detail = enterNext
                ? "Trimmed gap · \(next.title) since \(clock(next.start))"
                : "Ended Class at \(clock(ended.end))"
            let undo: () -> Void = { [weak self] in
                guard let self else { return }
                self.manualClassOverrides.insert(ClassAutopilotPolicy.endedOverrideKey(ended.key))
                if enterNext {
                    self.timer.sessionStore?.paint(start: ended.end, end: next.start, label: "Class")
                } else {
                    self.timer.switchTo("Class", at: ended.end, automatic: true)
                }
                if let start = self.timer.sessionStartTime {
                    self.manualClassOverrides.insert(ClassAutopilotPolicy.blockOverrideKey(start))
                }
            }
            if isAway || PresenceMonitor.shared.isAway {
                AutopilotToast.shared.record(from: "Class", to: enterNext ? "Class" : "Stopped",
                                             title: "Ended \(ended.title)", accentCategory: "Class",
                                             reason: reason, detail: detail, onUndo: undo)
            } else {
                AutopilotToast.shared.show(from: "Class", to: enterNext ? "Class" : "Stopped",
                                           title: "Ended \(ended.title)", accentCategory: "Class",
                                           reason: reason, detail: detail, onUndo: undo)
            }
            return true

        case .autoOverrideActiveClass(let lecture, let evidence):
            dismissDistractionIfNeeded()
            classDeclined.insert(lecture.key)
            timer.switchTo(evidence.category, at: evidence.start, automatic: true)
            lastAuto = ("Class", evidence.category, evidence.start)
            SyncLog.event("classAutoOverride", [
                "class": lecture.title,
                "to": evidence.category,
                "since": ISO8601DateFormatter().string(from: evidence.start),
            ])
            say("Switched to \(evidence.category): active \(evidence.category) during \(lecture.title)")
            AutopilotToast.shared.show(
                from: "Class",
                to: evidence.category,
                reason: "\(evidence.category) on screen during \(lecture.title)",
                detail: "Since \(clock(evidence.start)) · screen",
                categories: settings.tags,
                onCorrect: { [weak self] picked in
                    self?.applyToastCorrection(picked: picked, from: evidence.category, since: evidence.start, keys: evidence.keys)
                },
                onUndo: { [weak self] in
                    guard let self else { return }
                    self.classDeclined.remove(lecture.key)
                    self.manualClassOverrides.insert(ClassAutopilotPolicy.lectureOverrideKey(lecture.key))
                    self.timer.relabelRunning("Class", automatic: true)
                    self.snoozed[evidence.category] = Date().addingTimeInterval(20 * 60)
                }
            )
            return true

        case .promptClassExit(let ended):
            guard !isAway, !panel.isBusy else { return true }
            let screenHint = postRun?.category ?? postDom?.category
            suggestClassExit(ended, screenHint: screenHint)
            return true

        case .autoEnterClass(let lecture):
            guard settings.tags.contains("Class") else { return false }
            dismissDistractionIfNeeded()
            classPrompted.insert(lecture.key)
            let prev = running
            timer.switchTo("Class", at: lecture.start, automatic: true)
            say("In class on your calendar: \(lecture.title)")
            AutopilotToast.shared.show(
                from: prev,
                to: "Class",
                reason: lecture.title,
                detail: "Since \(clock(lecture.start)) · calendar"
            ) { [weak self] in
                guard let self else { return }
                self.classDeclined.insert(lecture.key)
                switch prev {
                case nil: self.timer.stop(at: lecture.start)
                case "Break": self.timer.startManualBreak(minutes: 0, at: lecture.start)
                case let label?: self.timer.relabelRunning(label, automatic: true)
                }
            }
            return true

        case .promptClassEntry(let lecture):
            guard !isAway, !panel.isBusy else { return true }
            say("In class on your calendar: \(lecture.title)")
            suggestClass(lecture)
            return true

        case .fallThroughToScreenAI:
            return false
        }
    }

    private func dismissDistractionIfNeeded() {
        if distractionCardShowing {
            distractionCardShowing = false
            panel.dismiss()
        }
    }

    private func applyToastCorrection(picked: String, from previousCategory: String, since: Date, keys: Set<String>) {
        timer.relabelRunning(picked)
        if let r = FocusStreakStore.shared.reading, !r.bundle.isEmpty {
            let windows = ScreenWatcher.shared.teach(
                bundle: r.bundle, app: r.app, title: r.title,
                readAs: (previousCategory, r.course), wholeBlock: true, since: since,
                category: picked, course: nil
            )
            ScreenWatcher.learn(keys, as: picked)
            FocusStreakStore.shared.corrected(category: picked, course: nil)
            ScreenWatcher.logCorrection(.init(
                at: Date(), app: r.app, bundle: r.bundle, title: r.title,
                windows: windows.union(keys).sorted(), since: since,
                wasCategory: previousCategory, wasCourse: r.course, wasSource: "autopilot",
                toCategory: picked, toCourse: nil, block: previousCategory, renamedTo: picked,
                via: "autopilot toast"
            ))
        } else {
            ScreenWatcher.learn(keys, as: picked)
        }
        Self.bump(Self.declinedKey)
        snoozed[previousCategory] = Date().addingTimeInterval(20 * 60)
    }

    private static func loadClassKeys(_ key: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    private static func saveClassKeys(_ keys: Set<String>, _ key: String) {
        let dayAgo = Date().timeIntervalSince1970 - 86400
        let recent = keys.filter { k in (k.split(separator: "@").last.flatMap { Double($0) } ?? 0) > dayAgo }
        UserDefaults.standard.set(Array(recent), forKey: key)
    }

    /// One card per calendar class: switch to Class from when it started.
    private func suggestClass(_ lecture: ClassAutopilotPolicy.ClassWindow) {
        let key = lecture.key
        guard !classPrompted.contains(key), settings.tags.contains("Class") else { return }
        classPrompted.insert(key)
        let running: String? = timer.isActive ? (timer.isOnBreak ? "Break" : timer.currentLabel) : nil
        let clock = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let m = AwayPromptModel(
            icon: "graduationcap",
            title: "In class: \(lecture.title)",
            subtitle: "\(clock(lecture.start)) – \(clock(lecture.end)) · from your calendar",
            question: "Track this as Class? It starts from \(clock(lecture.start)).",
            keep: running.map { "Still \($0)" },
            options: ["Class"], tags: settings.tags
        )
        let logID = PromptLog.screenPrompt(model: m, running: running, suggested: "Class", since: lecture.start,
                                           samples: [], pages: [], reason: "calendar event: \(lecture.title)")
        m.onPick = { [weak self] label in
            guard let self else { return }
            PromptLog.answer(logID, "switched to \(label ?? "Break")")
            if let label { self.timer.switchTo(label, at: lecture.start) } else { self.timer.startManualBreak(minutes: 0, at: lecture.start) }
            self.panel.dismiss()
        }
        m.onKeep = { [weak self] in
            PromptLog.answer(logID, "kept \(running ?? "nothing")")
            self?.classDeclined.insert(key)
            self?.panel.dismiss()
        }
        panel.show(m)
        let close = m.onClose
        m.onClose = {
            PromptLog.answer(logID, "closed")
            close?()
        }
    }

    /// Once per calendar class (when autopilot is off), when Class is still running
    /// after it ended: what since? Picking backdates to class end; "Still in Class"
    /// sets an explicit override; closing (✕) lets screen tracking take over.
    private func suggestClassExit(_ lecture: ClassAutopilotPolicy.ClassWindow, screenHint: String?) {
        let key = lecture.key
        classExitAsked.insert(key)
        let end = lecture.end
        let clock = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let classStart = timer.sessionStartTime ?? end
        let before = timer.sessionStore?.sessions
            .filter { !$0.type.isBreak && $0.label != "Class" && $0.startTime < classStart }
            .max { $0.startTime < $1.startTime }?.label
        var options: [String?] = []
        for c in [screenHint, before, "Leisure", "Meals"] {
            if let c, settings.tags.contains(c), !options.contains(c) { options.append(c) }
        }
        options.append(nil)
        let m = AwayPromptModel(
            icon: "graduationcap",
            title: "Class ended at \(clock(end))",
            subtitle: "\(lecture.title) · from your calendar",
            question: "What have you been doing since?",
            keep: "Still in Class",
            options: options, tags: settings.tags
        )
        let logID = PromptLog.screenPrompt(model: m, running: "Class", suggested: screenHint ?? before ?? "Leisure", since: end,
                                           samples: [], pages: [], reason: "calendar class ended: \(lecture.title)")
        m.onPick = { [weak self] label in
            guard let self else { return }
            PromptLog.answer(logID, "switched to \(label ?? "Break")")
            if let label { self.timer.switchTo(label, at: end) } else { self.timer.startManualBreak(minutes: 0, at: end) }
            self.panel.dismiss()
        }
        m.endTitle = "End Class at \(clock(end))"
        m.onEnd = { [weak self] in
            guard let self else { return }
            PromptLog.answer(logID, "ended Class")
            if self.timer.currentLabel == "Class" { self.timer.stop(at: end) }
            self.panel.dismiss()
        }
        m.onKeep = { [weak self] in
            guard let self else { return }
            PromptLog.answer(logID, "kept Class")
            self.manualClassOverrides.insert(ClassAutopilotPolicy.endedOverrideKey(key))
            if let start = self.timer.sessionStartTime {
                self.manualClassOverrides.insert(ClassAutopilotPolicy.blockOverrideKey(start))
            }
            self.panel.dismiss()
        }
        panel.show(m)
        let close = m.onClose
        m.onClose = {
            PromptLog.answer(logID, "closed")
            close?()
        }
    }

    /// Two noes to the same suggestion in one tracked block and it stops
    /// asking until you switch (10/22: "Looks like Math" nine times in an hour
    /// over CPSC 7770 slides, every one answered Still AI). Persisted, so a
    /// relaunch mid-block doesn't start over.
    private var declinedOnce = loadClassKeys("screenDeclinedOnce") {
        didSet { Self.saveClassKeys(declinedOnce, "screenDeclinedOnce") }
    }
    private var stopAsking = loadClassKeys("screenStopAsking") {
        didSet { Self.saveClassKeys(stopAsking, "screenStopAsking") }
    }

    private func declineKey(_ category: String, running: String?) -> String {
        let blockStart = timer.isActive ? timer.sessionStartTime : nil
        let start = blockStart ?? Calendar.current.startOfDay(for: Date())
        return "\(running ?? "")|\(category)@\(Int(start.timeIntervalSince1970))"
    }

    /// Between two life categories one no is enough (10/18–11/1: Admin ↔ Leisure
    /// cards switched 1 of 9; on 11/1 SNL clips over Admin drew the card twice).
    private func decline(_ category: String, key: String, lifeToLife: Bool) {
        snoozed[category] = Date().addingTimeInterval(settings.screenEverySwitch ? 120 : 20 * 60)
        if declinedOnce.contains(key) || lifeToLife { stopAsking.insert(key) } else { declinedOnce.insert(key) }
        Self.bump(Self.declinedKey)
        panel.dismiss()
    }

    private static func bump(_ key: String) {
        UserDefaults.standard.set(UserDefaults.standard.integer(forKey: key) + 1, forKey: key)
    }
}

// MARK: - Prompt log

/// Every switch card with what it was decided from (snapshots and the page
/// text read during the run), and what you answered, as JSON lines in
/// `Focus/prompt-log.jsonl` (90 days). Meant to be handed to Claude to tune
/// the rules. This is the one place page text is written to disk.
enum PromptLog {
    struct Snapshot: Codable {
        let at: Date
        let app: String
        let title: String
        let summary: String
        let category: String?
        let active: Bool
        var reason: String? = nil
        var uncertain: Bool? = nil
    }

    struct Page: Codable {
        let at: Date
        let window: String
        let text: String
    }

    struct Line: Codable {
        let id: UUID
        let at: Date
        var card: String?
        var subtitle: String?
        var shownText: String?
        var running: String?
        var suggested: String?
        var since: Date?
        var reason: String?
        var snapshots: [Snapshot]?
        var pages: [Page]?
        /// Set on the follow-up line for the same id.
        var answer: String?
        var testMode: Bool? = nil
    }

    static let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("prompt-log.jsonl")
    }()

    @discardableResult
    static func screenPrompt(model m: AwayPromptModel, running: String?, suggested: String, since: Date,
                             samples: [ScreenSample], pages: [(date: Date, window: String, text: String)],
                             reason: String = "screen") -> UUID {
        let id = UUID()
        let context = since.addingTimeInterval(-3 * 60)
        append(Line(
            id: id, at: Date(), card: m.title, subtitle: m.subtitle, shownText: m.question,
            running: running, suggested: suggested, since: since, reason: reason,
            snapshots: samples.filter { $0.date >= context }.map {
                Snapshot(at: $0.date, app: $0.app, title: $0.title, summary: $0.summary, category: $0.category,
                         active: $0.active, reason: $0.reason, uncertain: $0.uncertain)
            },
            pages: pages.suffix(12).map {
                Page(at: $0.date, window: $0.window,
                     text: CoachEpisode.containsSecret($0.text) ? "[withheld: a card number or secret was on screen]" : String($0.text.prefix(1500)))
            },
            testMode: UserDefaults.standard.bool(forKey: "screenEverySwitch")
        ))
        return id
    }

    /// Cards since `date`, newest first, each with its answer (nil = ignored).
    static func cards(since date: Date) -> [(at: Date, card: String, subtitle: String, reason: String, answer: String?)] {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var cards: [UUID: Line] = [:], answers: [UUID: String] = [:]
        for row in raw.split(separator: "\n") {
            guard let l = try? dec.decode(Line.self, from: Data(row.utf8)), l.at >= date else { continue }
            if let a = l.answer { answers[l.id] = a } else if l.card != nil { cards[l.id] = l }
        }
        return cards.values.sorted { $0.at > $1.at }.map {
            ($0.at, $0.card ?? "", $0.subtitle ?? "", $0.reason ?? "", answers[$0.id])
        }
    }

    static func scorecardCards(since date: Date) -> [TrustScorecard.Card] {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var shown: [UUID: Line] = [:], answers: [UUID: String] = [:]
        for row in raw.split(separator: "\n") {
            guard let line = try? decoder.decode(Line.self, from: Data(row.utf8)) else { continue }
            if let answer = line.answer { answers[line.id] = answer }
            else if line.at >= date, ["screen", "auto-switch"].contains(line.reason ?? "") { shown[line.id] = line }
        }
        return shown.values.map {
            .init(shown: $0.at, since: $0.since, answer: answers[$0.id], automatic: $0.reason == "auto-switch",
                  mode: $0.testMode.map { $0 ? .test : .normal } ?? .unknown)
        }
    }

    static func answer(_ id: UUID, _ answer: String) {
        append(Line(id: id, at: Date(), answer: answer))
    }

    private static func append(_ line: Line) {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard var data = try? enc.encode(line) else { return }
        data.append(0x0A)
        prune()
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(data)
            try? h.close()
        } else {
            try? data.write(to: url)
        }
    }

    private static var prunedAt = Date.distantPast

    private static func prune() {
        guard Date().timeIntervalSince(prunedAt) > 6 * 3600, let raw = try? String(contentsOf: url, encoding: .utf8) else { return }
        prunedAt = Date()
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let cutoff = Date().addingTimeInterval(-90 * 86400)
        let kept = raw.split(separator: "\n").filter {
            guard let l = try? dec.decode(Line.self, from: Data($0.utf8)) else { return false }
            return l.at >= cutoff
        }
        try? (kept.joined(separator: "\n") + (kept.isEmpty ? "" : "\n")).write(to: url, atomically: true, encoding: .utf8)
    }
}
