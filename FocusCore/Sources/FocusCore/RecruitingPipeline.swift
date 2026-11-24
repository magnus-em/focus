import Foundation

/// Event-sourced Recruiting Pipeline over passive screen detections (`RecruitingEvidence`),
/// calendar OA/interview events, and explicit user edits/targets. User edits and deletions
/// win over passive re-detections via stable IDs and tombstones.
public enum RecruitingPipeline {
    public enum Stage: String, Codable, CaseIterable, Identifiable, Sendable {
        case target = "Target"
        case applied = "Applied"
        case oa = "OA"
        case phone = "Phone Screen"
        case onsite = "Final / Onsite"
        case offer = "Offer"
        case rejected = "Rejected"
        case withdrawn = "Withdrawn"

        public var id: String { rawValue }

        public var isActive: Bool {
            switch self {
            case .target, .applied, .oa, .phone, .onsite, .offer: return true
            case .rejected, .withdrawn: return false
            }
        }

        public var isInterviewStage: Bool {
            self == .oa || self == .phone || self == .onsite
        }

        public var order: Int {
            switch self {
            case .target: 0
            case .applied: 1
            case .oa: 2
            case .phone: 3
            case .onsite: 4
            case .offer: 5
            case .rejected: 6
            case .withdrawn: 7
            }
        }
    }

    public enum Source: String, Codable, Sendable {
        case manual, detected, calendar
    }

    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var company: String
        public var role: String
        public var track: ProblemDomain
        public var stage: Stage
        public var url: String
        public var appliedAt: Date?
        public var nextDate: Date?
        public var nextAction: String
        public var notes: String
        public var referral: String
        public var source: Source
        public var updatedAt: Date
        /// Set when the user explicitly chose the stage/fields so passive detections don't revert them.
        public var userEdited: Bool

        public init(id: String = UUID().uuidString, company: String, role: String = "Software / Quant Intern",
                    track: ProblemDomain = .swe, stage: Stage = .target, url: String = "",
                    appliedAt: Date? = nil, nextDate: Date? = nil, nextAction: String = "",
                    notes: String = "", referral: String = "", source: Source = .manual,
                    updatedAt: Date = Date(), userEdited: Bool = false) {
            self.id = id; self.company = company; self.role = role; self.track = track
            self.stage = stage; self.url = url; self.appliedAt = appliedAt; self.nextDate = nextDate
            self.nextAction = nextAction; self.notes = notes; self.referral = referral
            self.source = source; self.updatedAt = updatedAt; self.userEdited = userEdited
        }

