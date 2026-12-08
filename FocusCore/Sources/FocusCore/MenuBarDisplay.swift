import Foundation

public enum MenuBarStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case minimal
    case compact
    case iconOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .minimal: return "Dot + time"
        case .compact: return "Label + time"
        case .iconOnly: return "Icon only"
        }
    }

    public var subtitle: String {
        switch self {
        case .minimal: return "Category dot and timer (52:23)"
        case .compact: return "Short group name and timer (Career 52:23)"
        case .iconOnly: return "Focus indicator only, click for details"
        }
    }
}

public enum MenuBarIndicator: Equatable, Sendable {
    case dot
    case ring
    case paused
}

public enum MenuBarDisplay {
    public struct Presentation: Equatable, Sendable {
        public let indicator: MenuBarIndicator
        public let text: String?
        public let streakSymbol: String?
        public let streakText: String?
        public let accessibilityLabel: String

        public init(
            indicator: MenuBarIndicator,
            text: String?,
            streakSymbol: String? = nil,
            streakText: String? = nil,
            accessibilityLabel: String
        ) {
            self.indicator = indicator
            self.text = text
            self.streakSymbol = streakSymbol
            self.streakText = streakText
            self.accessibilityLabel = accessibilityLabel
        }
    }

    public struct ReadingInfo: Equatable, Sendable {
        public let head: String
        public let detail: String

        public init(head: String, detail: String) {
            self.head = head
            self.detail = detail
        }
    }

    public struct AwayInfo: Equatable, Sendable {
        public let name: String
        public let elapsed: TimeInterval

        public init(name: String, elapsed: TimeInterval) {
            self.name = name
            self.elapsed = elapsed
        }
    }

    public static func shortGroupName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Focus" }
        var candidate = trimmed
        if candidate.count > 11 {
            if let range = candidate.range(of: " & ") {
                candidate = String(candidate[..<range.lowerBound])
            } else if let range = candidate.range(of: " / ") {
                candidate = String(candidate[..<range.lowerBound])
            }
        }
        return truncate(candidate, max: 12)
    }

    public static func formatTimer(
        style: MenuBarStyle,
        groupName: String,
        timeText: String,
        isRunning: Bool,
        isOnBreak: Bool,
        isCoop: Bool = false,
        showStreak: Bool = false,
        showReading: Bool = false,
        streakElapsed: TimeInterval? = nil,
        away: AwayInfo? = nil,
        reading: ReadingInfo? = nil,
        pomodoroBadge: String? = nil,
        isPomodoroCountdown: Bool = false
    ) -> Presentation {
        let indicator: MenuBarIndicator = !isRunning ? .paused : (isOnBreak ? .ring : .dot)
        let fullName = isOnBreak ? "Break" : (groupName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Focus" : groupName)
        let statusSuffix = isRunning ? "" : " paused"
        let coopSuffix = isCoop ? " 2×" : ""
        let badgeSuffix = (pomodoroBadge?.isEmpty == false) ? " · \(pomodoroBadge!)" : ""

        if style == .iconOnly {
            var access = "\(fullName)\(statusSuffix), \(timeText)"
            if isPomodoroCountdown { access += " left" }
            if let pomodoroBadge, !pomodoroBadge.isEmpty { access += ", pomodoro \(pomodoroBadge)" }
            return Presentation(
                indicator: indicator,
                text: nil,
                accessibilityLabel: access
            )
        }

        let baseText: String
        switch style {
        case .minimal:
            baseText = "\(timeText)\(badgeSuffix)\(coopSuffix)"
        case .compact:
            let label = isOnBreak ? "Break" : shortGroupName(fullName)
            baseText = "\(label) \(timeText)\(badgeSuffix)\(coopSuffix)"
        case .iconOnly:
            baseText = ""
        }

        var streakSymbol: String?
        var streakText: String?
        if showStreak, isRunning, !isOnBreak {
            if let elapsed = streakElapsed {
                streakSymbol = "flame.fill"
                streakText = clock(elapsed)
            } else if let away {
                streakText = "\(shortDistraction(away.name)) \(clock(away.elapsed))"
            }
            if showReading, let reading, let existing = streakText {
                streakText = "\(existing) · \(describeReading(reading))"
            }
        }

        var access = "\(fullName)\(statusSuffix), \(timeText)"
        if isPomodoroCountdown { access += " left" }
        if let pomodoroBadge, !pomodoroBadge.isEmpty { access += ", pomodoro \(pomodoroBadge)" }
        if isCoop { access += ", co-op 2x" }
        if let streakText {
            access += ", \(streakSymbol == nil ? "" : "without a distraction ")\(streakText)"
        }

        return Presentation(
            indicator: indicator,
            text: baseText,
            streakSymbol: streakSymbol,
            streakText: streakText,
            accessibilityLabel: access
        )
    }

    public static func formatPrepStopwatch(
        style: MenuBarStyle,
        trackName: String,
        elapsedText: String,
        targetMinutes: Int
    ) -> Presentation {
        let access = "\(trackName) prep, \(elapsedText) of \(targetMinutes):00"
        switch style {
        case .iconOnly:
            return Presentation(indicator: .dot, text: nil, accessibilityLabel: access)
        case .minimal:
            return Presentation(indicator: .dot, text: elapsedText, accessibilityLabel: access)
        case .compact:
            return Presentation(indicator: .dot, text: "\(trackName) \(elapsedText)/\(targetMinutes)m", accessibilityLabel: access)
        }
    }

    public static func formatMock(
        style: MenuBarStyle,
        elapsedText: String,
        totalMinutes: Int,
        alertMinute: Int? = nil,
        alertTitle: String? = nil
    ) -> Presentation {
        let access: String
        if let alertTitle, !alertTitle.isEmpty {
            access = "Timed mock interview, \(elapsedText), \(alertTitle)"
        } else {
            access = "Timed mock interview, \(elapsedText) of \(totalMinutes) minutes"
        }
        switch style {
        case .iconOnly:
            return Presentation(indicator: .dot, text: nil, accessibilityLabel: access)
        case .minimal:
            let text = alertMinute.map { "\(elapsedText) · \($0)m" } ?? elapsedText
            return Presentation(indicator: .dot, text: text, accessibilityLabel: access)
        case .compact:
            let text: String
            if let alertTitle, !alertTitle.isEmpty {
                text = "Mock \(elapsedText) · \(truncate(alertTitle, max: 18))"
            } else {
                text = "Mock \(elapsedText)/\(totalMinutes)m"
            }
            return Presentation(indicator: .dot, text: text, accessibilityLabel: access)
        }
    }

    public static func describeReading(_ reading: ReadingInfo) -> String {
        "\(reading.head): \(truncate(reading.detail, max: 24))"
    }

    public static func clock(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return s >= 3600
            ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
            : String(format: "%d:%02d", s / 60, s % 60)
    }

    public static func shortDistraction(_ name: String) -> String {
        var n = name
        if let i = n.range(of: " (") { n = String(n[..<i.lowerBound]) }
        if n.hasSuffix(" browsing") { n = String(n.dropLast(" browsing".count)) }
        return truncate(n, max: 14)
    }

    public static func truncate(_ text: String, max limit: Int) -> String {
        guard limit > 1, text.count > limit else { return text }
        let trimmed = text.prefix(limit - 1).trimmingCharacters(in: .whitespaces)
        return trimmed + "…"
    }
}
