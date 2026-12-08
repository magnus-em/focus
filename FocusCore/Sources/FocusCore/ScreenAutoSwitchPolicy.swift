import Foundation

/// Pure rules for hands-free screen engagement (watching lectures / reading PDFs),
/// asymmetric auto-switch thresholds, and manual-nudge ↔ autopilot coordination.
public enum ScreenAutoSwitchPolicy {
    public struct RunRequirement: Equatable, Sendable {
        public let seconds: TimeInterval
        public let minHits: Int

        public init(seconds: TimeInterval, minHits: Int) {
            self.seconds = seconds
            self.minHits = minHits
        }
    }

    public enum ManualNudgeDecision: Equatable, Sendable {
        case allow
        case hold(String)
    }

    public struct ManualNudgeState: Equatable, Sendable {
        public let category: String
        public let at: Date
        public let anchorKeys: Set<String>

        public init(category: String, at: Date, anchorKeys: Set<String>) {
            self.category = category
            self.at = at
            self.anchorKeys = anchorKeys
        }
    }

    public static let fastRunSeconds: TimeInterval = 45
    public static let autoLeaveFocusSeconds: TimeInterval = 3 * 60
    public static let readingIdleSeconds: TimeInterval = 3 * 60
    public static let mediaAwayCapSeconds: TimeInterval = 45 * 60
    public static let manualSettleGraceSeconds: TimeInterval = 90
    public static let maxConsecutiveUncertainSkips = 2

    private static let mediaHosts = [
        "youtube.com/watch", "youtu.be/", "panopto", "echo360", "coursera.org/learn",
        "vimeo.com/", "twitch.tv/", "khanacademy.org", "mit.edu/courses", "lecture",
        "zoom.us", "canvas.yale.edu", "yale.hosted.panopto"
    ]
    private static let mediaApps = [
        "quicktime player", "vlc", "iina", "zoom.us", "zoom", "tv", "podcasts"
    ]
    private static let readingApps = [
        "preview", "books", "skim", "pdf expert", "notion", "obsidian", "goodnotes",
        "notability", "xcode", "visual studio code", "code", "cursor", "terminal",
        "iterm2", "ghostty", "safari", "google chrome", "arc", "firefox"
    ]
    private static let readingSignals = [
        ".pdf", "arxiv", "overleaf", "github.com", "docs.", "documentation",
        "wikipedia", "substack", "medium.com", "man ", "lecture", "notes",
        "chapter", "paper", "homework", "pset", "problem set", "syllabus", "canvas"
    ]

    public static func hasAudibleTitleIndicator(_ title: String) -> Bool {
        title.contains("🔊") || title.contains("▶")
    }

    public static func isMediaSurface(app: String, title: String, url: String?) -> Bool {
        if hasAudibleTitleIndicator(title) { return true }
        let appLow = app.lowercased()
        if mediaApps.contains(where: { appLow.contains($0) }) { return true }
        let combined = "\(title) \(url ?? "")".lowercased()
        if combined.contains("youtube") || combined.contains(" - youtube") { return true }
        return mediaHosts.contains(where: { combined.contains($0) })
    }

    public static func isReadingOrStudySurface(app: String, title: String, url: String?) -> Bool {
        let appLow = app.lowercased()
        let combined = "\(title) \(url ?? "")".lowercased()
        if ScreenClassificationPolicy.isSocialFeed(title: title) { return false }
        if readingSignals.contains(where: { combined.contains($0) }) { return true }
        return readingApps.contains(where: { appLow.contains($0) })
    }

    /// True when the user is actively engaged with the frontmost screen —
    /// either touching input (<90s), watching a playing video/lecture hands-free
    /// (<10m), or reading a static document/study surface (<3m).
    public static func isActivelyEngaged(
        idleSeconds: TimeInterval,
        idleAwaySeconds: TimeInterval = 600,
        app: String,
        title: String,
        url: String?,
        visualFrameChanged: Bool,
        systemAudioPlaying: Bool,
        isOffScreenCategory: Bool = false
    ) -> Bool {
        if idleSeconds < 90 { return true }
        guard !isOffScreenCategory, idleSeconds < idleAwaySeconds else { return false }
        if hasAudibleTitleIndicator(title) { return true }
        if isMediaSurface(app: app, title: title, url: url), visualFrameChanged || systemAudioPlaying {
            return true
        }
        if idleSeconds < readingIdleSeconds, isReadingOrStudySurface(app: app, title: title, url: url) {
            return true
        }
        return false
    }

