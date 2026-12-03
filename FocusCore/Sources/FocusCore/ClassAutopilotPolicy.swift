import Foundation

/// Pure calendar-class autopilot policy shared by live screen tracking,
/// periodic expiry checks, and wake/return recovery.
///
/// Design invariant: Focus is AI-driven unless the user explicitly overrides.
/// - During an active calendar class, `Class` holds unless sustained clearly
///   non-lecture work (`Recruiting`, `LeetCode`, Focus-project `Admin`) runs
///   continuously without a manual Class override.
/// - Once a calendar class ends, `Class` never stays stuck: under autopilot it
///   waits briefly for post-class AI screen evidence (any category, focus or
///   life), falls back to the dominant post-class screen category after grace,
///   or stops `Class` cleanly at the calendar end time (including while asleep
///   or across gaps before a later class on the same day).
public enum ClassAutopilotPolicy {
    /// Two calendar classes with a gap shorter than this count as back-to-back.
    public static let contiguousClassGapSeconds: TimeInterval = 15 * 60
    /// A `Class` block started up to this long before a calendar class owns it.
    public static let earlyStartToleranceSeconds: TimeInterval = 15 * 60
    /// Under autopilot, wait up to this long after class ends for a clean screen
    /// run before falling back to dominant post-class screen evidence or stopping.
    public static let exitGraceSeconds: TimeInterval = 5 * 60
    /// In manual-prompt mode, wait briefly after class ends so the prompt can
    /// suggest what is actually on screen instead of a stale pre-class label.
    public static let manualPromptDelaySeconds: TimeInterval = 2 * 60
    /// If post-class work starts within this window of class end, backdate the
    /// switch to `classEnd` so there is no tiny orphan gap. Beyond this window,
    /// stop `Class` at `classEnd` and start the new category at `evidence.start`.
    public static let backdateSlackSeconds: TimeInterval = 10 * 60
    /// Sustained continuous active work on a clearly non-lecture category that
    /// overrides an auto-entered calendar class.
    public static let contradictionSeconds: TimeInterval = 10 * 60

    /// Categories that are never a university lecture (unlike Math/HW/SWE/AI/Quant/Reading).
    public static let nonLectureCategories: Set<String> = [
        FocusCategories.recruiting,
        FocusCategories.leetCode,
    ]

    public struct ClassWindow: Equatable, Sendable {
        public let key: String
        public let title: String
        public let start: Date
        public let end: Date

        public init(key: String, title: String, start: Date, end: Date) {
            self.key = key
            self.title = title
            self.start = start
            self.end = end
        }
    }

    public struct ScreenEvidence: Equatable, Sendable {
        public let category: String
        public let start: Date
        public let summary: String
        public let keys: Set<String>
        public let trusted: Bool
        public let projectAdmin: Bool

        public init(
            category: String,
            start: Date,
            summary: String = "",
            keys: Set<String> = [],
            trusted: Bool = false,
            projectAdmin: Bool = false
        ) {
            self.category = category
            self.start = start
            self.summary = summary
            self.keys = keys
            self.trusted = trusted
            self.projectAdmin = projectAdmin
        }

        public var isNonLecture: Bool {
            projectAdmin || ClassAutopilotPolicy.nonLectureCategories.contains(category)
        }
    }

    public struct Input: Equatable, Sendable {
        public var now: Date
        public var autoAlways: Bool
        public var runningLabel: String?
        public var blockStart: Date?
        public var classes: [ClassWindow]
        public var promptedKeys: Set<String>
        public var declinedKeys: Set<String>
        public var exitAskedKeys: Set<String>
        /// Explicit user overrides:
        /// - `lectureOverrideKey(lecture.key)` pins `Class` during that lecture.
        /// - `blockOverrideKey(blockStart)` or `endedOverrideKey(ended.key)` pins `Class` past class end / outside calendar.
        public var manualOverrideKeys: Set<String>
        public var isAwayOrSleeping: Bool
        /// Clean trailing screen run since `ownedClass.end` (any category: focus or life).
        public var postClassRun: ScreenEvidence?
        /// Dominant active screen category over `[ownedClass.end, now]` (used after grace).
        public var postClassDominant: ScreenEvidence?
        /// Sustained >= 10m active run of a non-lecture category during an active calendar class.
        public var duringClassContradiction: ScreenEvidence?
        /// True when a non-Class block running before `lecture.start` is actively confirmed on
        /// screen as a non-lecture category after `lecture.start` (user clearly skipped class).
        public var activeNonLecturePreClass: Bool

