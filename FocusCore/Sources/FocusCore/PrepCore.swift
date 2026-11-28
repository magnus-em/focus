import Foundation

public enum PrepURL {
    public static func leetCodeSlug(url value: String?, privacy: ScreenJournal.Privacy, active: Bool) -> String? {
        guard active, privacy == .regular, let value, let url = URL(string: value),
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              ["leetcode.com", "www.leetcode.com"].contains(url.host?.lowercased() ?? "") else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, parts[0] == "problems", parts[1].count <= 160,
              parts[1].range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil else { return nil }
        return parts[1]
    }

    public static func slug(fromURL urlString: String) -> String? {
        guard let url = URL(string: urlString),
              let host = url.host?.lowercased() else { return nil }
        if host == "leetcode.com" || host.hasSuffix(".leetcode.com") {
            let parts = url.pathComponents
            guard let i = parts.firstIndex(of: "problems"), parts.indices.contains(i + 1) else { return nil }
            let slug = parts[i + 1].lowercased()
            return slug.isEmpty ? nil : slug
        }
        if host == "hackerrank.com" || host.hasSuffix(".hackerrank.com") {
            let parts = url.pathComponents
            guard let i = parts.firstIndex(of: "challenges"), parts.indices.contains(i + 1) else { return nil }
            let slug = parts[i + 1].lowercased()
            return slug.isEmpty ? nil : "hr:\(slug)"
        }
        if host == "codesignal.com" || host.hasSuffix(".codesignal.com") {
            let parts = url.pathComponents.filter { $0 != "/" }
            if let last = parts.last, last.count >= 4 { return "cs:\(last.lowercased())" }
        }
        return nil
    }

    public static func practiceSlug(url value: String?, privacy: ScreenJournal.Privacy, active: Bool) -> String? {
        if let lc = leetCodeSlug(url: value, privacy: privacy, active: active) { return lc }
        guard active, privacy == .regular, let value, let url = URL(string: value),
              url.scheme == "https", url.user == nil, url.password == nil, url.port == nil else { return nil }
        return slug(fromURL: value)
    }

    /// LeetCode slug -> NeetCode problem slug for problems whose NeetCode URL differs from LeetCode's.
    private static let neetCodeSlugOverrides: [String: String] = [
        "number-of-islands": "count-number-of-islands",
        "contains-duplicate": "duplicate-integer",
        "valid-anagram": "is-anagram",
        "group-anagrams": "anagram-groups",
        "top-k-frequent-elements": "top-k-elements-in-list",
        "encode-and-decode-strings": "string-encode-and-decode",
        "product-of-array-except-self": "products-of-array-discluding-self",
        "valid-palindrome": "is-palindrome",
        "two-sum-ii-input-array-is-sorted": "two-integer-sum-ii",
        "3sum": "three-integer-sum",
        "container-with-most-water": "max-water-container",
        "best-time-to-buy-and-sell-stock": "buy-and-sell-crypto",
        "longest-substring-without-repeating-characters": "longest-substring-without-duplicates",
        "minimum-window-substring": "minimum-window-with-characters",
        "valid-parentheses": "validate-parentheses",
        "reverse-linked-list": "reverse-a-linked-list",
        "merge-two-sorted-lists": "merge-two-sorted-linked-lists",
        "reorder-list": "reorder-linked-list",
        "remove-nth-node-from-end-of-list": "remove-node-from-end-of-linked-list",
        "linked-list-cycle": "linked-list-cycle-detection",
        "invert-binary-tree": "invert-a-binary-tree",
        "maximum-depth-of-binary-tree": "depth-of-binary-tree",
        "diameter-of-binary-tree": "binary-tree-diameter",
        "same-tree": "same-binary-tree",
        "subtree-of-another-tree": "subtree-of-a-binary-tree",
        "lowest-common-ancestor-of-a-binary-search-tree": "lowest-common-ancestor-in-binary-search-tree",
        "binary-tree-level-order-traversal": "level-order-traversal-of-binary-tree",
        "validate-binary-search-tree": "valid-binary-search-tree",
        "kth-smallest-element-in-a-bst": "kth-smallest-integer-in-bst",
        "construct-binary-tree-from-preorder-and-inorder-traversal": "binary-tree-from-preorder-and-inorder-traversal",
        "implement-trie-prefix-tree": "implement-prefix-tree",
        "design-add-and-search-words-data-structure": "design-word-search-data-structure",
        "word-search-ii": "search-for-word-ii",
        "find-median-from-data-stream": "find-median-in-a-data-stream",
        "word-search": "search-for-word",
        "rotting-oranges": "rotting-fruit",
        "walls-and-gates": "islands-and-treasure",
        "number-of-connected-components-in-an-undirected-graph": "count-connected-components",
        "graph-valid-tree": "valid-tree",
        "alien-dictionary": "foreign-dictionary",
        "meeting-rooms": "meeting-schedule",
        "meeting-rooms-ii": "meeting-schedule-ii",
        "insert-interval": "insert-new-interval",
    ]

    public static func neetCodeURL(for item: PrepItem) -> String? {
        guard let slug = item.lcSlug, !slug.isEmpty else { return nil }
        if let mapped = neetCodeSlugOverrides[slug] {
            return "https://neetcode.io/problems/\(mapped)"
        }
        // Bit 2 = NeetCode 150, bit 4 = NeetCode 250.
        guard (item.lcListMask & 6) != 0 else { return nil }
        return "https://neetcode.io/problems/\(slug)"
    }

    public static func siteLabel(for urlString: String) -> String {
        guard let host = URL(string: urlString)?.host?.lowercased() else { return "Open link" }
        if host == "leetcode.com" || host.hasSuffix(".leetcode.com") { return "LeetCode" }
        if host == "neetcode.io" || host.hasSuffix(".neetcode.io") { return "NeetCode" }
        if host == "hackerrank.com" || host.hasSuffix(".hackerrank.com") { return "HackerRank" }
        if host == "codesignal.com" || host.hasSuffix(".codesignal.com") { return "CodeSignal" }
        if host == "codeforces.com" || host.hasSuffix(".codeforces.com") { return "Codeforces" }
        return "Open link"
    }
}

public enum PrepFormat: String, Codable, CaseIterable, Identifiable, Sendable {
    case algorithm      = "Algorithm"
    case practical      = "Practical & Systems"
    case csFundamentals = "CS Fundamentals"
    case probability    = "Quant Problem"
    case mathDerivation = "Math Derivation"
    case quantModeling  = "Quant & Stats"
    case mlCoding       = "ML Coding"
    case mlTheory       = "ML Theory & Systems"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .algorithm:      return "Algorithm"
        case .practical:      return "Systems"
        case .csFundamentals: return "CS Fund."
        case .probability:    return "Quant"
        case .mathDerivation: return "Math"
        case .quantModeling:  return "Stats/QR"
        case .mlCoding:       return "ML Code"
        case .mlTheory:       return "ML Theory"
        }
    }

    public var defaultTrack: ProblemDomain {
        switch self {
        case .algorithm, .practical, .csFundamentals:       return .swe
        case .probability, .mathDerivation, .quantModeling: return .quant
        case .mlCoding, .mlTheory:                          return .ml
        }
    }

    public var isFundamental: Bool {
        switch self {
        case .csFundamentals, .mathDerivation, .quantModeling, .mlTheory: return true
        default: return false
        }
    }
}

public enum PrepFailureMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case pattern        = "Spotting approach"
    case implementation = "Bugs / edge cases"
    case speed          = "Too slow"
    case math           = "Math / derivation"
    case concept        = "Concept gap"

    public var id: String { rawValue }
}

public enum PrepRepMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case timed   = "Timed"
    case explore = "Deep dive"

    public var id: String { rawValue }
}

/// "Do it again soon": after sinking a long stretch into one approach, the user asks for the same
/// problem back from a blank file shortly after, instead of waiting for the spaced-repetition rung.
public enum PrepRedoSoon: String, Codable, CaseIterable, Identifiable, Sendable {
    case inAnHour   = "In an hour"
    case laterToday = "Later today"
    case tomorrow   = "Tomorrow"
    case inTwoDays  = "In 2 days"

    public var id: String { rawValue }

    public func date(after logged: Date, calendar: Calendar = .current) -> Date {
        switch self {
        case .inAnHour:   return logged.addingTimeInterval(3600)
        case .laterToday: return logged.addingTimeInterval(3 * 3600)
        case .tomorrow:
            let start = calendar.startOfDay(for: logged)
            return calendar.date(byAdding: .day, value: 1, to: start) ?? logged.addingTimeInterval(86400)
        case .inTwoDays:
            let start = calendar.startOfDay(for: logged)
            return calendar.date(byAdding: .day, value: 2, to: start) ?? logged.addingTimeInterval(2 * 86400)
        }
    }

    public var isSameDay: Bool { self == .inAnHour || self == .laterToday }

    /// Agent/MCP spelling ("in_an_hour", "later_today", "tomorrow", "in_2_days").
    public init?(agentValue: String) {
        switch agentValue.lowercased().replacingOccurrences(of: " ", with: "_") {
        case "in_an_hour", "hour", "1h", "soon": self = .inAnHour
        case "later_today", "today", "tonight", "later": self = .laterToday
        case "tomorrow": self = .tomorrow
        case "in_2_days", "in_two_days", "2d": self = .inTwoDays
        default: return nil
        }
    }
}

public enum PrepTargets {
    public static func minutes(track: ProblemDomain, format: PrepFormat, difficulty: ProblemDifficulty) -> Int {
        switch format {
        case .algorithm:
            switch difficulty {
            case .easy:   return 15
            case .medium: return 25
            case .hard:   return 40
            }
        case .practical:
            switch difficulty {
            case .easy:   return 20
            case .medium: return 30
            case .hard:   return 45
            }
        case .csFundamentals:
            switch difficulty {
            case .easy:   return 10
            case .medium: return 15
            case .hard:   return 20
            }
        case .probability:
            switch difficulty {
            case .easy:   return 12
            case .medium: return 20
            case .hard:   return 30
            }
        case .mathDerivation:
            switch difficulty {
            case .easy:   return 12
            case .medium: return 18
            case .hard:   return 25
            }
        case .quantModeling:
            switch difficulty {
            case .easy:   return 12
            case .medium: return 18
            case .hard:   return 25
            }
        case .mlCoding:
            switch difficulty {
            case .easy:   return 20
            case .medium: return 25
            case .hard:   return 35
            }
        case .mlTheory:
            switch difficulty {
            case .easy:   return 10
            case .medium: return 15
            case .hard:   return 20
            }
        }
    }
}

