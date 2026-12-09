import AppKit
import Combine
import FocusCore
import SwiftData
import SwiftUI

// MARK: - Window controller & shared navigation

enum DashboardDestination: String, CaseIterable, Identifiable {
    case day = "Today"
    case week = "Week"
    case circle = "Circle"
    case courses = "Courses"
    case prep = "Interview Prep"
    case recruiting = "Recruiting"
    case insights = "Insights"
    case reader = "Reading List"
    case notes = "Notes"
    #if FOCUS_LOCAL
    case words = "Words"
    #endif
    case settings = "Settings"

    static let coreItems: [DashboardDestination] = [.day, .week, .circle, .courses, .prep, .recruiting, .insights]
    static var workspaceItems: [DashboardDestination] {
        #if FOCUS_LOCAL
        LocalFeatures.isEnabled ? [.reader, .notes, .words] : [.reader, .notes]
        #else
        [.reader, .notes]
        #endif
    }

    var requiredModule: FocusModule? {
        switch self {
        case .courses: .courses
        case .prep: .interviewPrep
        case .recruiting: .recruiting
        case .reader: .reader
        case .notes: .notes
        #if FOCUS_LOCAL
        case .words: nil
        #endif
        case .day, .week, .circle, .insights, .settings: nil
        }
    }

    /// Old names still open the page that replaced them.
    init?(name: String) {
        switch name {
        case "Day", "Today", "Review", "Ask", "Ask Focus", "Coach": self = .day
        case "Week", "Trends": self = .week
        case "Circle", "Friends", "Social", "Pods": self = .circle
        case "Courses", "Classes", "Finals": self = .courses
        case "Prep", "Interview Prep": self = .prep
        case "Recruiting", "Jobs", "Pipeline": self = .recruiting
        case "Insights", "Goals": self = .insights
        case "Reader", "Reading List": self = .reader
        case "Notes", "Scratchpad": self = .notes
        #if FOCUS_LOCAL
        case "Words", "Vocab", "Vocabulary": self = .words
        #endif
        case "Settings": self = .settings
        default: return nil
        }
    }

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .day: "calendar.day.timeline.left"
        case .week: "calendar"
        case .circle: "person.2.fill"
        case .courses: "books.vertical"
        case .prep: "chevron.left.forwardslash.chevron.right"
        case .recruiting: "briefcase"
        case .insights: "chart.line.uptrend.xyaxis"
        case .reader: "book"
        case .notes: "square.and.pencil"
        #if FOCUS_LOCAL
        case .words: "character.book.closed"
        #endif
        case .settings: "gearshape"
        }
    }

    var help: String {
        switch self {
        case .day: "Today's calendar, live synthesis, timer log, and quick fixes"
        case .week: "Last 7 days: focus rhythm, courses, exams, and goals"
        case .circle: "Ambient co-presence Pods, live desks, Focus Together sprints, and weekly competitions"
        case .courses: "Course pages, semester shaky notebook, and finals drills"
        case .prep: "Daily 1–2h interview prep hub across SWE, Quant, and ML"
        case .recruiting: "Recruiting pipeline, targets, OAs, and interviews"
        case .insights: "Goals, distraction-free focus stretches, AI usage, and accuracy"
        case .reader: "Saved articles, arXiv papers, PDFs, and highlights"
        case .notes: "Quick distraction dump and scratchpad"
        #if FOCUS_LOCAL
        case .words: "Local-only active vocabulary trainer (library, retrieval drills, 60s talk)"
        #endif
        case .settings: "Workspace modules, timer, screen tracking, and sync"
        }
    }
}

final class DashboardNavigation: ObservableObject {
    @Published var isVisible = true
    @Published var destination: DashboardDestination
    @Published var selectedCourseCode: String? = nil

    init(destination: DashboardDestination = .day) {
        self.destination = destination
    }
}

class DashboardWindowController: NSObject, ObservableObject, NSWindowDelegate {
    private var window: NSWindow?
    let navigation = DashboardNavigation()

    func open(container: ModelContainer,
              sessionStore: SessionStore, problemStore: ProblemStore, homeworkStore: HomeworkStore,
              settings: AppSettings, dayStore: DayStore, timerManager: TimerManager,
              browserStore: BrowserStore, prepStore: PrepStore, scratchStore: ScratchStore,
              recallStore: RecallStore? = nil,
              section: DashboardDestination? = nil,
              openZetamac: @escaping () -> Void = {},
              openReview: @escaping () -> Void = {},
              openOnboarding: (() -> Void)? = nil) {
        if let section { navigation.destination = section }
        if let w = window {
            navigation.isVisible = true
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        navigation.isVisible = true
        let view = DashboardView(
            sessionStore: sessionStore, problemStore: problemStore, homeworkStore: homeworkStore,
            settings: settings, dayStore: dayStore, timerManager: timerManager,
            browserStore: browserStore, prepStore: prepStore, scratchStore: scratchStore,
            recallStore: recallStore,
            navigation: navigation,
            openZetamac: openZetamac,
            openReview: openReview, openOnboarding: openOnboarding
        )
        .modelContainer(container)
        let w = Self.makeWindow(rootView: view, autosave: true)
        w.delegate = self
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }

    /// Hosts the SwiftUI dashboard inside a frame-pinned AppKit container with
    /// `NSHostingController.sizingOptions = []`, preventing macOS 26 SwiftUI
    /// layout passes from overriding `NSWindow` bounds or overflowing top/bottom.
    private final class PinnedContentController: NSViewController {
        private let child: NSViewController
        init(child: NSViewController) {
            self.child = child
            super.init(nibName: nil, bundle: nil)
        }
        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
        override func loadView() {
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 1240, height: 840))
            container.clipsToBounds = true
            addChild(child)
            child.view.translatesAutoresizingMaskIntoConstraints = true
            child.view.autoresizingMask = [.width, .height]
            child.view.frame = container.bounds
            container.addSubview(child.view)
            self.view = container
        }
    }

    static func makeWindow<V: View>(rootView: V, autosave: Bool = true) -> NSWindow {
        let vc = NSHostingController(rootView: rootView)
        vc.sizingOptions = []
        let container = PinnedContentController(child: vc)
        let w = NSWindow(contentViewController: container)
        w.title = "Focus"
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.setContentSize(NSSize(width: 1240, height: 840))
        w.minSize = NSSize(width: 900, height: 600)
        w.isReleasedWhenClosed = false
        if autosave {
            w.setFrameAutosaveName("FocusMainWindow")
            if !w.setFrameUsingName("FocusMainWindow") {
                w.center()
            } else if let visible = w.screen?.visibleFrame {
                var frame = w.frame
                frame.size.width = min(max(frame.size.width, 900), visible.width)
                frame.size.height = min(max(frame.size.height, 600), visible.height)
                frame.origin.x = min(max(frame.origin.x, visible.minX), visible.maxX - frame.size.width)
                frame.origin.y = min(max(frame.origin.y, visible.minY), visible.maxY - frame.size.height)
                if frame != w.frame { w.setFrame(frame, display: true) }
            }
        } else {
            w.center()
        }
        return w
    }

    func windowWillClose(_ notification: Notification) {
        navigation.isVisible = false
        ReaderStore.shared.flush()
    }

    @MainActor
    static func debugWindowsJSON() -> [[String: Any]] {
        func rect(_ r: NSRect) -> String {
            String(format: "(%.1f, %.1f, %.1f, %.1f)", r.origin.x, r.origin.y, r.size.width, r.size.height)
        }
        func dumpView(_ v: NSView, depth: Int) -> [String: Any] {
            var info: [String: Any] = [
                "class": String(describing: type(of: v)),
                "frame": rect(v.frame),
                "bounds": rect(v.bounds),
                "clips": v.clipsToBounds,
                "tamic": v.translatesAutoresizingMaskIntoConstraints,
                "fitting": String(format: "%.1fx%.1f", v.fittingSize.width, v.fittingSize.height),
                "intrinsic": String(format: "%.1fx%.1f", v.intrinsicContentSize.width, v.intrinsicContentSize.height),
            ]
            if depth < 8 && !v.subviews.isEmpty {
                info["subviews"] = v.subviews.map { dumpView($0, depth: depth + 1) }
            }
            return info
        }
        return NSApp.windows.filter { $0.isVisible || $0.title == "Focus" }.map { w in
            var row: [String: Any] = [
                "number": w.windowNumber,
                "title": w.title,
                "visible": w.isVisible,
                "autosave": w.frameAutosaveName,
                "frame": rect(w.frame),
                "contentLayoutRect": rect(w.contentLayoutRect),
                "screen": w.screen.map { rect($0.frame) } ?? "none",
                "visibleScreen": w.screen.map { rect($0.visibleFrame) } ?? "none",
                "vc": w.contentViewController.map { String(describing: type(of: $0)) } ?? "none",
            ]
            if let cv = w.contentView {
                row["contentView"] = dumpView(cv, depth: 0)
            }
            return row
        }
    }
}

// MARK: - Shared log event type

private struct DayEvent: Identifiable {
    enum Kind {
        case focus(WorkSession)
        case breakSession(WorkSession)
        case problem(ProblemEntry)
        case inProgressFocus(start: Date, elapsedMinutes: Double, label: String?)
        case inProgressBreak(start: Date, elapsedMinutes: Double)
    }
    let id: String
    let time: Date
    let kind: Kind
}

// MARK: - Shared formatters

private func fmtMins(_ m: Double) -> String {
    durationText(minutes: m)
}

private func fmtHours(_ h: Double) -> String {
    h >= 1 ? String(format: "%.1fh", h) : "\(Int(h * 60))m"
}

private struct DayChange: Identifiable {
    let id = UUID()
    let text: String
    let undos: [SessionStore.ReviewUndo]
}

private final class DashboardLiveState: ObservableObject {
    struct Snapshot {
        var work: WorkSession?
        var rest: WorkSession?
        var label = ""
        var isActive = false
        var isOnBreak = false
        var runningStart: Date?
    }

    private struct Identity: Equatable {
        let isActive: Bool
        let isRunning: Bool
        let isOnBreak: Bool
        let label: String
        let start: Date?
        let pause: Date?
        let breakKinds: [BreakKind]
    }

    @Published private(set) var snapshot = Snapshot()
    private var identity: Identity?
    private var lastRefresh = Date.distantPast
    private weak var timer: TimerManager?
    private var subscription: AnyCancellable?
    private var visible = true

    init(timer: TimerManager) {
        self.timer = timer
        refresh(timer)
        attach(timer)
    }

    func setVisible(_ isVisible: Bool) {
        guard visible != isVisible else { return }
        visible = isVisible
        if isVisible, let timer {
            lastRefresh = .distantPast
            refresh(timer)
            attach(timer)
        } else {
            subscription?.cancel()
            subscription = nil
        }
    }

    private func attach(_ timer: TimerManager) {
        subscription?.cancel()
        // Timer publishes before mutation; receive on the next main-loop turn.
        subscription = timer.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self, weak timer] _ in
            guard let timer else { return }
            self?.refresh(timer)
        }
    }

    private func refresh(_ timer: TimerManager) {
        let next = Identity(isActive: timer.isActive, isRunning: timer.isRunning,
                            isOnBreak: timer.isOnBreak, label: timer.currentLabel,
                            start: timer.sessionStartTime, pause: timer.pauseStartedAt,
                            breakKinds: timer.currentBreakKinds)
        let now = Date()
        guard identity != next || (next.isActive && now.timeIntervalSince(lastRefresh) >= 30) else { return }
        identity = next
        lastRefresh = now
        snapshot = Snapshot(work: timer.currentInProgressSession, rest: timer.currentInProgressBreak,
                            label: timer.currentLabel, isActive: timer.isActive,
                            isOnBreak: timer.isOnBreak, runningStart: timer.sessionStartTime)
    }
}

private struct DashboardDayData {
    var work: [WorkSession] = []
    var breaks: [WorkSession] = []
    var overlappingSessions: [WorkSession] = []
    var reviewSessions: [WorkSession] = []
    var events: [DayEvent] = []
    var problemCount = 0
    var breakMinutes = 0.0

    init() {}

    init(day: Date, sessions: [WorkSession], problems: [ProblemEntry]) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        let reviewStart = calendar.date(byAdding: .day, value: -13, to: start)!
        for session in sessions {
            if session.startTime < end && session.startTime.addingTimeInterval(session.durationMinutes * 60) > reviewStart {
                reviewSessions.append(session)
            }
            if session.startTime < end && session.startTime.addingTimeInterval(session.durationMinutes * 60) > start {
                overlappingSessions.append(session)
            }
            guard session.startTime >= start && session.startTime < end else { continue }
            if session.type == .work {
                work.append(session)
                events.append(DayEvent(id: session.id.uuidString, time: session.startTime, kind: .focus(session)))
            } else {
                breaks.append(session)
                breakMinutes += session.durationMinutes
                events.append(DayEvent(id: session.id.uuidString + "-b", time: session.startTime, kind: .breakSession(session)))
            }
        }
        for problem in problems where problem.date >= start && problem.date < end {
            problemCount += 1
            events.append(DayEvent(id: problem.id.uuidString, time: problem.date, kind: .problem(problem)))
        }
        events.sort { $0.time > $1.time }
    }
}

