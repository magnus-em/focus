import Foundation
import Combine
import FocusCore

/// Owns user-defined tracking rules (`Focus/user-rules.json`), over-the-air remote rules &
/// drift thresholds (`Focus/remote-rules.json`, synced from `/v1/config`), and 1-click
/// privacy-safe diagnostic reporting (`POST /v1/diagnostics`).
@MainActor
final class TrackingRulesStore: ObservableObject {
    static let shared = TrackingRulesStore()

    struct TeachingOutcome: Equatable {
        let teachingID: String
        let summary: String
        let relabeledTo: String?
        let ruleCount: Int
        let usedGrok: Bool
    }

    @Published private(set) var userRules: [TrackingRule] = []
    @Published private(set) var teachings: [UserTeaching] = []
    @Published private(set) var remoteConfig: RemoteConfigPayload = RemoteConfigPayload()
    @Published private(set) var lastRemoteSyncAt: Date?
    @Published private(set) var syncingRemote = false
    @Published private(set) var teachingInFlight = false
    @Published private(set) var remoteStatus: String = ""
    @Published private(set) var sendingDiagnostics = false
    @Published private(set) var diagnosticsStatus: String = ""

    private var timer: Timer?

    nonisolated private static var userFileURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("user-rules.json")
    }

    nonisolated private static var teachingsFileURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("user-teachings.json")
    }

    nonisolated private static var remoteFileURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("remote-rules.json")
    }

    nonisolated private static var diagnosticsDirURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("diagnostics", isDirectory: true)
    }

    private init() {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: Self.userFileURL),
           let loaded = try? dec.decode([TrackingRule].self, from: data) {
            userRules = loaded
        }
        if let data = try? Data(contentsOf: Self.teachingsFileURL),
           let loaded = try? dec.decode([UserTeaching].self, from: data) {
            teachings = loaded
        }
        if let data = try? Data(contentsOf: Self.remoteFileURL),
           let loaded = try? dec.decode(RemoteConfigPayload.self, from: data) {
            remoteConfig = loaded
            lastRemoteSyncAt = loaded.updatedAt
        }
        publishRegistry()
    }

    func start() {
        guard timer == nil else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            await self?.refreshRemoteConfig(userInitiated: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.refreshRemoteConfig(userInitiated: false)
            }
        }
    }

    var remoteRules: [TrackingRule] { remoteConfig.rules }
    var driftConfig: DriftConfig { remoteConfig.driftConfig }

    @discardableResult
    func addUserRule(_ rule: TrackingRule) -> TrackingRule {
        var normalized = rule
        normalized.source = .user
        normalized.pattern = TrackingRule.normalizePattern(rule.pattern, kind: rule.matchKind)
        guard !normalized.pattern.isEmpty else { return normalized }
        userRules.removeAll { $0.matchKind == normalized.matchKind && $0.pattern == normalized.pattern }
        userRules.insert(normalized, at: 0)
        saveUserRules()
        publishRegistry()
        SyncLog.event("trackingRuleAdded", [
            "kind": normalized.matchKind.rawValue,
            "pattern": normalized.pattern,
            "action": normalized.action.shortLabel,
        ])
        return normalized
    }

    func removeUserRule(id: String) {
        userRules.removeAll { $0.id == id }
        saveUserRules()
        publishRegistry()
    }

    /// Captures the last real non-Focus, non-private window so clicking the menu bar icon or Focus window
    /// preserves what "stuff like this" refers to.
    func currentScreenContext(runningBlock: String? = nil) -> TeachingCompiler.ScreenContext? {
        let now = Date()
        if let r = FocusStreakStore.shared.reading,
           !r.bundle.isEmpty,
           !ScreenWatcher.isOwnBundle(r.bundle),
           !ScreenWatcher.privateApps.contains(r.bundle),
           r.category != WindowTimeline.privateCategory {
            let url = latestBrowserURL(matchingBundle: r.bundle, at: now)
            return TeachingCompiler.ScreenContext(
                app: r.app,
                bundle: r.bundle,
                title: r.title,
                url: url,
                summary: r.detail,
                currentCategory: r.category,
                runningBlock: runningBlock
            )
        }
        if let s = ScreenWatcher.shared.samples.last(where: {
            now.timeIntervalSince($0.date) < 15 * 60
                && !ScreenWatcher.isOwnBundle($0.bundleID)
                && !ScreenWatcher.privateApps.contains($0.bundleID)
                && $0.summary != "Private"
        }) {
            let url = latestBrowserURL(matchingBundle: s.bundleID, at: now)
            return TeachingCompiler.ScreenContext(
                app: s.app,
                bundle: s.bundleID,
                title: s.title,
                url: url,
                summary: s.summary,
                currentCategory: s.category,
                runningBlock: runningBlock
            )
        }
        return nil
    }

    private func latestBrowserURL(matchingBundle bundle: String, at now: Date) -> String? {
        guard bundle == "com.google.Chrome",
              let tab = BrowserBridge.shared.activeTab,
              now.timeIntervalSince(tab.at) < 180,
              !tab.url.isEmpty else { return nil }
        return tab.url
    }

    /// Compiles a plain-English teaching note ("when I'm doing stuff like this that means Research")
    /// using Grok (when configured) or instant local heuristics, persists both the prompt instruction
    /// and any compiled deterministic rules, and relabels the current window when referenced.
    func teach(
        _ rawText: String,
        context: TeachingCompiler.ScreenContext?,
        settings: AppSettings
    ) async -> TeachingOutcome? {
        let cleaned = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, !teachingInFlight else { return nil }
        teachingInFlight = true
        defer { teachingInFlight = false }

        let allCategories = settings.tags
        let focusCategories = settings.tags.filter { !FocusCategories.isLife($0) }
        let compiled = await TeachingCompiler.compile(
            instruction: cleaned,
            context: context,
            categories: allCategories,
            focusCategories: focusCategories,
            grokClient: Coach.client
        )
        guard !compiled.promptInstruction.isEmpty else { return nil }

        var savedRuleIDs: [String] = []
        for rule in compiled.rules {
            let saved = addUserRule(rule)
            savedRuleIDs.append(saved.id)
        }

        let teaching = UserTeaching(
            rawText: cleaned,
            promptInstruction: compiled.promptInstruction,
            generatedRuleIDs: savedRuleIDs,
            targetCategory: compiled.targetCategory,
            contextSummary: context?.shortDescription
        )
        teachings.insert(teaching, at: 0)
        if teachings.count > 40 {
            teachings = Array(teachings.prefix(40))
        }
        saveTeachings()
        publishRegistry()

        // Immediately apply relabeling & streak healing when the user referred to the current window.
        if let relabel = compiled.relabelCurrentAs, let ctx = context, !ctx.bundle.isEmpty {
            let now = Date()
            if !ScreenWatcher.isGeneric(title: ctx.title, app: ctx.app) {
                let key = ScreenWatcher.memoryKey(bundle: ctx.bundle, title: ctx.title)
                ScreenWatcher.learn([key], as: relabel)
                ScreenWatcher.shared.relabelRecentSample(memoryKey: key, to: relabel, since: now.addingTimeInterval(-300))
            }
            if !FocusCategories.isLife(relabel) && relabel != "Break" {
                WorkContextStore.shared.ingestUserCorrection(
                    app: ctx.app, title: ctx.title, category: relabel, course: nil, at: now
                )
                FocusStreakStore.shared.healDistraction(now: now)
                FocusStreakStore.shared.corrected(category: relabel, course: nil)
            }
        }

        SyncLog.event("userTeachingAdded", [
            "target": compiled.targetCategory ?? "",
            "rules": savedRuleIDs.count,
            "grok": compiled.usedGrok,
            "relabel": compiled.relabelCurrentAs ?? "",
        ])

        return TeachingOutcome(
            teachingID: teaching.id,
            summary: compiled.summary,
            relabeledTo: compiled.relabelCurrentAs,
            ruleCount: savedRuleIDs.count,
            usedGrok: compiled.usedGrok
        )
    }

    /// Instant 1-click rule for whatever app/page is currently on screen (zero network wait).
    func quickRule(
        category: String,
        context: TeachingCompiler.ScreenContext,
        settings: AppSettings
    ) -> TeachingOutcome? {
        let allCategories = settings.tags
        let focusCategories = settings.tags.filter { !FocusCategories.isLife($0) }
        let phrase = "Always count stuff like this as \(category)"
        let compiled = TeachingCompiler.compileHeuristic(
            instruction: phrase,
            context: context,
            categories: allCategories,
            focusCategories: focusCategories
        )
        guard !compiled.promptInstruction.isEmpty else { return nil }

        var savedRuleIDs: [String] = []
        for rule in compiled.rules {
            let saved = addUserRule(rule)
            savedRuleIDs.append(saved.id)
        }

        let teaching = UserTeaching(
            rawText: phrase,
            promptInstruction: compiled.promptInstruction,
            generatedRuleIDs: savedRuleIDs,
            targetCategory: category,
            contextSummary: context.shortDescription
        )
        teachings.insert(teaching, at: 0)
        if teachings.count > 40 {
            teachings = Array(teachings.prefix(40))
        }
        saveTeachings()
        publishRegistry()

        if !context.bundle.isEmpty {
            let now = Date()
            if !ScreenWatcher.isGeneric(title: context.title, app: context.app) {
                let key = ScreenWatcher.memoryKey(bundle: context.bundle, title: context.title)
                ScreenWatcher.learn([key], as: category)
                ScreenWatcher.shared.relabelRecentSample(memoryKey: key, to: category, since: now.addingTimeInterval(-300))
            }
            if !FocusCategories.isLife(category) && category != "Break" {
                WorkContextStore.shared.ingestUserCorrection(
                    app: context.app, title: context.title, category: category, course: nil, at: now
                )
                FocusStreakStore.shared.healDistraction(now: now)
                FocusStreakStore.shared.corrected(category: category, course: nil)
            }
        }

        SyncLog.event("userQuickRuleAdded", [
            "target": category,
            "rules": savedRuleIDs.count,
        ])

        return TeachingOutcome(
            teachingID: teaching.id,
            summary: compiled.summary,
            relabeledTo: category,
            ruleCount: savedRuleIDs.count,
            usedGrok: false
        )
    }

    func removeTeaching(id: String) {
        if let existing = teachings.first(where: { $0.id == id }) {
            let dropIDs = Set(existing.generatedRuleIDs)
            if !dropIDs.isEmpty {
                userRules.removeAll { dropIDs.contains($0.id) }
                saveUserRules()
            }
        }
        teachings.removeAll { $0.id == id }
        saveTeachings()
        publishRegistry()
    }

    func renameCategoryReferences(from oldName: String, to newName: String) {
        var changed = false
        for i in userRules.indices {
            if case .focus(let cat) = userRules[i].action,
               let cat, cat.caseInsensitiveCompare(oldName) == .orderedSame {
                userRules[i].action = .focus(category: newName)
                changed = true
            }
        }
        if changed {
            saveUserRules()
            publishRegistry()
        }
    }

    func clearCategoryReferences(for removedName: String) {
        var changed = false
        for i in userRules.indices {
            if case .focus(let cat) = userRules[i].action,
               let cat, cat.caseInsensitiveCompare(removedName) == .orderedSame {
                userRules[i].action = .focus(category: nil)
                changed = true
            }
        }
        if changed {
            saveUserRules()
            publishRegistry()
        }
    }

    func refreshRemoteConfig(userInitiated: Bool) async {
        let base = SocialStore.shared.normalizedServerBaseURL
        guard !base.isEmpty, !syncingRemote else { return }
        syncingRemote = true
        if userInitiated { remoteStatus = "Checking for rule updates…" }
        defer { syncingRemote = false }

        let uid = SocialStore.shared.userId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let urlStr = uid.isEmpty ? "\(base)/v1/config" : "\(base)/v1/config?userId=\(uid)"
        guard let url = URL(string: urlStr) else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 12
        req.setValue("Focus/\(AppUpdater.shared.currentVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                if userInitiated { remoteStatus = "No remote updates available" }
                return
            }
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            let decoded = try dec.decode(RemoteConfigPayload.self, from: data)
            remoteConfig = decoded
            lastRemoteSyncAt = Date()
            saveRemoteConfig()
            publishRegistry()
            if userInitiated {
                let n = decoded.rules.count
                remoteStatus = n == 0
                    ? "Synced · using default rules"
                    : "Synced · \(n) remote rule\(n == 1 ? "" : "s") active"
            }
            if let minVer = decoded.minRecommendedVersion,
               !minVer.isEmpty,
               AppUpdater.isVersion(minVer, newerThan: AppUpdater.shared.currentVersion) {
                await AppUpdater.shared.checkForUpdates(userInitiated: false)
            }
        } catch {
            if userInitiated { remoteStatus = "Couldn't reach Focus updates server" }
        }
    }

    /// Uploads a privacy-sanitized troubleshooting snapshot to `/v1/diagnostics` (and saves a local copy).
    /// Private apps (Messages, Passwords, Mail, WhatsApp, etc.) are always excluded.
    func sendDiagnostics(note: String, includeTitles: Bool) async -> String? {
        guard !sendingDiagnostics else { return nil }
        sendingDiagnostics = true
        diagnosticsStatus = "Preparing diagnostic report…"
        defer { sendingDiagnostics = false }

        let profile = WorkspaceProfileStore.shared.profile
        let watcher = ScreenWatcher.shared
        let now = Date()
        let iso = ISO8601DateFormatter()

        let recentSamples: [[String: Any]] = watcher.samples.suffix(40).compactMap { s in
            guard !ScreenWatcher.privateApps.contains(s.bundleID), s.summary != "Private" else { return nil }
            var row: [String: Any] = [
                "at": iso.string(from: s.date),
                "app": s.app,
                "bundle": s.bundleID,
                "category": s.category ?? "Unclear",
                "source": s.source ?? "",
                "reason": s.reason ?? "",
                "uncertain": s.uncertain,
                "active": s.active,
            ]
            if includeTitles {
                row["title"] = String(s.title.prefix(120))
                row["summary"] = String(s.summary.prefix(140))
            }
            return row
        }

        let ruleSummaries = (userRules + remoteRules).map { r in
            [
                "kind": r.matchKind.rawValue,
                "pattern": r.pattern,
                "action": r.action.shortLabel,
                "source": r.source.rawValue,
            ]
        }

        let recentNudges: [String] = {
            let url = InsightsStore.directory.appendingPathComponent("nudges.jsonl")
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
            return Array(text.split(separator: "\n").suffix(15).map(String.init))
        }()

        let payload: [String: Any] = [
            "appVersion": AppUpdater.shared.currentVersion,
            "buildNumber": (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "",
            "bundleID": Bundle.main.bundleIdentifier ?? "",
            "osVersion": ProcessInfo.processInfo.operatingSystemVersionString,
            "capturedAt": iso.string(from: now),
            "userId": SocialStore.shared.userId,
            "displayName": SocialStore.shared.displayName,
            "note": note.trimmingCharacters(in: .whitespacesAndNewlines),
            "includeTitles": includeTitles,
            "simpleFocusMode": profile.isSimpleFocusMode,
            "focusCategories": profile.focusTagNames,
            "lifeCategories": profile.lifeTagNames,
            "adaptiveCategoriesEnabled": profile.adaptiveCategoriesEnabled,
            "cloudAIEnabled": UserDefaults.standard.bool(forKey: Coach.enabledKey),
            "cloudAIKeyConfigured": XAIKey.load() != nil,
            "chromeExtensionConnected": BrowserBridge.shared.lastContact.map { now.timeIntervalSince($0) < 120 } ?? false,
            "screenWatcherStatus": watcher.status,
            "coachStatus": watcher.coachStatus,
            "rules": ruleSummaries,
            "teachings": teachings.prefix(20).map { ["raw": $0.rawText, "prompt": $0.promptInstruction, "target": $0.targetCategory ?? ""] },
            "recentSamples": recentSamples,
            "recentNudges": recentNudges,
        ]

        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            diagnosticsStatus = "Could not serialize diagnostics"
            return nil
        }

        // Always save a local backup copy too.
        try? FileManager.default.createDirectory(at: Self.diagnosticsDirURL, withIntermediateDirectories: true)
        let localFile = Self.diagnosticsDirURL.appendingPathComponent("diag-\(Int(now.timeIntervalSince1970)).json")
        try? data.write(to: localFile, options: .atomic)

        let base = SocialStore.shared.normalizedServerBaseURL
        guard !base.isEmpty, let url = URL(string: "\(base)/v1/diagnostics") else {
            diagnosticsStatus = "Saved locally to Focus/diagnostics/ (no server configured)"
            return nil
        }

        if SocialStore.shared.authToken.isEmpty {
            await SocialStore.shared.registerProfile()
        }
        let token = SocialStore.shared.authToken
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        req.httpBody = data

        do {
            let (respData, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code),
               let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any],
               let reportId = obj["reportId"] as? String {
                diagnosticsStatus = "Sent! Report ID: \(reportId)"
                return reportId
            }
            diagnosticsStatus = "Saved locally; server upload returned HTTP \(code)"
            return nil
        } catch {
            diagnosticsStatus = "Saved locally; upload failed (\(error.localizedDescription))"
            return nil
        }
    }

    private func publishRegistry() {
        TrackingRulesRegistry.apply(
            TrackingRuleSet(
                userRules: userRules,
                remoteRules: remoteConfig.rules,
                teachings: teachings,
                driftConfig: remoteConfig.driftConfig
            )
        )
    }

    private func saveTeachings() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(teachings) {
            try? FileManager.default.createDirectory(at: Self.teachingsFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.teachingsFileURL, options: .atomic)
        }
    }

    private func saveUserRules() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(userRules) {
            try? FileManager.default.createDirectory(at: Self.userFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.userFileURL, options: .atomic)
        }
    }

    private func saveRemoteConfig() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(remoteConfig) {
            try? FileManager.default.createDirectory(at: Self.remoteFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: Self.remoteFileURL, options: .atomic)
        }
    }
}
