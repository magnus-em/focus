import Foundation

// MARK: - Privacy Tiers & Presence

/// Progressive per-Pod privacy ceiling enforced at the local edge before any
/// byte leaves the Mac, and again by the Pod Durable Object on fanout.
public enum SocialPrivacyTier: Int, Codable, CaseIterable, Comparable, Identifiable, Sendable {
    /// Status (focusing / break / idle / rest) + Focus & Deep ring % only.
    case pulse = 0
    /// Adds bucket/category name, semantic color, verified badge, elapsed & unbroken flame.
    case category = 1
    /// Adds sanitized short headline (<= 60 chars) and compressed 24h colored Day Ribbon.
    case story = 2
    /// Accountability Pact ("Brother Mode"): adds live amber Drifting flicker (>90s) + Eyes Back nudges.
    case pact = 3

    public var id: Int { rawValue }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    public var title: String {
        switch self {
        case .pulse: "Rings & Pulse"
        case .category: "Category & Flame"
        case .story: "Day Ribbon & Story"
        case .pact: "Accountability Pact"
        }
    }

    public var summary: String {
        switch self {
        case .pulse: "Only live status and Focus/Deep ring percentages."
        case .category: "Adds active category, verified badge, and unbroken flame."
        case .story: "Adds compressed 24-hour colored day strip and optional short note."
        case .pact: "Adds live drift flicker (never naming the app) and Eyes Back nudges."
        }
    }
}

public enum SocialPresenceStatus: String, Codable, Equatable, Sendable {
    case focusing
    case onBreak
    case scheduled
    case wellbeing
    case drifting
    case idle
    case restDay
    case ghost
    case offline
}

public enum SocialVerification: String, Codable, Equatable, Sendable {
    /// Active input + on-device screen classification confirmed focus work.
    case verifiedDesk
    /// Paper, whiteboard, or companion mobile timer (honestly distinguished, never punished).
    case offScreen
    /// Screen verification disabled.
    case manualTimer

    public var badgeLabel: String {
        switch self {
        case .verifiedDesk: "Verified"
        case .offScreen: "Off-screen"
        case .manualTimer: "Timer"
        }
    }
}

public struct SocialPresence: Codable, Equatable, Identifiable, Sendable {
    public var id: String { userId }
    public var userId: String
    public var displayName: String
    public var monogram: String
    public var status: SocialPresenceStatus
    public var verification: SocialVerification
    /// Semantic color token ("blue" | "orange" | "purple" | "cyan" | "soft").
    public var colorToken: String
    public var categoryLabel: String?
    public var headline: String?
    public var blockStartedAt: Date?
    public var blockTargetEndAt: Date?
    public var unbrokenStreakStartedAt: Date?
    public var todayVerifiedMinutes: Int
    public var todayTotalFocusMinutes: Int
    public var dailyGoalMinutes: Int
    public var longestStretchMinutes: Int
    public var deepTargetMinutes: Int
    public var activeCoopID: UUID?
    public var friendStreakDays: Int
    public var pactEnabled: Bool
    public var seq: UInt64
    public var sentAt: Date

    public init(
        userId: String,
        displayName: String,
        monogram: String? = nil,
        status: SocialPresenceStatus = .idle,
        verification: SocialVerification = .verifiedDesk,
        colorToken: String = "blue",
        categoryLabel: String? = nil,
        headline: String? = nil,
        blockStartedAt: Date? = nil,
        blockTargetEndAt: Date? = nil,
        unbrokenStreakStartedAt: Date? = nil,
        todayVerifiedMinutes: Int = 0,
        todayTotalFocusMinutes: Int = 0,
        dailyGoalMinutes: Int = 240,
        longestStretchMinutes: Int = 0,
        deepTargetMinutes: Int = 45,
        activeCoopID: UUID? = nil,
        friendStreakDays: Int = 0,
        pactEnabled: Bool = false,
        seq: UInt64 = 0,
        sentAt: Date = Date()
    ) {
        self.userId = userId
        self.displayName = displayName
        self.monogram = monogram ?? SocialPresence.makeMonogram(displayName)
        self.status = status
        self.verification = verification
        self.colorToken = colorToken
        self.categoryLabel = categoryLabel
        self.headline = headline
        self.blockStartedAt = blockStartedAt
        self.blockTargetEndAt = blockTargetEndAt
        self.unbrokenStreakStartedAt = unbrokenStreakStartedAt
        self.todayVerifiedMinutes = max(0, todayVerifiedMinutes)
        self.todayTotalFocusMinutes = max(0, todayTotalFocusMinutes)
        self.dailyGoalMinutes = max(1, dailyGoalMinutes)
        self.longestStretchMinutes = max(0, longestStretchMinutes)
        self.deepTargetMinutes = max(15, deepTargetMinutes)
        self.activeCoopID = activeCoopID
        self.friendStreakDays = max(0, friendStreakDays)
        self.pactEnabled = pactEnabled
        self.seq = seq
        self.sentAt = sentAt
    }

    public static func makeMonogram(_ name: String) -> String {
        let parts = name.split(whereSeparator: { $0.isWhitespace })
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2)).uppercased()
    }

    public var isLiveFocusing: Bool { status == .focusing || status == .drifting }

    public var focusRingProgress: Double {
        Double(todayVerifiedMinutes) / Double(max(60, dailyGoalMinutes))
    }

    public var deepRingProgress: Double {
        Double(longestStretchMinutes) / Double(max(15, deepTargetMinutes))
    }

    public func elapsedSeconds(at now: Date) -> Int {
        guard isLiveFocusing || status == .onBreak || status == .scheduled,
              let start = blockStartedAt else { return 0 }
        return max(0, Int(now.timeIntervalSince(start)))
    }

    public func liveStreakSeconds(at now: Date) -> Int {
        guard status == .focusing, let start = unbrokenStreakStartedAt else { return 0 }
        return max(0, Int(now.timeIntervalSince(start)))
    }
}