// MARK: - Dashboard

struct DashboardView: View {
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var problemStore: ProblemStore
    @ObservedObject var homeworkStore: HomeworkStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var dayStore: DayStore
    let timerManager: TimerManager
    private let screenWatcher = ScreenWatcher.shared
    @StateObject private var liveState: DashboardLiveState
    @ObservedObject var browserStore: BrowserStore
    @ObservedObject var prepStore: PrepStore
    @ObservedObject var scratchStore: ScratchStore
    var recallStore: RecallStore? = nil
    @ObservedObject private var navigation: DashboardNavigation
    @ObservedObject private var readerStore = ReaderStore.shared
    @ObservedObject private var courseHub = CourseHubStore.shared
    @ObservedObject private var recruiting = RecruitingStore.shared
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared
    @ObservedObject private var socialStore = SocialStore.shared
    @ObservedObject private var updater = AppUpdater.shared
    #if FOCUS_LOCAL
    @ObservedObject private var wordsStore = WordsStore.shared
    #endif
    let openZetamac: () -> Void
    let openReview: () -> Void
    let openOnboarding: (() -> Void)?

    @StateObject private var dayModel = DayStoryModel()
    @State private var lastChange: DayChange?
    @State private var showTrackedLog = false
    @State private var showTimeline = false
    @State private var showAllTime = false
    @State private var showAccuracy = false
    @State private var dayData = DashboardDayData()
    @State private var editingEvent: DayEvent? = nil
    @State private var selectedDay: Date = Calendar.current.startOfDay(for: Date())
    @State private var reviewTargetForDashboard: DayRecord? = nil
    @State private var showAskChatSheet = false
    @State private var askChatInitialPrompt: String? = nil
    @State private var showCategoryRulesSheet = false
    @State private var categoryRulesInitialTab: CategoryRulesSheet.Tab = .categories
    /// The gallery's pick, which shouldn't change the user's.
    @State private var layoutOverride: String?
    private var layout: String { layoutOverride ?? "calendar" }
    private let initialScroll: String?
    @State private var dayWhy: DayWhy.Report?
    @State private var whyTask: Task<Void, Never>?
    @State private var stripDays: [DayStripDay] = []

    init(sessionStore: SessionStore, problemStore: ProblemStore, homeworkStore: HomeworkStore,
         settings: AppSettings, dayStore: DayStore, timerManager: TimerManager, browserStore: BrowserStore,
         prepStore: PrepStore, scratchStore: ScratchStore,
         recallStore: RecallStore? = nil,
         navigation: DashboardNavigation? = nil,
         openZetamac: @escaping () -> Void = {},
         openReview: @escaping () -> Void = {},
         openOnboarding: (() -> Void)? = nil,
         initialDestination: String = "Today", initialDay: Date? = nil, initialLayout: String? = nil,
         initialScroll: String? = nil) {
        self.initialScroll = initialScroll
        self.sessionStore = sessionStore
        self.problemStore = problemStore
        self.homeworkStore = homeworkStore
        self.settings = settings
        self.dayStore = dayStore
        self.timerManager = timerManager
        self.browserStore = browserStore
        self.prepStore = prepStore
        self.scratchStore = scratchStore
        self.recallStore = recallStore
        self.openZetamac = openZetamac
        self.openReview = openReview
        self.openOnboarding = openOnboarding
        let nav = navigation ?? DashboardNavigation(destination: DashboardDestination(name: initialDestination) ?? .day)
        self._navigation = ObservedObject(wrappedValue: nav)
        if let initialDay { _selectedDay = State(initialValue: Calendar.current.startOfDay(for: initialDay)) }
        _layoutOverride = State(initialValue: initialLayout)
        _liveState = StateObject(wrappedValue: DashboardLiveState(timer: timerManager))
    }

    private var destination: DashboardDestination {
        get { navigation.destination }
        nonmutating set { navigation.destination = newValue }
    }

    private let red   = Color(red: 0.96, green: 0.36, blue: 0.36)
    private let blue  = Color(red: 0.27, green: 0.62, blue: 0.83)
    private let green = Color(red: 0.25, green: 0.72, blue: 0.53)
    private let amber = Color(red: 0.98, green: 0.70, blue: 0.18)

    private var isSelectedDayToday: Bool { Calendar.current.isDateInToday(selectedDay) }

    /// The week card ends today unless an older day is picked, so clicking
    /// a row inside the week doesn't shift the week under the cursor.
    @State private var weekEndOverride: Date?
    private var weekEndDay: Date { weekEndOverride ?? Calendar.current.startOfDay(for: Date()) }

    private var selectedDayRecord: DayRecord? { dayStore.record(for: selectedDay) }

    private var selectedDayCommitmentText: String? {
        if let t = selectedDayRecord?.commitmentText, !t.isEmpty { return t }
        if isSelectedDayToday, !settings.todayCommitment.isEmpty { return settings.todayCommitment }
        return nil
    }

    @ViewBuilder
    private var selectedDayFulfillmentBadge: some View {
        if let rec = selectedDayRecord, (rec.commitmentText?.isEmpty == false) {
            switch rec.commitmentFulfilled {
            case .some(true):
                commitmentBadge(label: "Done", icon: "checkmark.seal.fill", color: green)
            case .some(false):
                commitmentBadge(label: "Missed", icon: "xmark.seal.fill", color: red)
            case .none:
                Button { reviewTargetForDashboard = rec } label: {
                    commitmentBadge(label: isSelectedDayToday ? "Check in" : "Review",
                                    icon: "questionmark.circle.fill", color: Color.orange)
                }
                .buttonStyle(.plainHit)
            }
        }
    }

