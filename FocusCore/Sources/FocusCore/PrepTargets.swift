import Foundation

// MARK: - Data-Driven Company Target Lists & First-Class Follow-Ups

public struct PrepFollowUp: Codable, Equatable, Identifiable, Sendable {
    public enum Status: String, Codable, CaseIterable, Sendable {
        case unreviewed = "Unreviewed"
        case canExplain = "Can explain"
        case coded      = "Coded"

        public var next: Status {
            switch self {
            case .unreviewed: return .canExplain
            case .canExplain: return .coded
            case .coded:      return .unreviewed
            }
        }
    }

    public var id: String
    public var prompt: String
    public var status: Status
    public var notes: String
    public var updatedAt: Date?

    public init(id: String = UUID().uuidString, prompt: String, status: Status = .unreviewed,
                notes: String = "", updatedAt: Date? = nil) {
        self.id = id
        self.prompt = prompt
        self.status = status
        self.notes = notes
        self.updatedAt = updatedAt
    }
}

public struct PrepTargetItem: Codable, Equatable, Identifiable, Sendable {
    public enum SeedStatus: String, Codable, CaseIterable, Sendable {
        case redo      = "Redo"
        case attempted = "Attempted w/ help"
        case notDone   = "Not done"
        case done      = "Done"
        case asked     = "Asked in screen"
    }

    public var id: String { itemID }
    /// Canonical `PrepItem.id` (e.g. `"lc:number-of-islands"`).
    public var itemID: String
    public var rank: Int
    /// 1 = high-frequency core, 2 = secondary / concept coverage.
    public var tier: Int
    public var title: String
    public var seedStatus: SeedStatus
    public var notes: String
    public var alreadyAsked: Bool
    public var followUps: [PrepFollowUp]
    /// How often reports say this company asks it ("Very likely", "Likely", "Reported", "Seen"), shown on the sprint board.
    public var likelihood: String?

    public init(itemID: String, rank: Int, tier: Int = 1, title: String,
                seedStatus: SeedStatus = .notDone, notes: String = "",
                alreadyAsked: Bool = false, followUps: [PrepFollowUp] = [],
                likelihood: String? = nil) {
        self.likelihood = likelihood
        self.itemID = itemID
        self.rank = rank
        self.tier = tier
        self.title = title
        self.seedStatus = seedStatus
        self.notes = notes
        self.alreadyAsked = alreadyAsked
        self.followUps = followUps
    }

    public var uncodedFollowUps: [PrepFollowUp] {
        followUps.filter { $0.status != .coded }
    }

    public var nextFollowUp: PrepFollowUp? {
        followUps.first(where: { $0.status == .unreviewed })
            ?? followUps.first(where: { $0.status == .canExplain })
    }
}

public struct PrepTargetList: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var company: String
    public var role: String
    public var track: ProblemDomain
    public var interviewDate: Date?
    public var active: Bool
    public var roundNotes: String
    public var weaknessChecklist: [String]
    public var genericFollowUps: [String]
    public var items: [PrepTargetItem]
    public var updatedAt: Date
    public var seedVersion: Int?

    public init(id: String = UUID().uuidString, company: String, role: String = "SWE Intern Final",
                track: ProblemDomain = .swe, interviewDate: Date? = nil, active: Bool = true,
                roundNotes: String = "", weaknessChecklist: [String] = [], genericFollowUps: [String] = [],
                items: [PrepTargetItem] = [], updatedAt: Date = Date(), seedVersion: Int? = nil) {
        self.id = id
        self.company = company
        self.role = role
        self.track = track
        self.interviewDate = interviewDate
        self.active = active
        self.roundNotes = roundNotes
        self.weaknessChecklist = weaknessChecklist
        self.genericFollowUps = genericFollowUps
        self.items = items
        self.updatedAt = updatedAt
        self.seedVersion = seedVersion
    }

    public func daysUntilInterview(at now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let d = interviewDate else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                       to: calendar.startOfDay(for: d)).day
    }

    public func isInFinalWindow(at now: Date = Date(), windowDays: Int = 21, calendar: Calendar = .current) -> Bool {
        if active { return true }
        guard let days = daysUntilInterview(at: now, calendar: calendar) else { return false }
        return days >= 0 && days <= windowDays
    }

    public var tier1Items: [PrepTargetItem] {
        items.filter { $0.tier == 1 }.sorted { $0.rank < $1.rank }
    }

    public var tier2Items: [PrepTargetItem] {
        items.filter { $0.tier >= 2 }.sorted { $0.rank < $1.rank }
    }

    public var totalFollowUps: Int {
        items.reduce(0) { $0 + $1.followUps.count }
    }

    public var codedFollowUps: Int {
        items.reduce(0) { $0 + $1.followUps.filter { $0.status == .coded }.count }
    }

    public var tier1TotalFollowUps: Int {
        tier1Items.filter { !$0.alreadyAsked }.reduce(0) { $0 + $1.followUps.count }
    }

    public var tier1CodedFollowUps: Int {
        tier1Items.filter { !$0.alreadyAsked }.reduce(0) { $0 + $1.followUps.filter { $0.status == .coded }.count }
    }
}

// MARK: - Countdown Phase & Readiness Progress

public enum PrepTargetPhase: String, Equatable, Sendable {
    case firstColdPass     = "First cold pass"
    case followUpsAndRedos = "Follow-ups & 2nd-day checks"
    case dressRehearsal    = "Final polish & mock"

    public static func forDaysLeft(_ days: Int?) -> PrepTargetPhase {
        guard let days else { return .firstColdPass }
        if days <= 1 { return .dressRehearsal }
        if days <= 3 { return .followUpsAndRedos }
        return .firstColdPass
    }

    public var guidance: String {
        switch self {
        case .firstColdPass:
            return "Sweep untouched & shaky Tier-1 bases first (asserts first, working base by min 20)."
        case .followUpsAndRedos:
            return "Code Tier-1 follow-ups, run 2nd-day cold checks, and fit a 60m Final Mock."
        case .dressRehearsal:
            return "1 crisp 60m Final Mock + quick edge-case refresh & behavioral stories. No new rabbit holes."
        }
    }
}

public struct PrepTargetProgress: Equatable, Sendable {
    public var daysUntilInterview: Int?
    public var phase: PrepTargetPhase
    public var tier1Total: Int
    public var tier1BasesCold: Int
    public var tier1SecondDayVerified: Int
    public var tier1CleanlyMastered: Int
    public var tier1FollowUpsCoded: Int
    public var tier1FollowUpsTotal: Int
    public var allFollowUpsCoded: Int
    public var allFollowUpsTotal: Int

