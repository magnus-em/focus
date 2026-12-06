import Foundation

/// File-backed protocol turning Focus into a clean harness around any frontier model
/// (Gemini 4 Neon, Claude Code, Codex) via `Focus/agent/snapshot.json` (read-only export)
/// and `Focus/agent/inbox.jsonl` (idempotent write-back commands ingested by Focus.app).
public enum AgentHarness {
    // MARK: - Outgoing Live State Snapshot (`Focus/agent/snapshot.json`)

    public struct Snapshot: Codable, Equatable, Sendable {
        public struct TimerState: Codable, Equatable, Sendable {
            public var active: Bool
            public var onBreak: Bool
            public var paused: Bool
            public var category: String
            public var elapsedMinutes: Double
            public var streakMinutes: Int
            public var bestStreakToday: Int
            public var liveReading: String?

            public init(active: Bool, onBreak: Bool, paused: Bool, category: String,
                        elapsedMinutes: Double, streakMinutes: Int, bestStreakToday: Int,
                        liveReading: String? = nil) {
                self.active = active; self.onBreak = onBreak; self.paused = paused
                self.category = category; self.elapsedMinutes = elapsedMinutes
                self.streakMinutes = streakMinutes; self.bestStreakToday = bestStreakToday
                self.liveReading = liveReading
            }
        }

        public struct TodaySummary: Codable, Equatable, Sendable {
            public var day: String
            public var focusMinutes: Double
            public var dailyGoalMinutes: Double
            public var adminMinutes: Double
            public var byCategoryMinutes: [String: Double]
            public var topAccomplishments: [String]
            public var zeroStudyStreakDays: Int
            public var recent7DayFocusMinutes: [String: Double]

            public init(day: String, focusMinutes: Double, dailyGoalMinutes: Double, adminMinutes: Double,
                        byCategoryMinutes: [String: Double], topAccomplishments: [String],
                        zeroStudyStreakDays: Int, recent7DayFocusMinutes: [String: Double]) {
                self.day = day; self.focusMinutes = focusMinutes; self.dailyGoalMinutes = dailyGoalMinutes
                self.adminMinutes = adminMinutes; self.byCategoryMinutes = byCategoryMinutes
                self.topAccomplishments = topAccomplishments; self.zeroStudyStreakDays = zeroStudyStreakDays
                self.recent7DayFocusMinutes = recent7DayFocusMinutes
            }
        }

        public struct GoalStatus: Codable, Equatable, Sendable {
            public var title: String
            public var why: String
            public var avoided: Bool
            public var todayMinutes: Double
            public var dailyMinimum: Double?
            public var weeklyHoursTarget: Double?

            public init(title: String, why: String, avoided: Bool, todayMinutes: Double,
                        dailyMinimum: Double?, weeklyHoursTarget: Double?) {
                self.title = title; self.why = why; self.avoided = avoided
                self.todayMinutes = todayMinutes; self.dailyMinimum = dailyMinimum
                self.weeklyHoursTarget = weeklyHoursTarget
            }
        }

        public struct PrepDigest: Codable, Equatable, Sendable {
            public struct DueItem: Codable, Equatable, Sendable {
                public var itemID: String
                public var title: String
                public var track: String
                public var topic: String
                public var lastRating: String
                public var failureMode: String?

                public init(itemID: String, title: String, track: String, topic: String,
                            lastRating: String, failureMode: String?) {
                    self.itemID = itemID; self.title = title; self.track = track
                    self.topic = topic; self.lastRating = lastRating; self.failureMode = failureMode
                }
            }

            public struct RecentRep: Codable, Equatable, Sendable {
                public var date: Date
                public var itemID: String
                public var title: String
                public var track: String
                public var topic: String
                public var rating: String
                public var minutes: Double?
                public var coldUnassisted: Bool
                public var aiAssisted: Bool
                public var hintLevel: Int
                public var failureMode: String?
                public var notes: String
                public var mode: String?
                public var approaches: [String]?
                /// Set while the user's "do it again soon" request for this rep is still open.
                public var redoAt: Date?

                public init(date: Date, itemID: String, title: String, track: String, topic: String,
                            rating: String, minutes: Double?, coldUnassisted: Bool, aiAssisted: Bool,
                            hintLevel: Int, failureMode: String?, notes: String,
                            mode: String? = nil, approaches: [String]? = nil, redoAt: Date? = nil) {
                    self.date = date; self.itemID = itemID; self.title = title; self.track = track
                    self.topic = topic; self.rating = rating; self.minutes = minutes
                    self.coldUnassisted = coldUnassisted; self.aiAssisted = aiAssisted
                    self.hintLevel = hintLevel; self.failureMode = failureMode; self.notes = notes
                    self.mode = mode; self.approaches = approaches; self.redoAt = redoAt
                }
            }

