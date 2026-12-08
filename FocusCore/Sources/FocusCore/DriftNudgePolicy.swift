import Foundation

/// Pure policy for real-time drift accountability nudges: detects specific off-task drift
/// (news, aimless email, unrelated YouTube, social feeds, media) and formats honest,
/// concrete copy naming the focus stretch just completed and today's running distractor total.
public enum DriftNudgePolicy {
    public enum Kind: String, Equatable, Sendable {
        case news
        case email
        case unrelatedYouTube
        case socialFeed
        case media
        case other
    }

    public struct Input: Equatable, Sendable {
        public var blockCategory: String
        public var distractorName: String
        public var app: String
        public var bundle: String
        public var title: String
        public var url: String?
        public var streakMinutes: Double
        public var bestStreakMinutes: Double
        public var todayDistractorMinutes: Double
        public var driftSeconds: TimeInterval

        public init(
            blockCategory: String,
            distractorName: String,
            app: String,
            bundle: String,
            title: String,
            url: String?,
            streakMinutes: Double,
            bestStreakMinutes: Double,
            todayDistractorMinutes: Double,
            driftSeconds: TimeInterval
        ) {
            self.blockCategory = blockCategory
            self.distractorName = distractorName
            self.app = app
            self.bundle = bundle
            self.title = title
            self.url = url
            self.streakMinutes = streakMinutes
            self.bestStreakMinutes = bestStreakMinutes
            self.todayDistractorMinutes = todayDistractorMinutes
            self.driftSeconds = driftSeconds
        }
    }

    public struct CardCopy: Equatable, Sendable {
        public var kind: Kind
        public var icon: String
        public var title: String
        public var subtitle: String
        public var detail: String
        public var backTitle: String
        public var breakTitle: String
        public var allowFocusTitle: String?
    }

    public static func classify(name: String, app: String, bundle: String, title: String, url: String?) -> Kind {
        let lowerName = name.lowercased()
        if lowerName == "news"
            || bundle.lowercased() == "com.apple.news"
            || ScreenClassificationPolicy.isNewspaper(title: title, url: url)
            || ScreenClassificationPolicy.isNewsVideo(title: title) {
            return .news
        }
        if lowerName == "email" || lowerName == "mail"
            || ScreenClassificationPolicy.isMailThread(app: app, title: title, url: url) {
            return .email
        }
        if lowerName == "youtube"
            || (url?.lowercased().contains("youtube.com") == true)
            || title.lowercased().contains("youtube") {
            return .unrelatedYouTube
        }
        if ["x", "reddit", "instagram", "tiktok", "bluesky", "threads", "facebook", "hacker news", "linkedin", "discord"]
            .contains(lowerName)
            || ScreenClassificationPolicy.isSocialFeed(title: title) {
            return .socialFeed
        }
        if ["netflix", "twitch", "spotify", "photos", "music", "tv", "podcasts"].contains(lowerName)
            || ScreenClassificationPolicy.isPersonalMediaApp(app: app, bundle: bundle) {
            return .media
        }
        return .other
    }

    /// Email gets a gentler grace window (e.g. 60s) so checking a 2FA code or grabbing a link doesn't nag,
    /// while lingering aimlessly in the inbox triggers the drift card.
    public static func graceSeconds(for kind: Kind, config: DriftConfig = TrackingRulesRegistry.current.driftConfig) -> TimeInterval {
        switch kind {
        case .email:
            return config.emailGraceSeconds
        case .news, .unrelatedYouTube, .socialFeed, .media, .other:
            return config.nudgeAfterSeconds
        }
    }

    public static func buildCard(_ input: Input) -> CardCopy {
        let kind = classify(
            name: input.distractorName,
            app: input.app,
            bundle: input.bundle,
            title: input.title,
            url: input.url
        )
        let hasStretch = input.streakMinutes >= 1
        let streakMin = max(1, Int(input.streakMinutes.rounded()))
        let todayMin = Int(input.todayDistractorMinutes.rounded())
        let driftMin = max(1, Int((input.driftSeconds / 60).rounded()))
        let block = input.blockCategory

        let icon: String
        let title: String
        let subtitle: String
        switch kind {
        case .news:
            icon = "newspaper"
            title = "Drifted to the news"
            subtitle = hasStretch
                ? "You focused on \(block) for \(streakMin)m — now you're reading the news."
                : "You're in \(block), but right now you're reading the news."
        case .email:
            icon = "envelope.open"
            title = "Still browsing email?"
            subtitle = hasStretch
                ? "You're in \(block) (\(streakMin)m stretch), now in email for \(driftMin)m."
                : "You're in \(block), now in email for \(driftMin)m."
        case .unrelatedYouTube:
            icon = "play.rectangle"
            title = "Unrelated YouTube?"
            subtitle = hasStretch
                ? "You focused on \(block) for \(streakMin)m — now it looks like unrelated YouTube."
                : "You're in \(block), but right now it looks like unrelated YouTube."
        case .socialFeed:
            icon = "bubble.left.and.exclamationmark.bubble.right"
            title = "Drifted to \(input.distractorName)"
            subtitle = hasStretch
                ? "You focused on \(block) for \(streakMin)m — now you're back on \(input.distractorName)."
                : "You're in \(block), but right now you're on \(input.distractorName)."
        case .media:
            icon = "sparkles.tv"
            title = "Drifted to \(input.distractorName)"
            subtitle = hasStretch
                ? "You focused on \(block) for \(streakMin)m — now you're in \(input.distractorName)."
                : "You're in \(block), but right now you're in \(input.distractorName)."
        case .other:
            icon = "exclamationmark.bubble"
            title = "Distracted by \(input.distractorName)?"
            subtitle = hasStretch
                ? "\(input.distractorName) interrupted \(streakMin)m of \(block)."
                : "You're in \(block), but right now you're on \(input.distractorName)."
        }

        var detailParts: [String] = []
        if todayMin >= 1 {
            let label = kind == .news ? "News" : (kind == .email ? "Email" : (kind == .unrelatedYouTube ? "YouTube" : input.distractorName))
            detailParts.append("\(todayMin)m on \(label) today")
        }
        if hasStretch {
            if input.bestStreakMinutes >= input.streakMinutes + 1 {
                detailParts.append("Best stretch today: \(Int(input.bestStreakMinutes.rounded()))m")
            } else {
                detailParts.append("That was your longest stretch today")
            }
        } else if input.bestStreakMinutes >= 2 {
            detailParts.append("Best stretch today: \(Int(input.bestStreakMinutes.rounded()))m")
        } else if detailParts.isEmpty {
            detailParts.append("Jump back to \(block), take a break, or mark this as Focus.")
        }

        let suggestedRule = TrackingRuleSet.suggestRule(
            app: input.app,
            bundle: input.bundle,
            title: input.title,
            url: input.url,
            action: .focus(category: block)
        )

        return CardCopy(
            kind: kind,
            icon: icon,
            title: title,
            subtitle: subtitle,
            detail: detailParts.joined(separator: " · "),
            backTitle: "Back to \(block)",
            breakTitle: "Switch to Break",
            allowFocusTitle: suggestedRule != nil ? "This is Focus" : nil
        )
    }
}
