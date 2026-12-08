import Foundation
import Combine
import FocusCore

/// Owns user-defined tracking rules (`Focus/user-rules.json`), over-the-air remote rules &
/// drift thresholds (`Focus/remote-rules.json`, synced from `/v1/config`), and 1-click
/// privacy-safe diagnostic reporting (`POST /v1/diagnostics`).
@MainActor
final class TrackingRulesStore: ObservableObject {
    static let shared = TrackingRulesStore()

    @Published private(set) var userRules: [TrackingRule] = []
    @Published private(set) var remoteConfig: RemoteConfigPayload = RemoteConfigPayload()
    @Published private(set) var lastRemoteSyncAt: Date?
    @Published private(set) var syncingRemote = false
    @Published private(set) var remoteStatus: String = ""
    @Published private(set) var sendingDiagnostics = false
    @Published private(set) var diagnosticsStatus: String = ""

    private var timer: Timer?

    nonisolated private static var userFileURL: URL {
        FocusModelContainer.appSupportFocusDir.appendingPathComponent("user-rules.json")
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
                driftConfig: remoteConfig.driftConfig
            )
        )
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
