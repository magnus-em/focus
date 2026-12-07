import Foundation
import SwiftUI
import FocusCore

/// Continuously observes real Mac screen activity and evolves the user's `WorkspaceProfile`
/// categories, hints, and Tier-0 app priors against their natural-language life/work description.
/// Every synthesis and evolution pass is logged to `Focus/taxonomy-evolution.jsonl` for transparent
/// review and 1-click Undo.
@MainActor
final class TaxonomyEvolutionStore: ObservableObject {
    static let shared = TaxonomyEvolutionStore()

    struct PendingBanner: Equatable, Identifiable {
        let id: UUID
        let headline: String
        let changes: [String]
        let rationale: String
        let previousProfile: WorkspaceProfile
        let previousTags: [String]
        let previousLifeTags: [String]
    }

    @Published private(set) var recentEntries: [TaxonomyEvolver.AuditEntry] = []
    @Published private(set) var pendingBanner: PendingBanner?
    @Published private(set) var refining = false
    @Published private(set) var lastStatus: String = ""

    private weak var settings: AppSettings?
    private var timer: Timer?
    private var lastRunAt: Date {
        get { Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: "taxonomyEvolution.lastRunAt")) }
        set { UserDefaults.standard.set(newValue.timeIntervalSince1970, forKey: "taxonomyEvolution.lastRunAt") }
    }
    private var lastObservedMinutesAtRun: Double {
        get { UserDefaults.standard.double(forKey: "taxonomyEvolution.lastObservedMins") }
        set { UserDefaults.standard.set(newValue, forKey: "taxonomyEvolution.lastObservedMins") }
    }

    nonisolated static var logURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("taxonomy-evolution.jsonl")
    }

    private init() {
        recentEntries = Self.loadRecentEntries()
    }

    func start(settings: AppSettings) {
        self.settings = settings
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkScheduledEvolution()
            }
        }
    }

    func logOnboardingSynthesis(description: String, plan: TaxonomyEvolver.InitialPlan) {
        let entry = TaxonomyEvolver.AuditEntry(
            trigger: "onboarding",
            engine: plan.engine,
            userLifeDescription: description,
            observedMinutes: 0,
            windowCount: 0,
            uncertainMinutes: 0,
            proposal: TaxonomyEvolver.Proposal(rationale: plan.rationale),
            appliedSummary: plan.categories.map { "Started with \($0.name): \($0.hint)" },
            beforeCategories: [],
            afterCategories: plan.categories.map(\.name)
        )
        appendEntry(entry)
    }

    func checkScheduledEvolution() async {
        let profileStore = WorkspaceProfileStore.shared
        guard profileStore.profile.adaptiveCategoriesEnabled,
              !profileStore.isLegacyPersonalInstall,
              settings?.hasCompletedOnboarding == true,
              !refining else { return }

        let now = Date()
        let isFirstRun = lastRunAt.timeIntervalSince1970 <= 0
        let cooldown: TimeInterval = isFirstRun ? 20 * 60 : 90 * 60
        if !isFirstRun && now.timeIntervalSince(lastRunAt) < cooldown { return }

        let todayRuns = recentEntries.filter { Calendar.current.isDateInToday($0.at) && $0.trigger != "onboarding" }.count
        if todayRuns >= 6 { return }

        let digest = await buildEvidenceDigest(windowHours: 48)
        let neededMins: Double = isFirstRun ? 25 : 45
        guard digest.totalObservedMinutes >= neededMins else { return }
        if !isFirstRun && abs(digest.totalObservedMinutes - lastObservedMinutesAtRun) < 25 { return }

        await runEvolution(trigger: isFirstRun ? "first-day-auto" : "scheduled", prebuiltDigest: digest)
    }

    func refineNow(trigger: String = "manual") async {
        await runEvolution(trigger: trigger, prebuiltDigest: nil)
    }

    func dismissBanner() {
        pendingBanner = nil
    }

    func undoPendingBanner() {
        guard let banner = pendingBanner else { return }
        WorkspaceProfileStore.shared.applyEvolvedProfile(banner.previousProfile, settings: settings)
        if let settings {
            settings.tags = banner.previousTags
            settings.lifeTags = banner.previousLifeTags
        }
        let undoEntry = TaxonomyEvolver.AuditEntry(
            trigger: "undo",
            engine: "user",
            userLifeDescription: banner.previousProfile.userLifeDescription,
            observedMinutes: 0,
            windowCount: 0,
            uncertainMinutes: 0,
            proposal: TaxonomyEvolver.Proposal(rationale: "User undid automatic category refinement"),
            appliedSummary: ["Reverted to: \(banner.previousProfile.focusTagNames.joined(separator: ", "))"],
            beforeCategories: WorkspaceProfileStore.shared.profile.focusTagNames,
            afterCategories: banner.previousProfile.focusTagNames,
            undone: true
        )
        appendEntry(undoEntry)
        pendingBanner = nil
        lastStatus = "Reverted last category change."
    }

    // MARK: - Core Evolution Pass

    private func runEvolution(trigger: String, prebuiltDigest: TaxonomyEvolver.EvidenceDigest?) async {
        guard !refining else { return }
        refining = true
        defer { refining = false }

        let profileStore = WorkspaceProfileStore.shared
        let beforeProfile = profileStore.profile
        let beforeTags = settings?.tags ?? beforeProfile.tagNames
        let beforeLifeTags = settings?.lifeTags ?? beforeProfile.lifeTagNames

        let digest = if let prebuiltDigest { prebuiltDigest } else { await buildEvidenceDigest(windowHours: 48) }
        guard digest.totalObservedMinutes >= 5 else {
            lastStatus = "Keep working a bit longer — Focus needs at least 5m of observed activity to refine categories."
            return
        }

        let (proposal, engine) = await TaxonomyEvolver.propose(
            digest: digest,
            profile: beforeProfile,
            grokClient: Coach.client
        )

        let (updated, summaries, structural) = TaxonomyEvolver.applyProposal(proposal, to: beforeProfile)
        let now = Date()
        lastRunAt = now
        lastObservedMinutesAtRun = digest.totalObservedMinutes

        if !summaries.isEmpty {
            profileStore.applyEvolvedProfile(updated, settings: settings)
        }

        let uncertainMins = digest.uncertainWindows.reduce(0.0) { $0 + $1.minutes }
        let entry = TaxonomyEvolver.AuditEntry(
            at: now,
            trigger: trigger,
            engine: engine,
            userLifeDescription: beforeProfile.userLifeDescription,
            observedMinutes: digest.totalObservedMinutes,
            windowCount: digest.observedWindows.count,
            uncertainMinutes: uncertainMins,
            proposal: proposal,
            appliedSummary: summaries,
            beforeCategories: beforeProfile.focusTagNames,
            afterCategories: updated.focusTagNames
        )
        appendEntry(entry)

        if !structural.isEmpty {
            let headline = structural.count == 1
                ? "Focus refined a category from your work"
                : "Focus refined \(structural.count) categories from your work"
            pendingBanner = PendingBanner(
                id: entry.id,
                headline: headline,
                changes: summaries,
                rationale: proposal.rationale,
                previousProfile: beforeProfile,
                previousTags: beforeTags,
                previousLifeTags: beforeLifeTags
            )
            AutopilotToast.shared.showNotice(
                title: headline,
                detail: summaries.first ?? proposal.rationale,
                accent: CategoryGroup.school.color
            )
            lastStatus = summaries.joined(separator: " · ")
        } else if !summaries.isEmpty {
            lastStatus = summaries.joined(separator: " · ")
        } else {
            lastStatus = proposal.rationale.isEmpty ? "Categories already fit your recent work." : proposal.rationale
        }
    }

    // MARK: - Digest Gathering

    private func buildEvidenceDigest(windowHours: Int) async -> TaxonomyEvolver.EvidenceDigest {
        let now = Date()
        let start = now.addingTimeInterval(-Double(windowHours) * 3600)
        let profile = WorkspaceProfileStore.shared.profile
        let liveSpans = ScreenWatcher.shared.spans
        let ignored = Set(ScreenWatcher.userIgnored.keys)
        let privateApps = ScreenWatcher.privateApps
        let ownBundles = ScreenWatcher.ownBundles
        let threads = WorkContextStore.shared.activeThreads.prefix(8).map { "\($0.title) [\($0.category)]" }

        return await Task.detached(priority: .utility) {
            let archived = ScreenArchive.spans(from: start, to: now)
            let spans = (archived + liveSpans).filter {
                $0.end > start && $0.start < now
                    && !ignored.contains($0.bundleID)
                    && !privateApps.contains($0.bundleID)
                    && !ownBundles.contains($0.bundleID)
                    && !$0.bundleID.hasPrefix("ios:")
                    && $0.summary != "Private"
            }

            let timelineEvents = WindowTimelineRecorder.events(from: start, to: now)
            var hostByWindow: [String: String] = [:]
            for e in timelineEvents where e.kind == .window {
                if let bundle = e.bundle, let url = e.url, let host = URL(string: url)?.host?.lowercased() {
                    let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                    hostByWindow["\(bundle)|\(e.title ?? "")"] = cleanHost
                }
            }

            struct Agg {
                var app: String
                var bundle: String
                var title: String
                var host: String?
                var category: String?
                var uncertain: Bool
                var minutes: Double
                var summary: String
            }
            var byWin: [String: Agg] = [:]
            var minsByCat: [String: Double] = [:]
            var totalMins = 0.0

            for s in spans {
                let dur = min(s.end, now).timeIntervalSince(max(s.start, start)) / 60
                guard dur > 0 else { continue }
                totalMins += dur
                if let c = s.category { minsByCat[c, default: 0] += dur }
                let cleanTitle = String(s.title.prefix(120))
                let key = "\(s.bundleID)|\(cleanTitle)"
                let host = hostByWindow[key]
                if var cur = byWin[key] {
                    cur.minutes += dur
                    if let c = s.category { cur.category = c }
                    cur.uncertain = cur.uncertain && (s.uncertain ?? false)
                    if cur.host == nil { cur.host = host }
                    byWin[key] = cur
                } else {
                    byWin[key] = Agg(
                        app: s.app, bundle: s.bundleID, title: cleanTitle, host: host,
                        category: s.category, uncertain: (s.uncertain ?? false) || s.category == nil,
                        minutes: dur, summary: String(s.summary.prefix(100))
                    )
                }
            }

            let allWindows = byWin.values
                .filter { $0.minutes >= 1 }
                .sorted { $0.minutes > $1.minutes }
                .map {
                    TaxonomyEvolver.ObservedWindow(
                        app: $0.app, bundle: $0.bundle, title: $0.title, host: $0.host,
                        category: $0.category, uncertain: $0.uncertain, minutes: $0.minutes, summary: $0.summary
                    )
                }

            let uncertainWindows = allWindows.filter { $0.uncertain || $0.category == nil }.prefix(15)
            let corrections = ScreenWatcher.corrections(from: start, to: now).suffix(12).compactMap { c -> TaxonomyEvolver.CorrectionSummary? in
                guard let to = c.toCategory else { return nil }
                return TaxonomyEvolver.CorrectionSummary(window: "\(c.app): \(String(c.title.prefix(80)))", from: c.wasCategory, to: to)
            }
            let catSummaries = profile.categories.filter { $0.role.isFocus }.map { def in
                TaxonomyEvolver.CategorySummary(
                    name: def.name,
                    hint: def.classifierHint,
                    minutes: minsByCat[def.name] ?? 0,
                    appPriorsCount: def.appPriors.count
                )
            }
            return TaxonomyEvolver.EvidenceDigest(
                userLifeDescription: profile.userLifeDescription.isEmpty ? profile.personaSummary : profile.userLifeDescription,
                currentFocusCategories: catSummaries,
                observedWindows: Array(allWindows.prefix(35)),
                uncertainWindows: Array(uncertainWindows),
                recentCorrections: Array(corrections),
                workContextThreads: threads,
                totalObservedMinutes: totalMins
            )
        }.value
    }

    // MARK: - Persistence

    private func appendEntry(_ entry: TaxonomyEvolver.AuditEntry) {
        recentEntries.insert(entry, at: 0)
        recentEntries = Array(recentEntries.prefix(30))
        let url = Self.logURL
        Task.detached(priority: .utility) {
            let enc = JSONEncoder()
            enc.dateEncodingStrategy = .iso8601
            guard let data = try? enc.encode(entry), let line = String(data: data, encoding: .utf8) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let payload = Data((line + "\n").utf8)
            if FileManager.default.fileExists(atPath: url.path),
               let fh = try? FileHandle(forWritingTo: url) {
                defer { try? fh.close() }
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: payload)
            } else {
                try? payload.write(to: url, options: .atomic)
            }
        }
    }

    nonisolated private static func loadRecentEntries() -> [TaxonomyEvolver.AuditEntry] {
        guard let raw = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return raw.split(separator: "\n")
            .compactMap { try? dec.decode(TaxonomyEvolver.AuditEntry.self, from: Data($0.utf8)) }
            .sorted { $0.at > $1.at }
            .prefix(30)
            .map { $0 }
    }
}
