import AppKit
import Carbon.HIToolbox
import SwiftUI
import UserNotifications
import FocusCore

/// Every way to change what the timer is tracking without opening the
/// popover: global hotkeys, the ⌃⌥⌘J switcher panel, `focus://` URLs,
/// and commands arriving from other devices.
///
/// Hotkeys (all ⌃⌥⌘, right hand only): J switcher · K start/stop · L break ·
/// ; recall · 0 stop · Space pause · ' "Wrong?" (what's in front is…). Categories take `categoryKeys` in order
/// (U I O P M , . / …), the same keys the switcher panel shows.
/// URLs: focus://switch/<category>, focus://stop,
/// focus://break[?minutes=N], focus://toggle, focus://switcher,
/// focus://recall
final class QuickSwitch {
    static var shared: QuickSwitch?

    private let timer: TimerManager
    private let settings: AppSettings
    private let days: DayStore
    private let toast = HotKeyToast()
    private var hotKeys: [GlobalHotKey] = []
    private lazy var switcher = SwitcherPanel(quick: self)
    var openReview: (() -> Void)?
    var openPrep: (() -> Void)?
    var openZetamac: (() -> Void)?
    var openGallery: ((String, Bool) -> Void)?
    private static let testPanel = AwayPanel()
    var openDashboard: (() -> Void)?
    var openSection: ((DashboardDestination) -> Void)?
    var openOnboarding: (() -> Void)?
    var commitmentEnabled: Bool { settings.commitmentEnabled }