// MARK: - Compressed 24h Day Ribbon

/// Privacy-sanitized, RLE-compressed 24h day strip (~1–2 KB) powering 2-up
/// day comparison, daily crowns, and weekly wager adjudication.
public struct SocialDayRibbon: Codable, Equatable, Identifiable, Sendable {
    public struct Segment: Codable, Equatable, Sendable {
        /// Minutes elapsed since local 4 AM rollover (0...1440).
        public var startMin: Int
        public var endMin: Int
        /// "deepWork" | "scheduled" | "wellbeing" | "break"
        public var kind: String
        /// Category name (e.g. "Coding", "Math", "Break"), redacted to nil below Tier 1.
        public var category: String?
        public var colorToken: String
        public var verified: Bool
        public var edited: Bool

        public init(startMin: Int, endMin: Int, kind: String, category: String? = nil, colorToken: String, verified: Bool, edited: Bool = false) {
            self.startMin = max(0, min(1440, startMin))
            self.endMin = max(self.startMin, min(1440, endMin))
            self.kind = kind
            self.category = category
            self.colorToken = colorToken
            self.verified = verified
            self.edited = edited
        }

        public var durationMinutes: Int { max(0, endMin - startMin) }
    }

    public struct CategorySummary: Equatable, Identifiable, Sendable {
        public var id: String { category }
        public var category: String
        public var colorToken: String
        public var minutes: Int

        public init(category: String, colorToken: String, minutes: Int) {
            self.category = category
            self.colorToken = colorToken
            self.minutes = minutes
        }
    }

    public var categoryTotals: [CategorySummary] {
        var minutesByCat: [String: (mins: Int, token: String)] = [:]
        for seg in segments where seg.kind == "deepWork" && seg.durationMinutes > 0 {
            let trimmed = seg.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name: String = !trimmed.isEmpty ? trimmed : Self.fallbackCategoryName(for: seg.colorToken)
            let prev = minutesByCat[name]
            minutesByCat[name] = ((prev?.mins ?? 0) + seg.durationMinutes, prev?.token ?? seg.colorToken)
        }
        return minutesByCat
            .map { CategorySummary(category: $0.key, colorToken: $0.value.token, minutes: $0.value.mins) }
            .sorted { a, b in a.minutes != b.minutes ? a.minutes > b.minutes : a.category < b.category }
    }

    public var focusBlockStats: (count: Int, averageMinutes: Int) {
        let focusSegs = segments.filter { $0.kind == "deepWork" && $0.durationMinutes > 0 }.sorted { $0.startMin < $1.startMin }
        guard !focusSegs.isEmpty else { return (0, 0) }
        var blocks: [(start: Int, end: Int)] = []
        for seg in focusSegs {
            if let last = blocks.last, seg.startMin - last.end <= 5 {
                blocks[blocks.count - 1].end = max(last.end, seg.endMin)
            } else {
                blocks.append((seg.startMin, seg.endMin))
            }
        }
        let total = blocks.reduce(0) { $0 + max(0, $1.end - $1.start) }
        return (blocks.count, Int((Double(total) / Double(blocks.count)).rounded()))
    }

    public var lastFocusSegment: Segment? {
        segments.filter { $0.kind == "deepWork" && $0.durationMinutes > 0 }.max(by: { $0.endMin < $1.endMin })
    }

    public var startMinutesAfter4AM: Int? {
        firstVerifiedFocusMin ?? segments.filter { $0.kind == "deepWork" && $0.durationMinutes > 0 }.map(\.startMin).min()
    }

    public static func formatRolloverMinute(_ minute: Int) -> String {
        let clamped = max(0, min(1440, minute))
        let totalMins = (4 * 60 + clamped) % (24 * 60)
        let h24 = totalMins / 60
        let m = totalMins % 60
        let suffix = h24 < 12 ? "a" : "p"
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return m == 0 ? "\(h12)\(suffix)" : String(format: "%d:%02d%@", h12, m, suffix)
    }

    public static func fallbackCategoryName(for colorToken: String) -> String {
        switch colorToken {
        case "blue": "Deep Work"
        case "orange": "Career"
        case "purple": "Learning"
        case "cyan": "Wellbeing"
        default: "Focus"
        }
    }

    public var id: String { "\(userId)|\(localDayKey)" }
    public var userId: String
    public var displayName: String
    public var localDayKey: String
    public var timezoneId: String
    public var verifiedFocusMinutes: Int
    public var totalFocusMinutes: Int
    public var dailyGoalMinutes: Int
    public var longestUnbrokenMinutes: Int
    public var deepTargetMinutes: Int
    public var distractionsPerFocusHour: Double?
    /// Minutes after local 4 AM when the first verified >= 15m block started.
    public var firstVerifiedFocusMin: Int?
    public var coopVerifiedMinutes: Int
    public var cleanDuoCount: Int
    public var restDay: Bool
    public var headline: String?
    public var segments: [Segment]
    public var updatedAt: Date

