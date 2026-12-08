import Foundation

/// Extensible, user- and remote-configurable screen tracking rules that evaluate ahead of
/// local heuristics and LLMs. User rules always take precedence over OTA remote rules.
public struct TrackingRule: Codable, Equatable, Identifiable, Sendable {
    public enum MatchKind: String, Codable, CaseIterable, Sendable {
        case domain
        case app
        case keyword

        public var label: String {
            switch self {
            case .domain: return "Website"
            case .app: return "App"
            case .keyword: return "Title / keyword"
            }
        }
    }

    public enum Action: Codable, Equatable, Sendable {
        case focus(category: String?)
        case distraction(label: String?)
        case ignore

        public var shortLabel: String {
            switch self {
            case .focus(let cat):
                if let cat, !cat.isEmpty { return "Always \(cat)" }
                return "Always Focus"
            case .distraction(let label):
                if let label, !label.isEmpty { return "Distraction (\(label))" }
                return "Always Distraction"
            case .ignore:
                return "Ignore"
            }
        }

        public var isFocus: Bool {
            if case .focus = self { return true }
            return false
        }

        public var isDistraction: Bool {
            if case .distraction = self { return true }
            return false
        }
    }

    public enum Source: String, Codable, Equatable, Sendable {
        case user
        case remote
    }

    public var id: String
    public var matchKind: MatchKind
    public var pattern: String
    public var action: Action
    public var source: Source
    public var note: String?
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        matchKind: MatchKind,
        pattern: String,
        action: Action,
        source: Source = .user,
        note: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.matchKind = matchKind
        self.pattern = Self.normalizePattern(pattern, kind: matchKind)
        self.action = action
        self.source = source
        self.note = note
        self.createdAt = createdAt
    }

    public static func normalizePattern(_ raw: String, kind: MatchKind) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch kind {
        case .domain:
            if let host = URL(string: trimmed.contains("://") ? trimmed : "https://\(trimmed)")?.host?.lowercased(), !host.isEmpty {
                return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
            }
            return trimmed.hasPrefix("www.") ? String(trimmed.dropFirst(4)) : trimmed
        case .app, .keyword:
            return trimmed
        }
    }

    public func matches(app: String, bundle: String, title: String, url: String?) -> Bool {
        let p = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !p.isEmpty else { return false }
        switch matchKind {
        case .domain:
            guard let host = TrackingRuleSet.normalizedHost(from: url) else {
                // Fall back to matching domain text in title when browser extension isn't installed.
                return title.lowercased().contains(p)
            }
            return host == p || host.hasSuffix("." + p)
        case .app:
            let b = bundle.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let a = app.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            return b == p || a == p
        case .keyword:
            let hay = (title + " " + (url ?? "")).lowercased()
            return hay.contains(p)
        }
    }
}

/// Tunable thresholds for live drift accountability nudges, remotely overridable via OTA config.
public struct DriftConfig: Codable, Equatable, Sendable {
    public var nudgeAfterSeconds: TimeInterval
    public var emailGraceSeconds: TimeInterval
    public var nudgeCooldownSeconds: TimeInterval
    public var worthProtectingSeconds: TimeInterval

    public init(
        nudgeAfterSeconds: TimeInterval = 10,
        emailGraceSeconds: TimeInterval = 60,
        nudgeCooldownSeconds: TimeInterval = 300,
        worthProtectingSeconds: TimeInterval = 180
    ) {
        self.nudgeAfterSeconds = max(5, min(120, nudgeAfterSeconds))
        self.emailGraceSeconds = max(10, min(300, emailGraceSeconds))
        self.nudgeCooldownSeconds = max(60, min(1800, nudgeCooldownSeconds))
        self.worthProtectingSeconds = max(60, min(900, worthProtectingSeconds))
    }

    public static let `default` = DriftConfig()
}

/// Over-the-air hot-fix configuration served by the Focus backend (`/v1/config`).
public struct RemoteConfigPayload: Codable, Equatable, Sendable {
    public var version: Int
    public var rules: [TrackingRule]
    public var driftConfig: DriftConfig
    public var minRecommendedVersion: String?
    public var updatedAt: Date?