    public var remainingBases: Int { max(0, tier1Total - tier1BasesCold) }
    public var remainingTier1FollowUps: Int { max(0, tier1FollowUpsTotal - tier1FollowUpsCoded) }

    public var paceLine: String {
        var parts: [String] = []
        if let d = daysUntilInterview {
            if d < 0 { parts.append("Interview passed") }
            else if d == 0 { parts.append("Interview today") }
            else if d == 1 { parts.append("1d left") }
            else { parts.append("\(d)d left") }
        }
        parts.append(phase.rawValue)
        if let d = daysUntilInterview, d >= 1 {
            let studyDays = Double(max(1, d))
            let bPerDay = Int(ceil(Double(remainingBases) / studyDays))
            let fPerDay = Int(ceil(Double(remainingTier1FollowUps) / studyDays))
            if remainingBases > 0 || remainingTier1FollowUps > 0 {
                var need: [String] = []
                if bPerDay > 0 { need.append("\(bPerDay) base\(bPerDay == 1 ? "" : "s")") }
                if fPerDay > 0 { need.append("\(fPerDay) follow-up\(fPerDay == 1 ? "" : "s")") }
                parts.append("~\(need.joined(separator: " + "))/day")
            } else {
                parts.append("all Tier-1 bases & follow-ups hit")
            }
        }
        return parts.joined(separator: " · ")
    }
}

public struct PrepTargetItemStatus: Equatable, Sendable {
    public enum Stage: String, Equatable, Sendable {
        case untouched  = "Untouched"
        case needsWork  = "Needs work"
        case baseCold   = "Base cold"
        case secondDay  = "2nd-day clean"
        case ready      = "Ready"
    }

    public var stage: Stage
    public var badgeText: String
    public var detail: String
    public var followUpsCoded: Int
    public var followUpsTotal: Int
    public var hasUnratedAccept: Bool
    public var loggedToday: Bool
    public var isSeedDoneOnly: Bool
    public var needsBaseWork: Bool { stage == .untouched || stage == .needsWork }

    public init(stage: Stage, badgeText: String, detail: String,
                followUpsCoded: Int, followUpsTotal: Int,
                hasUnratedAccept: Bool = false, loggedToday: Bool = false,
                isSeedDoneOnly: Bool = false) {
        self.stage = stage
        self.badgeText = badgeText
        self.detail = detail
        self.followUpsCoded = followUpsCoded
        self.followUpsTotal = followUpsTotal
        self.hasUnratedAccept = hasUnratedAccept
        self.loggedToday = loggedToday
        self.isSeedDoneOnly = isSeedDoneOnly
    }
}

// MARK: - Company Final Mode Planner

public enum PrepTargetPlanner {
    public struct RankedTarget: Equatable, Identifiable, Sendable {
        public var id: String { target.itemID }
        public var target: PrepTargetItem
        public var item: PrepItem
        public var urgency: Double
        public var reason: String
        public var nextFollowUp: PrepFollowUp?
        public var hasColdBase: Bool
        public var isCleanlyMastered: Bool
    }

    public static func itemStatus(for target: PrepTargetItem,
                                  reps: [PrepRep],
                                  state: PrepScheduler.ReviewState?,
                                  now: Date = Date(),
                                  calendar: Calendar = .current) -> PrepTargetItemStatus {
        let itemAll = reps.filter { $0.itemID == target.itemID }.sorted { $0.date < $1.date }
        let ratedAll = itemAll.filter { !$0.unrated }
        let baseReps = ratedAll.filter { !$0.isFollowUp }
        let unratedReps = itemAll.filter { $0.unrated }
        let loggedToday = ratedAll.contains { calendar.isDate($0.date, inSameDayAs: now) }
        let fuCoded = target.followUps.filter { $0.status == .coded }.count
        let fuTotal = target.followUps.count
        let allFUsDone = target.uncodedFollowUps.isEmpty

        if target.alreadyAsked {
            return PrepTargetItemStatus(
                stage: .ready, badgeText: "Asked in screen",
                detail: "Already asked in screen",
                followUpsCoded: fuCoded, followUpsTotal: fuTotal,
                hasUnratedAccept: !unratedReps.isEmpty, loggedToday: loggedToday
            )
        }

        if let lastBase = baseReps.last {
            let hasSecondDay = state?.hasDistinctDayCleanRedo ?? false
            let minStr = lastBase.seconds.map { "\(max(1, Int(($0 / 60).rounded())))m" }
            if lastBase.isInterviewReady {
                if hasSecondDay && allFUsDone {
                    return PrepTargetItemStatus(
                        stage: .ready, badgeText: "Ready",
                        detail: "2nd-day cold + follow-ups coded",
                        followUpsCoded: fuCoded, followUpsTotal: fuTotal,
                        hasUnratedAccept: !unratedReps.isEmpty, loggedToday: loggedToday
                    )
                } else if hasSecondDay {
                    return PrepTargetItemStatus(
                        stage: .secondDay, badgeText: "2nd-day ✓",
                        detail: "2nd-day cold · \(fuTotal - fuCoded) follow-up\(fuTotal - fuCoded == 1 ? "" : "s") left",
                        followUpsCoded: fuCoded, followUpsTotal: fuTotal,
                        hasUnratedAccept: !unratedReps.isEmpty, loggedToday: loggedToday
                    )
                } else {
                    let prefix = minStr.map { "\($0) cold" } ?? "Cold base"
                    return PrepTargetItemStatus(
                        stage: .baseCold, badgeText: "Base cold",
                        detail: "\(prefix) · needs 2nd-day check",
                        followUpsCoded: fuCoded, followUpsTotal: fuTotal,
                        hasUnratedAccept: !unratedReps.isEmpty, loggedToday: loggedToday
                    )
                }
            } else {
                let badge: String
                if lastBase.isAIAssisted {
                    badge = "AI help"
                } else if lastBase.usedHelp || lastBase.effectiveHintLevel > 0 {
                    badge = "Used hint"
                } else if lastBase.mode == .explore {
                    badge = "Deep dive"
                } else if lastBase.rating == .struggled {
                    badge = "Struggled"
                } else if lastBase.rating == .shaky {
                    badge = "Shaky"
                } else if lastBase.onPace == false {
                    badge = "Over pace"
                } else {
                    badge = "Redo"
                }
                let timeBit = minStr.map { " (\($0))" } ?? ""
                return PrepTargetItemStatus(
                    stage: .needsWork, badgeText: badge,
                    detail: "\(badge)\(timeBit) · needs clean timed rep",
                    followUpsCoded: fuCoded, followUpsTotal: fuTotal,
                    hasUnratedAccept: !unratedReps.isEmpty, loggedToday: loggedToday
                )
            }
        }

        // No rated base rep logged in Focus yet — check seed status and unrated LeetCode accepts.
        let unratedNote: String? = unratedReps.last.map { r in
            let mins = r.seconds.map { " (\(max(1, Int(($0 / 60).rounded())))m)" } ?? ""
            return "Accepted on LeetCode\(mins), unrated — needs timed cold rep"
        }

        if target.seedStatus == .done {
            return PrepTargetItemStatus(
                stage: .baseCold, badgeText: "Seed done",
                detail: unratedNote ?? "Marked done in seed — verify timed cold",
                followUpsCoded: fuCoded, followUpsTotal: fuTotal,
                hasUnratedAccept: !unratedReps.isEmpty, loggedToday: loggedToday,
                isSeedDoneOnly: true
            )
        }
        if !unratedReps.isEmpty {
            return PrepTargetItemStatus(
                stage: .untouched, badgeText: "LC unrated",
                detail: unratedNote ?? "Accepted on LeetCode — needs timed cold rep",
                followUpsCoded: fuCoded, followUpsTotal: fuTotal,
                hasUnratedAccept: true, loggedToday: loggedToday
            )
        }
        let seedBadge: String = switch target.seedStatus {
        case .notDone:   "Untouched"
        case .attempted: "With help"
        case .redo:      "Untouched"
        case .done:      "Seed done"
        case .asked:     "Asked"
        }
        return PrepTargetItemStatus(
            stage: .untouched, badgeText: seedBadge,
            detail: "No timed rep in Focus yet",
            followUpsCoded: fuCoded, followUpsTotal: fuTotal,
            hasUnratedAccept: false, loggedToday: loggedToday
        )
    }