    /// Right-hand keys for categories, in `settings.tags` order.
    static let categoryKeys: [(key: Character, code: Int)] = [
        ("u", kVK_ANSI_U), ("i", kVK_ANSI_I), ("o", kVK_ANSI_O), ("p", kVK_ANSI_P),
        ("m", kVK_ANSI_M), (",", kVK_ANSI_Comma), (".", kVK_ANSI_Period), ("/", kVK_ANSI_Slash),
        ("y", kVK_ANSI_Y), ("h", kVK_ANSI_H), ("n", kVK_ANSI_N),
        ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9), ("6", kVK_ANSI_6),
        ("-", kVK_ANSI_Minus), ("=", kVK_ANSI_Equal),
    ]

    init(timer: TimerManager, settings: AppSettings, days: DayStore) {
        self.timer = timer
        self.settings = settings
        self.days = days

        let mods = GlobalHotKey.controlModifier | GlobalHotKey.optionModifier | GlobalHotKey.commandModifier
        func bind(_ key: UInt32, _ action: @escaping () -> Void) {
            if let hk = GlobalHotKey(keyCode: key, modifiers: mods, handler: action) { hotKeys.append(hk) }
        }
        bind(UInt32(kVK_Space)) { [weak timer] in timer?.toggleRunPause() }
        bind(UInt32(kVK_ANSI_J)) { [weak self] in self?.showSwitcher() }
        bind(UInt32(kVK_ANSI_K)) { [weak self] in self?.toggle() }
        bind(UInt32(kVK_ANSI_L)) { [weak self] in self?.startBreak() }
        bind(UInt32(kVK_ANSI_0)) { [weak self] in self?.stop() }
        bind(UInt32(kVK_ANSI_Quote)) { [weak self] in MainActor.assumeIsolated { self?.showCorrection() } }
        bind(UInt32(kVK_ANSI_RightBracket)) { [weak self] in MainActor.assumeIsolated { self?.toggleAttempt() } }
        for (i, k) in Self.categoryKeys.enumerated() {
            bind(UInt32(k.code)) { [weak self] in
                guard let self, i < self.settings.tags.count else { return }
                self.switchTo(self.settings.tags[i])
            }
        }

        timer.onCommandApplied = { [weak self] cmd in
            guard let self else { return }
            self.ensureDayOpen()
            switch cmd.action {
            case .switchTo: self.toast.show(icon: "iphone", title: "Switched to \(cmd.label)", detail: "from another device")
            case .stop: self.toast.show(icon: "iphone", title: "Stopped", detail: "from another device")
            case .startBreak: self.toast.show(icon: "iphone", title: "Break started", detail: "from another device")
            }
        }
    }

    /// ⌃⌥⌘] starts or stops the Interview Prep attempt stopwatch.
    @MainActor
    func toggleAttempt() {
        guard let store = PrepStore.shared else { return }
        if let done = store.toggleStopwatch(openDebrief: true) {
            toast.show(icon: "stopwatch", title: "Rep: \(PrepClock.format(done.seconds))",
                       detail: "\(done.title ?? done.track.rawValue) · target \(done.targetMinutes) min\(done.withinTarget ? ", on pace" : "")")
        } else if let r = store.state.running {
            toast.show(icon: "stopwatch", title: "Rep started", detail: "\(r.title ?? r.track.rawValue) · target \(r.targetMinutes) min")
        } else {
            toast.show(icon: "stopwatch", title: "Attempt dropped", detail: "under 10 seconds")
        }
    }

    var tags: [String] { settings.tags }
    var currentLabel: String { timer.isActive && !timer.isOnBreak ? timer.currentLabel : "" }
    var isActive: Bool { timer.isActive }
    var isOnBreak: Bool { timer.isOnBreak && timer.isActive }
    /// The block the timer is running now (focus, life or break), for the coach's day record.
    var inProgress: WorkSession? { timer.currentInProgressSession ?? timer.currentInProgressBreak }

    private func ensureDayOpen() {
        if !days.isDayStarted { days.isDayEnded ? days.reopenDay() : days.startDay() }
    }

    func switchTo(_ label: String) {
        let previous = currentLabel
        let from = timer.isActive ? (timer.isOnBreak ? "Break" : timer.currentLabel) : nil
        ensureDayOpen()
        timer.switchTo(label)
        Task { @MainActor in
            ScreenCoach.shared?.recordManualNudge(from: from, to: label, isRename: false, since: Date(), via: "quickswitch")
        }
        toast.show(icon: "arrow.triangle.swap",
                   title: label,
                   detail: previous.isEmpty || previous == label ? "Focus started" : "from \(previous)")
    }

    func toggle() {
        ensureDayOpen()
        switch timer.quickToggle(tag: settings.quickStartTag) {
        case .started(let label):
            toast.show(icon: "play.fill", title: "Focus started",
                       detail: [label, timer.timeString].filter { !$0.isEmpty }.joined(separator: " · "))
        case .stopped(let minutes, let label):
            toast.show(icon: "stop.fill",
                       title: minutes >= 1 ? "Saved \(minutes)m" : "Stopped (under 1m, not saved)",
                       detail: label)
        }
    }

    func stop() {
        guard timer.isActive else { return }
        let label = timer.isOnBreak ? "Break" : timer.currentLabel
        timer.reset()
        toast.show(icon: "stop.fill", title: "Stopped", detail: label)
    }

    func startBreak(minutes: Double? = nil) {
        timer.startManualBreak(minutes: minutes ?? 0)
        toast.show(icon: "cup.and.saucer.fill", title: "Break", detail: minutes.map { "\(Int($0))m" } ?? "counting up")
    }

    func showSwitcher() { switcher.show() }

    /// ⌃⌥⌘': the switcher, asking what the window in front really is.
    @MainActor func showCorrection() {
        guard FocusStreakStore.shared.reading.map({ !$0.bundle.isEmpty && $0.category != WindowTimeline.privateCategory }) == true else {
            toast.show(icon: "questionmark.circle", title: "Nothing read yet", detail: "Focus reads the window in front during a focus block")
            return
        }
        switcher.show(correcting: true)
    }

    /// What the window in front is, for the switcher's correction rows.
    @MainActor var reading: FocusStreakStore.Reading? { FocusStreakStore.shared.reading }

    @MainActor func correct(category: String?, course: String?) {
        if let line = ReadingCorrection.apply(category: category, course: course, timer: timer, via: "hotkey") {
            toast.show(icon: "checkmark.circle", title: "Got it", detail: line)
        }
    }

    func handle(url: URL) {
        // focustracker:// is the old scheme, kept so existing shortcuts still work.
        guard url.scheme == "focus" || url.scheme == "focustracker" else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let param: (String) -> String? = { name in query.first { $0.name == name }?.value }
        let pathArg = url.pathComponents.dropFirst().first
        switch url.host?.lowercased() {
        case "switch", "start":
            let requested = pathArg ?? param("to") ?? param("category") ?? settings.quickStartTag
            let label = tags.first { $0.caseInsensitiveCompare(requested) == .orderedSame } ?? requested
            switchTo(label)
        case "stop": stop()
        case "break": startBreak(minutes: param("minutes").flatMap(Double.init))
        case "toggle": toggle()
        case "switcher": showSwitcher()
        case "prep", "leetcode":
            if let openSection { openSection(.prep) } else { openPrep?() }
        case "circle", "friends", "social":
            Task { @MainActor in openSection?(.circle) }
        case "pod":
            if pathArg?.lowercased() == "join", let code = param("code") {
                Task { @MainActor in
                    let cleaned = code.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    guard !cleaned.isEmpty else { return }
                    if !settings.hasCompletedOnboarding {
                        SocialStore.shared.pendingInviteCode = cleaned
                        openOnboarding?()
                    } else {
                        await SocialStore.shared.joinPod(inviteCode: cleaned)
                        openSection?(.circle)
                    }
                }
            } else {
                Task { @MainActor in openSection?(.circle) }
            }
        case "courses", "finals":
            Task { @MainActor in openSection?(.courses) }
        case "recruiting", "pipeline":
            Task { @MainActor in openSection?(.recruiting) }
        case "wakeup", "strategist":
            Task { @MainActor in WakeUpCardController.shared.show(awayMinutes: nil) }
        case "agent-sync":
            Task { @MainActor in
                AgentHarnessBridge.shared.ingestInbox()
                AgentHarnessBridge.shared.exportSnapshot()
            }
        case "youtube-compile":
            Task { @MainActor in await YouTubeFilterCompiler.shared.compile() }
        case "attempt": MainActor.assumeIsolated { toggleAttempt() }
        case "insights":
            Task { @MainActor in
                let store = InsightsStore.shared
                if param("bundle") != nil { _ = await store.writeBundle(); return }
                if param("reload") != nil { store.reloadReports(); return }
                if param("write") != nil { await store.write(reason: "url") }
                if let openSection { openSection(.insights) } else { InsightsWindowController.shared.open() }
            }
        case "reader":
            let remove = param("remove"), importFrom = param("import"), refetch = param("refetch")
            Task { @MainActor in
                if let remove { ReaderStore.shared.remove(url: remove) }
                else if let refetch { ReaderStore.shared.refetch(url: refetch) }
                else if importFrom == "readwise" { ReaderStore.shared.importFromReadwise() }
                else if let openSection { openSection(.reader) }
                else { ReaderWindowController.shared.open() }
            }
        case "coach":
            Task { @MainActor in openSection?(.day) }
        case "settings":
            Task { @MainActor in openSection?(.settings) }
        case "notes":
            Task { @MainActor in openSection?(.notes) }
        #if FOCUS_LOCAL
        case "words", "vocab":
            if LocalFeatures.isEnabled {
                let sub = pathArg?.lowercased()
                Task { @MainActor in
                    if sub == "practice" { WordsStore.shared.open(mode: .practice) }
                    else if sub == "talk" { WordsStore.shared.open(mode: .talk) }
                    else { WordsStore.shared.open(mode: .library) }
                    openSection?(.words)
                }
            }
        #endif
        case "coach-day":
            // focus://coach-day?date=2026-10-15 writes (or rewrites) that day's record now.
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            if let day = param("date").flatMap(f.date(from:)) {
                Task { @MainActor in CoachDayWorker.shared.ensure(day, force: true) }
            }
        case "review": openReview?()
        case "gallery":
            Task { @MainActor in
                DesignGallery.virtual = param("virtual") == "1"
                openGallery?(param("view") ?? "popover-0", param("dark") == "1")
            }
        case "gallery-close": Task { @MainActor in DesignGallery.closeAll(keepDisplay: param("display") != "0") }
        case "screen-debug": Task { @MainActor in ScreenWatcher.shared.dumpDebug() }
        case "evolve-taxonomy": Task { @MainActor in await TaxonomyEvolutionStore.shared.refineNow(trigger: "url") }
        case "test-card":
            // A real corner card whose answers only go to sync.log, to check the ⌃⌥⌘ keys.
            let m = AwayPromptModel(icon: "eye", title: "Test card", subtitle: "nothing changes", question: "",
                                    keep: "Keep", options: ["Math"], tags: tags)
            m.onPick = { _ in SyncLog.event("testCard", ["answer": "pick"]); Self.testPanel.dismiss() }
            m.onKeep = { SyncLog.event("testCard", ["answer": "keep"]); Self.testPanel.dismiss() }
            Self.testPanel.show(m)
        case "test-card-close": Self.testPanel.dismiss()
        case "dashboard": openDashboard?()
        case "log":
            // focus://log?label=HW&from=<unix>&to=<unix> relabels that range (label=Break for a break).
            guard let from = param("from").flatMap(Double.init).map(Date.init(timeIntervalSince1970:)),
                  let to = param("to").flatMap(Double.init).map(Date.init(timeIntervalSince1970:)),
                  to > from, to <= Date().addingTimeInterval(60), let raw = param("label") else { return }
            let label = raw.caseInsensitiveCompare("Break") == .orderedSame ? nil
                : tags.first { $0.caseInsensitiveCompare(raw) == .orderedSame } ?? raw
            timer.sessionStore?.paint(start: from, end: to, label: label)
            toast.show(icon: "pencil", title: "Logged \(label ?? "Break")",
                       detail: "\(from.formatted(date: .omitted, time: .shortened))–\(to.formatted(date: .omitted, time: .shortened))")
        case "set-end":
            // focus://set-end?id=<session UUID>&end=<unix seconds>: end one
            // saved block at that time (repairs, through the app so it syncs).
            guard let id = param("id").flatMap(UUID.init(uuidString:)),
                  let end = param("end").flatMap(Double.init).map(Date.init(timeIntervalSince1970:)),
                  timer.sessionStore?.setEnd(id: id, end: end) == true else { return }
            toast.show(icon: "scissors", title: "Block shortened", detail: "")
        case "unlog":
            // focus://unlog?id=<session UUID> deletes one saved session.
            guard let id = param("id").flatMap(UUID.init(uuidString:)) else { return }
            timer.sessionStore?.delete(id: id)
            toast.show(icon: "trash", title: "Session removed", detail: "")
        default: break
        }
    }
}