    public init(
        version: Int = 1,
        rules: [TrackingRule] = [],
        driftConfig: DriftConfig = .default,
        minRecommendedVersion: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.version = version
        self.rules = rules
        self.driftConfig = driftConfig
        self.minRecommendedVersion = minRecommendedVersion
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case version, rules, driftConfig, minRecommendedVersion, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        rules = (try c.decodeIfPresent([TrackingRule].self, forKey: .rules) ?? []).map { r in
            var copy = r
            copy.source = .remote
            return copy
        }
        driftConfig = try c.decodeIfPresent(DriftConfig.self, forKey: .driftConfig) ?? .default
        minRecommendedVersion = try c.decodeIfPresent(String.self, forKey: .minRecommendedVersion)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}

public struct TrackingRuleMatch: Equatable, Sendable {
    public var rule: TrackingRule
    public var resolvedCategory: String?
    public var sourceTag: String

    public init(rule: TrackingRule, resolvedCategory: String?, sourceTag: String) {
        self.rule = rule
        self.resolvedCategory = resolvedCategory
        self.sourceTag = sourceTag
    }
}

/// A plain-English teaching note typed by the user ("when I'm watching quantum mechanics videos on YouTube
/// that's Research", "stuff like this means Coding"). Persisted and injected directly into both on-device
/// and Cloud AI classifiers alongside any compiled deterministic `TrackingRule`s.
public struct UserTeaching: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var rawText: String
    public var promptInstruction: String
    public var generatedRuleIDs: [String]
    public var targetCategory: String?
    public var contextSummary: String?
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        rawText: String,
        promptInstruction: String,
        generatedRuleIDs: [String] = [],
        targetCategory: String? = nil,
        contextSummary: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.rawText = rawText
        self.promptInstruction = promptInstruction
        self.generatedRuleIDs = generatedRuleIDs
        self.targetCategory = targetCategory
        self.contextSummary = contextSummary
        self.createdAt = createdAt
    }
}

public struct TrackingRuleSet: Equatable, Sendable {
    public var userRules: [TrackingRule]
    public var remoteRules: [TrackingRule]
    public var teachings: [UserTeaching]
    public var driftConfig: DriftConfig

    public init(
        userRules: [TrackingRule] = [],
        remoteRules: [TrackingRule] = [],
        teachings: [UserTeaching] = [],
        driftConfig: DriftConfig = .default
    ) {
        self.userRules = userRules
        self.remoteRules = remoteRules
        self.teachings = teachings
        self.driftConfig = driftConfig
    }

    public var allRules: [TrackingRule] { userRules + remoteRules }

    /// Concise, bounded bullet list of the user's plain-English teaching instructions for classifier prompts.
    public func promptGuidance(maxItems: Int = 15, maxChars: Int = 1200) -> String {
        guard !teachings.isEmpty else { return "" }
        var lines: [String] = []
        var total = 0
        for t in teachings.prefix(maxItems) {
            let clean = t.promptInstruction.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let line = "- \(clean)"
            if total + line.count + 1 > maxChars, !lines.isEmpty { break }
            lines.append(line)
            total += line.count + 1
        }
        return lines.joined(separator: "\n")
    }

    /// Evaluates rules in strict priority order:
    /// 1. User domain/keyword  2. User app  3. Remote domain/keyword  4. Remote app.
    public func match(
        app: String,
        bundle: String,
        title: String,
        url: String?,
        defaultFocusCategory: String = WorkspaceTaxonomy.active.focusTagNames.first ?? "Focus"
    ) -> TrackingRuleMatch? {
        let tiers: [[TrackingRule]] = [
            userRules.filter { $0.matchKind != .app },
            userRules.filter { $0.matchKind == .app },
            remoteRules.filter { $0.matchKind != .app },
            remoteRules.filter { $0.matchKind == .app },
        ]
        for tier in tiers {
            if let rule = tier.first(where: { $0.matches(app: app, bundle: bundle, title: title, url: url) }) {
                let category: String?
                switch rule.action {
                case .focus(let cat):
                    let allowed = WorkspaceTaxonomy.active.focusTagNames
                    if let cat, !cat.isEmpty, allowed.contains(cat) {
                        category = cat
                    } else {
                        category = defaultFocusCategory
                    }
                case .distraction:
                    category = "Leisure"
                case .ignore:
                    category = nil
                }
                let tag = rule.source == .user ? "user-rule" : "remote-rule"
                return TrackingRuleMatch(rule: rule, resolvedCategory: category, sourceTag: tag)
            }
        }
        return nil
    }