public enum PrepClock {
    public static func format(_ seconds: Double) -> String {
        let s = max(0, Int(seconds.rounded()))
        if s >= 3600 {
            return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    public static func minutesLabel(_ minutes: Double) -> String {
        let m = max(0, Int(minutes.rounded()))
        if m >= 60 {
            let h = m / 60
            let rem = m % 60
            return rem == 0 ? "\(h)h" : "\(h)h \(rem)m"
        }
        return "\(m)m"
    }
}

public struct PrepItem: Identifiable, Codable, Hashable, Sendable {
    public var id: String
    public var track: ProblemDomain
    public var format: PrepFormat
    public var title: String
    public var topic: String
    public var difficulty: ProblemDifficulty
    public var targetMinutes: Int
    /// 1–5 interview yield (5 = canonical must-know).
    public var frequency: Int
    public var prompt: String
    public var hints: [String]
    public var answer: String
    public var url: String
    public var sourceLabel: String
    public var lcNumber: Int?
    public var lcSlug: String?
    public var lcAcceptance: Double?
    public var lcPaidOnly: Bool
    /// Bitmask matching LCList (1=Blind75, 2=NC150, 4=NC250, 8=Grind75, 16=Grind169).
    public var lcListMask: Int
    public var lcTags: [String]
    public var isCustom: Bool

    public init(id: String, track: ProblemDomain, format: PrepFormat, title: String, topic: String,
                difficulty: ProblemDifficulty, targetMinutes: Int? = nil, frequency: Int = 3,
                prompt: String = "", hints: [String] = [], answer: String = "", url: String = "",
                sourceLabel: String = "", lcNumber: Int? = nil, lcSlug: String? = nil,
                lcAcceptance: Double? = nil, lcPaidOnly: Bool = false, lcListMask: Int = 0,
                lcTags: [String] = [], isCustom: Bool = false) {
        self.id = id
        self.track = track
        self.format = format
        self.title = title
        self.topic = topic
        self.difficulty = difficulty
        self.targetMinutes = targetMinutes ?? PrepTargets.minutes(track: track, format: format, difficulty: difficulty)
        self.frequency = max(1, min(5, frequency))
        self.prompt = prompt
        self.hints = hints
        self.answer = answer
        self.url = url
        self.sourceLabel = sourceLabel
        self.lcNumber = lcNumber
        self.lcSlug = lcSlug
        self.lcAcceptance = lcAcceptance
        self.lcPaidOnly = lcPaidOnly
        self.lcListMask = lcListMask
        self.lcTags = lcTags
        self.isCustom = isCustom
    }

    public var isCuratedLC: Bool { lcListMask != 0 }
    public var hasInlinePrompt: Bool { !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    public var displayTitle: String { lcNumber.map { "\($0). \(title)" } ?? title }
    public var supportsVSCode: Bool { format == .algorithm || format == .practical || format == .mlCoding }
    public var leetCodeURL: String? {
        if let slug = lcSlug, !slug.isEmpty {
            return url.isEmpty ? "https://leetcode.com/problems/\(slug)/" : url
        }
        return nil
    }
    public var neetCodeURL: String? { PrepURL.neetCodeURL(for: self) }
    public var externalLinkLabel: String {
        if lcSlug != nil { return "LeetCode" }
        return PrepURL.siteLabel(for: url)
    }
}

public struct PrepRep: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var itemID: String
    public var title: String
    public var track: ProblemDomain
    public var topic: String
    public var difficulty: ProblemDifficulty
    public var date: Date
    public var rating: Confidence
    public var seconds: Double?
    public var targetMinutes: Int
    public var usedHelp: Bool
    public var failureMode: PrepFailureMode?
    public var notes: String
    /// Historical bulk-imported accepts that were never self-rated; kept for coverage, excluded from clean-rate stats.
    public var unrated: Bool
    /// Interview habits telemetry (all optional for backward compatibility).
    public var assertsFirst: Bool?
    /// 0 = none, 1 = small nudge, 2 = approach hint, 3 = saw solution.
    public var hintLevel: Int?
    public var selfCaughtBugs: Int?
    public var externalBugs: Int?
    public var statedComplexity: Bool?
    public var fromBlank: Bool?
    /// True if an AI chat tool was used during this rep (blocks `isClean` and `.mastered`).
    public var aiAssisted: Bool?
    public var aiWindowSeconds: Double?
    /// `.timed` = strict interview pace; `.explore` = deep dive learning/new approaches (excluded from pace penalties).
    public var mode: PrepRepMode
    /// Concrete techniques / approaches explored (e.g., "3-state DFS", "Kahn's BFS", "iPad graph sketch").
    public var approaches: [String]
    /// Crisp 1-line insight extracted from freeform reflection while `notes` keeps the raw journal text.
    public var takeaway: String?
    /// Non-nil when this rep was specifically a timed follow-up round (kept separate from base-solve readiness).
    public var followUpID: String?
    public var followUpPrompt: String?
    /// The user asked for this problem back from blank at this time ("do it again soon").
    public var redoAt: Date?
    /// What to focus on in that redo (defaults to the approach they just spent time on).
    public var redoFocus: String?
    /// "No redo": too easy to bother re-doing, so nothing is scheduled until another rep is logged.
    public var noRedo: Bool

    public init(id: UUID = UUID(), itemID: String, title: String, track: ProblemDomain, topic: String,
                difficulty: ProblemDifficulty, date: Date, rating: Confidence, seconds: Double?,
                targetMinutes: Int, usedHelp: Bool, failureMode: PrepFailureMode? = nil,
                notes: String = "", unrated: Bool = false,
                assertsFirst: Bool? = nil, hintLevel: Int? = nil,
                selfCaughtBugs: Int? = nil, externalBugs: Int? = nil,
                statedComplexity: Bool? = nil, fromBlank: Bool? = nil,
                aiAssisted: Bool? = nil, aiWindowSeconds: Double? = nil,
                mode: PrepRepMode = .timed, approaches: [String] = [], takeaway: String? = nil,
                followUpID: String? = nil, followUpPrompt: String? = nil,
                redoAt: Date? = nil, redoFocus: String? = nil, noRedo: Bool = false) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.track = track
        self.topic = topic
        self.difficulty = difficulty
        self.date = date
        self.rating = rating
        self.seconds = seconds
        self.targetMinutes = max(1, targetMinutes)
        self.usedHelp = usedHelp || ((hintLevel ?? 0) > 0)
        self.failureMode = failureMode
        self.notes = notes
        self.unrated = unrated
        self.assertsFirst = assertsFirst
        self.hintLevel = hintLevel
        self.selfCaughtBugs = selfCaughtBugs
        self.externalBugs = externalBugs
        self.statedComplexity = statedComplexity
        self.fromBlank = fromBlank
        self.aiAssisted = aiAssisted
        self.aiWindowSeconds = aiWindowSeconds
        self.mode = mode
        self.approaches = approaches
        self.takeaway = takeaway
        self.followUpID = followUpID
        self.followUpPrompt = followUpPrompt
        self.redoAt = redoAt
        self.redoFocus = redoFocus
        self.noRedo = noRedo
    }

    public var isFollowUp: Bool { followUpID != nil }
    public var targetSeconds: Double { Double(targetMinutes * 60) }
    public var effectiveHintLevel: Int { hintLevel ?? (usedHelp ? 2 : 0) }
    public var isAIAssisted: Bool { aiAssisted ?? ((aiWindowSeconds ?? 0) >= 10) }
    public var isColdUnassisted: Bool { !isAIAssisted && !usedHelp && effectiveHintLevel == 0 }
    public var isClean: Bool { !unrated && rating == .solid && !usedHelp && effectiveHintLevel == 0 && !isAIAssisted }
    public var onPace: Bool? { mode == .explore ? nil : seconds.map { $0 <= targetSeconds } }
    public var isInterviewReady: Bool { mode == .timed && isClean && (onPace ?? true) }
    var score: Int { rating == .solid ? 2 : rating == .shaky ? 1 : 0 }
}

public struct PrepRepMeta: Codable, Equatable, Sendable {
    public var itemID: String
    public var seconds: Double?
    public var targetMinutes: Int?
    public var failureMode: PrepFailureMode?
    public var unrated: Bool
    public var assertsFirst: Bool?
    public var hintLevel: Int?
    public var selfCaughtBugs: Int?
    public var externalBugs: Int?
    public var statedComplexity: Bool?
    public var fromBlank: Bool?
    public var aiAssisted: Bool?
    public var aiWindowSeconds: Double?
    public var mode: PrepRepMode?
    public var approaches: [String]?
    public var takeaway: String?
    public var followUpID: String?
    public var followUpPrompt: String?
    public var redoAt: Date?
    public var redoFocus: String?
    public var noRedo: Bool?

    public init(itemID: String, seconds: Double? = nil, targetMinutes: Int? = nil,
                failureMode: PrepFailureMode? = nil, unrated: Bool = false,
                assertsFirst: Bool? = nil, hintLevel: Int? = nil,
                selfCaughtBugs: Int? = nil, externalBugs: Int? = nil,
                statedComplexity: Bool? = nil, fromBlank: Bool? = nil,
                aiAssisted: Bool? = nil, aiWindowSeconds: Double? = nil,
                mode: PrepRepMode? = nil, approaches: [String]? = nil, takeaway: String? = nil,
                followUpID: String? = nil, followUpPrompt: String? = nil,
                redoAt: Date? = nil, redoFocus: String? = nil, noRedo: Bool? = nil) {
        self.itemID = itemID
        self.seconds = seconds
        self.targetMinutes = targetMinutes
        self.failureMode = failureMode
        self.unrated = unrated
        self.assertsFirst = assertsFirst
        self.hintLevel = hintLevel
        self.selfCaughtBugs = selfCaughtBugs
        self.externalBugs = externalBugs
        self.statedComplexity = statedComplexity
        self.fromBlank = fromBlank
        self.aiAssisted = aiAssisted
        self.aiWindowSeconds = aiWindowSeconds
        self.mode = mode
        self.approaches = approaches
        self.takeaway = takeaway
        self.followUpID = followUpID
        self.followUpPrompt = followUpPrompt
        self.redoAt = redoAt
        self.redoFocus = redoFocus
        self.noRedo = noRedo
    }
}

public struct PendingSyncRep: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var slug: String
    public var title: String
    public var acceptedAt: Date

    public init(slug: String, title: String, acceptedAt: Date, calendar: Calendar = .current) {
        let day = Int(calendar.startOfDay(for: acceptedAt).timeIntervalSince1970)
        self.id = "\(slug)|\(day)"
        self.slug = slug
        self.title = title
        self.acceptedAt = acceptedAt
    }
}

public struct RunningPrepAttempt: Codable, Equatable, Sendable {
    public var id: UUID
    public var itemID: String?
    public var title: String?
    public var track: ProblemDomain
    public var difficulty: ProblemDifficulty
    public var targetMinutes: Int
    public var startedAt: Date
    public var peekedHelp: Bool
    public var aiWindowSeconds: Double
    public var followUpID: String?
    public var followUpPrompt: String?

    public init(id: UUID = UUID(), itemID: String?, title: String?, track: ProblemDomain,
                difficulty: ProblemDifficulty, targetMinutes: Int, startedAt: Date,
                peekedHelp: Bool = false, aiWindowSeconds: Double = 0,
                followUpID: String? = nil, followUpPrompt: String? = nil) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.track = track
        self.difficulty = difficulty
        self.targetMinutes = max(1, targetMinutes)
        self.startedAt = startedAt
        self.peekedHelp = peekedHelp
        self.aiWindowSeconds = max(0, aiWindowSeconds)
        self.followUpID = followUpID
        self.followUpPrompt = followUpPrompt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        itemID = try c.decodeIfPresent(String.self, forKey: .itemID)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        track = try c.decode(ProblemDomain.self, forKey: .track)
        difficulty = try c.decode(ProblemDifficulty.self, forKey: .difficulty)
        targetMinutes = try c.decode(Int.self, forKey: .targetMinutes)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        peekedHelp = try c.decodeIfPresent(Bool.self, forKey: .peekedHelp) ?? false
        aiWindowSeconds = try c.decodeIfPresent(Double.self, forKey: .aiWindowSeconds) ?? 0
        followUpID = try c.decodeIfPresent(String.self, forKey: .followUpID)
        followUpPrompt = try c.decodeIfPresent(String.self, forKey: .followUpPrompt)
    }

    public func elapsed(at now: Date) -> Double { max(0, now.timeIntervalSince(startedAt)) }
    public var detectedAIAssist: Bool { aiWindowSeconds >= 10 }
    public var isFollowUp: Bool { followUpID != nil }
}