    private func commitmentBadge(label: String, icon: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 12))
            Text(label).font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 12).frame(minHeight: 36)
        .background(Capsule().fill(color.opacity(0.12)))
    }

    private var selectedDayFocusSessions: [WorkSession] { dayData.work }
    private var selectedDayBreakSessions: [WorkSession] { dayData.breaks }
    private var selectedDayBreakMinutes: Double { dayData.breakMinutes }
    private var selectedDayProblemCount: Int { dayData.problemCount }

    private var selectedDayEvents: [DayEvent] {
        let calendar = Calendar.current
        var events = dayData.events
        guard isSelectedDayToday else { return events }
        if let live = liveState.snapshot.work, calendar.isDateInToday(live.startTime) {
            events.append(DayEvent(id: "in-progress", time: live.startTime,
                                  kind: .inProgressFocus(start: live.startTime,
                                                         elapsedMinutes: live.durationMinutes, label: live.label)))
        }
        if let live = liveState.snapshot.rest, calendar.isDateInToday(live.startTime) {
            events.append(DayEvent(id: "in-progress-break", time: live.startTime,
                                  kind: .inProgressBreak(start: live.startTime, elapsedMinutes: live.durationMinutes)))
        }
        return events.sorted { $0.time > $1.time }
    }

    private func refreshDayData(sessions: [WorkSession]? = nil, problems: [ProblemEntry]? = nil) {
        dayData = DashboardDayData(day: selectedDay, sessions: sessions ?? sessionStore.sessions,
                                   problems: problems ?? problemStore.problems)
        refreshStory()
    }

    private var focusCategories: Set<String> { Set(settings.tags.filter { !settings.lifeTags.contains($0) }) }

    private func refreshStory() {
        dayModel.refresh(day: selectedDay, sessions: dayData.overlappingSessions, live: selectedDayLiveSessions,
                         focus: focusCategories, categories: Set(settings.tags + ["Break", "Sleep"]))
        refreshWhy()
    }

    /// The two-week strip and, for a past day, why it was light against the four weeks before it.
    private func refreshWhy() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let back = cal.dateComponents([.day], from: selectedDay, to: today).day ?? 0
        let stripEnd = back < 14 ? today : cal.date(byAdding: .day, value: 6, to: selectedDay)!
        let stripStart = cal.date(byAdding: .day, value: -13, to: stripEnd)!
        let from = min(stripStart, cal.date(byAdding: .day, value: -29, to: selectedDay)!)
        let to = cal.date(byAdding: .day, value: 1, to: max(stripEnd, selectedDay))!
        let sessions = liveSessions.filter { $0.startTime < to && TimeIntegrity.end(of: $0) > from }
        stripDays = (0..<14).map { i in
            let d = cal.date(byAdding: .day, value: i, to: stripStart)!
            let e = cal.date(byAdding: .day, value: 1, to: d)!
            let minutes = sessions.filter(\.isFocus).reduce(0.0) {
                $0 + max(0, min(TimeIntegrity.end(of: $1), e).timeIntervalSince(max($1.startTime, d))) / 60
            }
            return DayStripDay(date: d, minutes: minutes)
        }
        whyTask?.cancel()
        guard !isSelectedDayToday else { dayWhy = nil; return }
        let targetDay = selectedDay
        let dayEnd = cal.date(byAdding: .day, value: 1, to: targetDay)!
        // Don't show "Why no focus" for past days before the user had any tracked history at all.
        let hasHistoryUpToDay = sessionStore.sessions.contains { $0.startTime < dayEnd }
        guard hasHistoryUpToDay else { dayWhy = nil; return }
        let tracked = sessions.map {
            DayStory.Tracked(start: $0.startTime, end: TimeIntegrity.end(of: $0),
                             label: $0.type == .work ? ($0.label ?? "Focus") : "Break")
        }
        let allSpans = screenWatcher.spans
        let allNotes = screenWatcher.activityNotes
        let ignored = Set(ScreenWatcher.userIgnored.keys)
        let away = PresenceMonitor.shared.spans(from: targetDay, to: dayEnd).map { DateInterval(start: $0.start, end: $0.end) }
        let focus = focusCategories.union(["Focus"])
        let goalMinutes = Double(settings.dailyGoal) * 60
        let now = Date()
        whyTask = Task {
            let report = await Task.detached(priority: .utility) {
                let windows = allSpans
                    .filter { $0.end > targetDay && $0.start < dayEnd && !ignored.contains($0.bundleID) }
                    .map { DayWhy.Window(start: $0.start, end: $0.end, app: $0.app, title: $0.title, category: $0.category) }
                let (screen, _) = ScreenWatcher.macScreen(spans: allSpans, notes: allNotes, ignored: ignored,
                                                          from: targetDay, to: min(dayEnd, now))
                return DayWhy.report(day: targetDay, now: now, tracked: tracked, focus: focus,
                                     goalMinutes: goalMinutes, screen: screen, windows: windows, away: away)
            }.value
            guard !Task.isCancelled else { return }
            dayWhy = report
        }
    }

    private var selectedDayFocusMinutes: Double {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: selectedDay)!
        return (dayData.overlappingSessions + selectedDayLiveSessions).filter(\.isFocus).reduce(0) { sum, s in
            sum + max(0, min(end, s.startTime.addingTimeInterval(s.durationMinutes * 60))
                .timeIntervalSince(max(selectedDay, s.startTime))) / 60
        }
    }

    /// Past time is repainted with Undo; time inside the running block goes
    /// through the timer, so a saved row never overlaps it.
    private func applyFix(_ fix: DayStory.Fix, _ label: String) {
        let range = "\(fix.start.formatted(date: .omitted, time: .shortened))–\(fix.running ? "now" : fix.end.formatted(date: .omitted, time: .shortened))"
        perform([.log(start: fix.start, end: fix.running ? Date() : fix.end, label: label)], "Logged \(range) as \(label).")
    }

    /// Past time is repainted with Undo; time inside the running block goes
    /// through the timer, so a saved row never overlaps it, and is never cleared.
    private func perform(_ edits: [DayEdit], _ text: String) {
        let runningStart = liveState.snapshot.isActive ? liveState.snapshot.runningStart : nil
        let now = Date()
        var undos: [SessionStore.ReviewUndo] = []
        var failed = false
        for e in edits {
            switch e {
            case .log(let start, let end, let label):
                let saved: String? = label == "Break" ? nil : label
                if let rs = runningStart, end > rs {
                    if rs.timeIntervalSince(start) >= 60 {
                        if let u = sessionStore.paintForReview(start: start, end: rs, label: saved) { undos.append(u) } else { failed = true }
                    }
                    if end >= now.addingTimeInterval(-60) {
                        timerManager.switchTo(label, at: max(start, rs))
                    } else {
                        timerManager.carveOut(from: max(start, rs), to: end, as: saved)
                    }
                } else if let u = sessionStore.paintForReview(start: start, end: end, label: saved) {
                    undos.append(u)
                } else {
                    failed = true
                }
            case .clear(let start, let end):
                let end = runningStart.map { min(end, $0) } ?? end
                guard end.timeIntervalSince(start) >= 60 else { continue }
                if let u = sessionStore.clearForReview(start: start, end: end) { undos.append(u) } else { failed = true }
            }
        }
        lastChange = DayChange(text: failed ? "Couldn't make all of that change. Try again." : text, undos: undos)
        refreshStory()
    }

    private func shiftSelectedDay(by days: Int) {
        if let next = Calendar.current.date(byAdding: .day, value: days, to: selectedDay) {
            let todayStart = Calendar.current.startOfDay(for: Date())
            selectedDay = min(Calendar.current.startOfDay(for: next), todayStart)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 228)
                .frame(maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.regularMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        )
                )
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.leading, 8)
                .padding(.vertical, 8)

            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 900, maxWidth: .infinity, minHeight: 600, maxHeight: .infinity)
        .onAppear {
            liveState.setVisible(navigation.isVisible)
            if navigation.isVisible { refreshDayData() }
        }
        .onChange(of: navigation.isVisible) { _, visible in
            liveState.setVisible(visible)
            if visible { refreshDayData() }
        }
        .task(id: navigation.isVisible) {
            guard navigation.isVisible else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, navigation.isVisible, isSelectedDayToday,
                      destination == .day || destination == .week else { continue }
                refreshStory()
            }
        }
        .onChange(of: liveState.snapshot.label) { _, _ in
            if navigation.isVisible && (destination == .day || destination == .week) { refreshStory() }
        }
        .onReceive(sessionStore.$sessions) {
            if navigation.isVisible { refreshDayData(sessions: $0) }
        }
        .onReceive(problemStore.$problems) {
            if navigation.isVisible { refreshDayData(problems: $0) }
        }
        .onChange(of: selectedDay) { _, day in
            refreshDayData()
            let calendar = Calendar.current
            let weekStart = calendar.date(byAdding: .day, value: -6, to: weekEndDay)!
            if day < weekStart || day > weekEndDay {
                weekEndOverride = calendar.isDateInToday(day) ? nil : day
            }
        }
        .sheet(item: $editingEvent) { event in
            EventEditSheet(
                event: event, settings: settings,
                sessionStore: sessionStore, problemStore: problemStore
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .showCommitmentReview)) { note in
            guard let id = note.object as? UUID,
                  let rec = dayStore.records.first(where: { $0.id == id }),
                  rec.commitmentFulfilled == nil else { return }
            selectedDay = rec.calendarDay
            reviewTargetForDashboard = rec
        }
        .sheet(item: $reviewTargetForDashboard) { day in
            CommitmentReviewView(
                dayStore: dayStore,
                day: day,
                isShowing: Binding(
                    get: { reviewTargetForDashboard != nil },
                    set: { if !$0 { reviewTargetForDashboard = nil } }
                )
            )
            .frame(width: 360, height: 320)
        }
        .sheet(isPresented: $showAskChatSheet) {
            CoachChatSheet(initialPrompt: askChatInitialPrompt)
        }
        .sheet(isPresented: $showCategoryRulesSheet) {
            CategoryRulesSheet(settings: settings, initialTab: categoryRulesInitialTab)
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            SidebarTimerCard(timer: timerManager, store: sessionStore, settings: settings)
                .padding(.horizontal, 12)
                .padding(.top, 12)
                .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let visibleCore = DashboardDestination.coreItems.filter { item in
                        item.requiredModule.map { profileStore.isEnabled($0) } ?? true
                    }
                    let visibleWorkspace = DashboardDestination.workspaceItems.filter { item in
                        item.requiredModule.map { profileStore.isEnabled($0) } ?? true
                    }
                    sidebarSection("Focus", items: visibleCore)
                    if !visibleWorkspace.isEmpty {
                        sidebarSection("Workspace", items: visibleWorkspace)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }

            Divider().opacity(0.5)

            VStack(spacing: 4) {
                if updater.isUpdaterAllowed, let update = updater.availableUpdate, !liveState.snapshot.isActive, !updater.canAutoInstall {
                    Button {
                        Task { await updater.installAvailableUpdate() }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.good)
                                .frame(width: 18)
                            Text(updater.installing ? "Updating…" : "Update to \(update.version)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.good.opacity(0.12)))
                    }
                    .buttonStyle(.plainHit)
                    .disabled(updater.installing)
                }
                sidebarRow(.settings)
                let showMathSprint = profileStore.isEnabled(.interviewPrep)
                HStack(spacing: 6) {
                    Menu {
                        if Coach.client != nil {
                            Button {
                                askChatInitialPrompt = nil
                                showAskChatSheet = true
                            } label: { Label("Ask Focus…", systemImage: "bubble.left.and.text.bubble.right") }
                        }
                        if showMathSprint {
                            Button { openZetamac() } label: { Label("Math Sprint", systemImage: "plus.forwardslash.minus") }
                        }
                        Button { openReview() } label: { Label("End of Day Review", systemImage: "moon") }
                        Divider()
                        Button {
                            categoryRulesInitialTab = .categories
                            showCategoryRulesSheet = true
                        } label: { Label("Categories, Classes & Rules…", systemImage: "slider.horizontal.3") }
                        Button {
                            categoryRulesInitialTab = .diagnostics
                            showCategoryRulesSheet = true
                        } label: { Label("Report an Issue…", systemImage: "ladybug") }
                    } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "ellipsis.circle")
                                    .font(.system(size: 13, weight: .medium))
                                    .frame(width: 18)
                                Text("More tools")
                                    .font(.system(size: 13, weight: .medium))
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .contentShape(Rectangle())
                        }
                        .menuStyle(.button)
                        .buttonStyle(.plainHit)
                        .menuIndicator(.hidden)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
    }

    private func sidebarSection(_ title: String, items: [DashboardDestination]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 10)
                .padding(.bottom, 3)
            ForEach(items) { item in
                sidebarRow(item)
            }
        }
    }

    private func openAskPrompt(_ prompt: String, context: String?) {
        var text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if let ctx = context?.trimmingCharacters(in: .whitespacesAndNewlines), !ctx.isEmpty {
            text += "\n\nContext:\n\(ctx)"
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        AutopilotToast.shared.showNotice(
            title: "Copied prompt for Agent",
            detail: "Paste into Antigravity or Claude (connected via focus-coach MCP)",
            accent: accent
        )
    }

    private func sidebarBadge(for item: DashboardDestination) -> (text: String, color: Color)? {
        switch item {
        case .circle:
            if socialStore.activeCoop != nil {
                return ("2× live", Color.orange)
            }
            let live = socialStore.liveFocusingFriendsCount
            if live > 0 { return ("\(live) live", Color.good) }
            let unread = socialStore.mailbox.unreadCount
            if unread > 0 && !socialStore.isUserFocusing { return ("\(unread) new", accent) }
            return nil
        case .courses:
            if let soon = courseHub.courses.compactMap(\.daysUntilExam).min(), soon <= 14 {
                return ("\(soon)d", soon <= 4 ? Color.attention : Color.secondaryText)
            }
            let shaky = courseHub.totalOpenShaky
            return shaky > 0 ? ("\(shaky) shaky", Color.secondaryText) : nil
        case .prep:
            if let r = prepStore.state.running {
                return (PrepClock.format(r.elapsed(at: prepStore.now)), r.track.color)
            }
            if let m = prepStore.activeMock, m.finishedAt == nil {
                return ("Mock", Color.accentColor)
            }
            if let active = prepStore.activeTargetList {
                let p = prepStore.targetProgress(for: active)
                if let d = p.daysUntilInterview, d >= 0 {
                    let dayLabel = d == 0 ? "today" : "\(d)d"
                    return ("\(dayLabel) · \(p.tier1BasesCold)/\(p.tier1Total)", active.track.color)
                }
                return ("\(p.tier1BasesCold)/\(p.tier1Total)", active.track.color)
            }
            let due = prepStore.dueQueue.count
            if due > 0 { return ("\(due) due", Color.attention) }
            let mins = prepStore.todayPrepMinutes
            if mins >= 1 { return (PrepClock.minutesLabel(mins), Color.secondaryText) }
            return nil
        case .recruiting:
            let st = recruiting.stats
            if st.interviewing > 0 { return ("\(st.interviewing) active", Color.good) }
            if st.targets > 0 { return ("\(st.targets) queue", Color.secondaryText) }
            return nil
        case .reader:
            return readerStore.inboxCount > 0 ? ("\(readerStore.inboxCount)", Color.secondaryText) : nil
        case .notes:
            let count = scratchStore.items.filter { !$0.isChecked }.count
            return count > 0 ? ("\(count)", Color.secondaryText) : nil
        #if FOCUS_LOCAL
        case .words:
            let due = wordsStore.dueWords.count
            if due > 0 { return ("\(due) due", Color.secondaryText) }
            let total = wordsStore.words.count
            return total > 0 ? ("\(total)", Color.secondaryText) : nil
        #endif
        default:
            return nil
        }
    }

    private func sidebarRow(_ item: DashboardDestination) -> some View {
        let selected = destination == item
        return Button { destination = item } label: {
            HStack(spacing: 8) {
                Image(systemName: item.symbol)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? accent : Color.secondaryText)
                    .frame(width: 18)
                Text(item.rawValue)
                    .font(.system(size: 13, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.82))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge = sidebarBadge(for: item) {
                    Text(badge.text)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(badge.color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(badge.color.opacity(0.12)))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.14))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHit)
        .help(item.help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Detail pane

    @ViewBuilder
    private var detailContent: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()
                .overlay(alignment: .topLeading) {
                    LinearGradient(colors: [accent.opacity(0.06), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 300)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

            switch destination {
            case .day, .week:
                VStack(spacing: 0) {
                    dateHeaderBar
                        .padding(.horizontal, 28)
                        .padding(.top, 16)
                        .padding(.bottom, 14)
                    HStack(spacing: 0) {
                        rightPanel
                        if showTrackedLog && (layout == "classic" || destination == .week) {
                            Divider()
                            leftPanel.frame(width: 280)
                                .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                        }
                    }
                }
            case .circle:
                CircleView(timer: timerManager, settings: settings)
            case .courses:
                CoursesView(timerManager: timerManager, recallStore: recallStore,
                            initialCourseCode: navigation.selectedCourseCode,
                            openAsk: openAskPrompt)
            case .prep:
                PrepHubView(store: prepStore, settings: settings, openZetamac: openZetamac, openAsk: openAskPrompt)
            case .recruiting:
                RecruitingView(timerManager: timerManager, openPrep: { destination = .prep }, openAsk: openAskPrompt)
            case .insights:
                ScrollView {
                    InsightsContent(embedded: false)
                        .frame(maxWidth: 1040, alignment: .leading)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 32)
                        .padding(.vertical, 24)
                }
            case .reader:
                ReaderView(embedded: true, openAsk: openAskPrompt)
                    .onAppear { ReaderStore.shared.fetchMissing() }
            case .notes:
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notes").font(.system(size: 24, weight: .semibold))
                        Text("Quick distraction capture — dump stray thoughts here and review on breaks.")
                            .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
                    }
                    .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 14)
                    Divider().opacity(0.5)
                    ScratchpadView(store: scratchStore)
                        .frame(maxWidth: 700)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(.top, 8)
                }
            #if FOCUS_LOCAL
            case .words:
                WordsHubView()
            #endif
            case .settings:
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Settings").font(.system(size: 24, weight: .semibold))
                        Text("Timer, screen tracking, Circle, and optional add-ons.")
                            .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
                    }
                    .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 10)
                    Divider().opacity(0.5)
                    SettingsView(settings: settings, timer: timerManager, store: sessionStore,
                                 prep: prepStore, openOnboarding: openOnboarding)
                        .frame(maxWidth: 720)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private var accent: Color {
        let snapshot = liveState.snapshot
        guard snapshot.isActive else { return .accentColor }
        return snapshot.isOnBreak ? TimerView.breakBlue : categoryColor(snapshot.label)
    }

    private var weekRangeText: String {
        let start = Calendar.current.date(byAdding: .day, value: -6, to: weekEndDay)!
        return "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(weekEndDay.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private var dateHeaderBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(destination == .week ? (Calendar.current.isDateInToday(weekEndDay) ? "This week" : "Week")
                     : isSelectedDayToday ? "Today" : selectedDay.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 26, weight: .semibold))
                Text(destination == .week ? "\(weekRangeText) · 7-day breakdown, sleep, and focus rhythm"
                     : isSelectedDayToday ? "\(selectedDay.formatted(.dateTime.weekday(.wide).month(.wide).day())) · Automatic timeline of your work, email, leisure & sleep"
                     : selectedDay.formatted(.dateTime.month(.wide).day().year()))
                    .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: 16)
            HStack(spacing: 0) {
                if !isSelectedDayToday {
                    Button("Today") { selectedDay = Calendar.current.startOfDay(for: Date()) }
                        .buttonStyle(.plainHit)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 12).frame(height: 36)
                        .help("Jump back to today")
                    Divider().frame(height: 20).padding(.horizontal, 2)
                }
                dayNavButton(systemImage: "chevron.left") { shiftSelectedDay(by: -1) }
                dayNavButton(systemImage: "chevron.right", disabled: isSelectedDayToday) { shiftSelectedDay(by: 1) }
                if destination == .day {
                    Divider().frame(height: 20).padding(.horizontal, 4)
                    Button { openReview() } label: {
                        Label("Review day", systemImage: "moon")
                            .font(.system(size: 12.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .foregroundStyle(Color.primary)
                    }
                    .buttonStyle(.plainHit)
                    .help("End-of-day review: fill gaps and check your categories")
                }
                if layout == "classic" || destination == .week {
                    Divider().frame(height: 20).padding(.horizontal, 4)
                    Button { showTrackedLog.toggle() } label: {
                        Label("Tracked log", systemImage: "sidebar.right")
                            .font(.system(size: 13, weight: .medium)).padding(.horizontal, 10).frame(height: 36)
                            .foregroundStyle(showTrackedLog ? Color.primary : .secondaryText)
                    }
                    .buttonStyle(.plainHit)
                    .help("Show or hide your tracked log")
                    .accessibilityLabel("Show or hide your tracked log")
                }
            }
            .padding(4)
            .modifier(FloatingGlass())
        }
    }

    // MARK: - Left: Selected day's log

    private var leftPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tracked log").font(.system(size: 15, weight: .semibold))
                Text("Your timer sessions and logged problems")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                if let rec = selectedDayRecord, let start = rec.dayStart {
                    HStack(spacing: 3) {
                        Text("Started \(start.formatted(date: .omitted, time: .shortened))")
                        if let end = rec.dayEnd {
                            Text("· ended \(end.formatted(date: .omitted, time: .shortened))")
                        }
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                }
                if let commitText = selectedDayCommitmentText {
                    HStack(alignment: .top, spacing: 6) {
                        Text("\u{201C}\(commitText)\u{201D}")
                            .font(.system(size: 12).italic())
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        Spacer(minLength: 4)
                        selectedDayFulfillmentBadge
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            let events = selectedDayEvents
            if events.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "moon.zzz")
                        .font(.system(size: 24))
                        .foregroundStyle(.tertiary)
                    Text(isSelectedDayToday ? "Nothing logged yet today" : "No activity logged")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(events) { event in
                            EventRow(event: event, onTap: { editingEvent = event })
                            Divider().padding(.leading, 54)
                        }
                    }
                }
            }

            Divider()
            HStack {
                Spacer()
                if selectedDayBreakMinutes >= 1 {
                    Label(fmtMins(selectedDayBreakMinutes), systemImage: "cup.and.saucer")
                        .font(.system(size: 12))
                        .foregroundStyle(blue)
                    Spacer()
                }
                Label("\(selectedDayProblemCount)", systemImage: "checkmark.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
    }

    private func dayNavButton(systemImage: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        let label = systemImage == "chevron.left" ? "Previous day" : "Next day"
        return Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .iconTarget(44)
        }
        .buttonStyle(.plainHit)
        // Reaches over the capsule's 4 pt rim, so the whole capsule clicks.
        .padding(-4)
        .disabled(disabled)
        .help(label)
        .accessibilityLabel(label)
    }

    private func dayHeaderString(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today · " + shortDate(d) }
        if cal.isDateInYesterday(d) { return "Yesterday · " + shortDate(d) }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    private func shortDate(_ d: Date) -> String {
        d.formatted(.dateTime.month(.abbreviated).day())
    }

    // MARK: - Right: Stats + insights

    private var liveBlocks: [WorkSession] {
        [liveState.snapshot.work, liveState.snapshot.rest].compactMap { $0 }
    }

    private var liveSessions: [WorkSession] {
        sessionStore.sessions + liveBlocks.map {
            WorkSession(id: $0.id, startTime: $0.startTime,
                        durationMinutes: Date().timeIntervalSince($0.startTime) / 60,
                        type: $0.type, label: $0.label)
        }
    }

    private var selectedDayLiveSessions: [WorkSession] {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: selectedDay)!
        return liveBlocks.filter {
            $0.startTime < end && Date() > selectedDay
        }.map {
            WorkSession(id: $0.id, startTime: $0.startTime,
                        durationMinutes: Date().timeIntervalSince($0.startTime) / 60,
                        type: $0.type, label: $0.label)
        }
    }

    private var selectedDaySessions: [WorkSession] {
        dayData.overlappingSessions + selectedDayLiveSessions
    }

    private var reviewSessions: [WorkSession] {
        dayData.reviewSessions + selectedDayLiveSessions
    }

    private var rightPanel: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch destination {
                    case .day: dayContent(proxy)
                    case .week: weekContent
                    default: EmptyView()
                    }
                }
                .frame(maxWidth: 1080)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
                .padding(.bottom, 28)
            }
            .onAppear {
                guard let initialScroll else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { proxy.scrollTo(initialScroll, anchor: .top) }
            }
        }
        .overlay(alignment: .bottom) {
            if let change = lastChange {
                changeBar(change)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
            }
        }
    }

    /// Floats at the bottom so the Undo is in reach wherever on the page the change was made.
    private func changeBar(_ change: DayChange) -> some View {
        HStack(spacing: 12) {
            Image(systemName: change.undos.isEmpty ? "exclamationmark.circle" : "checkmark.circle.fill")
                .foregroundStyle(change.undos.isEmpty ? Color.attention : Color.good)
            Text(change.text).font(.system(size: 13)).lineLimit(2)
            if !change.undos.isEmpty {
                Button("Undo") {
                    let ok = change.undos.reversed().allSatisfy { sessionStore.undoReview($0) }
                    lastChange = ok ? nil : DayChange(text: "Couldn't undo: the log changed since.", undos: [])
                    refreshStory()
                }
                .buttonStyle(.plainHit).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accentColor)
                .keyboardShortcut("z", modifiers: .command)
            }
            Button { lastChange = nil } label: { Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).iconTarget() }
                .buttonStyle(.plainHit).foregroundStyle(Color.secondaryText).help("Dismiss").accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 18).frame(minHeight: 44)
        .modifier(FloatingGlass())
        .frame(maxWidth: 620)
        .task(id: change.id) {
            try? await Task.sleep(for: .seconds(15))
            if lastChange?.id == change.id { lastChange = nil }
        }
    }

    @ViewBuilder
    private func dayContent(_ proxy: ScrollViewProxy) -> some View {
        if layout == "classic" {
            classicDayContent
        } else {
            if isSelectedDayToday && (profileStore.isEnabled(.strategist) || profileStore.isLegacyPersonalInstall) {
                LiveBriefingCard(sessionStore: sessionStore, settings: settings,
                                 timerManager: timerManager, openAsk: openAskPrompt)
            }
            DayCalendarPage(
                model: dayModel, settings: settings, day: selectedDay, focusMinutes: selectedDayFocusMinutes,
                goalHours: Double(settings.dailyGoal), categories: settings.tags + ["Break"],
                why: dayWhy, strip: stripDays,
                fixByTyping: fixByTyping,
                scrollTo: { id in withAnimation(.easeInOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) } },
                selectDay: { selectedDay = $0 },
                edit: perform,
                openCoach: {
                    if profileStore.isLegacyPersonalInstall {
                        openAskPrompt("Give me an honest briefing on today's Focus data and what I should work on next using focus_briefing.", context: nil)
                    } else {
                        askChatInitialPrompt = nil
                        showAskChatSheet = true
                    }
                },
                openReview: openReview,
                openCategoriesRules: { tab in
                    categoryRulesInitialTab = tab
                    showCategoryRulesSheet = true
                },
                prep: prepStore,
                openPrep: { destination = .prep })
            if isSelectedDayToday && (profileStore.isEnabled(.strategist) || profileStore.isLegacyPersonalInstall) {
                NextBlockSummary(day: selectedDay)
            }
            Button { showTimeline.toggle() } label: {
                let dayReadings = screenWatcher.activities(from: selectedDay, to: Calendar.current.date(byAdding: .day, value: 1, to: selectedDay)!).count
                HStack(spacing: 10) {
                    SectionTitle("Screen details",
                                 subtitle: dayReadings > 0
                                    ? "\(dayReadings) activity stretch\(dayReadings == 1 ? "" : "es") read on screen · live working context, evidence, and minute-by-minute timeline"
                                    : "Every screenshot's label, live working context, activity log, and minute-by-minute timeline")
                    Text(showTimeline ? "Hide" : "Show").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.accentColor)
                    Image(systemName: showTimeline ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.secondaryText)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plainHit)
            .accessibilityHint(showTimeline ? "Hides the screen details" : "Shows the screen details")
            if showTimeline {
                VStack(alignment: .leading, spacing: 24) {
                    ScreenTimelineSection(watcher: screenWatcher, day: selectedDay, sessions: reviewSessions)
                    ScreenActivitySection(watcher: screenWatcher, day: selectedDay, sessions: selectedDaySessions)
                    dayTimelineSection
                }
            }
        }
    }

    private var fixByTyping: AnyView? {
        guard isSelectedDayToday, #available(macOS 26.0, *) else { return nil }
        return AnyView(LogFixView(timer: timerManager, store: sessionStore, categories: settings.tags))
    }

    @ViewBuilder
    private var classicDayContent: some View {
        DayStoryPage(model: dayModel, day: selectedDay, focusMinutes: selectedDayFocusMinutes,
                     goalHours: Double(settings.dailyGoal), commitment: selectedDayCommitmentText,
                     categories: settings.tags + ["Break"], apply: applyFix,
                     openCoach: { openAskPrompt("Give me an honest briefing on today's Focus data and what I should work on next using focus_briefing.", context: nil) })
        if isSelectedDayToday { NextBlockSummary(day: selectedDay) }
        DisclosureGroup(isExpanded: $showTimeline) {
            if showTimeline {
                VStack(alignment: .leading, spacing: 24) {
                    ScreenTimelineSection(watcher: screenWatcher, day: selectedDay, sessions: reviewSessions)
                    ScreenActivitySection(watcher: screenWatcher, day: selectedDay, sessions: selectedDaySessions)
                    dayTimelineSection
                }
                .padding(.top, 12)
            }
        } label: {
            SectionTitle("What the screen saw, minute by minute",
                         subtitle: "Every screenshot's label, the activity log with its notes, and the editable day timeline")
        }
    }

    @ViewBuilder
    private var weekContent: some View {
        FocusHistorySection(sessions: liveSessions, goalHours: Double(settings.dailyGoal))
        WeekPage(endDay: weekEndDay, sessions: liveSessions, live: Set(liveBlocks.map(\.id)), problems: problemStore.problems,
                 focus: focusCategories, settings: settings, prep: prepStore, openPrep: { destination = .prep },
                 openCourse: { code in
                     navigation.selectedCourseCode = code
                     destination = .courses
                 },
                 onSelectDay: { selectedDay = $0; destination = .day })
        WhereTimeWentSection(store: sessionStore, settings: settings, live: liveBlocks,
                            endDay: weekEndDay, selectedDay: selectedDay,
                            onSelectDay: { selectedDay = $0; destination = .day })
        InsightsSection(watcher: screenWatcher, sessions: sessionStore.sessions)
        DisclosureGroup(isExpanded: $showAccuracy) {
            if showAccuracy {
                VStack(alignment: .leading, spacing: 24) {
                    TrustScorecardView(watcher: screenWatcher, day: selectedDay, sessions: reviewSessions)
                    ScreenReviewSection(
                        watcher: screenWatcher, day: selectedDay, sessions: reviewSessions,
                        runningStart: liveState.snapshot.isActive ? liveState.snapshot.runningStart : nil,
                        paint: { a, b, label in sessionStore.paint(start: a, end: b, label: label == "Break" ? nil : label) }
                    )
                }
                .padding(.top, 12)
            }
        } label: {
            SectionTitle("Tracking accuracy",
                         subtitle: "How often the screen's guesses matched your log, the cards it showed you, and stretches to review")
        }
        DisclosureGroup(isExpanded: $showAllTime) {
            if showAllTime {
                VStack(alignment: .leading, spacing: 24) {
                    DistractionSection(watcher: screenWatcher, day: selectedDay, sessions: reviewSessions)
                    weeklySection
                    focusSplitSection
                    heatmapSection
                    browserSection
                    lifetimeSection
                }
                .padding(.top, 12)
            }
        } label: {
            SectionTitle("Archive & lifetime",
                         subtitle: "14-day bars, focus split, 18-week heatmap, browsing, and lifetime totals")
        }
    }

    // MARK: - 18-week heatmap

    private var heatmapSection: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let earliest = cal.date(byAdding: .day, value: -(18 * 7 - 1), to: today)!
        let workSessions = sessionStore.sessions.filter { $0.isFocus && $0.startTime >= earliest }
        var minutesByDay: [Date: Double] = [:]
        for s in workSessions {
            let d = cal.startOfDay(for: s.startTime)
            minutesByDay[d, default: 0] += s.durationMinutes
        }
        let weekday = cal.component(.weekday, from: today)
        let mondayOffset = ((weekday + 5) % 7)
        let thisWeekMonday = cal.date(byAdding: .day, value: -mondayOffset, to: today)!
        let startDay = cal.date(byAdding: .weekOfYear, value: -17, to: thisWeekMonday)!
        let total = minutesByDay.values.reduce(0, +)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel("Activity, 18 weeks")
                Spacer()
                Text(fmtHours(total / 60.0))
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 2) {
                    ForEach(0..<18, id: \.self) { w in
                        VStack(spacing: 2) {
                            ForEach(0..<7, id: \.self) { d in
                                let day = cal.date(byAdding: .day, value: w * 7 + d, to: startDay)!
                                heatmapCell(minutes: minutesByDay[cal.startOfDay(for: day)] ?? 0,
                                            isFuture: day > Date())
                            }
                        }
                    }
                }
            }
            HStack(spacing: 4) {
                Text("Less").font(.system(size: 9)).foregroundStyle(.tertiary)
                ForEach([0.0, 60.0, 120.0, 200.0, 320.0], id: \.self) { m in
                    heatmapSwatch(minutes: m)
                }
                Text("More").font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func heatmapCell(minutes: Double, isFuture: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(isFuture ? Color.gray.opacity(0.05) : heatmapColor(minutes))
            .frame(width: 11, height: 11)
    }
    private func heatmapSwatch(minutes: Double) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(heatmapColor(minutes))
            .frame(width: 9, height: 9)
    }
    private func heatmapColor(_ minutes: Double) -> Color {
        if minutes <= 0 { return Color.gray.opacity(0.18) }
        switch minutes {
        case ..<30:   return red.opacity(0.22)
        case ..<90:   return red.opacity(0.40)
        case ..<180:  return red.opacity(0.60)
        case ..<300:  return red.opacity(0.80)
        default:      return red
        }
    }

    // MARK: - Day timeline

    private var dayTimelineSection: some View {
        let focus = selectedDayFocusSessions
        let breaks = selectedDayBreakSessions

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel("Day timeline")
                Spacer()
                Text(dayHeaderString(selectedDay))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            DayTimelineCanvas(
                day: selectedDay,
                focus: focus,
                breaks: breaks,
                livefocus: isSelectedDayToday ? liveState.snapshot.work : nil,
                liveBreak: isSelectedDayToday ? liveState.snapshot.rest : nil,
                red: red, blue: blue,
                tags: settings.tags,
                screen: screenWatcher.spans(from: Calendar.current.startOfDay(for: selectedDay),
                                            to: Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: selectedDay))!),
                onFill: { start, end, label in
                    sessionStore.addSession(WorkSession(
                        startTime: start, durationMinutes: end.timeIntervalSince(start) / 60,
                        type: label == nil ? .shortBreak : .work, label: label
                    ))
                }
            )
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: - Browser (Chrome extension)

    private var selectedDayFocusIntervals: [DateInterval] {
        var sessions = selectedDayFocusSessions.filter(\.isFocus)
        if isSelectedDayToday, let live = liveState.snapshot.work, live.isFocus { sessions.append(live) }
        return sessions.map { DateInterval(start: $0.startTime, duration: max(0, $0.durationMinutes * 60)) }
    }

    @ViewBuilder
    private var browserSection: some View {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: selectedDay)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: dayStart)!
        let blocks = browserStore.blocks(on: selectedDay)
        let daySpans = browserStore.spans(from: dayStart, to: dayEnd)
        let byDomain = browserStore.secondsByDomain(daySpans)
        let chromeMinutes = daySpans.reduce(0) { $0 + $1.seconds } / 60
        let focusSpans = browserStore.spans(within: selectedDayFocusIntervals)
        let focusByDomain = browserStore.secondsByDomain(focusSpans)
        let focusHours = selectedDayFocusIntervals.reduce(0) { $0 + $1.duration } / 3600
        let blockedSet = Set(settings.blockedSites.map(SiteBlocker.cleanDomain))

        if !blocks.isEmpty || !daySpans.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    sectionLabel("Browser")
                    Spacer()
                    Text("\(fmtMins(chromeMinutes)) in Chrome")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    browserStat("\(blocks.count)", "blocked", color: red)
                    browserStat("\(blocks.filter(\.wasFocus).count)", "during focus", color: amber)
                    browserStat(focusHours >= 0.25 ? String(format: "%.1f", Double(blocks.filter(\.wasFocus).count) / focusHours) : "–",
                                "per focus hr", color: blue)
                    browserStat("\(blocks.filter(\.bypassed).count)", "bypassed", color: .secondary)
                }

                if !blocks.isEmpty {
                    let byLabel = Dictionary(grouping: blocks, by: \.label).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
                    HStack(spacing: 6) {
                        ForEach(byLabel, id: \.0) { label, n in
                            HStack(spacing: 4) {
                                Circle().fill(label == "Break" ? blue : categoryColor(label)).frame(width: 6, height: 6)
                                Text("\(label.isEmpty ? "—" : label) \(n)").font(.system(size: 10, design: .monospaced))
                            }
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.08), in: Capsule())
                        }
                    }
                    domainCounts(BrowserStore.countByDomain(blocks))
                }

                HStack(alignment: .top, spacing: 14) {
                    if !byDomain.isEmpty {
                        domainBars("TIME BY SITE", byDomain, blocked: blockedSet)
                    }
                    if !focusByDomain.isEmpty {
                        domainBars("DURING FOCUS", focusByDomain, blocked: blockedSet)
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
        }
    }

    private func browserStat(_ value: String, _ label: String, color: Color) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(color)
            Text(label).font(.system(size: 9)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func domainCounts(_ counts: [(domain: String, count: Int)]) -> some View {
        VStack(spacing: 3) {
            ForEach(counts.prefix(5), id: \.domain) { entry in
                HStack {
                    Image(systemName: "hand.raised.fill").font(.system(size: 8)).foregroundStyle(red.opacity(0.8))
                    Text(entry.domain).font(.system(size: 11))
                    Spacer()
                    Text("\(entry.count)×").font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func domainBars(_ title: String, _ rows: [(domain: String, seconds: TimeInterval)], blocked: Set<String>) -> some View {
        let top = Array(rows.prefix(6))
        let maxSec = top.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(.tertiary)
            ForEach(top, id: \.domain) { row in
                let isBlocked = blocked.contains { row.domain == $0 || row.domain.hasSuffix("." + $0) }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(row.domain).font(.system(size: 10)).lineLimit(1)
                        Spacer()
                        Text(fmtMins(row.seconds / 60)).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        Capsule().fill((isBlocked ? red : blue).opacity(0.7))
                            .frame(width: max(2, geo.size.width * CGFloat(row.seconds / maxSec)))
                    }
                    .frame(height: 3)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 14-day chart

    private var weeklySection: some View {
        let summaries = sessionStore.dailySummaries(last: 14)
        let maxMins = max(1, summaries.map { $0.totalWorkMinutes }.max() ?? 1)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel("Last 14 days")
                Spacer()
                Text(fmtMins(sessionStore.last7DaysMinutes) + " this week")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(summaries, id: \.id) { day in
                    let isToday = Calendar.current.isDateInToday(day.date)
                    VStack(spacing: 2) {
                        if day.totalWorkMinutes > 0 {
                            Text(shortMins(day.totalWorkMinutes))
                                .font(.system(size: 7, weight: .medium))
                                .foregroundStyle(.secondary)
                        } else {
                            Text(" ").font(.system(size: 7))
                        }
                        RoundedRectangle(cornerRadius: 2)
                            .fill(day.totalWorkMinutes > 0
                                  ? red.opacity(isToday ? 1.0 : 0.55)
                                  : Color.secondary.opacity(0.1))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(4, CGFloat(day.totalWorkMinutes / maxMins) * 50))
                        Text(weekdayLetter(day.date))
                            .font(.system(size: 7, weight: .medium))
                            .foregroundStyle(isToday ? red : Color.secondary.opacity(0.4))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 68)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: - Focus split

    private var focusSplitSection: some View {
        let start = Calendar.current.date(byAdding: .day, value: -6,
            to: Calendar.current.startOfDay(for: Date()))!
        let split = sessionStore.minutesByTag(since: start)
        let total = split.reduce(0.0) { $0 + $1.minutes }

        return VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Focus split, last 7 days")
            if total == 0 {
                Text("No tagged sessions this week.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            } else {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.08))
                        HStack(spacing: 0) {
                            ForEach(split, id: \.tag) { entry in
                                Rectangle()
                                    .fill(tagColor(entry.tag))
                                    .frame(width: geo.size.width * CGFloat(entry.minutes / total))
                            }
                        }
                        .clipShape(Capsule())
                    }
                }
                .frame(height: 10)

                VStack(spacing: 4) {
                    ForEach(split, id: \.tag) { entry in
                        HStack(spacing: 6) {
                            Circle().fill(tagColor(entry.tag)).frame(width: 6, height: 6)
                            Text(entry.tag).font(.system(size: 11))
                            Spacer()
                            Text(fmtMins(entry.minutes))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text("\(Int(entry.minutes / total * 100))%")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.tertiary)
                                .frame(width: 28, alignment: .trailing)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: - Lifetime

    private var lifetimeSection: some View {
        HStack(spacing: 0) {
            lStat("\(sessionStore.totalWorkSessions)", "Sessions")
            lStat(fmtHours(sessionStore.totalWorkHours), "Hours")
            lStat("\(prepStore.reps.count)", "Prep reps")
            lStat("\(sessionStore.bestStreak)d", "Best Streak",
                  icon: "trophy.fill", iconColor: Color(red: 1, green: 0.75, blue: 0.2))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: - Helpers

    private func sectionLabel(_ t: String) -> some View {
        Text(t).font(.system(size: 15, weight: .semibold))
    }

    private func lStat(_ value: String, _ label: String, icon: String? = nil, iconColor: Color = .primary) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                if let icon { Image(systemName: icon).font(.system(size: 9)).foregroundStyle(iconColor) }
                Text(value).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
            }
            Text(label).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    private func tagColor(_ tag: String) -> Color { categoryColor(tag) }

    private func clockStr(_ d: Date) -> String {
        d.formatted(date: .omitted, time: .shortened)
    }

    private func weekdayLetter(_ date: Date) -> String {
        let idx = Calendar.current.component(.weekday, from: date) - 1
        return ["S","M","T","W","T","F","S"][idx]
    }

    private func shortMins(_ m: Double) -> String {
        let h = Int(m) / 60
        return h > 0 ? "\(h)h" : "\(Int(m))m"
    }
}

/// Live timer widget pinned at the top of the standalone app's sidebar.
/// Keeps `TimerTicking` isolated here so the rest of the sidebar never redraws at 1 Hz.
private struct SidebarTimerCard: View {
    @ObservedObject var timer: TimerManager
    @ObservedObject var store: SessionStore
    @ObservedObject var settings: AppSettings
    @ObservedObject private var social = SocialStore.shared
    @State private var showPomodoroPopover = false

    private var onBreak: Bool { timer.isActive && timer.isOnBreak }

    private var accent: Color {
        if onBreak { return TimerView.breakBlue }
        if !timer.isActive && !timer.labelPickedByHand { return .accentColor }
        return timer.currentLabel.isEmpty ? .accentColor : categoryColor(timer.currentLabel)
    }

    private var title: String {
        if onBreak { return "Break" }
        if timer.isActive && !timer.currentLabel.isEmpty { return timer.currentLabel }
        if timer.labelPickedByHand && !timer.currentLabel.isEmpty { return timer.currentLabel }
        return (settings.screenWatch && settings.screenAutoAlways) ? "Auto-tracking" : "Ready"
    }

    private var renamesRunning: Bool {
        timer.isActive && !onBreak && !timer.currentLabel.isEmpty && !FocusCategories.isLife(timer.currentLabel)
    }

    private func pick(_ tag: String) {
        if renamesRunning, !FocusCategories.isLife(tag) {
            guard tag != timer.currentLabel else { return }
            let from = timer.currentLabel
            timer.relabelRunning(tag)
            if let start = timer.sessionStartTime {
                let windows = ScreenWatcher.shared.correct(from: from, to: tag, since: start)
                ReadingCorrection.logRename(from: from, to: tag, windows: windows, since: start)
                ScreenCoach.shared?.recordManualNudge(from: from, to: tag, isRename: true, since: start, via: "sidebar")
            }
        } else if timer.isActive || FocusCategories.isLife(tag) {
            if !(timer.isActive && !timer.isOnBreak && timer.currentLabel == tag) {
                let from = timer.isActive ? (timer.isOnBreak ? "Break" : timer.currentLabel) : nil
                timer.switchTo(tag)
                ScreenCoach.shared?.recordManualNudge(from: from, to: tag, isRename: false, since: Date(), via: "sidebar")
            }
        } else {
            timer.currentLabel = tag
            timer.labelPickedByHand = true
        }
    }

    private func focusTags(for group: CategoryGroup) -> [String] {
        settings.tags.filter { !settings.lifeTags.contains($0) && CategoryGroup.of($0, isLife: false) == group }
    }

    private var lifeTagsList: [String] {
        settings.tags.filter { settings.lifeTags.contains($0) }
    }

    @ViewBuilder
    private var categoryMenuItems: some View {
        Text(renamesRunning ? "Rename block to…" : "Focus on…")
        ForEach([CategoryGroup.school, .career, .learning], id: \.self) { g in
            let items = focusTags(for: g)
            if !items.isEmpty {
                Section(g.displayName) {
                    ForEach(items, id: \.self) { t in
                        Button(t) { pick(t) }
                    }
                }
            }
        }
        let life = lifeTagsList
        if !life.isEmpty {
            Section("Other") {
                ForEach(life, id: \.self) { t in
                    Button(t) { pick(t) }
                }
            }
        }
        Divider()
        Button("Break") { if !onBreak { timer.startManualBreak(minutes: 0) } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 6) {
                Menu {
                    categoryMenuItems
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(accent).frame(width: 8, height: 8)
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.secondaryText)
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.plainHit)
                .menuIndicator(.hidden)
                Spacer(minLength: 4)
                TimerTicking(clock: timer.clock) {
                    Text(timer.primaryClockText)
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                        .contentTransition(.numericText())
                        .foregroundStyle(timer.isActive ? .primary : Color.secondaryText)
                }
            }

            if timer.hasActivePomodoro {
                SidebarPomodoroMiniCard(timer: timer)
            }

            TimelineView(.everyMinute) { _ in
                let saved = FocusStats.focusCategoryMinutes(store.sessions, live: timer.currentInProgressSession,
                                                            on: Date(), through: Date(), lifeTags: Set(settings.lifeTags))
                let mins = saved.values.reduce(0, +)
                let goal = Double(settings.dailyGoal) * 60
                if goal > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule().fill(mins >= goal ? Color.good : accent)
                                    .frame(width: mins > 0 ? max(4, geo.size.width * CGFloat(min(1, mins / goal))) : 0)
                                if let ghost = social.todayGhostLeader, ghost.progress > 0 {
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(Color.orange.opacity(0.85))
                                        .frame(width: 2.5, height: 8)
                                        .offset(x: max(0, min(geo.size.width - 2.5, geo.size.width * CGFloat(ghost.progress))))
                                        .help("\(ghost.name): \(durationText(minutes: Double(ghost.minutes))) verified today")
                                }
                            }
                        }
                        .frame(height: 6)
                        HStack {
                            Text(durationText(minutes: mins))
                                .font(.system(size: 11, weight: .medium)).monospacedDigit()
                            Spacer()
                            Text(mins >= goal ? "Goal met" : "of \(settings.dailyGoal)h")
                                .font(.system(size: 11))
                                .foregroundStyle(mins >= goal ? Color.good : Color.secondaryText)
                        }
                    }
                    .help(DeepFocusGuidance.shortNote)
                }
            }

            HStack(spacing: 6) {
                if timer.isActive {
                    Button { timer.reset() } label: {
                        Image(systemName: "stop.fill").font(.system(size: 11))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Stop and save session")
                    .accessibilityLabel("Stop")
                }

                Button {
                    if timer.isActive && timer.isOnBreak && !timer.currentLabel.isEmpty {
                        timer.switchTo(timer.currentLabel)
                    } else if timer.isRunning {
                        timer.pause()
                    } else if timer.isActive {
                        timer.start()
                    } else {
                        timer.startFocus()
                    }
                } label: {
                    let returning = timer.isActive && timer.isOnBreak && !timer.currentLabel.isEmpty
                    Label(returning ? "Back" : timer.isRunning ? "Pause" : timer.isActive ? "Resume" : "Start",
                          systemImage: returning ? "arrow.uturn.backward" : timer.isRunning ? "pause.fill" : "play.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(Capsule().fill(accent))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plainHit)

                if timer.isActive && !timer.isOnBreak {
                    Button { timer.startManualBreak(minutes: 0) } label: {
                        Image(systemName: "cup.and.saucer").font(.system(size: 11))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.primary.opacity(0.08)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Take a break")
                    .accessibilityLabel("Take a break")
                }

                if !timer.hasActivePomodoro {
                    Button { showPomodoroPopover.toggle() } label: {
                        Image(systemName: "timer").font(.system(size: 11.5, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(showPomodoroPopover ? accent.opacity(0.18) : Color.primary.opacity(0.08)))
                            .foregroundStyle(showPomodoroPopover ? accent : Color.primary)
                    }
                    .buttonStyle(.plainHit)
                    .help("Start a Pomodoro commitment (e.g. 1h with 5m breaks every 30m)")
                    .accessibilityLabel("Pomodoro timer")
                    .popover(isPresented: $showPomodoroPopover, arrowEdge: .trailing) {
                        PomodoroComposerView(
                            timer: timer,
                            settings: settings,
                            onClose: { showPomodoroPopover = false },
                            compact: false
                        )
                        .frame(width: 316)
                    }
                }
            }

            let quickFocus = settings.tags.filter { !settings.lifeTags.contains($0) }
            if !quickFocus.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(quickFocus.prefix(6), id: \.self) { tag in
                        let selected = timer.isActive && !onBreak && timer.currentLabel == tag
                        let c = categoryColor(tag)
                        Button {
                            guard !selected else { return }
                            let from = timer.isActive ? (onBreak ? "Break" : timer.currentLabel) : nil
                            timer.switchTo(tag)
                            ScreenCoach.shared?.recordManualNudge(from: from, to: tag, isRename: false, since: Date(), via: "sidebar-pill")
                        } label: {
                            HStack(spacing: 4) {
                                Circle().fill(c).frame(width: 5, height: 5)
                                Text(tag)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(selected ? c : Color.secondaryText)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(selected ? c.opacity(0.16) : Color.primary.opacity(0.05))
                                    .overlay(Capsule().strokeBorder(selected ? c.opacity(0.4) : .clear, lineWidth: 0.8))
                            )
                        }
                        .buttonStyle(.plainHit)
                        .help(selected ? "Currently tracking \(tag)" : "Switch to \(tag)")
                    }
                }
                if !timer.isActive {
                    Text(settings.screenWatch && settings.screenAutoAlways
                         ? "Starts automatically once you work, or tap a category / Pomodoro."
                         : "Tap a category pill or Pomodoro to start tracking.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(timer.isActive ? accent.opacity(0.09) : Color.primary.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(timer.isActive ? accent.opacity(0.18) : Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }
}

// MARK: - Pulsing dot for in-progress events

private struct PulsingDot: View {
    let color: Color
    @State private var on = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 6, height: 6)
            .opacity(on ? 0.3 : 1.0)
            .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: on)
            .onAppear { on = true }
    }
}

// MARK: - Today's log event row

private struct EventRow: View {
    let event: DayEvent
    let onTap: () -> Void

    @State private var isHovered = false
    private let red  = Color(red: 0.96, green: 0.36, blue: 0.36)
    private let blue = Color(red: 0.27, green: 0.62, blue: 0.83)

    private var isEditable: Bool {
        switch event.kind {
        case .focus, .problem, .breakSession: return true
        case .inProgressFocus, .inProgressBreak: return false
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(timeStr)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 62, alignment: .trailing)
                .padding(.trailing, 10)

            switch event.kind {
            case .focus(let s):       focusRow(s)
            case .breakSession(let s): breakRow(s)
            case .problem(let p):     problemRow(p)
            case .inProgressFocus(_, let mins, let label): inProgressRow(mins: mins, label: label)
            case .inProgressBreak(_, let mins): inProgressBreakRow(mins: mins)
            }

            if isHovered && isEditable {
                Image(systemName: "pencil")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .padding(.trailing, 2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(isHovered && isEditable ? Color.secondary.opacity(0.06) : Color.clear)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture { if isEditable { onTap() } }
    }

    private var timeStr: String {
        event.time.formatted(date: .omitted, time: .shortened)
    }

    private func inProgressRow(mins: Double, label: String?) -> some View {
        HStack(spacing: 8) {
            let c = categoryColor(label ?? "")
            RoundedRectangle(cornerRadius: 2)
                .fill(c)
                .frame(width: 4, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(label.flatMap { $0.isEmpty ? nil : $0 } ?? "Focus")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    PulsingDot(color: c)
                }
                Text(fmtMins(mins) + " so far")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func inProgressBreakRow(mins: Double) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(blue)
                .frame(width: 4, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("Break")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    PulsingDot(color: blue)
                }
                Text(fmtMins(mins) + " so far")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "cup.and.saucer")
                .font(.system(size: 10))
                .foregroundStyle(blue.opacity(0.4))
        }
    }

    private func focusRow(_ s: WorkSession) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(categoryColor(s.label ?? ""))
                .frame(width: 4, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.label.flatMap { $0.isEmpty ? nil : $0 } ?? "Focus")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Text(fmtMins(s.durationMinutes))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func breakRow(_ s: WorkSession) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(blue.opacity(0.5))
                .frame(width: 4, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text("Break")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    if let kinds = s.breakKinds, !kinds.isEmpty {
                        HStack(spacing: 3) {
                            ForEach(kinds) { k in
                                Image(systemName: k.icon)
                                    .font(.system(size: 9))
                                    .foregroundStyle(blue.opacity(0.85))
                            }
                        }
                    }
                }
                Text(breakSubtitle(s))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "cup.and.saucer")
                .font(.system(size: 10))
                .foregroundStyle(blue.opacity(0.4))
        }
    }

    private func breakSubtitle(_ s: WorkSession) -> String {
        let mins = fmtMins(s.durationMinutes)
        if let kinds = s.breakKinds, !kinds.isEmpty {
            return mins + " · " + kinds.map(\.displayName).joined(separator: ", ")
        }
        return mins
    }

    private func problemRow(_ p: ProblemEntry) -> some View {
        HStack(spacing: 8) {
            Circle().fill(p.confidence.color).frame(width: 7, height: 7)
            Text(p.title.isEmpty ? (p.categories.first ?? "Problem") : p.title)
                .font(.system(size: 11))
                .lineLimit(1)
            Spacer()
            Text(String(p.difficulty.rawValue.prefix(1)))
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(p.difficulty.color)
                .padding(.horizontal, 4)
                .padding(.vertical, 2)
                .background(p.difficulty.color.opacity(0.1))
                .cornerRadius(3)
        }
    }
}

// MARK: - Edit sheet

private struct EventEditSheet: View {
    let event: DayEvent
    @ObservedObject var settings: AppSettings
    @ObservedObject var sessionStore: SessionStore
    @ObservedObject var problemStore: ProblemStore
    @Environment(\.dismiss) private var dismiss

    private let red = Color(red: 0.96, green: 0.36, blue: 0.36)

    @State private var selectedLabel = ""
    @State private var selectedConfidence: Confidence = .solid
    @State private var selectedDifficulty: ProblemDifficulty = .medium
    @State private var selectedBreakKinds: Set<BreakKind> = []

    private let blue = Color(red: 0.27, green: 0.62, blue: 0.83)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Edit Entry")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                        .iconTarget()
                }
                .buttonStyle(.plainHit)
                .padding(-10)
            }
            .padding(16)

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                switch event.kind {
                case .focus(let s):        sessionFields(s)
                case .problem(let p):      problemFields(p)
                case .breakSession(let s): breakFields(s)
                case .inProgressFocus:     EmptyView()
                case .inProgressBreak:     EmptyView()
                }
            }
            .padding(16)

            Spacer(minLength: 0)
        }
        .frame(width: 280)
        .onAppear {
            switch event.kind {
            case .focus(let s):
                selectedLabel = s.label ?? ""
            case .problem(let p):
                selectedConfidence = p.confidence
                selectedDifficulty = p.difficulty
            case .breakSession(let s):
                selectedBreakKinds = Set(s.breakKinds ?? [])
            case .inProgressFocus, .inProgressBreak:
                break
            }
        }
    }

    @ViewBuilder
    private func sessionFields(_ s: WorkSession) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "timer").font(.system(size: 11)).foregroundStyle(red)
            Text(clockStr(s.startTime) + " · " + fmtMins(s.durationMinutes))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 7) {
            sheetLabel("CATEGORY")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    let noneSelected = selectedLabel.isEmpty
                    Button("None") { selectedLabel = "" }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(noneSelected ? Color.secondary.opacity(0.18) : Color.secondary.opacity(0.07))
                        .foregroundStyle(noneSelected ? .primary : .secondary)
                        .cornerRadius(6).buttonStyle(.plainHit)
                    ForEach(settings.tags, id: \.self) { tag in
                        let sel = selectedLabel == tag
                        Button(tag) { selectedLabel = sel ? "" : tag }
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(sel ? red.opacity(0.15) : Color.secondary.opacity(0.07))
                            .foregroundStyle(sel ? red : .secondary)
                            .cornerRadius(6).buttonStyle(.plainHit)
                    }
                }
            }
        }

        saveButton {
            sessionStore.updateLabel(id: s.id, label: selectedLabel.isEmpty ? nil : selectedLabel)
        }
    }

    @ViewBuilder
    private func breakFields(_ s: WorkSession) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "cup.and.saucer").font(.system(size: 11)).foregroundStyle(blue)
            Text(clockStr(s.startTime) + " · " + fmtMins(s.durationMinutes))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }

        VStack(alignment: .leading, spacing: 7) {
            sheetLabel("TYPE")
            HStack(spacing: 6) {
                ForEach(BreakKind.allCases) { kind in
                    let sel = selectedBreakKinds.contains(kind)
                    Button {
                        if sel { selectedBreakKinds.remove(kind) }
                        else   { selectedBreakKinds.insert(kind) }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: kind.icon).font(.system(size: 10))
                            Text(kind.displayName).font(.system(size: 11, weight: .medium))
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(sel ? blue.opacity(0.15) : Color.secondary.opacity(0.07))
                    .foregroundStyle(sel ? blue : .secondary)
                    .cornerRadius(6).buttonStyle(.plainHit)
                }
            }
        }

        saveButton {
            let ordered = BreakKind.allCases.filter { selectedBreakKinds.contains($0) }
            sessionStore.updateBreakKinds(id: s.id, kinds: ordered)
        }
    }

    @ViewBuilder
    private func problemFields(_ p: ProblemEntry) -> some View {
        if !p.title.isEmpty {
            Text(p.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }

        VStack(alignment: .leading, spacing: 7) {
            sheetLabel("CONFIDENCE")
            HStack(spacing: 6) {
                ForEach(Confidence.allCases, id: \.self) { conf in
                    let sel = selectedConfidence == conf
                    Button(conf.rawValue) { selectedConfidence = conf }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(sel ? conf.color.opacity(0.15) : Color.secondary.opacity(0.07))
                        .foregroundStyle(sel ? conf.color : .secondary)
                        .cornerRadius(6).buttonStyle(.plainHit)
                }
            }
        }

        VStack(alignment: .leading, spacing: 7) {
            sheetLabel("DIFFICULTY")
            HStack(spacing: 6) {
                ForEach(ProblemDifficulty.allCases, id: \.self) { diff in
                    let sel = selectedDifficulty == diff
                    Button(diff.rawValue) { selectedDifficulty = diff }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(sel ? diff.color.opacity(0.15) : Color.secondary.opacity(0.07))
                        .foregroundStyle(sel ? diff.color : .secondary)
                        .cornerRadius(6).buttonStyle(.plainHit)
                }
            }
        }

        saveButton {
            var updated = p
            updated.confidence = selectedConfidence
            updated.difficulty = selectedDifficulty
            problemStore.update(updated)
        }
    }

    private func saveButton(action: @escaping () -> Void) -> some View {
        Button {
            action()
            dismiss()
        } label: {
            Text("Save")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(red)
                .cornerRadius(8)
        }
        .buttonStyle(.plainHit)
    }

    private func sheetLabel(_ t: String) -> some View {
        Text(t).font(.system(size: 15, weight: .semibold))
    }

    private func clockStr(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "h:mma"; return f.string(from: d)
    }
}

