import Foundation
import FocusCore

/// First-class internal telemetry for study performed inside Focus itself
/// (Interview Prep Hub, Reading List, Course Drills, Recruiting, Ask Focus).
/// Replaces the blind "Checking Focus" short-circuit so in-app work counts
/// toward focus streaks, screen spans, Day Records, and Insights without OCR.
@MainActor
final class FocusActivityTracker: ObservableObject {
    static let shared = FocusActivityTracker()

    struct Activity: Equatable {
        var category: String
        var title: String
        var summary: String
        var course: String?
        var source: String
        var startedAt: Date

        init(category: String, title: String, summary: String, course: String? = nil,
             source: String, startedAt: Date = Date()) {
            self.category = category
            self.title = title
            self.summary = summary
            self.course = course
            self.source = source
            self.startedAt = startedAt
        }
    }

    @Published private(set) var active: Activity?

    private init() {}

    func set(_ activity: Activity?) {
        if let cur = active, let next = activity,
           cur.category == next.category && cur.title == next.title && cur.course == next.course && cur.source == next.source {
            return
        }
        active = activity
    }

    func clear(source: String) {
        if active?.source == source {
            active = nil
        }
    }

    static func category(forReadingItem item: ReadingItem) -> String {
        let lower = (item.title + " " + item.tags.joined(separator: " ") + " " + item.url).lowercased()
        let mlHints = ["arxiv", "transformer", "attention", "neural", "deep learning", "machine learning",
                       "llm", "diffusion", "rlhf", "backprop", "gradient", "deltanet", "karpathy"]
        if mlHints.contains(where: lower.contains) { return "AI" }
        return "Reading"
    }

    static func category(forTrack track: ProblemDomain) -> String {
        switch track {
        case .swe: FocusCategories.leetCode
        case .quant: "Quant"
        case .ml: "AI"
        }
    }
}