public struct CompletedStopwatch: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var itemID: String?
    public var title: String?
    public var track: ProblemDomain
    public var difficulty: ProblemDifficulty
    public var targetMinutes: Int
    public var startedAt: Date
    public var endedAt: Date
    public var peekedHelp: Bool
    public var aiWindowSeconds: Double
    public var followUpID: String?
    public var followUpPrompt: String?

    public init(id: UUID = UUID(), itemID: String?, title: String?, track: ProblemDomain,
                difficulty: ProblemDifficulty, targetMinutes: Int, startedAt: Date, endedAt: Date,
                peekedHelp: Bool = false, aiWindowSeconds: Double = 0,
                followUpID: String? = nil, followUpPrompt: String? = nil) {
        self.id = id
        self.itemID = itemID
        self.title = title
        self.track = track
        self.difficulty = difficulty
        self.targetMinutes = max(1, targetMinutes)
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.peekedHelp = peekedHelp
        self.aiWindowSeconds = max(0, aiWindowSeconds)
        self.followUpID = followUpID
        self.followUpPrompt = followUpPrompt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        itemID = try c.decodeIfPresent(String.self, forKey: .itemID)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        track = try c.decode(ProblemDomain.self, forKey: .track)
        difficulty = try c.decode(ProblemDifficulty.self, forKey: .difficulty)
        targetMinutes = try c.decode(Int.self, forKey: .targetMinutes)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        endedAt = try c.decode(Date.self, forKey: .endedAt)
        peekedHelp = try c.decodeIfPresent(Bool.self, forKey: .peekedHelp) ?? false
        aiWindowSeconds = try c.decodeIfPresent(Double.self, forKey: .aiWindowSeconds) ?? 0
        followUpID = try c.decodeIfPresent(String.self, forKey: .followUpID)
        followUpPrompt = try c.decodeIfPresent(String.self, forKey: .followUpPrompt)
    }

    public var seconds: Double { max(0, endedAt.timeIntervalSince(startedAt)) }
    public var withinTarget: Bool { seconds <= Double(targetMinutes * 60) }
    public var detectedAIAssist: Bool { aiWindowSeconds >= 10 }
    public var isFollowUp: Bool { followUpID != nil }
}

public struct UpcomingInterview: Codable, Equatable, Sendable {
    public var title: String
    public var date: Date
    /// nil tilts all prep tracks equally without favoring one over another.
    public var track: ProblemDomain?

    public init(title: String, date: Date, track: ProblemDomain? = nil) {
        self.title = title
        self.date = date
        self.track = track
    }

    public func daysLeft(from now: Date, calendar: Calendar = .current) -> Int? {
        let start = calendar.startOfDay(for: now)
        let target = calendar.startOfDay(for: date)
        guard target >= start else { return nil }
        return calendar.dateComponents([.day], from: start, to: target).day ?? 0
    }
}

public struct PrepConfig: Codable, Equatable, Sendable {
    public var dailyMinMinutes: Int
    public var dailyTargetMinutes: Int
    public var sweWeight: Int
    public var quantWeight: Int
    public var mlWeight: Int
    public var upcomingInterview: UpcomingInterview?
    public var hidePremium: Bool

    public init(dailyMinMinutes: Int = 60, dailyTargetMinutes: Int = 90,
                sweWeight: Int = 45, quantWeight: Int = 30, mlWeight: Int = 25,
                upcomingInterview: UpcomingInterview? = nil, hidePremium: Bool = true) {
        self.dailyMinMinutes = max(30, min(180, dailyMinMinutes))
        self.dailyTargetMinutes = max(self.dailyMinMinutes, min(240, dailyTargetMinutes))
        self.sweWeight = max(0, sweWeight)
        self.quantWeight = max(0, quantWeight)
        self.mlWeight = max(0, mlWeight)
        self.upcomingInterview = upcomingInterview
        self.hidePremium = hidePremium
    }

    public func normalizedWeights(now: Date = Date()) -> [ProblemDomain: Double] {
        var raw: [ProblemDomain: Double] = [
            .swe: Double(max(0, sweWeight)),
            .quant: Double(max(0, quantWeight)),
            .ml: Double(max(0, mlWeight)),
        ]
        let sum = raw.values.reduce(0, +)
        if sum <= 0 {
            raw = [.swe: 0.45, .quant: 0.30, .ml: 0.25]
        } else {
            for k in ProblemDomain.allCases { raw[k] = (raw[k] ?? 0) / sum }
        }
        if let interview = upcomingInterview, let focusTrack = interview.track,
           let days = interview.daysLeft(from: now), days <= 14 {
            let boost = days <= 5 ? 0.30 : 0.20
            let current = raw[focusTrack] ?? 0
            let next = min(0.85, current + boost)
            let delta = next - current
            let others = ProblemDomain.allCases.filter { $0 != focusTrack }
            let otherSum = others.reduce(0.0) { $0 + (raw[$1] ?? 0) }
            raw[focusTrack] = next
            if otherSum > 0 {
                for o in others { raw[o] = max(0.05, (raw[o] ?? 0) - delta * ((raw[o] ?? 0) / otherSum)) }
            }
            let norm = raw.values.reduce(0, +)
            if norm > 0 {
                for k in ProblemDomain.allCases { raw[k] = (raw[k] ?? 0) / norm }
            }
        }
        return raw
    }
}

public struct PrepPersistedState: Codable, Equatable, Sendable {
    public var metaByID: [String: PrepRepMeta] = [:]
    public var pendingSync: [PendingSyncRep] = []
    public var dismissedSyncIDs: Set<String> = []
    public var running: RunningPrepAttempt? = nil
    public var unloggedStopwatches: [CompletedStopwatch] = []
    public var customItems: [PrepItem] = []
    public var config: PrepConfig = PrepConfig()
    public var migratedLegacyAttempts: Bool = false
    /// Problems the user put in today's queue or moved by hand, in their order. Each leaves once a rep is logged after it was added.
    public var manualQueue: [PrepQueueEntry] = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case metaByID, pendingSync, dismissedSyncIDs, running, unloggedStopwatches, customItems, config, migratedLegacyAttempts, manualQueue
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        metaByID = try c.decodeIfPresent([String: PrepRepMeta].self, forKey: .metaByID) ?? [:]
        pendingSync = try c.decodeIfPresent([PendingSyncRep].self, forKey: .pendingSync) ?? []
        dismissedSyncIDs = try c.decodeIfPresent(Set<String>.self, forKey: .dismissedSyncIDs) ?? []
        running = try c.decodeIfPresent(RunningPrepAttempt.self, forKey: .running)
        unloggedStopwatches = try c.decodeIfPresent([CompletedStopwatch].self, forKey: .unloggedStopwatches) ?? []
        customItems = try c.decodeIfPresent([PrepItem].self, forKey: .customItems) ?? []
        config = try c.decodeIfPresent(PrepConfig.self, forKey: .config) ?? PrepConfig()
        migratedLegacyAttempts = try c.decodeIfPresent(Bool.self, forKey: .migratedLegacyAttempts) ?? false
        manualQueue = try c.decodeIfPresent([PrepQueueEntry].self, forKey: .manualQueue) ?? []
    }
}

public struct PrepQueueEntry: Codable, Equatable, Sendable {
    public var itemID: String
    public var addedAt: Date

    public init(itemID: String, addedAt: Date) {
        self.itemID = itemID; self.addedAt = addedAt
    }
}

/// The user's own order for today's queue, layered over the planner's suggestions.
public enum PrepManualQueue {
    /// Entries still open: the item exists and no rated rep was logged for it since it was added.
    public static func open(_ queue: [PrepQueueEntry], reps: [PrepRep], catalogByID: [String: PrepItem]) -> [PrepQueueEntry] {
        var lastRep: [String: Date] = [:]
        for r in reps where !r.unrated {
            lastRep[r.itemID] = max(lastRep[r.itemID] ?? .distantPast, r.date)
        }
        var seen = Set<String>()
        return queue.filter { e in
            guard catalogByID[e.itemID] != nil, seen.insert(e.itemID).inserted else { return false }
            if let last = lastRep[e.itemID], last >= e.addedAt { return false }
            return true
        }
    }

    /// The user's entries first, in their order, then the planner's slots that still fit the budget.
    public static func apply(_ queue: [PrepQueueEntry], to plan: PrepPlanner.Plan,
                             catalogByID: [String: PrepItem]) -> PrepPlanner.Plan {
        guard !queue.isEmpty else { return plan }
        let plannerByID = Dictionary(plan.slots.map { ($0.item.id, $0) }, uniquingKeysWith: { a, _ in a })
        var slots: [PrepPlanner.Slot] = queue.compactMap { e in
            guard let item = catalogByID[e.itemID] else { return nil }
            let suggested = plannerByID[e.itemID]
            return PrepPlanner.Slot(id: "mine-\(e.itemID)", kind: .yourPick, item: item,
                                    estimatedMinutes: suggested?.estimatedMinutes ?? item.targetMinutes,
                                    reason: suggested?.reason ?? "Added by you", candidateCount: 1)
        }
        let pinned = Set(queue.map(\.itemID))
        var total = slots.reduce(0) { $0 + $1.estimatedMinutes }
        for slot in plan.slots where !pinned.contains(slot.item.id) {
            guard total + slot.estimatedMinutes <= plan.budgetMinutes + 10 else { continue }
            slots.append(slot)
            total += slot.estimatedMinutes
        }
        return PrepPlanner.Plan(budgetMinutes: plan.budgetMinutes, slots: slots, summary: plan.summary, trackOrder: plan.trackOrder)
    }

    /// Moves `itemID` to `index` in the displayed order and pins every row from the top down to the
    /// lower of its old and new positions, so the rows the user ordered stay where they put them.
    public static func move(_ itemID: String, to index: Int, displayed: [String],
                            queue: [PrepQueueEntry], now: Date) -> [PrepQueueEntry] {
        var order = displayed
        if !order.contains(itemID) { order.insert(itemID, at: 0) }
        guard let from = order.firstIndex(of: itemID) else { return queue }
        order.remove(at: from)
        let to = max(0, min(index, order.count))
        order.insert(itemID, at: to)
        let pinnedCount = max(queue.filter { order.contains($0.itemID) }.count, max(from, to) + 1)
        let added = Dictionary(queue.map { ($0.itemID, $0.addedAt) }, uniquingKeysWith: { a, _ in a })
        let kept = order.prefix(pinnedCount).map { PrepQueueEntry(itemID: $0, addedAt: added[$0] ?? now) }
        let keptIDs = Set(kept.map(\.itemID))
        return kept + queue.filter { !keptIDs.contains($0.itemID) && !order.contains($0.itemID) }
    }
}

// MARK: - Spaced Repetition Scheduler

public enum PrepMastery: String, Equatable, Sendable {
    case untouched = "New"
    case shaky     = "Shaky"
    case learning  = "Learning"
    case solid     = "Solid"
    case mastered  = "Mastered"
}

public enum PrepScheduler {
    public static let ladder: [Double] = [1, 3, 7, 14, 30, 60]

    public struct ReviewState: Equatable, Sendable {
        public let itemID: String
        public let ratedReps: Int
        public let intervalDays: Double
        public let lastDate: Date
        public let nextDue: Date
        public let lastRating: Confidence
        public let lastUsedHelp: Bool
        public let lastOnPace: Bool?
        public let lastFailureMode: PrepFailureMode?
        public let mastery: PrepMastery
        public let distinctCleanDays: Int
        /// Open "do it again soon" request: no rep has been logged for the item since it was made.
        public var requestedRedoAt: Date? = nil
        public var requestedRedoFocus: String? = nil
        /// The latest rep said "no redo": never due until another rep is logged.
        public var noRedo: Bool = false
        public var hasDistinctDayCleanRedo: Bool { distinctCleanDays >= 2 }

        public func isRequestedRedoReady(at now: Date) -> Bool {
            requestedRedoAt.map { now >= $0 } ?? false
        }

        public func isRequestedRedoPending(at now: Date) -> Bool {
            requestedRedoAt.map { now < $0 } ?? false
        }

        public func isDue(at now: Date, calendar: Calendar = .current) -> Bool {
            if isRequestedRedoReady(at: now) { return true }
            if noRedo { return false }
            return calendar.startOfDay(for: now) >= calendar.startOfDay(for: nextDue)
        }

        public func overdueRatio(at now: Date) -> Double {
            now.timeIntervalSince(nextDue) / (max(1, intervalDays) * 86400)
        }
    }

