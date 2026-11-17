import Foundation

/// A short all-out push before one deadline (user, 11/17: "marathon leetcode
/// and interview prep till my anduril interview on thursday at 6 pm"). While
/// it runs, prep comes first everywhere: Start names a prep category, the
/// put-off-goal nudge asks for prep and nothing else, the screen labeler and
/// the AI prompts know about it, and the popover counts down. It ends by
/// itself at `end`; nothing is stored.
public struct PrepSprint: Equatable, Sendable {
    public var title: String
    public var start: Date
    public var end: Date
    /// Prep categories, first is the default.
    public var categories: [String]
    /// Prep minutes a day under which the nudge asks.
    public var dailyMinutes: Double

    public init(title: String, start: Date, end: Date, categories: [String], dailyMinutes: Double) {
        self.title = title; self.start = start; self.end = end; self.categories = categories; self.dailyMinutes = dailyMinutes
    }

    public static var anduril: PrepSprint {
        let cal = Calendar.current
        let start = cal.date(from: DateComponents(year: 2026, month: 11, day: 17)) ?? .distantPast
        let end = cal.date(from: DateComponents(year: 2026, month: 11, day: 19, hour: 18)) ?? .distantPast
        return PrepSprint(title: "Anduril interview", start: start, end: end,
                          categories: [FocusCategories.leetCode, "Recruiting"], dailyMinutes: 180)
    }

    public static func current(now: Date = Date()) -> PrepSprint? {
        anduril.isOn(now) ? anduril : nil
    }

    public func isOn(_ now: Date) -> Bool { now >= start && now < end }

    public func counts(_ label: String?) -> Bool { label.map(categories.contains) ?? false }

    /// "2d 4h", "5h 12m", "38 min".
    public func timeLeft(now: Date) -> String {
        let m = max(0, Int(end.timeIntervalSince(now) / 60))
        if m >= 24 * 60 { return "\(m / 1440)d \((m % 1440) / 60)h" }
        if m >= 60 { return "\(m / 60)h \(m % 60)m" }
        return "\(m) min"
    }

    /// "Thu 6 PM".
    public var whenText: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = Calendar.current.component(.minute, from: end) == 0 ? "EEE h a" : "EEE h:mm a"
        return f.string(from: end)
    }

    /// One line for the on-device labeler's instructions.
    public var labelerHint: String {
        "Until \(whenText) the student is preparing full-time for a coding interview at Anduril: algorithm and data-structure problems, mock interviews and assistant chats about interview questions are LeetCode; reading about Anduril or the role and practicing behavioral answers are Recruiting."
    }

    /// Appended to the AI system prompts while the sprint runs.
    public func context(now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "EEEE MMM d, h:mm a"
        return """


        Right now (until \(f.string(from: end))): the user is in a marathon of LeetCode and interview prep for their \(title) at that time, \(timeLeft(now: now)) from now. Judge the day against that: prep time (\(categories.joined(separator: ", "))) and problems solved come first; homework and other study waiting until after the interview is the plan, not a failure. Don't suggest anything that takes time away from prep before then.
        """
    }

    /// `base` with the running sprint's context, if any.
    public static func system(_ base: String, now: Date = Date()) -> String {
        guard let s = current(now: now) else { return base }
        return base + s.context(now: now)
    }
}