            public struct DetectedUnlogged: Codable, Equatable, Sendable {
                public var itemID: String
                public var title: String
                public var activeMinutes: Int
                public var lastSeen: Date
                public var sourceHint: String

                public init(itemID: String, title: String, activeMinutes: Int, lastSeen: Date, sourceHint: String) {
                    self.itemID = itemID; self.title = title; self.activeMinutes = activeMinutes
                    self.lastSeen = lastSeen; self.sourceHint = sourceHint
                }
            }

            public var todayMinutes: Double
            public var dailyTargetMinutes: Int
            public var weekTrackMinutes: [String: Double]
            public var coldUnassistedRate28d: Double?
            public var coldUnassistedCount28d: Int
            public var aiAssistedCount28d: Int
            public var assertsFirstRate28d: Double?
            public var zeroHintRate28d: Double?
            public var activeTargetCompany: String?
            public var activeTargetSummary: String?
            public var topDueRedos: [DueItem]
            public var weakestTopics: [String]
            public var topFailureModes: [String]
            public var recentReps: [RecentRep]
            public var todayLoggedReps: [RecentRep]?
            public var todayDetectedUnlogged: [DetectedUnlogged]?

            public init(todayMinutes: Double, dailyTargetMinutes: Int, weekTrackMinutes: [String: Double],
                        coldUnassistedRate28d: Double?, coldUnassistedCount28d: Int, aiAssistedCount28d: Int,
                        assertsFirstRate28d: Double?, zeroHintRate28d: Double?,
                        activeTargetCompany: String?, activeTargetSummary: String?,
                        topDueRedos: [DueItem], weakestTopics: [String], topFailureModes: [String],
                        recentReps: [RecentRep],
                        todayLoggedReps: [RecentRep]? = nil,
                        todayDetectedUnlogged: [DetectedUnlogged]? = nil) {
                self.todayMinutes = todayMinutes; self.dailyTargetMinutes = dailyTargetMinutes
                self.weekTrackMinutes = weekTrackMinutes
                self.coldUnassistedRate28d = coldUnassistedRate28d
                self.coldUnassistedCount28d = coldUnassistedCount28d
                self.aiAssistedCount28d = aiAssistedCount28d
                self.assertsFirstRate28d = assertsFirstRate28d
                self.zeroHintRate28d = zeroHintRate28d
                self.activeTargetCompany = activeTargetCompany
                self.activeTargetSummary = activeTargetSummary
                self.topDueRedos = topDueRedos
                self.weakestTopics = weakestTopics
                self.topFailureModes = topFailureModes
                self.recentReps = recentReps
                self.todayLoggedReps = todayLoggedReps
                self.todayDetectedUnlogged = todayDetectedUnlogged
            }
        }

        public struct CourseDigest: Codable, Equatable, Sendable {
            public var code: String
            public var name: String
            public var category: String
            public var daysUntilExam: Int?
            public var nextExamKind: String?
            public var recentMinutes7d: Double
            public var openShaky: [String]
            public var recommendedAction: String

            public init(code: String, name: String, category: String, daysUntilExam: Int?,
                        nextExamKind: String?, recentMinutes7d: Double, openShaky: [String],
                        recommendedAction: String) {
                self.code = code; self.name = name; self.category = category
                self.daysUntilExam = daysUntilExam; self.nextExamKind = nextExamKind
                self.recentMinutes7d = recentMinutes7d; self.openShaky = openShaky
                self.recommendedAction = recommendedAction
            }
        }

        public struct RecruitingDigest: Codable, Equatable, Sendable {
            public var appliedThisWeek: Int
            public var interviewingCount: Int
            public var staleFollowUps: Int
            public var upcomingEvents: [String]

            public init(appliedThisWeek: Int, interviewingCount: Int, staleFollowUps: Int, upcomingEvents: [String]) {
                self.appliedThisWeek = appliedThisWeek; self.interviewingCount = interviewingCount
                self.staleFollowUps = staleFollowUps; self.upcomingEvents = upcomingEvents
            }
        }