    public init(
        userId: String,
        displayName: String,
        localDayKey: String,
        timezoneId: String = TimeZone.current.identifier,
        verifiedFocusMinutes: Int,
        totalFocusMinutes: Int,
        dailyGoalMinutes: Int,
        longestUnbrokenMinutes: Int,
        deepTargetMinutes: Int = 45,
        distractionsPerFocusHour: Double? = nil,
        firstVerifiedFocusMin: Int? = nil,
        coopVerifiedMinutes: Int = 0,
        cleanDuoCount: Int = 0,
        restDay: Bool = false,
        headline: String? = nil,
        segments: [Segment] = [],
        updatedAt: Date = Date()
    ) {
        self.userId = userId
        self.displayName = displayName
        self.localDayKey = localDayKey
        self.timezoneId = timezoneId
        self.verifiedFocusMinutes = max(0, verifiedFocusMinutes)
        self.totalFocusMinutes = max(0, totalFocusMinutes)
        self.dailyGoalMinutes = max(60, dailyGoalMinutes)
        self.longestUnbrokenMinutes = max(0, longestUnbrokenMinutes)
        self.deepTargetMinutes = max(15, deepTargetMinutes)
        self.distractionsPerFocusHour = distractionsPerFocusHour
        self.firstVerifiedFocusMin = firstVerifiedFocusMin
        self.coopVerifiedMinutes = max(0, coopVerifiedMinutes)
        self.cleanDuoCount = max(0, cleanDuoCount)
        self.restDay = restDay
        self.headline = headline
        self.segments = segments
        self.updatedAt = updatedAt
    }
}

// MARK: - Co-Op Synced Sprints & Reward Mailbox

public struct SocialCoopSession: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, Sendable {
        case active, completed, cancelled
    }

    public var id: UUID
    public var podId: String
    public var creatorId: String
    public var participantIds: [String]
    public var startedAt: Date
    public var endsAt: Date
    public var sharedFlameStartedAt: Date
    public var flameBrokenAt: Date?
    public var flameBrokenBy: String?
    public var status: Status

    public init(
        id: UUID = UUID(),
        podId: String,
        creatorId: String,
        participantIds: [String],
        startedAt: Date,
        endsAt: Date,
        sharedFlameStartedAt: Date? = nil,
        flameBrokenAt: Date? = nil,
        flameBrokenBy: String? = nil,
        status: Status = .active
    ) {
        self.id = id
        self.podId = podId
        self.creatorId = creatorId
        self.participantIds = participantIds
        self.startedAt = startedAt
        self.endsAt = endsAt
        self.sharedFlameStartedAt = sharedFlameStartedAt ?? startedAt
        self.flameBrokenAt = flameBrokenAt
        self.flameBrokenBy = flameBrokenBy
        self.status = status
    }

    public var isFlameIntact: Bool { flameBrokenAt == nil }

    public func remainingSeconds(at now: Date) -> Int {
        max(0, Int(endsAt.timeIntervalSince(now)))
    }

    public func sharedFlameSeconds(at now: Date) -> Int {
        let end = flameBrokenAt ?? min(now, endsAt)
        return max(0, Int(end.timeIntervalSince(sharedFlameStartedAt)))
    }

    public func isCleanDuo(at now: Date) -> Bool {
        status == .completed || (now >= endsAt && isFlameIntact && participantIds.count >= 2)
    }
}

public struct SocialRewardEvent: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case cheer
        case overtake
        case ringClosed
        case coopCompleted
        case deskTap
        case eyesBack
        case wagerResult
    }

    public var id: UUID
    public var kind: Kind
    public var fromUserId: String
    public var fromName: String
    public var emoji: String?
    public var message: String
    public var createdAt: Date
    public var read: Bool

    public init(
        id: UUID = UUID(),
        kind: Kind,
        fromUserId: String,
        fromName: String,
        emoji: String? = nil,
        message: String,
        createdAt: Date = Date(),
        read: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.fromUserId = fromUserId
        self.fromName = fromName
        self.emoji = emoji
        self.message = message
        self.createdAt = createdAt
        self.read = read
    }
}

/// Holds social rewards silently during active focus blocks and releases them
/// in one batch when the block ends ("addictive toward the work, never the app").
public struct SocialRewardMailbox: Codable, Equatable, Sendable {
    public var queuedDuringFocus: [SocialRewardEvent]
    public var delivered: [SocialRewardEvent]

    public init(queuedDuringFocus: [SocialRewardEvent] = [], delivered: [SocialRewardEvent] = []) {
        self.queuedDuringFocus = queuedDuringFocus
        self.delivered = delivered
    }

    public mutating func receive(_ event: SocialRewardEvent, isFocusing: Bool) {
        // Explicit opt-in Eyes Back nudges break through when the user is already drifting.
        if !isFocusing || event.kind == .eyesBack {
            delivered.insert(event, at: 0)
            if delivered.count > 60 { delivered = Array(delivered.prefix(60)) }
        } else {
            queuedDuringFocus.append(event)
        }
    }

    @discardableResult
    public mutating func unlockOnBlockEnd() -> [SocialRewardEvent] {
        guard !queuedDuringFocus.isEmpty else { return [] }
        let unlocked = queuedDuringFocus
        queuedDuringFocus.removeAll()
        delivered.insert(contentsOf: unlocked.reversed(), at: 0)
        if delivered.count > 60 { delivered = Array(delivered.prefix(60)) }
        return unlocked
    }

    public mutating func markAllRead() {
        for i in delivered.indices { delivered[i].read = true }
    }

    public var unreadCount: Int {
        delivered.filter { !$0.read }.count
    }
}

// MARK: - Pod, Competitions, Boss Fight & Crowns

public enum SocialPodStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case calm = "Calm"
    case competitive = "Competitive"
    case brotherPact = "Brother Pact"

    public var id: String { rawValue }
}

public struct SocialWager: Codable, Equatable, Identifiable, Sendable {
    public enum Metric: String, Codable, CaseIterable, Identifiable, Sendable {
        case points = "Weekly Points"
        case ringDays = "Days Closing Focus Ring"
        case deepestStretch = "Longest Unbroken Stretch"
        case ironFocus = "Fewest Distractions / Hour"

        public var id: String { rawValue }
    }

    public var id: UUID
    public var podId: String
    public var title: String
    public var metric: Metric
    public var stakeText: String
    public var startsAt: Date
    public var endsAt: Date
    public var participantIds: [String]
    /// Goals locked at wager start so nobody lowers their goal mid-week.
    public var lockedGoalMinutesByUser: [String: Int]
    public var scoresByUser: [String: Int]
    public var winnerUserId: String?

