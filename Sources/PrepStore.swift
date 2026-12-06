import Foundation
import Combine
import AppKit
import UserNotifications
import FocusCore

@MainActor
final class PrepStore: ObservableObject {
    static weak var shared: PrepStore?
    static let nudgeID = "prep-daily-nudge"

    let lcCatalog: LeetCodeCatalog
    private let problemStore: ProblemStore
    private let sessionStore: SessionStore
    private let settings: AppSettings
    weak var timer: TimerManager?
    var openPrepHub: (() -> Void)?

    @Published private(set) var catalog: [PrepItem] = []
    @Published private(set) var reps: [PrepRep] = []
    @Published private(set) var state = PrepPersistedState()
    @Published private(set) var reviewStates: [String: PrepScheduler.ReviewState] = [:]
    @Published private(set) var dueQueue: [PrepScheduler.ReviewState] = []
    @Published private(set) var dailyPlan: PrepPlanner.Plan = PrepPlanner.Plan(budgetMinutes: 90, slots: [], summary: "", trackOrder: ProblemDomain.allCases)
    /// Ticks once a second ONLY while a stopwatch or mock interview is running.
    @Published private(set) var now = Date()
    @Published var pendingDebrief: CompletedStopwatch?
    @Published var pendingSyncForDebrief: PendingSyncRep?
    @Published var activeMock: PrepMockSession?
    @Published var finishedMockForDebrief: PrepMockSession?
    @Published var ideLaunchStatus: String?
    @Published private(set) var targetLists: [PrepTargetList] = []
    @Published private(set) var todayDetectedActivity: [PrepScreenActivity.DetectedProblem] = []
    @Published var selectedBudget: Int = 90 {
        didSet {
            if selectedBudget != oldValue {
                rebuildPlan()
            }
        }
    }
    @Published private(set) var syncStatus: SyncStatus?
    @Published private(set) var historyStatus: HistoryStatus?
    @Published private(set) var syncing = false

    struct SyncStatus {
        let at: Date
        let profile: LeetCodeSync.Profile?
        let queued: Int
        let error: String?
    }

    struct HistoryStatus {
        let at: Date
        let history: LeetCodeSync.History?
        let queued: Int
        let importedUnrated: Int
        let error: String?
    }

    private(set) var byID: [String: PrepItem] = [:]
    private(set) var bySlug: [String: PrepItem] = [:]
    private var byNormalizedTitle: [String: PrepItem] = [:]
    private(set) var solvedItemIDs: Set<String> = []
    private(set) var historyAsk: Double = 0

    private var swapOffsets: [String: Int] = [:]
    private var skippedToday: Set<String> = []
    private var dismissedDetectedToday: Set<String> = []
    private var observedPracticeSlugsToday: [String: (seconds: Double, lastSeen: Date)] = [:]
    private var skippedDay: Date = Calendar.current.startOfDay(for: Date())
    private var screenSlug: String?
    private var screenAt: Date?
    private var lastLeetCodeActivityAt: Date?
    private var lastAutoSyncAt: Date = .distantPast
    private var ticker: Timer?
    nonisolated(unsafe) private var livePrepActivity: NSObjectProtocol?
    private var syncTimer: Timer?
    private var redoWakeTimer: Timer?
    private var firedMockCheckpoints: Set<String> = []
    private var alertedAIAssistIDs: Set<UUID> = []
    private var alertedSyncIDs: Set<String> = []
    private var cancellables = Set<AnyCancellable>()

