import Combine
import FocusCore
import Foundation

/// Persisted Working Context Store (`Focus/working-context.json`).
/// Bridges planning/review chats, cloud episodes, offline screen samples, course exams,
/// commitments, and user corrections into a durable decaying workstream graph that survives
/// Messages glances, screen locks, sleep, and app relaunches.
@MainActor
final class WorkContextStore: ObservableObject {
    static let shared = WorkContextStore()

    @Published private(set) var activeThreads: [WorkContext.Thread] = []
    @Published private(set) var recentPlanningSummary: String?

    private var graph: WorkContext.Graph
    private weak var settings: AppSettings?
    private var started = false
    private var saveWork: DispatchWorkItem?
    private var maintenanceTimer: Timer?
    private let ioQueue = DispatchQueue(label: "focus.workcontext.io", qos: .utility)

    private static let baseDir: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Focus", isDirectory: true)

    private static let fileURL: URL = baseDir.appendingPathComponent("working-context.json")
    private static let episodesDir: URL = baseDir.appendingPathComponent("episodes", isDirectory: true)

    private init() {
        let loaded = Self.loadState(from: Self.fileURL)
        self.graph = WorkContext.Graph(state: loaded ?? WorkContext.State())
        publishSnapshot()
    }

    func start(settings: AppSettings) {
        self.settings = settings
        guard !started else { return }
        started = true

        Task { [weak self] in
            await self?.bootstrapIfNeeded()
        }

        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 900, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshStructuredSignals()
                self?.graph.prune(at: Date())
                self?.publishSnapshot()
                self?.scheduleSave()
            }
        }
    }

    // MARK: - Queries

    func promptSummary(limit: Int = 5, characterBudget: Int = 650, at now: Date = Date()) -> String {
        graph.promptSummary(at: now, limit: limit, characterBudget: characterBudget)
    }

    func match(
        app: String,
        title: String,
        url: String? = nil,
        text: String,
        proposedCategory: String?,
        proposedUncertain: Bool,
        proposedSource: ScreenClassificationPolicy.Source = .model,
        allowedCategories: [String],
        at now: Date = Date()
    ) -> WorkContext.Match? {
        graph.match(
            app: app,
            title: title,
            url: url,
            text: text,
            proposedCategory: proposedCategory,
            proposedUncertain: proposedUncertain,
            proposedSource: proposedSource,
            allowedCategories: allowedCategories,
            at: now
        )
    }

    func activeThreadTitle(forCategory category: String?, course: String? = nil, at now: Date = Date()) -> String? {
        let ranked = graph.rankedActiveThreads(at: now, limit: 8)
        if let course, !course.isEmpty,
           let hit = ranked.first(where: { $0.course.map { DayStory.sameCourse($0, course) } == true }) {
            return hit.title
        }
        if let category, !FocusCategories.isLife(category),
           let hit = ranked.first(where: { $0.category == category }) {
            return hit.title
        }
        return nil
    }

    func agentDigests(at now: Date = Date(), limit: Int = 8) -> [AgentHarness.Snapshot.WorkingThreadDigest] {
        graph.rankedActiveThreads(at: now, limit: limit).map { t in
            .init(
                id: t.id,
                title: t.title,
                category: t.category,
                course: t.course,
                state: t.state.rawValue,
                priority: t.priority,
                pinned: t.pinned,
                artifacts: Array(t.artifacts.prefix(6)),
                keywords: Array(t.keywords.prefix(10)),
                lastSeenAt: t.lastSeenAt
            )
        }
    }

    func debugSnapshot(at now: Date = Date()) -> [[String: Any]] {
        let iso = ISO8601DateFormatter()
        return graph.rankedActiveThreads(at: now, limit: 12).map { t in
            [
                "id": t.id,
                "title": t.title,
                "category": t.category,
                "course": t.course ?? "",
                "state": t.state.rawValue,
                "priority": t.priority,
                "pinned": t.pinned,
                "artifacts": Array(t.artifacts.prefix(6)),
                "keywords": Array(t.keywords.prefix(10)),
                "lastSeenAt": iso.string(from: t.lastSeenAt),
                "evidenceCount": t.evidenceCount,
            ]
        }
    }

    // MARK: - Live Ingestion

    func ingestEpisode(source: ScreenJournal.Row, understanding: CoachEpisode.Understanding, allowedCategories: [String]) {
        let ctx = currentCourseContext(at: source.at)
        let signal = WorkContext.Signal(
            app: source.app,
            title: source.title,
            url: source.url,
            text: source.text ?? "",
            summary: understanding.summary,
            topic: understanding.topic,
            course: understanding.course,
            category: understanding.category ?? source.category,
            concepts: understanding.concepts,
            activity: understanding.activity,
            at: source.at,
            source: .episode
        )
        let changed = graph.ingest(signal, allowedCategories: allowedCategories, courseContext: ctx)
        if !changed.isEmpty {
            publishSnapshot()
            scheduleSave()
        }
    }

    func ingestLocalSample(
        app: String,
        title: String,
        url: String?,
        text: String,
        summary: String,
        category: String?,
        course: String?,
        at now: Date,
        allowedCategories: [String]
    ) {
        let ctx = currentCourseContext(at: now)
        let signal = WorkContext.Signal(
            app: app,
            title: title,
            url: url,
            text: String(text.prefix(1600)),
            summary: summary,
            topic: summary,
            course: course,
            category: category,
            concepts: [],
            activity: nil,
            at: now,
            source: .liveScreen
        )
        let changed = graph.ingest(signal, allowedCategories: allowedCategories, courseContext: ctx)
        if !changed.isEmpty {
            publishSnapshot()
            scheduleSave()
        }
    }

    func ingestUserCorrection(app: String, title: String, url: String? = nil, category: String, course: String? = nil, at now: Date = Date()) {
        graph.ingestUserCorrection(app: app, title: title, url: url, category: category, course: course, at: now)
        publishSnapshot()
        saveNow()
    }

    func ingestCommitment(action: String, category: String, at now: Date = Date()) {
        let allowed = candidateCategories()
        graph.ingestCommitment(action: action, category: category, allowedCategories: allowed, at: now)
        publishSnapshot()
        saveNow()
    }

    // MARK: - User & Agent Controls

    func togglePin(_ id: String) {
        let isPinned = graph.state.threads.first(where: { $0.id == id })?.pinned ?? false
        graph.setPinned(id, pinned: !isPinned, at: Date())
        publishSnapshot()
        saveNow()
    }

    func markCompleted(_ id: String) {
        graph.setState(id, state: .completed, at: Date())
        publishSnapshot()
        saveNow()
    }

    func forget(_ id: String) {
        graph.remove(id, at: Date())
        publishSnapshot()
        saveNow()
    }

    func applyAgentUpdate(_ payload: AgentHarness.InboxCommand.UpdateWorkContextPayload, at now: Date = Date()) {
        switch payload.action.lowercased() {
        case "pin":
            if let id = payload.threadID { graph.setPinned(id, pinned: true, at: now) }
        case "unpin":
            if let id = payload.threadID { graph.setPinned(id, pinned: false, at: now) }
        case "complete", "done":
            if let id = payload.threadID { graph.setState(id, state: .completed, at: now) }
        case "remove", "forget":
            if let id = payload.threadID { graph.remove(id, at: now) }
        case "upsert":
            guard let title = payload.title, !title.isEmpty,
                  let category = payload.category, !category.isEmpty else { return }
            let id = payload.threadID ?? "agent:\(title.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.prefix(5).joined(separator: "-"))"
            let thread = WorkContext.Thread(
                id: id,
                title: title,
                category: category,
                course: payload.course,
                state: .planned,
                priority: payload.priority ?? 1,
                keywords: payload.keywords ?? [],
                artifacts: payload.artifacts ?? [],
                nextActions: payload.nextActions ?? [],
                sources: [.agent],
                createdAt: now,
                lastSeenAt: now,
                lastWorkedAt: nil,
                evidenceCount: 2,
                confirmedByUser: true,
                pinned: (payload.priority ?? 2) == 1,
                expiresAt: now.addingTimeInterval(7 * 86400)
            )
            graph.upsert(thread, at: now)
        default:
            return
        }
        publishSnapshot()
        saveNow()
    }

    // MARK: - Cold-Start Backfill & Structured Signals

    private func bootstrapIfNeeded() async {
        let now = Date()
        refreshStructuredSignals(at: now)
        // On first launch (empty persisted state) or if stale, replay the last 7 days of episodes
        // so the working context immediately reflects recent planning & coursework.
        if graph.state.threads.filter({ $0.sources.contains(.episode) || $0.sources.contains(.planning) }).isEmpty
            || now.timeIntervalSince(graph.state.updatedAt) > 6 * 3600 {
            let allowed = candidateCategories()
            let ctx = currentCourseContext(at: now)
            let episodesFolder = Self.episodesDir
            let records: [CoachEpisode.Record] = await Task.detached(priority: .utility) {
                Self.loadRecentEpisodes(days: 7, from: episodesFolder, now: now)
            }.value
            if !records.isEmpty {
                for rec in records {
                    let signal = WorkContext.Signal(
                        app: rec.source.app,
                        title: rec.source.title,
                        url: rec.source.url,
                        text: "",
                        summary: rec.understanding.summary,
                        topic: rec.understanding.topic,
                        course: rec.understanding.course,
                        category: rec.understanding.category ?? rec.source.category,
                        concepts: rec.understanding.concepts,
                        activity: rec.understanding.activity,
                        at: rec.source.at,
                        source: .episode
                    )
                    graph.ingest(signal, allowedCategories: allowed, courseContext: ctx)
                }
            }
        }
        graph.prune(at: now)
        publishSnapshot()
        saveNow()
    }

    private func refreshStructuredSignals(at now: Date = Date()) {
        let allowed = candidateCategories()
        guard !allowed.isEmpty else { return }

        // 1. Enrolled courses with upcoming exams + shaky notebook items
        if WorkspaceProfileStore.shared.isEnabled(.courses) || WorkspaceProfileStore.shared.isLegacyPersonalInstall {
            let hubCourses = CourseHubStore.shared.courses
            let exams: [(courseCode: String, kind: String, daysUntil: Int)] = hubCourses.compactMap { c in
                guard let days = c.daysUntilExam, let kind = c.nextExam?.kind else { return nil }
                return (c.entry.code, kind, days)
            }
            var shaky: [String: [String]] = [:]
            for c in hubCourses {
                shaky[c.entry.code] = c.shaky.filter { !$0.isSolid }.prefix(6).map(\.text)
            }
            if !exams.isEmpty {
                graph.ingestCourseSchedule(
                    courses: CoachCourse.activeRoster,
                    upcomingExams: exams,
                    shakyByCourse: shaky,
                    allowedCategories: allowed,
                    at: now
                )
            }
        }

        // 2. Today's written commitment / next-block action
        if let todayPlan = NextBlockStore.shared.plan(for: now), !todayPlan.action.isEmpty,
           let cat = todayPlan.category, !cat.isEmpty {
            graph.ingestCommitment(action: todayPlan.action, category: cat, allowedCategories: allowed, at: now)
        }
    }

    // MARK: - Helpers & Persistence

    private func candidateCategories() -> [String] {
        (settings?.tags ?? WorkspaceTaxonomy.active.tagNames).filter { !FocusCategories.notFromScreen.contains($0) }
    }

    private func currentCourseContext(at now: Date) -> CoachCourse.Context {
        let calendar = ClassCalendar.shared
        return CoachCourse.Context(
            coursePrefixes: calendar.coursePrefixes,
            classes: calendar.classes(on: now).map {
                CoachCourse.ClassEvent(start: $0.start, end: $0.end, title: $0.title)
            }
        )
    }

    private func publishSnapshot() {
        let now = Date()
        activeThreads = graph.rankedActiveThreads(at: now, limit: 10)
        recentPlanningSummary = graph.state.recentPlanningSummary
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.saveNow()
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    func saveNow() {
        saveWork?.cancel()
        saveWork = nil
        let snapshot = graph.state
        let url = Self.fileURL
        ioQueue.async {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? enc.encode(snapshot) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private static func loadState(from url: URL) -> WorkContext.State? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(WorkContext.State.self, from: data)
    }

    private nonisolated static func loadRecentEpisodes(days: Int, from dir: URL, now: Date) -> [CoachEpisode.Record] {
        let cal = Calendar.current
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.timeZone = cal.timeZone
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var all: [CoachEpisode.Record] = []
        for offset in (0..<days).reversed() {
            guard let d = cal.date(byAdding: .day, value: -offset, to: now) else { continue }
            let url = dir.appendingPathComponent("\(fmt.string(from: d)).jsonl")
            guard let raw = try? String(contentsOf: url, encoding: .utf8) else { continue }
            for line in raw.split(whereSeparator: \.isNewline) {
                guard let data = line.data(using: .utf8),
                      let rec = try? dec.decode(CoachEpisode.Record.self, from: data) else { continue }
                all.append(rec)
            }
        }
        return all.sorted { $0.source.at < $1.source.at }
    }
}
