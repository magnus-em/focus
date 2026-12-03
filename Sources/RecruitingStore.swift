import Foundation
import Combine
import FocusCore

/// Event-sourced Recruiting Command Center store:
/// 1. Passively logs confirmed applications seen on screen (`Focus/recruiting/applications.jsonl`).
/// 2. Reconciles screen confirmations + Calendar OA/interview invites + explicit user edits/targets
///    into `Focus/recruiting/pipeline.json`.
/// 3. Automatically feeds the nearest real interview into `PrepStore` track tilt.
@MainActor
final class RecruitingStore: ObservableObject {
    static let shared = RecruitingStore()

    @Published private(set) var applications: [RecruitingEvidence.Application] = []
    @Published private(set) var doc: RecruitingPipeline.Document = RecruitingPipeline.Document()
    @Published private(set) var stats: RecruitingPipeline.FunnelStats = RecruitingPipeline.stats(for: [])
    @Published private(set) var pendingInvites: [RecruitingEvidence.Invite] = []
    private var dismissedInviteIDs: Set<String> = []
    private var sub: AnyCancellable?
    private var calendarSub: AnyCancellable?

    private struct InviteQueue: Codable {
        var pending: [RecruitingEvidence.Invite] = []
        var dismissed: Set<String> = []
    }