    public init(
        id: UUID = UUID(),
        podId: String,
        title: String,
        metric: Metric = .points,
        stakeText: String = "Loser buys coffee",
        startsAt: Date,
        endsAt: Date,
        participantIds: [String],
        lockedGoalMinutesByUser: [String: Int] = [:],
        scoresByUser: [String: Int] = [:],
        winnerUserId: String? = nil
    ) {
        self.id = id
        self.podId = podId
        self.title = title
        self.metric = metric
        self.stakeText = stakeText
        self.startsAt = startsAt
        self.endsAt = endsAt
        self.participantIds = participantIds
        self.lockedGoalMinutesByUser = lockedGoalMinutesByUser
        self.scoresByUser = scoresByUser
        self.winnerUserId = winnerUserId
    }
}

public struct SocialWeeklyPodGoal: Codable, Equatable, Sendable {
    public var weekLabel: String
    public var targetMinutes: Int
    public var completedMinutes: Int
    public var minutesByUser: [String: Int]

    public init(weekLabel: String, targetMinutes: Int, completedMinutes: Int, minutesByUser: [String: Int] = [:]) {
        self.weekLabel = weekLabel
        self.targetMinutes = max(60, targetMinutes)
        self.completedMinutes = max(0, completedMinutes)
        self.minutesByUser = minutesByUser
    }

    public var remainingMinutes: Int { max(0, targetMinutes - completedMinutes) }
    public var progress: Double { min(1.0, Double(completedMinutes) / Double(max(1, targetMinutes))) }
    public var isMet: Bool { completedMinutes >= targetMinutes }
}

public struct SocialCrown: Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case ringLeader = "Ring Leader"
        case deepestDiver = "Deepest Diver"
        case ironFocus = "Iron Focus"
        case earlyBird = "Early Bird"

        public var symbol: String {
            switch self {
            case .ringLeader: "circle.inset.filled"
            case .deepestDiver: "flame.fill"
            case .ironFocus: "shield.checkered"
            case .earlyBird: "sunrise.fill"
            }
        }
    }

    public var id: String { kind.rawValue }
    public var kind: Kind
    public var winnerUserId: String
    public var winnerName: String
    public var metricText: String
}

public struct SocialDailyConsistency: Codable, Equatable, Identifiable, Sendable {
    public var id: String { dayKey }
    public var dayKey: String
    public var verifiedMinutes: Int
    public var goalMinutes: Int
    public var restDay: Bool

    public init(dayKey: String, verifiedMinutes: Int, goalMinutes: Int, restDay: Bool = false) {
        self.dayKey = dayKey
        self.verifiedMinutes = max(0, verifiedMinutes)
        self.goalMinutes = max(60, goalMinutes)
        self.restDay = restDay
    }

    public var progress: Double {
        Double(verifiedMinutes) / Double(max(60, goalMinutes))
    }

    public var metGoal: Bool {
        verifiedMinutes >= max(60, goalMinutes)
    }
}

public struct SocialPod: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var inviteCode: String
    public var style: SocialPodStyle
    public var myPrivacyTier: SocialPrivacyTier
    public var myPactOptIn: Bool
    public var members: [SocialPresence]
    public var todayRibbons: [SocialDayRibbon]
    public var yesterdayRibbons: [SocialDayRibbon]
    public var weeklyHistoryByUser: [String: [SocialDailyConsistency]]
    public var activeCoop: SocialCoopSession?
    public var weeklyGoal: SocialWeeklyPodGoal?
    public var wagers: [SocialWager]
    public var isLocalPreview: Bool
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString.lowercased(),
        name: String,
        inviteCode: String,
        style: SocialPodStyle = .brotherPact,
        myPrivacyTier: SocialPrivacyTier = .story,
        myPactOptIn: Bool = false,
        members: [SocialPresence] = [],
        todayRibbons: [SocialDayRibbon] = [],
        yesterdayRibbons: [SocialDayRibbon] = [],
        weeklyHistoryByUser: [String: [SocialDailyConsistency]] = [:],
        activeCoop: SocialCoopSession? = nil,
        weeklyGoal: SocialWeeklyPodGoal? = nil,
        wagers: [SocialWager] = [],
        isLocalPreview: Bool = false,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.inviteCode = inviteCode
        self.style = style
        self.myPrivacyTier = myPrivacyTier
        self.myPactOptIn = myPactOptIn
        self.members = members
        self.todayRibbons = todayRibbons
        self.yesterdayRibbons = yesterdayRibbons
        self.weeklyHistoryByUser = weeklyHistoryByUser
        self.activeCoop = activeCoop
        self.weeklyGoal = weeklyGoal
        self.wagers = wagers
        self.isLocalPreview = isLocalPreview
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, inviteCode, style, myPrivacyTier, myPactOptIn, members, todayRibbons,
             yesterdayRibbons, weeklyHistoryByUser, activeCoop, weeklyGoal, wagers, isLocalPreview, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        inviteCode = try c.decode(String.self, forKey: .inviteCode)
        style = try c.decodeIfPresent(SocialPodStyle.self, forKey: .style) ?? .brotherPact
        myPrivacyTier = try c.decodeIfPresent(SocialPrivacyTier.self, forKey: .myPrivacyTier) ?? .story
        myPactOptIn = try c.decodeIfPresent(Bool.self, forKey: .myPactOptIn) ?? false
        members = try c.decodeIfPresent([SocialPresence].self, forKey: .members) ?? []
        todayRibbons = try c.decodeIfPresent([SocialDayRibbon].self, forKey: .todayRibbons) ?? []
        yesterdayRibbons = try c.decodeIfPresent([SocialDayRibbon].self, forKey: .yesterdayRibbons) ?? []
        weeklyHistoryByUser = try c.decodeIfPresent([String: [SocialDailyConsistency]].self, forKey: .weeklyHistoryByUser) ?? [:]
        activeCoop = try c.decodeIfPresent(SocialCoopSession.self, forKey: .activeCoop)
        weeklyGoal = try c.decodeIfPresent(SocialWeeklyPodGoal.self, forKey: .weeklyGoal)
        wagers = try c.decodeIfPresent([SocialWager].self, forKey: .wagers) ?? []
        isLocalPreview = try c.decodeIfPresent(Bool.self, forKey: .isLocalPreview) ?? false
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public static func generateInviteCode() -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        let part1 = String((0..<4).map { _ in chars.randomElement()! })
        let part2 = String((0..<3).map { _ in chars.randomElement()! })
        return "\(part1)-\(part2)"
    }
}