// MARK: - Switcher panel

private final class KeyPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

private final class SwitcherPanel {
    private weak var quick: QuickSwitch?
    private var panel: KeyPanel?
    private var previousApp: NSRunningApplication?
    private var resignObserver: NSObjectProtocol?

    init(quick: QuickSwitch) { self.quick = quick }

    func show(correcting: Bool = false) {
        guard let quick else { return }
        if panel != nil { close(); return }
        previousApp = NSWorkspace.shared.frontmostApplication
        let view = SwitcherView(quick: quick, correcting: correcting) { [weak self] in self?.close() }
        let hosting = NSHostingView(rootView: view)
        let size = hosting.fittingSize
        let p = KeyPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        p.contentView = hosting
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.level = .floating
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.becomesKeyOnlyIfNeeded = false
        if let screen = NSScreen.underMouse?.visibleFrame {
            p.setFrameOrigin(NSPoint(x: screen.midX - size.width / 2, y: screen.midY + 80))
        }
        panel = p
        // Spotlight-style: a non-activating panel takes the keyboard without
        // asking macOS to activate Focus, which it often refuses from a hotkey
        // (the search opened without a cursor, 10/18).
        p.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async { [weak p] in
            guard let p, let field = Self.textField(in: p.contentView) else { return }
            p.makeFirstResponder(field)
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: p, queue: .main
        ) { [weak self] _ in self?.close(restoreFocus: false) }
    }