        public init(
            now: Date,
            autoAlways: Bool,
            runningLabel: String?,
            blockStart: Date?,
            classes: [ClassWindow],
            promptedKeys: Set<String> = [],
            declinedKeys: Set<String> = [],
            exitAskedKeys: Set<String> = [],
            manualOverrideKeys: Set<String> = [],
            isAwayOrSleeping: Bool = false,
            postClassRun: ScreenEvidence? = nil,
            postClassDominant: ScreenEvidence? = nil,
            duringClassContradiction: ScreenEvidence? = nil,
            activeNonLecturePreClass: Bool = false
        ) {
            self.now = now
            self.autoAlways = autoAlways
            self.runningLabel = runningLabel
            self.blockStart = blockStart
            self.classes = classes
            self.promptedKeys = promptedKeys
            self.declinedKeys = declinedKeys
            self.exitAskedKeys = exitAskedKeys
            self.manualOverrideKeys = manualOverrideKeys
            self.isAwayOrSleeping = isAwayOrSleeping
            self.postClassRun = postClassRun
            self.postClassDominant = postClassDominant
            self.duringClassContradiction = duringClassContradiction
            self.activeNonLecturePreClass = activeNonLecturePreClass
        }
    }

    public enum Decision: Equatable, Sendable {
        /// Stay in `Class` for now (active calendar lecture or explicit user override).
        case stayInClass(reason: String)
        /// Class just ended; wait briefly for AI screen evidence before falling back.
        case waitForPostClassEvidence(ended: ClassWindow)
        /// Auto-exit `Class` into the AI-observed category. When `gapSplit` is true,
        /// stop `Class` at `classEnd` and start `evidence.category` at `switchAt`.
        case autoExitClassToCategory(ended: ClassWindow, evidence: ScreenEvidence, classEnd: Date, switchAt: Date, gapSplit: Bool)
        /// Auto-stop an ended `Class` block at `stopAt` (away/sleeping or no clear screen category after grace).
        case autoStopEndedClass(ended: ClassWindow, stopAt: Date)
        /// Running `Class` belonged to an earlier class that ended before a gap, and a later class is now live.
        case splitEndedClassForNext(ended: ClassWindow, next: ClassWindow, enterNext: Bool)
        /// Sustained non-lecture work contradicted an auto-entered calendar class.
        case autoOverrideActiveClass(lecture: ClassWindow, evidence: ScreenEvidence)
        /// Manual-mode card asking what happened after class ended.
        case promptClassExit(ended: ClassWindow)
        /// Auto-enter `Class` at the start of a calendar class.
        case autoEnterClass(lecture: ClassWindow)
        /// Manual-mode card asking whether to track the calendar class.
        case promptClassEntry(lecture: ClassWindow)
        /// Calendar class logic does not apply; proceed to normal AI screen switching.
        case fallThroughToScreenAI
    }

    public static func lectureOverrideKey(_ classKey: String) -> String { "lecture|\(classKey)" }
    public static func endedOverrideKey(_ classKey: String) -> String { "ended|\(classKey)" }
    public static func blockOverrideKey(_ blockStart: Date) -> String { "block@\(Int(blockStart.timeIntervalSince1970))" }

    public static func currentClass(at now: Date, in classes: [ClassWindow]) -> ClassWindow? {
        classes.sorted { $0.start < $1.start }
            .first { $0.start <= now && $0.end > now }
    }

    /// Finds the calendar class (merging contiguous back-to-back classes with gap < 15m)
    /// that owns a `Class` block started at `blockStart`. Never bridges across gaps >= 15m,
    /// so a morning/early-afternoon lecture cannot silently fuse into a later lecture.
    public static func ownedClass(blockStart: Date, in classes: [ClassWindow]) -> ClassWindow? {
        let sorted = classes.sorted { $0.start < $1.start }
        guard let idx = sorted.firstIndex(where: {
            blockStart >= $0.start.addingTimeInterval(-earlyStartToleranceSeconds) && blockStart < $0.end
        }) else {
            return nil
        }
        var owned = sorted[idx]
        var nextIdx = idx + 1
        while nextIdx < sorted.count {
            let candidate = sorted[nextIdx]
            if candidate.start.timeIntervalSince(owned.end) < contiguousClassGapSeconds {
                owned = ClassWindow(
                    key: candidate.key,
                    title: candidate.title,
                    start: owned.start,
                    end: max(owned.end, candidate.end)
                )
                nextIdx += 1
            } else {
                break
            }
        }
        return owned
    }