// MARK: - Strict Local Edge Projection Boundary

/// Pure projection boundary guaranteeing raw OCR, window titles, URLs, and AI
/// transcripts can NEVER enter the social payload.
public enum SocialProjector {
    public struct PresenceInput: Sendable {
        public var userId: String
        public var displayName: String
        public var rawStatus: SocialPresenceStatus
        public var verification: SocialVerification
        public var categoryName: String?
        public var colorToken: String
        public var sanitizedHeadline: String?
        public var blockStartedAt: Date?
        public var blockTargetEndAt: Date?
        public var unbrokenStreakStartedAt: Date?
        public var todayVerifiedMinutes: Int
        public var todayTotalFocusMinutes: Int
        public var dailyGoalMinutes: Int
        public var longestStretchMinutes: Int
        public var deepTargetMinutes: Int
        public var activeCoopID: UUID?
        public var friendStreakDays: Int
        public var pactEnabled: Bool
        public var seq: UInt64
        public var now: Date

        public init(
            userId: String, displayName: String, rawStatus: SocialPresenceStatus,
            verification: SocialVerification, categoryName: String? = nil, colorToken: String = "blue",
            sanitizedHeadline: String? = nil, blockStartedAt: Date? = nil, blockTargetEndAt: Date? = nil,
            unbrokenStreakStartedAt: Date? = nil, todayVerifiedMinutes: Int = 0,
            todayTotalFocusMinutes: Int = 0, dailyGoalMinutes: Int = 240,
            longestStretchMinutes: Int = 0, deepTargetMinutes: Int = 45,
            activeCoopID: UUID? = nil, friendStreakDays: Int = 0, pactEnabled: Bool = false,
            seq: UInt64 = 0, now: Date = Date()
        ) {
            self.userId = userId; self.displayName = displayName; self.rawStatus = rawStatus
            self.verification = verification; self.categoryName = categoryName; self.colorToken = colorToken
            self.sanitizedHeadline = sanitizedHeadline; self.blockStartedAt = blockStartedAt
            self.blockTargetEndAt = blockTargetEndAt; self.unbrokenStreakStartedAt = unbrokenStreakStartedAt
            self.todayVerifiedMinutes = todayVerifiedMinutes; self.todayTotalFocusMinutes = todayTotalFocusMinutes
            self.dailyGoalMinutes = dailyGoalMinutes; self.longestStretchMinutes = longestStretchMinutes
            self.deepTargetMinutes = deepTargetMinutes; self.activeCoopID = activeCoopID
            self.friendStreakDays = friendStreakDays; self.pactEnabled = pactEnabled
            self.seq = seq; self.now = now
        }
    }

    public static func colorToken(for category: String?, isBreak: Bool = false) -> String {
        let group = CategoryGroup.of(category, isBreak: isBreak)
        switch group {
        case .school: return "blue"
        case .career: return "orange"
        case .learning: return "purple"
        case .wellbeing: return "cyan"
        default: return "soft"
        }
    }