    public static func reviewState(for reps: [PrepRep], calendar: Calendar = .current) -> ReviewState? {
        let allRated = reps.filter { !$0.unrated }.sorted { $0.date < $1.date }
        let baseRated = allRated.filter { !$0.isFollowUp }
        // Evaluate base-problem mastery strictly on base reps when present so a shaky follow-up doesn't regress a cold base.
        let rated = baseRated.isEmpty ? allRated : baseRated
        guard let latest = rated.last else { return nil }

        let cleanDays = Set(rated.filter(\.isInterviewReady).map { calendar.startOfDay(for: $0.date) })
        let distinctCleanDays = cleanDays.count

        let interval = replayInterval(rated, calendar: calendar)
        let due = calendar.date(byAdding: .day, value: max(1, Int(interval.rounded())),
                                to: calendar.startOfDay(for: latest.date)) ?? latest.date
        let mastery: PrepMastery
        if latest.rating == .struggled || (latest.rating == .shaky && (latest.usedHelp || latest.isAIAssisted || distinctCleanDays == 0)) {
            mastery = .shaky
        } else if interval >= 30 && distinctCleanDays >= 2 && (latest.isInterviewReady || (latest.mode == .explore && latest.isClean)) {
            mastery = .mastered
        } else if interval >= 7 && latest.isClean {
            mastery = .solid
        } else {
            mastery = .learning
        }

        var state = ReviewState(itemID: latest.itemID, ratedReps: rated.count, intervalDays: interval,
                                lastDate: latest.date, nextDue: due, lastRating: latest.rating,
                                lastUsedHelp: latest.usedHelp, lastOnPace: latest.onPace,
                                lastFailureMode: latest.failureMode, mastery: mastery,
                                distinctCleanDays: distinctCleanDays)
        // Any rep logged after the request (base or follow-up) answers it.
        if let requester = allRated.last(where: { $0.redoAt != nil }),
           !allRated.contains(where: { $0.date > requester.date }) {
            state.requestedRedoAt = requester.redoAt
            state.requestedRedoFocus = requester.redoFocus
        }
        if let last = allRated.last, last.noRedo, last.redoAt == nil {
            state.noRedo = true
        }
        return state
    }

    /// Replays the ladder over rated reps. A rep on the same calendar day as the previous one
    /// can hold or drop the interval but never climb it: a same-day redo shows short-term recall,
    /// not spacing, so the next cold check still lands on a later day.
    static func replayInterval(_ rated: [PrepRep], calendar: Calendar) -> Double {
        var interval: Double = 0
        var previousDay: Date? = nil
        for rep in rated {
            let next = nextInterval(current: interval, rating: rep.rating, usedHelp: rep.usedHelp || rep.isAIAssisted,
                                    seconds: rep.seconds, targetSeconds: rep.targetSeconds, mode: rep.mode)
            let day = calendar.startOfDay(for: rep.date)
            let sameDayClimb = previousDay == day && interval > 0 && next > interval
            if !sameDayClimb { interval = next }
            previousDay = day
        }
        return interval
    }

    public static func nextInterval(current: Double, rating: Confidence, usedHelp: Bool,
                                    seconds: Double?, targetSeconds: Double,
                                    mode: PrepRepMode = .timed) -> Double {
        if rating == .struggled { return 1 }
        if usedHelp {
            return current <= 3 ? 1 : previousRung(below: current)
        }
        if rating == .shaky {
            return current <= 1 ? 2 : min(3, previousRung(below: current))
        }
        if mode == .explore {
            // Deep-dive exploration never punishes an existing mastery interval; if brand new,
            // schedules a cold timed verification redo in 3 days.
            return max(current, 3)
        }
        if let seconds, seconds > targetSeconds {
            return min(3, max(2, current))
        }
        let fast = seconds.map { $0 <= targetSeconds * 0.70 } ?? false
        if current <= 0 {
            return fast ? 7 : 3
        }
        return rung(above: current, steps: fast ? 2 : 1)
    }

    public static func previewNextDays(existingReps: [PrepRep], rating: Confidence, usedHelp: Bool,
                                       seconds: Double?, targetMinutes: Int,
                                       mode: PrepRepMode = .timed,
                                       now: Date = Date(), calendar: Calendar = .current) -> Int {
        let rated = existingReps.filter { !$0.unrated }.sorted { $0.date < $1.date }
        let interval = replayInterval(rated, calendar: calendar)
        var next = nextInterval(current: interval, rating: rating, usedHelp: usedHelp,
                                seconds: seconds, targetSeconds: Double(max(1, targetMinutes) * 60), mode: mode)
        if let last = rated.last, calendar.isDate(last.date, inSameDayAs: now), interval > 0, next > interval {
            next = interval
        }
        return max(1, Int(next.rounded()))
    }

    public static func allStates(_ reps: [PrepRep], calendar: Calendar = .current) -> [String: ReviewState] {
        var result: [String: ReviewState] = [:]
        for (itemID, list) in Dictionary(grouping: reps, by: \.itemID) {
            if let state = reviewState(for: list, calendar: calendar) {
                result[itemID] = state
            }
        }
        return result
    }

    public static func dueQueue(reps: [PrepRep], catalogByID: [String: PrepItem], now: Date,
                                calendar: Calendar = .current) -> [ReviewState] {
        allStates(reps, calendar: calendar).values
            .filter { $0.isDue(at: now, calendar: calendar) }
            .sorted { a, b in
                let aUrgency = (a.isRequestedRedoReady(at: now) ? 5.0 : 0) + a.overdueRatio(at: now) + (a.lastRating == .struggled ? 1.0 : 0) + Double(catalogByID[a.itemID]?.frequency ?? 3) * 0.15
                let bUrgency = (b.isRequestedRedoReady(at: now) ? 5.0 : 0) + b.overdueRatio(at: now) + (b.lastRating == .struggled ? 1.0 : 0) + Double(catalogByID[b.itemID]?.frequency ?? 3) * 0.15
                if abs(aUrgency - bUrgency) > 0.001 { return aUrgency > bUrgency }
                return a.itemID < b.itemID
            }
    }

    private static func rung(above current: Double, steps: Int) -> Double {
        guard let i = ladder.firstIndex(where: { $0 > current + 0.01 }) else {
            return ladder.last ?? 60
        }
        return ladder[min(ladder.count - 1, i + steps - 1)]
    }

    private static func previousRung(below current: Double) -> Double {
        ladder.last(where: { $0 < current - 0.01 }) ?? 1
    }
}

// MARK: - Optimal Daily Session Planner

public enum PrepPlanner {
    public enum SlotKind: String, Equatable, Sendable {
        case yourPick      = "Your pick"
        case companyTarget = "Company final"
        case coldRedo      = "Cold redo"
        case primary       = "Core timed"
        case secondary     = "Interleaved"
        case quickDrill    = "Recall / drill"
    }

    public struct Slot: Identifiable, Equatable, Sendable {
        public let id: String
        public let kind: SlotKind
        public let item: PrepItem
        public let estimatedMinutes: Int
        public let reason: String
        public let candidateCount: Int

        public init(id: String, kind: SlotKind, item: PrepItem, estimatedMinutes: Int, reason: String, candidateCount: Int) {
            self.id = id; self.kind = kind; self.item = item
            self.estimatedMinutes = estimatedMinutes; self.reason = reason; self.candidateCount = candidateCount
        }
    }

    public struct Plan: Equatable, Sendable {
        public let budgetMinutes: Int
        public let slots: [Slot]
        public let summary: String
        public let trackOrder: [ProblemDomain]
        public var totalEstimatedMinutes: Int { slots.reduce(0) { $0 + $1.estimatedMinutes } }

        public init(budgetMinutes: Int, slots: [Slot], summary: String, trackOrder: [ProblemDomain]) {
            self.budgetMinutes = budgetMinutes; self.slots = slots; self.summary = summary; self.trackOrder = trackOrder
        }
    }

    /// Realistic SWE interview pattern weights so high-frequency patterns beat niche tags.
    public static let swePatternYield: [String: Double] = [
        "Arrays & Hashing": 1.25,
        "Two Pointers": 1.15,
        "Sliding Window": 1.20,
        "Trees": 1.25,
        "Graphs": 1.30,
        "Dynamic Programming": 1.25,
        "Binary Search": 1.15,
        "Stack": 1.05,
        "Heap": 1.10,
        "Intervals": 1.05,
        "Linked List": 0.90,
        "Backtracking": 0.90,
        "Greedy": 0.90,
        "Practical & Systems": 1.15,
        "CS Fundamentals": 1.12,
        "Tries": 0.65,
        "Bit Manipulation": 0.50,
        "Math & Geometry": 0.55,
    ]