// MARK: - Day timeline canvas

private struct DayTimelineCanvas: View {
    let day: Date
    let focus: [WorkSession]
    let breaks: [WorkSession]
    let livefocus: WorkSession?
    let liveBreak: WorkSession?
    let red: Color
    let blue: Color
    let tags: [String]
    let screen: [ScreenSpan]
    let onFill: (Date, Date, String?) -> Void

    @State private var fillingGap: Gap?
    private let screenLaneWidth: CGFloat = 8

    private struct ScreenBar {
        let start: Date
        let end: Date
        let category: String?
        let summaries: [String]
    }

    /// Adjacent spans with the same label merged, so the lane stays light.
    private var screenBars: [ScreenBar] {
        var out: [ScreenBar] = []
        for s in screen.sorted(by: { $0.start < $1.start }) {
            if let last = out.last, last.category == s.category, s.start.timeIntervalSince(last.end) < 120 {
                let sums = last.summaries.contains(s.summary) ? last.summaries : last.summaries + [s.summary]
                out[out.count - 1] = ScreenBar(start: last.start, end: s.end, category: last.category, summaries: sums)
            } else {
                out.append(ScreenBar(start: s.start, end: s.end, category: s.category, summaries: [s.summary]))
            }
        }
        return out
    }

    struct Gap: Identifiable, Equatable {
        let start: Date
        let end: Date
        var id: Date { start }
    }