    nonisolated static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/recruiting/applications.jsonl")
    }

    nonisolated static var pipelineURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/recruiting/pipeline.json")
    }

    nonisolated static var invitesURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/recruiting/pending-invites.json")
    }

    private init() {
        applications = Self.load()
        doc = Self.loadPipeline()
        let iq = Self.loadInvites()
        pendingInvites = iq.pending
        dismissedInviteIDs = iq.dismissed
        if WorkspaceProfileStore.shared.isLegacyPersonalInstall {
            seedAndurilIfMissing()
        }
        stats = RecruitingPipeline.stats(for: doc.entries)
    }

    private func seedAndurilIfMissing() {
        let seedID = "seed-anduril-lattice-2026"
        if let idx = doc.entries.firstIndex(where: { $0.id == seedID && !$0.userEdited }),
           let d = doc.entries[idx].nextDate {
            let comps = Calendar.current.dateComponents([.year, .month, .day], from: d)
            if comps.year == 2026 && comps.month == 12 && comps.day == 4 {
                doc.entries[idx].nextDate = PrepTargetSeeds.defaultAndurilDate()
                doc.entries[idx].updatedAt = Date()
                savePipeline()
            }
            return
        }
        guard !doc.tombstones.contains(seedID),
              !doc.entries.contains(where: { $0.company.lowercased().contains("anduril") }) else { return }
        let provisional = PrepTargetSeeds.defaultAndurilDate()
        let entry = RecruitingPipeline.Entry(
            id: seedID,
            company: "Anduril (Lattice)",
            role: "SWE Intern — Software Platform",
            track: .swe,
            stage: .onsite,
            url: "https://www.anduril.com/careers/",
            nextDate: provisional,
            notes: "Tech screen (Nov 19, Dennis) DONE: Heaters ('towers & border crossings'). Awaiting final round: 60m coding + 30m HM behavioral.",
            source: .manual
        )
        doc.entries.insert(entry, at: 0)
        savePipeline()
    }

    var entries: [RecruitingPipeline.Entry] { doc.entries }

    func start() {
        guard sub == nil else { return }
        sub = ScreenJournalStore.shared.didStore.receive(on: DispatchQueue.main).sink { [weak self] row in
            guard let self, let text = row.text, row.privacy == .notBrowser || row.privacy == .regular else { return }
            if let app = RecruitingEvidence.application(title: row.title, url: row.url, text: text, app: row.app, at: row.at),
               !self.applications.contains(where: { $0.id == app.id }) {
                self.add(app)
            }
            if let invite = RecruitingEvidence.interviewInvite(title: row.title, url: row.url, text: text, app: row.app, at: row.at) {
                self.enqueueInvite(invite)
            }
        }
        calendarSub = ClassCalendar.shared.$exams
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }
        reconcile()
    }

    private func enqueueInvite(_ invite: RecruitingEvidence.Invite) {
        guard !dismissedInviteIDs.contains(invite.id),
              !pendingInvites.contains(where: { $0.id == invite.id }) else { return }
        // Don't prompt again if the pipeline already has this company at the same or later stage with this note.
        let key = RecruitingPipeline.companyKey(invite.company)
        if let existing = doc.entries.first(where: { $0.companyKey == key || $0.companyKey.contains(key) || key.contains($0.companyKey) }),
           existing.stage.order >= invite.stage.order,
           existing.notes.lowercased().contains(invite.summary.lowercased()) {
            return
        }
        pendingInvites = RecruitingEvidence.deduplicatedInvites([invite] + pendingInvites)
        saveInvites()
    }

    func acceptInvite(_ invite: RecruitingEvidence.Invite) {
        let key = RecruitingPipeline.companyKey(invite.company)
        if let idx = doc.entries.firstIndex(where: {
            !$0.companyKey.isEmpty && ($0.companyKey == key || $0.companyKey.contains(key) || key.contains($0.companyKey))
        }) {
            if invite.stage.order > doc.entries[idx].stage.order {
                doc.entries[idx].stage = invite.stage
            }
            if doc.entries[idx].nextAction.isEmpty {
                doc.entries[idx].nextAction = invite.summary
            }
            if !doc.entries[idx].notes.lowercased().contains(invite.summary.lowercased()) {
                let prefix = doc.entries[idx].notes.isEmpty ? "" : "\n"
                doc.entries[idx].notes += "\(prefix)Detected \(invite.at.formatted(date: .abbreviated, time: .omitted)): \(invite.summary)"
            }
            doc.entries[idx].updatedAt = Date()
            doc.entries[idx].userEdited = true
            doc.updatedAt = Date()
            savePipeline()
        } else {
            addEntry(
                company: invite.company,
                role: invite.track == .quant ? "Quant Intern" : (invite.track == .ml ? "ML Intern" : "SWE Intern"),
                track: invite.track,
                stage: invite.stage,
                nextAction: invite.summary,
                notes: "Detected from \(invite.source): \(invite.title)"
            )
        }
        pendingInvites.removeAll { $0.id == invite.id }
        dismissedInviteIDs.insert(invite.id)
        saveInvites()
        stats = RecruitingPipeline.stats(for: doc.entries)
        syncUpcomingInterviewToPrep()
    }

    func dismissInvite(_ invite: RecruitingEvidence.Invite) {
        pendingInvites.removeAll { $0.id == invite.id }
        dismissedInviteIDs.insert(invite.id)
        saveInvites()
    }

    func reconcile() {
        let now = Date()
        let start = Calendar.current.date(byAdding: .day, value: -14, to: now) ?? now
        let end = Calendar.current.date(byAdding: .day, value: 60, to: now) ?? now
        let calEvents = ClassCalendar.shared.allEvents(from: start, to: end)
        let merged = RecruitingPipeline.reconcile(doc: doc, applications: applications, calendarEvents: calEvents, now: now)
        if merged != doc {
            doc = merged
            savePipeline()
        }
        stats = RecruitingPipeline.stats(for: doc.entries, now: now)
        syncUpcomingInterviewToPrep(now: now)
    }

    func add(_ app: RecruitingEvidence.Application) {
        applications.append(app)
        applications = RecruitingEvidence.deduplicated(applications)
        guard let line = try? JSONEncoder().encode(app) else { return }
        let url = Self.fileURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd(); try? h.write(contentsOf: line + Data("\n".utf8)); try? h.close()
        } else {
            try? (line + Data("\n".utf8)).write(to: url, options: .atomic)
        }
        reconcile()
    }

    func remove(_ id: String) {
        applications.removeAll { $0.id == id }
        let data = applications.compactMap { try? JSONEncoder().encode($0) }.reduce(Data()) { $0 + $1 + Data("\n".utf8) }
        try? data.write(to: Self.fileURL, options: .atomic)
        deleteEntry(id: id)
    }

    // MARK: - Pipeline CRUD

    func addEntry(company: String, role: String, track: ProblemDomain, stage: RecruitingPipeline.Stage,
                  url: String = "", nextDate: Date? = nil, nextAction: String = "",
                  referral: String = "", notes: String = "") {
        let cleanCompany = company.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCompany.isEmpty else { return }
        let entry = RecruitingPipeline.Entry(
            company: cleanCompany,
            role: role.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Intern" : role.trimmingCharacters(in: .whitespacesAndNewlines),
            track: track,
            stage: stage,
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            appliedAt: stage == .target ? nil : Date(),
            nextDate: nextDate,
            nextAction: nextAction.trimmingCharacters(in: .whitespacesAndNewlines),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            referral: referral.trimmingCharacters(in: .whitespacesAndNewlines),
            source: .manual,
            updatedAt: Date(),
            userEdited: true
        )
        doc.entries.insert(entry, at: 0)
        doc.updatedAt = Date()
        savePipeline()
        stats = RecruitingPipeline.stats(for: doc.entries)
        syncUpcomingInterviewToPrep()
    }

    func updateEntry(_ updated: RecruitingPipeline.Entry) {
        guard let idx = doc.entries.firstIndex(where: { $0.id == updated.id }) else { return }
        var copy = updated
        copy.updatedAt = Date()
        copy.userEdited = true
        if copy.stage != .target && copy.appliedAt == nil { copy.appliedAt = Date() }
        doc.entries[idx] = copy
        doc.updatedAt = Date()
        savePipeline()
        stats = RecruitingPipeline.stats(for: doc.entries)
        syncUpcomingInterviewToPrep()
    }

    func setStage(id: String, stage: RecruitingPipeline.Stage) {
        guard let idx = doc.entries.firstIndex(where: { $0.id == id }) else { return }
        doc.entries[idx].stage = stage
        doc.entries[idx].updatedAt = Date()
        doc.entries[idx].userEdited = true
        if stage != .target && doc.entries[idx].appliedAt == nil {
            doc.entries[idx].appliedAt = Date()
        }
        doc.updatedAt = Date()
        savePipeline()
        stats = RecruitingPipeline.stats(for: doc.entries)
        syncUpcomingInterviewToPrep()
    }

    func deleteEntry(id: String) {
        if let existing = doc.entries.first(where: { $0.id == id }), existing.source != .manual {
            doc.tombstones.insert(id)
        }
        doc.entries.removeAll { $0.id == id }
        doc.updatedAt = Date()
        savePipeline()
        stats = RecruitingPipeline.stats(for: doc.entries)
        syncUpcomingInterviewToPrep()
    }

    func syncInterviewDateFromTarget(company: String, date: Date) {
        let key = RecruitingPipeline.companyKey(company)
        guard !key.isEmpty else { return }
        var changed = false
        for i in doc.entries.indices {
            let ek = doc.entries[i].companyKey
            if ek == key || (!ek.isEmpty && (ek.contains(key) || key.contains(ek))) {
                if let existing = doc.entries[i].nextDate,
                   Calendar.current.isDate(existing, inSameDayAs: date) { continue }
                doc.entries[i].nextDate = date
                doc.entries[i].updatedAt = Date()
                doc.entries[i].userEdited = true
                changed = true
            }
        }
        if changed {
            doc.updatedAt = Date()
            savePipeline()
            stats = RecruitingPipeline.stats(for: doc.entries)
        }
    }

    private func syncUpcomingInterviewToPrep(now: Date = Date()) {
        guard let prep = PrepStore.shared else { return }
        guard let nearest = RecruitingPipeline.nearestUpcomingInterview(in: doc.entries, now: now) else { return }
        // Keep matching target list dates synchronized with Recruiting entries.
        prep.syncTargetDateFromRecruiting(company: nearest.title, date: nearest.date)
        // Only auto-populate when Prep Hub has no upcoming interview or an expired one.
        if let existing = prep.state.config.upcomingInterview,
           (existing.daysLeft(from: now) ?? -1) >= 0,
           existing.title != nearest.title {
            return
        }
        if prep.state.config.upcomingInterview != nearest {
            prep.updateConfig { $0.upcomingInterview = nearest }
        }
    }

    // MARK: - Persistence

    private func savePipeline() {
        let url = Self.pipelineURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(doc) {
            try? data.write(to: url, options: .atomic)
        }
    }

    nonisolated static func loadPipeline() -> RecruitingPipeline.Document {
        guard let data = try? Data(contentsOf: pipelineURL) else { return RecruitingPipeline.Document() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(RecruitingPipeline.Document.self, from: data)) ?? RecruitingPipeline.Document()
    }

    private func saveInvites() {
        let url = Self.invitesURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(InviteQueue(pending: pendingInvites, dismissed: dismissedInviteIDs)) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private nonisolated static func loadInvites() -> InviteQueue {
        guard let data = try? Data(contentsOf: invitesURL) else { return InviteQueue() }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(InviteQueue.self, from: data)) ?? InviteQueue()
    }

    nonisolated static func load() -> [RecruitingEvidence.Application] {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        return RecruitingEvidence.deduplicated(text.split(separator: "\n").compactMap { try? dec.decode(RecruitingEvidence.Application.self, from: Data($0.utf8)) })
    }
}