    public static func plan(budgetMinutes: Int, config: PrepConfig, catalog: [PrepItem], reps: [PrepRep],
                            weeklyTrackMinutes: [ProblemDomain: Double], todayDoneIDs: Set<String>,
                            skippedIDs: Set<String> = [], swapOffsets: [String: Int] = [:],
                            activeTargetList: PrepTargetList? = nil,
                            now: Date = Date(), calendar: Calendar = .current) -> Plan {
        let catalogByID = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        // Company Final Mode: when an active target list is inside the final window,
        // rank strictly by company frequency × need (bypassing broad coverage & premium filters).
        if let targetList = activeTargetList, targetList.isInFinalWindow(at: now) {
            let states = PrepScheduler.allStates(reps, calendar: calendar)
            let ranked = PrepTargetPlanner.rankedQueue(
                list: targetList, catalogByID: catalogByID, reps: reps, states: states,
                todayDoneIDs: todayDoneIDs, skippedIDs: skippedIDs, now: now, calendar: calendar
            )
            if !ranked.isEmpty {
                var slots: [Slot] = []
                var usedIDs = Set<String>()
                var remaining = max(30, budgetMinutes)
                let maxSlots = budgetMinutes >= 105 ? 4 : 3
                for idx in 0..<maxSlots {
                    let candidates = ranked.filter { !usedIDs.contains($0.item.id) }
                    guard !candidates.isEmpty else { break }
                    let slotID = "target-\(idx)"
                    let offset = (swapOffsets[slotID] ?? 0) % candidates.count
                    let pick = candidates[offset]
                    let est = max(15, min(35, pick.item.targetMinutes))
                    if idx > 0 && remaining < 15 { break }
                    slots.append(Slot(
                        id: slotID, kind: .companyTarget, item: pick.item,
                        estimatedMinutes: est, reason: pick.reason,
                        candidateCount: candidates.count
                    ))
                    usedIDs.insert(pick.item.id)
                    remaining -= est
                }
                let prog = PrepTargetPlanner.progress(for: targetList, reps: reps, states: states, now: now, calendar: calendar)
                let summary = "\(targetList.company) Final Mode · \(prog.paceLine) · \(prog.tier1BasesCold)/\(prog.tier1Total) bases cold · \(prog.tier1FollowUpsCoded)/\(prog.tier1FollowUpsTotal) follow-ups coded."
                return Plan(budgetMinutes: budgetMinutes, slots: slots, summary: summary, trackOrder: [targetList.track])
            }
        }

        let weights = config.normalizedWeights(now: now)
        let totalWeek = max(1.0, weeklyTrackMinutes.values.reduce(0, +))
        let hasWeekData = weeklyTrackMinutes.values.reduce(0, +) >= 15

        // Order tracks by largest deficit vs target split (most neglected first).
        let dayIndex = calendar.ordinality(of: .day, in: .year, for: now) ?? 1
        let trackOrder = ProblemDomain.allCases.sorted { a, b in
            let wA = weights[a] ?? 0
            let wB = weights[b] ?? 0
            if hasWeekData {
                let defA = wA - (weeklyTrackMinutes[a] ?? 0) / totalWeek
                let defB = wB - (weeklyTrackMinutes[b] ?? 0) / totalWeek
                if abs(defA - defB) > 0.03 { return defA > defB }
            }
            if abs(wA - wB) > 0.01 { return wA > wB }
            // Deterministic daily rotation when tied.
            let rotA = (ProblemDomain.allCases.firstIndex(of: a)! + dayIndex) % 3
            let rotB = (ProblemDomain.allCases.firstIndex(of: b)! + dayIndex) % 3
            return rotA < rotB
        }

        let due = PrepScheduler.dueQueue(reps: reps, catalogByID: catalogByID, now: now, calendar: calendar)
            .filter { (!todayDoneIDs.contains($0.itemID) || $0.isRequestedRedoReady(at: now)) && !skippedIDs.contains($0.itemID) }

        let touchedIDs = Set(reps.map(\.itemID))
        let eligibleCatalog = catalog.filter {
            (!config.hidePremium || !$0.lcPaidOnly)
                && !todayDoneIDs.contains($0.id)
                && !skippedIDs.contains($0.id)
        }

        var slots: [Slot] = []
        var usedIDs = Set<String>()
        var remaining = max(30, budgetMinutes)

        // 1. Cold redos first (highest ROI/min, capped at ~35% of budget, up to 2 items).
        let maxRedos = budgetMinutes >= 90 ? 2 : 1
        let redoBudget = Int(Double(budgetMinutes) * 0.40)
        var redoMinutes = 0
        for idx in 0..<maxRedos {
            let slotID = "redo-\(idx)"
            let redoCandidates = due.compactMap { state -> (PrepItem, String)? in
                guard !usedIDs.contains(state.itemID), let item = catalogByID[state.itemID] else { return nil }
                return (item, redoReason(state, now: now, calendar: calendar))
            }
            guard !redoCandidates.isEmpty else { break }
            let offset = (swapOffsets[slotID] ?? 0) % redoCandidates.count
            let (item, reason) = redoCandidates[offset]
            let est = min(item.targetMinutes, max(12, item.targetMinutes))
            if idx > 0 && redoMinutes + est > redoBudget { break }
            slots.append(Slot(id: slotID, kind: .coldRedo, item: item, estimatedMinutes: est,
                              reason: reason, candidateCount: redoCandidates.count))
            usedIDs.insert(item.id)
            redoMinutes += est
            remaining -= est
        }

        // 2. Primary, Secondary, and (for 90–120m) Third track timed reps.
        let activeTracks = trackOrder.filter { (weights[$0] ?? 0) > 0.01 }
        let orderedTracks = activeTracks.isEmpty ? ProblemDomain.allCases : activeTracks

        for (i, track) in orderedTracks.enumerated() {
            if remaining < 12 && !slots.isEmpty { break }
            let isQuickSlot = (i == 2 && remaining <= 20) || (budgetMinutes <= 60 && i >= 2)
            if budgetMinutes <= 60 && slots.count >= 3 { break }

            let slotID = "track-\(track.rawValue.lowercased())-\(i)"
            let candidates = rankedNewCandidates(
                for: track, quickOnly: isQuickSlot, catalog: eligibleCatalog,
                reps: reps, touchedIDs: touchedIDs, usedIDs: usedIDs, now: now
            )
            guard !candidates.isEmpty else { continue }
            let offset = (swapOffsets[slotID] ?? 0) % candidates.count
            let pick = candidates[offset]
            let kind: SlotKind = i == 0 ? .primary : (isQuickSlot ? .quickDrill : .secondary)
            let trackNote = trackDeficitNote(track: track, weights: weights, weekly: weeklyTrackMinutes,
                                             hasWeekData: hasWeekData, interview: config.upcomingInterview, now: now)
            let reason = [trackNote, pick.reason].compactMap { $0 }.joined(separator: " · ")
            slots.append(Slot(id: slotID, kind: kind, item: pick.item, estimatedMinutes: pick.item.targetMinutes,
                              reason: reason, candidateCount: candidates.count))
            usedIDs.insert(pick.item.id)
            remaining -= pick.item.targetMinutes
        }

        // 3. If budget is 120m and we still have >= 20m room, add a second core rep on the top-deficit track.
        if remaining >= 20, let topTrack = orderedTracks.first {
            let slotID = "extra-\(topTrack.rawValue.lowercased())"
            let candidates = rankedNewCandidates(
                for: topTrack, quickOnly: remaining <= 20, catalog: eligibleCatalog,
                reps: reps, touchedIDs: touchedIDs, usedIDs: usedIDs, now: now
            )
            if !candidates.isEmpty {
                let offset = (swapOffsets[slotID] ?? 0) % candidates.count
                let pick = candidates[offset]
                slots.append(Slot(id: slotID, kind: .primary, item: pick.item,
                                  estimatedMinutes: pick.item.targetMinutes,
                                  reason: "Extra depth on \(topTrack.rawValue) · \(pick.reason)",
                                  candidateCount: candidates.count))
                usedIDs.insert(pick.item.id)
            }
        }

        let summary = buildSummary(config: config, orderedTracks: orderedTracks, dueCount: due.count, now: now)
        return Plan(budgetMinutes: budgetMinutes, slots: slots, summary: summary, trackOrder: orderedTracks)
    }

    private static func redoReason(_ state: PrepScheduler.ReviewState, now: Date, calendar: Calendar) -> String {
        if state.isRequestedRedoReady(at: now) {
            var parts = ["You asked to redo this from blank"]
            if let focus = state.requestedRedoFocus, !focus.isEmpty { parts.append(focus) }
            return parts.joined(separator: " · ")
        }
        let daysAgo = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: state.lastDate),
                                                     to: calendar.startOfDay(for: now)).day ?? 0)
        let ago = daysAgo == 0 ? "today" : daysAgo == 1 ? "yesterday" : "\(daysAgo)d ago"
        var parts = ["Due cold redo", "\(state.lastRating.rawValue.lowercased()) \(ago)"]
        if let fm = state.lastFailureMode { parts.append(fm.rawValue) }
        else if state.lastUsedHelp { parts.append("used help") }
        else if state.lastOnPace == false { parts.append("over target time") }
        return parts.joined(separator: " · ")
    }

    private static func trackDeficitNote(track: ProblemDomain, weights: [ProblemDomain: Double],
                                         weekly: [ProblemDomain: Double], hasWeekData: Bool,
                                         interview: UpcomingInterview?, now: Date) -> String? {
        if let interview, interview.track == track, let d = interview.daysLeft(from: now), d <= 14 {
            return "\(interview.title) in \(d)d"
        }
        let targetPct = Int(((weights[track] ?? 0) * 100).rounded())
        guard hasWeekData else { return "\(track.rawValue) (\(targetPct)% target)" }
        let total = max(1, weekly.values.reduce(0, +))
        let actualPct = Int((((weekly[track] ?? 0) / total) * 100).rounded())
        if actualPct + 5 < targetPct {
            return "\(track.rawValue) is at \(actualPct)% vs \(targetPct)% target"
        }
        return nil
    }

    private static func buildSummary(config: PrepConfig, orderedTracks: [ProblemDomain],
                                     dueCount: Int, now: Date) -> String {
        var parts: [String] = []
        if let interview = config.upcomingInterview, let days = interview.daysLeft(from: now), days <= 21 {
            let focus = interview.track.map { " (\($0.rawValue) tilted)" } ?? ""
            parts.append("\(interview.title) in \(days)d\(focus)")
        }
        if dueCount > 0 { parts.append("\(dueCount) cold redo\(dueCount == 1 ? "" : "s") due") }
        if let lead = orderedTracks.first { parts.append("\(lead.rawValue) leads today") }
        return parts.joined(separator: " · ")
    }

    private static func rankedNewCandidates(for track: ProblemDomain, quickOnly: Bool,
                                            catalog: [PrepItem], reps: [PrepRep],
                                            touchedIDs: Set<String>, usedIDs: Set<String>,
                                            now: Date) -> [(item: PrepItem, reason: String)] {
        let trackReps = reps.filter { $0.track == track && !$0.unrated }
        let byTopic = Dictionary(grouping: trackReps, by: \.topic)
        let recentDiffs = trackReps.suffix(20)
        let mediumShare = recentDiffs.isEmpty ? 0.0 : Double(recentDiffs.filter { $0.difficulty == .medium }.count) / Double(recentDiffs.count)
        let hardShare = recentDiffs.isEmpty ? 0.0 : Double(recentDiffs.filter { $0.difficulty == .hard }.count) / Double(recentDiffs.count)
        let preferredDiff: ProblemDifficulty = trackReps.count < 3 ? .medium
            : (mediumShare < 0.55 ? .medium : (hardShare < 0.20 ? .hard : .medium))

        // For ML, alternate between ML Coding and ML Theory so both stay sharp.
        let lastMLFormat: PrepFormat? = track == .ml ? trackReps.last.flatMap { rep in
            catalog.first(where: { $0.id == rep.itemID })?.format
        } : nil

        var pool = catalog.filter { $0.track == track && !touchedIDs.contains($0.id) && !usedIDs.contains($0.id) }
        if quickOnly {
            let quick = pool.filter { $0.targetMinutes <= 18 }
            if !quick.isEmpty { pool = quick }
        }
        // Prefer curated/high-yield items first before dipping into the long tail of 3,600 LC problems.
        if track == .swe {
            let curated = pool.filter { $0.isCuratedLC || $0.format == .practical || $0.format == .csFundamentals || $0.isCustom }
            if curated.count >= 5 { pool = curated }
        }

        let scored: [(item: PrepItem, score: Double, reason: String)] = pool.map { item in
            let topicReps = byTopic[item.topic] ?? []
            let cleanRate = topicReps.isEmpty ? 0.0 : Double(topicReps.filter(\.isInterviewReady).count) / Double(topicReps.count)
            let daysSince: Double = topicReps.map(\.date).max().map { min(21, now.timeIntervalSince($0) / 86400) } ?? 18
            let yieldWeight = track == .swe ? (swePatternYield[item.topic] ?? 0.85) : 1.0

            var s = Double(item.frequency) * 2.2 * yieldWeight
            // Boost untouched or weak topics.
            s += (topicReps.isEmpty ? 3.0 : (1.0 - cleanRate) * 3.5) * yieldWeight
            s += (daysSince / 21.0) * 1.4
            if item.difficulty == preferredDiff { s += 1.6 }
            else if item.difficulty == .medium { s += 0.8 }
            if track == .swe {
                if (item.lcListMask & 1) != 0 || (item.lcListMask & 2) != 0 { s += 2.4 } // Blind 75 / NC 150
                else if (item.lcListMask & 16) != 0 { s += 1.6 } // Grind 169
                if let ac = item.lcAcceptance, (35...70).contains(ac) { s += 0.6 }
            }
            if track == .ml {
                if quickOnly && item.format == .mlTheory { s += 2.5 }
                else if !quickOnly && lastMLFormat == .mlCoding && item.format == .mlTheory { s += 1.5 }
                else if !quickOnly && lastMLFormat == .mlTheory && item.format == .mlCoding { s += 1.8 }
                else if !quickOnly && lastMLFormat == nil && item.format == .mlCoding { s += 1.4 }
            }

            let reason: String
            if topicReps.isEmpty {
                reason = "\(item.topic) untouched"
            } else if cleanRate < 0.65 {
                let clean = topicReps.filter(\.isInterviewReady).count
                reason = "\(item.topic) needs reps (\(clean)/\(topicReps.count) interview-ready)"
            } else {
                reason = "\(item.topic) · \(item.format.shortLabel)"
            }
            return (item, s, reason)
        }

        return scored
            .sorted { a, b in
                if abs(a.score - b.score) > 0.001 { return a.score > b.score }
                return a.item.id < b.item.id
            }
            .prefix(24)
            .map { ($0.item, $0.reason) }
    }
}

// MARK: - Honest Readiness Analytics

public enum PrepAnalytics {
    public struct Window: Equatable, Sendable {
        public let reps: Int
        public let ratedReps: Int
        public let interviewReady: Int
        public let clean: Int
        public let timed: Int
        public let onPace: Int
        public let medianSWEMediumSeconds: Double?

        public var readyShare: Double? { ratedReps == 0 ? nil : Double(interviewReady) / Double(ratedReps) }
        public var cleanShare: Double? { ratedReps == 0 ? nil : Double(clean) / Double(ratedReps) }
        public var onPaceShare: Double? { timed == 0 ? nil : Double(onPace) / Double(timed) }
    }

    public struct TrackShare: Identifiable, Equatable, Sendable {
        public let track: ProblemDomain
        public let minutes: Double
        public let actualShare: Double
        public let targetShare: Double
        public let ratedReps: Int
        public var id: ProblemDomain { track }
    }