    public static func progress(for list: PrepTargetList,
                                reps: [PrepRep],
                                states: [String: PrepScheduler.ReviewState],
                                now: Date = Date(),
                                calendar: Calendar = .current) -> PrepTargetProgress {
        let repsByItem = Dictionary(grouping: reps.filter { !$0.unrated && !$0.isFollowUp }, by: \.itemID)
        let activeT1 = list.tier1Items.filter { !$0.alreadyAsked }
        let daysLeft = list.daysUntilInterview(at: now, calendar: calendar)
        var basesCold = 0
        var secondDay = 0
        var cleanlyMastered = 0

        for t in activeT1 {
            let baseReps = (repsByItem[t.itemID] ?? []).sorted { $0.date < $1.date }
            let state = states[t.itemID]
            let lastBase = baseReps.last
            let hasDifferentDayClean = state?.hasDistinctDayCleanRedo ?? false
            let hasColdBase = baseReps.isEmpty
                ? (t.seedStatus == .done)
                : (lastBase?.isInterviewReady ?? false)
            let baseClean = lastBase != nil
                ? ((lastBase?.isInterviewReady ?? false) && hasDifferentDayClean)
                : (t.seedStatus == .done)
            if hasColdBase { basesCold += 1 }
            if hasDifferentDayClean { secondDay += 1 }
            if baseClean && t.uncodedFollowUps.isEmpty { cleanlyMastered += 1 }
        }

        return PrepTargetProgress(
            daysUntilInterview: daysLeft,
            phase: PrepTargetPhase.forDaysLeft(daysLeft),
            tier1Total: activeT1.count,
            tier1BasesCold: basesCold,
            tier1SecondDayVerified: secondDay,
            tier1CleanlyMastered: cleanlyMastered,
            tier1FollowUpsCoded: list.tier1CodedFollowUps,
            tier1FollowUpsTotal: list.tier1TotalFollowUps,
            allFollowUpsCoded: list.codedFollowUps,
            allFollowUpsTotal: list.totalFollowUps
        )
    }

    /// Ranks a company target list by tier, bounded rank priority, need, recency cooldown,
    /// and countdown phase so untouched/shaky Tier-1 archetypes aren't starved by Rank #1.
    public static func rankedQueue(list: PrepTargetList,
                                   catalogByID: [String: PrepItem],
                                   reps: [PrepRep],
                                   states: [String: PrepScheduler.ReviewState],
                                   todayDoneIDs: Set<String> = [],
                                   skippedIDs: Set<String> = [],
                                   now: Date = Date(),
                                   calendar: Calendar = .current) -> [RankedTarget] {
        let repsByItem = Dictionary(grouping: reps.filter { !$0.unrated && !$0.isFollowUp }, by: \.itemID)
        let daysLeft = list.daysUntilInterview(at: now, calendar: calendar)
        let phase = PrepTargetPhase.forDaysLeft(daysLeft)
        var out: [RankedTarget] = []

        for t in list.items {
            let state = states[t.itemID]
            let askedRedoReady = state?.isRequestedRedoReady(at: now) ?? false
            guard !t.alreadyAsked,
                  !todayDoneIDs.contains(t.itemID) || askedRedoReady,
                  !skippedIDs.contains(t.itemID),
                  let item = catalogByID[t.itemID] else { continue }

            let itemReps = (repsByItem[t.itemID] ?? []).sorted { $0.date < $1.date }
            let lastRep = itemReps.last

            let cleanLive = lastRep.map { $0.isInterviewReady } ?? false
            let hasDifferentDayClean = state?.hasDistinctDayCleanRedo ?? false
            let hasColdBase = itemReps.isEmpty
                ? (t.seedStatus == .done)
                : cleanLive
            let baseClean = lastRep != nil ? (cleanLive && hasDifferentDayClean) : (t.seedStatus == .done)
            let uncodedFUs = t.uncodedFollowUps

            // Bounded rank boost (1.45× at #1 down to 1.13× at #12) so genuine need outranks raw list position.
            let tierBase = t.tier == 1 ? 100.0 : 35.0
            let rankFactor = 1.0 + 0.45 / sqrt(Double(max(1, t.rank)))

            var needMultiplier = 1.0
            var cooldownMultiplier = 1.0
            var phaseMultiplier = 1.0
            var reasons: [String] = ["\(list.company.split(separator: " ").first.map(String.init) ?? list.company) #\(t.rank)"]

            if let last = lastRep {
                let daysSince = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: last.date),
                                                               to: calendar.startOfDay(for: now)).day ?? 0)
                let nearPace = last.seconds.map { $0 <= last.targetSeconds * 1.15 } ?? false