    public static func normalizedHost(from rawURL: String?) -> String? {
        guard let rawURL, !rawURL.isEmpty, let host = URL(string: rawURL)?.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private static let broadBrowserApps: Set<String> = [
        "google chrome", "safari", "arc", "firefox", "brave browser", "microsoft edge", "zen", "opera", "orion",
    ]
    private static let broadBrowserBundles: Set<String> = [
        "com.google.chrome", "com.apple.safari", "company.thebrowser.browser", "org.mozilla.firefox",
        "com.brave.browser", "com.microsoft.edgemac",
    ]
    private static let broadSharedHosts: Set<String> = [
        "youtube.com", "m.youtube.com", "youtu.be", "google.com", "reddit.com", "x.com", "twitter.com",
        "instagram.com", "tiktok.com", "facebook.com", "mail.google.com", "outlook.live.com",
    ]

    /// Generates a safe, scoped personal rule when a user clicks "This is Focus" on a drift card or culprit row.
    /// Avoids turning a whole browser or shared platform (like all of YouTube or Chrome) into blanket always-focus.
    public static func suggestRule(
        app: String,
        bundle: String,
        title: String,
        url: String?,
        action: TrackingRule.Action
    ) -> TrackingRule? {
        let isBrowser = broadBrowserApps.contains(app.lowercased()) || broadBrowserBundles.contains(bundle.lowercased())
        if let host = normalizedHost(from: url), !host.isEmpty {
            if !broadSharedHosts.contains(host) || action.isDistraction {
                return TrackingRule(matchKind: .domain, pattern: host, action: action, source: .user)
            }
            // Shared host (e.g., an educational YouTube video or specific subreddit marked as Focus): scope to title keyword.
            let cleaned = cleanTitleForKeyword(title)
            if cleaned.count >= 4 {
                return TrackingRule(matchKind: .keyword, pattern: cleaned, action: action, source: .user)
            }
            return nil
        }
        if isBrowser {
            let cleaned = cleanTitleForKeyword(title)
            guard cleaned.count >= 4 else { return nil }
            return TrackingRule(matchKind: .keyword, pattern: cleaned, action: action, source: .user)
        }
        let target = !bundle.isEmpty ? bundle : app
        guard !target.isEmpty else { return nil }
        return TrackingRule(matchKind: .app, pattern: target, action: action, source: .user, note: app.isEmpty ? nil : app)
    }

    private static func cleanTitleForKeyword(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for suffix in [" - YouTube", " — YouTube", " - Google Chrome", " — Safari", " - Reddit", " / X"] {
            if s.lowercased().hasSuffix(suffix.lowercased()) {
                s = String(s.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // Strip leading unread notification counts like "(12) ".
        s = s.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
        if s.count > 48 {
            s = String(s.prefix(48)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return s
    }
}

/// Thread-safe active rules registry mirrored across FocusCore classifiers and the Mac app.
public enum TrackingRulesRegistry {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _current = TrackingRuleSet()

    public static var current: TrackingRuleSet {
        lock.lock()
        defer { lock.unlock() }
        return _current
    }

    public static func apply(_ ruleSet: TrackingRuleSet) {
        lock.lock()
        _current = ruleSet
        lock.unlock()
    }

    public static func reset() {
        apply(TrackingRuleSet())
    }

    public static func match(app: String, bundle: String, title: String, url: String?) -> TrackingRuleMatch? {
        current.match(app: app, bundle: bundle, title: title, url: url)
    }
}