    public struct FailureCount: Identifiable, Equatable, Sendable {
        public let mode: PrepFailureMode
        public let count: Int
        public var id: PrepFailureMode { mode }
    }

    public struct RedoRow: Identifiable, Equatable, Sendable {
        public let itemID: String
        public let title: String
        public let track: ProblemDomain
        public let difficulty: ProblemDifficulty
        public let reps: [PrepRep]
        public var id: String { itemID }

        public var improved: Bool {
            guard let first = reps.first, let last = reps.last, reps.count > 1 else { return false }
            if last.usedHelp && !first.usedHelp { return false }
            if last.score != first.score { return last.score > first.score }
            if !first.usedHelp, last.usedHelp == first.usedHelp, let a = first.seconds, let b = last.seconds {
                return b <= a * 0.90
            }
            return first.usedHelp && !last.usedHelp
        }

        public var worse: Bool {
            guard let first = reps.first, let last = reps.last, reps.count > 1 else { return false }
            return last.score < first.score || (!first.usedHelp && last.usedHelp)
        }
    }

    public struct TopicRow: Identifiable, Equatable, Sendable {
        public let track: ProblemDomain
        public let topic: String
        public let uniqueItems: Int
        public let ratedReps: Int
        public let readyReps: Int
        public let medianSeconds: Double?
        public let lastDate: Date
        public var id: String { "\(track.rawValue)|\(topic)" }
        public var readyShare: Double { Double(readyReps) / Double(max(1, ratedReps)) }
    }

    public static func window(_ reps: [PrepRep]) -> Window {
        let rated = reps.filter { !$0.unrated }
        let timed = rated.filter { $0.mode == .timed && $0.seconds != nil }
        let sweMedium = timed.filter { $0.track == .swe && $0.difficulty == .medium }.compactMap(\.seconds)
        return Window(
            reps: reps.count,
            ratedReps: rated.count,
            interviewReady: rated.filter(\.isInterviewReady).count,
            clean: rated.filter(\.isClean).count,
            timed: timed.count,
            onPace: timed.filter { $0.onPace == true }.count,
            medianSWEMediumSeconds: median(sweMedium)
        )
    }

    public static func lastSevenDays(_ reps: [PrepRep], now: Date, calendar: Calendar = .current) -> (now: Window, before: Window) {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -6, to: today)!
        let prior = calendar.date(byAdding: .day, value: -7, to: start)!
        return (
            window(reps.filter { $0.date >= start }),
            window(reps.filter { $0.date >= prior && $0.date < start })
        )
    }

    public static func trackBalance(minutes: [ProblemDomain: Double], repsLast7: [PrepRep],
                                    config: PrepConfig, now: Date) -> [TrackShare] {
        let weights = config.normalizedWeights(now: now)
        let total = minutes.values.reduce(0, +)
        return ProblemDomain.allCases.map { track in
            let m = minutes[track] ?? 0
            let count = repsLast7.filter { $0.track == track && !$0.unrated }.count
            return TrackShare(track: track, minutes: m,
                              actualShare: total > 0 ? m / total : 0,
                              targetShare: weights[track] ?? 0,
                              ratedReps: count)
        }
    }

    public static func failureModes(_ reps: [PrepRep], days: Int = 30, now: Date, calendar: Calendar = .current) -> [FailureCount] {
        let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? .distantPast
        let counts = Dictionary(grouping: reps.filter { !$0.unrated && $0.date >= cutoff }.compactMap(\.failureMode), by: { $0 })
            .mapValues(\.count)
        return counts.map { FailureCount(mode: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.mode.rawValue) > ($1.count, $0.mode.rawValue) }
    }

    public static func redos(_ reps: [PrepRep]) -> [RedoRow] {
        let rated = reps.filter { !$0.unrated }
        return Dictionary(grouping: rated, by: \.itemID).values
            .filter { $0.count > 1 }
            .map { list in
                let sorted = list.sorted { $0.date < $1.date }
                let last = sorted.last!
                return RedoRow(itemID: last.itemID, title: last.title, track: last.track,
                               difficulty: last.difficulty, reps: sorted)
            }
            .sorted { ($0.reps.last!.date, $1.itemID) > ($1.reps.last!.date, $0.itemID) }
    }

    public static func topics(_ reps: [PrepRep], track: ProblemDomain) -> [TopicRow] {
        let rated = reps.filter { $0.track == track && !$0.unrated && !$0.topic.isEmpty }
        return Dictionary(grouping: rated, by: \.topic).map { topic, list in
            TopicRow(track: track, topic: topic,
                     uniqueItems: Set(list.map(\.itemID)).count,
                     ratedReps: list.count,
                     readyReps: list.filter(\.isInterviewReady).count,
                     medianSeconds: median(list.filter { $0.mode == .timed }.compactMap(\.seconds)),
                     lastDate: list.map(\.date).max()!)
        }
        .sorted { ($0.readyShare, $0.ratedReps, $0.topic) < ($1.readyShare, $1.ratedReps, $1.topic) }
    }

    public static func byDay(_ reps: [PrepRep], calendar: Calendar = .current) -> [(day: Date, reps: [PrepRep])] {
        Dictionary(grouping: reps) { calendar.startOfDay(for: $0.date) }
            .map { ($0.key, $0.value.sorted { $0.date > $1.date }) }
            .sorted { $0.0 > $1.0 }
    }

    public struct HabitsSummary: Equatable, Sendable {
        public struct WeekPoint: Equatable, Identifiable, Sendable {
            public var weekStart: Date
            public var logged: Int
            public var assertsRate: Double?
            public var zeroHintRate: Double?
            public var cleanComplexityRate: Double?
            public var coldRate: Double?
            public var id: Date { weekStart }
        }

        public var totalLogged: Int
        public var assertsLogged: Int
        public var assertsYes: Int
        public var hintLogged: Int
        public var zeroHintCount: Int
        public var avgHintLevel: Double?
        public var selfCaughtBugs: Int
        public var externalBugs: Int
        public var complexityLogged: Int
        public var complexityClean: Int
        public var coldUnassistedCount: Int
        public var aiAssistedCount: Int
        public var weekly: [WeekPoint]

        public var assertsRate: Double? { assertsLogged > 0 ? Double(assertsYes) / Double(assertsLogged) : nil }
        public var zeroHintRate: Double? { hintLogged > 0 ? Double(zeroHintCount) / Double(hintLogged) : nil }
        public var selfCaughtBugShare: Double? {
            let total = selfCaughtBugs + externalBugs
            return total > 0 ? Double(selfCaughtBugs) / Double(total) : nil
        }
        public var cleanComplexityRate: Double? { complexityLogged > 0 ? Double(complexityClean) / Double(complexityLogged) : nil }
        public var coldRate: Double? { totalLogged > 0 ? Double(coldUnassistedCount) / Double(totalLogged) : nil }
    }

    public static func habits(_ reps: [PrepRep], days: Int = 28, now: Date = Date(),
                              calendar: Calendar = .current) -> HabitsSummary {
        let cutoff = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) ?? .distantPast
        let scoped = reps.filter { !$0.unrated && $0.date >= cutoff }

        let aLogged = scoped.filter { $0.assertsFirst != nil }
        let aYes = aLogged.filter { $0.assertsFirst == true }.count
        let hLogged = scoped.filter { $0.hintLevel != nil || $0.usedHelp || $0.isAIAssisted }
        let zeroH = hLogged.filter { $0.effectiveHintLevel == 0 && !$0.usedHelp && !$0.isAIAssisted }.count
        let avgH = hLogged.isEmpty ? nil : Double(hLogged.reduce(0) { acc, r in
            let lvl = r.effectiveHintLevel > 0 ? r.effectiveHintLevel : ((r.usedHelp || r.isAIAssisted) ? 1 : 0)
            return acc + lvl
        }) / Double(hLogged.count)
        let selfB = scoped.reduce(0) { $0 + max(0, $1.selfCaughtBugs ?? 0) }
        let extB = scoped.reduce(0) { $0 + max(0, $1.externalBugs ?? 0) }
        let cLogged = scoped.filter { $0.statedComplexity != nil }
        let cClean = cLogged.filter { $0.statedComplexity == true }.count
        let coldCount = scoped.filter(\.isColdUnassisted).count
        let aiCount = scoped.filter(\.isAIAssisted).count

        let todayStart = calendar.startOfDay(for: now)
        var weekly: [HabitsSummary.WeekPoint] = []
        for w in (0..<4).reversed() {
            let end = calendar.date(byAdding: .day, value: -w * 7 + 1, to: todayStart)!
            let start = calendar.date(byAdding: .day, value: -7, to: end)!
            let slice = scoped.filter { $0.date >= start && $0.date < end }
            let sa = slice.filter { $0.assertsFirst != nil }
            let sh = slice.filter { $0.hintLevel != nil || $0.usedHelp || $0.isAIAssisted }
            let sc = slice.filter { $0.statedComplexity != nil }
            weekly.append(.init(
                weekStart: start,
                logged: slice.count,
                assertsRate: sa.isEmpty ? nil : Double(sa.filter { $0.assertsFirst == true }.count) / Double(sa.count),
                zeroHintRate: sh.isEmpty ? nil : Double(sh.filter { $0.effectiveHintLevel == 0 && !$0.usedHelp && !$0.isAIAssisted }.count) / Double(sh.count),
                cleanComplexityRate: sc.isEmpty ? nil : Double(sc.filter { $0.statedComplexity == true }.count) / Double(sc.count),
                coldRate: slice.isEmpty ? nil : Double(slice.filter(\.isColdUnassisted).count) / Double(slice.count)
            ))
        }

        return HabitsSummary(
            totalLogged: scoped.count,
            assertsLogged: aLogged.count,
            assertsYes: aYes,
            hintLogged: hLogged.count,
            zeroHintCount: zeroH,
            avgHintLevel: avgH,
            selfCaughtBugs: selfB,
            externalBugs: extB,
            complexityLogged: cLogged.count,
            complexityClean: cClean,
            coldUnassistedCount: coldCount,
            aiAssistedCount: aiCount,
            weekly: weekly
        )
    }

    static func median(_ xs: [Double]) -> Double? {
        let s = xs.sorted()
        guard !s.isEmpty else { return nil }
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}

// MARK: - Timed Mock Interviews & Starter Code

public struct PrepMockCheckpoint: Equatable, Identifiable, Sendable {
    public var minute: Int
    public var title: String
    public var detail: String
    public var id: Int { minute }

    public init(minute: Int, title: String, detail: String) {
        self.minute = minute; self.title = title; self.detail = detail
    }
}

public enum PrepMockPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case swe60 = "SWE 60m Final"
    case swe45 = "SWE Technical (45m)"
    case quant45 = "Quant Screen (45m)"
    case ml45 = "ML Coding + Theory (45m)"
    case mixed60 = "Quant + SWE Superday (60m)"

    public var id: String { rawValue }

    public var totalMinutes: Int {
        switch self {
        case .swe60, .mixed60: 60
        case .swe45, .quant45, .ml45: 45
        }
    }

    public var subtitle: String {
        switch self {
        case .swe60: "1 target-list problem + follow-ups · 5m/20m/45m checkpoints"
        case .swe45: "2 unseen SWE Mediums · strict clock, hints locked"
        case .quant45: "3 Quant probability & market-making problems · strict clock"
        case .ml45: "1 ML Coding from scratch + 2 ML Theory deep dives"
        case .mixed60: "1 SWE Medium + 2 Quant Classics + 1 ML Theory"
        }
    }

    public var primaryTrack: ProblemDomain {
        switch self {
        case .swe60, .swe45, .mixed60: .swe
        case .quant45: .quant
        case .ml45: .ml
        }
    }

    public var checkpoints: [PrepMockCheckpoint] {
        switch self {
        case .swe60:
            return [
                PrepMockCheckpoint(minute: 5, title: "Clarified & asserts typed?", detail: "Example + edge + hard-path asserts before coding"),
                PrepMockCheckpoint(minute: 20, title: "Is base code green?", detail: "Aim for a working tested base solution by min 20"),
                PrepMockCheckpoint(minute: 45, title: "Follow-up & O(__) clean?", detail: "Wrap follow-up code and state exact time/space complexity"),
            ]
        case .swe45:
            return [
                PrepMockCheckpoint(minute: 5, title: "Clarified & asserts typed?", detail: "Lock down edge cases before coding Q1"),
                PrepMockCheckpoint(minute: 22, title: "Move to Q2", detail: "Wrap Q1 and transition to second problem"),
            ]
        case .quant45, .ml45:
            return [
                PrepMockCheckpoint(minute: 20, title: "Midpoint pace check", detail: "Verify you're on schedule for remaining slots"),
            ]
        case .mixed60:
            return [
                PrepMockCheckpoint(minute: 20, title: "SWE slot done?", detail: "Transition cleanly to Quant + ML slots"),
                PrepMockCheckpoint(minute: 45, title: "Final 15 min", detail: "Wrap ML Theory + review edge cases"),
            ]
        }
    }
}

