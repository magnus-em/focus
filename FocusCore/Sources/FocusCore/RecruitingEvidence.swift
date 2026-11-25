import Foundation

/// A job application you sent, from what the screen showed: a confirmation
/// page on a hiring site ("Thank you for applying", "Application submitted")
/// or the confirmation email. Counted toward the recruiting goal without
/// asking; one per company per week.
public enum RecruitingEvidence {
    public struct Application: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var at: Date
        public var company: String?
        public var site: String
        public var source: String
        public var title: String

        public init(at: Date, company: String?, site: String, source: String, title: String) {
            self.at = at; self.company = company; self.site = site; self.source = source; self.title = title
            self.id = AIChats.hash("\(company?.lowercased() ?? site)|\(Int(at.timeIntervalSince1970 / (7 * 86400)))")
        }
    }

    static let confirmation = #"(?i)\b(thank(s| you) for (applying|your application|your interest in joining)|your application (has been|was) (submitted|received|sent)|application (submitted|received|complete)|we('ve| have) received your application|you('ve| have) (successfully )?applied|your application was sent)\b"#
    static let hiringHosts = ["greenhouse.io", "lever.co", "myworkdayjobs.com", "ashbyhq.com", "smartrecruiters.com",
                              "icims.com", "jobvite.com", "workable.com", "joinhandshake.com", "wellfound.com",
                              "linkedin.com/jobs", "careers.", "jobs.", "/careers", "/jobs"]

    public static func application(title: String, url: String?, text: String, app: String, at: Date) -> Application? {
        let body = String(text.prefix(6000))
        guard (title + "\n" + body).range(of: confirmation, options: .regularExpression) != nil else { return nil }
        let lowerURL = url?.lowercased() ?? ""
        let lowerTitle = title.lowercased()
        let isMail = lowerTitle.contains("gmail") || lowerTitle.contains("inbox") || app == "Mail" || lowerURL.contains("mail.google.com")
        let onHiringSite = hiringHosts.contains { lowerURL.contains($0) }
            || lowerTitle.range(of: #"\b(careers?|jobs?|application|apply|intern(ship)?|new grad)\b"#, options: .regularExpression) != nil
        guard isMail || onHiringSite else { return nil }
        if isMail, lowerTitle.range(of: #"^(inbox|gmail)\b"#, options: .regularExpression) != nil { return nil }
        let site = URL(string: url ?? "")?.host ?? (isMail ? "email" : app)
        return Application(at: at, company: company(title: title, url: url, text: body), site: site,
                           source: isMail ? "email" : "page", title: String(title.prefix(120)))
    }

    static func company(title: String, url: String?, text: String) -> String? {
        let pattern = #"(?:applying|application|interest in joining|applied) (?:to|at|for|with) ([A-Z][A-Za-z0-9&.'\- ]{1,40}?)(?:[!.,\n|–—-]| for | as |$)"#
        for s in [title, text] {
            if let r = s.range(of: pattern, options: .regularExpression) {
                let m = String(s[r])
                if let inner = m.range(of: #"(?:to|at|for|with) "#, options: .regularExpression) {
                    var name = String(m[inner.upperBound...])
                    name = name.trimmingCharacters(in: CharacterSet(charactersIn: "!.,|–—- \n"))
                    for cut in [" for ", " as "] { if let c = name.range(of: cut) { name = String(name[..<c.lowerBound]) } }
                    let words = Set(["the", "our", "this", "a", "your"])
                    if !name.isEmpty, !words.contains(name.lowercased()) { return name }
                }
            }
        }
        if let u = url.flatMap(URL.init(string:)), let host = u.host?.lowercased() {
            let parts = u.path.split(separator: "/").map(String.init)
            if host.contains("greenhouse.io") || host.contains("lever.co") || host.contains("ashbyhq.com"),
               let first = parts.first(where: { $0 != "embed" && $0 != "job_app" }) {
                return first.replacingOccurrences(of: "-", with: " ").capitalized
            }
            if host.contains("myworkdayjobs.com"), let sub = host.split(separator: ".").first { return String(sub).capitalized }
        }
        for sep in [" | ", " - ", " – ", " — "] {
            let parts = title.components(separatedBy: sep).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count > 1, let last = parts.last, last.count <= 40, last.range(of: confirmation, options: .regularExpression) == nil,
               !["Google Chrome", "Gmail", "Careers", "Jobs"].contains(last) { return last }
        }
        return nil
    }

    /// One per company (or site) per calendar week, the earliest kept.
    public static func deduplicated(_ apps: [Application]) -> [Application] {
        var seen = Set<String>()
        return apps.sorted { $0.at < $1.at }.filter { seen.insert($0.id).inserted }
    }

    // MARK: - Passive Interview / OA Invite Detection

    public struct Invite: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var at: Date
        public var company: String
        public var stage: RecruitingPipeline.Stage
        public var track: ProblemDomain
        public var summary: String
        public var title: String
        public var source: String

        public init(at: Date, company: String, stage: RecruitingPipeline.Stage,
                    track: ProblemDomain, summary: String, title: String, source: String) {
            self.at = at; self.company = company; self.stage = stage
            self.track = track; self.summary = summary; self.title = title; self.source = source
            let bucket = Int(at.timeIntervalSince1970 / (14 * 86400))
            self.id = "inv:" + AIChats.hash("\(RecruitingPipeline.companyKey(company))|\(stage.rawValue)|\(bucket)")
        }
    }

    static let schedulingHosts = ["modernloop.com", "goodtime.io", "calendly.com", "codesignal.com",
                                  "hackerrank.com", "ashbyhq.com", "greenhouse.io", "lever.co"]

    /// Detects an interview or online-assessment invitation from mail threads or scheduling pages
    /// already captured in Focus's screen OCR stream (no new permissions).
    public static func interviewInvite(title: String, url: String?, text: String, app: String, at: Date) -> Invite? {
        let lowerTitle = title.lowercased()
        let lowerURL = url?.lowercased() ?? ""
        let isMail = ScreenClassificationPolicy.isMailThread(app: app, title: title)
            || lowerURL.contains("mail.google.com") || lowerURL.contains("outlook.office")
        let onSchedulingHost = schedulingHosts.contains { lowerURL.contains($0) }
        guard isMail || onSchedulingHost else { return nil }
        if isMail, lowerTitle.range(of: #"^(inbox|gmail|sent|drafts|all mail)\b"#, options: .regularExpression) != nil {
            return nil
        }

        let body = String(text.prefix(4000))
        let hasInviteSignal = ScreenClassificationPolicy.showsInterviewInvite(title: title, text: body)
            || (onSchedulingHost && ScreenClassificationPolicy.showsInterviewScheduling(title: title, text: body))
        guard hasInviteSignal else { return nil }

        guard let comp = inviteCompany(title: title, url: url, text: body), !comp.isEmpty else { return nil }
        let combined = (title + "\n" + body).lowercased()
        let stage: RecruitingPipeline.Stage
        if combined.range(of: #"\b(final round|onsite|superday|panel interview|virtual onsite)\b"#, options: .regularExpression) != nil
            || (combined.contains("coding interview") && combined.contains("behavioral interview")) {
            stage = .onsite
        } else if combined.range(of: #"\b(online assessment|codesignal|hackerrank|coding challenge|take[- ]home|\boa\b)\b"#, options: .regularExpression) != nil {
            stage = .oa
        } else {
            stage = .phone
        }

        let summary = inviteSummary(title: title, body: body, stage: stage)
        let track = RecruitingPipeline.inferTrack(company: comp, role: title + " " + summary)
        return Invite(at: at, company: comp, stage: stage, track: track,
                      summary: summary, title: String(title.prefix(120)),
                      source: isMail ? "email" : "page")
    }

    static func inviteCompany(title: String, url: String?, text: String) -> String? {
        let patterns = [
            #"(?i)\bthe ([A-Z][A-Za-z0-9&.'\- ]{1,32}?) team would like to (?:zoom|meet|chat|interview|connect)\b"#,
            #"(?i)\b([A-Z][A-Za-z0-9&.'\- ]{1,32}?) (?:recruiting|talent|hiring) team\b"#,
            #"(?i)\b(?:interview|zoom|call|assessment|oa|final round|onsite|superday|next steps) (?:with|at|for) ([A-Z][A-Za-z0-9&.'\- ]{1,32}?)(?:[!.,\n|–—-]| for | as |$)"#,
            #"(?i)\b([A-Z][A-Za-z0-9&.'\- ]{1,32}?) (?:interview invitation|final round|onsite interview|technical screen|online assessment|coding assessment)\b"#,
        ]
        let stop = Set(["the", "our", "your", "this", "a", "an", "zoom", "google", "yale", "yale university", "gmail", "mail", "interview", "team", "recruiting", "hiring", "swe", "intern", "internship", "software", "quant", "next"])
        for haystack in [title, text] {
            for pat in patterns {
                if let re = try? NSRegularExpression(pattern: pat),
                   let m = re.firstMatch(in: haystack, range: NSRange(haystack.startIndex..., in: haystack)),
                   m.numberOfRanges >= 2,
                   let r = Range(m.range(at: 1), in: haystack) {
                    let candidate = String(haystack[r])
                        .trimmingCharacters(in: CharacterSet(charactersIn: "!.,|–—- \n\t:"))
                    if !candidate.isEmpty, candidate.count <= 36, !stop.contains(candidate.lowercased()) {
                        return candidate
                    }
                }
            }
        }
        // Fallback: non-generic sender email domain in body (e.g. recruiting@anduril.com)
        if let re = try? NSRegularExpression(pattern: #"[A-Za-z0-9._%+-]+@([A-Za-z0-9-]+)\.(?:com|io|ai|co)\b"#),
           let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           m.numberOfRanges >= 2, let r = Range(m.range(at: 1), in: text) {
            let domain = String(text[r]).lowercased()
            let genericDomains = Set(["gmail", "yahoo", "outlook", "icloud", "yale", "modernloop", "goodtime", "calendly", "greenhouse", "lever", "ashbyhq", "codesignal", "hackerrank", "zoom", "google", "microsoft"])
            if !genericDomains.contains(domain), domain.count >= 2 {
                return domain.capitalized
            }
        }
        return nil
    }

    private static func inviteSummary(title: String, body: String, stage: RecruitingPipeline.Stage) -> String {
        let lower = body.lowercased()
        var formatBits: [String] = []
        if let re = try? NSRegularExpression(pattern: #"(\d{2,3})[- ]min(?:ute)?s? (coding|technical|behavioral|system design|quant|ml|hiring manager|case) interview"#) {
            let matches = re.matches(in: lower, range: NSRange(lower.startIndex..., in: lower))
            for m in matches.prefix(3) {
                if let r1 = Range(m.range(at: 1), in: lower), let r2 = Range(m.range(at: 2), in: lower) {
                    formatBits.append("\(lower[r1])m \(lower[r2])")
                }
            }
        }
        if !formatBits.isEmpty {
            return "\(stage.rawValue): " + formatBits.joined(separator: " + ")
        }
        let subject = title
            .replacingOccurrences(of: #"\s*[-–—]\s*(?:[^\s@]+@[^\s@]+\s*[-–—]\s*)?(?:Gmail|Yale University.*|Outlook|Mail)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return subject.isEmpty ? stage.rawValue : String(subject.prefix(90))
    }

    public static func deduplicatedInvites(_ invites: [Invite]) -> [Invite] {
        var seen = Set<String>()
        return invites.sorted { $0.at > $1.at }.filter { seen.insert($0.id).inserted }
    }
}