    private static func textField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let f = view as? NSTextField, f.isEditable { return f }
        for v in view.subviews { if let f = textField(in: v) { return f } }
        return nil
    }

    func close(restoreFocus: Bool = true) {
        guard let p = panel else { return }
        panel = nil
        if let o = resignObserver { NotificationCenter.default.removeObserver(o) }
        resignObserver = nil
        p.close()
        if restoreFocus, let prev = previousApp, prev != NSRunningApplication.current {
            prev.activate()
        }
    }
}

/// Spotlight-style: type to filter ("ma" ↩ → Math), ↑↓ to move, ↩ to run,
/// Esc to close. Also "break 15", "stop", "dashboard", "recall", "end day".
private struct SwitcherView: View {
    let quick: QuickSwitch
    @State var correcting: Bool
    let dismiss: () -> Void
    @State private var query = ""
    @State private var selection = 0
    @FocusState private var focused: Bool

    private struct Item: Identifiable {
        let title: String
        var detail: String = ""
        let color: Color?
        var icon: String? = nil
        var hint: String = ""
        var current = false
        let run: () -> Void
        var id: String { title }
    }

    /// "Wrong?" rows: the window in front is this class, or this category.
    private var correctionItems: [Item] {
        let r = MainActor.assumeIsolated { quick.reading }
        var out: [Item] = CoachCourse.known.map { c in
            Item(title: c.code, detail: CoachCourse.name(of: c.code) ?? "", color: categoryColor(ScreenCourse.category(of: c.code) ?? ""),
                 current: c.code == r?.course) { MainActor.assumeIsolated { quick.correct(category: nil, course: c.code) } }
        }
        out.append(Item(title: "Not a class", color: nil, icon: "xmark.circle") {
            MainActor.assumeIsolated { quick.correct(category: nil, course: ScreenCourse.notAClass) }
        })
        for tag in quick.tags {
            let clash = r?.course.flatMap { ScreenCourse.category(of: $0) }.map { $0 != tag } ?? false
            out.append(Item(title: tag, detail: "category", color: categoryColor(tag), current: tag == r?.category) {
                MainActor.assumeIsolated { quick.correct(category: tag, course: clash ? ScreenCourse.notAClass : nil) }
            })
        }
        return out
    }