public struct PrepMockSlot: Codable, Equatable, Identifiable, Sendable {
    public var id: String { itemID }
    public var itemID: String
    public var title: String
    public var track: ProblemDomain
    public var format: PrepFormat
    public var difficulty: ProblemDifficulty
    public var allocatedMinutes: Int
    public var elapsedSeconds: Double
    public var completed: Bool
    public var rating: Confidence?
    public var failureMode: PrepFailureMode?

    public init(item: PrepItem, allocatedMinutes: Int) {
        self.itemID = item.id; self.title = item.title; self.track = item.track
        self.format = item.format; self.difficulty = item.difficulty
        self.allocatedMinutes = allocatedMinutes; self.elapsedSeconds = 0
        self.completed = false; self.rating = nil; self.failureMode = nil
    }
}

public struct PrepMockSession: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var preset: PrepMockPreset
    public var startedAt: Date
    public var finishedAt: Date?
    public var totalSeconds: Double
    public var activeIndex: Int
    public var slotStartedAt: Date
    public var slots: [PrepMockSlot]
    public var aiWindowSeconds: Double

    public init(id: UUID = UUID(), preset: PrepMockPreset, startedAt: Date = Date(),
                slots: [PrepMockSlot], aiWindowSeconds: Double = 0) {
        self.id = id; self.preset = preset; self.startedAt = startedAt; self.finishedAt = nil
        self.totalSeconds = Double(preset.totalMinutes * 60)
        self.activeIndex = 0; self.slotStartedAt = startedAt; self.slots = slots
        self.aiWindowSeconds = max(0, aiWindowSeconds)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        preset = try c.decode(PrepMockPreset.self, forKey: .preset)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        finishedAt = try c.decodeIfPresent(Date.self, forKey: .finishedAt)
        totalSeconds = try c.decode(Double.self, forKey: .totalSeconds)
        activeIndex = try c.decode(Int.self, forKey: .activeIndex)
        slotStartedAt = try c.decode(Date.self, forKey: .slotStartedAt)
        slots = try c.decode([PrepMockSlot].self, forKey: .slots)
        aiWindowSeconds = try c.decodeIfPresent(Double.self, forKey: .aiWindowSeconds) ?? 0
    }

    public var detectedAIAssist: Bool { aiWindowSeconds >= 10 }

    public func remainingTotal(at now: Date) -> TimeInterval {
        max(0, totalSeconds - now.timeIntervalSince(startedAt))
    }

    public func elapsedTotal(at now: Date) -> TimeInterval {
        max(0, now.timeIntervalSince(startedAt))
    }

    /// The next upcoming pacing checkpoint, or the most recently crossed one (within 90s).
    public func nextCheckpoint(at now: Date) -> PrepMockCheckpoint? {
        let mins = elapsedTotal(at: now) / 60.0
        return preset.checkpoints.first { Double($0.minute) > mins }
    }

    public func activeCheckpointAlert(at now: Date) -> PrepMockCheckpoint? {
        let secs = elapsedTotal(at: now)
        return preset.checkpoints.last { cp in
            let target = Double(cp.minute * 60)
            return secs >= target && secs <= target + 90
        }
    }

    public func currentSlotElapsed(at now: Date) -> TimeInterval {
        guard slots.indices.contains(activeIndex) else { return 0 }
        return slots[activeIndex].elapsedSeconds + max(0, now.timeIntervalSince(slotStartedAt))
    }

    public mutating func switchSlot(to index: Int, at now: Date) {
        guard slots.indices.contains(index), index != activeIndex else { return }
        if slots.indices.contains(activeIndex) {
            slots[activeIndex].elapsedSeconds += max(0, now.timeIntervalSince(slotStartedAt))
        }
        activeIndex = index
        slotStartedAt = now
    }

    public mutating func finish(at now: Date) {
        if slots.indices.contains(activeIndex) {
            slots[activeIndex].elapsedSeconds += max(0, now.timeIntervalSince(slotStartedAt))
        }
        finishedAt = now
    }
}

public enum PrepMockPlanner {
    public static func build(preset: PrepMockPreset, catalog: [PrepItem], solvedIDs: Set<String>,
                             dueQueue: [PrepScheduler.ReviewState],
                             targetList: PrepTargetList? = nil, reps: [PrepRep] = [],
                             seed: Int = 0) -> PrepMockSession {
        var used = Set<String>()
        let catalogByID = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        func pickFromTarget() -> PrepItem? {
            guard let targetList else { return nil }
            let states = PrepScheduler.allStates(reps)
            let ranked = PrepTargetPlanner.rankedQueue(
                list: targetList, catalogByID: catalogByID, reps: reps, states: states
            ).filter { !used.contains($0.item.id) }
            guard !ranked.isEmpty else { return nil }
            let chosen = ranked[abs(seed) % min(ranked.count, 5)].item
            used.insert(chosen.id)
            return chosen
        }

        func pick(track: ProblemDomain, format: PrepFormat? = nil, difficulty: ProblemDifficulty? = nil) -> PrepItem? {
            let candidates = catalog.filter { item in
                guard item.track == track, !used.contains(item.id), !item.lcPaidOnly else { return false }
                if let format, item.format != format { return false }
                if let difficulty, item.difficulty != difficulty { return false }
                return true
            }
            let unseen = candidates.filter { !solvedIDs.contains($0.id) }
            let pool = (unseen.isEmpty ? candidates : unseen).sorted { a, b in
                if a.frequency != b.frequency { return a.frequency > b.frequency }
                return a.id < b.id
            }
            guard !pool.isEmpty else { return nil }
            let chosen = pool[abs(seed) % min(pool.count, 12)]
            used.insert(chosen.id)
            return chosen
        }

        var slots: [PrepMockSlot] = []
        switch preset {
        case .swe60:
            if let a = pickFromTarget() ?? pick(track: .swe, format: .algorithm, difficulty: .medium) ?? pick(track: .swe) {
                slots.append(PrepMockSlot(item: a, allocatedMinutes: 60))
            }
        case .swe45:
            if let a = pickFromTarget() ?? pick(track: .swe, format: .algorithm, difficulty: .medium) ?? pick(track: .swe) {
                slots.append(PrepMockSlot(item: a, allocatedMinutes: 22))
            }
            if let b = pickFromTarget() ?? pick(track: .swe, format: .algorithm, difficulty: .medium) ?? pick(track: .swe, format: .practical) ?? pick(track: .swe) {
                slots.append(PrepMockSlot(item: b, allocatedMinutes: 23))
            }
        case .quant45:
            for _ in 0..<3 {
                if let q = pick(track: .quant) { slots.append(PrepMockSlot(item: q, allocatedMinutes: 15)) }
            }
        case .ml45:
            if let code = pick(track: .ml, format: .mlCoding) { slots.append(PrepMockSlot(item: code, allocatedMinutes: 25)) }
            for _ in 0..<2 {
                if let th = pick(track: .ml, format: .mlTheory) { slots.append(PrepMockSlot(item: th, allocatedMinutes: 10)) }
            }
        case .mixed60:
            if let s = pick(track: .swe, format: .algorithm, difficulty: .medium) ?? pick(track: .swe) {
                slots.append(PrepMockSlot(item: s, allocatedMinutes: 20))
            }
            for _ in 0..<2 {
                if let q = pick(track: .quant) { slots.append(PrepMockSlot(item: q, allocatedMinutes: 14)) }
            }
            if let m = pick(track: .ml, format: .mlTheory) ?? pick(track: .ml) {
                slots.append(PrepMockSlot(item: m, allocatedMinutes: 12))
            }
        }
        return PrepMockSession(preset: preset, slots: slots)
    }
}

public enum PrepStarterGenerator {
    public static func fileStem(for item: PrepItem) -> String {
        let base = item.lcSlug ?? item.title
        let slug = base.lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: "_", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return slug.isEmpty ? "prep_problem" : String(slug.prefix(48))
    }

    public static func fileName(for item: PrepItem) -> String {
        "\(fileStem(for: item)).py"
    }

    public static func freshFileName(for item: PrepItem, existingNames: Set<String>, date: Date = Date(),
                                     calendar: Calendar = .current) -> String {
        let stem = fileStem(for: item)
        let base = "\(stem).py"
        if !existingNames.contains(base) { return base }
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let stamp = String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
        let dated = "\(stem)_\(stamp).py"
        if !existingNames.contains(dated) { return dated }
        var n = 2
        while existingNames.contains("\(stem)_\(stamp)_\(n).py") { n += 1 }
        return "\(stem)_\(stamp)_\(n).py"
    }

    /// Generates a zero-spoiler blank coding file: never prints topic tags, personal study notes,
    /// or future follow-up hints so every timed rep feels like a real blind interview.
    public static func pythonStarter(for item: PrepItem, activeFollowUp: String? = nil,
                                     followUpMinutes: Int = 20) -> String {
        let cleanFollowUp = activeFollowUp?.trimmingCharacters(in: .whitespacesAndNewlines)
        let isFollowUp = !(cleanFollowUp?.isEmpty ?? true)
        let target = isFollowUp ? followUpMinutes : item.targetMinutes
        var metaLines: [String] = [
            isFollowUp
                ? "\(item.displayTitle) — Follow-up (Target: \(target)m)"
                : "\(item.displayTitle) (Target: \(target)m)"
        ]
        if let lc = item.leetCodeURL { metaLines.append("LeetCode: \(lc)") }
        else if !item.url.isEmpty { metaLines.append("Link: \(item.url)") }
        if let cleanFollowUp, !cleanFollowUp.isEmpty {
            metaLines.append("")
            metaLines.append("Follow-up:")
            metaLines.append(contentsOf: wrap(cleanFollowUp, width: 78))
        } else {
            let cleanPrompt = item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanPrompt.isEmpty {
                metaLines.append("")
                metaLines.append(cleanPrompt)
            }
        }
        let header = "\"\"\"\n" + metaLines.joined(separator: "\n") + "\n\"\"\"\n"

        switch item.format {
        case .mlCoding:
            return header + """

            import math
            import numpy as np

            try:
                import torch
                import torch.nn as nn
                import torch.nn.functional as F
            except ImportError:
                torch = None


            if __name__ == "__main__":
                # Write shape, gradient, and numerical edge-case asserts before coding.
                pass
            """
        case .algorithm, .practical, .csFundamentals, .probability, .mathDerivation, .quantModeling, .mlTheory:
            return header + """


            if __name__ == "__main__":
                # Write example, edge-case, and hard-path asserts before coding.
                pass
            """
        }
    }

    /// Plain-English follow-up comment block appended when pivoting an existing Round 1 file into Round 2.
    public static func followUpAppendix(prompt: String, targetMinutes: Int = 20) -> String {
        let clean = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return "" }
        let wrapped = wrap(clean, width: 76).map { "# \($0)" }.joined(separator: "\n")
        return "\n\n# --- Follow-up (Target: \(targetMinutes)m) ---\n\(wrapped)\n\n"
    }

    private static func wrap(_ text: String, width: Int) -> [String] {
        var result: [String] = []
        for para in text.components(separatedBy: .newlines) {
            let words = para.split(whereSeparator: { $0.isWhitespace }).map(String.init)
            if words.isEmpty {
                result.append("")
                continue
            }
            var line = ""
            for word in words {
                if line.isEmpty {
                    line = word
                } else if line.count + 1 + word.count <= width {
                    line += " " + word
                } else {
                    result.append(line)
                    line = word
                }
            }
            if !line.isEmpty { result.append(line) }
        }
        return result
    }
}