                if last.rating == .struggled || last.usedHelp || last.effectiveHintLevel > 0 {
                    needMultiplier = 2.5
                    let hintDesc = last.effectiveHintLevel > 0 ? "hint lvl \(last.effectiveHintLevel)" : "needed help"
                    reasons.append("last attempt \(hintDesc)")
                } else if last.rating == .shaky {
                    needMultiplier = 2.2
                    reasons.append(last.mode == .explore ? "deep dive · verify timed" : "shaky last rep")
                } else if last.onPace == false {
                    if nearPace {
                        needMultiplier = 1.55
                        let overMin = last.seconds.map { max(1, Int((($0 - last.targetSeconds) / 60).rounded())) } ?? 1
                        reasons.append("\(overMin)m over pace — quick re-time")
                    } else {
                        needMultiplier = 2.05
                        reasons.append("over target pace")
                    }
                } else if !hasDifferentDayClean {
                    needMultiplier = 1.55
                    reasons.append("needs 2nd-day cold redo")
                } else if !uncodedFUs.isEmpty {
                    needMultiplier = 1.45
                    reasons.append("base clean · \(uncodedFUs.count) follow-up\(uncodedFUs.count == 1 ? "" : "s") left")
                } else if daysSince >= 7 {
                    needMultiplier = 0.85
                    reasons.append("maintenance (\(daysSince)d ago)")
                } else {
                    needMultiplier = 0.35
                    reasons.append("clean")
                }

                // Spaced-retrieval cooldown so yesterday's item lets untouched Tier-1 items surface first.
                if daysSince == 1 {
                    if last.rating == .solid && last.isClean {
                        cooldownMultiplier = 0.45
                    } else if last.rating == .shaky {
                        cooldownMultiplier = 0.72
                    } else {
                        cooldownMultiplier = 0.85
                    }
                } else if daysSince >= 2 && needMultiplier >= 1.4 {
                    reasons.append("\(daysSince)d ago")
                }

                switch phase {
                case .firstColdPass:
                    if t.tier == 1 && !hasColdBase { phaseMultiplier = 1.25 }
                case .followUpsAndRedos:
                    if t.tier == 1 && (!uncodedFUs.isEmpty || (!hasDifferentDayClean && daysSince >= 2)) {
                        phaseMultiplier = 1.25
                    }
                case .dressRehearsal:
                    if t.tier == 1 && (!hasColdBase || !uncodedFUs.isEmpty) {
                        phaseMultiplier = 1.25
                    } else if t.tier >= 2 && !hasColdBase {
                        phaseMultiplier = 0.45
                    }
                }
            } else {
                // No live rated reps yet — honor the imported tracker seed status.
                switch t.seedStatus {
                case .redo:
                    needMultiplier = 2.45
                    reasons.append("REDO")
                case .attempted:
                    needMultiplier = 2.4
                    reasons.append("coded with help")
                case .notDone:
                    needMultiplier = t.tier == 1 ? 2.35 : 1.5
                    reasons.append("not attempted yet")
                case .done:
                    if !uncodedFUs.isEmpty {
                        needMultiplier = 1.5
                        reasons.append("base done · follow-up: \(uncodedFUs[0].prompt)")
                    } else {
                        needMultiplier = 0.45
                        reasons.append("done · quick refresh")
                    }
                case .asked:
                    needMultiplier = 0.1
                }

                switch phase {
                case .firstColdPass:
                    if t.tier == 1 && t.seedStatus != .done { phaseMultiplier = 1.25 }
                case .followUpsAndRedos:
                    if t.tier == 1 && !uncodedFUs.isEmpty { phaseMultiplier = 1.25 }
                case .dressRehearsal:
                    if t.tier >= 2 && t.seedStatus == .notDone {
                        phaseMultiplier = 0.45
                    } else if t.tier == 1 && !uncodedFUs.isEmpty {
                        phaseMultiplier = 1.2
                    }
                }
            }

            if let fu = t.nextFollowUp, !reasons.contains(where: { $0.contains("follow-up:") }) && needMultiplier >= 1.45 {
                let shortFU = fu.prompt.count > 46 ? String(fu.prompt.prefix(45)) + "…" : fu.prompt
                reasons.append("next follow-up: \(shortFU)")
            }

            if askedRedoReady {
                needMultiplier = max(needMultiplier, 3.0)
                cooldownMultiplier = 1.0
                phaseMultiplier = max(phaseMultiplier, 1.0)
                var asked = "you asked to redo this from blank"
                if let focus = state?.requestedRedoFocus, !focus.isEmpty { asked += " · \(focus)" }
                reasons.insert(asked, at: min(1, reasons.count))
            }

            let urgency = tierBase * rankFactor * needMultiplier * cooldownMultiplier * phaseMultiplier
            out.append(RankedTarget(
                target: t,
                item: item,
                urgency: urgency,
                reason: reasons.joined(separator: " · "),
                nextFollowUp: t.nextFollowUp,
                hasColdBase: hasColdBase,
                isCleanlyMastered: baseClean && uncodedFUs.isEmpty
            ))
        }

        return out.sorted {
            if abs($0.urgency - $1.urgency) > 0.01 { return $0.urgency > $1.urgency }
            if $0.target.tier != $1.target.tier { return $0.target.tier < $1.target.tier }
            return $0.target.rank < $1.target.rank
        }
    }

    public static func nextFollowUp(for itemID: String, in lists: [PrepTargetList]) -> (list: PrepTargetList, item: PrepTargetItem, followUp: PrepFollowUp)? {
        let activeFirst = lists.sorted { ($0.active ? 0 : 1) < ($1.active ? 0 : 1) }
        for list in activeFirst {
            if let ti = list.items.first(where: { $0.itemID == itemID }),
               let fu = ti.nextFollowUp {
                return (list, ti, fu)
            }
        }
        return nil
    }
}

// MARK: - CSV / Sheets Tracker Importer

public enum PrepTargetImporter {
    public struct ImportResult: Equatable, Sendable {
        public var list: PrepTargetList
        public var matchedCount: Int
        public var unmatchedRows: [String]
    }

