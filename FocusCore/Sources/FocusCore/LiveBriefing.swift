import Foundation

/// Continuous "Over-the-Shoulder" Live Daily Briefing & Mid-Day Strategic Synthesis.
/// Computes real-time deterministic pulses (accomplishments, put-off goal gaps,
/// attention vs baseline) and optionally runs a sharp AI check-in mid-day / evening
/// or on demand with a concrete 1-click next block recommendation.
public enum LiveBriefing {
    public struct GoalPulse: Equatable, Identifiable, Sendable {
        public var id: UUID
        public var title: String
        public var avoided: Bool
        public var doneMinutes: Double
        public var dailyMinimum: Double
        public var primaryCategory: String

        public var met: Bool { doneMinutes >= dailyMinimum }
        public var remainingMinutes: Double { max(0, dailyMinimum - doneMinutes) }
    }

    public struct DeterministicSnapshot: Equatable, Sendable {
        public var generatedAt: Date
        public var focusMinutesToday: Double
        public var dailyGoalMinutes: Double
        public var bestStreakToday: Int
        public var baselineHalfTimeMinutes: Double
        public var topDistractorToday: String?
        public var topDistractorCount: Int
        public var goalPulses: [GoalPulse]
        public var topAccomplishments: [String]
        public var suggestedNextCategory: String?
        public var suggestedNextReason: String?
        public var autoSwitchesToday: Int
    }

    public struct AICheckIn: Codable, Equatable, Sendable {
        public var writtenAt: Date
        public var model: String
        public var headline: String
        public var clicking: String
        public var blindSpot: String
        public var nextBlockCategory: String
        public var nextBlockAction: String
        public var nextBlockMinutes: Int

        public init(writtenAt: Date = Date(), model: String = "", headline: String, clicking: String,
                    blindSpot: String, nextBlockCategory: String, nextBlockAction: String, nextBlockMinutes: Int) {
            self.writtenAt = writtenAt; self.model = model; self.headline = headline; self.clicking = clicking
            self.blindSpot = blindSpot; self.nextBlockCategory = nextBlockCategory
            self.nextBlockAction = nextBlockAction; self.nextBlockMinutes = nextBlockMinutes
        }
    }

    public static func buildSnapshot(focusMinutesToday: Double, dailyGoalMinutes: Double,
                                     bestStreakToday: Int, baselineHalfTimeMinutes: Double,
                                     topDistractorToday: String?, topDistractorCount: Int,
                                     goals: [Goals.Goal], minutesByCategoryToday: [String: Double],
                                     recentAccomplishments: [String], upcomingExamHint: (category: String, reason: String)?,
                                     autoSwitchesToday: Int, now: Date = Date()) -> DeterministicSnapshot {
        let pulses: [GoalPulse] = goals.filter { !$0.archived }.compactMap { g in
            guard let minM = g.dailyMinutes, minM > 0, let cat = g.categories.first else { return nil }
            let done = g.categories.reduce(0.0) { $0 + (minutesByCategoryToday[$1] ?? 0) }
            return GoalPulse(id: g.id, title: g.title, avoided: g.avoided, doneMinutes: done,
                             dailyMinimum: minM, primaryCategory: cat)
        }

        var nextCat: String?
        var nextReason: String?
        if let avoidedBehind = pulses.first(where: { $0.avoided && !$0.met }) {
            nextCat = avoidedBehind.primaryCategory
            let rem = Int(avoidedBehind.remainingMinutes.rounded())
            nextReason = avoidedBehind.doneMinutes < 1
                ? "\(avoidedBehind.title) (put-off goal) is untouched today — knock out \(rem)m now"
                : "\(avoidedBehind.title) needs \(rem)m more to clear today's floor"
        } else if let exam = upcomingExamHint {
            nextCat = exam.category
            nextReason = exam.reason
        }

        return DeterministicSnapshot(
            generatedAt: now,
            focusMinutesToday: focusMinutesToday,
            dailyGoalMinutes: dailyGoalMinutes,
            bestStreakToday: bestStreakToday,
            baselineHalfTimeMinutes: baselineHalfTimeMinutes,
            topDistractorToday: topDistractorToday,
            topDistractorCount: topDistractorCount,
            goalPulses: pulses,
            topAccomplishments: Array(recentAccomplishments.prefix(5)),
            suggestedNextCategory: nextCat,
            suggestedNextReason: nextReason,
            autoSwitchesToday: autoSwitchesToday
        )
    }

    public static var checkInSystem: String {
        let profile = WorkspaceTaxonomy.active
        if profile.isLegacyPersonalInstall {
            return """
            You are Focus — acting like a sharp, honest second version of this Yale CS student looking over their shoulder today. \
            Given today's live timeline, screen accomplishments, put-off goal progress, attention streak, upcoming exams, and recruiting pipeline, \
            give a tight, grounded mid-day or evening check-in:
            - headline: 1 crisp sentence summarizing the true story of today so far (cite concrete topics/times).
            - clicking: 1-2 sentences on what is genuinely working well today (only if real evidence supports it).
            - blindSpot: 1-2 sentences naming the biggest avoidance pattern, distraction habit, or misallocation right now (put-off goals first).
            - nextBlockCategory: exact category name from the allowed list for the highest-leverage next block.
            - nextBlockAction: concrete, immediately executable first step (not vague advice).
            - nextBlockMinutes: integer 25, 30, 45, or 60.
            Plain text, direct, zero praise padding, zero health/medication talk. Strict JSON only.
            """
        }
        return """
        You are Focus — acting like a sharp, honest colleague looking over the user's shoulder today. \
        User context: \(profile.personaSummary). Tracked focus categories: \(profile.focusTagNames.joined(separator: ", ")). \
        Given today's live timeline, screen accomplishments, goal progress, and distraction-free stretches, \
        give a tight, grounded mid-day or evening check-in:
        - headline: 1 crisp sentence summarizing the true story of today so far (cite concrete topics/times).
        - clicking: 1-2 sentences on what is genuinely working well today (only if real evidence supports it).
        - blindSpot: 1-2 sentences naming the biggest distraction habit, fragmented stretch, or misallocation right now.
        - nextBlockCategory: exact category name from the allowed list for the highest-leverage next block.
        - nextBlockAction: concrete, immediately executable first step (not vague advice).
        - nextBlockMinutes: integer 25, 30, 45, or 60.
        Plain text, direct, zero praise padding, zero health/medication talk. Strict JSON only.
        """
    }

    public static let checkInSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "required": ["headline", "clicking", "blindSpot", "nextBlockCategory", "nextBlockAction", "nextBlockMinutes"],
        "properties": [
            "headline": ["type": "string"],
            "clicking": ["type": "string"],
            "blindSpot": ["type": "string"],
            "nextBlockCategory": ["type": "string"],
            "nextBlockAction": ["type": "string"],
            "nextBlockMinutes": ["type": "integer"],
        ],
    ]

    public static func parseCheckIn(_ data: Data, model: String, at now: Date = Date()) -> AICheckIn? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let headline = obj["headline"] as? String,
              let clicking = obj["clicking"] as? String,
              let blindSpot = obj["blindSpot"] as? String,
              let nextCat = obj["nextBlockCategory"] as? String,
              let nextAction = obj["nextBlockAction"] as? String else { return nil }
        let mins = obj["nextBlockMinutes"] as? Int ?? 45
        return AICheckIn(writtenAt: now, model: model, headline: headline, clicking: clicking, blindSpot: blindSpot,
                         nextBlockCategory: nextCat, nextBlockAction: nextAction, nextBlockMinutes: max(15, min(90, mins)))
    }
}