    public static func evaluate(_ input: Input) -> Decision {
        let current = currentClass(at: input.now, in: input.classes)

        if input.runningLabel == "Class" {
            let blockOverride = input.blockStart.map { input.manualOverrideKeys.contains(blockOverrideKey($0)) } ?? false
            if blockOverride {
                return .stayInClass(reason: "You chose Class")
            }

            if let start = input.blockStart, let owned = ownedClass(blockStart: start, in: input.classes) {
                if input.now >= owned.end {
                    if input.manualOverrideKeys.contains(endedOverrideKey(owned.key)) {
                        return .stayInClass(reason: "You chose to stay in Class")
                    }

                    // A later, separate calendar class has already begun across a gap >= 15m.
                    if let next = current, next.key != owned.key, next.start >= owned.end {
                        if input.autoAlways {
                            let enterNext = !input.declinedKeys.contains(next.key) && !input.promptedKeys.contains(next.key)
                            return .splitEndedClassForNext(ended: owned, next: next, enterNext: enterNext)
                        }
                        if !input.exitAskedKeys.contains(owned.key) {
                            return .promptClassExit(ended: owned)
                        }
                        return .fallThroughToScreenAI
                    }

                    if input.autoAlways {
                        if let run = input.postClassRun {
                            let gapSplit = run.start.timeIntervalSince(owned.end) > backdateSlackSeconds
                            let switchAt = gapSplit ? run.start : owned.end
                            return .autoExitClassToCategory(
                                ended: owned,
                                evidence: run,
                                classEnd: owned.end,
                                switchAt: switchAt,
                                gapSplit: gapSplit
                            )
                        }
                        if !input.isAwayOrSleeping && input.now.timeIntervalSince(owned.end) < exitGraceSeconds {
                            return .waitForPostClassEvidence(ended: owned)
                        }
                        if !input.isAwayOrSleeping, let dom = input.postClassDominant {
                            let gapSplit = dom.start.timeIntervalSince(owned.end) > backdateSlackSeconds
                            let switchAt = gapSplit ? dom.start : owned.end
                            return .autoExitClassToCategory(
                                ended: owned,
                                evidence: dom,
                                classEnd: owned.end,
                                switchAt: switchAt,
                                gapSplit: gapSplit
                            )
                        }
                        return .autoStopEndedClass(ended: owned, stopAt: owned.end)
                    } else {
                        if !input.exitAskedKeys.contains(owned.key) {
                            if !input.isAwayOrSleeping && input.postClassRun == nil
                                && input.now.timeIntervalSince(owned.end) < manualPromptDelaySeconds {
                                return .waitForPostClassEvidence(ended: owned)
                            }
                            return .promptClassExit(ended: owned)
                        }
                        // User dismissed/already saw the exit card without explicitly locking Class:
                        // let screen tracking take over instead of staying stuck in Class forever.
                        return .fallThroughToScreenAI
                    }
                }

                // Still inside the owned calendar class window.
                if let active = current {
                    let lecturePinned = input.manualOverrideKeys.contains(lectureOverrideKey(active.key))
                    if input.autoAlways, !lecturePinned,
                       let contra = input.duringClassContradiction, contra.isNonLecture {
                        return .autoOverrideActiveClass(lecture: active, evidence: contra)
                    }
                    return .stayInClass(reason: "In \(active.title)")
                }
            }

            if let active = current {
                let lecturePinned = input.manualOverrideKeys.contains(lectureOverrideKey(active.key))
                if input.autoAlways, !lecturePinned,
                   let contra = input.duringClassContradiction, contra.isNonLecture {
                    return .autoOverrideActiveClass(lecture: active, evidence: contra)
                }
                return .stayInClass(reason: "In \(active.title)")
            }

            // Running Class with no active calendar class, no owned ended class, and no manual override:
            // never trap the user in stale Class — let screen AI take over.
            return .fallThroughToScreenAI
        }

        // Not currently running Class: check whether an active calendar class should start.
        if let lecture = current, !input.declinedKeys.contains(lecture.key) {
            if input.autoAlways {
                guard !input.promptedKeys.contains(lecture.key) else { return .fallThroughToScreenAI }
                if input.activeNonLecturePreClass {
                    return .fallThroughToScreenAI
                }
                return .autoEnterClass(lecture: lecture)
            }
            if !input.promptedKeys.contains(lecture.key) {
                return .promptClassEntry(lecture: lecture)
            }
        }

        return .fallThroughToScreenAI
    }
}