    /// Parses a CSV export (e.g. from Google Sheets) with flexible column headers:
    /// LC #, Problem/Title, Tier, Rank, Status, Notes, Follow-ups (separated by `;` or `|`).
    public static func parseCSV(_ csv: String, company: String, role: String = "SWE Interview",
                                track: ProblemDomain = .swe, catalog: [PrepItem]) -> ImportResult {
        let rows = parseCSVRows(csv)
        guard let headerRow = rows.first else {
            return ImportResult(list: PrepTargetList(company: company, role: role, track: track),
                                matchedCount: 0, unmatchedRows: [])
        }

        let headers = headerRow.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        func col(_ names: [String]) -> Int? {
            headers.firstIndex { h in names.contains { h == $0 || h.contains($0) } }
        }

        let numIdx    = col(["lc #", "lc#", "number", "lc num", "leetcode #", "#"])
        let titleIdx  = col(["problem", "title", "name"])
        let slugIdx   = col(["slug", "url", "link"])
        let tierIdx   = col(["tier", "priority"])
        let rankIdx   = col(["rank", "order", "freq"])
        let statusIdx = col(["status", "state"])
        let notesIdx  = col(["notes", "comment", "takeaway", "bugs"])
        let fuIdx     = col(["follow-up", "followup", "follow ups", "followups", "variations"])

        var byNumber: [Int: PrepItem] = [:]
        var bySlug: [String: PrepItem] = [:]
        var byTitle: [String: PrepItem] = [:]
        for item in catalog {
            if let n = item.lcNumber { byNumber[n] = item }
            if let s = item.lcSlug { bySlug[s.lowercased()] = item }
            byTitle[item.title.lowercased()] = item
        }

        var items: [PrepTargetItem] = []
        var unmatched: [String] = []
        var seenIDs = Set<String>()
        var autoRank = 1

        for row in rows.dropFirst() {
            let cell: (Int?) -> String = { idx in
                guard let idx, idx < row.count else { return "" }
                return row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let rawNum = cell(numIdx)
            let rawTitle = cell(titleIdx)
            let rawSlug = cell(slugIdx)
            guard !rawNum.isEmpty || !rawTitle.isEmpty || !rawSlug.isEmpty else { continue }

            var matched: PrepItem? = nil
            if let n = Int(rawNum.filter(\.isNumber)), let hit = byNumber[n] {
                matched = hit
            }
            if matched == nil, !rawSlug.isEmpty {
                let slug = Self.extractSlug(from: rawSlug)
                matched = bySlug[slug]
            }
            if matched == nil, !rawTitle.isEmpty {
                let key = rawTitle.lowercased()
                matched = byTitle[key] ?? catalog.first { $0.title.lowercased().contains(key) || key.contains($0.title.lowercased()) }
            }

            guard let found = matched else {
                unmatched.append(rawTitle.isEmpty ? rawNum : rawTitle)
                continue
            }
            guard !seenIDs.contains(found.id) else { continue }
            seenIDs.insert(found.id)

            let tierVal = Int(cell(tierIdx).filter(\.isNumber)) ?? 1
            let rankVal = Int(cell(rankIdx).filter(\.isNumber)) ?? autoRank
            autoRank += 1

            let stLower = cell(statusIdx).lowercased()
            let seedStatus: PrepTargetItem.SeedStatus
            let alreadyAsked: Bool
            if stLower.contains("asked") || stLower.contains("screen") {
                seedStatus = .asked; alreadyAsked = true
            } else if stLower.contains("redo") || stLower.contains("struggle") || stLower.contains("shaky") {
                seedStatus = .redo; alreadyAsked = false
            } else if stLower.contains("help") || stLower.contains("attempt") || stLower.contains("hint") {
                seedStatus = .attempted; alreadyAsked = false
            } else if stLower.contains("done") || stLower.contains("solid") || stLower.contains("clean") {
                seedStatus = .done; alreadyAsked = false
            } else {
                seedStatus = .notDone; alreadyAsked = false
            }

            let rawFUs = cell(fuIdx)
            let fuList: [PrepFollowUp] = rawFUs
                .components(separatedBy: CharacterSet(charactersIn: ";|\n"))
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .map { PrepFollowUp(prompt: $0) }

            items.append(PrepTargetItem(
                itemID: found.id,
                rank: rankVal,
                tier: max(1, min(2, tierVal)),
                title: found.title,
                seedStatus: seedStatus,
                notes: cell(notesIdx),
                alreadyAsked: alreadyAsked,
                followUps: fuList
            ))
        }

        let list = PrepTargetList(company: company, role: role, track: track, active: true, items: items)
        return ImportResult(list: list, matchedCount: items.count, unmatchedRows: unmatched)
    }

    private static func extractSlug(from raw: String) -> String {
        if let u = URL(string: raw), let idx = u.pathComponents.firstIndex(of: "problems"), idx + 1 < u.pathComponents.count {
            return u.pathComponents[idx + 1].lowercased()
        }
        return raw.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
    }

    private static func parseCSVRows(_ input: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(input)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == "," {
                    row.append(field)
                    field = ""
                } else if c == "\n" || c == "\r" {
                    if c == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                    row.append(field)
                    field = ""
                    if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        rows.append(row)
                    }
                    row = []
                } else {
                    field.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            if row.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                rows.append(row)
            }
        }
        return rows
    }
}

// MARK: - Editable Default Seed: Anduril SWE Intern Final (Dec 1, 2026 — 12-problem Tier-1 Core)

public enum PrepTargetSeeds {
    public static let andurilSeedID = "anduril-swe-intern-final-2026"
    public static let currentAndurilSeedVersion = 3