    private static var stateURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("prep/state.json")
    }

    private static var targetsURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("prep/targets.json")
    }

    init(lcCatalog: LeetCodeCatalog, problemStore: ProblemStore, sessionStore: SessionStore, settings: AppSettings) {
        self.lcCatalog = lcCatalog
        self.problemStore = problemStore
        self.sessionStore = sessionStore
        self.settings = settings

        loadState()
        loadTargets()
        selectedBudget = state.config.dailyTargetMinutes
        rebuildCatalog()
        migrateLegacyAttemptsIfNeeded()
        recomputeReps(from: problemStore.problems)
        updateTicker()

        problemStore.$problems
            .sink { [weak self] in self?.recomputeReps(from: $0) }
            .store(in: &cancellables)
        sessionStore.$sessions
            .dropFirst()
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildPlan()
                self?.scheduleNudge()
            }
            .store(in: &cancellables)
        lcCatalog.$problems
            .dropFirst()
            .sink { [weak self] _ in
                guard let self else { return }
                self.rebuildCatalog()
                self.recomputeReps(from: self.problemStore.problems)
            }
            .store(in: &cancellables)
        ScreenWatcher.shared.practiceObservations
            .sink { [weak self] obs in
                guard let self, abs(Date().timeIntervalSince(obs.at)) < 45 else { return }
                let prevSlug = self.screenSlug
                self.screenSlug = obs.slug
                self.screenAt = obs.at
                self.resetDailySkipsIfNeeded()
                if let slug = obs.slug, !slug.isEmpty {
                    let prev = self.observedPracticeSlugsToday[slug]
                    let delta: Double = prev.map { min(60, max(5, obs.at.timeIntervalSince($0.lastSeen))) } ?? 15
                    self.observedPracticeSlugsToday[slug] = (seconds: (prev?.seconds ?? 0) + delta, lastSeen: obs.at)
                    self.lastLeetCodeActivityAt = obs.at
                    self.refreshTodayDetectedActivity()
                } else if prevSlug != nil {
                    // User just stepped off a LeetCode problem tab — poll recent accepted submissions soon.
                    self.triggerQuickSyncIfDue(minGap: 180)
                }
            }
            .store(in: &cancellables)
        ScreenWatcher.shared.sampleDidRecord
            .debounce(for: .seconds(8), scheduler: DispatchQueue.main)
            .sink { [weak self] in
                self?.refreshTodayDetectedActivity()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.resetDailySkipsIfNeeded()
                self.recomputeReps(from: self.problemStore.problems)
            }
            .store(in: &cancellables)
        settings.objectWillChange
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.scheduleNudge() }
            .store(in: &cancellables)

        refreshTodayDetectedActivity()
        scheduleSync()
        Self.shared = self
    }

    // MARK: - Persistence

    private func loadState() {
        guard let data = try? Data(contentsOf: Self.stateURL),
              let decoded = try? JSONDecoder().decode(PrepPersistedState.self, from: data) else { return }
        state = decoded
    }

    private func saveState() {
        guard WorkspaceProfileStore.shared.isEnabled(.interviewPrep) else { return }
        let dir = Self.stateURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: Self.stateURL, options: .atomic)
        }
    }

    // MARK: - Company Target Lists & Follow-Ups

    var activeTargetList: PrepTargetList? {
        targetLists.first { $0.isInFinalWindow() }
    }

    private func loadTargets() {
        if let data = try? Data(contentsOf: Self.targetsURL) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if var decoded = try? dec.decode([PrepTargetList].self, from: data) {
                var migrated = false
                for i in decoded.indices {
                    let upgraded = PrepTargetSeeds.mergeSeedV2(into: decoded[i])
                    if upgraded != decoded[i] {
                        decoded[i] = upgraded
                        migrated = true
                    }
                }
                targetLists = decoded
                if migrated {
                    saveTargets()
                    if let anduril = targetLists.first(where: { $0.id == PrepTargetSeeds.andurilSeedID }),
                       let d = anduril.interviewDate {
                        syncUpcomingInterviewDate(company: anduril.company, date: d, track: anduril.track)
                    }
                    if var run = state.running, let fuID = run.followUpID, let itemID = run.itemID,
                       let updatedFU = targetItem(for: itemID)?.item.followUps.first(where: { $0.id == fuID }) {
                        run.followUpPrompt = updatedFU.prompt
                        state.running = run
                        saveState()
                    }
                }
                return
            }
        }
        // First-run editable seed for the tightened Anduril SWE Intern Final 12-problem core (legacy personal install only).
        if WorkspaceProfileStore.shared.isLegacyPersonalInstall {
            targetLists = [PrepTargetSeeds.andurilFinal()]
            saveTargets()
        } else {
            targetLists = []
        }
    }

    private func saveTargets() {
        let dir = Self.targetsURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(targetLists) {
            try? data.write(to: Self.targetsURL, options: .atomic)
        }
    }

    func targetProgress(for list: PrepTargetList, now: Date = Date()) -> PrepTargetProgress {
        PrepTargetPlanner.progress(for: list, reps: reps, states: reviewStates, now: now)
    }

    func itemStatus(for target: PrepTargetItem, now: Date = Date()) -> PrepTargetItemStatus {
        PrepTargetPlanner.itemStatus(for: target, reps: reps, state: reviewStates[target.itemID], now: now)
    }

    var activeTargetProgress: PrepTargetProgress? {
        activeTargetList.map { targetProgress(for: $0) }
    }

    var activeTargetItemIDs: Set<String> {
        Set(activeTargetList?.items.map(\.itemID) ?? [])
    }

    /// Due cold redos scoped to the active company target list during Company Final Mode,
    /// or the full spaced-repetition queue otherwise.
    var focusedDueQueue: [PrepScheduler.ReviewState] {
        guard activeTargetList != nil else { return dueQueue }
        let ids = activeTargetItemIDs
        return dueQueue.filter { ids.contains($0.itemID) }
    }

    /// Legacy off-target redos paused while Company Final Mode is active.
    var offTargetDueQueue: [PrepScheduler.ReviewState] {
        guard activeTargetList != nil else { return [] }
        let ids = activeTargetItemIDs
        return dueQueue.filter { !ids.contains($0.itemID) }
    }

    func rankedTargets(for list: PrepTargetList, respectTodayState: Bool = false, now: Date = Date()) -> [PrepTargetPlanner.RankedTarget] {
        resetDailySkipsIfNeeded()
        let todayDone: Set<String> = respectTodayState
            ? Set(reps.filter { !$0.unrated && Calendar.current.isDate($0.date, inSameDayAs: now) }.map(\.itemID))
            : []
        let skipped: Set<String> = respectTodayState ? skippedToday : []
        return PrepTargetPlanner.rankedQueue(
            list: list, catalogByID: byID, reps: reps, states: reviewStates,
            todayDoneIDs: todayDone, skippedIDs: skipped, now: now
        )
    }

    func setTargetInterviewDate(listID: String, date: Date?, syncRecruiting: Bool = true) {
        guard let idx = targetLists.firstIndex(where: { $0.id == listID }) else { return }
        targetLists[idx].interviewDate = date
        targetLists[idx].updatedAt = Date()
        let company = targetLists[idx].company
        let track = targetLists[idx].track
        saveTargets()
        if let date {
            syncUpcomingInterviewDate(company: company, date: date, track: track)
            if syncRecruiting {
                RecruitingStore.shared.syncInterviewDateFromTarget(company: company, date: date)
            }
        }
        rebuildPlan()
        StrategistStore.shared.notifyPrepProgressChanged(forceRefresh: true)
        AgentHarnessBridge.shared.requestExport()
    }

    func syncTargetDateFromRecruiting(company: String, date: Date) {
        let key = company.lowercased()
        var changed = false
        for i in targetLists.indices {
            let listKey = targetLists[i].company.lowercased()
            let firstWord = listKey.split(separator: " ").first.map(String.init) ?? listKey
            if listKey == key || key.contains(firstWord) || listKey.contains(key) {
                if let existing = targetLists[i].interviewDate,
                   Calendar.current.isDate(existing, inSameDayAs: date) { continue }
                targetLists[i].interviewDate = date
                targetLists[i].updatedAt = Date()
                changed = true
            }
        }
        if changed {
            saveTargets()
            rebuildPlan()
            StrategistStore.shared.notifyPrepProgressChanged(forceRefresh: true)
            AgentHarnessBridge.shared.requestExport()
        }
    }

    private func syncUpcomingInterviewDate(company: String, date: Date, track: ProblemDomain) {
        if var u = state.config.upcomingInterview {
            let key = company.lowercased().split(separator: " ").first.map(String.init) ?? company.lowercased()
            if u.title.lowercased().contains(key) {
                if !Calendar.current.isDate(u.date, inSameDayAs: date) {
                    u.date = date
                    state.config.upcomingInterview = u
                    saveState()
                }
            }
        } else {
            state.config.upcomingInterview = UpcomingInterview(title: company, date: date, track: track)
            saveState()
        }
    }

    func ingestTargetListUpdate(_ payload: AgentHarness.InboxCommand.UpdateTargetListPayload) {
        let idx: Int?
        if let id = payload.listID, !id.isEmpty {
            idx = targetLists.firstIndex { $0.id == id }
        } else {
            idx = targetLists.firstIndex { $0.active } ?? (targetLists.isEmpty ? nil : 0)
        }
        guard let li = idx else { return }

        if let active = payload.active {
            setTargetListActive(targetLists[li].id, active: active)
        }
        if let date = payload.interviewDate {
            setTargetInterviewDate(listID: targetLists[li].id, date: date, syncRecruiting: true)
        }
        if let patches = payload.items {
            for patch in patches {
                if let ii = targetLists[li].items.firstIndex(where: { $0.itemID == patch.itemID }) {
                    if let tier = patch.tier { targetLists[li].items[ii].tier = tier }
                    if let rank = patch.rank { targetLists[li].items[ii].rank = rank }
                    if let notes = patch.notes { targetLists[li].items[ii].notes = notes }
                    if let asked = patch.alreadyAsked { targetLists[li].items[ii].alreadyAsked = asked }
                    if let l = patch.likelihood { targetLists[li].items[ii].likelihood = l.isEmpty ? nil : l }
                    if let rawStatus = patch.seedStatus, let st = PrepTargetItem.SeedStatus(rawValue: rawStatus) {
                        targetLists[li].items[ii].seedStatus = st
                    }
                    if let fuPatches = patch.followUps {
                        for fp in fuPatches {
                            if let fi = targetLists[li].items[ii].followUps.firstIndex(where: { $0.id == fp.id }) {
                                if let prompt = fp.prompt { targetLists[li].items[ii].followUps[fi].prompt = prompt }
                                if let notes = fp.notes { targetLists[li].items[ii].followUps[fi].notes = notes }
                                if let stRaw = fp.status {
                                    let st: PrepFollowUp.Status = PrepFollowUp.Status(rawValue: stRaw)
                                        ?? (stRaw.lowercased().contains("cod") ? .coded : (stRaw.lowercased().contains("exp") ? .canExplain : .unreviewed))
                                    targetLists[li].items[ii].followUps[fi].status = st
                                    targetLists[li].items[ii].followUps[fi].updatedAt = Date()
                                }
                            } else if let prompt = fp.prompt, !prompt.isEmpty {
                                let st = fp.status.flatMap(PrepFollowUp.Status.init(rawValue:)) ?? .unreviewed
                                targetLists[li].items[ii].followUps.append(PrepFollowUp(id: fp.id, prompt: prompt, status: st, notes: fp.notes ?? "", updatedAt: Date()))
                            }
                        }
                    }
                } else {
                    let itemTitle = patch.title ?? byID[patch.itemID]?.title ?? patch.itemID
                    let nextRank = patch.rank ?? (targetLists[li].items.map(\.rank).max() ?? 0) + 1
                    let st = patch.seedStatus.flatMap(PrepTargetItem.SeedStatus.init(rawValue:)) ?? .notDone
                    let fus = (patch.followUps ?? []).compactMap { fp -> PrepFollowUp? in
                        guard let prompt = fp.prompt, !prompt.isEmpty else { return nil }
                        let fst = fp.status.flatMap(PrepFollowUp.Status.init(rawValue:)) ?? .unreviewed
                        return PrepFollowUp(id: fp.id, prompt: prompt, status: fst, notes: fp.notes ?? "", updatedAt: Date())
                    }
                    targetLists[li].items.append(PrepTargetItem(
                        itemID: patch.itemID, rank: nextRank, tier: patch.tier ?? 1, title: itemTitle,
                        seedStatus: st, notes: patch.notes ?? "", alreadyAsked: patch.alreadyAsked ?? false, followUps: fus,
                        likelihood: patch.likelihood
                    ))
                }
            }
            targetLists[li].items.sort {
                if $0.tier != $1.tier { return $0.tier < $1.tier }
                return $0.rank < $1.rank
            }
            targetLists[li].updatedAt = Date()
            saveTargets()
            rebuildPlan()
            StrategistStore.shared.notifyPrepProgressChanged(forceRefresh: true)
            AgentHarnessBridge.shared.requestExport()
        }
    }

    func targetItem(for itemID: String) -> (list: PrepTargetList, item: PrepTargetItem)? {
        for list in targetLists {
            if let hit = list.items.first(where: { $0.itemID == itemID }) {
                return (list, hit)
            }
        }
        return nil
    }

    func nextFollowUp(for itemID: String) -> (list: PrepTargetList, item: PrepTargetItem, followUp: PrepFollowUp)? {
        PrepTargetPlanner.nextFollowUp(for: itemID, in: targetLists)
    }

    func setTargetListActive(_ id: String, active: Bool) {
        for i in targetLists.indices {
            if targetLists[i].id == id {
                targetLists[i].active = active
                targetLists[i].updatedAt = Date()
            } else if active {
                targetLists[i].active = false
            }
        }
        saveTargets()
        rebuildPlan()
        StrategistStore.shared.notifyPrepProgressChanged(forceRefresh: true)
        AgentHarnessBridge.shared.requestExport()
    }

    func cycleFollowUpStatus(listID: String, itemID: String, followUpID: String) {
        guard let li = targetLists.firstIndex(where: { $0.id == listID }),
              let ii = targetLists[li].items.firstIndex(where: { $0.itemID == itemID }),
              let fi = targetLists[li].items[ii].followUps.firstIndex(where: { $0.id == followUpID }) else { return }
        targetLists[li].items[ii].followUps[fi].status = targetLists[li].items[ii].followUps[fi].status.next
        targetLists[li].items[ii].followUps[fi].updatedAt = Date()
        targetLists[li].updatedAt = Date()
        saveTargets()
        rebuildPlan()
        StrategistStore.shared.notifyPrepProgressChanged(loggedItemID: itemID)
        AgentHarnessBridge.shared.requestExport()
    }

    func setFollowUpStatus(listID: String, itemID: String, followUpID: String, status: PrepFollowUp.Status) {
        guard let li = targetLists.firstIndex(where: { $0.id == listID }),
              let ii = targetLists[li].items.firstIndex(where: { $0.itemID == itemID }),
              let fi = targetLists[li].items[ii].followUps.firstIndex(where: { $0.id == followUpID }) else { return }
        targetLists[li].items[ii].followUps[fi].status = status
        targetLists[li].items[ii].followUps[fi].updatedAt = Date()
        targetLists[li].updatedAt = Date()
        saveTargets()
        rebuildPlan()
        StrategistStore.shared.notifyPrepProgressChanged(loggedItemID: itemID)
        AgentHarnessBridge.shared.requestExport()
    }

    func addFollowUp(listID: String, itemID: String, prompt: String) {
        guard let li = targetLists.firstIndex(where: { $0.id == listID }),
              let ii = targetLists[li].items.firstIndex(where: { $0.itemID == itemID }) else { return }
        targetLists[li].items[ii].followUps.append(PrepFollowUp(prompt: prompt))
        targetLists[li].updatedAt = Date()
        saveTargets()
        rebuildPlan()
    }

    @discardableResult
    func importTargetCSV(_ csv: String, company: String, role: String, track: ProblemDomain) -> PrepTargetImporter.ImportResult {
        let res = PrepTargetImporter.parseCSV(csv, company: company, role: role, track: track, catalog: catalog)
        if res.matchedCount > 0 {
            for i in targetLists.indices { targetLists[i].active = false }
            targetLists.insert(res.list, at: 0)
            saveTargets()
            rebuildPlan()
        }
        return res
    }

    var habitsSummary: PrepAnalytics.HabitsSummary {
        PrepAnalytics.habits(reps, days: 28)
    }

    /// One-time migration of exact stopwatch seconds from the retired `leetCode.attempts.v1` UserDefaults blob.
    private func migrateLegacyAttemptsIfNeeded() {
        guard !state.migratedLegacyAttempts else { return }
        state.migratedLegacyAttempts = true
        struct LegacyAttempt: Decodable {
            let start: Date
            let end: Date
            let title: String?
            let slug: String?
            let difficulty: String?
            var seconds: Double { max(0, end.timeIntervalSince(start)) }
        }
        struct LegacyState: Decodable {
            let done: [LegacyAttempt]
        }
        if let data = UserDefaults.standard.data(forKey: "leetCode.attempts.v1"),
           let legacy = try? JSONDecoder().decode(LegacyState.self, from: data) {
            let bySlug = Dictionary(grouping: legacy.done.filter { $0.slug != nil }, by: { $0.slug! })
            for entry in problemStore.problems where entry.domain == .swe {
                let key = entry.id.uuidString
                guard state.metaByID[key] == nil,
                      let slug = lcCatalog.problem(matching: entry)?.slug ?? PrepURL.slug(fromURL: entry.url),
                      let timed = bySlug[slug]?.last(where: { abs($0.end.timeIntervalSince(entry.date)) < 15 * 60 }) else { continue }
                state.metaByID[key] = PrepRepMeta(itemID: "lc:\(slug)", seconds: timed.seconds, targetMinutes: nil, failureMode: nil, unrated: false)
            }
        }
        // Mark old auto-synced LeetCode entries as unrated so they don't skew clean-solve stats.
        for entry in problemStore.problems where entry.domain == .swe
            && entry.notes.contains("Logged from LeetCode (accepted submission)") {
            let key = entry.id.uuidString
            if state.metaByID[key] == nil {
                let slug = lcCatalog.problem(matching: entry)?.slug ?? PrepURL.slug(fromURL: entry.url)
                let itemID = slug.map { "lc:\($0)" } ?? syntheticID(for: entry)
                state.metaByID[key] = PrepRepMeta(itemID: itemID, seconds: entry.solveMinutes.map { Double($0 * 60) },
                                                  targetMinutes: nil, failureMode: nil, unrated: true)
            }
        }
        saveState()
    }

    // MARK: - Catalog & Reps

    private func rebuildCatalog() {
        let lcItems = lcCatalog.problems.map { p -> PrepItem in
            let freq: Int = (p.isIn(.blind75) || p.isIn(.neetcode150)) ? 5
                : (p.isIn(.grind169) || p.isIn(.neetcode250)) ? 4 : 2
            let lists = LCList.allCases.filter { p.isIn($0) }.map(\.title)
            let source = lists.isEmpty ? "LeetCode #\(p.number)" : "LeetCode #\(p.number) · \(lists.prefix(2).joined(separator: ", "))"
            return PrepItem(
                id: "lc:\(p.slug)",
                track: .swe,
                format: .algorithm,
                title: p.title,
                topic: p.category,
                difficulty: p.difficulty,
                frequency: freq,
                url: p.url,
                sourceLabel: source,
                lcNumber: p.number,
                lcSlug: p.slug,
                lcAcceptance: p.acceptance,
                lcPaidOnly: p.paidOnly,
                lcListMask: p.listMask,
                lcTags: p.tags
            )
        }

        var merged: [PrepItem] = []
        var seen = Set<String>()
        for item in PrepCatalog.builtInNonLC + state.customItems + lcItems {
            if seen.insert(item.id).inserted { merged.append(item) }
        }
        catalog = merged
        byID = Dictionary(merged.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        bySlug = Dictionary(merged.compactMap { item in item.lcSlug.map { ($0, item) } }, uniquingKeysWith: { a, _ in a })
        byNormalizedTitle = Dictionary(merged.map { ("\( $0.track.rawValue )|\(Self.norm($0.title))", $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func recomputeReps(from entries: [ProblemEntry]) {
        let sorted = entries.sorted { $0.date < $1.date }
        var built: [PrepRep] = []
        var solved = Set<String>()

        for e in sorted {
            let trimmedTitle = e.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedURL = e.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTitle.isEmpty || !trimmedURL.isEmpty else { continue }
            let meta = state.metaByID[e.id.uuidString]
            let matchedItem = resolveItem(for: e, meta: meta)
            let itemID = meta?.itemID ?? matchedItem?.id ?? syntheticID(for: e)
            let topic = e.categories.first ?? matchedItem?.topic ?? e.domain.categories.first ?? ""
            let target = meta?.targetMinutes ?? matchedItem?.targetMinutes ?? PrepTargets.minutes(track: e.domain, format: defaultFormat(for: e.domain), difficulty: e.difficulty)
            let secs = meta?.seconds ?? e.solveMinutes.map { Double($0 * 60) }
            let unrated = meta?.unrated ?? e.notes.contains("Logged from LeetCode (accepted submission)")

            built.append(PrepRep(
                id: e.id,
                itemID: itemID,
                title: matchedItem?.title ?? e.title,
                track: e.domain,
                topic: topic,
                difficulty: e.difficulty,
                date: e.date,
                rating: e.confidence,
                seconds: secs,
                targetMinutes: target,
                usedHelp: e.needsReview,
                failureMode: meta?.failureMode,
                notes: e.notes,
                unrated: unrated,
                assertsFirst: meta?.assertsFirst,
                hintLevel: meta?.hintLevel,
                selfCaughtBugs: meta?.selfCaughtBugs,
                externalBugs: meta?.externalBugs,
                statedComplexity: meta?.statedComplexity,
                fromBlank: meta?.fromBlank,
                aiAssisted: meta?.aiAssisted,
                aiWindowSeconds: meta?.aiWindowSeconds,
                mode: meta?.mode ?? .timed,
                approaches: meta?.approaches ?? [],
                takeaway: meta?.takeaway,
                followUpID: meta?.followUpID,
                followUpPrompt: meta?.followUpPrompt,
                redoAt: meta?.redoAt,
                redoFocus: meta?.redoFocus,
                noRedo: meta?.noRedo ?? false
            ))
            solved.insert(itemID)
        }

        reps = built
        solvedItemIDs = solved
        reviewStates = PrepScheduler.allStates(built)
        dueQueue = PrepScheduler.dueQueue(reps: built, catalogByID: byID, now: Date())
        rebuildPlan()
        refreshTodayDetectedActivity()
        scheduleNudge()
        scheduleRequestedRedos()
        publishMobileSummary()
        if Self.shared != nil {
            StrategistStore.shared.refreshDeterministic(selectRecommendedBucket: false)
            AgentHarnessBridge.shared.requestExport()
        }
    }

    private func resolveItem(for entry: ProblemEntry, meta: PrepRepMeta?) -> PrepItem? {
        if let id = meta?.itemID, let item = byID[id] { return item }
        if entry.domain == .swe {
            if let slug = PrepURL.slug(fromURL: entry.url), let item = bySlug[slug] { return item }
            if let lc = lcCatalog.problem(matching: entry), let item = bySlug[lc.slug] { return item }
        }
        return byNormalizedTitle["\(entry.domain.rawValue)|\(Self.norm(entry.title))"]
    }

    private func syntheticID(for entry: ProblemEntry) -> String {
        if entry.domain == .swe, let slug = PrepURL.slug(fromURL: entry.url) { return "lc:\(slug)" }
        let slug = Self.norm(entry.title).replacingOccurrences(of: " ", with: "-")
        return "custom:\(entry.domain.rawValue.lowercased()):\(slug.isEmpty ? entry.id.uuidString : slug)"
    }

    private func defaultFormat(for track: ProblemDomain) -> PrepFormat {
        switch track {
        case .swe:   return .algorithm
        case .quant: return .probability
        case .ml:    return .mlCoding
        }
    }

    private static func norm(_ s: String) -> String {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    func item(for id: String) -> PrepItem? { byID[id] }

    func history(of itemID: String) -> [PrepRep] {
        reps.filter { $0.itemID == itemID }.reversed()
    }

    func screenProblemNow() -> PrepItem? {
        guard let slug = screenSlug, let at = screenAt, Date().timeIntervalSince(at) < 600 else { return nil }
        return bySlug[slug]
    }

    // MARK: - Single Unified Stopwatch

    var isRunning: Bool { state.running != nil }

    var runningItem: PrepItem? {
        state.running?.itemID.flatMap { byID[$0] }
    }

    func start(item: PrepItem) {
        state.running = RunningPrepAttempt(
            itemID: item.id,
            title: item.title,
            track: item.track,
            difficulty: item.difficulty,
            targetMinutes: item.targetMinutes,
            startedAt: Date()
        )
        switchFocusTimerIfNeeded(to: item.track.timerCategory)
        SyncLog.event("prepStart", ["item": item.id, "track": item.track.rawValue])
        updateTicker()
        saveState()
    }

    func startFollowUp(item: PrepItem, followUp: PrepFollowUp, targetMinutes: Int = 20) {
        state.running = RunningPrepAttempt(
            itemID: item.id,
            title: item.title,
            track: item.track,
            difficulty: item.difficulty,
            targetMinutes: targetMinutes,
            startedAt: Date(),
            followUpID: followUp.id,
            followUpPrompt: followUp.prompt
        )
        switchFocusTimerIfNeeded(to: item.track.timerCategory)
        SyncLog.event("prepStartFollowUp", ["item": item.id, "followUp": followUp.id])
        updateTicker()
        saveState()
    }

    func startFromScreenOrPlan() {
        if let onScreen = screenProblemNow() {
            start(item: onScreen)
            return
        }
        if let first = dailyPlan.slots.first?.item {
            start(item: first)
            return
        }
        state.running = RunningPrepAttempt(
            itemID: nil,
            title: "Timed interview rep",
            track: .swe,
            difficulty: .medium,
            targetMinutes: 25,
            startedAt: Date()
        )
        switchFocusTimerIfNeeded(to: FocusCategories.leetCode)
        updateTicker()
        saveState()
    }

    func markRunningPeekedHelp(for itemID: String) {
        guard state.running?.itemID == itemID else { return }
        if state.running?.peekedHelp == false {
            state.running?.peekedHelp = true
            saveState()
        }
    }

    @discardableResult
    func stopStopwatch(openDebrief: Bool = true) -> CompletedStopwatch? {
        guard let r = state.running else { return nil }
        let end = Date()
        state.running = nil
        updateTicker()
        guard end.timeIntervalSince(r.startedAt) >= 10 else {
            saveState()
            return nil
        }
        var itemID = r.itemID
        var title = r.title
        var track = r.track
        var diff = r.difficulty
        var target = r.targetMinutes
        if itemID == nil, let onScreen = screenProblemNow() {
            itemID = onScreen.id
            title = onScreen.title
            track = onScreen.track
            diff = onScreen.difficulty
            target = onScreen.targetMinutes
        }
        let done = CompletedStopwatch(
            id: r.id,
            itemID: itemID,
            title: title,
            track: track,
            difficulty: diff,
            targetMinutes: target,
            startedAt: r.startedAt,
            endedAt: end,
            peekedHelp: r.peekedHelp,
            aiWindowSeconds: r.aiWindowSeconds,
            followUpID: r.followUpID,
            followUpPrompt: r.followUpPrompt
        )
        state.unloggedStopwatches.append(done)
        if state.unloggedStopwatches.count > 20 {
            state.unloggedStopwatches.removeFirst(state.unloggedStopwatches.count - 20)
        }
        pendingDebrief = done
        SyncLog.event("prepStop", ["item": itemID ?? "", "seconds": Int(done.seconds)])
        saveState()
        if openDebrief { openPrepHub?() }
        return done
    }

    func stopStopwatchForAway(endedAt awayStart: Date) {
        guard let r = state.running,
              r.startedAt <= awayStart.addingTimeInterval(AwayAutoStop.blockStartSlackSeconds) else { return }
        let end = max(r.startedAt, min(awayStart, Date()))
        state.running = nil
        updateTicker()
        let elapsed = end.timeIntervalSince(r.startedAt)
        guard elapsed >= 10 else {
            SyncLog.event("prepAutoStopAway", ["item": r.itemID ?? "", "seconds": Int(elapsed), "discarded": true])
            saveState()
            return
        }
        let done = CompletedStopwatch(
            id: r.id,
            itemID: r.itemID,
            title: r.title,
            track: r.track,
            difficulty: r.difficulty,
            targetMinutes: r.targetMinutes,
            startedAt: r.startedAt,
            endedAt: end,
            peekedHelp: r.peekedHelp,
            aiWindowSeconds: r.aiWindowSeconds,
            followUpID: r.followUpID,
            followUpPrompt: r.followUpPrompt
        )
        state.unloggedStopwatches.append(done)
        if state.unloggedStopwatches.count > 20 {
            state.unloggedStopwatches.removeFirst(state.unloggedStopwatches.count - 20)
        }
        SyncLog.event("prepAutoStopAway", ["item": r.itemID ?? "", "seconds": Int(done.seconds)])
        saveState()
    }

    @discardableResult
    func toggleStopwatch(openDebrief: Bool = true) -> CompletedStopwatch? {
        if isRunning { return stopStopwatch(openDebrief: openDebrief) }
        startFromScreenOrPlan()
        return nil
    }

    /// Cancels the running attempt: nothing logged, no debrief, and it doesn't come back as
    /// "on screen today" (user 11/27: "just cancel simply and easily").
    func discardStopwatch() {
        let itemID = state.running?.itemID
        state.running = nil
        updateTicker()
        saveState()
        if let itemID { dismissDetectedToday(itemID) }
    }

    func dismissUnlogged(_ id: UUID) {
        let itemID = state.unloggedStopwatches.first(where: { $0.id == id })?.itemID
        state.unloggedStopwatches.removeAll { $0.id == id }
        if pendingDebrief?.id == id { pendingDebrief = nil }
        saveState()
        if let itemID { dismissDetectedToday(itemID) }
    }

    private func switchFocusTimerIfNeeded(to category: String) {
        guard let timer else { return }
        if !(timer.isActive && !timer.isOnBreak && timer.currentLabel == category) {
            timer.switchTo(category)
        }
    }

    private func updateTicker() {
        now = Date()
        if let m = activeMock, m.finishedAt == nil, m.slots.indices.contains(m.activeIndex) {
            let slot = m.slots[m.activeIndex]
            FocusActivityTracker.shared.set(.init(
                category: FocusActivityTracker.category(forTrack: slot.track),
                title: "Mock: \(slot.title)",
                summary: "Timed mock interview (\(m.preset.rawValue))",
                source: "in-app:prep"
            ))
        } else if let r = state.running {
            let labelPrefix = r.isFollowUp ? "Follow-up: " : ""
            FocusActivityTracker.shared.set(.init(
                category: FocusActivityTracker.category(forTrack: r.track),
                title: "\(labelPrefix)\(r.title ?? "Interview prep")",
                summary: r.followUpPrompt ?? "Timed \(r.track.rawValue) prep rep",
                source: "in-app:prep"
            ))
        } else {
            FocusActivityTracker.shared.clear(source: "in-app:prep")
        }
        if state.running == nil && (activeMock == nil || activeMock?.finishedAt != nil) {
            ticker?.invalidate()
            ticker = nil
            if let token = livePrepActivity {
                ProcessInfo.processInfo.endActivity(token)
                livePrepActivity = nil
            }
            return
        }
        guard ticker == nil else { return }
        if livePrepActivity == nil {
            livePrepActivity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "Live prep stopwatch timer"
            )
        }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = Date()
                self.now = now
                self.trackAIAssistTick()
                self.checkMockCheckpoints(at: now)
            }
        }
        t.tolerance = 0.05
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func trackAIAssistTick() {
        guard let front = WindowTimelineRecorder.shared.front,
              let provider = AIUsage.provider(bundle: front.bundle, url: front.url) else { return }
        if var r = state.running {
            r.aiWindowSeconds += 1
            state.running = r
            if r.aiWindowSeconds >= 5, alertedAIAssistIDs.insert(r.id).inserted {
                AutopilotToast.shared.showNotice(
                    title: "\(provider.rawValue) open",
                    detail: "Timed rep marked AI-assisted — won't count as cold Mastered",
                    accent: .orange
                )
            }
        } else if var m = activeMock, m.finishedAt == nil {
            m.aiWindowSeconds += 1
            activeMock = m
            if m.aiWindowSeconds >= 5, alertedAIAssistIDs.insert(m.id).inserted {
                AutopilotToast.shared.showNotice(
                    title: "\(provider.rawValue) open during mock",
                    detail: "Close AI chats to keep this mock cold-unassisted",
                    accent: .orange
                )
            }
        }
    }

    private func checkMockCheckpoints(at now: Date) {
        guard let mock = activeMock, mock.finishedAt == nil,
              let cp = mock.activeCheckpointAlert(at: now) else { return }
        let key = "\(mock.id.uuidString):\(cp.minute)"
        guard !firedMockCheckpoints.contains(key) else { return }
        firedMockCheckpoints.insert(key)
        if settings.soundEnabled { NSSound(named: "Tink")?.play() }
        AutopilotToast.shared.show(
            from: nil,
            to: mock.preset.primaryTrack.timerCategory,
            reason: "\(cp.minute)m checkpoint: \(cp.title)",
            detail: cp.detail
        ) {}
    }

    // MARK: - Timed Mock Interviews, IDE Launcher & Mobile Sync

    func startMock(preset: PrepMockPreset) {
        let seed = Int(Date().timeIntervalSince1970 / 60)
        let session = PrepMockPlanner.build(
            preset: preset, catalog: catalog, solvedIDs: solvedItemIDs, dueQueue: dueQueue,
            targetList: activeTargetList, reps: reps, seed: seed
        )
        guard !session.slots.isEmpty else { return }
        firedMockCheckpoints.removeAll()
        activeMock = session
        switchFocusTimerIfNeeded(to: preset.primaryTrack.timerCategory)
        updateTicker()
    }

    func switchMockSlot(to index: Int) {
        guard var m = activeMock else { return }
        m.switchSlot(to: index, at: Date())
        activeMock = m
        if m.slots.indices.contains(index) {
            switchFocusTimerIfNeeded(to: m.slots[index].track.timerCategory)
        }
        updateTicker()
    }

    func finishMock() {
        guard var m = activeMock else { return }
        m.finish(at: Date())
        activeMock = nil
        finishedMockForDebrief = m
        updateTicker()
    }

    func cancelMock() {
        activeMock = nil
        updateTicker()
    }

    func commitMockDebrief(_ session: PrepMockSession, ratings: [String: (Confidence, PrepFailureMode?, String)]) {
        let end = session.finishedAt ?? Date()
        let aiFlag = session.detectedAIAssist
        for slot in session.slots {
            guard let item = byID[slot.itemID], let entry = ratings[slot.itemID] else { continue }
            _ = logRep(item: item, rating: entry.0, seconds: max(60, slot.elapsedSeconds),
                       usedHelp: false, failureMode: entry.1,
                       notes: entry.2.isEmpty ? "Mock: \(session.preset.rawValue)" : entry.2,
                       at: end,
                       aiAssisted: aiFlag,
                       aiWindowSeconds: session.aiWindowSeconds)
        }
        finishedMockForDebrief = nil
    }

    func openStarterInIDE(for item: PrepItem, fresh: Bool = false) {
        openInVSCode(for: item, fresh: fresh)
    }

    func starterDirectory(for item: PrepItem) -> URL {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Code/focus-prep", isDirectory: true)
        return item.track == .ml ? base.appendingPathComponent("ml", isDirectory: true) : base
    }

    @discardableResult
    func ensureStarterFile(for item: PrepItem, fresh: Bool = false,
                           followUp: PrepFollowUp? = nil, followUpMinutes: Int = 20) -> (root: URL, file: URL, jumpToEnd: Bool) {
        let root = starterDirectory(for: item)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let existingNames = Set((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [])
        let name = fresh
            ? PrepStarterGenerator.freshFileName(for: item, existingNames: existingNames)
            : PrepStarterGenerator.fileName(for: item)
        let fileURL = root.appendingPathComponent(name)
        let activeFU = followUp?.prompt ?? (state.running?.itemID == item.id ? state.running?.followUpPrompt : nil)
        let fuMinutes = followUp != nil ? followUpMinutes : (state.running?.targetMinutes ?? followUpMinutes)
        var jumpToEnd = false

        if fresh || !FileManager.default.fileExists(atPath: fileURL.path) {
            let starter = PrepStarterGenerator.pythonStarter(
                for: item,
                activeFollowUp: activeFU,
                followUpMinutes: fuMinutes
            )
            try? Data(starter.utf8).write(to: fileURL, options: .atomic)
        } else if let existing = try? String(contentsOf: fileURL, encoding: .utf8) {
            if Self.isUntouchedStarterBoilerplate(existing) {
                let starter = PrepStarterGenerator.pythonStarter(
                    for: item,
                    activeFollowUp: activeFU,
                    followUpMinutes: fuMinutes
                )
                try? Data(starter.utf8).write(to: fileURL, options: .atomic)
            } else if let activeFU, !activeFU.isEmpty {
                let snippet = String(activeFU.prefix(40))
                if !existing.contains(snippet) {
                    let appended = existing + PrepStarterGenerator.followUpAppendix(prompt: activeFU, targetMinutes: fuMinutes)
                    try? Data(appended.utf8).write(to: fileURL, options: .atomic)
                }
                jumpToEnd = true
            }
        }
        return (root, fileURL, jumpToEnd)
    }

    private static func isUntouchedStarterBoilerplate(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
        var inDocstring = false
        for raw in lines {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t == "\"\"\"" {
                inDocstring.toggle()
                continue
            }
            if inDocstring || t.isEmpty || t.hasPrefix("#") { continue }
            if t == "if __name__ == \"__main__\":" || t == "pass" { continue }
            return false
        }
        return true
    }

    func openInVSCode(for item: PrepItem, fresh: Bool = false,
                      followUp: PrepFollowUp? = nil, followUpMinutes: Int = 20) {
        let (root, fileURL, jumpToEnd) = ensureStarterFile(
            for: item, fresh: fresh, followUp: followUp, followUpMinutes: followUpMinutes
        )
        let homeApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true).path
        let vsCodeApps = [
            "/Applications/Visual Studio Code.app",
            "\(homeApps)/Visual Studio Code.app",
            "/Applications/Visual Studio Code - Insiders.app",
        ]
        if let appPath = vsCodeApps.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            let cliPath = "\(appPath)/Contents/Resources/app/bin/code"
            let appURL = URL(fileURLWithPath: appPath)
            if FileManager.default.isExecutableFile(atPath: cliPath) {
                let targetLine = jumpToEnd ? Self.lastLineNumber(in: fileURL) : Self.firstBlankCodingLine(in: fileURL)
                DispatchQueue.global(qos: .userInitiated).async {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: cliPath)
                    var args = [root.path]
                    if let line = targetLine {
                        args.append(contentsOf: ["--goto", "\(fileURL.path):\(line)"])
                    } else {
                        args.append(fileURL.path)
                    }
                    proc.arguments = args
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = FileHandle.nullDevice
                    do {
                        try proc.run()
                        proc.waitUntilExit()
                        if proc.terminationStatus != 0 {
                            DispatchQueue.main.async {
                                NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
                            }
                        }
                    } catch {
                        DispatchQueue.main.async {
                            NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
                        }
                    }
                }
            } else {
                NSWorkspace.shared.open([fileURL], withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration())
            }
            ideLaunchStatus = "Opened \(fileURL.lastPathComponent) in VS Code"
            return
        }

        let fallbackApps = [
            "/Applications/Cursor.app",
            "/Applications/Zed.app",
        ]
        if let appPath = fallbackApps.first(where: { FileManager.default.fileExists(atPath: $0) }) {
            NSWorkspace.shared.open([fileURL], withApplicationAt: URL(fileURLWithPath: appPath), configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(fileURL)
        }
        ideLaunchStatus = "Opened \(fileURL.lastPathComponent)"
    }

    func revealStarterInFinder(for item: PrepItem) {
        let (_, fileURL, _) = ensureStarterFile(for: item, fresh: false)
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    private static func lastLineNumber(in fileURL: URL) -> Int? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
        return max(1, text.components(separatedBy: .newlines).count)
    }

    private static func firstBlankCodingLine(in fileURL: URL) -> Int? {
        guard let text = try? String(contentsOf: fileURL, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: .newlines)
        var inDocstring = false
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "\"\"\"" {
                inDocstring.toggle()
                continue
            }
            if !inDocstring && trimmed.isEmpty && idx > 0 {
                return idx + 1
            }
        }
        return nil
    }

    func publishMobileSummary() {
        let now = Date()
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now)) ?? .distantPast
        let w = PrepAnalytics.window(reps.filter { $0.date >= weekStart })
        var cards: [PrepMobileSummary.DueCard] = []
        for state in dueQueue.prefix(10) {
            guard let item = byID[state.itemID], item.hasInlinePrompt else { continue }
            cards.append(.init(id: item.id, title: item.title, track: item.track, topic: item.topic,
                               prompt: item.prompt, hints: item.hints, answer: item.answer, dueAt: state.nextDue))
        }
        if cards.count < 8 {
            let existing = Set(cards.map(\.id))
            let extras = (PrepCatalog.quantClassics + PrepCatalog.mlTheory + PrepCatalog.practicalSWE)
                .filter { !existing.contains($0.id) && $0.hasInlinePrompt }
                .prefix(8 - cards.count)
            for item in extras {
                cards.append(.init(id: item.id, title: item.title, track: item.track, topic: item.topic,
                                   prompt: item.prompt, hints: item.hints, answer: item.answer, dueAt: now))
            }
        }
        let summary = PrepMobileSummary(
            updatedAt: now,
            todayMinutes: todayPrepMinutes,
            dailyTargetMinutes: state.config.dailyTargetMinutes,
            weekReps: w.ratedReps,
            readyShare: w.readyShare,
            upcomingTitle: state.config.upcomingInterview?.title,
            upcomingDate: state.config.upcomingInterview?.date,
            dueCards: cards
        )
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(summary), let str = String(data: data, encoding: .utf8) {
            SyncedDefaults.shared.set(str, forKey: PrepMobileSummary.kvsKey)
        }
    }

    // MARK: - Logging & Custom Items

    @discardableResult
    func logRep(item: PrepItem, rating: Confidence, seconds: Double?, usedHelp: Bool,
                failureMode: PrepFailureMode?, notes: String, at date: Date = Date(),
                stopwatchID: UUID? = nil,
                assertsFirst: Bool? = nil, hintLevel: Int? = nil,
                selfCaughtBugs: Int? = nil, externalBugs: Int? = nil,
                statedComplexity: Bool? = nil, fromBlank: Bool? = nil,
                aiAssisted: Bool? = nil, aiWindowSeconds: Double? = nil,
                mode: PrepRepMode = .timed, approaches: [String] = [],
                takeaway: String? = nil,
                followUpID: String? = nil, followUpPrompt: String? = nil,
                redo: PrepRedoSoon? = nil, redoFocus: String? = nil, noRedo: Bool = false) -> Bool {
        let effectiveAI = aiAssisted ?? ((aiWindowSeconds ?? 0) >= 10)
        let effectiveUsedHelp = usedHelp || ((hintLevel ?? 0) > 0) || effectiveAI
        let entryID = UUID()
        let minutes = seconds.map { max(1, Int(($0 / 60).rounded())) }
        let source = item.lcSlug != nil ? "LeetCode" : (item.sourceLabel.isEmpty ? item.track.rawValue : item.sourceLabel)
        let entry = ProblemEntry(
            id: entryID,
            date: date,
            title: item.title,
            domain: item.track,
            categories: item.topic.isEmpty ? [] : [item.topic],
            difficulty: item.difficulty,
            source: source,
            needsReview: effectiveUsedHelp,
            confidence: rating,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            url: item.url,
            solveMinutes: minutes
        )
        guard problemStore.add(entry) else { return false }

        let cleanApproaches = approaches
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let cleanTakeaway = takeaway?.trimmingCharacters(in: .whitespacesAndNewlines)
        state.metaByID[entryID.uuidString] = PrepRepMeta(
            itemID: item.id,
            seconds: seconds,
            targetMinutes: item.targetMinutes,
            failureMode: failureMode,
            unrated: false,
            assertsFirst: assertsFirst,
            hintLevel: hintLevel,
            selfCaughtBugs: selfCaughtBugs,
            externalBugs: externalBugs,
            statedComplexity: statedComplexity,
            fromBlank: fromBlank,
            aiAssisted: effectiveAI,
            aiWindowSeconds: aiWindowSeconds,
            mode: mode,
            approaches: cleanApproaches.isEmpty ? nil : cleanApproaches,
            takeaway: (cleanTakeaway?.isEmpty ?? true) ? nil : cleanTakeaway,
            followUpID: followUpID,
            followUpPrompt: followUpPrompt,
            redoAt: redo.map { $0.date(after: max(date, Date().addingTimeInterval(-600))) },
            redoFocus: Self.cleanRedoFocus(redoFocus, approaches: cleanApproaches, requested: redo != nil),
            noRedo: noRedo && redo == nil ? true : nil
        )
        if let stopwatchID {
            state.unloggedStopwatches.removeAll { $0.id == stopwatchID }
            if pendingDebrief?.id == stopwatchID { pendingDebrief = nil }
        }
        if let slug = item.lcSlug {
            state.pendingSync.removeAll { $0.slug == slug && Calendar.current.isDate($0.acceptedAt, inSameDayAs: date) }
        }
        saveState()
        recomputeReps(from: problemStore.problems)
        StrategistStore.shared.notifyPrepProgressChanged(loggedItemID: item.id)
        return true
    }

    /// Retroactively edits an already-logged rep (e.g., flipping Timed ↔ Deep dive,
    /// adding approaches, takeaway, or updated reflection notes) and recomputes analytics.
    @discardableResult
    func updateRep(id: UUID, item: PrepItem, rating: Confidence, seconds: Double?, usedHelp: Bool,
                   failureMode: PrepFailureMode?, notes: String,
                   assertsFirst: Bool? = nil, hintLevel: Int? = nil,
                   selfCaughtBugs: Int? = nil, externalBugs: Int? = nil,
                   statedComplexity: Bool? = nil, fromBlank: Bool? = nil,
                   aiAssisted: Bool? = nil, aiWindowSeconds: Double? = nil,
                   mode: PrepRepMode = .timed, approaches: [String] = [],
                   takeaway: String? = nil,
                   redoAt: Date? = nil, redoFocus: String? = nil, noRedo: Bool = false) -> Bool {
        guard let existing = problemStore.problems.first(where: { $0.id == id }) else { return false }
        let effectiveAI = aiAssisted ?? ((aiWindowSeconds ?? 0) >= 10)
        let effectiveUsedHelp = usedHelp || ((hintLevel ?? 0) > 0) || effectiveAI
        let minutes = seconds.map { max(1, Int(($0 / 60).rounded())) }
        let updated = ProblemEntry(
            id: existing.id,
            date: existing.date,
            title: item.title,
            domain: item.track,
            categories: item.topic.isEmpty ? existing.categories : [item.topic],
            difficulty: item.difficulty,
            source: existing.source,
            needsReview: effectiveUsedHelp,
            confidence: rating,
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines),
            url: item.url.isEmpty ? existing.url : item.url,
            solveMinutes: minutes
        )
        problemStore.update(updated)

        let prevMeta = state.metaByID[id.uuidString]
        let cleanApproaches = approaches
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let cleanTakeaway = takeaway?.trimmingCharacters(in: .whitespacesAndNewlines)
        state.metaByID[id.uuidString] = PrepRepMeta(
            itemID: item.id,
            seconds: seconds,
            targetMinutes: item.targetMinutes,
            failureMode: failureMode,
            unrated: false,
            assertsFirst: assertsFirst,
            hintLevel: hintLevel,
            selfCaughtBugs: selfCaughtBugs,
            externalBugs: externalBugs,
            statedComplexity: statedComplexity,
            fromBlank: fromBlank,
            aiAssisted: effectiveAI,
            aiWindowSeconds: aiWindowSeconds ?? prevMeta?.aiWindowSeconds,
            mode: mode,
            approaches: cleanApproaches.isEmpty ? nil : cleanApproaches,
            takeaway: (cleanTakeaway?.isEmpty ?? true) ? nil : cleanTakeaway,
            followUpID: prevMeta?.followUpID,
            followUpPrompt: prevMeta?.followUpPrompt,
            redoAt: redoAt,
            redoFocus: Self.cleanRedoFocus(redoFocus, approaches: cleanApproaches, requested: redoAt != nil),
            noRedo: noRedo && redoAt == nil ? true : nil
        )
        saveState()
        recomputeReps(from: problemStore.problems)
        return true
    }

    // MARK: - "Do it again soon"

    private static func cleanRedoFocus(_ focus: String?, approaches: [String], requested: Bool) -> String? {
        guard requested else { return nil }
        let clean = focus?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !clean.isEmpty { return clean }
        return approaches.first.map { "from blank: \($0)" }
    }

    /// Sets or clears the "do it again soon" request on an already-logged rep (from the Today list).
    func setRedo(repID: UUID, choice: PrepRedoSoon?, now: Date = Date()) {
        let key = repID.uuidString
        guard var meta = state.metaByID[key] ?? reps.first(where: { $0.id == repID }).map({ PrepRepMeta(itemID: $0.itemID) }) else { return }
        meta.redoAt = choice.map { $0.date(after: now) }
        if choice != nil { meta.noRedo = nil }
        let approaches = meta.approaches ?? reps.first(where: { $0.id == repID })?.approaches ?? []
        meta.redoFocus = Self.cleanRedoFocus(meta.redoFocus, approaches: approaches, requested: choice != nil)
        state.metaByID[key] = meta
        saveState()
        recomputeReps(from: problemStore.problems)
    }

    /// "No redo": the item stays out of the queue until another rep is logged.
    func setNoRedo(repID: UUID, _ on: Bool) {
        let key = repID.uuidString
        guard var meta = state.metaByID[key] ?? reps.first(where: { $0.id == repID }).map({ PrepRepMeta(itemID: $0.itemID) }) else { return }
        meta.noRedo = on ? true : nil
        if on { meta.redoAt = nil; meta.redoFocus = nil }
        state.metaByID[key] = meta
        saveState()
        recomputeReps(from: problemStore.problems)
    }

    /// Open requests that haven't come due yet, soonest first.
    var pendingRequestedRedos: [PrepScheduler.ReviewState] {
        let now = Date()
        return reviewStates.values
            .filter { $0.isRequestedRedoPending(at: now) }
            .sorted { ($0.requestedRedoAt ?? .distantFuture) < ($1.requestedRedoAt ?? .distantFuture) }
    }

    func requestedRedo(for itemID: String) -> Date? {
        reviewStates[itemID]?.requestedRedoAt
    }

    static let redoNotificationPrefix = "prep-redo-"

    /// Wakes the queue when the earliest pending redo comes due, and posts a notification for
    /// same-day ones at waking hours so "do it again in an hour" actually comes back.
    private func scheduleRequestedRedos() {
        redoWakeTimer?.invalidate()
        redoWakeTimer = nil
        let now = Date()
        let pending = pendingRequestedRedos
        if let next = pending.first?.requestedRedoAt {
            let t = Timer(fire: next.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.recomputeReps(from: self.problemStore.problems)
                }
            }
            RunLoop.main.add(t, forMode: .common)
            redoWakeTimer = t
        }

        let cal = Calendar.current
        var wanted: [UNNotificationRequest] = []
        for state in pending {
            // Same-day asks only; tomorrow's show up in the morning's plan without a ping.
            guard let fire = state.requestedRedoAt, cal.isDate(fire, inSameDayAs: now),
                  (8..<23).contains(cal.component(.hour, from: fire)),
                  let item = byID[state.itemID] else { continue }
            let when = fire
            let content = UNMutableNotificationContent()
            content.title = "Redo \(item.displayTitle) from blank"
            content.body = state.requestedRedoFocus.map { "You asked for this one back · \($0)" } ?? "You asked for this one back. Blank file, no notes."
            content.sound = .default
            let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: when)
            wanted.append(UNNotificationRequest(identifier: Self.redoNotificationPrefix + state.itemID, content: content,
                                                trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
        }
        let center = UNUserNotificationCenter.current()
        let keep = Set(wanted.map(\.identifier))
        let prefix = Self.redoNotificationPrefix
        center.getPendingNotificationRequests { requests in
            let stale = requests.map(\.identifier).filter { $0.hasPrefix(prefix) && !keep.contains($0) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            for r in wanted { center.add(r) }
        }
    }

    func isCourseShakyPromoted(course: String, text: String) -> Bool {
        let id = Self.promotedShakyID(course: course, text: text)
        return byID[id] != nil
    }

    private static func promotedShakyID(course: String, text: String) -> String {
        "course:\(CourseHub.stableID(course: course, text: text))"
    }

    @discardableResult
    func promoteCourseShakyToFundamental(course: String, text: String, category: String) -> PrepItem {
        let id = Self.promotedShakyID(course: course, text: text)
        if let existing = byID[id] { return existing }

        let upper = course.uppercased()
        let track: ProblemDomain
        let format: PrepFormat
        let topic: String
        if upper.contains("7770") || category == "AI" {
            track = .ml; format = .mlTheory; topic = "Deep Learning Mechanics"
        } else if upper.contains("3231") || category == "SWE" {
            track = .swe; format = .csFundamentals; topic = "CS Fundamentals"
        } else if upper.contains("4585") {
            track = .quant; format = .quantModeling; topic = "Statistics"
        } else {
            track = .quant; format = .mathDerivation; topic = "Probability"
        }

        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = clean.count > 72 ? String(clean.prefix(71)) + "…" : clean
        let item = PrepItem(
            id: id,
            track: track,
            format: format,
            title: "\(course): \(title)",
            topic: topic,
            difficulty: .medium,
            targetMinutes: 15,
            frequency: 5,
            prompt: "Derive and explain cold (no notes or AI) from \(course):\n\n\(clean)",
            hints: ["State definitions and invariants first.", "Walk through a concrete example or edge case."],
            answer: "Promoted from your \(course) shaky notebook. Check your notes or grill yourself with Neon once you've attempted it cold.",
            sourceLabel: "Promoted · \(course)",
            isCustom: true
        )
        state.customItems.insert(item, at: 0)
        saveState()
        rebuildCatalog()
        rebuildPlan()
        return item
    }

    @discardableResult
    func ingestAgentFundamental(_ p: AgentHarness.InboxCommand.AddFundamentalPayload) -> PrepItem {
        let track = AgentHarness.parseTrack(p.track)
        let format = AgentHarness.parseFormat(p.format, track: track)
        let diff = AgentHarness.parseDifficulty(p.difficulty)
        let cleanTitle = p.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = Self.norm(cleanTitle).replacingOccurrences(of: " ", with: "-")
        let id = "agent:\(track.rawValue.lowercased()):\(slug.isEmpty ? UUID().uuidString.prefix(8).lowercased() : slug)"
        if let existing = byID[id] { return existing }
        let item = PrepItem(
            id: id,
            track: track,
            format: format,
            title: cleanTitle,
            topic: p.topic.isEmpty ? (track.categories.first ?? "") : p.topic,
            difficulty: diff,
            targetMinutes: p.targetMinutes,
            frequency: 5,
            prompt: p.prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            hints: p.hints ?? [],
            answer: p.answer.trimmingCharacters(in: .whitespacesAndNewlines),
            sourceLabel: p.sourceLabel ?? "Agent Drill",
            isCustom: true
        )
        state.customItems.insert(item, at: 0)
        saveState()
        rebuildCatalog()
        rebuildPlan()
        return item
    }

    func ingestAgentRep(_ p: AgentHarness.InboxCommand.LogPrepPayload, at date: Date, sourceAgent: String) {
        let track = AgentHarness.parseTrack(p.track)
        let format = AgentHarness.parseFormat(p.format, track: track)
        let diff = AgentHarness.parseDifficulty(p.difficulty)
        let rating = AgentHarness.parseRating(p.rating)
        let fm = AgentHarness.parseFailureMode(p.failureMode)

        let item: PrepItem
        if let id = p.itemID, let found = byID[id] {
            item = found
        } else if let found = byNormalizedTitle["\(track.rawValue)|\(Self.norm(p.title))"] {
            item = found
        } else {
            item = addCustomItem(
                title: p.title,
                track: track,
                format: format,
                topic: p.topic ?? (track.categories.first ?? ""),
                difficulty: diff,
                targetMinutes: PrepTargets.minutes(track: track, format: format, difficulty: diff),
                url: "",
                prompt: "Logged from live \(sourceAgent) interview grill."
            )
        }

        let notePrefix = "[\(sourceAgent) grill]"
        let fullNotes = (p.notes?.trimmingCharacters(in: .whitespacesAndNewlines)).map { $0.isEmpty ? notePrefix : "\(notePrefix) \($0)" } ?? notePrefix
        let hint = p.hintLevel ?? 0
        _ = logRep(
            item: item,
            rating: rating,
            seconds: p.seconds,
            usedHelp: hint > 0,
            failureMode: fm,
            notes: fullNotes,
            at: date,
            assertsFirst: p.assertsFirst,
            hintLevel: hint,
            selfCaughtBugs: p.selfCaughtBugs,
            externalBugs: p.externalBugs,
            statedComplexity: p.statedComplexity,
            fromBlank: p.fromBlank ?? true,
            aiAssisted: p.aiAssisted ?? false,
            aiWindowSeconds: (p.aiAssisted ?? false) ? 60 : 0,
            redo: p.redo.flatMap(PrepRedoSoon.init(agentValue:)),
            redoFocus: p.redoFocus
        )

        if let fuID = p.followUpID, let statusRaw = p.followUpStatus,
           let status = PrepFollowUp.Status(rawValue: statusRaw) ?? (statusRaw.lowercased().contains("cod") ? .coded : statusRaw.lowercased().contains("exp") ? .canExplain : nil),
           let match = targetItem(for: item.id) {
            setFollowUpStatus(listID: match.list.id, itemID: match.item.itemID, followUpID: fuID, status: status)
        }

        if let drills = p.newDrills {
            for d in drills { _ = ingestAgentFundamental(d) }
        }
    }

    func deleteRep(id: UUID) {
        problemStore.delete(id: id)
        state.metaByID.removeValue(forKey: id.uuidString)
        saveState()
    }

    @discardableResult
    func addCustomItem(title: String, track: ProblemDomain, format: PrepFormat, topic: String,
                       difficulty: ProblemDifficulty, targetMinutes: Int, url: String, prompt: String) -> PrepItem {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let slug = Self.norm(cleanTitle).replacingOccurrences(of: " ", with: "-")
        let unique = "custom:\(track.rawValue.lowercased()):\(slug.isEmpty ? UUID().uuidString.prefix(8).lowercased() : slug)"
        let finalID = byID[unique] == nil ? unique : "\(unique)-\(Int(Date().timeIntervalSince1970) % 10000)"
        let item = PrepItem(
            id: finalID,
            track: track,
            format: format,
            title: cleanTitle,
            topic: topic,
            difficulty: difficulty,
            targetMinutes: targetMinutes,
            frequency: 4,
            prompt: prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            url: url.trimmingCharacters(in: .whitespacesAndNewlines),
            sourceLabel: "Custom · \(track.rawValue)",
            isCustom: true
        )
        state.customItems.insert(item, at: 0)
        saveState()
        rebuildCatalog()
        rebuildPlan()
        return item
    }

    func deleteCustomItem(id: String) {
        state.customItems.removeAll { $0.id == id }
        saveState()
        rebuildCatalog()
        rebuildPlan()
    }

    // MARK: - Config & Daily Planner

    func updateConfig(_ mutate: (inout PrepConfig) -> Void) {
        mutate(&state.config)
        selectedBudget = state.config.dailyTargetMinutes
        saveState()
        rebuildPlan()
        scheduleNudge()
    }

    func swapSlot(_ slotID: String) {
        swapOffsets[slotID, default: 0] += 1
        rebuildPlan()
    }

    func skipToday(_ itemID: String) {
        resetDailySkipsIfNeeded()
        skippedToday.insert(itemID)
        rebuildPlan()
        StrategistStore.shared.refreshDeterministic(selectRecommendedBucket: false)
        AgentHarnessBridge.shared.requestExport()
    }

    func dismissDetectedToday(_ itemID: String) {
        resetDailySkipsIfNeeded()
        dismissedDetectedToday.insert(itemID)
        refreshTodayDetectedActivity()
    }

    private func resetDailySkipsIfNeeded() {
        let today = Calendar.current.startOfDay(for: Date())
        if today != skippedDay {
            skippedDay = today
            skippedToday.removeAll()
            dismissedDetectedToday.removeAll()
            observedPracticeSlugsToday.removeAll()
            swapOffsets.removeAll()
        }
    }

    var todayReps: [PrepRep] {
        let cal = Calendar.current
        let now = Date()
        return reps
            .filter { !$0.unrated && cal.isDate($0.date, inSameDayAs: now) }
            .sorted { $0.date > $1.date }
    }

    var todayPendingSync: [PendingSyncRep] {
        let cal = Calendar.current
        let now = Date()
        return state.pendingSync.filter { cal.isDate($0.acceptedAt, inSameDayAs: now) }
    }

    var olderPendingSync: [PendingSyncRep] {
        let cal = Calendar.current
        let now = Date()
        return state.pendingSync.filter { !cal.isDate($0.acceptedAt, inSameDayAs: now) }
    }

    func refreshTodayDetectedActivity(now: Date = Date()) {
        resetDailySkipsIfNeeded()
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: now)
        let spans = ScreenWatcher.shared.spans(from: dayStart, to: now)
        var observations: [PrepScreenActivity.Observation] = spans.compactMap { s in
            let dur = max(0, min(s.end, now).timeIntervalSince(max(s.start, dayStart)))
            guard dur > 0 else { return nil }
            return PrepScreenActivity.Observation(
                app: s.app,
                title: s.title,
                durationSeconds: dur,
                lastSeen: min(s.end, now),
                active: s.active != false
            )
        }
        // Supplement with direct URL slugs seen today if Chrome titles weren't captured cleanly.
        let existingTitlesMatch = Set(observations.compactMap {
            PrepScreenActivity.matchItem(obs: $0, bySlug: bySlug, byNumber: [:], byNormTitle: [:])?.lcSlug
        })
        for (slug, info) in observedPracticeSlugsToday where !existingTitlesMatch.contains(slug) {
            observations.append(PrepScreenActivity.Observation(
                app: "Google Chrome",
                title: "",
                durationSeconds: info.seconds,
                lastSeen: info.lastSeen,
                active: true,
                slug: slug
            ))
        }

        let loggedTodayIDs = Set(todayReps.map(\.itemID))
        let pendingTodaySlugs = Set(todayPendingSync.map { $0.slug.lowercased() })
        let detected = PrepScreenActivity.detectUnlogged(
            observations: observations,
            catalog: catalog,
            loggedTodayIDs: loggedTodayIDs,
            pendingSyncSlugs: pendingTodaySlugs,
            dismissedIDs: dismissedDetectedToday,
            minSeconds: 60
        )
        if detected != todayDetectedActivity {
            todayDetectedActivity = detected
        }
    }

    func rebuildPlan() {
        resetDailySkipsIfNeeded()
        let now = Date()
        let todayDone = Set(reps.filter { !$0.unrated && Calendar.current.isDate($0.date, inSameDayAs: now) }.map(\.itemID))
        let openQueue = PrepManualQueue.open(state.manualQueue, reps: reps, catalogByID: byID)
        if openQueue != state.manualQueue {
            state.manualQueue = openQueue
            saveState()
        }
        let suggested = PrepPlanner.plan(
            budgetMinutes: selectedBudget,
            config: state.config,
            catalog: catalog,
            reps: reps,
            weeklyTrackMinutes: weeklyTrackMinutes(now: now),
            todayDoneIDs: todayDone,
            skippedIDs: skippedToday.union(openQueue.map(\.itemID)),
            swapOffsets: swapOffsets,
            activeTargetList: activeTargetList,
            now: now
        )
        dailyPlan = PrepManualQueue.apply(openQueue, to: suggested, catalogByID: byID)
    }

    // MARK: - Your own queue order

    func isInMyQueue(_ itemID: String) -> Bool {
        state.manualQueue.contains { $0.itemID == itemID }
    }

    /// Adds to the end of the rows you've ordered (above the planner's suggestions), or to the top.
    func addToQueue(_ itemID: String, atTop: Bool = false) {
        guard byID[itemID] != nil else { return }
        resetDailySkipsIfNeeded()
        skippedToday.remove(itemID)
        var queue = state.manualQueue.filter { $0.itemID != itemID }
        let entry = PrepQueueEntry(itemID: itemID, addedAt: Date())
        if atTop { queue.insert(entry, at: 0) } else { queue.append(entry) }
        state.manualQueue = queue
        queueChanged()
    }

    func moveInQueue(_ itemID: String, to index: Int) {
        state.manualQueue = PrepManualQueue.move(itemID, to: index, displayed: dailyPlan.slots.map(\.item.id),
                                                 queue: state.manualQueue, now: Date())
        queueChanged()
    }

    func moveInQueue(_ itemID: String, by offset: Int) {
        guard let i = dailyPlan.slots.firstIndex(where: { $0.item.id == itemID }) else { return }
        moveInQueue(itemID, to: i + offset)
    }

    /// Takes it out of today's queue (yours or the planner's) until tomorrow.
    func removeFromQueue(_ itemID: String) {
        state.manualQueue.removeAll { $0.itemID == itemID }
        saveState()
        skipToday(itemID)
    }

    func resetQueueOrder() {
        state.manualQueue.removeAll()
        queueChanged()
    }

    private func queueChanged() {
        saveState()
        rebuildPlan()
        StrategistStore.shared.refreshDeterministic(selectRecommendedBucket: false)
        AgentHarnessBridge.shared.requestExport()
    }

    // MARK: - Honest Prep Time Accounting (keeps coursework separate from interview prep)

    func todayTrackMinutes(now: Date = Date()) -> [ProblemDomain: Double] {
        trackMinutes(on: now, now: now)
    }

    func trackMinutes(on day: Date, now: Date = Date()) -> [ProblemDomain: Double] {
        let cal = Calendar.current
        let isToday = cal.isDate(day, inSameDayAs: now)
        let start = cal.startOfDay(for: day)
        let through = isToday ? now : (cal.date(byAdding: .day, value: 1, to: start) ?? now)
        let saved = FocusStats.focusCategoryMinutes(
            sessionStore.sessions,
            live: isToday ? timer?.currentInProgressSession : nil,
            on: start,
            through: through,
            lifeTags: []
        )
        let dayReps = reps.filter { !$0.unrated && cal.isDate($0.date, inSameDayAs: start) }
        return combineTrackMinutes(categoryMinutes: saved, reps: dayReps, includeLiveRunning: isToday, now: now)
    }

    func trackMinutes(endingOn endDay: Date, now: Date = Date()) -> [ProblemDomain: Double] {
        let cal = Calendar.current
        let endStart = cal.startOfDay(for: endDay)
        let start = cal.date(byAdding: .day, value: -6, to: endStart) ?? endStart
        let endBound = cal.date(byAdding: .day, value: 1, to: endStart) ?? endStart
        let includesToday = cal.isDate(endStart, inSameDayAs: now)

        var catTotals: [String: Double] = [:]
        for offset in 0..<7 {
            guard let day = cal.date(byAdding: .day, value: -offset, to: endStart),
                  let next = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            let isToday = cal.isDate(day, inSameDayAs: now)
            let live = isToday ? timer?.currentInProgressSession : nil
            let through = isToday ? now : next
            let m = FocusStats.focusCategoryMinutes(sessionStore.sessions, live: live, on: day, through: through, lifeTags: [])
            for (k, v) in m { catTotals[k, default: 0] += v }
        }
        let weekReps = reps.filter { !$0.unrated && $0.date >= start && $0.date < endBound }
        return combineTrackMinutes(categoryMinutes: catTotals, reps: weekReps, includeLiveRunning: includesToday, now: now)
    }

    var todayPrepMinutes: Double {
        todayTrackMinutes().values.reduce(0, +)
    }

    var todayRatedCount: Int {
        reps.filter { !$0.unrated && Calendar.current.isDateInToday($0.date) }.count
    }

    func weeklyTrackMinutes(now: Date = Date()) -> [ProblemDomain: Double] {
        trackMinutes(endingOn: now, now: now)
    }

    func priorWeekPrepMinutes(now: Date = Date()) -> Double {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: now)
        let weekStart = cal.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
        let priorStart = cal.date(byAdding: .day, value: -7, to: weekStart) ?? weekStart

        var catTotals: [String: Double] = [:]
        for offset in 7..<14 {
            guard let day = cal.date(byAdding: .day, value: -offset, to: todayStart),
                  let next = cal.date(byAdding: .day, value: 1, to: day) else { continue }
            let m = FocusStats.focusCategoryMinutes(sessionStore.sessions, live: nil, on: day, through: next, lifeTags: [])
            for (k, v) in m { catTotals[k, default: 0] += v }
        }
        let priorReps = reps.filter { !$0.unrated && $0.date >= priorStart && $0.date < weekStart }
        return combineTrackMinutes(categoryMinutes: catTotals, reps: priorReps, includeLiveRunning: false, now: now).values.reduce(0, +)
    }

    private func combineTrackMinutes(categoryMinutes: [String: Double], reps: [PrepRep],
                                     includeLiveRunning: Bool, now: Date) -> [ProblemDomain: Double] {
        func repMinutes(_ track: ProblemDomain) -> Double {
            reps.filter { $0.track == track }.reduce(0.0) { acc, r in
                acc + (r.seconds.map { $0 / 60 } ?? Double(r.targetMinutes) * 0.75)
            }
        }
        let liveExtra: (ProblemDomain) -> Double = { track in
            guard includeLiveRunning, let r = self.state.running, r.track == track else { return 0 }
            return r.elapsed(at: now) / 60
        }
        // SWE uses LeetCode timer minutes; Quant uses Quant timer minutes;
        // ML uses logged ML prep reps (not generic AI coursework like CPSC 7770).
        let swe = max(categoryMinutes[FocusCategories.leetCode] ?? 0, repMinutes(.swe) + liveExtra(.swe))
        let quant = max(categoryMinutes["Quant"] ?? 0, repMinutes(.quant) + liveExtra(.quant))
        let ml = repMinutes(.ml) + liveExtra(.ml)
        return [.swe: swe, .quant: quant, .ml: ml]
    }

    // MARK: - LeetCode Sync (Unrated Inbox — never fabricates clean solves)

    private func scheduleSync() {
        syncTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let now = Date()
                let recentActivity = self.lastLeetCodeActivityAt.map { now.timeIntervalSince($0) < 2 * 3600 } ?? false
                    || !self.todayDetectedActivity.isEmpty
                let minGap: TimeInterval = recentActivity ? 600 : 3600
                self.triggerQuickSyncIfDue(minGap: minGap)
            }
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(20))
            await self?.syncFromLeetCode()
        }
    }

    private func triggerQuickSyncIfDue(minGap: TimeInterval) {
        guard Date().timeIntervalSince(lastAutoSyncAt) >= minGap else { return }
        Task { @MainActor [weak self] in
            await self?.syncFromLeetCode()
        }
    }

    func syncNow() async {
        historyAsk = Date().timeIntervalSince1970 * 1000
        await syncFromLeetCode()
    }

    func syncFromLeetCode() async {
        let username = settings.leetCodeUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !username.isEmpty, !syncing else { return }
        syncing = true
        lastAutoSyncAt = Date()
        defer { syncing = false }
        do {
            let (data, response) = try await URLSession.shared.data(for: LeetCodeSync.request(username: username))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw LeetCodeSync.SyncError.unreadable }
            let profile = try LeetCodeSync.decode(data)
            let (queued, _) = applySync(LeetCodeSync.plan(accepted: profile.accepted, logged: loggedForSync(), now: Date()))
            syncStatus = SyncStatus(at: Date(), profile: profile, queued: queued, error: nil)
            SyncLog.event("leetCodeSync", ["solved": "\(profile.solved)", "queued": "\(queued)"])
        } catch {
            let message = (error as? LeetCodeSync.SyncError) == .noSuchUser ? "No LeetCode user named \(username)"
                : "Couldn't reach LeetCode"
            syncStatus = SyncStatus(at: Date(), profile: syncStatus?.profile, queued: 0, error: message)
        }
    }

    func importHistory(_ data: Data) {
        guard let history = try? LeetCodeSync.decodeHistory(data) else {
            historyStatus = HistoryStatus(at: Date(), history: nil, queued: 0, importedUnrated: 0, error: "Couldn't read what Chrome sent")
            return
        }
        guard history.signedIn else {
            historyStatus = HistoryStatus(at: Date(), history: history, queued: 0, importedUnrated: 0, error: "Chrome isn't signed in to LeetCode")
            return
        }
        if settings.leetCodeUsername.isEmpty, !history.username.isEmpty { settings.leetCodeUsername = history.username }
        let (queued, unrated) = applySync(LeetCodeSync.plan(accepted: history.accepted, logged: loggedForSync(), now: Date()))
        historyStatus = HistoryStatus(at: Date(), history: history, queued: queued, importedUnrated: unrated, error: history.error)
        SyncLog.event("leetCodeHistory", ["solved": history.solved.count, "queued": queued, "unrated": unrated])
    }

    private func applySync(_ actions: [LeetCodeSync.Action]) -> (queued: Int, importedUnrated: Int) {
        let cutoff = Calendar.current.date(byAdding: .day, value: -14, to: Date()) ?? .distantPast
        var queued = 0
        var importedUnrated = 0
        var stateChanged = false
        var freshTodaySolves: [PendingSyncRep] = []

        for action in actions {
            switch action {
            case .repair(let id, let a):
                guard let old = problemStore.problems.first(where: { $0.id == id }) else { continue }
                let p = lcCatalog.problem(slug: a.slug)
                problemStore.update(ProblemEntry(
                    id: old.id, date: old.date, title: p?.title ?? a.title, domain: old.domain,
                    categories: old.categories.isEmpty ? (p?.categories ?? []) : old.categories,
                    difficulty: p?.difficulty ?? old.difficulty, source: old.source,
                    needsReview: old.needsReview, confidence: old.confidence, notes: old.notes,
                    url: "https://leetcode.com/problems/\(a.slug)/", solveMinutes: old.solveMinutes
                ))
            case .add(let a):
                let pending = PendingSyncRep(slug: a.slug, title: bySlug[a.slug]?.title ?? a.title, acceptedAt: a.date)
                guard !state.dismissedSyncIDs.contains(pending.id),
                      !state.pendingSync.contains(where: { $0.id == pending.id }) else { continue }
                if a.date >= cutoff {
                    state.pendingSync.insert(pending, at: 0)
                    stateChanged = true
                    queued += 1
                    if Calendar.current.isDateInToday(a.date), !alertedSyncIDs.contains(pending.id) {
                        freshTodaySolves.append(pending)
                    }
                } else {
                    // Older historical solves enter as unrated coverage so they don't skew interview-ready metrics.
                    let item = bySlug[a.slug]
                    let entryID = UUID()
                    let entry = ProblemEntry(
                        id: entryID, date: a.date, title: item?.title ?? a.title, domain: .swe,
                        categories: item.map { [$0.topic] } ?? [], difficulty: item?.difficulty ?? .medium,
                        source: "LeetCode", needsReview: false, confidence: .solid,
                        notes: "Imported from LeetCode history (unrated)",
                        url: "https://leetcode.com/problems/\(a.slug)/", solveMinutes: nil
                    )
                    if problemStore.add(entry) {
                        state.metaByID[entryID.uuidString] = PrepRepMeta(itemID: "lc:\(a.slug)", seconds: nil,
                                                                          targetMinutes: item?.targetMinutes, failureMode: nil, unrated: true)
                        stateChanged = true
                        importedUnrated += 1
                    }
                }
            }
        }
        if stateChanged {
            state.pendingSync.sort { $0.acceptedAt > $1.acceptedAt }
            saveState()
            recomputeReps(from: problemStore.problems)
        }
        // Calm non-stealing toast for a brand-new accepted submission today (never steals focus).
        if let newest = freshTodaySolves.sorted(by: { $0.acceptedAt > $1.acceptedAt }).first {
            for s in freshTodaySolves { alertedSyncIDs.insert(s.id) }
            AutopilotToast.shared.showNotice(
                title: "Solved \(newest.title)",
                detail: "Tap Log to capture notes & approaches",
                accent: ProblemDomain.swe.color,
                actionTitle: "Log"
            ) { [weak self] in
                guard let self else { return }
                self.pendingSyncForDebrief = newest
                self.openPrepHub?()
            }
        }
        return (queued, importedUnrated)
    }

    func item(for pending: PendingSyncRep) -> PrepItem {
        bySlug[pending.slug] ?? PrepItem(
            id: "lc:\(pending.slug)", track: .swe, format: .algorithm, title: pending.title,
            topic: "Arrays & Hashing", difficulty: .medium,
            url: "https://leetcode.com/problems/\(pending.slug)/", sourceLabel: "LeetCode", lcSlug: pending.slug
        )
    }

    func ratePendingSync(_ pending: PendingSyncRep, rating: Confidence, usedHelp: Bool) {
        let item = item(for: pending)
        let saved = logRep(item: item, rating: rating, seconds: nil, usedHelp: usedHelp,
                           failureMode: nil, notes: "", at: pending.acceptedAt)
        if saved {
            state.pendingSync.removeAll { $0.id == pending.id }
            saveState()
        }
    }

    // MARK: - AI Reflection Parsing

    func parseDebrief(text: String, item: PrepItem?, stopwatch: CompletedStopwatch?) async -> PrepNoteParser.ParsedRep {
        let activeFollowUp = item.flatMap { nextFollowUp(for: $0.id)?.followUp.prompt }
        let cloud: (@Sendable (String, String) async -> Data?)? = Coach.client.map { client in
            { @Sendable system, prompt in
                let model = XAIClient.Model.fast
                let schema = PrepNoteParser.singleCloudSchema
                let estimate = XAIClient.estimateUSD(model: model, text: system + prompt, images: 0, maxOutputTokens: 700)
                return try? await Coach.budget.run(estimateUSD: estimate, model: model, purpose: "prep-log") {
                    try await client.complete(model: model, system: system, text: prompt, schema: schema,
                                              maxOutputTokens: 700, timeout: 25)
                }.json
            }
        }
        return await PrepNoteParser.parseSingle(
            text: text,
            item: item,
            stopwatchSeconds: stopwatch?.seconds,
            detectedAI: stopwatch?.detectedAIAssist ?? false,
            activeFollowUp: activeFollowUp,
            cloud: cloud
        )
    }

    func parseSessionJournal(text: String) async -> PrepNoteParser.SessionParseResult {
        let priority = dailyPlan.slots.map(\.item)
            + (activeTargetList?.items.compactMap { byID[$0.itemID] } ?? [])
            + reps.suffix(8).compactMap { byID[$0.itemID] }
        let cloud: (@Sendable (String, String) async -> Data?)? = Coach.client.map { client in
            { @Sendable system, prompt in
                let model = XAIClient.Model.fast
                let schema = PrepNoteParser.sessionCloudSchema
                let estimate = XAIClient.estimateUSD(model: model, text: system + prompt, images: 0, maxOutputTokens: 1200)
                return try? await Coach.budget.run(estimateUSD: estimate, model: model, purpose: "prep-journal") {
                    try await client.complete(model: model, system: system, text: prompt, schema: schema,
                                              maxOutputTokens: 1200, timeout: 30)
                }.json
            }
        }
        return await PrepNoteParser.parseSession(
            text: text,
            catalog: catalog,
            priorityItems: priority,
            cloud: cloud
        )
    }

    func dismissPendingSync(_ pending: PendingSyncRep) {
        state.pendingSync.removeAll { $0.id == pending.id }
        state.dismissedSyncIDs.insert(pending.id)
        saveState()
    }

    static func agentContextSummary(detailed: Bool = false) -> String? {
        guard let prep = PrepStore.shared else { return nil }
        let now = Date()
        let today = prep.todayTrackMinutes(now: now)
        let week = prep.weeklyTrackMinutes(now: now)
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now)) ?? .distantPast
        let w = PrepAnalytics.window(prep.reps.filter { $0.date >= weekStart })
        let failures = PrepAnalytics.failureModes(prep.reps, days: 30, now: now).prefix(5)
        let scopedDue = prep.focusedDueQueue
        let due = scopedDue.prefix(detailed ? 10 : 5).compactMap { state -> String? in
            guard let item = prep.item(for: state.itemID) else { return nil }
            return "\(item.title) [\(item.track.rawValue)]"
        }
        let fmtTracks: ([ProblemDomain: Double]) -> String = { m in
            ProblemDomain.allCases.map { "\($0.rawValue) \(PrepClock.minutesLabel(m[$0, default: 0]))" }.joined(separator: ", ")
        }
        var lines = [
            "INTERVIEW PREP HUB (goal \(prep.state.config.dailyMinMinutes)–\(prep.state.config.dailyTargetMinutes)m/day):",
            "- Today: \(PrepClock.minutesLabel(today.values.reduce(0, +))) (\(fmtTracks(today)))",
            "- Last 7 days: \(PrepClock.minutesLabel(week.values.reduce(0, +))) (\(fmtTracks(week))); \(w.ratedReps) rated reps"
                + (w.readyShare.map { ", \(Int(($0 * 100).rounded()))% interview-ready" } ?? ""),
        ]
        if let active = prep.activeTargetList {
            let prog = prep.targetProgress(for: active, now: now)
            lines.append("- Active Company Final Mode: \(active.company) \(active.role) (\(prog.paceLine); Bases cold \(prog.tier1BasesCold)/\(prog.tier1Total), 2nd-day \(prog.tier1SecondDayVerified)/\(prog.tier1Total), Tier-1 follow-ups \(prog.tier1FollowUpsCoded)/\(prog.tier1FollowUpsTotal))")
            let t1 = active.tier1Items.filter { !$0.alreadyAsked }
            let untouched = t1.filter { prep.itemStatus(for: $0, now: now).stage == .untouched }.map(\.title)
            let needsWork = t1.filter { prep.itemStatus(for: $0, now: now).stage == .needsWork }.map(\.title)
            if !untouched.isEmpty { lines.append("  - Tier-1 untouched (priority sweep): \(untouched.joined(separator: ", "))") }
            if !needsWork.isEmpty { lines.append("  - Tier-1 shaky/needs timed clean rep: \(needsWork.joined(separator: ", "))") }
            if !due.isEmpty {
                lines.append("- Target-list cold redos due (\(scopedDue.count)): " + due.joined(separator: "; "))
            }
            lines.append("- Note: \(prep.offTargetDueQueue.count) off-target legacy LeetCode redos are paused during \(active.company) Final Mode — do NOT assign off-target problems like Add Binary or Two Sum.")
        } else {
            if let u = prep.state.config.upcomingInterview {
                let trackName = u.track?.rawValue ?? "All tracks"
                lines.append("- Upcoming interview: \(u.title) (\(trackName)) on \(u.date.formatted(date: .abbreviated, time: .omitted))")
            }
            if !due.isEmpty {
                lines.append("- Due cold redos (\(scopedDue.count)): " + due.joined(separator: "; "))
            }
        }
        if !failures.isEmpty {
            lines.append("- Top failure modes (30d): " + failures.map { "\($0.mode.rawValue) (\($0.count)×)" }.joined(separator: ", "))
        }
        if detailed {
            for track in ProblemDomain.allCases {
                let weak = PrepAnalytics.topics(prep.reps, track: track).prefix(3)
                if !weak.isEmpty {
                    lines.append("- Weakest \(track.rawValue) topics: " + weak.map { "\($0.topic) (\(Int($0.readyShare * 100))% ready)" }.joined(separator: ", "))
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    private func loggedForSync() -> [LeetCodeSync.Logged] {
        problemStore.problems.filter { $0.domain == .swe }.map {
            LeetCodeSync.Logged(
                id: $0.id,
                slug: lcCatalog.problem(matching: $0)?.slug ?? PrepURL.slug(fromURL: $0.url),
                date: $0.date,
                fromLeetCode: $0.source.localizedCaseInsensitiveContains("leetcode")
            )
        }
    }

    // MARK: - Evening Nudge

    private func scheduleNudge() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.nudgeID, "leetcode-nudge"])
        guard WorkspaceProfileStore.shared.isEnabled(.interviewPrep) else { return }
        let minGoal = Double(state.config.dailyMinMinutes)
        guard settings.leetCodeNudge, todayPrepMinutes < minGoal else { return }

        let cal = Calendar.current
        guard let fire = cal.date(bySettingHour: settings.leetCodeNudgeMinutes / 60,
                                  minute: settings.leetCodeNudgeMinutes % 60, second: 0, of: Date()),
              fire > Date() else { return }

        let remaining = Int((minGoal - todayPrepMinutes).rounded())
        let content = UNMutableNotificationContent()
        content.title = "\(remaining) min left to hit today's interview prep floor"
        if let first = dailyPlan.slots.first {
            content.body = "Next up: \(first.item.title) (\(first.item.track.rawValue), \(first.estimatedMinutes)m)."
        } else {
            content.body = "Open Interview Prep for your SWE, Quant, and ML plan."
        }
        content.sound = .default
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: fire)
        center.add(UNNotificationRequest(identifier: Self.nudgeID, content: content,
                                         trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }
}