    /// Prevents `PresenceMonitor` from marking `.idle` away at 10 min while the user
    /// is actively watching a playing frontmost video/lecture (never triggers for
    /// background music over a static non-media window; hard-capped at 45 min).
    public static func shouldDeferIdleAway(
        idleSeconds: TimeInterval,
        app: String,
        title: String,
        url: String?,
        systemAudioPlaying: Bool,
        recentVisualFrameChanged: Bool
    ) -> Bool {
        guard idleSeconds < mediaAwayCapSeconds else { return false }
        if hasAudibleTitleIndicator(title) { return true }
        guard isMediaSurface(app: app, title: title, url: url) else { return false }
        return systemAudioPlaying || recentVisualFrameChanged
    }

    /// Asymmetric duration & hit-count thresholds for `ScreenCoach.trailingRun`:
    /// - Entering focus from life/break/idle: fast (45s / 3 hits).
    /// - High-confidence sources (user-learned, hard rules, Focus-project Admin,
    ///   Working Context Graph, cloud vision/episode): fast (45s / 3 hits),
    ///   except leaving focus for a life category still waits 3 min (`autoLeaveFocusSeconds`)
    ///   so short distractions don't fragment focus blocks.
    public static func runRequirement(
        running: String?,
        candidate: String,
        allProjectAdmin: Bool,
        allHardRule: Bool,
        allLearned: Bool,
        allHighConfidence: Bool,
        screenEverySwitch: Bool,
        screenAutoAll: Bool,
        suggestMinutes: Int
    ) -> RunRequirement {
        if screenEverySwitch { return RunRequirement(seconds: 25, minHits: 2) }
        let candidateIsLife = FocusCategories.isLife(candidate)
        let runningIsFocus = running.map { $0 != "Break" && !FocusCategories.isLife($0) } ?? false
        let leavesFocusForLife = runningIsFocus && candidateIsLife
        let enteringFocus = !candidateIsLife && candidate != "Class" && !runningIsFocus

        if allProjectAdmin || (allHardRule && !leavesFocusForLife) {
            return RunRequirement(seconds: fastRunSeconds, minHits: 3)
        }
        if leavesFocusForLife {
            let secs = screenAutoAll ? autoLeaveFocusSeconds : Double(max(1, suggestMinutes)) * 60
            return RunRequirement(seconds: secs, minHits: 4)
        }
        if enteringFocus || (running == nil && screenAutoAll) || allLearned || allHighConfidence {
            return RunRequirement(seconds: fastRunSeconds, minHits: 3)
        }
        return RunRequirement(seconds: Double(max(1, suggestMinutes)) * 60, minHits: 4)
    }

    /// Coordinates explicit manual category picks with automatic switching:
    /// never fights the exact anchor windows the user picked on, grants a brief
    /// settle grace against immediate life-category reversals, and lets autopilot
    /// resume normally as soon as the user moves to genuinely different windows.
    public static func manualNudgeDecision(
        nudge: ManualNudgeState?,
        running: String?,
        candidate: String,
        runKeys: Set<String>,
        isProjectAdmin: Bool,
        now: Date
    ) -> ManualNudgeDecision {
        guard let nudge, let running, nudge.category == running, !isProjectAdmin else {
            return .allow
        }
        if !runKeys.isEmpty, runKeys.isSubset(of: nudge.anchorKeys) {
            return .hold("You picked \(running) with this window in front")
        }
        if FocusCategories.isLife(candidate),
           now.timeIntervalSince(nudge.at) < manualSettleGraceSeconds {
            return .hold("You just picked \(running) — giving you a moment to settle")
        }
        return .allow
    }

    /// Decides whether a manual Life/Break/Idle → Focus pick can safely teach the
    /// immediately preceding non-Focus window as `pickedCategory` without poisoning
    /// window memory on unrelated entertainment/social tabs ("about to start focus").
    public static func shouldTeachManualSwitch(
        pickedCategory: String,
        lastApp: String,
        lastTitle: String,
        lastCategory: String?,
        lastUncertain: Bool,
        lastSource: String?,
        isGenericTitle: Bool
    ) -> Bool {
        guard !FocusCategories.isLife(pickedCategory), !isGenericTitle else { return false }
        guard !ScreenClassificationPolicy.isSocialFeed(title: lastTitle),
              !ScreenClassificationPolicy.showsNoTask(app: lastApp, title: lastTitle) else { return false }
        if lastCategory == pickedCategory { return true }
        if lastCategory == nil || lastUncertain { return true }
        if lastCategory == "Admin", lastSource != "rule",
           ScreenClassificationPolicy.isCodeWorkspaceOrAssignment(title: lastTitle, text: "") {
            return true
        }
        return false
    }
}