    private var allItems: [Item] {
        if correcting { return correctionItems }
        var out: [Item] = quick.tags.enumerated().map { i, tag in
            Item(title: tag, detail: FocusCategories.isWellbeing(tag) ? "wellbeing" : (FocusCategories.isLife(tag) ? "life" : "focus"), color: categoryColor(tag),
                 hint: i < QuickSwitch.categoryKeys.count ? "⌃⌥⌘\(String(QuickSwitch.categoryKeys[i].key).uppercased())" : "",
                 current: tag == quick.currentLabel) { quick.switchTo(tag) }
        }
        let minutes = query.split(separator: " ").dropFirst().first.flatMap { Double($0) }
        out.append(Item(title: "Break", detail: minutes.map { "\(Int($0)) min" } ?? "counts up", color: TimerView.breakBlue,
                        icon: "cup.and.saucer", hint: "⌃⌥⌘L", current: quick.isOnBreak) { quick.startBreak(minutes: minutes) })
        if quick.isActive {
            out.append(Item(title: "Stop", detail: "saves what's running", color: nil, icon: "stop.fill", hint: "⌃⌥⌘0") { quick.stop() })
        }
        if quick.isActive, !quick.isOnBreak {
            out.append(Item(title: "Wrong?", detail: "what's in front is…", color: nil, icon: "questionmark.circle", hint: "⌃⌥⌘'") {})
        }
        let profile = WorkspaceProfileStore.shared
        out.append(Item(title: "Today", detail: "Focus window", color: nil, icon: "calendar.day.timeline.left") {
            if let open = quick.openSection { open(.day) } else { quick.openDashboard?() }
        })
        out.append(Item(title: "Week", detail: "7-day review", color: nil, icon: "calendar") {
            if let open = quick.openSection { open(.week) } else { quick.openDashboard?() }
        })
        out.append(Item(title: "Circle", detail: "live desks & pods", color: nil, icon: "person.2.fill") {
            Task { @MainActor in quick.openSection?(.circle) }
        })
        if profile.isEnabled(.courses) {
            out.append(Item(title: "Courses", detail: "course pages & exams", color: nil, icon: "books.vertical") {
                Task { @MainActor in quick.openSection?(.courses) }
            })
        }
        if profile.isEnabled(.interviewPrep) {
            out.append(Item(title: "Interview Prep", detail: "SWE · Quant · ML", color: nil, icon: "chevron.left.forwardslash.chevron.right") {
                if let open = quick.openSection { open(.prep) } else { quick.openPrep?() }
            })
        }
        if profile.isEnabled(.recruiting) {
            out.append(Item(title: "Recruiting", detail: "pipeline & applications", color: nil, icon: "briefcase") {
                Task { @MainActor in quick.openSection?(.recruiting) }
            })
        }
        out.append(Item(title: "Insights", detail: "goals & focus stretches", color: nil, icon: "chart.line.uptrend.xyaxis", hint: "⌃⌥⌘G") {
            Task { @MainActor in
                if let open = quick.openSection { open(.insights) } else { InsightsWindowController.shared.open() }
            }
        })
        if profile.isEnabled(.reader) {
            out.append(Item(title: "Reading List", color: nil, icon: "book") {
                Task { @MainActor in
                    if let open = quick.openSection { open(.reader) } else { ReaderWindowController.shared.open() }
                }
            })
        }
        if profile.isEnabled(.notes) {
            out.append(Item(title: "Notes", detail: "scratchpad", color: nil, icon: "square.and.pencil") {
                Task { @MainActor in quick.openSection?(.notes) }
            })
        }
        #if FOCUS_LOCAL
        if LocalFeatures.isEnabled {
            out.append(Item(title: "Words", detail: "local vocabulary library", color: nil, icon: "character.book.closed") {
                Task { @MainActor in
                    WordsStore.shared.open(mode: .library)
                    quick.openSection?(.words)
                }
            })
            out.append(Item(title: "Practice Words", detail: "retrieval & near-synonym drills", color: nil, icon: "brain.head.profile") {
                Task { @MainActor in
                    WordsStore.shared.open(mode: .practice)
                    quick.openSection?(.words)
                }
            })
            out.append(Item(title: "Words 60s Talk", detail: "spontaneous speech drill", color: nil, icon: "waveform") {
                Task { @MainActor in
                    WordsStore.shared.open(mode: .talk)
                    quick.openSection?(.words)
                }
            })
        }
        #endif
        out.append(Item(title: "Settings", color: nil, icon: "gearshape") {
            Task { @MainActor in quick.openSection?(.settings) }
        })
        if profile.isEnabled(.interviewPrep) {
            out.append(Item(title: "Math Sprint", detail: "arithmetic · quant flash · 90% CI", color: nil, icon: "plus.forwardslash.minus") { quick.openZetamac?() })
        }
        if profile.isEnabled(.strategist) || profile.isLegacyPersonalInstall {
            out.append(Item(title: "Wake-up plan", detail: "optimal next block by window", color: nil, icon: "sun.horizon") {
                Task { @MainActor in WakeUpCardController.shared.show(awayMinutes: nil) }
            })
        }
        if quick.commitmentEnabled || profile.isLegacyPersonalInstall {
            out.append(Item(title: "End day", detail: "review", color: nil, icon: "moon") { quick.openReview?() })
        }
        return out
    }