    private struct Block {
        let start: Date
        let end: Date
        let label: String
        let subtitle: String?
        let color: Color
        let isLive: Bool
    }

    private struct LaidOut {
        let block: Block
        let lane: Int
        let totalLanes: Int
    }

    private var blocks: [Block] {
        var out: [Block] = []
        for s in focus {
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            out.append(Block(
                start: s.startTime, end: end,
                label: s.label?.isEmpty == false ? s.label! : "Focus",
                subtitle: fmtDuration(s.durationMinutes),
                color: s.label?.isEmpty == false ? categoryColor(s.label!) : red, isLive: false
            ))
        }
        for s in breaks {
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            let kindStr = (s.breakKinds ?? []).map(\.displayName).joined(separator: ", ")
            out.append(Block(
                start: s.startTime, end: end,
                label: kindStr.isEmpty ? "Break" : kindStr,
                subtitle: fmtDuration(s.durationMinutes),
                color: blue, isLive: false
            ))
        }
        if let live = livefocus {
            let end = live.startTime.addingTimeInterval(live.durationMinutes * 60)
            out.append(Block(
                start: live.startTime, end: end,
                label: live.label?.isEmpty == false ? live.label! : "Focus",
                subtitle: fmtDuration(live.durationMinutes) + " · live",
                color: live.label?.isEmpty == false ? categoryColor(live.label!) : red, isLive: true
            ))
        }
        if let live = liveBreak {
            let end = live.startTime.addingTimeInterval(live.durationMinutes * 60)
            out.append(Block(
                start: live.startTime, end: end,
                label: "Break",
                subtitle: fmtDuration(live.durationMinutes) + " · live",
                color: blue, isLive: true
            ))
        }
        return out.sorted { $0.start < $1.start }
    }

