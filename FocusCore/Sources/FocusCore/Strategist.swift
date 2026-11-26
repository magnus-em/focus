import Foundation

/// Multi-horizon Executive Strategist bridging the 2-year career north star,
/// real-life capacity/travel context, full calendar free windows, and a
/// precomputed 5-bucket Contingency Ladder (`30m / 60m / 90m / 120m / 240m`)
/// ready the instant the Mac wakes up.
public enum Strategist {
    public static let standardBuckets: [Int] = [30, 60, 90, 120, 240]

    // MARK: - Layer 0: Macro North Star

    public struct Milestone: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var horizon: String
        public var title: String
        public var detail: String

        public init(id: String, horizon: String, title: String, detail: String) {
            self.id = id; self.horizon = horizon; self.title = title; self.detail = detail
        }
    }

    public struct NorthStar: Codable, Equatable, Sendable {
        public var headline: String
        public var targetOutcome: String
        public var graduationPlan: String
        public var activeSpike: String
        public var guardrails: [String]
        public var milestones: [Milestone]
        public var updatedAt: Date

        public init(headline: String, targetOutcome: String, graduationPlan: String,
                    activeSpike: String, guardrails: [String], milestones: [Milestone],
                    updatedAt: Date = Date()) {
            self.headline = headline
            self.targetOutcome = targetOutcome
            self.graduationPlan = graduationPlan
            self.activeSpike = activeSpike
            self.guardrails = guardrails
            self.milestones = milestones
            self.updatedAt = updatedAt
        }

        public static func defaultSeed(now: Date = Date()) -> NorthStar {
            NorthStar(
                headline: "Land a top Year-1 Quant or Frontier ML package ($700k–$1M+) out of Yale",
                targetOutcome: "Competing full-time offers across Tier-1 Quant (Jane Street, Citadel/CitSec, HRT, Jump, Five Rings) and Frontier AI Labs (Anthropic, OpenAI, DeepMind, xAI).",
                graduationPlan: "Yale CS · Taking extra Fall 2028 semester for two full internships (Summer 2027 + Summer 2028) before Jan 2029 full-time.",
                activeSpike: "Pick & ship 1 undeniable technical spike after Fall finals (published Yale ML/systems paper, CUDA/Triton/RL repo, or low-latency C++ / empirical alpha artifact).",
                guardrails: [
                    "Break the AI-crutch illusion: only zero-AI, zero-hint, on-pace reps earn Mastered.",
                    "Protect put-off work first (Recruiting, CS/Math/Quant fundamentals, HW before fun rabbit holes).",
                    "Cap Focus-app Admin tinkering so tool-building never cannibalizes prep, recruiting, or career signal."
                ],
                milestones: [
                    Milestone(id: "now", horizon: "Nov–Dec 2026", title: "Convert Anduril Final & ace Fall finals",
                              detail: "Zero mechanical bugs, asserts-first, clean Tier-1 + follow-ups; turn CPSC 3231, MATH 244, CPSC 4585, CPSC 7770 into permanent fundamentals."),
                    Milestone(id: "spring27", horizon: "Winter–Spring 2027", title: "Lock Summer '27 + build cold floor + ship spike",
                              detail: "Close CS/Quant/Math cold-unassisted gaps and ship one unmistakable research or systems proof-of-work artifact."),
                    Milestone(id: "fall27", horizon: "Fall 2027 Recruiting", title: "Land Tier-1 Quant or Frontier ML Summer '28",
                              detail: "Enter Summer 2028 recruiting with zero weak rounds across coding, CS systems, math/stats, market making, and ML."),
                    Milestone(id: "fall28", horizon: "Fall 2028 Auction", title: "Run multi-offer bidding war for Jan 2029",
                              detail: "Convert Summer '28 return offer and cross-shop Tier-1 Quant + Frontier AI labs for top-of-band Year-1 TC.")
                ],
                updatedAt: now
            )
        }
    }

    // MARK: - Layer 1: Real-Life & Capacity Context

    public enum LifeMode: String, Codable, CaseIterable, Identifiable, Sendable {
        case normal = "Normal"
        case travel = "Travel / Break"
        case finals = "Finals Crunch"
        case interview = "Interview Final"
        case recovery = "Recovery"

        public var id: String { rawValue }
    }

    public enum EnergyLevel: String, Codable, CaseIterable, Identifiable, Sendable {
        case high = "High"
        case normal = "Normal"
        case low = "Low"

        public var id: String { rawValue }
    }

    public struct LifeContext: Codable, Equatable, Sendable {
        public var note: String
        public var mode: LifeMode
        public var energy: EnergyLevel
        public var untilDate: Date?
        public var availableMinutesOverride: Int?
        public var updatedAt: Date

        public init(note: String = "", mode: LifeMode = .normal, energy: EnergyLevel = .normal,
                    untilDate: Date? = nil, availableMinutesOverride: Int? = nil, updatedAt: Date = Date()) {
            self.note = note; self.mode = mode; self.energy = energy
            self.untilDate = untilDate; self.availableMinutesOverride = availableMinutesOverride
            self.updatedAt = updatedAt
        }

        public func isNoteActive(at now: Date = Date()) -> Bool {
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            if let until = untilDate, now > until { return false }
            return true
        }

        public static func defaultSeed(now: Date = Date()) -> LifeContext {
            let cal = Calendar.current
            let dec1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 0))
            if let dec1, now < dec1 {
                return LifeContext(
                    note: "In Mexico for Thanksgiving break (back from Harvard–Yale weekend). High study intent around family time — focus on Anduril Final & Fall finals.",
                    mode: .travel,
                    energy: .normal,
                    untilDate: dec1,
                    updatedAt: now
                )
            }
            return LifeContext(updatedAt: now)
        }
    }

    // MARK: - Calendar Free-Window Detection

    public struct BusyEvent: Codable, Equatable, Sendable {
        public var title: String
        public var start: Date
        public var end: Date

        public init(title: String, start: Date, end: Date) {
            self.title = title; self.start = start; self.end = end
        }
    }

    public struct CalendarWindow: Codable, Equatable, Sendable {
        public var evaluatedAt: Date
        public var currentlyBusyTitle: String?
        public var freeMinutesUntilNext: Int?
        public var nextEventTitle: String?
        public var nextEventStart: Date?
        public var remainingBusyCountToday: Int

        public init(evaluatedAt: Date = Date(), currentlyBusyTitle: String? = nil,
                    freeMinutesUntilNext: Int? = nil, nextEventTitle: String? = nil,
                    nextEventStart: Date? = nil, remainingBusyCountToday: Int = 0) {
            self.evaluatedAt = evaluatedAt
            self.currentlyBusyTitle = currentlyBusyTitle
            self.freeMinutesUntilNext = freeMinutesUntilNext
            self.nextEventTitle = nextEventTitle
            self.nextEventStart = nextEventStart
            self.remainingBusyCountToday = remainingBusyCountToday
        }

        public var recommendedBucketMinutes: Int {
            guard let free = freeMinutesUntilNext else { return 90 }
            if free < 45 { return 30 }
            if free < 75 { return 60 }
            if free < 105 { return 90 }
            if free < 180 { return 120 }
            return 240
        }

        public var summaryLine: String {
            if let cur = currentlyBusyTitle {
                return "On calendar now: \(cur)"
            }
            if let free = freeMinutesUntilNext, let next = nextEventTitle {
                let dur = free >= 60 ? "\(free / 60)h \(free % 60)m" : "\(free)m"
                return "\(dur) free until \(next)"
            }
            return "Clear calendar for the rest of today"
        }

        public static func compute(from events: [BusyEvent], now: Date = Date(), calendar: Calendar = .current) -> CalendarWindow {
            let dayEnd = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now.addingTimeInterval(43200)
            let relevant = events
                .filter { $0.end > now && $0.start < dayEnd }
                .sorted { $0.start < $1.start }

            let current = relevant.first { $0.start <= now && $0.end > now }
            let upcoming = relevant.filter { $0.start > now }
            let next = upcoming.first
            let freeMins = next.map { max(0, Int($0.start.timeIntervalSince(now) / 60)) }

            return CalendarWindow(
                evaluatedAt: now,
                currentlyBusyTitle: current?.title,
                freeMinutesUntilNext: freeMins,
                nextEventTitle: next?.title,
                nextEventStart: next?.start,
                remainingBusyCountToday: upcoming.count
            )
        }
    }

    // MARK: - Precomputed 5-Bucket Contingency Ladder

    public enum StepKind: String, Codable, CaseIterable, Sendable {
        case coldPrep = "cold_prep"
        case agentGrill = "agent_grill"
        case coursework = "coursework"
        case recruiting = "recruiting"
        case spike = "spike"
        case calibration = "calibration"
        case breakStep = "break"

        public var label: String {
            switch self {
            case .coldPrep:    return "Cold prep"
            case .agentGrill:  return "Live grill"
            case .coursework:  return "Course"
            case .recruiting:  return "Recruiting"
            case .spike:       return "Career spike"
            case .calibration: return "Warmup"
            case .breakStep:   return "Break"
            }
        }
    }

    public struct PlanStep: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var kind: StepKind
        public var category: String
        public var title: String
        public var detail: String
        public var minutes: Int
        public var itemID: String?
        public var skillName: String?

        public init(id: String = UUID().uuidString, kind: StepKind, category: String,
                    title: String, detail: String, minutes: Int,
                    itemID: String? = nil, skillName: String? = nil) {
            self.id = id; self.kind = kind; self.category = category
            self.title = title; self.detail = detail; self.minutes = max(5, minutes)
            self.itemID = itemID; self.skillName = skillName
        }
    }

    public struct BucketPlan: Codable, Equatable, Identifiable, Sendable {
        public var budgetMinutes: Int
        public var theme: String
        public var steps: [PlanStep]

        public var id: Int { budgetMinutes }

        public init(budgetMinutes: Int, theme: String, steps: [PlanStep]) {
            self.budgetMinutes = budgetMinutes; self.theme = theme; self.steps = steps
        }

        public var label: String {
            budgetMinutes >= 60 && budgetMinutes % 60 == 0 ? "\(budgetMinutes / 60)h" : "\(budgetMinutes)m"
        }
    }

    public struct ContingencyPlan: Codable, Equatable, Sendable {
        public var generatedAt: Date
        public var model: String
        public var headline: String
        public var coachingNote: String
        public var blindSpot: String
        public var buckets: [BucketPlan]

        public init(generatedAt: Date = Date(), model: String, headline: String,
                    coachingNote: String, blindSpot: String, buckets: [BucketPlan]) {
            self.generatedAt = generatedAt; self.model = model; self.headline = headline
            self.coachingNote = coachingNote; self.blindSpot = blindSpot; self.buckets = buckets
        }

        public func bucket(for minutes: Int) -> BucketPlan? {
            if let exact = buckets.first(where: { $0.budgetMinutes == minutes }) { return exact }
            return buckets.min { abs($0.budgetMinutes - minutes) < abs($1.budgetMinutes - minutes) }
        }
    }

    // MARK: - Deterministic Offline Fallback Builder

    public struct TargetHint: Equatable, Sendable {
        public var itemID: String
        public var title: String
        public var reason: String

        public init(itemID: String, title: String, reason: String) {
            self.itemID = itemID; self.title = title; self.reason = reason
        }
    }

    public struct Inputs: Sendable {
        public var now: Date
        public var focusMinutesToday: Double
        public var adminMinutesToday: Double
        public var zeroStudyStreakDays: Int
        public var coldUnassistedRate: Double?
        public var activeTargetCompany: String?
        public var topTargetItemID: String?
        public var topTargetTitle: String?
        public var topTargetReason: String?
        public var topTargets: [TargetHint]
        public var targetPaceSummary: String?
        public var todayLoggedTitles: [String]
        public var dueRedoItemID: String?
        public var dueRedoTitle: String?
        public var dueRedoCategory: String?
        public var urgentCourseCode: String?
        public var urgentCourseCategory: String?
        public var urgentCourseAction: String?
        public var urgentCourseDays: Int?
        public var recruitingUntouchedToday: Bool
        public var lifeContext: LifeContext
        public var calendarWindow: CalendarWindow

        public init(now: Date = Date(), focusMinutesToday: Double = 0, adminMinutesToday: Double = 0,
                    zeroStudyStreakDays: Int = 0, coldUnassistedRate: Double? = nil,
                    activeTargetCompany: String? = nil, topTargetItemID: String? = nil,
                    topTargetTitle: String? = nil, topTargetReason: String? = nil,
                    topTargets: [TargetHint] = [], targetPaceSummary: String? = nil,
                    todayLoggedTitles: [String] = [],
                    dueRedoItemID: String? = nil, dueRedoTitle: String? = nil, dueRedoCategory: String? = nil,
                    urgentCourseCode: String? = nil, urgentCourseCategory: String? = nil,
                    urgentCourseAction: String? = nil, urgentCourseDays: Int? = nil,
                    recruitingUntouchedToday: Bool = false,
                    lifeContext: LifeContext = LifeContext(),
                    calendarWindow: CalendarWindow = CalendarWindow()) {
            self.now = now
            self.focusMinutesToday = focusMinutesToday
            self.adminMinutesToday = adminMinutesToday
            self.zeroStudyStreakDays = zeroStudyStreakDays
            self.coldUnassistedRate = coldUnassistedRate
            self.activeTargetCompany = activeTargetCompany
            self.topTargetItemID = topTargetItemID
            self.topTargetTitle = topTargetTitle
            self.topTargetReason = topTargetReason
            self.topTargets = topTargets
            self.targetPaceSummary = targetPaceSummary
            self.todayLoggedTitles = todayLoggedTitles
            self.dueRedoItemID = dueRedoItemID
            self.dueRedoTitle = dueRedoTitle
            self.dueRedoCategory = dueRedoCategory
            self.urgentCourseCode = urgentCourseCode
            self.urgentCourseCategory = urgentCourseCategory
            self.urgentCourseAction = urgentCourseAction
            self.urgentCourseDays = urgentCourseDays
            self.recruitingUntouchedToday = recruitingUntouchedToday
            self.lifeContext = lifeContext
            self.calendarWindow = calendarWindow
        }
    }

    public static func deterministicPlan(_ input: Inputs) -> ContingencyPlan {
        let primaryStep: PlanStep
        if let tID = input.topTargetItemID, let tTitle = input.topTargetTitle {
            let company = input.activeTargetCompany ?? "Target"
            primaryStep = PlanStep(
                id: "primary-target", kind: .coldPrep, category: FocusCategories.leetCode,
                title: "Cold redo: \(tTitle) (\(company))",
                detail: input.topTargetReason ?? "Asserts first, zero AI, working base by min 20.",
                minutes: 25, itemID: tID
            )
        } else if let rID = input.dueRedoItemID, let rTitle = input.dueRedoTitle {
            primaryStep = PlanStep(
                id: "primary-redo", kind: .coldPrep, category: input.dueRedoCategory ?? FocusCategories.leetCode,
                title: "Cold redo: \(rTitle)",
                detail: "Due spaced-repetition redo — zero AI or hints.",
                minutes: 25, itemID: rID
            )
        } else {
            primaryStep = PlanStep(
                id: "primary-prep", kind: .coldPrep, category: FocusCategories.leetCode,
                title: "1 cold timed rep from Interview Prep",
                detail: "Pick the top slot, type asserts first, zero AI.",
                minutes: 25
            )
        }

        let courseStep = PlanStep(
            id: "course-step", kind: .coursework,
            category: input.urgentCourseCategory ?? "SWE",
            title: input.urgentCourseCode.map { "\($0) weak spots" } ?? "Course shaky notebook",
            detail: input.urgentCourseAction ?? "Clear top misconception and promote it to your Fundamentals bank.",
            minutes: 40
        )

        let grillStep = PlanStep(
            id: "neon-grill", kind: .agentGrill, category: "Quant",
            title: "Live adversarial grill with Neon",
            detail: "Run Jane Street Quant or CS Systems grill — auto-logs back into Focus.",
            minutes: 35, skillName: "jane-street-quant"
        )

        let recruitingStep = PlanStep(
            id: "recruiting-floor", kind: .recruiting, category: "Recruiting",
            title: "Recruiting floor: 2 targeted actions",
            detail: "Send 2 tailored apps or alumni follow-ups to keep Summer '27 pipeline moving.",
            minutes: 25
        )

        let inCompanyFinal = input.activeTargetCompany != nil && !input.topTargets.isEmpty
        let secondTargetStep: PlanStep? = inCompanyFinal && input.topTargets.count >= 2 ? {
            let t = input.topTargets[1]
            let company = input.activeTargetCompany ?? "Target"
            return PlanStep(
                id: "secondary-target", kind: .coldPrep, category: FocusCategories.leetCode,
                title: "Cold rep: \(t.title) (\(company))",
                detail: t.reason,
                minutes: 25, itemID: t.itemID
            )
        }() : nil

        let thirdTargetStep: PlanStep? = inCompanyFinal && input.topTargets.count >= 3 ? {
            let t = input.topTargets[2]
            let company = input.activeTargetCompany ?? "Target"
            return PlanStep(
                id: "third-target", kind: .coldPrep, category: FocusCategories.leetCode,
                title: "Follow-up / redo: \(t.title) (\(company))",
                detail: t.reason,
                minutes: 25, itemID: t.itemID
            )
        }() : nil

        let warmupStep = PlanStep(
            id: "warmup", kind: inCompanyFinal ? .coldPrep : .calibration,
            category: inCompanyFinal ? FocusCategories.leetCode : "Quant",
            title: inCompanyFinal ? "5m debrief & edge-case check" : "5m Quant Flash / 90% Calibration",
            detail: inCompanyFinal ? "Log asserts-first, bugs, and complexity cleanly before moving on." : "Quick mental math or confidence-interval sprint to lock in focus.",
            minutes: 5
        )

        let breakStep = PlanStep(
            id: "break", kind: .breakStep, category: "Break",
            title: "Walk / water reset",
            detail: "Step away from the screen before the next deep block.",
            minutes: 10
        )

        let b30 = BucketPlan(budgetMinutes: 30, theme: "Fast cold win", steps: [primaryStep, warmupStep])
        let b60 = BucketPlan(
            budgetMinutes: 60,
            theme: secondTargetStep != nil ? "2 cold \(input.activeTargetCompany ?? "target") reps" : "Cold prep + live grill",
            steps: secondTargetStep != nil ? [primaryStep, secondTargetStep!, breakStep] : [primaryStep, grillStep]
        )
        let b90 = BucketPlan(
            budgetMinutes: 90,
            theme: inCompanyFinal
                ? "\(input.activeTargetCompany ?? "Target") double + \(input.urgentCourseCode ?? "debrief")"
                : (input.urgentCourseCode != nil ? "Cold prep + \(input.urgentCourseCode!) + warmup" : "Cold prep + fundamentals"),
            steps: secondTargetStep != nil
                ? [primaryStep, secondTargetStep!, courseStep]
                : [primaryStep, courseStep, PlanStep(id: "b90-rec", kind: input.recruitingUntouchedToday ? .recruiting : .agentGrill,
                                                     category: input.recruitingUntouchedToday ? "Recruiting" : "Quant",
                                                     title: input.recruitingUntouchedToday ? "Recruiting floor (2 apps)" : "25m Neon fundamentals grill",
                                                     detail: input.recruitingUntouchedToday ? "Clear today's avoided recruiting floor." : "Zero-hint CS/Math derivation drill.",
                                                     minutes: 25, skillName: input.recruitingUntouchedToday ? nil : "cs-systems-grill")]
        )
        let b120 = BucketPlan(
            budgetMinutes: 120,
            theme: inCompanyFinal ? "\(input.activeTargetCompany ?? "Target") sprint + course block" : "Deep double-block",
            steps: secondTargetStep != nil
                ? [primaryStep, secondTargetStep!, breakStep, thirdTargetStep ?? courseStep, courseStep]
                : [primaryStep, grillStep, breakStep, courseStep, PlanStep(id: "b120-cal", kind: .calibration, category: "Quant",
                                                                           title: "10m calibration + debrief", detail: "Log notes and check cold-unassisted rate.", minutes: 10)]
        )
        let b240 = BucketPlan(
            budgetMinutes: 240,
            theme: inCompanyFinal ? "\(input.activeTargetCompany ?? "Target") final rehearsal + coursework" : "Full high-leverage study half-day",
            steps: inCompanyFinal ? [
                PlanStep(id: "b240-mock", kind: .coldPrep, category: primaryStep.category,
                         title: input.activeTargetCompany.map { "60m \($0) timed mock (zero AI)" } ?? "60m timed mock (zero AI)",
                         detail: "Strict checkpoints (5m asserts, 20m green base, 45m follow-up).",
                         minutes: 60, itemID: primaryStep.itemID),
                breakStep,
                secondTargetStep ?? primaryStep,
                thirdTargetStep ?? PlanStep(id: "b240-fu", kind: .coldPrep, category: FocusCategories.leetCode,
                                            title: "30m Tier-1 follow-ups", detail: "Code top uncoded follow-up variations cold.", minutes: 30),
                breakStep,
                PlanStep(id: "b240-course", kind: courseStep.kind, category: courseStep.category,
                         title: courseStep.title, detail: courseStep.detail, minutes: 50),
                recruitingStep,
                breakStep
            ] : [
                PlanStep(id: "b240-mock", kind: .coldPrep, category: primaryStep.category,
                         title: input.activeTargetCompany.map { "60m \($0) timed mock (zero AI)" } ?? "60m timed mock (zero AI)",
                         detail: "Strict checkpoints (5m asserts, 20m green base, 45m follow-up).",
                         minutes: 60, itemID: primaryStep.itemID),
                breakStep,
                PlanStep(id: "b240-course", kind: courseStep.kind, category: courseStep.category,
                         title: courseStep.title, detail: courseStep.detail, minutes: 60),
                breakStep,
                PlanStep(id: "b240-grill", kind: .agentGrill, category: "Quant",
                         title: "45m Neon Quant / CS Fundamentals grill",
                         detail: "Interactive Jane Street / Systems session synced straight to Focus.",
                         minutes: 45, skillName: "jane-street-quant"),
                recruitingStep,
                PlanStep(id: "b240-recap", kind: .spike, category: "AI",
                         title: "30m Fundamentals / Career Spike",
                         detail: "Promote today's shaky concepts into permanent spaced repetition.",
                         minutes: 30)
            ]
        )

        var headlineParts: [String] = []
        if input.zeroStudyStreakDays >= 2 {
            headlineParts.append("Back after \(input.zeroStudyStreakDays) off-days — start with a crisp cold win to build momentum")
        } else if input.focusMinutesToday < 15 {
            headlineParts.append("Fresh start today")
        } else {
            headlineParts.append("\(Int(input.focusMinutesToday.rounded()))m focused today")
        }
        if let comp = input.activeTargetCompany { headlineParts.append("\(comp) Final Mode active") }
        if let code = input.urgentCourseCode, let d = input.urgentCourseDays { headlineParts.append("\(code) exam in \(d)d") }

        var blindSpot = "Keep AI chat windows closed during timed prep reps so your mastery stats reflect true interview floor."
        if input.adminMinutesToday >= 45 && input.adminMinutesToday > input.focusMinutesToday {
            blindSpot = "Focus/Admin time (\(Int(input.adminMinutesToday))m) is ahead of real study today — switch into execution."
        } else if let cold = input.coldUnassistedRate, cold < 0.70 {
            blindSpot = "Cold-unassisted rate is \(Int((cold * 100).rounded()))% — lock AI chats during timed reps."
        } else if input.recruitingUntouchedToday {
            blindSpot = "Recruiting (put-off goal #1) is untouched today — knock out 2 quick actions."
        }

        let note = input.lifeContext.isNoteActive(at: input.now)
            ? input.lifeContext.note
            : input.calendarWindow.summaryLine

        return ContingencyPlan(
            generatedAt: input.now,
            model: "deterministic",
            headline: headlineParts.joined(separator: " · "),
            coachingNote: note,
            blindSpot: blindSpot,
            buckets: [b30, b60, b90, b120, b240]
        )
    }

    // MARK: - AI Strategist Prompt & Schema (Grok 4.7 primary, Claude Opus fallback, Neon via MCP)

    public static let system = """
    You are the Executive Strategist inside Focus for a Yale CS student aiming for a top Year-1 Quant or Frontier ML package ($700k–$1M+) upon graduating after Fall 2028 (two internships: Summer 2027 + Summer 2028).
    Synthesize their 2-year north star, real-life context (travel/breaks/recovery), full calendar free window, active company interview targets, Yale courses/exams, cold-unassisted rate, and put-off goals into a precomputed 5-bucket Contingency Ladder for exact open-laptop windows: 30, 60, 90, 120, and 240 minutes.
    Rules:
    - Respect real life: after multi-day travel or breaks (like Harvard-Yale or flying), ramp cleanly with an achievable cold win rather than guilt or burnout.
    - Protect the Cold-Unassisted floor: explicitly call out zero-AI execution on coding/quant/math reps.
    - Protect career signal: flag if Focus-app Admin tinkering is eating study/recruiting/spike time.
    - Every step must name a concrete, immediately executable action (exact problem, course weak spot, or Neon grill skill: jane-street-quant, quant-research-math, cs-systems-grill, frontier-ml-loop).
    - Never assign a problem already logged today. Rotate across the provided top company targets and respect the countdown phase instead of repeating one problem across every bucket.
    - Sum of step minutes in each bucket must roughly equal budgetMinutes.
    - Use exact allowed Focus category names (or "Break"). No health/medication content. Direct, calm, sharp. Strict JSON only.
    """

    public static let schema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "required": ["headline", "coachingNote", "blindSpot", "buckets"],
        "properties": [
            "headline": ["type": "string"],
            "coachingNote": ["type": "string"],
            "blindSpot": ["type": "string"],
            "buckets": [
                "type": "array",
                "items": [
                    "type": "object",
                    "additionalProperties": false,
                    "required": ["budgetMinutes", "theme", "steps"],
                    "properties": [
                        "budgetMinutes": ["type": "integer"],
                        "theme": ["type": "string"],
                        "steps": [
                            "type": "array",
                            "items": [
                                "type": "object",
                                "additionalProperties": false,
                                "required": ["kind", "category", "title", "detail", "minutes", "itemID", "skillName"],
                                "properties": [
                                    "kind": ["type": "string", "enum": StepKind.allCases.map(\.rawValue)],
                                    "category": ["type": "string"],
                                    "title": ["type": "string"],
                                    "detail": ["type": "string"],
                                    "minutes": ["type": "integer"],
                                    "itemID": ["type": ["string", "null"]],
                                    "skillName": ["type": ["string", "null"]],
                                ],
                            ],
                        ],
                    ],
                ],
            ],
        ],
    ]

    public static func parsePlan(_ data: Data, model: String, at now: Date = Date()) -> ContingencyPlan? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let headline = obj["headline"] as? String,
              let note = obj["coachingNote"] as? String,
              let blindSpot = obj["blindSpot"] as? String,
              let rawBuckets = obj["buckets"] as? [[String: Any]] else { return nil }

        let buckets: [BucketPlan] = rawBuckets.compactMap { b in
            guard let mins = b["budgetMinutes"] as? Int,
                  let theme = b["theme"] as? String,
                  let rawSteps = b["steps"] as? [[String: Any]] else { return nil }
            let steps: [PlanStep] = rawSteps.enumerated().compactMap { idx, s in
                guard let kindRaw = s["kind"] as? String,
                      let kind = StepKind(rawValue: kindRaw),
                      let cat = s["category"] as? String,
                      let title = s["title"] as? String,
                      let detail = s["detail"] as? String,
                      let sm = s["minutes"] as? Int else { return nil }
                return PlanStep(
                    id: "ai-\(mins)-\(idx)",
                    kind: kind,
                    category: cat,
                    title: title,
                    detail: detail,
                    minutes: sm,
                    itemID: (s["itemID"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                    skillName: (s["skillName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                )
            }
            guard !steps.isEmpty else { return nil }
            return BucketPlan(budgetMinutes: mins, theme: theme, steps: steps)
        }.sorted { $0.budgetMinutes < $1.budgetMinutes }

        guard !buckets.isEmpty else { return nil }
        return ContingencyPlan(generatedAt: now, model: model, headline: headline,
                               coachingNote: note, blindSpot: blindSpot, buckets: buckets)
    }
}