        public struct WorkingThreadDigest: Codable, Equatable, Sendable {
            public var id: String
            public var title: String
            public var category: String
            public var course: String?
            public var state: String
            public var priority: Int
            public var pinned: Bool
            public var artifacts: [String]
            public var keywords: [String]
            public var lastSeenAt: Date

            public init(id: String, title: String, category: String, course: String? = nil,
                        state: String, priority: Int, pinned: Bool = false,
                        artifacts: [String] = [], keywords: [String] = [], lastSeenAt: Date = Date()) {
                self.id = id; self.title = title; self.category = category; self.course = course
                self.state = state; self.priority = priority; self.pinned = pinned
                self.artifacts = artifacts; self.keywords = keywords; self.lastSeenAt = lastSeenAt
            }
        }

        public var generatedAt: Date
        public var timer: TimerState
        public var today: TodaySummary
        public var calendar: Strategist.CalendarWindow
        public var lifeContext: Strategist.LifeContext
        public var northStar: Strategist.NorthStar
        public var strategistPlan: Strategist.ContingencyPlan?
        public var goals: [GoalStatus]
        public var prep: PrepDigest
        public var courses: [CourseDigest]
        public var recruiting: RecruitingDigest
        public var topDistractors7d: [String]
        public var workingContext: [WorkingThreadDigest]?

        public init(generatedAt: Date = Date(), timer: TimerState, today: TodaySummary,
                    calendar: Strategist.CalendarWindow, lifeContext: Strategist.LifeContext,
                    northStar: Strategist.NorthStar, strategistPlan: Strategist.ContingencyPlan?,
                    goals: [GoalStatus], prep: PrepDigest, courses: [CourseDigest],
                    recruiting: RecruitingDigest, topDistractors7d: [String],
                    workingContext: [WorkingThreadDigest]? = nil) {
            self.generatedAt = generatedAt; self.timer = timer; self.today = today
            self.calendar = calendar; self.lifeContext = lifeContext
            self.northStar = northStar; self.strategistPlan = strategistPlan
            self.goals = goals; self.prep = prep; self.courses = courses
            self.recruiting = recruiting; self.topDistractors7d = topDistractors7d
            self.workingContext = workingContext
        }
    }

    // MARK: - Incoming Agent Commands (`Focus/agent/inbox.jsonl`)

    public struct InboxCommand: Codable, Equatable, Identifiable, Sendable {
        public enum Kind: String, Codable, Sendable {
            case logPrepRep = "log_prep_rep"
            case addFundamental = "add_fundamental"
            case setLifeContext = "set_life_context"
            case publishPlan = "publish_plan"
            case updateTargetList = "update_target_list"
            case paintSessions = "paint_sessions"
            case updateWorkContext = "update_work_context"
        }

        public struct LogPrepPayload: Codable, Equatable, Sendable {
            public var itemID: String?
            public var title: String
            public var track: String
            public var format: String?
            public var topic: String?
            public var difficulty: String?
            public var rating: String
            public var seconds: Double?
            public var hintLevel: Int?
            public var failureMode: String?
            public var aiAssisted: Bool?
            public var assertsFirst: Bool?
            public var selfCaughtBugs: Int?
            public var externalBugs: Int?
            public var statedComplexity: Bool?
            public var fromBlank: Bool?
            public var notes: String?
            public var followUpID: String?
            public var followUpStatus: String?
            public var newDrills: [AddFundamentalPayload]?
            /// "in_an_hour" | "later_today" | "tomorrow" | "in_2_days": hand the problem back from blank soon.
            public var redo: String?
            public var redoFocus: String?

            public init(itemID: String? = nil, title: String, track: String, format: String? = nil,
                        topic: String? = nil, difficulty: String? = nil, rating: String,
                        seconds: Double? = nil, hintLevel: Int? = nil, failureMode: String? = nil,
                        aiAssisted: Bool? = false, assertsFirst: Bool? = nil,
                        selfCaughtBugs: Int? = nil, externalBugs: Int? = nil,
                        statedComplexity: Bool? = nil, fromBlank: Bool? = true,
                        notes: String? = nil, followUpID: String? = nil,
                        followUpStatus: String? = nil, newDrills: [AddFundamentalPayload]? = nil,
                        redo: String? = nil, redoFocus: String? = nil) {
                self.itemID = itemID; self.title = title; self.track = track; self.format = format
                self.topic = topic; self.difficulty = difficulty; self.rating = rating
                self.seconds = seconds; self.hintLevel = hintLevel; self.failureMode = failureMode
                self.aiAssisted = aiAssisted; self.assertsFirst = assertsFirst
                self.selfCaughtBugs = selfCaughtBugs; self.externalBugs = externalBugs
                self.statedComplexity = statedComplexity; self.fromBlank = fromBlank
                self.notes = notes; self.followUpID = followUpID; self.followUpStatus = followUpStatus
                self.newDrills = newDrills
                self.redo = redo; self.redoFocus = redoFocus
            }
        }

