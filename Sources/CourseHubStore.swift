import Foundation
import Combine
import FocusCore

/// Aggregates Course Pages, Misconception / Shaky Notebook, and Pull-Based Finals Drills
/// off the main thread from `Focus/days/*.json`, `ClassCalendar`, and `CourseRosterStore`.
@MainActor
final class CourseHubStore: ObservableObject {
    static let shared = CourseHubStore()

    @Published private(set) var courses: [CourseHub.CourseSummary] = []
    @Published private(set) var progress: CourseHub.Progress = CourseHub.Progress()
    @Published private(set) var loading = false

    var totalOpenShaky: Int { courses.reduce(0) { $0 + $1.openShakyCount } }

    private var refreshTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    private static let progressURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Focus/courses/progress.json")

    private init() {
        loadProgress()
        CourseRosterStore.shared.$doc
            .dropFirst()
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
        ClassCalendar.shared.$exams
            .dropFirst()
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &cancellables)
    }

    func refresh() {
        let roster = CourseRosterStore.shared.doc.entries
        let exams = ClassCalendar.shared.exams
        let currentProgress = progress
        let allSpans = ScreenWatcher.shared.spans
        let ignored = Set(ScreenWatcher.userIgnored.keys)
        let now = Date()
        loading = courses.isEmpty

        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            let built = await Task.detached(priority: .utility) { () -> [CourseHub.CourseSummary] in
                let records = Self.loadAllDayRecords()
                let (m7, m21) = Self.courseMinutes(spans: allSpans, ignored: ignored, now: now)
                return CourseHub.build(
                    roster: roster, records: records, exams: exams,
                    minutesByCourse7d: m7, minutesByCourse21d: m21,
                    progress: currentProgress, now: now
                )
            }.value
            guard !Task.isCancelled, let self else { return }
            self.courses = built
            self.loading = false
        }
    }

    func toggleShakySolid(_ id: String) {
        if progress.solidShakyIDs.contains(id) {
            progress.solidShakyIDs.remove(id)
        } else {
            progress.solidShakyIDs.insert(id)
        }
        saveProgress()
        refresh()
    }

    func dismissShaky(_ id: String) {
        progress.dismissedShakyIDs.insert(id)
        saveProgress()
        refresh()
    }

    func addTopic(course: String, topic: String) {
        let clean = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        var list = progress.customTopics[course] ?? []
        if !list.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            list.append(clean)
            progress.customTopics[course] = list
            saveProgress()
            refresh()
        }
    }

    func recordDrillResult(question: CourseHub.DrillQuestion, confidence: Int, grade: Int, recallStore: RecallStore? = nil) {
        progress.questionGrades[question.id] = CourseHub.Progress.QuestionResult(grade: grade, answeredAt: Date())
        if question.fromShaky, grade >= 2 {
            let shakyID = String(question.id.dropFirst("shaky:".count))
            progress.solidShakyIDs.insert(shakyID)
        }
        // Log calibration into Focus/coach/calibration.jsonl
        let calURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/coach/calibration.jsonl")
        let entry = CoachLog.Calibration(
            at: Date(), course: question.course,
            topic: question.topic, confidence: confidence, grade: grade
        )
        try? CoachLog.append(entry, to: calURL)

        // Promote missed/partial questions to RecallStore spaced repetition cards if requested
        if let recallStore, grade < 2 {
            let item = recallStore.addItem(
                course: question.course, prompt: question.prompt,
                answer: question.answer, kind: .concept
            )
            recallStore.record(item, response: "", grade: grade == 0 ? .forgot : .partial, hinted: false,
                               seconds: 0, aiScore: nil, aiFeedback: "")
        }

        saveProgress()
        refresh()
    }

    func summary(for code: String) -> CourseHub.CourseSummary? {
        courses.first { DayStory.sameCourse($0.entry.code, code) }
    }

    // MARK: - Persistence & Disk Loading

    private func loadProgress() {
        guard let data = try? Data(contentsOf: Self.progressURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let decoded = try? dec.decode(CourseHub.Progress.self, from: data) {
            progress = decoded
        }
    }

    private func saveProgress() {
        let url = Self.progressURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(progress) {
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated static func loadAllDayRecords() -> [CoachDay.Record] {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/days", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? decoder.decode(CoachDay.Record.self, from: $0) }
        }
    }

    nonisolated private static func courseMinutes(spans: [ScreenSpan], ignored: Set<String>, now: Date) -> ([String: Double], [String: Double]) {
        let cal = Calendar.current
        let todayEnd = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        let cut7 = cal.date(byAdding: .day, value: -7, to: todayEnd) ?? now
        let cut28 = cal.date(byAdding: .day, value: -28, to: todayEnd) ?? now
        var m7: [String: Double] = [:], m21: [String: Double] = [:]
        for s in spans where s.end > cut28 && s.start < todayEnd && !ignored.contains(s.bundleID) {
            guard let course = s.course, !course.isEmpty else { continue }
            let mins = max(0, min(s.end, todayEnd).timeIntervalSince(max(s.start, cut28))) / 60
            if s.start >= cut7 {
                m7[course, default: 0] += mins
            } else {
                m21[course, default: 0] += mins
            }
        }
        return (m7, m21)
    }
}