        public var companyKey: String {
            RecruitingPipeline.companyKey(company)
        }
    }

    public struct CalendarEvent: Equatable, Sendable {
        public var title: String
        public var start: Date
        public var end: Date

        public init(title: String, start: Date, end: Date) {
            self.title = title; self.start = start; self.end = end
        }
    }

    public struct Document: Codable, Equatable, Sendable {
        public var entries: [Entry]
        public var tombstones: Set<String>
        public var updatedAt: Date

        public init(entries: [Entry] = [], tombstones: Set<String> = [], updatedAt: Date = Date()) {
            self.entries = entries; self.tombstones = tombstones; self.updatedAt = updatedAt
        }
    }

    public struct FunnelStats: Equatable, Sendable {
        public var targets: Int
        public var applied: Int
        public var interviewing: Int
        public var offers: Int
        public var appliedThisWeek: Int
        public var staleCount: Int
        public var upcomingInterviews: [Entry]
        public var staleEntries: [Entry]
    }

    public static func companyKey(_ name: String) -> String {
        name.lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]"#, with: "", options: .regularExpression)
    }

    public static func inferTrack(company: String, role: String) -> ProblemDomain {
        let s = (company + " " + role).lowercased()
        let quantHints = ["quant", "trader", "trading", "jane street", "citadel", "two sigma", "hudson river",
                          "hrt", "optiver", "imc", "de shaw", "d.e. shaw", "jump trading", "sig", "susquehanna",
                          "five rings", "tower research", "akuna", "radix", "drw", "point72", "millennium",
                          "virtu", "headlands", "xtx", "old mission"]
        if quantHints.contains(where: s.contains) { return .quant }
        let mlHints = ["machine learning", "ml ", "deep learning", "research scientist", "ai research",
                       "anthropic", "openai", "deepmind", "xai", "cohere", "mistral", "perplexity",
                       "scale ai", "thinking machines", "ssi"]
        if mlHints.contains(where: s.contains) { return .ml }
        return .swe
    }

    /// Detects interview / OA events from calendar titles (ignoring university classes/exams).
    public static func parseCalendarInterview(_ event: CalendarEvent) -> (company: String, stage: Stage, track: ProblemDomain)? {
        guard CoachCourse.enrolledCourse(forCalendarTitle: event.title) == nil else { return nil }
        let t = event.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = t.lowercased()
        let isOA = lower.range(of: #"\b(oa|online assessment|codesignal|hackerrank|coding challenge|take[- ]home)\b"#, options: .regularExpression) != nil
        let isOnsite = lower.range(of: #"\b(onsite|superday|final round|panel interview)\b"#, options: .regularExpression) != nil
        let isPhone = lower.range(of: #"\b(phone screen|technical screen|interview|recruiter call|recruiter chat|hiring manager)\b"#, options: .regularExpression) != nil
        guard isOA || isOnsite || isPhone else { return nil }
        // Exclude generic prep / reminder blocks
        if lower.hasPrefix("prep ") || lower.hasPrefix("practice ") || lower.contains("mock interview") { return nil }

        let stage: Stage = isOnsite ? .onsite : (isOA ? .oa : .phone)
        let cleaned = t
            .replacingOccurrences(of: #"(?i)\b(technical|phone|final round|onsite|superday|panel|coding|recruiter|hiring manager|swe|quant|ml|intern(ship)?)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b(interview|screen|call|chat|oa|online assessment|assessment|codesignal|hackerrank|challenge)\b"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[-–—:|/()]"#, with: " ", options: .regularExpression)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty && !["with", "for", "at", "x", "1", "2", "round"].contains($0.lowercased()) }
            .prefix(3)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return (cleaned, stage, inferTrack(company: cleaned, role: t))
    }

    /// Merges passive application confirmations and upcoming calendar interviews into `doc`.
    public static func reconcile(doc: Document, applications: [RecruitingEvidence.Application],
                                 calendarEvents: [CalendarEvent], now: Date = Date()) -> Document {
        var out = doc
        var byKey: [String: Int] = [:]
        for (i, e) in out.entries.enumerated() where !e.companyKey.isEmpty {
            if byKey[e.companyKey] == nil { byKey[e.companyKey] = i }
        }

        // 1. Ingest confirmed applications
        for app in applications {
            guard !out.tombstones.contains(app.id) else { continue }
            let name = (app.company?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? app.site
            let key = companyKey(name)
            guard !key.isEmpty else { continue }
            if let idx = byKey[key] {
                if out.entries[idx].stage == .target {
                    out.entries[idx].stage = .applied
                    out.entries[idx].appliedAt = out.entries[idx].appliedAt ?? app.at
                    out.entries[idx].updatedAt = max(out.entries[idx].updatedAt, app.at)
                } else if out.entries[idx].appliedAt == nil {
                    out.entries[idx].appliedAt = app.at
                }
            } else {
                let entry = Entry(
                    id: app.id,
                    company: name,
                    role: "Internship",
                    track: inferTrack(company: name, role: app.title),
                    stage: .applied,
                    url: app.site.contains(".") ? "https://\(app.site)" : "",
                    appliedAt: app.at,
                    notes: app.title,
                    source: .detected,
                    updatedAt: app.at,
                    userEdited: false
                )
                byKey[key] = out.entries.count
                out.entries.append(entry)
            }
        }

        // 2. Ingest calendar interviews / OAs
        for ev in calendarEvents where ev.start >= now.addingTimeInterval(-14 * 86400) {
            guard let parsed = parseCalendarInterview(ev) else { continue }
            let key = companyKey(parsed.company)
            let calID = "cal:\(key):\(Int(ev.start.timeIntervalSince1970 / 86400))"
            guard !out.tombstones.contains(calID) else { continue }
            if let idx = byKey[key] {
                if !out.entries[idx].userEdited && parsed.stage.order > out.entries[idx].stage.order && out.entries[idx].stage.isActive {
                    out.entries[idx].stage = parsed.stage
                }
                if ev.start >= now && (out.entries[idx].nextDate == nil || ev.start < out.entries[idx].nextDate!) {
                    out.entries[idx].nextDate = ev.start
                    if out.entries[idx].nextAction.isEmpty { out.entries[idx].nextAction = ev.title }
                }
            } else {
                let entry = Entry(
                    id: calID,
                    company: parsed.company,
                    role: ev.title,
                    track: parsed.track,
                    stage: parsed.stage,
                    appliedAt: nil,
                    nextDate: ev.start >= now ? ev.start : nil,
                    nextAction: ev.title,
                    source: .calendar,
                    updatedAt: now,
                    userEdited: false
                )
                byKey[key] = out.entries.count
                out.entries.append(entry)
            }
        }

        return out
    }

    public static func stats(for entries: [Entry], now: Date = Date(), staleDays: Int = 14) -> FunnelStats {
        let cal = Calendar.current
        let weekAgo = cal.date(byAdding: .day, value: -7, to: now) ?? now
        let staleCutoff = now.addingTimeInterval(-Double(staleDays) * 86400)

        let targets = entries.filter { $0.stage == .target }.count
        let applied = entries.filter { $0.stage == .applied }.count
        let interviewing = entries.filter { $0.stage.isInterviewStage }.count
        let offers = entries.filter { $0.stage == .offer }.count
        let appliedThisWeek = entries.filter { ($0.appliedAt ?? .distantPast) >= weekAgo && $0.stage != .target }.count

        let upcoming = entries
            .filter { $0.stage.isActive && ($0.nextDate ?? .distantPast) >= now.addingTimeInterval(-3600) }
            .sorted { ($0.nextDate ?? .distantFuture) < ($1.nextDate ?? .distantFuture) }

        let stale = entries
            .filter { $0.stage == .applied && ($0.appliedAt ?? $0.updatedAt) < staleCutoff }
            .sorted { ($0.appliedAt ?? $0.updatedAt) < ($1.appliedAt ?? $1.updatedAt) }

        return FunnelStats(targets: targets, applied: applied, interviewing: interviewing, offers: offers,
                           appliedThisWeek: appliedThisWeek, staleCount: stale.count,
                           upcomingInterviews: upcoming, staleEntries: stale)
    }

    /// Nearest upcoming interview/OA to feed into `PrepConfig.upcomingInterview`.
    public static func nearestUpcomingInterview(in entries: [Entry], now: Date = Date()) -> UpcomingInterview? {
        guard let next = entries
            .filter({ $0.stage.isInterviewStage && ($0.nextDate ?? .distantPast) >= now })
            .sorted(by: { ($0.nextDate ?? .distantFuture) < ($1.nextDate ?? .distantFuture) })
            .first,
              let date = next.nextDate else { return nil }
        return UpcomingInterview(title: "\(next.company) \(next.stage.rawValue)", date: date, track: next.track)
    }
}