    /// Prefix beats word-prefix beats letters in order ("sw" → SWE, "eday" → End day).
    private var items: [Item] {
        let q = (query.split(separator: " ").first.map(String.init) ?? "").lowercased()
        guard !q.isEmpty else { return allItems }
        func score(_ t: String) -> Int? {
            let s = t.lowercased()
            if s.hasPrefix(q) { return 0 }
            if s.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 1 }
            var idx = s.startIndex
            for ch in q {
                guard let f = s[idx...].firstIndex(of: ch) else { return nil }
                idx = s.index(after: f)
            }
            return 2
        }
        return allItems.compactMap { i in score(i.title).map { (i, $0) } }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    var body: some View {
        let list = items
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(Color.secondaryText)
                TextField(statusLine, text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20))
                    .focused($focused)
                    .onSubmit { if let i = list[safe: selection] { run(i) } }
                    .onKeyPress(.downArrow) { selection = min(selection + 1, max(list.count - 1, 0)); return .handled }
                    .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
                    .onKeyPress(.escape) { dismiss(); return .handled }
                    .onChange(of: query) { _, _ in selection = 0 }
            }
            .padding(.horizontal, 18)
            .frame(height: 56)
            Divider().opacity(0.5)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { n, item in
                            row(item, selected: n == selection).id(n)
                                .onTapGesture { run(item) }
                        }
                        if list.isEmpty {
                            Text("No match").font(.system(size: 13)).foregroundStyle(Color.secondaryText).padding(14)
                        }
                    }
                    .padding(8)
                }
                .onChange(of: selection) { _, n in proxy.scrollTo(n) }
            }
            .frame(height: 320)
        }
        .frame(width: 440)
        .modifier(FloatingPanelGlass())
        .onAppear { focused = true }
    }

    private var statusLine: String {
        if correcting {
            let r = MainActor.assumeIsolated { quick.reading }
            let w = r.map { $0.title.isEmpty ? $0.app : $0.title } ?? "this window"
            return "Wrong? \(w.prefix(36)) is…"
        }
        if quick.isOnBreak { return "On a break · switch to…" }
        if !quick.currentLabel.isEmpty { return "\(quick.currentLabel) now · switch to…" }
        return "Start…"
    }

    private func run(_ item: Item) {
        if !correcting, item.title == "Wrong?" {
            correcting = true
            query = ""
            return
        }
        run(item.run)
    }

    private func run(_ action: @escaping () -> Void) {
        dismiss()
        action()
    }

    private func row(_ item: Item, selected: Bool) -> some View {
        HStack(spacing: 12) {
            ZStack {
                if let c = item.color { Circle().fill(c).frame(width: 12, height: 12) }
                if let icon = item.icon, item.color == nil {
                    Image(systemName: icon).font(.system(size: 13)).foregroundStyle(Color.secondaryText)
                }
            }
            .frame(width: 20)
            Text(item.title).font(.system(size: 15, weight: item.current ? .semibold : .regular))
            if !item.detail.isEmpty {
                Text(item.detail).font(.system(size: 13)).foregroundStyle(Color.secondaryText)
            }
            if item.current { Text("now").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText) }
            Spacer()
            Text(item.hint).font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.secondaryText)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? Color.primary.opacity(0.1) : .clear))
        .contentShape(Rectangle())
    }
}