    /// Standard calendar-style lane assignment: overlapping blocks get
    /// horizontal columns. A block's `totalLanes` is the column count for
    /// its conflict cluster (a maximal chain of transitively-overlapping
    /// blocks). Renders side-by-side instead of Z-stacked.
    private var laidOut: [LaidOut] {
        let sorted = blocks
        var assignments: [(block: Block, lane: Int)] = []
        var laneEnds: [Date] = []

        for b in sorted {
            var lane = -1
            for (i, e) in laneEnds.enumerated() where e <= b.start {
                lane = i; break
            }
            if lane == -1 {
                lane = laneEnds.count
                laneEnds.append(b.end)
            } else {
                laneEnds[lane] = b.end
            }
            assignments.append((b, lane))
        }

        var result: [LaidOut] = []
        var cluster: [(Block, Int)] = []
        var clusterEnd: Date? = nil
        let flush: ([(Block, Int)]) -> Void = { items in
            let total = (items.map(\.1).max() ?? 0) + 1
            for (blk, lane) in items {
                result.append(LaidOut(block: blk, lane: lane, totalLanes: total))
            }
        }
        for item in assignments {
            if let ce = clusterEnd, item.block.start < ce {
                cluster.append(item)
                clusterEnd = max(ce, item.block.end)
            } else {
                if !cluster.isEmpty { flush(cluster) }
                cluster = [item]
                clusterEnd = item.block.end
            }
        }
        if !cluster.isEmpty { flush(cluster) }
        return result
    }

