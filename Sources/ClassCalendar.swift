import EventKit
import FocusCore
import Foundation

/// Reads the Mac's calendars for events in the user's confirmed course roster.
@MainActor
final class ClassCalendar: ObservableObject {
    static let shared = ClassCalendar()

    @Published private(set) var status = "Not connected"

    typealias Exam = ExamPrep.Exam
    /// Exams, midterms and finals in the next 60 days (the whole finals period
    /// in mid-November), each with the user's prep events for it.
    @Published private(set) var exams: [Exam] = []
    /// Course number → subject letters from the active course roster ("3231" → "CPSC").
    var coursePrefixes: [String: String] {
        Dictionary(CoachCourse.known.compactMap { course -> (String, String)? in
            let parts = course.code.split(separator: " ")
            guard parts.count == 2 else { return nil }
            return (String(parts[1]), String(parts[0]))
        }, uniquingKeysWith: { first, _ in first })
    }
    private let store = EKEventStore()
    private var today: [EKEvent] = []
    private var loadedAt = Date.distantPast
    private var authorized = false

    func start() {
        Task {
            authorized = (try? await store.requestFullAccessToEvents()) ?? false
            refresh()
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// The class happening at `date`, if any.
    func currentClass(at date: Date = Date()) -> EKEvent? {
        if date.timeIntervalSince(loadedAt) > 300 || !Calendar.current.isDate(loadedAt, inSameDayAs: date) { refresh() }
        return today.first { $0.startDate <= date && $0.endDate > date }
    }

    /// Today's local enrolled calendar classes as pure policy windows, deduplicated by title+start.
    func todayWindows(at date: Date = Date()) -> [ClassAutopilotPolicy.ClassWindow] {
        if date.timeIntervalSince(loadedAt) > 300 || !Calendar.current.isDate(loadedAt, inSameDayAs: date) { refresh() }
        var seen = Set<String>()
        return today.compactMap { e in
            guard let start = e.startDate, let end = e.endDate, end > start else { return nil }
            let title = e.title ?? "Class"
            let key = "\(title)@\(Int(start.timeIntervalSince1970))"
            guard seen.insert(key).inserted else { return nil }
            return ClassAutopilotPolicy.ClassWindow(key: key, title: title, start: start, end: end)
        }
    }

    /// The latest class that ended after `start` (while Class was running) and
    /// isn't followed by one still going.
    func endedClass(since start: Date, now: Date = Date()) -> EKEvent? {
        guard currentClass(at: now) == nil else { return nil }
        return today.filter { $0.endDate <= now && $0.endDate > start }.max { $0.endDate < $1.endDate }
    }

    private func refresh() {
        loadedAt = Date()
        guard authorized else {
            status = "No calendar access (System Settings → Privacy & Security → Calendars)"
            today = []
            return
        }
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let events = store.events(matching: store.predicateForEvents(
            withStart: start, end: cal.date(byAdding: .day, value: 1, to: start)!, calendars: nil))
        today = events.filter { Self.isClass($0) && Self.isLocal($0) }.sorted { $0.startDate < $1.startDate }
        let ahead = store.events(matching: store.predicateForEvents(
            withStart: Date(), end: cal.date(byAdding: .day, value: 60, to: start)!, calendars: nil))
        exams = Self.enrolledExams(in: ahead)
        status = today.isEmpty ? "No classes on your calendar today"
            : "\(today.count) class\(today.count == 1 ? "" : "es") today: " + today.map { $0.title ?? "" }.joined(separator: ", ")
        ScreenCoach.shared?.checkClassExpiry(isAway: PresenceMonitor.shared.isAway)
    }

    /// Classes (and exams) across a multi-day range in a single EventKit query, keyed by start of day.
    func classes(from start: Date, to end: Date) -> [Date: [(title: String, start: Date, end: Date)]] {
        guard authorized, end > start else { return [:] }
        let cal = Calendar.current
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        var seen: [Date: Set<String>] = [:]
        var out: [Date: [(title: String, start: Date, end: Date)]] = [:]
        for e in events where Self.isClass(e) {
            guard let s = e.startDate, let en = e.endDate else { continue }
            let day = cal.startOfDay(for: s)
            let title = e.title ?? ""
            if seen[day, default: []].insert("\(title)|\(s.timeIntervalSince1970)").inserted {
                out[day, default: []].append((title: title, start: s, end: en))
            }
        }
        for key in out.keys { out[key]?.sort { $0.start < $1.start } }
        return out
    }

    /// Classes (and exams) on any day, one per title and start.
    func classes(on day: Date) -> [(title: String, start: Date, end: Date)] {
        guard authorized else { return [] }
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        return classes(from: start, to: cal.date(byAdding: .day, value: 1, to: start)!)[start] ?? []
    }

    func reloadForRosterChange() {
        refresh()
    }

    func allEvents(from start: Date, to end: Date) -> [RecruitingPipeline.CalendarEvent] {
        guard authorized, end > start else { return [] }
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        return events.compactMap { e in
            guard let s = e.startDate, let en = e.endDate, let title = e.title, !title.isEmpty else { return nil }
            return RecruitingPipeline.CalendarEvent(title: title, start: s, end: en)
        }
    }

    /// Computes today's real free window until the next busy calendar event (all calendars: flights, dinners,
    /// interviews, classes, social), respecting local timezone so travel doesn't trigger phantom campus classes.
    func nextBusyWindow(from now: Date = Date()) -> Strategist.CalendarWindow {
        guard authorized else { return Strategist.CalendarWindow(evaluatedAt: now) }
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 1, to: start) ?? now.addingTimeInterval(43200)
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        let busy: [Strategist.BusyEvent] = events.compactMap { e in
            guard !e.isAllDay, e.availability != .free, Self.isLocal(e),
                  let s = e.startDate, let en = e.endDate, en > s,
                  let title = e.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
            return Strategist.BusyEvent(title: title, start: s, end: en)
        }
        return Strategist.CalendarWindow.compute(from: busy, now: now, calendar: cal)
    }

    /// Exams that took place on `day` (for the morning-after debrief).
    func exams(on day: Date) -> [Exam] {
        guard authorized else { return [] }
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        let events = store.events(matching: store.predicateForEvents(
            withStart: start, end: cal.date(byAdding: .day, value: 1, to: start)!, calendars: nil))
        return Self.enrolledExams(in: events).filter { cal.isDate($0.date, inSameDayAs: day) }
    }

    /// Prep reminders ("3231 Final — review begins") become the exam's plan, not exams.
    private static func enrolledExams(in events: [EKEvent]) -> [Exam] {
        ExamPrep.exams(in: events.filter { !$0.isAllDay }.map {
            ExamPrep.Event(title: $0.title ?? "", start: $0.startDate, busy: $0.availability != .free)
        })
    }

    /// 10/26: travelling on Pacific time, the Eastern-time CPSC 3231 and an audit class
    /// drew "In class" cards over Social and LeetCode; both kept. A class set in another
    /// time zone than the Mac's is somewhere you aren't. Floating events have no zone.
    nonisolated static func isLocal(_ e: EKEvent) -> Bool {
        guard let zone = e.timeZone, let start = e.startDate else { return true }
        return zone.secondsFromGMT(for: start) == TimeZone.current.secondsFromGMT(for: start)
    }

    nonisolated static func isClass(_ e: EKEvent) -> Bool {
        guard !e.isAllDay, e.availability != .free, e.endDate.timeIntervalSince(e.startDate) <= 4 * 3600 else { return false }
        return CoachCourse.enrolledCourse(forCalendarTitle: e.title ?? "") != nil
    }
}