        public struct AddFundamentalPayload: Codable, Equatable, Sendable {
            public var title: String
            public var track: String
            public var format: String
            public var topic: String
            public var difficulty: String
            public var targetMinutes: Int?
            public var prompt: String
            public var hints: [String]?
            public var answer: String
            public var sourceLabel: String?

            public init(title: String, track: String, format: String, topic: String,
                        difficulty: String = "Medium", targetMinutes: Int? = nil,
                        prompt: String, hints: [String]? = nil, answer: String, sourceLabel: String? = nil) {
                self.title = title; self.track = track; self.format = format; self.topic = topic
                self.difficulty = difficulty; self.targetMinutes = targetMinutes
                self.prompt = prompt; self.hints = hints; self.answer = answer; self.sourceLabel = sourceLabel
            }
        }

        public struct LifeContextPayload: Codable, Equatable, Sendable {
            public var note: String
            public var mode: String?
            public var energy: String?
            public var untilDate: Date?
            public var availableMinutesOverride: Int?

            public init(note: String, mode: String? = nil, energy: String? = nil,
                        untilDate: Date? = nil, availableMinutesOverride: Int? = nil) {
                self.note = note; self.mode = mode; self.energy = energy
                self.untilDate = untilDate; self.availableMinutesOverride = availableMinutesOverride
            }
        }

        public struct UpdateTargetListPayload: Codable, Equatable, Sendable {
            public struct FollowUpPatch: Codable, Equatable, Sendable {
                public var id: String
                public var prompt: String?
                public var status: String?
                public var notes: String?

                public init(id: String, prompt: String? = nil, status: String? = nil, notes: String? = nil) {
                    self.id = id; self.prompt = prompt; self.status = status; self.notes = notes
                }
            }

            public struct ItemPatch: Codable, Equatable, Sendable {
                public var itemID: String
                public var title: String?
                public var tier: Int?
                public var rank: Int?
                public var seedStatus: String?
                public var notes: String?
                public var alreadyAsked: Bool?
                public var followUps: [FollowUpPatch]?
                public var likelihood: String?

                public init(itemID: String, title: String? = nil, tier: Int? = nil, rank: Int? = nil,
                            seedStatus: String? = nil, notes: String? = nil, alreadyAsked: Bool? = nil,
                            followUps: [FollowUpPatch]? = nil, likelihood: String? = nil) {
                    self.likelihood = likelihood
                    self.itemID = itemID; self.title = title; self.tier = tier; self.rank = rank
                    self.seedStatus = seedStatus; self.notes = notes; self.alreadyAsked = alreadyAsked
                    self.followUps = followUps
                }
            }

            public var listID: String?
            public var interviewDate: Date?
            public var active: Bool?
            public var items: [ItemPatch]?

            public init(listID: String? = nil, interviewDate: Date? = nil, active: Bool? = nil, items: [ItemPatch]? = nil) {
                self.listID = listID; self.interviewDate = interviewDate; self.active = active; self.items = items
            }
        }

        public struct PaintSessionsPayload: Codable, Equatable, Sendable {
            public struct Span: Codable, Equatable, Sendable {
                public var start: Date
                public var end: Date
                public var label: String?
                public var course: String?
                public var relabelScreenSpans: Bool?

                public init(start: Date, end: Date, label: String?, course: String? = nil, relabelScreenSpans: Bool? = true) {
                    self.start = start; self.end = end; self.label = label; self.course = course
                    self.relabelScreenSpans = relabelScreenSpans
                }
            }

            public var spans: [Span]
            public var clearBadNoteTitles: [String]?
            public var rewriteDayDate: String?
            public var note: String?

            public init(spans: [Span], clearBadNoteTitles: [String]? = nil,
                        rewriteDayDate: String? = nil, note: String? = nil) {
                self.spans = spans; self.clearBadNoteTitles = clearBadNoteTitles
                self.rewriteDayDate = rewriteDayDate; self.note = note
            }
        }