    private var hourRange: (start: Int, end: Int) { (0, 24) }

    /// Untracked stretches of 5+ minutes between midnight and now (or the
    /// end of a past day).
    private var gaps: [Gap] {
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: day)
        let dayEnd = min(cal.date(byAdding: .day, value: 1, to: dayStart)!, Date())
        var out: [Gap] = []
        var cursor = dayStart
        for b in blocks where b.end > cursor {
            if b.start.timeIntervalSince(cursor) >= 300 { out.append(Gap(start: cursor, end: min(b.start, dayEnd))) }
            cursor = max(cursor, b.end)
        }
        if dayEnd.timeIntervalSince(cursor) >= 300 { out.append(Gap(start: cursor, end: dayEnd)) }
        return out.filter { $0.end > $0.start }
    }

    private let rowHeight: CGFloat = 16
    private let leftCol: CGFloat = 38

    var body: some View {
        let range = hourRange
        let totalHours = range.end - range.start
        let height = CGFloat(totalHours) * rowHeight

        HStack(alignment: .top, spacing: 6) {
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(range.start..<range.end, id: \.self) { h in
                    Text(hourLabel(h))
                        .font(.system(size: 8, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .frame(width: leftCol, height: rowHeight, alignment: .trailing)
                }
            }

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    ForEach(0..<totalHours, id: \.self) { i in
                        Rectangle()
                            .fill(Color.secondary.opacity(0.06))
                            .frame(height: 0.5)
                            .frame(maxWidth: .infinity)
                        Spacer()
                    }
                }
                .frame(height: height)
                .background(Color.secondary.opacity(0.03))
                .cornerRadius(4)

                GeometryReader { geo in
                    let lane = screen.isEmpty ? 0 : screenLaneWidth + 4
                    let width = geo.size.width - lane
                    ForEach(gaps) { gap in
                        gapView(gap, range: range, totalHeight: height, width: width)
                    }
                    ForEach(Array(laidOut.enumerated()), id: \.offset) { _, item in
                        block(item, range: range, totalHeight: height, width: width)
                    }
                    ForEach(Array(screenBars.enumerated()), id: \.offset) { _, bar in
                        screenBar(bar, totalHeight: height, x: geo.size.width - screenLaneWidth)
                    }
                }
                .frame(height: height)
            }
        }
    }

    private func block(_ item: LaidOut, range: (start: Int, end: Int), totalHeight: CGFloat, width: CGFloat) -> some View {
        let b = item.block
        let totalSeconds = Double(range.end - range.start) * 3600.0
        let cal = Calendar.current
        let rangeStartDate = cal.date(bySettingHour: range.start, minute: 0, second: 0, of: day)!
        let startOffset = b.start.timeIntervalSince(rangeStartDate)
        let duration = b.end.timeIntervalSince(b.start)
        let y = max(0, CGFloat(startOffset / totalSeconds) * totalHeight)
        let h = max(8, CGFloat(duration / totalSeconds) * totalHeight)

        // Lane-based column. Leaves a small gutter between concurrent blocks.
        let gutter: CGFloat = item.totalLanes > 1 ? 2 : 0
        let laneWidth = (width - gutter * CGFloat(item.totalLanes - 1)) / CGFloat(item.totalLanes)
        let x = CGFloat(item.lane) * (laneWidth + gutter)

        return RoundedRectangle(cornerRadius: 4)
            .fill(b.color.opacity(b.isLive ? 0.85 : 0.75))
            .overlay(
                HStack(spacing: 4) {
                    Text(b.label)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let sub = b.subtitle, h >= 18, item.totalLanes <= 2 {
                        Text("· \(sub)")
                            .font(.system(size: 9))
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 5)
            )
            .frame(width: laneWidth, height: h)
            .offset(x: x, y: y)
    }

    private func screenBar(_ bar: ScreenBar, totalHeight: CGFloat, x: CGFloat) -> some View {
        let dayStart = Calendar.current.startOfDay(for: day)
        let y = CGFloat(bar.start.timeIntervalSince(dayStart) / 86400) * totalHeight
        let h = max(2, CGFloat(bar.end.timeIntervalSince(bar.start) / 86400) * totalHeight)
        let when = "\(bar.start.formatted(date: .omitted, time: .shortened))–\(bar.end.formatted(date: .omitted, time: .shortened))"
        return RoundedRectangle(cornerRadius: 2)
            .fill(bar.category.map(categoryColor) ?? Color.secondary.opacity(0.35))
            .frame(width: screenLaneWidth, height: h)
            .offset(x: x, y: y)
            .help("Screen \(when) · \(bar.category ?? "Unlabeled")\n" + bar.summaries.prefix(4).joined(separator: "\n"))
    }

    private func gapView(_ gap: Gap, range: (start: Int, end: Int), totalHeight: CGFloat, width: CGFloat) -> some View {
        let totalSeconds = Double(range.end - range.start) * 3600.0
        let y = CGFloat(gap.start.timeIntervalSince(Calendar.current.startOfDay(for: day)) / totalSeconds) * totalHeight
        let h = max(6, CGFloat(gap.end.timeIntervalSince(gap.start) / totalSeconds) * totalHeight)
        return RoundedRectangle(cornerRadius: 4)
            .strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(fillingGap == gap ? 0.12 : 0.001)))
            .overlay(alignment: .leading) {
                if h >= 12 {
                    Text("Untracked · \(fmtDuration(gap.end.timeIntervalSince(gap.start) / 60))")
                        .font(.system(size: 9))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                }
            }
            .frame(width: width, height: h)
            .contentShape(Rectangle())
            .onTapGesture { fillingGap = gap }
            .popover(isPresented: Binding(get: { fillingGap == gap }, set: { if !$0 { fillingGap = nil } })) {
                GapFillPopover(gap: gap, tags: tags) { start, end, label in
                    onFill(start, end, label)
                    fillingGap = nil
                }
            }
            .offset(y: y)
            .help("Click to log what you were doing")
    }

    private func hourLabel(_ h: Int) -> String {
        let mod = h % 12 == 0 ? 12 : h % 12
        let ampm = h < 12 ? "a" : "p"
        return "\(mod)\(ampm)"
    }

    private func fmtDuration(_ m: Double) -> String {
        let h = Int(m) / 60, mn = Int(m) % 60
        return h > 0 ? "\(h)h \(mn)m" : "\(Int(m))m"
    }
}