/// Compact mobile-synced summary (`prep.mobileSummary.v1` in iCloud KVS) so FocusPad
/// shows today's prep progress, due redos, and upcoming interview without needing the 3.6k LC JSON.
public struct PrepMobileSummary: Codable, Equatable, Sendable {
    public static let kvsKey = "prep.mobileSummary.v1"

    public struct DueCard: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String
        public var track: ProblemDomain
        public var topic: String
        public var prompt: String
        public var hints: [String]
        public var answer: String
        public var dueAt: Date

        public init(id: String, title: String, track: ProblemDomain, topic: String,
                    prompt: String, hints: [String], answer: String, dueAt: Date) {
            self.id = id; self.title = title; self.track = track; self.topic = topic
            self.prompt = prompt; self.hints = hints; self.answer = answer; self.dueAt = dueAt
        }
    }

    public var updatedAt: Date
    public var todayMinutes: Double
    public var dailyTargetMinutes: Int
    public var weekReps: Int
    public var readyShare: Double?
    public var upcomingTitle: String?
    public var upcomingDate: Date?
    public var dueCards: [DueCard]

    public init(updatedAt: Date = Date(), todayMinutes: Double = 0, dailyTargetMinutes: Int = 90,
                weekReps: Int = 0, readyShare: Double? = nil, upcomingTitle: String? = nil,
                upcomingDate: Date? = nil, dueCards: [DueCard] = []) {
        self.updatedAt = updatedAt; self.todayMinutes = todayMinutes
        self.dailyTargetMinutes = dailyTargetMinutes; self.weekReps = weekReps
        self.readyShare = readyShare; self.upcomingTitle = upcomingTitle
        self.upcomingDate = upcomingDate; self.dueCards = dueCards
    }
}

/// Builds a skill-targeted, zero-spoiler prompt so any Quant, ML, Systems, or SWE card
/// in Focus can launch straight into the matching `focus-coach` agent interviewer skill
/// and auto-log back to Focus via `focus_log_prep_rep`.
public enum PrepAgentPrompt {
    public struct Built: Equatable, Sendable {
        public var skill: String
        public var prompt: String
    }

    public static func skill(for item: PrepItem) -> String {
        switch item.track {
        case .quant:
            switch item.format {
            case .mathDerivation, .quantModeling:
                return "quant-research-math"
            default:
                return "jane-street-quant"
            }
        case .ml:
            return "frontier-ml-loop"
        case .swe:
            return "cs-systems-grill"
        }
    }

    public static func build(item: PrepItem, reps: [PrepRep] = [],
                             targetNote: String? = nil, followUp: String? = nil) -> Built {
        let sk = skill(for: item)
        var lines: [String] = []
        lines.append("Run a strict zero-spoiler interview grill using the `\(sk)` skill for Focus item `\(item.id)`.")
        lines.append("Item: \(item.displayTitle) (\(item.track.rawValue) · \(item.format.rawValue) · \(item.topic) · \(item.difficulty.rawValue), target \(item.targetMinutes)m).")
        let cleanPrompt = item.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanPrompt.isEmpty {
            lines.append("Prompt:\n\(String(cleanPrompt.prefix(600)))")
        }
        if let note = targetNote?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty {
            lines.append("Company target context: \(note)")
        }
        if let fu = followUp?.trimmingCharacters(in: .whitespacesAndNewlines), !fu.isEmpty {
            lines.append("Follow-up to test after the base solution: \(fu)")
        }
        let recent = reps.filter { $0.itemID == item.id && !$0.unrated }.sorted { $0.date > $1.date }.prefix(3)
        if !recent.isEmpty {
            let summary = recent.map { r -> String in
                var parts = [r.rating.rawValue]
                if r.mode == .explore { parts.append("deep dive") }
                if let s = r.seconds { parts.append(PrepClock.format(s)) }
                if let fm = r.failureMode { parts.append(fm.rawValue) }
                if !r.approaches.isEmpty { parts.append(r.approaches.joined(separator: ", ")) }
                return parts.joined(separator: " · ")
            }.joined(separator: " | ")
            lines.append("Past reps: \(summary)")
        }
        lines.append("Rules: Ask one crisp step at a time, give zero spoilers unless I explicitly ask for a hint, push back on hand-waving/edge cases, and when we finish call `focus_log_prep_rep` for `\(item.id)` with my real rating, hints, failure mode, and takeaway.")
        return Built(skill: sk, prompt: lines.joined(separator: "\n\n"))
    }
}

/// Pure matcher turning today's screen spans / URL observations into catalog-matched
/// "worked on today, not logged yet" candidates so users always know what Focus saw.
public enum PrepScreenActivity {
    public struct Observation: Equatable, Sendable {
        public var app: String
        public var title: String
        public var durationSeconds: Double
        public var lastSeen: Date
        public var active: Bool
        public var slug: String?

        public init(app: String, title: String, durationSeconds: Double, lastSeen: Date,
                    active: Bool = true, slug: String? = nil) {
            self.app = app
            self.title = title
            self.durationSeconds = max(0, durationSeconds)
            self.lastSeen = lastSeen
            self.active = active
            self.slug = slug
        }
    }

    public struct DetectedProblem: Equatable, Identifiable, Sendable {
        public var id: String { item.id }
        public var item: PrepItem
        public var activeSeconds: Double
        public var lastSeen: Date
        public var sourceHint: String

        public var activeMinutes: Int { max(1, Int((activeSeconds / 60).rounded())) }

        public init(item: PrepItem, activeSeconds: Double, lastSeen: Date, sourceHint: String) {
            self.item = item
            self.activeSeconds = activeSeconds
            self.lastSeen = lastSeen
            self.sourceHint = sourceHint
        }
    }

    public static func detectUnlogged(observations: [Observation],
                                      catalog: [PrepItem],
                                      loggedTodayIDs: Set<String>,
                                      pendingSyncSlugs: Set<String> = [],
                                      dismissedIDs: Set<String> = [],
                                      minSeconds: Double = 60) -> [DetectedProblem] {
        var bySlug: [String: PrepItem] = [:]
        var byNumber: [Int: PrepItem] = [:]
        var byNormTitle: [String: PrepItem] = [:]

        for item in catalog {
            if let s = item.lcSlug, !s.isEmpty { bySlug[s.lowercased()] = item }
            if let n = item.lcNumber { byNumber[n] = item }
            let nt = normalizeTitle(item.title)
            if !nt.isEmpty, byNormTitle[nt] == nil { byNormTitle[nt] = item }
        }

        struct Acc {
            let item: PrepItem
            var seconds: Double
            var lastSeen: Date
            var sources: Set<String>
        }

        var grouped: [String: Acc] = [:]
        for obs in observations where obs.active && obs.durationSeconds > 0 {
            guard let item = matchItem(obs: obs, bySlug: bySlug, byNumber: byNumber, byNormTitle: byNormTitle) else { continue }
            guard !loggedTodayIDs.contains(item.id),
                  !dismissedIDs.contains(item.id) else { continue }
            if let slug = item.lcSlug?.lowercased(), pendingSyncSlugs.contains(slug) { continue }

            let src = friendlySource(app: obs.app, title: obs.title)
            if var existing = grouped[item.id] {
                existing.seconds += obs.durationSeconds
                if obs.lastSeen > existing.lastSeen { existing.lastSeen = obs.lastSeen }
                existing.sources.insert(src)
                grouped[item.id] = existing
            } else {
                grouped[item.id] = Acc(item: item, seconds: obs.durationSeconds, lastSeen: obs.lastSeen, sources: [src])
            }
        }

        return grouped.values
            .filter { $0.seconds >= minSeconds }
            .map { acc in
                DetectedProblem(
                    item: acc.item,
                    activeSeconds: acc.seconds,
                    lastSeen: acc.lastSeen,
                    sourceHint: acc.sources.sorted().joined(separator: " + ")
                )
            }
            .sorted { a, b in
                if abs(a.lastSeen.timeIntervalSince(b.lastSeen)) > 30 { return a.lastSeen > b.lastSeen }
                return a.activeSeconds > b.activeSeconds
            }
    }

    public static func matchItem(obs: Observation,
                                 bySlug: [String: PrepItem],
                                 byNumber: [Int: PrepItem],
                                 byNormTitle: [String: PrepItem]) -> PrepItem? {
        if let rawSlug = obs.slug?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawSlug.isEmpty {
            if let hit = bySlug[rawSlug] { return hit }
        }

        let rawTitle = obs.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawTitle.isEmpty else { return nil }
        let lower = rawTitle.lowercased()

        // 1. VS Code / Cursor / Zed focus-prep scratch files: "video_stitching_2026-11-25.py — focus-prep"
        if lower.contains("focus-prep") || lower.contains(".py") {
            if let pyRange = lower.range(of: ".py") {
                let prefix = String(lower[..<pyRange.lowerBound])
                let fileName = prefix.split(whereSeparator: { $0 == "/" || $0 == " " || $0 == "—" || $0 == "–" }).last.map(String.init) ?? prefix
                let stripped = fileName.replacingOccurrences(of: #"_\d{4}-\d{2}-\d{2}(?:_\d+)?$"#, with: "", options: .regularExpression)
                let slug = stripped.replacingOccurrences(of: "_", with: "-")
                if let hit = bySlug[slug] { return hit }
                if let hit = byNormTitle[normalizeTitle(stripped.replacingOccurrences(of: "_", with: " "))] { return hit }
            }
        }

        // 2. Browser problem pages: "Video Stitching - LeetCode", "1024. Video Stitching - LeetCode", "… - NeetCode"
        let isLeetOrNeet = lower.contains("leetcode") || lower.contains("neetcode")
        guard isLeetOrNeet else { return nil }

        var candidate = rawTitle
        // Strip leading unread/tab counts like "(2) "
        candidate = candidate.replacingOccurrences(of: #"^\(\d+\)\s*"#, with: "", options: .regularExpression)
        // Strip trailing site suffixes
        for sep in [" - LeetCode", " – LeetCode", " | LeetCode", " - NeetCode", " – NeetCode", " | NeetCode"] {
            if let r = candidate.range(of: sep, options: [.caseInsensitive, .backwards]) {
                candidate = String(candidate[..<r.lowerBound])
                break
            }
        }
        candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }

        let genericPages: Set<String> = [
            "leetcode", "problems", "problemset", "explore", "contest", "discuss",
            "submissions", "study plan", "profile", "home", "neetcode", "practice", "roadmap"
        ]
        if genericPages.contains(candidate.lowercased()) { return nil }

        // Check leading LC problem number like "1024. Video Stitching"
        if let m = candidate.range(of: #"^(\d{1,4})\.\s*"#, options: .regularExpression) {
            let numStr = candidate[m].filter(\.isNumber)
            if let num = Int(numStr), let hit = byNumber[num] { return hit }
            candidate = String(candidate[m.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let norm = normalizeTitle(candidate)
        if let hit = byNormTitle[norm] { return hit }
        let slugGuess = norm.replacingOccurrences(of: " ", with: "-")
        if let hit = bySlug[slugGuess] { return hit }
        return nil
    }

    private static func normalizeTitle(_ s: String) -> String {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    private static func friendlySource(app: String, title: String) -> String {
        let a = app.lowercased()
        if a.contains("code") || a.contains("cursor") || a.contains("zed") || title.lowercased().contains(".py") {
            return "VS Code"
        }
        if a.contains("chrome") || a.contains("safari") || a.contains("arc") || a.contains("firefox") {
            return "Browser"
        }
        return app.isEmpty ? "Screen" : app
    }
}