        public struct UpdateWorkContextPayload: Codable, Equatable, Sendable {
            public var action: String // "upsert" | "pin" | "unpin" | "complete" | "remove"
            public var threadID: String?
            public var title: String?
            public var category: String?
            public var course: String?
            public var priority: Int?
            public var keywords: [String]?
            public var artifacts: [String]?
            public var nextActions: [String]?

            public init(action: String, threadID: String? = nil, title: String? = nil, category: String? = nil,
                        course: String? = nil, priority: Int? = nil, keywords: [String]? = nil,
                        artifacts: [String]? = nil, nextActions: [String]? = nil) {
                self.action = action; self.threadID = threadID; self.title = title; self.category = category
                self.course = course; self.priority = priority; self.keywords = keywords
                self.artifacts = artifacts; self.nextActions = nextActions
            }
        }

        public var id: String
        public var at: Date
        public var sourceAgent: String
        public var kind: Kind
        public var logPrep: LogPrepPayload?
        public var addFundamental: AddFundamentalPayload?
        public var lifeContext: LifeContextPayload?
        public var plan: Strategist.ContingencyPlan?
        public var updateTargetList: UpdateTargetListPayload?
        public var paintSessions: PaintSessionsPayload?
        public var updateWorkContext: UpdateWorkContextPayload?

        public init(id: String = UUID().uuidString, at: Date = Date(), sourceAgent: String = "Neon",
                    kind: Kind, logPrep: LogPrepPayload? = nil,
                    addFundamental: AddFundamentalPayload? = nil,
                    lifeContext: LifeContextPayload? = nil,
                    plan: Strategist.ContingencyPlan? = nil,
                    updateTargetList: UpdateTargetListPayload? = nil,
                    paintSessions: PaintSessionsPayload? = nil,
                    updateWorkContext: UpdateWorkContextPayload? = nil) {
            self.id = id; self.at = at; self.sourceAgent = sourceAgent; self.kind = kind
            self.logPrep = logPrep; self.addFundamental = addFundamental
            self.lifeContext = lifeContext; self.plan = plan
            self.updateTargetList = updateTargetList
            self.paintSessions = paintSessions
            self.updateWorkContext = updateWorkContext
        }
    }

    public static func parseInboxLines(_ text: String) -> [InboxCommand] {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return text.split(whereSeparator: \.isNewline).compactMap { raw in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return nil }
            return try? dec.decode(InboxCommand.self, from: data)
        }
    }

    public static func parseTrack(_ raw: String) -> ProblemDomain {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.contains("quant") || s.contains("math") || s.contains("stat") { return .quant }
        if s.contains("ml") || s.contains("ai") || s.contains("deep") { return .ml }
        return .swe
    }

    public static func parseFormat(_ raw: String?, track: ProblemDomain) -> PrepFormat {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else {
            switch track {
            case .swe: return .algorithm
            case .quant: return .probability
            case .ml: return .mlCoding
            }
        }
        if s.contains("cs") || s.contains("fund") || s.contains("os") || s.contains("arch") { return .csFundamentals }
        if s.contains("math") || s.contains("deriv") || s.contains("linear") { return .mathDerivation }
        if s.contains("stat") || s.contains("model") || s.contains("qr") || s.contains("econ") { return .quantModeling }
        if s.contains("practical") || s.contains("sys") { return .practical }
        if s.contains("ml") && (s.contains("theory") || s.contains("design")) { return .mlTheory }
        if s.contains("ml") { return .mlCoding }
        if s.contains("prob") || s.contains("quant") { return .probability }
        return .algorithm
    }

    public static func parseDifficulty(_ raw: String?) -> ProblemDifficulty {
        switch raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "easy": return .easy
        case "hard": return .hard
        default: return .medium
        }
    }

    public static func parseRating(_ raw: String) -> Confidence {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.contains("solid") || s.contains("got") || s.contains("clean") || s.contains("pass") { return .solid }
        if s.contains("shaky") || s.contains("partial") { return .shaky }
        return .struggled
    }

    public static func parseFailureMode(_ raw: String?) -> PrepFailureMode? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !s.isEmpty else { return nil }
        if s.contains("pattern") || s.contains("approach") || s.contains("spot") { return .pattern }
        if s.contains("bug") || s.contains("impl") || s.contains("edge") { return .implementation }
        if s.contains("slow") || s.contains("speed") || s.contains("pace") || s.contains("time") { return .speed }
        if s.contains("math") || s.contains("deriv") { return .math }
        if s.contains("concept") || s.contains("gap") { return .concept }
        return nil
    }
}