private struct GapFillPopover: View {
    let gap: DayTimelineCanvas.Gap
    let tags: [String]
    let onPick: (Date, Date, String?) -> Void

    @State private var start: Date
    @State private var end: Date

    init(gap: DayTimelineCanvas.Gap, tags: [String], onPick: @escaping (Date, Date, String?) -> Void) {
        self.gap = gap
        self.tags = tags
        self.onPick = onPick
        _start = State(initialValue: gap.start)
        _end = State(initialValue: gap.end)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What were you doing?")
                .font(.system(size: 12, weight: .semibold))
            HStack {
                DatePicker("", selection: $start, in: gap.start...end, displayedComponents: .hourAndMinute)
                Text("–").foregroundStyle(.secondary)
                DatePicker("", selection: $end, in: start...gap.end, displayedComponents: .hourAndMinute)
            }
            .labelsHidden()
            FlowLayout(spacing: 6) {
                ForEach(tags, id: \.self) { tag in chip(tag, color: categoryColor(tag)) { onPick(start, end, tag) } }
                chip("Break", color: Color(red: 0.27, green: 0.62, blue: 0.83)) { onPick(start, end, nil) }
            }
        }
        .padding(12)
        .frame(width: 280)
    }

    private func chip(_ title: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
            .buttonStyle(.plainHit)
            .disabled(end.timeIntervalSince(start) < 60)
    }
}

// MARK: - Insights

/// When you work best (focus by hour of day and how often you drift then,
/// last 4 weeks) and a weekly letter written from it by the cloud coach (or Claude).
struct InsightsSection: View {
    @ObservedObject var watcher: ScreenWatcher
    let sessions: [WorkSession]
    @AppStorage("weeklyLetter") private var letterData = ""
    @State private var writing = false
    @State private var error = ""

    private let cal = Calendar.current

    private struct Hour { let hour: Int; let focus: Double; let drift: Double }

    private var hours: [Hour] {
        let from = cal.date(byAdding: .day, value: -28, to: cal.startOfDay(for: Date()))!
        var focus = [Double](repeating: 0, count: 24), drift = [Double](repeating: 0, count: 24)
        for s in sessions where s.isFocus && s.startTime >= from {
            var t = s.startTime
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            while t < end {
                let h = cal.component(.hour, from: t)
                let next = min(end, cal.date(bySettingHour: h, minute: 0, second: 0, of: t)!.addingTimeInterval(3600))
                focus[h] += next.timeIntervalSince(t) / 60
                t = next
            }
        }
        for d in watcher.drifts(sessions: sessions, from: from, to: Date()) {
            drift[cal.component(.hour, from: d.start)] += d.minutes
        }
        return (0..<24).map { Hour(hour: $0, focus: focus[$0], drift: drift[$0]) }
    }

    /// The 3-hour window with the most focus, among those that drift less
    /// than your average.
    private func bestWindow(_ list: [Hour]) -> (start: Int, focus: Double, rate: Double)? {
        let total = list.reduce(0) { $0 + $1.focus }, drifts = list.reduce(0) { $0 + $1.drift }
        guard total >= 300 else { return nil }
        let average = drifts / (total / 60)
        let windows = (0..<22).map { h -> (Int, Double, Double) in
            let f = list[h..<h + 3].reduce(0) { $0 + $1.focus }, d = list[h..<h + 3].reduce(0) { $0 + $1.drift }
            return (h, f, f > 0 ? d / (f / 60) : 0)
        }
        return windows.filter { $0.1 > 60 && $0.2 <= average }.max { $0.1 < $1.1 }.map { ($0.0, $0.1, $0.2) }
    }

    private func clock(_ h: Int) -> String {
        cal.date(bySettingHour: h % 24, minute: 0, second: 0, of: Date())!.formatted(.dateTime.hour())
    }

    var body: some View {
        let list = hours
        let totalFocus = list.reduce(0.0) { $0 + $1.focus }
        let peak = max(list.map(\.focus).max() ?? 1, 1)
        let best = bestWindow(list)
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("When you focus best", subtitle: "Focus by hour of day over the last 4 weeks. Orange marks time the screen showed you off-task.")
            if totalFocus < 1 {
                Text("Focus learns which hours of the day produce your longest, cleanest stretches once you have a few blocks logged.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if let best {
                    Text("\(clock(best.start))–\(clock(best.start + 3)): the most focus with the fewest drifts over the last 4 weeks (\(String(format: "%.1f", best.rate)) min off-task per focus hour). Put the hardest work there.")
                        .font(.system(size: 13)).foregroundStyle(Color.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(list, id: \.hour) { h in
                        let inBest = best.map { h.hour >= $0.start && h.hour < $0.start + 3 } ?? false
                        VStack(spacing: 2) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(inBest ? Color.good : Color.primary.opacity(0.25))
                                .frame(height: max(2, 70 * h.focus / peak))
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(Color.orange.opacity(h.drift > 0 ? 0.8 : 0))
                                .frame(height: min(10, h.drift / 3))
                        }
                        .frame(maxWidth: .infinity)
                        .help("\(clock(h.hour)): \(durationText(minutes: h.focus)) focus, \(durationText(minutes: h.drift)) off-task (4 weeks)")
                    }
                }
                .frame(height: 84, alignment: .bottom)
                HStack {
                    Text(clock(0)); Spacer(); Text(clock(6)); Spacer(); Text(clock(12)); Spacer(); Text(clock(18)); Spacer(); Text(clock(23))
                }
                .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            }
            Divider()
            letter(hasFocus: totalFocus >= 15)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var weekKey: String {
        let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
        return start.formatted(.iso8601.year().month().day())
    }

    @ViewBuilder
    private func letter(hasFocus: Bool) -> some View {
        let parts = letterData.split(separator: "\u{1F}", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[0] == weekKey {
            VStack(alignment: .leading, spacing: 6) {
                Text("This week's letter").font(.system(size: 13, weight: .semibold))
                Text(parts[1]).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
        } else if Coach.client != nil || RecallCoach.isConfigured {
            if hasFocus {
                HStack {
                    Button(writing ? "Writing…" : "Write this week's letter") { Task { await write() } }
                        .buttonStyle(.plainHit).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.indigo)
                        .disabled(writing)
                    if !error.isEmpty { Text(error).font(.system(size: 12)).foregroundStyle(Color.secondaryText).lineLimit(1) }
                }
            } else {
                Text("Once you have 15+ minutes of focus logged, Focus can write a weekly synthesis letter here.")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
        } else {
            Text("Turn on Cloud AI in Settings → Tracking for a weekly letter written from your week.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
        }
    }

    private func write() async {
        writing = true
        defer { writing = false }
        let weekAgo = Date().addingTimeInterval(-7 * 86400)
        var byCat: [String: Double] = [:]
        for s in sessions where s.startTime >= weekAgo && s.isFocus { byCat[s.label ?? "Focus", default: 0] += s.durationMinutes }
        let drifts = watcher.drifts(sessions: sessions, from: weekAgo, to: Date())
        let topics = watcher.activities(from: weekAgo, to: Date()).filter { $0.minutes >= 20 && $0.category != nil }
            .map { watcher.name(for: $0) }
        var seen = Set<String>()
        let uniqueTopics = topics.filter { seen.insert($0).inserted }.prefix(15)
        let best = bestWindow(hours)
        let facts = """
        Focus this week by category: \(byCat.sorted { $0.value > $1.value }.map { "\($0.key) \(durationText(minutes: $0.value))" }.joined(separator: ", "))
        Off-task during focus: \(drifts.count) drifts, \(durationText(minutes: drifts.reduce(0) { $0 + $1.minutes }))
        Best hours (4 weeks): \(best.map { "\(clock($0.start))–\(clock($0.start + 3))" } ?? "not enough data")
        What the screen saw them work on: \(uniqueTopics.joined(separator: "; "))
        """
        do {
            let text: String
            if let client = Coach.client {
                let days = CoachDayWorker.shared.recentRecords(days: 7).reversed().map { r in
                    "\(r.day): \(r.content.headline)" + r.content.study.map { " [\($0.course ?? $0.category): \($0.topics.joined(separator: ", "))\($0.shaky.isEmpty ? "" : "; shaky: " + $0.shaky.joined(separator: "; "))]" }.joined()
                }
                text = try await Self.coachLetter(client: client, facts: facts + "\nFocus's day records:\n" + days.joined(separator: "\n"))
            } else {
                text = try await RecallCoach.weeklyLetter(facts)
            }
            letterData = weekKey + "\u{1F}" + text
            error = ""
        } catch {
            self.error = "Couldn't write it: \(CoachDayWorker.describe(error))"
        }
    }

    private static func coachLetter(client: XAIClient, facts: String) async throws -> String {
        let persona = WorkspaceTaxonomy.active.personaSummary
        let system = """
        Write a short weekly letter (150–250 words) to the user (\(persona)), \
        from their own tracking data. Plain, warm, specific; no headings, no bullet lists, no flattery. \
        Say what went well with numbers, the one pattern most worth changing (which category or goal got too little, \
        deep focus vs. fragmented work, when they drift), and one concrete plan for next week. Address them as "you". \
        Use only the facts given; don't invent courses, exams or numbers.
        """
        let schema: [String: Any] = [
            "type": "object", "additionalProperties": false,
            "properties": ["letter": ["type": "string"]], "required": ["letter"],
        ]
        let model = XAIClient.Model.strong
        let estimate = XAIClient.estimateUSD(model: model, text: system + facts, images: 0, maxOutputTokens: 2000,
                                             reasoningEffort: "low")
        let reply = try await Coach.budget.run(estimateUSD: estimate, model: model, purpose: "weekly-letter") {
            try await client.complete(model: model, system: system, text: facts, schema: schema, reasoningEffort: "low",
                                      maxOutputTokens: 2000, timeout: 240)
        }
        return ((try? JSONSerialization.jsonObject(with: reply.json)) as? [String: Any])?["letter"] as? String ?? ""
    }
}

