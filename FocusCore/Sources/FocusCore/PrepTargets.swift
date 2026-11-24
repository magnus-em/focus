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

    public init(itemID: String, rank: Int, tier: Int = 1, title: String,
                seedStatus: SeedStatus = .notDone, notes: String = "",
                alreadyAsked: Bool = false, followUps: [PrepFollowUp] = []) {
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

    public init(id: String = UUID().uuidString, company: String, role: String = "SWE Intern Final",
                track: ProblemDomain = .swe, interviewDate: Date? = nil, active: Bool = true,
                roundNotes: String = "", weaknessChecklist: [String] = [], genericFollowUps: [String] = [],
                items: [PrepTargetItem] = [], updatedAt: Date = Date()) {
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
    }

    public func isInFinalWindow(at now: Date = Date(), windowDays: Int = 21) -> Bool {
        if active { return true }
        guard let d = interviewDate else { return false }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: now),
                                                   to: Calendar.current.startOfDay(for: d)).day ?? 999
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
        public var isCleanlyMastered: Bool
    }

    /// Ranks a company target list strictly by `tier + frequency rank × need`
    /// (unclean / needed help / over-time / uncoded follow-ups / stale).
    public static func rankedQueue(list: PrepTargetList,
                                   catalogByID: [String: PrepItem],
                                   reps: [PrepRep],
                                   states: [String: PrepScheduler.ReviewState],
                                   todayDoneIDs: Set<String> = [],
                                   skippedIDs: Set<String> = [],
                                   now: Date = Date(),
                                   calendar: Calendar = .current) -> [RankedTarget] {
        let repsByItem = Dictionary(grouping: reps.filter { !$0.unrated }, by: \.itemID)
        var out: [RankedTarget] = []

        for t in list.items {
            guard !t.alreadyAsked,
                  !todayDoneIDs.contains(t.itemID),
                  !skippedIDs.contains(t.itemID),
                  let item = catalogByID[t.itemID] else { continue }

            let state = states[t.itemID]
            let itemReps = (repsByItem[t.itemID] ?? []).sorted { $0.date < $1.date }
            let lastRep = itemReps.last

            // Determine clean state from live reps first, falling back to imported tracker seedStatus.
            let cleanLive = lastRep.map { $0.isInterviewReady } ?? false
            let hasDifferentDayClean = state?.hasDistinctDayCleanRedo ?? false
            let baseClean = lastRep != nil ? (cleanLive && hasDifferentDayClean) : (t.seedStatus == .done)
            let uncodedFUs = t.uncodedFollowUps

            // Base priority: Tier 1 dominates Tier 2; higher frequency rank (#1 > #13) gets strong boost.
            let tierBase = t.tier == 1 ? 100.0 : 35.0
            let rankFactor = 1.0 + 1.8 / Double(max(1, t.rank))

            var needMultiplier = 1.0
            var reasons: [String] = ["\(list.company.split(separator: " ").first.map(String.init) ?? list.company) #\(t.rank)"]

            if let last = lastRep {
                let daysSince = max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: last.date),
                                                               to: calendar.startOfDay(for: now)).day ?? 0)
                if last.rating == .struggled || last.usedHelp || last.effectiveHintLevel > 0 {
                    needMultiplier = 2.6
                    let hintDesc = last.effectiveHintLevel > 0 ? "hint lvl \(last.effectiveHintLevel)" : "needed help"
                    reasons.append("last attempt \(hintDesc)")
                } else if last.rating == .shaky || last.onPace == false {
                    needMultiplier = 2.2
                    reasons.append(last.onPace == false ? "over target pace" : "shaky last rep")
                } else if !hasDifferentDayClean {
                    needMultiplier = 1.65
                    reasons.append("needs clean different-day redo")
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
                if daysSince >= 2 && needMultiplier >= 1.4 {
                    reasons.append("\(daysSince)d ago")
                }
            } else {
                // No live rated reps yet — honor the imported tracker seed status.
                switch t.seedStatus {
                case .redo:
                    needMultiplier = 2.5
                    reasons.append("REDO")
                case .attempted:
                    needMultiplier = 2.4
                    reasons.append("coded with help")
                case .notDone:
                    needMultiplier = t.tier == 1 ? 2.1 : 1.5
                    reasons.append("not attempted yet")
                case .done:
                    if !uncodedFUs.isEmpty {
                        needMultiplier = 1.55
                        reasons.append("base done · follow-up: \(uncodedFUs[0].prompt)")
                    } else {
                        needMultiplier = 0.45
                        reasons.append("done · quick refresh")
                    }
                case .asked:
                    needMultiplier = 0.1
                }
            }

            if let fu = t.nextFollowUp, !reasons.contains(where: { $0.contains("follow-up:") }) && needMultiplier >= 1.5 {
                let shortFU = fu.prompt.count > 46 ? String(fu.prompt.prefix(45)) + "…" : fu.prompt
                reasons.append("next follow-up: \(shortFU)")
            }

            let urgency = tierBase * rankFactor * needMultiplier
            out.append(RankedTarget(
                target: t,
                item: item,
                urgency: urgency,
                reason: reasons.joined(separator: " · "),
                nextFollowUp: t.nextFollowUp,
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

// MARK: - Editable Default Seed: Anduril SWE Intern Final (Nov 23, 2026)

public enum PrepTargetSeeds {
    /// Seeds the user's real Anduril Software Platform (Lattice) final-round tracker into
    /// editable JSON (`Focus/prep/targets.json`) so it works immediately and stays 100% user-editable.
    public static func andurilFinal(now: Date = Date()) -> PrepTargetList {
        let provisionalDate = Calendar.current.date(byAdding: .day, value: 11, to: Calendar.current.startOfDay(for: now))
        return PrepTargetList(
            id: "anduril-swe-intern-final-2026",
            company: "Anduril (Lattice)",
            role: "SWE Intern Final Round",
            track: .swe,
            interviewDate: provisionalDate,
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
                // MARK: Tier 1 (Ranked by frequency)
                PrepTargetItem(
                    itemID: "lc:number-of-islands", rank: 1, tier: 1, title: "Number of Islands",
                    seedStatus: .redo,
                    notes: "Nov 18 mock: flood fill right after 3 bugs + missing return. Union-find crashed on find(tuple) vs find(*tuple); tested only non-merging reveals. Redo base + union-find from blank; test a merging reveal.",
                    followUps: [
                        PrepFollowUp(id: "noi-uf", prompt: "Land appears one cell at a time (Union-Find; test a merging reveal)", status: .unreviewed),
                        PrepFollowUp(id: "noi-8dir", prompt: "8-directional diagonals + no grid mutation (visited set)", status: .unreviewed),
                        PrepFollowUp(id: "noi-stream", prompt: "Grid too big for memory (row-by-row streaming + Union-Find)", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:course-schedule-ii", rank: 2, tier: 1, title: "Course Schedule II",
                    seedStatus: .done,
                    notes: "Kahn's working ~26 min. Priority follow-up coded (heap of (-priority, id)). Lattice tasking angle.",
                    followUps: [
                        PrepFollowUp(id: "cs2-priority", prompt: "Tie-break / priority order (heap of (-priority, id))", status: .coded),
                        PrepFollowUp(id: "cs2-durations", prompt: "Task durations → earliest finish time (longest path in topo order)", status: .unreviewed),
                        PrepFollowUp(id: "cs2-cycle-nodes", prompt: "Which tasks are on a cycle? / Does adding a new edge create a cycle?", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:course-schedule", rank: 3, tier: 1, title: "Course Schedule",
                    seedStatus: .done,
                    notes: "Cycle detection baseline paired with Course Schedule II.",
                    followUps: [
                        PrepFollowUp(id: "cs1-dynamic", prompt: "Incremental dependency edge queries", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:video-stitching", rank: 4, tier: 1, title: "Video Stitching",
                    seedStatus: .attempted,
                    notes: "Coded Nov 23 with help: sort by start; extend to farthest reach among clips starting <= current end; if no progress -> -1.",
                    followUps: [
                        PrepFollowUp(id: "vs-clips", prompt: "Return the actual clips used (track best clip index per jump)", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:heaters", rank: 5, tier: 1, title: "Heaters",
                    seedStatus: .asked,
                    notes: "ASKED IN NOV 19 SCREEN ('towers & border crossings'). Bisect version solid; fixed crossing left of only tower -> inf. Earlier 2-ptr bug: < vs <= on duplicates.",
                    alreadyAsked: true,
                    followUps: [
                        PrepFollowUp(id: "ht-most", prompt: "At radius r, which tower covers the most crossings? bisect_right(c, t+r) - bisect_left(c, t-r)", status: .canExplain),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:daily-temperatures", rank: 6, tier: 1, title: "Daily Temperatures",
                    seedStatus: .done,
                    notes: "Base monotonic stack done. Focus on follow-ups only.",
                    followUps: [
                        PrepFollowUp(id: "dt-circular", prompt: "Circular array (iterate 2n, index i % n)", status: .unreviewed),
                        PrepFollowUp(id: "dt-stream", prompt: "Streaming readings (emit answers as warmer temps arrive)", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:shortest-word-distance", rank: 7, tier: 1, title: "Shortest Word Distance",
                    seedStatus: .redo,
                    notes: "Needed hints for last-seen indices (start at None, update best in both branches).",
                    followUps: [
                        PrepFollowUp(id: "swd-same", prompt: "Shortest Word Distance III: word1 == word2", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:shortest-word-distance-ii", rank: 8, tier: 1, title: "Shortest Word Distance II",
                    seedStatus: .redo,
                    notes: "word -> sorted index lists, two-pointer merge advancing the smaller; first version crashed on bounds.",
                    followUps: [
                        PrepFollowUp(id: "swd2-cache", prompt: "Called millions of times: memoize frequent pairs or binary search when lists are asymmetric", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:group-anagrams", rank: 9, tier: 1, title: "Group Anagrams",
                    seedStatus: .done,
                    notes: "Know the 26-count tuple key (O(nk) vs O(nk log k)).",
                    followUps: [
                        PrepFollowUp(id: "ga-unicode", prompt: "Arbitrary Unicode characters (sorted tuple of Counter items or frozenset)", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:maximum-number-of-visible-points", rank: 10, tier: 1, title: "Maximum Number of Visible Points",
                    seedStatus: .redo,
                    notes: "Hard, recent. Done with heavy help (~90m). Key: atan2 -> degrees, sort, append angle+360, sliding window; count observer points separately. Cap next attempt at 30 min.",
                    followUps: [
                        PrepFollowUp(id: "mvp-eps", prompt: "Floating-point boundary precision (1e-9 epsilon) and observer-point edge case", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:making-a-large-island", rank: 11, tier: 1, title: "Making A Large Island",
                    seedStatus: .attempted,
                    notes: "Attempted Nov 18 with help: label islands with ids + sizes; for each 0 sum distinct neighbor ids + 1. Bugs: didn't track max across cells; crashed on all-zero grid (should return 1).",
                    followUps: [
                        PrepFollowUp(id: "mali-kflips", prompt: "What if all 1s (return n*n) or all 0s (return 1)? Write asserts first.", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:shortest-path-in-binary-matrix", rank: 12, tier: 1, title: "Shortest Path in Binary Matrix",
                    seedStatus: .redo,
                    notes: "BFS fine; 1x1 special-case bugs. Dijkstra follow-up (terrain costs): forgot dist[start] init; heappush needs a tuple. Template: pop -> skip stale -> return if goal -> relax.",
                    followUps: [
                        PrepFollowUp(id: "spbm-dijkstra", prompt: "Weighted terrain costs (Dijkstra: init dist[start], push (cost, r, c), skip stale)", status: .unreviewed),
                        PrepFollowUp(id: "spbm-route", prompt: "Return the actual shortest path (parent pointers)", status: .unreviewed),
                        PrepFollowUp(id: "spbm-obstacles", prompt: "Clear up to k obstacles (BFS over (r, c, k))", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:number-of-distinct-islands", rank: 13, tier: 1, title: "Number of Distinct Islands",
                    seedStatus: .redo,
                    notes: "Correct in 19m incl. rotation/mirror, but wrote no tests. Redo with asserts first.",
                    followUps: [
                        PrepFollowUp(id: "ndi-rot", prompt: "Canonicalize 8 dihedral symmetries (rotations + reflections)", status: .canExplain),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:rotting-oranges", rank: 14, tier: 1, title: "Rotting Oranges",
                    seedStatus: .redo,
                    notes: "Multi-source BFS; watch empty-fresh-oranges edge case (return 0, not -1).",
                    followUps: [
                        PrepFollowUp(id: "ro-walls", prompt: "Track which source infected each cell / variable spread speeds (Dijkstra)", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:brace-expansion", rank: 15, tier: 1, title: "Brace Expansion",
                    seedStatus: .redo,
                    notes: "String parsing was new; redo only if ahead on higher-frequency items.",
                    followUps: [
                        PrepFollowUp(id: "be-nested", prompt: "Nested braces (Brace Expansion II) via recursive descent / stack", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(
                    itemID: "lc:find-median-from-data-stream", rank: 16, tier: 1, title: "Find Median from Data Stream",
                    seedStatus: .redo,
                    notes: "Reported in 2026 screens. Quick 10-min retype: two heaps, add O(log n), median O(1).",
                    followUps: [
                        PrepFollowUp(id: "fmds-window", prompt: "Sliding window median / lazy heap deletion / numbers in [0, 100]", status: .unreviewed),
                    ]
                ),

                // MARK: Tier 2 (Concept Coverage)
                PrepTargetItem(
                    itemID: "lc:pacific-atlantic-water-flow", rank: 17, tier: 2, title: "Pacific Atlantic Water Flow",
                    seedStatus: .notDone,
                    notes: "NEW — reported as 'water flowing across a grid' in 2026 phone screen. Reverse multi-source BFS from each ocean border, intersect the two sets.",
                    followUps: [
                        PrepFollowUp(id: "pawf-flow", prompt: "Return drainage basin size / handle flat plateaus accurately", status: .unreviewed),
                    ]
                ),
                PrepTargetItem(itemID: "lc:accounts-merge", rank: 18, tier: 2, title: "Accounts Merge", seedStatus: .redo, notes: "Union-Find practice."),
                PrepTargetItem(itemID: "lc:meeting-rooms-ii", rank: 19, tier: 2, title: "Meeting Rooms II", seedStatus: .redo, notes: "Forgot to sort intervals first."),
                PrepTargetItem(itemID: "lc:merge-intervals", rank: 20, tier: 2, title: "Merge Intervals", seedStatus: .done, notes: "Done."),
                PrepTargetItem(itemID: "lc:merge-k-sorted-lists", rank: 21, tier: 2, title: "Merge k Sorted Lists", seedStatus: .done, notes: "Done; remember tie-break counter in Python heapq."),
                PrepTargetItem(itemID: "lc:balanced-binary-tree", rank: 22, tier: 2, title: "Balanced Binary Tree", seedStatus: .redo, notes: "Binary tree vs BST was a concept gap."),
                PrepTargetItem(itemID: "lc:binary-tree-inorder-traversal", rank: 23, tier: 2, title: "Binary Tree Inorder Traversal", seedStatus: .redo, notes: "Iterative stack traversal."),
                PrepTargetItem(itemID: "lc:insert-into-a-sorted-circular-linked-list", rank: 24, tier: 2, title: "Insert into a Sorted Circular Linked List", seedStatus: .redo, notes: "Wrap point prev > curr + full-lap check."),
                PrepTargetItem(itemID: "lc:network-delay-time", rank: 25, tier: 2, title: "Network Delay Time", seedStatus: .redo, notes: "Dijkstra template drill."),
                PrepTargetItem(itemID: "lc:path-with-minimum-effort", rank: 26, tier: 2, title: "Path With Minimum Effort", seedStatus: .redo, notes: "Grid Dijkstra (minimax edge weight)."),
                PrepTargetItem(itemID: "lc:evaluate-reverse-polish-notation", rank: 27, tier: 2, title: "Evaluate Reverse Polish Notation", seedStatus: .notDone, notes: "2026 report (RPN/prefix calculator); watch Python negative int truncation int(a/b)."),
                PrepTargetItem(itemID: "lc:time-based-key-value-store", rank: 28, tier: 2, title: "Time Based Key-Value Store", seedStatus: .notDone, notes: "Dict of sorted (ts, val) lists + bisect_right."),
                PrepTargetItem(itemID: "lc:search-suggestions-system", rank: 29, tier: 2, title: "Search Suggestions System", seedStatus: .notDone, notes: "Trie or sort + bisect_left."),
                PrepTargetItem(itemID: "lc:lru-cache", rank: 30, tier: 2, title: "LRU Cache", seedStatus: .notDone, notes: "Doubly-linked list + dict (or OrderedDict)."),
                PrepTargetItem(itemID: "lc:design-circular-queue", rank: 31, tier: 2, title: "Design Circular Queue", seedStatus: .notDone, notes: "Ring buffer — also reported as Anduril debugging task."),
            ],
            updatedAt: now
        )
    }
}