    public static func defaultAndurilDate(now: Date = Date(), calendar: Calendar = .current) -> Date {
        if let dec1 = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12)),
           now < dec1.addingTimeInterval(2 * 86400) {
            return dec1
        }
        return calendar.date(byAdding: .day, value: 7, to: calendar.startOfDay(for: now)) ?? now
    }

    /// Seeds the tightened 12-problem Anduril Software Platform (Lattice) final-round core
    /// anchored to Tue Dec 1, 2026 (earliest Tue/Wed slot) into editable JSON (`Focus/prep/targets.json`).
    public static func andurilFinal(now: Date = Date(), calendar: Calendar = .current) -> PrepTargetList {
        let targetDate = defaultAndurilDate(now: now, calendar: calendar)
        return PrepTargetList(
            id: andurilSeedID,
            company: "Anduril (Lattice)",
            role: "SWE Intern Final Round",
            track: .swe,
            interviewDate: targetDate,
            active: true,
            roundNotes: "60-min coding round (ambiguous multi-phase medium growing via follow-ups; working code by ~min 20–30; or debugging task on hash map/tree/ring buffer) + 30-min HM behavioral. Screen (Nov 19, Dennis) asked Heaters ('towers & border crossings').",
            weaknessChecklist: [
                "Type example + edge + hard-path asserts BEFORE coding (expected values from the spec)",
                "Watch mechanical bugs: missing return, tuple vs *args, unmarked start cell, None vs 0 sentinels",
                "Change ONE line per bug fix, then rerun ALL asserts",
                "State complexity cleanly: \"O(__) time, O(__) space, where n is __\" (include sort & BFS space)",
                "Target working green base solution by minute 20"
            ],
            genericFollowUps: [
                "Too big for memory → stream/chunk, keep minimal state",
                "Called millions of times → precompute an index for O(1)/O(log n) queries",
                "Data arrives one at a time → incremental structure (union-find, heap, running map)",
                "Limited memory → mark in place, iterate instead of recurse",
                "Items expire → deque with timestamps",
                "\"How would you test this?\" → example, edges, breaking case, random vs brute force",
                "Islands family: 8-dir diagonals, largest size, no grid mutation (visited set), row-by-row union-find",
                "Shortest path family: return route (parent pointers), multi-source, A* Chebyshev, clear k obstacles BFS (r,c,k)"
            ],
            items: [
                // MARK: Tier 1 — 12-Problem Must-Have-Cold Core (spoiler-free English follow-up prompts; hints live in notes)
                PrepTargetItem(
                    itemID: "lc:number-of-islands", rank: 1, tier: 1, title: "Number of Islands",
                    seedStatus: .redo,
                    notes: "Nov 18 mock: flood fill right after 3 bugs + missing return. Union-find crashed on find(tuple) vs find(*tuple); tested only non-merging reveals. Focus on Union-Find merging reveal + 8-dir visited set.",
                    followUps: [
                        PrepFollowUp(
                            id: "noi-uf",
                            prompt: "Start with an empty m x n water grid. Land cells now appear one at a time via add_land(r, c). After each addition, return the current number of islands.",
                            status: .unreviewed,
                            notes: "Union-Find; test duplicate add_land and a cell that merges 2–4 existing islands."
                        ),
                        PrepFollowUp(
                            id: "noi-8dir",
                            prompt: "Two land cells now count as connected diagonally as well as orthogonally, and you are not allowed to modify the caller's input grid.",
                            status: .unreviewed,
                            notes: "8-directional neighbors + separate visited set."
                        ),
                        PrepFollowUp(
                            id: "noi-stream",
                            prompt: "The grid is far too large to fit in memory at once — you can only read it one row at a time from a stream. How would you still count the islands?",
                            status: .unreviewed,
                            notes: "Row-by-row streaming + Union-Find over active frontier rows."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:course-schedule-ii", rank: 2, tier: 1, title: "Course Schedule II",
                    seedStatus: .done,
                    notes: "Kahn's working ~26 min. Priority follow-up coded (heap of (-priority, id)). Lattice tasking angle.",
                    followUps: [
                        PrepFollowUp(
                            id: "cs2-priority",
                            prompt: "When multiple tasks are ready to run at the same time, always pick the one with the highest priority (ties broken by smaller task ID). Return the execution order.",
                            status: .coded,
                            notes: "Min-heap keyed by (-priority, id)."
                        ),
                        PrepFollowUp(
                            id: "cs2-durations",
                            prompt: "Each task now has a known execution duration, and independent tasks can run in parallel with unlimited workers. What is the minimum total time to finish all tasks?",
                            status: .unreviewed,
                            notes: "Longest path / DP in topological order."
                        ),
                        PrepFollowUp(
                            id: "cs2-cycle-nodes",
                            prompt: "If no valid ordering exists, return the exact set of tasks stuck in a dependency cycle. Second: given an existing valid schedule, how would you efficiently check if a new prerequisite edge introduces a cycle?",
                            status: .unreviewed,
                            notes: "Remaining nodes after Kahn's / 3-state DFS; reachability check for incremental edge."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:video-stitching", rank: 3, tier: 1, title: "Video Stitching",
                    seedStatus: .attempted,
                    notes: "Sort by start; extend to farthest reach among clips starting <= current end; if no progress -> -1.",
                    followUps: [
                        PrepFollowUp(
                            id: "vs-clips",
                            prompt: "Instead of only returning the minimum count, return the actual sequence of clips chosen to cover [0, time] (or an empty list if impossible).",
                            status: .unreviewed,
                            notes: "Track winning clip index per chosen greedy jump."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:pacific-atlantic-water-flow", rank: 4, tier: 1, title: "Pacific Atlantic Water Flow",
                    seedStatus: .notDone,
                    notes: "2026 Anduril screen report ('water flowing across a grid'). Reverse multi-source BFS/DFS from each ocean border, intersect the two sets.",
                    followUps: [
                        PrepFollowUp(
                            id: "pawf-flow",
                            prompt: "For any cell, define its drainage basin as all cells from which water can flow into it. Find the largest drainage basin on the grid, making sure flat plateaus of equal elevation are handled accurately.",
                            status: .unreviewed,
                            notes: "Handle equal-elevation plateaus without cycles or double-counting."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:making-a-large-island", rank: 5, tier: 1, title: "Making A Large Island",
                    seedStatus: .attempted,
                    notes: "Label islands with ids + sizes; for each 0 sum distinct neighbor ids + 1. Watch all-0 (return 1) and all-1 (return n*n) grids.",
                    followUps: [
                        PrepFollowUp(
                            id: "mali-kflips",
                            prompt: "Suppose you may flip up to k water cells to land (and the grid may start as all land or all water). First verify your edge cases on all-0 and all-1 grids, then discuss how your design changes for general k.",
                            status: .unreviewed,
                            notes: "All-0 -> 1, all-1 -> n*n; deduplicate adjacent island IDs."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:shortest-path-in-binary-matrix", rank: 6, tier: 1, title: "Shortest Path in Binary Matrix",
                    seedStatus: .redo,
                    notes: "8-dir BFS; don't mutate caller grid across repeated calls; 1x1 edge. Dijkstra follow-up: init dist[start], push (cost, r, c), skip stale.",
                    followUps: [
                        PrepFollowUp(
                            id: "spbm-dijkstra",
                            prompt: "Instead of uniform step lengths, each passable cell now has a positive integer traversal cost (walls remain impassable). Return the minimum total cost from top-left to bottom-right moving in 8 directions, or -1 if unreachable.",
                            status: .unreviewed,
                            notes: "Dijkstra: init dist[start] = cost[0][0], push (cost, r, c), skip stale heap entries."
                        ),
                        PrepFollowUp(
                            id: "spbm-route",
                            prompt: "Instead of only returning the path length, return the actual ordered list of (row, col) coordinates along one shortest path from start to goal.",
                            status: .unreviewed,
                            notes: "Track parent pointers and reconstruct from goal back to start."
                        ),
                        PrepFollowUp(
                            id: "spbm-obstacles",
                            prompt: "You are now allowed to clear at most k blocked cells along your journey. Return the shortest path length from top-left to bottom-right, or -1 if still unreachable.",
                            status: .unreviewed,
                            notes: "State-space BFS over (r, c, remaining_k)."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:rotting-oranges", rank: 7, tier: 1, title: "Rotting Oranges",
                    seedStatus: .redo,
                    notes: "Multi-source BFS; watch empty-fresh-oranges edge case (return 0, not -1).",
                    followUps: [
                        PrepFollowUp(
                            id: "ro-walls",
                            prompt: "Each initial rotten source now has a unique ID and spreads at its own speed (minutes per step). For every fresh orange, report when it rots and which source infected it first.",
                            status: .unreviewed,
                            notes: "Multi-source Dijkstra carrying (time, source_id, r, c) with deterministic tie-breaking."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:design-circular-queue", rank: 8, tier: 1, title: "Design Circular Queue",
                    seedStatus: .notDone,
                    notes: "Reported as Anduril debugging / state-machine task (ring buffer). Watch head/tail/count invariants, full vs empty, modulo wrap.",
                    followUps: [
                        PrepFollowUp(
                            id: "dcq-resize",
                            prompt: "Extend your ring buffer with two modes: (1) an overwrite-oldest mode when full instead of rejecting writes, and (2) a resize operation that doubles capacity while preserving FIFO order.",
                            status: .unreviewed,
                            notes: "Check wraparound copy order on resize and full vs empty invariants."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:maximum-number-of-visible-points", rank: 9, tier: 1, title: "Maximum Number of Visible Points",
                    seedStatus: .redo,
                    notes: "Key: atan2 -> degrees, sort, append angle+360 (or modular PBC window), sliding window; count observer points separately.",
                    followUps: [
                        PrepFollowUp(
                            id: "mvp-eps",
                            prompt: "Suppose points lie right on the boundary of the field of view, or multiple points share your exact standing coordinates. Ensure floating-point rounding never drops valid boundary points and observer points are counted accurately.",
                            status: .unreviewed,
                            notes: "1e-9 epsilon tolerance on window bound; count observer-coincident points separately."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:find-median-from-data-stream", rank: 10, tier: 1, title: "Find Median from Data Stream",
                    seedStatus: .redo,
                    notes: "Reported in 2026 screens. Quick clean retype: two heaps, add O(log n), median O(1).",
                    followUps: [
                        PrepFollowUp(
                            id: "fmds-window",
                            prompt: "Two extensions: (1) maintain the median of only the most recent k numbers in the stream instead of all numbers ever seen; (2) what if every incoming integer is guaranteed to lie in [0, 100]?",
                            status: .unreviewed,
                            notes: "Sliding window median with lazy heap deletion; fixed 101-bucket frequency array for [0, 100]."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:daily-temperatures", rank: 11, tier: 1, title: "Daily Temperatures",
                    seedStatus: .done,
                    notes: "Base monotonic stack done (12m clean). Focus on circular & streaming follow-ups.",
                    followUps: [
                        PrepFollowUp(
                            id: "dt-circular",
                            prompt: "The temperature schedule now wraps around circularly — after the last day, you keep checking from day 0. For each day, find how many days until a strictly warmer temperature (or 0 if none exists).",
                            status: .unreviewed,
                            notes: "Iterate 2n using index i % n on monotonic stack."
                        ),
                        PrepFollowUp(
                            id: "dt-stream",
                            prompt: "Readings now arrive one at a time in a live stream rather than all upfront. As each new reading arrives, emit (day_index, wait_days) for every earlier day that just found its first warmer day.",
                            status: .unreviewed,
                            notes: "Maintain monotonic stack of (day_index, temp) across streaming events."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:shortest-word-distance-ii", rank: 12, tier: 1, title: "Shortest Word Distance II",
                    seedStatus: .redo,
                    notes: "word -> sorted index lists, two-pointer merge advancing the smaller; watch index bounds.",
                    followUps: [
                        PrepFollowUp(
                            id: "swd2-cache",
                            prompt: "Your shortest(word1, word2) method is now called millions of times, often repeating hot pairs or pairing a rare word (10 occurrences) with a common word (100,000 occurrences). How do you optimize both average and worst-case query time?",
                            status: .unreviewed,
                            notes: "Memoize canonical pairs + binary search into the larger sorted index list when sizes are asymmetric."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:heaters", rank: 13, tier: 1, title: "Heaters",
                    seedStatus: .asked,
                    notes: "ASKED IN NOV 19 SCREEN ('towers & border crossings'). Bisect version solid; fixed crossing left of only tower -> inf.",
                    alreadyAsked: true,
                    followUps: [
                        PrepFollowUp(
                            id: "ht-most",
                            prompt: "Given a fixed coverage radius r, which single tower covers the most border crossings?",
                            status: .canExplain,
                            notes: "Sort crossings; for each tower t, count = bisect_right(c, t+r) - bisect_left(c, t-r)."
                        ),
                    ]
                ),

                // MARK: Tier 2 — Secondary / Backup Coverage
                PrepTargetItem(
                    itemID: "lc:shortest-word-distance", rank: 14, tier: 2, title: "Shortest Word Distance",
                    seedStatus: .redo,
                    notes: "Warm-up for Shortest Word Distance II (last-seen indices starting at None).",
                    followUps: [
                        PrepFollowUp(
                            id: "swd-same",
                            prompt: "What if word1 and word2 are allowed to be the exact same word (still requiring two distinct positions in the list)?",
                            status: .unreviewed
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:course-schedule", rank: 15, tier: 2, title: "Course Schedule",
                    seedStatus: .done,
                    notes: "Subset of Course Schedule II (cycle detection baseline).",
                    followUps: [
                        PrepFollowUp(
                            id: "cs1-dynamic",
                            prompt: "Prerequisites now arrive one edge at a time; after each addition, immediately report whether the dependency graph is still cycle-free.",
                            status: .unreviewed
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:number-of-distinct-islands", rank: 16, tier: 2, title: "Number of Distinct Islands",
                    seedStatus: .redo,
                    notes: "Solved in 19m incl. rotation/mirror; backup if ahead on Tier 1.",
                    followUps: [
                        PrepFollowUp(
                            id: "ndi-rot",
                            prompt: "Two islands now count as the same shape even if one is a rotation (90/180/270 degrees) or mirror reflection of the other. Return the number of unique shapes.",
                            status: .canExplain,
                            notes: "Canonicalize all 8 dihedral symmetries."
                        ),
                    ]
                ),
                PrepTargetItem(itemID: "lc:lru-cache", rank: 17, tier: 2, title: "LRU Cache", seedStatus: .notDone, notes: "Doubly-linked list + dict (or OrderedDict)."),
                PrepTargetItem(itemID: "lc:time-based-key-value-store", rank: 18, tier: 2, title: "Time Based Key-Value Store", seedStatus: .notDone, notes: "Dict of sorted (ts, val) lists + bisect_right."),
                PrepTargetItem(itemID: "lc:evaluate-reverse-polish-notation", rank: 19, tier: 2, title: "Evaluate Reverse Polish Notation", seedStatus: .notDone, notes: "2026 report (RPN/prefix calculator); watch Python negative int truncation int(a/b)."),
                PrepTargetItem(itemID: "lc:search-suggestions-system", rank: 20, tier: 2, title: "Search Suggestions System", seedStatus: .notDone, notes: "Trie or sort + bisect_left."),
                PrepTargetItem(itemID: "lc:accounts-merge", rank: 21, tier: 2, title: "Accounts Merge", seedStatus: .redo, notes: "Union-Find practice."),
                PrepTargetItem(itemID: "lc:meeting-rooms-ii", rank: 22, tier: 2, title: "Meeting Rooms II", seedStatus: .redo, notes: "Forgot to sort intervals first."),
                PrepTargetItem(itemID: "lc:merge-intervals", rank: 23, tier: 2, title: "Merge Intervals", seedStatus: .done, notes: "Done."),
                PrepTargetItem(itemID: "lc:merge-k-sorted-lists", rank: 24, tier: 2, title: "Merge k Sorted Lists", seedStatus: .done, notes: "Done; remember tie-break counter in Python heapq."),
                PrepTargetItem(itemID: "lc:balanced-binary-tree", rank: 25, tier: 2, title: "Balanced Binary Tree", seedStatus: .redo, notes: "Binary tree vs BST was a concept gap."),
                PrepTargetItem(itemID: "lc:binary-tree-inorder-traversal", rank: 26, tier: 2, title: "Binary Tree Inorder Traversal", seedStatus: .redo, notes: "Iterative stack traversal."),
                PrepTargetItem(itemID: "lc:insert-into-a-sorted-circular-linked-list", rank: 27, tier: 2, title: "Insert into a Sorted Circular Linked List", seedStatus: .redo, notes: "Wrap point prev > curr + full-lap check."),
                PrepTargetItem(itemID: "lc:network-delay-time", rank: 28, tier: 2, title: "Network Delay Time", seedStatus: .redo, notes: "Dijkstra template drill."),
                PrepTargetItem(itemID: "lc:path-with-minimum-effort", rank: 29, tier: 2, title: "Path With Minimum Effort", seedStatus: .redo, notes: "Grid Dijkstra (minimax edge weight)."),
                PrepTargetItem(
                    itemID: "lc:group-anagrams", rank: 30, tier: 2, title: "Group Anagrams",
                    seedStatus: .done,
                    notes: "Know the 26-count tuple key (O(nk) vs O(nk log k)).",
                    followUps: [
                        PrepFollowUp(
                            id: "ga-unicode",
                            prompt: "Input strings can now contain arbitrary Unicode characters rather than only lowercase English letters. Adapt your solution and discuss the trade-off.",
                            status: .unreviewed,
                            notes: "Sorted tuple of Counter items or sorted string instead of 26-int tuple."
                        ),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:brace-expansion", rank: 31, tier: 2, title: "Brace Expansion",
                    seedStatus: .redo,
                    notes: "String parsing was new; redo only if ahead on higher-frequency items.",
                    followUps: [
                        PrepFollowUp(
                            id: "be-nested",
                            prompt: "Braces can now be arbitrarily nested and concatenated (e.g. '{a,b}{c,{d,e}}'). Return the sorted list of all unique expanded strings.",
                            status: .unreviewed,
                            notes: "Brace Expansion II — recursive descent or stack parsing."
                        ),
                    ]
                ),
            ],
            updatedAt: now,
            seedVersion: currentAndurilSeedVersion
        )
    }

    /// Non-destructively upgrades older Anduril seeds (`seedVersion < currentAndurilSeedVersion`)
    /// while preserving follow-up progress marks, custom follow-ups, custom dates (v2+), and extra items.
    public static func mergeSeedV2(into existing: PrepTargetList, now: Date = Date(), calendar: Calendar = .current) -> PrepTargetList {
        guard existing.id == andurilSeedID, (existing.seedVersion ?? 1) < currentAndurilSeedVersion else {
            return existing
        }
        let prevVersion = existing.seedVersion ?? 1
        let fresh = andurilFinal(now: now, calendar: calendar)
        let oldByID = Dictionary(existing.items.map { ($0.itemID, $0) }, uniquingKeysWith: { a, _ in a })

        func statusRank(_ s: PrepFollowUp.Status) -> Int {
            switch s {
            case .unreviewed: return 0
            case .canExplain: return 1
            case .coded: return 2
            }
        }

        var mergedItems: [PrepTargetItem] = []
        var seen = Set<String>()
        for var seedItem in fresh.items {
            seen.insert(seedItem.itemID)
            if let old = oldByID[seedItem.itemID] {
                let oldFUsByID = Dictionary(old.followUps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                var mergedFUs: [PrepFollowUp] = []
                var seenFU = Set<String>()
                for var fu in seedItem.followUps {
                    seenFU.insert(fu.id)
                    if let prev = oldFUsByID[fu.id] {
                        if statusRank(prev.status) > statusRank(fu.status) {
                            fu.status = prev.status
                            fu.updatedAt = prev.updatedAt
                        }
                        if !prev.notes.isEmpty { fu.notes = prev.notes }
                    }
                    mergedFUs.append(fu)
                }
                for extraFU in old.followUps where !seenFU.contains(extraFU.id) {
                    mergedFUs.append(extraFU)
                }
                seedItem.followUps = mergedFUs
                seedItem.alreadyAsked = seedItem.alreadyAsked || old.alreadyAsked
            }
            mergedItems.append(seedItem)
        }
        for extra in existing.items where !seen.contains(extra.itemID) {
            mergedItems.append(extra)
        }

        var out = existing
        if prevVersion < 2 || out.interviewDate == nil {
            out.interviewDate = fresh.interviewDate
        }
        out.items = mergedItems
        out.seedVersion = currentAndurilSeedVersion
        out.updatedAt = now
        return out
    }
}