    /// Sanitizes an optional headline: removes URLs, email addresses, paths, and clips to 60 chars.
    public static func sanitizeHeadline(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        let patterns = [
            #"https?://\S+"#,
            #"\b[\w\.-]+@[\w\.-]+\.\w+\b"#,
            #"/Users/\S+"#,
            #"~/\S+"#,
        ]
        for p in patterns {
            s = s.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        return s.count > 60 ? String(s.prefix(59)) + "…" : s
    }

    public static func projectPresence(
        _ input: PresenceInput,
        tier: SocialPrivacyTier,
        ghostMode: Bool
    ) -> SocialPresence {
        if ghostMode {
            return SocialPresence(
                userId: input.userId,
                displayName: input.displayName,
                status: .ghost,
                verification: .manualTimer,
                colorToken: "soft",
                categoryLabel: nil,
                headline: nil,
                blockStartedAt: nil,
                blockTargetEndAt: nil,
                unbrokenStreakStartedAt: nil,
                todayVerifiedMinutes: 0,
                todayTotalFocusMinutes: 0,
                dailyGoalMinutes: input.dailyGoalMinutes,
                longestStretchMinutes: 0,
                deepTargetMinutes: input.deepTargetMinutes,
                activeCoopID: nil,
                friendStreakDays: input.friendStreakDays,
                pactEnabled: false,
                seq: input.seq,
                sentAt: input.now
            )
        }

        // Drifting is NEVER emitted below Tier 3 (.pact) or if user didn't opt into pact.
        let effectiveStatus: SocialPresenceStatus = (input.rawStatus == .drifting && (tier < .pact || !input.pactEnabled))
            ? .focusing
            : input.rawStatus

        let visibleCategory: String? = tier >= .category ? input.categoryName : nil
        let visibleHeadline: String? = tier >= .story ? sanitizeHeadline(input.sanitizedHeadline) : nil
        let visibleStreakStart: Date? = tier >= .category ? input.unbrokenStreakStartedAt : nil

        return SocialPresence(
            userId: input.userId,
            displayName: input.displayName,
            status: effectiveStatus,
            verification: tier >= .category ? input.verification : .manualTimer,
            colorToken: tier >= .category ? input.colorToken : "blue",
            categoryLabel: visibleCategory,
            headline: visibleHeadline,
            blockStartedAt: input.blockStartedAt,
            blockTargetEndAt: input.blockTargetEndAt,
            unbrokenStreakStartedAt: visibleStreakStart,
            todayVerifiedMinutes: input.todayVerifiedMinutes,
            todayTotalFocusMinutes: input.todayTotalFocusMinutes,
            dailyGoalMinutes: input.dailyGoalMinutes,
            longestStretchMinutes: input.longestStretchMinutes,
            deepTargetMinutes: input.deepTargetMinutes,
            activeCoopID: input.activeCoopID,
            friendStreakDays: input.friendStreakDays,
            pactEnabled: tier >= .pact && input.pactEnabled,
            seq: input.seq,
            sentAt: input.now
        )
    }

    public struct RibbonBlockInput: Sendable {
        public var start: Date
        public var end: Date
        public var label: String?
        public var isBreak: Bool
        public var isFocus: Bool
        public var verified: Bool
        /// Optional exact verified minutes within `[start, end]` from `(timer ∩ screenFocus) \ away`.
        public var verifiedMinutesOverride: Int?
        public var edited: Bool

        public init(start: Date, end: Date, label: String?, isBreak: Bool, isFocus: Bool, verified: Bool, verifiedMinutesOverride: Int? = nil, edited: Bool = false) {
            self.start = start; self.end = end; self.label = label; self.isBreak = isBreak
            self.isFocus = isFocus; self.verified = verified; self.verifiedMinutesOverride = verifiedMinutesOverride; self.edited = edited
        }
    }

    /// Computes exact minutes inside `[blockStart, blockEnd]` covered by `screenFocusIntervals`
    /// and NOT overlapping `awayIntervals` — Focus's core anti-gaming verification signal.
    public static func verifiedOverlapMinutes(
        blockStart: Date,
        blockEnd: Date,
        screenFocusIntervals: [DateInterval],
        awayIntervals: [DateInterval]
    ) -> Int {
        guard blockEnd > blockStart else { return 0 }
        // 1. Intersect screen focus intervals with [blockStart, blockEnd] and merge overlaps.
        var clipped: [(Date, Date)] = []
        for iv in screenFocusIntervals {
            let s = max(blockStart, iv.start)
            let e = min(blockEnd, iv.end)
            if e > s { clipped.append((s, e)) }
        }
        guard !clipped.isEmpty else { return 0 }
        clipped.sort { $0.0 < $1.0 }
        var merged: [(Date, Date)] = []
        for (s, e) in clipped {
            if let last = merged.last, s <= last.1.addingTimeInterval(30) {
                merged[merged.count - 1].1 = max(last.1, e)
            } else {
                merged.append((s, e))
            }
        }
        // 2. Subtract away intervals from merged verified focus intervals.
        var active = merged
        for away in awayIntervals where away.end > blockStart && away.start < blockEnd {
            var next: [(Date, Date)] = []
            for (s, e) in active {
                if away.end <= s || away.start >= e {
                    next.append((s, e))
                } else {
                    if away.start > s { next.append((s, away.start)) }
                    if away.end < e { next.append((away.end, e)) }
                }
            }
            active = next
        }
        let seconds = active.reduce(0.0) { $0 + $1.1.timeIntervalSince($1.0) }
        return Int((seconds / 60.0).rounded())
    }

    /// Builds a compressed, 4 AM-anchored 24h ribbon safe to upload at Tier 2+.
    public static func buildDayRibbon(
        userId: String,
        displayName: String,
        localDayKey: String,
        rolloverStart: Date,
        blocks: [RibbonBlockInput],
        dailyGoalMinutes: Int,
        longestUnbrokenMinutes: Int,
        deepTargetMinutes: Int = 45,
        distractionsPerFocusHour: Double? = nil,
        coopVerifiedMinutes: Int = 0,
        cleanDuoCount: Int = 0,
        restDay: Bool = false,
        headline: String? = nil,
        tier: SocialPrivacyTier = .story,
        now: Date = Date()
    ) -> SocialDayRibbon {
        let rolloverEnd = rolloverStart.addingTimeInterval(24 * 3600)
        var verifiedFocus = 0
        var totalFocus = 0
        var firstVerifiedStart: Int? = nil
        var rawSegments: [SocialDayRibbon.Segment] = []

        for b in blocks.sorted(by: { $0.start < $1.start }) {
            let s = max(b.start, rolloverStart)
            let e = min(b.end, rolloverEnd)
            let mins = Int((e.timeIntervalSince(s) / 60.0).rounded())
            guard mins >= 2 else { continue }
            let startMin = max(0, min(1440, Int(s.timeIntervalSince(rolloverStart) / 60.0)))
            let endMin = max(startMin, min(1440, Int(e.timeIntervalSince(rolloverStart) / 60.0)))
            let group = CategoryGroup.of(b.label, isBreak: b.isBreak)
            let kind: String
            if b.isBreak {
                kind = "break"
            } else if b.isFocus {
                kind = "deepWork"
                totalFocus += mins
                let blockVerified = b.verifiedMinutesOverride.map { min(mins, max(0, $0)) } ?? (b.verified ? mins : 0)
                if blockVerified > 0 {
                    verifiedFocus += blockVerified
                    if blockVerified >= 15 && firstVerifiedStart == nil {
                        firstVerifiedStart = startMin
                    }
                }
            } else if group == .wellbeing {
                kind = "wellbeing"
            } else {
                kind = "scheduled"
            }
            let token = colorToken(for: b.label, isBreak: b.isBreak)
            let segCategory: String? = {
                guard tier >= .category else { return nil }
                if b.isBreak { return "Break" }
                let trimmed = b.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return trimmed.isEmpty ? nil : trimmed
            }()
            if let last = rawSegments.last,
               last.kind == kind && last.category == segCategory && last.colorToken == token && last.verified == b.verified && last.edited == b.edited && startMin - last.endMin <= 2 {
                rawSegments[rawSegments.count - 1].endMin = endMin
            } else {
                rawSegments.append(.init(startMin: startMin, endMin: endMin, kind: kind, category: segCategory, colorToken: token, verified: b.verified, edited: b.edited))
            }
        }

        return SocialDayRibbon(
            userId: userId,
            displayName: displayName,
            localDayKey: localDayKey,
            verifiedFocusMinutes: verifiedFocus,
            totalFocusMinutes: totalFocus,
            dailyGoalMinutes: dailyGoalMinutes,
            longestUnbrokenMinutes: longestUnbrokenMinutes,
            deepTargetMinutes: deepTargetMinutes,
            distractionsPerFocusHour: tier >= .story ? distractionsPerFocusHour : nil,
            firstVerifiedFocusMin: tier >= .story ? firstVerifiedStart : nil,
            coopVerifiedMinutes: coopVerifiedMinutes,
            cleanDuoCount: cleanDuoCount,
            restDay: restDay,
            headline: tier >= .story ? sanitizeHeadline(headline) : nil,
            segments: tier >= .story ? rawSegments : [],
            updatedAt: now
        )
    }

    public struct OverlapSpan: Equatable, Hashable, Sendable {
        public var startMin: Int
        public var endMin: Int
        public var minutes: Int { max(0, endMin - startMin) }

        public init(startMin: Int, endMin: Int) {
            self.startMin = max(0, min(1440, startMin))
            self.endMin = max(self.startMin, min(1440, endMin))
        }
    }

    /// Computes merged rollover-minute intervals where `myRibbon` and any peer in `peerRibbons`
    /// were focusing (`deepWork`) simultaneously.
    public static func overlapWithPeers(
        myRibbon: SocialDayRibbon,
        peerRibbons: [SocialDayRibbon]
    ) -> (spans: [OverlapSpan], totalMinutes: Int) {
        let mine = myRibbon.segments.filter { $0.kind == "deepWork" && $0.durationMinutes > 0 }
        guard !mine.isEmpty else { return ([], 0) }
        var raw: [OverlapSpan] = []
        for peer in peerRibbons where peer.userId != myRibbon.userId {
            for pSeg in peer.segments where pSeg.kind == "deepWork" && pSeg.durationMinutes > 0 {
                for mSeg in mine {
                    let s = max(mSeg.startMin, pSeg.startMin)
                    let e = min(mSeg.endMin, pSeg.endMin)
                    if e > s { raw.append(OverlapSpan(startMin: s, endMin: e)) }
                }
            }
        }
        guard !raw.isEmpty else { return ([], 0) }
        raw.sort { $0.startMin < $1.startMin }
        var merged: [OverlapSpan] = []
        for span in raw {
            if let last = merged.last, span.startMin <= last.endMin + 1 {
                merged[merged.count - 1].endMin = max(last.endMin, span.endMin)
            } else {
                merged.append(span)
            }
        }
        let total = merged.reduce(0) { $0 + $1.minutes }
        return (merged, total)
    }
}

// MARK: - Fair Scoring, Crowns, Boss Fight & Nudge Anti-Spam

public enum SocialScoring {
    /// Minimum locked daily goal (60m) prevents gaming % scores with tiny goals.
    public static let minCompetitiveGoalMinutes = 60

