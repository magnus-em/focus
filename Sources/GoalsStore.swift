import Foundation
import Combine
import FocusCore

/// Your goals (`Goals.Document`), synced through iCloud key-value storage so
/// the phone sees the same list. Edits append to the history.
@MainActor
final class GoalsStore: ObservableObject {
    static let shared = GoalsStore()
    @Published private(set) var doc: Goals.Document
    let changed = PassthroughSubject<Void, Never>()
    private var observer: NSObjectProtocol?

    private init() {
        if let d = Goals.Document.decode(UserDefaults.standard.string(forKey: Goals.key)) {
            doc = d
        } else if WorkspaceProfileStore.shared.isLegacyPersonalInstall {
            doc = Goals.seed()
            if let s = doc.encoded() { SyncedDefaults.shared.set(s, forKey: Goals.key) }
        } else {
            let focusTags = WorkspaceProfileStore.shared.profile.focusTagNames
            let primary = focusTags.first ?? "Deep Work"
            let goal = Goals.Goal(
                title: primary,
                why: "Consistent daily distraction-free focus.",
                categories: focusTags,
                weeklyHours: Double(WorkspaceProfileStore.shared.profile.defaultDailyGoalHours * 5),
                dailyMinutes: 60
            )
            doc = Goals.Document(goals: [goal], history: [Goals.Change(at: Date(), summary: "Started with \(primary)")])
            if let s = doc.encoded() { SyncedDefaults.shared.set(s, forKey: Goals.key) }
        }
        observer = NotificationCenter.default.addObserver(forName: SyncedDefaults.didImportRemoteChanges, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let d = Goals.Document.decode(UserDefaults.standard.string(forKey: Goals.key)), d != self.doc else { return }
                self.doc = d
                self.changed.send()
            }
        }
    }

    var active: [Goals.Goal] { doc.active }
    var avoided: [Goals.Goal] { doc.active.filter(\.avoided) }

    func save(_ goals: [Goals.Goal]) {
        var next = doc
        let now = Date()
        let old = Dictionary(uniqueKeysWithValues: doc.goals.map { ($0.id, $0) })
        next.goals = goals.map { g in
            var g = g
            if let o = old[g.id], o != g { g.updatedAt = now }
            return g
        }
        let lines = Goals.describe(from: doc, to: next)
        guard !lines.isEmpty || next.goals != doc.goals else { return }
        next.history += lines.map { Goals.Change(at: now, summary: $0) }
        next.history = Array(next.history.suffix(200))
        commit(next)
    }

    func markReviewed() {
        var next = doc
        next.reviewedAt = Date()
        next.history.append(Goals.Change(at: Date(), summary: "Reviewed goals, no changes"))
        commit(next)
    }

    /// Re-aligns the auto-seeded starter goal when the user picks a preset or finishes onboarding,
    /// leaving custom user-edited goals untouched.
    func syncStarterGoalIfUnedited(for profile: WorkspaceProfile) {
        guard !profile.isLegacyPersonalInstall else { return }
        let isUneditedStarter = doc.goals.count <= 1
            && doc.history.count <= 1
            && (doc.history.isEmpty || doc.history.first?.summary.hasPrefix("Started with ") == true)
        guard isUneditedStarter else { return }
        let focusTags = profile.focusTagNames
        guard !focusTags.isEmpty else { return }
        let title: String = {
            switch profile.preset {
            case .researcher: return "Research & Study"
            case .student: return "Coursework & Study"
            case .softwareEngineer: return "Deep Engineering"
            case .financeConsulting: return "Analytical Work"
            default: return focusTags.first ?? "Deep Work"
            }
        }()
        let goal = Goals.Goal(
            title: title,
            why: "Consistent daily distraction-free focus.",
            categories: focusTags,
            weeklyHours: Double(profile.defaultDailyGoalHours * 5),
            dailyMinutes: 60
        )
        commit(Goals.Document(goals: [goal], history: [Goals.Change(at: Date(), summary: "Started with \(title)")]))
    }

    private func commit(_ next: Goals.Document) {
        doc = next
        if let s = next.encoded() { SyncedDefaults.shared.set(s, forKey: Goals.key) }
        changed.send()
    }
}
