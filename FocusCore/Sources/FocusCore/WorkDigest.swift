import Foundation

/// Automatically pieces together what the user actually worked on during Focus time
/// (apps, papers, repos, notebooks, browser topics) without requiring upfront categories.
public enum WorkDigest {
    public struct SpanInput: Equatable, Sendable {
        public var start: Date
        public var end: Date
        public var app: String
        public var bundle: String
        public var title: String
        public var url: String?
        public var summary: String
        public var category: String?

        public init(
            start: Date,
            end: Date,
            app: String,
            bundle: String,
            title: String,
            url: String? = nil,
            summary: String = "",
            category: String? = nil
        ) {
            self.start = start
            self.end = end
            self.app = app
            self.bundle = bundle
            self.title = title
            self.url = url
            self.summary = summary
            self.category = category
        }
    }

    public struct Item: Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String
        public var subtitle: String
        public var app: String
        public var bundle: String
        public var domain: String?
        public var sampleTitle: String
        public var sampleURL: String?
        public var category: String
        public var minutes: Double
        public var firstSeen: Date
        public var lastSeen: Date

        public init(
            id: String,
            title: String,
            subtitle: String,
            app: String,
            bundle: String,
            domain: String?,
            sampleTitle: String,
            sampleURL: String?,
            category: String,
            minutes: Double,
            firstSeen: Date,
            lastSeen: Date
        ) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.app = app
            self.bundle = bundle
            self.domain = domain
            self.sampleTitle = sampleTitle
            self.sampleURL = sampleURL
            self.category = category
            self.minutes = minutes
            self.firstSeen = firstSeen
            self.lastSeen = lastSeen
        }
    }

    private static let genericTitles: Set<String> = [
        "", "untitled", "new tab", "start page", "google", "search", "home", "focus",
        "google chrome", "safari", "arc", "firefox", "finder", "terminal", "iterm2", "preview",
    ]

    public static func build(
        from spans: [SpanInput],
        focusCategories: Set<String>,
        minMinutes: Double = 2,
        limit: Int = 8
    ) -> [Item] {
        struct Acc {
            var title: String
            var app: String
            var bundle: String
            var domain: String?
            var sampleTitle: String
            var sampleURL: String?
            var categoryCounts: [String: Double] = [:]
            var minutes: Double = 0
            var firstSeen: Date
            var lastSeen: Date
        }

        var buckets: [String: Acc] = [:]
        for span in spans {
            guard let cat = span.category, focusCategories.contains(cat) else { continue }
            let mins = span.end.timeIntervalSince(span.start) / 60
            guard mins > 0 else { continue }
            let domain = TrackingRuleSet.normalizedHost(from: span.url)
            let displayTitle = cleanDisplayTitle(app: span.app, title: span.title, summary: span.summary, domain: domain)
            let key = displayTitle.lowercased()
            if var acc = buckets[key] {
                acc.minutes += mins
                acc.firstSeen = min(acc.firstSeen, span.start)
                acc.lastSeen = max(acc.lastSeen, span.end)
                acc.categoryCounts[cat, default: 0] += mins
                if acc.sampleURL == nil, let url = span.url { acc.sampleURL = url }
                if acc.domain == nil, let domain { acc.domain = domain }
                buckets[key] = acc
            } else {
                var acc = Acc(
                    title: displayTitle,
                    app: span.app,
                    bundle: span.bundle,
                    domain: domain,
                    sampleTitle: span.title,
                    sampleURL: span.url,
                    minutes: mins,
                    firstSeen: span.start,
                    lastSeen: span.end
                )
                acc.categoryCounts[cat] = mins
                buckets[key] = acc
            }
        }

        return buckets.values
            .filter { $0.minutes >= minMinutes }
            .sorted { $0.minutes > $1.minutes }
            .prefix(limit)
            .map { acc in
                let topCategory = acc.categoryCounts.max(by: { $0.value < $1.value })?.key ?? "Focus"
                let source = acc.domain ?? acc.app
                let subtitle = source.caseInsensitiveCompare(acc.title) == .orderedSame ? topCategory : source
                return Item(
                    id: "\(acc.bundle)|\(acc.title.lowercased())",
                    title: acc.title,
                    subtitle: subtitle,
                    app: acc.app,
                    bundle: acc.bundle,
                    domain: acc.domain,
                    sampleTitle: acc.sampleTitle,
                    sampleURL: acc.sampleURL,
                    category: topCategory,
                    minutes: acc.minutes,
                    firstSeen: acc.firstSeen,
                    lastSeen: acc.lastSeen
                )
            }
    }

    public static func cleanDisplayTitle(app: String, title: String, summary: String, domain: String?) -> String {
        var t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        t = t.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
        for suffix in [
            " - Google Chrome", " — Google Chrome", " - Safari", " — Safari",
            " - Visual Studio Code", " — Visual Studio Code", " - Cursor", " — Cursor",
            " - Overleaf, Online LaTeX Editor", " - Overleaf",
            " - YouTube", " — YouTube",
        ] {
            if t.lowercased().hasSuffix(suffix.lowercased()) {
                t = String(t.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // Collapse "file.py — project-name" to the project or document name when concise.
        if t.contains(" — "), let last = t.components(separatedBy: " — ").last, last.count >= 3, last.count <= 48 {
            if ["cursor", "code", "visual studio code", "xcode", "zed"].contains(app.lowercased()) {
                t = last
            }
        }
        if !genericTitles.contains(t.lowercased()), t.count >= 3 {
            return t.count > 64 ? String(t.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : t
        }
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !genericTitles.contains(s.lowercased()), s.count >= 4, s.lowercased() != "private" {
            let stripped = s.hasPrefix(app + ": ") ? String(s.dropFirst(app.count + 2)) : s
            return stripped.count > 64 ? String(stripped.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines) + "…" : stripped
        }
        if let domain, !domain.isEmpty { return domain }
        return app.isEmpty ? "Focused work" : app
    }
}
