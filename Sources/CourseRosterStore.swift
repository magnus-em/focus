import Foundation
import Combine
import FocusCore

/// Synced, editable course roster (`courses.v1` in `SyncedDefaults`) powering
/// class detection, exams, Wrong? picker, Course Pages, and AI prompts across semesters.
@MainActor
final class CourseRosterStore: ObservableObject {
    static let shared = CourseRosterStore()

    @Published private(set) var doc: CoachCourse.RosterDocument
    @Published private(set) var discoveredCalendarCodes: [String] = []
    private var sub: AnyCancellable?

    private init() {
        let saved = CoachCourse.RosterDocument.decode(UserDefaults.standard.string(forKey: CoachCourse.rosterKey))
        let defaultEntries = WorkspaceProfileStore.shared.isLegacyPersonalInstall ? CoachCourse.defaultRoster : []
        let initial = saved ?? CoachCourse.RosterDocument(currentSemester: Self.currentSemesterLabel(), entries: defaultEntries)
        self.doc = initial
        CoachCourse.setRoster(initial.entries, allowEmpty: !WorkspaceProfileStore.shared.isLegacyPersonalInstall)
        sub = NotificationCenter.default.publisher(for: SyncedDefaults.didImportRemoteChanges)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reloadFromDefaults() }
    }

    private static func currentSemesterLabel(now: Date = Date()) -> String {
        let cal = Calendar.current
        let month = cal.component(.month, from: now)
        let year = cal.component(.year, from: now)
        let term = month <= 5 ? "Spring" : (month <= 8 ? "Summer" : "Fall")
        return "\(term) \(year)"
    }

    var activeEntries: [CoachCourse.RosterEntry] { doc.active }
    var archivedEntries: [CoachCourse.RosterEntry] { doc.entries.filter(\.archived) }

    func save(_ entries: [CoachCourse.RosterEntry], semester: String? = nil) {
        doc.entries = entries
        if let semester, !semester.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            doc.currentSemester = semester.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        doc.updatedAt = Date()
        CoachCourse.setRoster(doc.entries)
        if let encoded = doc.encoded() {
            SyncedDefaults.shared.set(encoded, forKey: CoachCourse.rosterKey)
        }
        ClassCalendar.shared.reloadForRosterChange()
    }

    func add(code: String, name: String, category: String, aliases: [String], semester: String? = nil) {
        let entry = CoachCourse.RosterEntry(
            code: code, name: name, category: category, aliases: aliases,
            semester: semester ?? doc.currentSemester, archived: false
        )
        guard !entry.code.isEmpty else { return }
        var next = doc.entries
        if let idx = next.firstIndex(where: { DayStory.sameCourse($0.code, entry.code) }) {
            next[idx] = entry
        } else {
            next.append(entry)
        }
        save(next)
    }

    func update(_ entry: CoachCourse.RosterEntry) {
        var next = doc.entries
        if let idx = next.firstIndex(where: { $0.id == entry.id }) {
            next[idx] = entry
            save(next)
        }
    }

    func setArchived(_ id: UUID, archived: Bool) {
        var next = doc.entries
        if let idx = next.firstIndex(where: { $0.id == id }) {
            next[idx].archived = archived
            save(next)
        }
    }

    func delete(_ id: UUID) {
        var next = doc.entries
        next.removeAll { $0.id == id }
        save(next)
    }

    func archiveCurrentAndStartSemester(_ newSemester: String) {
        let trimmed = newSemester.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let archived = doc.entries.map { entry -> CoachCourse.RosterEntry in
            var copy = entry
            copy.archived = true
            return copy
        }
        save(archived, semester: trimmed)
    }

    func scanCalendarForNewCourses() {
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -14, to: now) ?? now
        let end = Calendar.current.date(byAdding: .day, value: 90, to: now) ?? now
        let titles = ClassCalendar.shared.allEvents(from: start, to: end).map(\.title)
        discoveredCalendarCodes = CoachCourse.discoverCalendarCourses(titles: titles, existing: doc.entries)
    }

    private func reloadFromDefaults() {
        guard let decoded = CoachCourse.RosterDocument.decode(UserDefaults.standard.string(forKey: CoachCourse.rosterKey)) else { return }
        doc = decoded
        CoachCourse.setRoster(doc.entries)
        ClassCalendar.shared.reloadForRosterChange()
    }
}