    /// Daily Apple-Fitness-inspired score (max 300/day = 2,100/week):
    /// - Focus Ring: up to 200 pts (`100 * effectiveVerified / lockedGoal`, with 1.5x combo for Co-Op verified minutes)
    /// - Deep Ring: up to 100 pts (`100 * longestUnbroken / deepTarget`)
    public static func dailyPoints(
        verifiedMinutes: Int,
        lockedGoalMinutes: Int,
        longestStretchMinutes: Int,
        deepTargetMinutes: Int = 45,
        coopVerifiedMinutes: Int = 0
    ) -> Int {
        let goal = Double(max(minCompetitiveGoalMinutes, lockedGoalMinutes))
        let deepTarget = Double(max(20, deepTargetMinutes))
        // 1.5x combo applies +0.5 bonus to verified minutes completed inside a Focus Together block.
        let bonusCoop = Double(min(verifiedMinutes, max(0, coopVerifiedMinutes))) * 0.5
        let effectiveVerified = Double(max(0, verifiedMinutes)) + bonusCoop
        let focusPts = min(200.0, (100.0 * effectiveVerified) / goal)
        let deepPts = min(100.0, (100.0 * Double(max(0, longestStretchMinutes))) / deepTarget)
        return Int((focusPts + deepPts).rounded())
    }