private struct FloatingPanelGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
        }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

final class FocusAppDelegate: NSObject, NSApplicationDelegate {
    static var onReopen: (() -> Void)?
    static var onOpenSection: ((DashboardDestination) -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        installMainMenu()
        // SwiftUI's MenuBarExtra-only scene may populate the default menu on the next turn.
        DispatchQueue.main.async { [weak self] in self?.installMainMenu() }
        // Clear any lingering notifications from the removed Adderall check-in module.
        UNUserNotificationCenter.current().getPendingNotificationRequests { requests in
            let stale = requests.map(\.identifier).filter { $0.hasPrefix("adderall-checkin-") }
            if !stale.isEmpty { UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: stale) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        let mainOpen = sender.windows.contains { $0.frameAutosaveName == "FocusMainWindow" && $0.isVisible && !$0.isMiniaturized }
        if !flag || !mainOpen { Self.onReopen?() }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { QuickSwitch.shared?.handle(url: url) }
    }

    private func installMainMenu() {
        let mainMenu = NSApp.mainMenu ?? NSMenu()
        if mainMenu.items.isEmpty {
            let appItem = NSMenuItem()
            let appMenu = NSMenu(title: "Focus")
            appMenu.addItem(withTitle: "Open Focus", action: #selector(menuOpenMain), keyEquivalent: "0")
                .target = self
            appMenu.addItem(withTitle: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
                .target = self
            appMenu.addItem(.separator())
            appMenu.addItem(withTitle: "Hide Focus", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
            appMenu.addItem(withTitle: "Quit Focus", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            appItem.submenu = appMenu
            mainMenu.addItem(appItem)

            let editItem = NSMenuItem()
            let editMenu = NSMenu(title: "Edit")
            editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
            editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
            editMenu.addItem(.separator())
            editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
            editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
            editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
            editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
            editItem.submenu = editMenu
            mainMenu.addItem(editItem)
        }

        if let appMenu = mainMenu.items.first?.submenu,
           appMenu.item(withTitle: "Settings…") == nil {
            let openItem = NSMenuItem(title: "Open Focus", action: #selector(menuOpenMain), keyEquivalent: "0")
            openItem.target = self
            let settingsItem = NSMenuItem(title: "Settings…", action: #selector(menuOpenSettings), keyEquivalent: ",")
            settingsItem.target = self
            let insertAt = min(1, appMenu.items.count)
            appMenu.insertItem(NSMenuItem.separator(), at: insertAt)
            appMenu.insertItem(settingsItem, at: insertAt)
            appMenu.insertItem(openItem, at: insertAt)
        }

        if mainMenu.item(withTitle: "Navigate") == nil {
            let navItem = NSMenuItem(title: "Navigate", action: nil, keyEquivalent: "")
            let navMenu = NSMenu(title: "Navigate")
            let pairs: [(String, Selector, String)] = [
                ("Today", #selector(menuNavDay), "1"),
                ("Week", #selector(menuNavWeek), "2"),
                ("Circle", #selector(menuNavCircle), "3"),
                ("Courses", #selector(menuNavCourses), "4"),
                ("Interview Prep", #selector(menuNavPrep), "5"),
                ("Recruiting", #selector(menuNavRecruiting), "6"),
                ("Insights", #selector(menuNavInsights), "7"),
                ("Reading List", #selector(menuNavReader), "8"),
                ("Notes", #selector(menuNavNotes), "9"),
            ]
            for (title, sel, key) in pairs {
                let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
                item.target = self
                navMenu.addItem(item)
            }
            navItem.submenu = navMenu
            mainMenu.addItem(navItem)
        }

        if mainMenu.item(withTitle: "Window") == nil {
            let winItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
            let winMenu = NSMenu(title: "Window")
            winMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            winMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
            winItem.submenu = winMenu
            mainMenu.addItem(winItem)
            NSApp.windowsMenu = winMenu
        }

        NSApp.mainMenu = mainMenu
    }

    @objc private func menuOpenMain() { Self.onReopen?() }
    @objc private func menuOpenSettings() { Self.onOpenSection?(.settings) }
    @objc private func menuNavDay() { Self.onOpenSection?(.day) }
    @objc private func menuNavWeek() { Self.onOpenSection?(.week) }
    @objc private func menuNavCircle() { Self.onOpenSection?(.circle) }
    @objc private func menuNavCourses() { Self.onOpenSection?(.courses) }
    @objc private func menuNavPrep() { Self.onOpenSection?(.prep) }
    @objc private func menuNavRecruiting() { Self.onOpenSection?(.recruiting) }
    @objc private func menuNavInsights() { Self.onOpenSection?(.insights) }
    @objc private func menuNavReader() { Self.onOpenSection?(.reader) }
    @objc private func menuNavNotes() { Self.onOpenSection?(.notes) }
}