    /// Evaluates the 4 fair daily crowns across a Pod's ribbons.
    public static func evaluateDailyCrowns(ribbons: [SocialDayRibbon]) -> [SocialCrown] {
        var crowns: [SocialCrown] = []

        if let best = ribbons.filter({ $0.verifiedFocusMinutes >= 15 })
            .max(by: { Double($0.verifiedFocusMinutes) / Double($0.dailyGoalMinutes) < Double($1.verifiedFocusMinutes) / Double($1.dailyGoalMinutes) }) {
            let pct = Int((Double(best.verifiedFocusMinutes) / Double(best.dailyGoalMinutes) * 100).rounded())
            crowns.append(SocialCrown(kind: .ringLeader, winnerUserId: best.userId, winnerName: best.displayName, metricText: "\(pct)% of goal"))
        }

        if let best = ribbons.filter({ $0.longestUnbrokenMinutes >= 15 })
            .max(by: { $0.longestUnbrokenMinutes < $1.longestUnbrokenMinutes }) {
            crowns.append(SocialCrown(kind: .deepestDiver, winnerUserId: best.userId, winnerName: best.displayName, metricText: "\(best.longestUnbrokenMinutes)m unbroken"))
        }

        if let best = ribbons.filter({ $0.verifiedFocusMinutes >= 90 && $0.distractionsPerFocusHour != nil })
            .min(by: { ($0.distractionsPerFocusHour ?? 999) < ($1.distractionsPerFocusHour ?? 999) }) {
            let rate = String(format: "%.1f/hr", best.distractionsPerFocusHour ?? 0)
            crowns.append(SocialCrown(kind: .ironFocus, winnerUserId: best.userId, winnerName: best.displayName, metricText: "\(rate) drifts"))
        }

        if let best = ribbons.compactMap({ r -> (SocialDayRibbon, Int)? in
            guard let first = r.firstVerifiedFocusMin else { return nil }
            return (r, first)
        }).min(by: { $0.1 < $1.1 }) {
            let totalMins = (4 * 60 + best.1) % (24 * 60)
            let h = totalMins / 60
            let m = totalMins % 60
            let suffix = h >= 12 ? "PM" : "AM"
            let h12 = h % 12 == 0 ? 12 : h % 12
            let text = String(format: "%d:%02d %@", h12, m, suffix)
            crowns.append(SocialCrown(kind: .earlyBird, winnerUserId: best.0.userId, winnerName: best.0.displayName, metricText: text))
        }

        return crowns
    }

    /// Evaluates whether an overtake alert should fire (requires >= 15m lead hysteresis & 1h cooldown).
    public static func shouldFireOvertake(
        previousLeadMinutes: Int,
        newLeadMinutes: Int,
        lastAlertAt: Date?,
        now: Date
    ) -> Bool {
        guard previousLeadMinutes <= 0 && newLeadMinutes >= 15 else { return false }
        if let last = lastAlertAt, now.timeIntervalSince(last) < 3600 { return false }
        return true
    }

    /// Validates Skin-in-the-Game Desk Tap (sender must be actively verified >= 10m; 2h cooldown).
    public static func canSendDeskTap(
        sender: SocialPresence,
        recipient: SocialPresence,
        lastTapToRecipientAt: Date?,
        now: Date
    ) -> Bool {
        guard sender.userId != recipient.userId else { return false }
        guard sender.status == .focusing,
              sender.verification != .manualTimer,
              sender.liveStreakSeconds(at: now) >= 600 else { return false }
        guard recipient.status == .idle || recipient.status == .onBreak else { return false }
        if let last = lastTapToRecipientAt, now.timeIntervalSince(last) < 7200 { return false }
        return true
    }

    /// Validates mutual Brother-Mode "Eyes back" nudge (both pact-opted-in, recipient drifting, 15m cooldown).
    public static func canSendEyesBack(
        senderPactOptIn: Bool,
        recipient: SocialPresence,
        lastNudgeToRecipientAt: Date?,
        now: Date
    ) -> Bool {
        guard senderPactOptIn, recipient.pactEnabled, recipient.status == .drifting else { return false }
        if let last = lastNudgeToRecipientAt, now.timeIntervalSince(last) < 900 { return false }
        return true
    }

    /// Updates a mutual friend streak at day rollover, respecting planned rest days and monthly freezes.
    public static func advanceFriendStreak(
        currentDays: Int,
        freezesRemaining: Int,
        meClosedRing: Bool,
        friendClosedRing: Bool,
        meRestDay: Bool,
        friendRestDay: Bool
    ) -> (days: Int, freezesRemaining: Int) {
        if meRestDay || friendRestDay {
            return (currentDays, freezesRemaining)
        }
        if meClosedRing && friendClosedRing {
            return (currentDays + 1, freezesRemaining)
        }
        if freezesRemaining > 0 && currentDays > 0 {
            return (currentDays, freezesRemaining - 1)
        }
        return (0, freezesRemaining)
    }
}

// MARK: - Wire Protocol Envelope

public struct SocialWireEnvelope: Codable, Equatable, Sendable {
    public var type: String
    public var podId: String?
    public var clientNowMs: Int64?
    public var serverNowMs: Int64?
    public var presence: SocialPresence?
    public var members: [SocialPresence]?
    public var coop: SocialCoopSession?
    public var targetUserId: String?
    public var proposedEndsAtMs: Int64?
    public var emoji: String?
    public var privacyTier: Int?
    public var pactOptIn: Bool?
    public var event: SocialRewardEvent?
    public var error: String?

    public init(
        type: String,
        podId: String? = nil,
        clientNowMs: Int64? = nil,
        serverNowMs: Int64? = nil,
        presence: SocialPresence? = nil,
        members: [SocialPresence]? = nil,
        coop: SocialCoopSession? = nil,
        targetUserId: String? = nil,
        proposedEndsAtMs: Int64? = nil,
        emoji: String? = nil,
        privacyTier: Int? = nil,
        pactOptIn: Bool? = nil,
        event: SocialRewardEvent? = nil,
        error: String? = nil
    ) {
        self.type = type
        self.podId = podId
        self.clientNowMs = clientNowMs
        self.serverNowMs = serverNowMs
        self.presence = presence
        self.members = members
        self.coop = coop
        self.targetUserId = targetUserId
        self.proposedEndsAtMs = proposedEndsAtMs
        self.emoji = emoji
        self.privacyTier = privacyTier
        self.pactOptIn = pactOptIn
        self.event = event
        self.error = error
    }
}
