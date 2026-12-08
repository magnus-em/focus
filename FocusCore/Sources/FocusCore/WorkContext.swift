import Foundation

/// Persistent Working Context Graph ("Focus Memory") that bridges planning/review sessions
/// and ongoing workstreams into live classification, study notes, episodes, and recommendations.
///
/// Unlike ephemeral 15-minute in-memory buffers (which vanish on Messages glances, locks, or
/// relaunches), `WorkContext` persists structured active/planned threads (category, optional course,
/// priority, artifacts like repos/SSH hosts/assignment slugs, and semantic keywords) across days
/// with exponential recency decay. Fully dynamic — works for any user/preset with zero hardcoded
/// personal courses or projects.
public enum WorkContext {
    public enum ThreadState: String, Codable, Equatable, Sendable {
        case planned
        case active
        case paused
        case completed
    }

    public enum ThreadSource: String, Codable, Equatable, Sendable {
        case planning
        case episode
        case liveScreen
        case courseRoster
        case calendarExam
        case prepTarget
        case recruiting
        case userCorrection
        case commitment
        case agent
    }

    public struct Thread: Codable, Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String
        public var category: String
        public var course: String?
        public var state: ThreadState
        /// 1 = top priority / explicitly planned next, 2 = active today/week, 3 = background.
        public var priority: Int
        public var keywords: [String]
        /// Concrete identifiers: repo names, workspace folders, SSH hosts, assignment slugs, hosts.
        public var artifacts: [String]
        public var nextActions: [String]
        public var sources: [ThreadSource]
        public var createdAt: Date
        public var lastSeenAt: Date
        public var lastWorkedAt: Date?
        public var evidenceCount: Int
        public var confirmedByUser: Bool
        public var pinned: Bool
        public var expiresAt: Date?

        public init(
            id: String,
            title: String,
            category: String,
            course: String? = nil,
            state: ThreadState = .active,
            priority: Int = 2,
            keywords: [String] = [],
            artifacts: [String] = [],
            nextActions: [String] = [],
            sources: [ThreadSource] = [],
            createdAt: Date = Date(),
            lastSeenAt: Date = Date(),
            lastWorkedAt: Date? = nil,
            evidenceCount: Int = 1,
            confirmedByUser: Bool = false,
            pinned: Bool = false,
            expiresAt: Date? = nil
        ) {
            self.id = id
            self.title = title
            self.category = category
            self.course = course
            self.state = state
            self.priority = max(1, min(priority, 3))
            self.keywords = keywords
            self.artifacts = artifacts
            self.nextActions = nextActions
            self.sources = sources
            self.createdAt = createdAt
            self.lastSeenAt = lastSeenAt
            self.lastWorkedAt = lastWorkedAt
            self.evidenceCount = max(1, evidenceCount)
            self.confirmedByUser = confirmedByUser
            self.pinned = pinned
            self.expiresAt = expiresAt
        }
    }

    public struct State: Codable, Equatable, Sendable {
        public var version: Int
        public var updatedAt: Date
        public var threads: [Thread]
        public var recentPlanningSummary: String?
        public var recentPlanningAt: Date?

        public init(
            version: Int = 1,
            updatedAt: Date = Date(),
            threads: [Thread] = [],
            recentPlanningSummary: String? = nil,
            recentPlanningAt: Date? = nil
        ) {
            self.version = version
            self.updatedAt = updatedAt
            self.threads = threads
            self.recentPlanningSummary = recentPlanningSummary
            self.recentPlanningAt = recentPlanningAt
        }
    }

    public struct Match: Equatable, Sendable {
        public var threadID: String
        public var threadTitle: String
        public var category: String
        public var course: String?
        public var reason: String
        public var score: Double
        public var matchedSignals: [String]
        public var rescuedLifeLabel: Bool
    }

    public struct Signal: Sendable {
        public var app: String
        public var title: String
        public var url: String?
        public var text: String
        public var summary: String
        public var topic: String
        public var course: String?
        public var category: String?
        public var concepts: [String]
        public var activity: String?
        public var at: Date
        public var source: ThreadSource

        public init(
            app: String,
            title: String,
            url: String? = nil,
            text: String = "",
            summary: String = "",
            topic: String = "",
            course: String? = nil,
            category: String? = nil,
            concepts: [String] = [],
            activity: String? = nil,
            at: Date = Date(),
            source: ThreadSource = .liveScreen
        ) {
            self.app = app
            self.title = title
            self.url = url
            self.text = text
            self.summary = summary
            self.topic = topic
            self.course = course
            self.category = category
            self.concepts = concepts
            self.activity = activity
            self.at = at
            self.source = source
        }
    }

    public struct Graph: Sendable {
        public var state: State
        public let maxThreads: Int

        public init(state: State = State(), maxThreads: Int = 24) {
            self.state = state
            self.maxThreads = max(6, min(maxThreads, 64))
        }

        // MARK: - Ranking & Lifecycle

        public func relevanceScore(of thread: Thread, at now: Date) -> Double {
            if thread.state == .completed { return 0 }
            if let exp = thread.expiresAt, exp < now, !thread.pinned { return 0 }
            let anchor = max(thread.lastSeenAt, thread.lastWorkedAt ?? .distantPast)
            let ageHours = max(0, now.timeIntervalSince(anchor) / 3600)
            let halfLife: Double = thread.pinned ? 96 : (thread.confirmedByUser ? 48 : 20)
            let decay = pow(0.5, ageHours / halfLife)
            let priorityBoost: Double = thread.priority == 1 ? 1.55 : (thread.priority == 2 ? 1.15 : 0.85)
            let stateBoost: Double = switch thread.state {
            case .active: 1.25
            case .planned: 1.18
            case .paused: 0.75
            case .completed: 0
            }
            let pinBoost: Double = thread.pinned ? 1.8 : 1.0
            let evidenceBoost = 1.0 + min(0.5, log2(Double(max(1, thread.evidenceCount))) * 0.14)
            return decay * priorityBoost * stateBoost * pinBoost * evidenceBoost
        }

        public func rankedActiveThreads(at now: Date = Date(), limit: Int = 10) -> [Thread] {
            state.threads
                .filter { $0.state != .completed && relevanceScore(of: $0, at: now) > 0.03 }
                .sorted { lhs, rhs in
                    if lhs.pinned != rhs.pinned { return lhs.pinned }
                    let ls = relevanceScore(of: lhs, at: now)
                    let rs = relevanceScore(of: rhs, at: now)
                    if abs(ls - rs) > 0.001 { return ls > rs }
                    return lhs.lastSeenAt > rhs.lastSeenAt
                }
                .prefix(limit)
                .map { $0 }
        }

        public mutating func prune(at now: Date = Date()) {
            let maxIdle: TimeInterval = 14 * 86400
            state.threads.removeAll { t in
                if t.pinned { return false }
                if t.state == .completed && now.timeIntervalSince(t.lastSeenAt) > 2 * 86400 { return true }
                if let exp = t.expiresAt, exp < now { return true }
                return now.timeIntervalSince(t.lastSeenAt) > maxIdle
            }
            if state.threads.count > maxThreads {
                let ranked = state.threads.sorted { relevanceScore(of: $0, at: now) > relevanceScore(of: $1, at: now) }
                state.threads = Array(ranked.prefix(maxThreads))
            }
            if let planAt = state.recentPlanningAt, now.timeIntervalSince(planAt) > 36 * 3600 {
                state.recentPlanningSummary = nil
                state.recentPlanningAt = nil
            }
        }

        public mutating func upsert(_ incoming: Thread, at now: Date = Date()) {
            if let idx = state.threads.firstIndex(where: { $0.id == incoming.id }) {
                var cur = state.threads[idx]
                if !incoming.title.isEmpty && (incoming.title.count >= cur.title.count || incoming.confirmedByUser) {
                    cur.title = incoming.title
                }
                if incoming.confirmedByUser || !cur.confirmedByUser {
                    cur.category = incoming.category
                }
                if let c = incoming.course, !c.isEmpty { cur.course = c }
                if incoming.state == .active {
                    cur.state = .active
                    cur.lastWorkedAt = max(cur.lastWorkedAt ?? .distantPast, incoming.lastWorkedAt ?? now)
                } else if cur.state != .active && cur.state != .completed {
                    cur.state = incoming.state
                } else if cur.state == .completed && incoming.lastSeenAt > cur.lastSeenAt {
                    cur.state = incoming.state
                }
                cur.priority = min(cur.priority, incoming.priority)
                cur.keywords = Self.mergeUnique(cur.keywords, incoming.keywords, limit: 40)
                cur.artifacts = Self.mergeUnique(cur.artifacts, incoming.artifacts, limit: 20)
                cur.nextActions = Self.mergeUnique(incoming.nextActions, cur.nextActions, limit: 5)
                for src in incoming.sources where !cur.sources.contains(src) { cur.sources.append(src) }
                cur.lastSeenAt = max(cur.lastSeenAt, incoming.lastSeenAt)
                if let worked = incoming.lastWorkedAt {
                    cur.lastWorkedAt = max(cur.lastWorkedAt ?? .distantPast, worked)
                }
                cur.evidenceCount += incoming.evidenceCount
                cur.confirmedByUser = cur.confirmedByUser || incoming.confirmedByUser
                cur.pinned = cur.pinned || incoming.pinned
                if let exp = incoming.expiresAt {
                    cur.expiresAt = max(cur.expiresAt ?? .distantPast, exp)
                }
                state.threads[idx] = cur
            } else {
                state.threads.append(incoming)
            }
            state.updatedAt = max(state.updatedAt, now)
            prune(at: now)
        }

        public mutating func setPinned(_ id: String, pinned: Bool, at now: Date = Date()) {
            guard let idx = state.threads.firstIndex(where: { $0.id == id }) else { return }
            state.threads[idx].pinned = pinned
            if pinned { state.threads[idx].priority = 1 }
            state.threads[idx].lastSeenAt = max(state.threads[idx].lastSeenAt, now)
            state.updatedAt = now
        }

        public mutating func setState(_ id: String, state newState: ThreadState, at now: Date = Date()) {
            guard let idx = state.threads.firstIndex(where: { $0.id == id }) else { return }
            state.threads[idx].state = newState
            state.threads[idx].lastSeenAt = max(state.threads[idx].lastSeenAt, now)
            state.updatedAt = now
        }

        public mutating func remove(_ id: String, at now: Date = Date()) {
            state.threads.removeAll { $0.id == id }
            state.updatedAt = now
        }

        // MARK: - Ingestion

        /// Extracts active or planned workstreams from any observation (Grok episode OR offline screen sample).
        /// Crucial bridge: planning/triage chats (even when labeled `Admin`) emit `.planned` threads for the
        /// courses, assignments, repos, or projects discussed so subsequent work is recognized immediately.
        @discardableResult
        public mutating func ingest(
            _ signal: Signal,
            allowedCategories: [String],
            courseContext: CoachCourse.Context = CoachCourse.Context()
        ) -> [Thread] {
            let allowed = Set(allowedCategories)
            guard !allowed.isEmpty else { return [] }
            let combinedForGuard = signal.title + "\n" + signal.topic + "\n" + signal.summary
            guard !ScreenClassificationPolicy.showsNoTask(app: signal.app, title: signal.title),
                  !ScreenClassificationPolicy.isPersonalMediaApp(app: signal.app),
                  !(WorkspaceTaxonomy.enableFocusProjectAdminRule && ScreenClassificationPolicy.isFocusProjectWork(title: signal.title, text: signal.text + "\n" + combinedForGuard)),
                  !ScreenClassificationPolicy.isSocialFeed(title: signal.title),
                  !ScreenClassificationPolicy.isYouTubeHome(title: signal.title),
                  !ScreenClassificationPolicy.isShopping(title: signal.title, text: signal.text),
                  !ScreenClassificationPolicy.isMailThread(app: signal.app, title: signal.title),
                  !ScreenClassificationPolicy.isEmptyAssistantScreen(app: signal.app, title: signal.title, text: signal.text) else {
                return []
            }

            let isPlanning = Self.looksLikePlanning(title: signal.title, topic: signal.topic, summary: signal.summary, text: signal.text)
            let artifacts = Self.extractArtifacts(app: signal.app, title: signal.title, url: signal.url, text: signal.text + "\n" + signal.summary)
            let directCourses = Self.resolveCourses(
                explicit: signal.course,
                title: signal.title,
                topic: signal.topic,
                summary: signal.summary,
                text: signal.text,
                url: signal.url,
                context: courseContext
            )
            let assignments = Self.extractAssignments(in: [signal.title, signal.topic, signal.summary, String(signal.text.prefix(1600))].joined(separator: "\n"))
            var updated: [Thread] = []

            // 1. Planning / Triage / Audit signal → emit `.planned` threads for every mentioned course/assignment
            if isPlanning && (!directCourses.isEmpty || !assignments.isEmpty) {
                let prioritized = Self.prioritizedMentions(
                    in: [signal.title, signal.topic, signal.summary, String(signal.text.prefix(1600))].joined(separator: "\n"),
                    courses: directCourses,
                    assignments: assignments
                )
                let summaryBase = !signal.topic.isEmpty ? signal.topic : signal.title
                if !summaryBase.isEmpty {
                    state.recentPlanningSummary = String(summaryBase.prefix(140))
                    state.recentPlanningAt = max(state.recentPlanningAt ?? .distantPast, signal.at)
                }

                for (rankIdx, mention) in prioritized.enumerated() {
                    guard let cat = Self.resolveCategory(
                        explicit: nil,
                        course: mention.course,
                        allowed: allowed,
                        fallbackCourses: courseContext.courses
                    ) else { continue }
                    let id = Self.threadID(course: mention.course, assignment: mention.assignment, artifact: nil, fallbackTopic: mention.label)
                    // The planning chat's own title and summary describe the whole chat, not this course (12/7: MATH 244
                    // took "anduril, quant, internships" from a priorities chat and then claimed an offer-negotiation chat).
                    let rawTerms = Self.extractKeywords(
                        title: "",
                        topic: "",
                        summary: "",
                        concepts: signal.concepts,
                        text: mention.contextSnippet
                    )
                    let expanded = Self.expandDomainKeywords(from: rawTerms + [mention.label, mention.assignment ?? ""])
                    let threadArtifacts = artifacts.filter { art in
                        Self.artifactFits(art, course: mention.course, assignment: mention.assignment)
                    }
                    let nextStep = mention.assignment.map { "Work on \($0)" }
                    let thread = Thread(
                        id: id,
                        title: mention.label,
                        category: cat,
                        course: mention.course,
                        state: .planned,
                        priority: (rankIdx == 0 && mention.hasPriorityCue) ? 1 : 2,
                        keywords: expanded,
                        artifacts: threadArtifacts,
                        nextActions: nextStep.map { [$0] } ?? [],
                        sources: [.planning, signal.source],
                        createdAt: signal.at,
                        lastSeenAt: signal.at,
                        lastWorkedAt: nil,
                        evidenceCount: 1,
                        confirmedByUser: false,
                        pinned: false,
                        expiresAt: signal.at.addingTimeInterval(7 * 86400)
                    )
                    upsert(thread, at: signal.at)
                    updated.append(thread)
                }
                if !updated.isEmpty { return updated }
            }

            // 2. Active focus work signal (coding, reading, solving, technical video, recruiting, etc.)
            let rawCat = signal.category
            let isFocusCat = rawCat.map { allowed.contains($0) && !FocusCategories.isLife($0) && $0 != "Break" && $0 != "Class" } ?? false
            let effectiveCourse = directCourses.first
            let effectiveCat: String? = {
                if isFocusCat, let rawCat { return rawCat }
                // Coursework in an editor/GitHub/PSet even if local 3B model guessed Admin
                if let c = effectiveCourse, (!assignments.isEmpty || ScreenClassificationPolicy.isCodeEditor(app: signal.app) || !artifacts.isEmpty) {
                    return Self.resolveCategory(explicit: nil, course: c, allowed: allowed, fallbackCourses: courseContext.courses)
                }
                return nil
            }()
            guard let cat = effectiveCat, allowed.contains(cat) else { return [] }

            let primaryAssignment = assignments.first
            let primaryArtifact = artifacts.first
            // Unanchored raw 3B local guesses on empty/generic view titles ("Search", "Library")
            // must not mint durable 10-day workstreams in Focus Memory.
            if signal.source == .liveScreen, effectiveCourse == nil, primaryAssignment == nil, primaryArtifact == nil {
                let normTitle = signal.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let genericViewTitles: Set<String> = ["", "search", "library", "home", "recents", "favorites", "untitled", signal.app.lowercased()]
                if genericViewTitles.contains(normTitle) { return [] }
            }
            let topicClean = Self.cleanTopicTitle(signal.topic.isEmpty ? signal.title : signal.topic)
            let threadTitle = Self.buildThreadTitle(course: effectiveCourse, assignment: primaryAssignment, artifact: primaryArtifact, topic: topicClean, category: cat)
            guard !threadTitle.isEmpty else { return [] }

            let id = Self.threadID(course: effectiveCourse, assignment: primaryAssignment, artifact: primaryArtifact, fallbackTopic: threadTitle)
            let rawTerms = Self.extractKeywords(
                title: signal.title,
                topic: signal.topic,
                summary: signal.summary,
                concepts: signal.concepts,
                text: String(signal.text.prefix(1200))
            )
            let expanded = Self.expandDomainKeywords(from: rawTerms + [threadTitle, primaryAssignment ?? ""] + artifacts)
            let thread = Thread(
                id: id,
                title: threadTitle,
                category: cat,
                course: effectiveCourse,
                state: .active,
                priority: 1,
                keywords: expanded,
                artifacts: artifacts,
                nextActions: [],
                sources: [signal.source],
                createdAt: signal.at,
                lastSeenAt: signal.at,
                lastWorkedAt: signal.at,
                evidenceCount: 1,
                confirmedByUser: signal.source == .userCorrection,
                pinned: false,
                expiresAt: signal.at.addingTimeInterval(10 * 86400)
            )
            upsert(thread, at: signal.at)
            return [thread]
        }

        /// Seeds/boosts threads from enrolled courses with upcoming exams and shaky topics.
        public mutating func ingestCourseSchedule(
            courses: [CoachCourse.RosterEntry],
            upcomingExams: [(courseCode: String, kind: String, daysUntil: Int)],
            shakyByCourse: [String: [String]],
            allowedCategories: [String],
            at now: Date = Date()
        ) {
            let allowed = Set(allowedCategories)
            for exam in upcomingExams where exam.daysUntil >= 0 && exam.daysUntil <= 14 {
                guard let entry = courses.first(where: { DayStory.sameCourse($0.code, exam.courseCode) }),
                      !entry.archived, allowed.contains(entry.category) else { continue }
                let shaky = shakyByCourse[entry.code] ?? []
                let kw = Self.expandDomainKeywords(from: [entry.code, entry.name, exam.kind] + entry.aliases + shaky)
                let thread = Thread(
                    id: Self.threadID(course: entry.code, assignment: nil, artifact: nil, fallbackTopic: entry.code),
                    title: "\(entry.code) · \(entry.name) (\(exam.kind))",
                    category: entry.category,
                    course: entry.code,
                    state: .planned,
                    priority: exam.daysUntil <= 5 ? 1 : 2,
                    keywords: kw,
                    artifacts: [],
                    nextActions: ["Prepare for \(entry.code) \(exam.kind) (in \(exam.daysUntil)d)"],
                    sources: [.calendarExam, .courseRoster],
                    createdAt: now,
                    lastSeenAt: now,
                    lastWorkedAt: nil,
                    evidenceCount: 1,
                    confirmedByUser: false,
                    pinned: false,
                    expiresAt: now.addingTimeInterval(Double(exam.daysUntil + 2) * 86400)
                )
                upsert(thread, at: now)
            }
        }

        /// Seeds a top-priority planned thread from the user's morning commitment / next-block action.
        public mutating func ingestCommitment(action: String, category: String, allowedCategories: [String], at now: Date = Date()) {
            let clean = action.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, allowedCategories.contains(category), !FocusCategories.isLife(category) else { return }
            let ctx = CoachCourse.Context()
            let course = CoachCourse.codes(in: clean, context: ctx).first
            let assignment = Self.extractAssignments(in: clean).first
            let id = Self.threadID(course: course, assignment: assignment, artifact: nil, fallbackTopic: clean)
            let kw = Self.expandDomainKeywords(from: Self.tokenize(clean) + [clean])
            let thread = Thread(
                id: id,
                title: String(clean.prefix(72)),
                category: category,
                course: course,
                state: .planned,
                priority: 1,
                keywords: kw,
                artifacts: Self.extractArtifacts(app: "", title: clean, url: nil, text: clean),
                nextActions: [String(clean.prefix(90))],
                sources: [.commitment],
                createdAt: now,
                lastSeenAt: now,
                lastWorkedAt: nil,
                evidenceCount: 2,
                confirmedByUser: true,
                pinned: false,
                expiresAt: now.addingTimeInterval(36 * 3600)
            )
            upsert(thread, at: now)
        }

        /// Records an explicit user correction ("Wrong?" / block check ✓/✗) as a high-trust workstream anchor.
        public mutating func ingestUserCorrection(
            app: String,
            title: String,
            url: String? = nil,
            category: String,
            course: String? = nil,
            at now: Date = Date()
        ) {
            guard !FocusCategories.isLife(category), category != "Break", category != "Class" else { return }
            let artifacts = Self.extractArtifacts(app: app, title: title, url: url, text: "")
            let assignments = Self.extractAssignments(in: title)
            let resolvedCourse = course ?? CoachCourse.codes(in: title, context: CoachCourse.Context()).first
            let label = Self.buildThreadTitle(course: resolvedCourse, assignment: assignments.first, artifact: artifacts.first,
                                              topic: Self.cleanTopicTitle(title), category: category)
            guard !label.isEmpty else { return }
            let id = Self.threadID(course: resolvedCourse, assignment: assignments.first, artifact: artifacts.first, fallbackTopic: label)
            let kw = Self.expandDomainKeywords(from: Self.tokenize(title) + artifacts)
            let thread = Thread(
                id: id,
                title: label,
                category: category,
                course: resolvedCourse,
                state: .active,
                priority: 1,
                keywords: kw,
                artifacts: artifacts,
                nextActions: [],
                sources: [.userCorrection],
                createdAt: now,
                lastSeenAt: now,
                lastWorkedAt: now,
                evidenceCount: 3,
                confirmedByUser: true,
                pinned: false,
                expiresAt: now.addingTimeInterval(14 * 86400)
            )
            upsert(thread, at: now)
        }

        // MARK: - Live Contextual Matching

        /// Matches a live window against persisted active/planned threads.
        ///
        /// Two modes:
        /// - **Fill mode** (`proposedCategory == nil` or `proposedUncertain`): resolves helper tools,
        ///   ambiguous editors, docs, searches, or technical chats.
        /// - **Rescue mode** (`proposedSource == .model` and `proposedCategory` is `"Admin"` or `"Leisure"`):
        ///   rescues technical/educational YouTube videos (e.g. Linux processes video during a Systems
        ///   Shell PSet) and code-editor / repo setup windows (e.g. `README.md — 08_PSet_Shell [SSH: ...]`)
        ///   that the 3B model lazily labeled `Leisure` or `Admin`.
        ///
        /// Never overrides hard safety invariants (Focus-project Admin, social feeds, YouTube home,
        /// shopping, mail, newspapers, empty chats, system utilities) or user-confirmed labels.
        public func match(
            app: String,
            title: String,
            url: String? = nil,
            text: String,
            proposedCategory: String?,
            proposedUncertain: Bool,
            proposedSource: ScreenClassificationPolicy.Source = .model,
            allowedCategories: [String],
            at now: Date = Date()
        ) -> Match? {
            let allowed = Set(allowedCategories)
            guard !allowed.isEmpty else { return nil }

            // Hard safety invariants always win.
            guard !ScreenClassificationPolicy.showsNoTask(app: app, title: title),
                  !ScreenClassificationPolicy.isPersonalMediaApp(app: app),
                  !(WorkspaceTaxonomy.enableFocusProjectAdminRule && ScreenClassificationPolicy.isFocusProjectWork(title: title, text: text)),
                  !ScreenClassificationPolicy.isSocialFeed(title: title),
                  !ScreenClassificationPolicy.isYouTubeHome(title: title),
                  !ScreenClassificationPolicy.isShopping(title: title, text: text),
                  !ScreenClassificationPolicy.isMailThread(app: app, title: title),
                  !ScreenClassificationPolicy.isNewspaper(title: title),
                  !ScreenClassificationPolicy.isPlaceholderPage(app: app, title: title),
                  !ScreenClassificationPolicy.isSignInForm(app: app, title: title, text: text),
                  !ScreenClassificationPolicy.isEmptyAssistantScreen(app: app, title: title, text: text) else {
                return nil
            }

            let isBlankOrUncertain = proposedCategory == nil || proposedUncertain
            let isLazyModelLife = proposedSource == .model && (proposedCategory == "Admin" || proposedCategory == "Leisure")
            guard isBlankOrUncertain || isLazyModelLife else { return nil }

            let isVideo = ScreenClassificationPolicy.isVideo(title: title)
            let isEditor = ScreenClassificationPolicy.isCodeEditor(app: app)
            let isHelper = Self.helperApps.contains { app.lowercased().contains($0) }
            let isAssistant = ScreenClassificationPolicy.isAssistantApp(app)
            let isSearchOrDocs = ScreenClassificationPolicy.isSearchResults(title: title) || Self.isReferenceURLOrTitle(title: title, url: url)

            // Guard against rescuing non-study content:
            if isLazyModelLife {
                if proposedCategory == "Leisure" {
                    // Only rescue Leisure on technical/educational videos or docs/code/reference pages, never random entertainment.
                    guard isVideo || isSearchOrDocs || isEditor else { return nil }
                    if isVideo && Self.looksLikeEntertainmentVideo(title: title, text: text) { return nil }
                }
                if proposedCategory == "Admin" {
                    // Never turn GPA/policy/registration/housing/billing/Airbnb errands into study.
                    if Self.looksLikeGenuineAdmin(title: title, url: url, text: text) { return nil }
                    // Pure planning chats about grades/schedules stay Admin unless explicitly working on a PSet/code artifact.
                    if isAssistant && Self.looksLikePlanning(title: title, topic: "", summary: "", text: text)
                        && !Self.looksLikePSetExecution(title: title, text: text) {
                        return nil
                    }
                    guard isEditor || isHelper || isSearchOrDocs || isVideo || isAssistant else { return nil }
                }
            }

            let titleLower = (title + " " + (url ?? "")).lowercased()
            let bodyLower = String(text.prefix(1800)).lowercased()
            let titleTokens = Set(Self.tokenize(titleLower))
            let bodyTokens = Set(Self.tokenize(bodyLower))
            let pageArtifacts = Set(Self.extractArtifacts(app: app, title: title, url: url, text: String(text.prefix(1200))))

            let candidates = rankedActiveThreads(at: now, limit: 12)
            let careerPage = ScreenClassificationPolicy.showsCareerPage(title: title, text: text)
            var best: Match?

            for thread in candidates {
                guard allowed.contains(thread.category), !FocusCategories.isLife(thread.category) else { continue }
                // Recruiting threads still require recruiting evidence (lesson 11/29).
                if thread.category == "Recruiting",
                   !ScreenClassificationPolicy.supportsRecruiting(title: title, text: text) {
                    continue
                }
                if thread.category == "Quant",
                   !ScreenClassificationPolicy.supportsQuantPractice(title: title, text: text) {
                    continue
                }

                var score = 0.0
                var signals: [String] = []
                var hasArtifactHit = false
                var hasCourseHit = false
                var titleKeywordHits = 0
                var bodyKeywordHits = 0

                // 1. Artifact hits (SSH host, repo, workspace folder, assignment slug)
                for art in thread.artifacts {
                    let a = art.lowercased()
                    guard a.count >= 4 else { continue }
                    if pageArtifacts.contains(a) || titleLower.contains(a) {
                        score += 4.5
                        hasArtifactHit = true
                        signals.append(art)
                    } else if !isAssistant && bodyLower.contains(a) {
                        score += 2.2
                        hasArtifactHit = true
                        signals.append(art)
                    }
                }

                // 2. Course code match in title/URL (or body for non-assistant/non-video pages)
                if let course = thread.course, !course.isEmpty {
                    let cNorm = course.lowercased()
                    let cCompact = cNorm.replacingOccurrences(of: " ", with: "")
                    let cNum = cNorm.split(separator: " ").last.map(String.init) ?? ""
                    let inTitle = titleLower.contains(cNorm) || titleLower.contains(cCompact)
                        || (cNum.count == 4 && Self.containsWholeWord(cNum, in: titleLower))
                    let inBody = !isVideo && (bodyLower.contains(cNorm) || bodyLower.contains(cCompact))
                    if inTitle {
                        score += 4.0
                        hasCourseHit = true
                        signals.append(course)
                    } else if inBody && (isEditor || isSearchOrDocs || Self.looksLikePSetExecution(title: title, text: text)) {
                        score += 2.5
                        hasCourseHit = true
                        signals.append(course)
                    }
                }

                // 3. Domain keyword overlap (title weighted much higher than body to prevent noisy sidebar hits)
                let threadKeywords = Set(thread.keywords.map { $0.lowercased() })
                let matchedTitleKW = threadKeywords.filter { kw in
                    if kw.contains(" ") { return titleLower.contains(kw) }
                    return titleTokens.contains(kw)
                }.sorted()
                let matchedBodyKW = threadKeywords.filter { kw in
                    guard !matchedTitleKW.contains(kw) else { return false }
                    if kw.contains(" ") { return bodyLower.contains(kw) }
                    return bodyTokens.contains(kw)
                }.sorted()

                titleKeywordHits = matchedTitleKW.count
                bodyKeywordHits = matchedBodyKW.count
                score += Double(min(titleKeywordHits, 4)) * 2.2
                // Body hits only count strongly when backed by title/artifact/editor/video context.
                let bodyWeight: Double = (titleKeywordHits > 0 || hasArtifactHit || isEditor || isVideo) ? 0.9 : 0.45
                score += Double(min(bodyKeywordHits, 5)) * bodyWeight
                signals.append(contentsOf: matchedTitleKW.prefix(3))
                if signals.count < 3 { signals.append(contentsOf: matchedBodyKW.prefix(3 - signals.count)) }

                // 4. Recency & priority multiplier
                let rel = relevanceScore(of: thread, at: now)
                let adjustedScore = score * (0.85 + min(0.45, rel * 0.25))

                // Threshold checks by operating mode:
                let passes: Bool
                if isLazyModelLife && proposedCategory == "Leisure" {
                    if isVideo {
                        let technicalTitle = ScreenClassificationPolicy.isTechnicalVideo(title: title, text: text)
                        passes = hasArtifactHit || hasCourseHit
                            || (titleKeywordHits >= 2 && adjustedScore >= 4.2)
                            || (titleKeywordHits >= 1 && bodyKeywordHits >= 2 && technicalTitle && adjustedScore >= 4.0)
                    } else {
                        passes = hasArtifactHit || hasCourseHit || (titleKeywordHits >= 2 && adjustedScore >= 4.5)
                    }
                } else if isLazyModelLife && proposedCategory == "Admin" {
                    if isEditor {
                        passes = hasArtifactHit || hasCourseHit || (titleKeywordHits >= 1 && adjustedScore >= 3.5)
                    } else if isAssistant {
                        passes = Self.looksLikePSetExecution(title: title, text: text)
                            && (hasArtifactHit || hasCourseHit || (titleKeywordHits >= 1 && bodyKeywordHits >= 1))
                    } else {
                        passes = hasArtifactHit || hasCourseHit || (titleKeywordHits >= 2 && adjustedScore >= 4.5)
                    }
                } else {
                    // Blank / uncertain window: helper tool, editor, search/docs, chat, or video
                    if isHelper && (hasArtifactHit || hasCourseHit || titleKeywordHits >= 1 || bodyKeywordHits >= 2) {
                        passes = adjustedScore >= 2.6
                    } else {
                        passes = hasArtifactHit || hasCourseHit || adjustedScore >= 3.4
                    }
                }

                guard passes else { continue }
                if careerPage, thread.category != "Recruiting", !hasArtifactHit, !hasCourseHit { continue }

                // Final safety pass against policy invariants (skip `model-swe-editor-source-file` by passing `.learned`
                // while still keeping hard invariants and AI/Recruiting evidence intact).
                let policyCheck = ScreenClassificationPolicy.evaluate(
                    category: thread.category, app: app, title: title, text: text, source: .learned
                )
                guard !policyCheck.uncertain, policyCheck.category == thread.category else { continue }

                let dedupSignals = Self.mergeUnique([], signals, limit: 3)
                let signalNote = dedupSignals.isEmpty ? "" : " (\(dedupSignals.joined(separator: ", ")))"
                let reason = "Matches \(thread.state == .planned ? "planned" : "active") thread: \(thread.title)\(signalNote)"
                let candidate = Match(
                    threadID: thread.id,
                    threadTitle: thread.title,
                    category: thread.category,
                    course: thread.course,
                    reason: reason,
                    score: adjustedScore,
                    matchedSignals: dedupSignals,
                    rescuedLifeLabel: isLazyModelLife
                )
                if best == nil || candidate.score > best!.score {
                    best = candidate
                }
            }

            return best
        }

        // MARK: - Prompt & Agent Summaries

        /// Compact, token-efficient briefing injected into `ScreenLabeler`, `CoachEpisode`,
        /// `SessionContinuity`, `LiveBriefing`, and `Strategist`.
        public func promptSummary(at now: Date = Date(), limit: Int = 5, characterBudget: Int = 650) -> String {
            let active = rankedActiveThreads(at: now, limit: limit)
            guard !active.isEmpty else { return "" }
            var lines: [String] = []
            if let plan = state.recentPlanningSummary, !plan.isEmpty,
               let planAt = state.recentPlanningAt, now.timeIntervalSince(planAt) < 12 * 3600 {
                lines.append("Recent plan: \(plan)")
            }
            for (idx, t) in active.enumerated() {
                let tag = t.course.map { "\(t.category) | \($0)" } ?? t.category
                let badge = t.state == .planned ? "planned" : (t.pinned ? "pinned" : "active")
                let pri = t.priority == 1 ? "#1 " : ""
                var parts = ["\(idx + 1). [\(tag)] \(pri)\(t.title) (\(badge))"]
                if !t.artifacts.isEmpty {
                    parts.append("artifacts: \(t.artifacts.prefix(3).joined(separator: ", "))")
                }
                if !t.keywords.isEmpty {
                    parts.append("topics: \(t.keywords.prefix(6).joined(separator: ", "))")
                }
                let line = parts.joined(separator: " — ")
                let candidate = (lines + [line]).joined(separator: "\n")
                if candidate.count > characterBudget { break }
                lines.append(line)
            }
            return lines.joined(separator: "\n")
        }

        // MARK: - Deterministic Extraction Helpers

        private static let helperApps = ["terminal", "iterm", "warp", "ghostty", "alacritty", "kitty", "preview", "skim"]

        static func looksLikePlanning(title: String, topic: String, summary: String, text: String) -> Bool {
            let head = (title + "\n" + topic + "\n" + summary).lowercased()
            let headMarks = ["study plan", "catch-up", "catch up", "course update", "finals", "priority", "prioritiz",
                             "grade projection", "gpa", "deadlines", "roadmap", "sprint plan", "what to work on",
                             "task planning", "day-by-day", "term-end", "term focus", "academic options"]
            if headMarks.contains(where: head.contains) { return true }
            let body = String(text.prefix(1200)).lowercased()
            let bodyMarks = ["first priority", "order of priority", "priority 1", "do first", "study plan", "catch-up plan",
                             "late cliff", "due date", "upcoming deadlines", "grade target", "start with"]
            return bodyMarks.filter(body.contains).count >= 2
        }

        static func looksLikePSetExecution(title: String, text: String) -> Bool {
            let head = title.lowercased()
            let body = String(text.prefix(1400)).lowercased()
            let titleMarks = ["pset", "problem set", "homework", "hw ", "hw_", "lab ", "shell", "mini-shell", "part0", "part1", "part2", "xv6", "makefile"]
            if titleMarks.contains(where: head.contains) { return true }
            let bodyMarks = ["rubric", "part0", "part2", "starter code", "fork()", "exec(", "wait(", "ulimit", "makefile",
                             "compile", "implementation", "process api", "system call", "submit", "test locally"]
            return bodyMarks.filter(body.contains).count >= 2
        }

        static func looksLikeGenuineAdmin(title: String, url: String?, text: String) -> Bool {
            let head = (title + " " + (url ?? "")).lowercased()
            let adminDomains = ["airbnb.", "zillow.", "apartments.", "streeteasy.", "vrbo.", "expedia.", "kayak.",
                                "delta.com", "united.com", "jetblue.", "google.com/maps", "maps.google.",
                                "campusgroups", "yaleconnect", "venmo.", "chase.com", "bankofamerica", "irs.gov"]
            if adminDomains.contains(where: head.contains) { return true }
            let adminTitles = ["airbnb", "zillow", "google maps", "request to book", "sublets", "receipt",
                               "your order", "invoice", "billing", "subscription", "unsubscribe", "cr/d/f",
                               "senior prizes", "gpa", "transcript", "event registration", "debate with"]
            if adminTitles.contains(where: head.contains) { return true }
            let body = String(text.prefix(1200)).lowercased()
            let adminBody = ["cr/d/f", "credit/d/fail", "cumulative gpa", "grade conversion", "request to book",
                             "monthly stay", "airbnb", "security deposit", "senior prizes", "retaking courses"]
            return adminBody.filter(body.contains).count >= 2
        }

        static func looksLikeEntertainmentVideo(title: String, text: String) -> Bool {
            let head = title.lowercased()
            let entertainment = ["caught with", "bodycam", "police chase", "prank", "reaction", "vlog", "trailer",
                                 "highlights", "episode ", "podcast", "comedy", "snl", "saturday night live",
                                 "stand up", "stand-up", "unboxing", "tier list", "mukbang", "asmr", "official music video",
                                 "official video", "full game", "nfl", "nba", "ufc", "f1 ", "cooking", "recipe",
                                 "challenge", "crying", "drama", "gossip", "roast", "funny"]
            return entertainment.contains(where: head.contains)
        }

        private static func isReferenceURLOrTitle(title: String, url: String?) -> Bool {
            let s = (title + " " + (url ?? "")).lowercased()
            let markers = ["github.com", "stackoverflow.com", "stackexchange", "wikipedia.org", "docs.", "developer.",
                           "man7.org", "cppreference", "arxiv.org", "gradescope", "edstem", "piazza", "canvas", "mdn", "documentation"]
            return markers.contains(where: s.contains)
        }

        static func extractArtifacts(app: String, title: String, url: String?, text: String) -> [String] {
            var out: [String] = []
            func add(_ raw: String) {
                let clean = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)).lowercased()
                guard clean.count >= 4, clean.count <= 64,
                      !genericArtifacts.contains(clean),
                      !out.contains(clean) else { return }
                out.append(clean)
            }

            // 1. VS Code / editor SSH hosts: `[SSH: node.zoo.cs.yale.edu]`
            if let regex = try? NSRegularExpression(pattern: #"\[SSH:\s*([^\]]+)\]"#, options: .caseInsensitive) {
                for m in regex.matches(in: title, range: NSRange(title.startIndex..., in: title)) {
                    if let r = Range(m.range(at: 1), in: title) { add(String(title[r])) }
                }
            }

            // 2. Editor workspace folder (`file — workspace [SSH: ...]`)
            if ScreenClassificationPolicy.isCodeEditor(app: app) {
                let parts = title.components(separatedBy: " — ")
                let wsRaw = parts.count >= 2 ? parts[1] : (parts.first ?? "")
                let ws = wsRaw.components(separatedBy: " [").first ?? wsRaw
                if !ws.isEmpty && !ws.lowercased().contains("visual studio code") {
                    add(ws)
                }
            }

            // 3. GitHub org/repo or path folder segments
            if let url, let comps = URLComponents(string: url), let host = comps.host?.lowercased(), host.contains("github.com") {
                let segs = comps.path.split(separator: "/").map(String.init)
                if segs.count >= 2 {
                    add(segs[1]) // repo name e.g. monorepo-magnus-em
                    add("\(segs[0])/\(segs[1])")
                }
                for seg in segs.dropFirst(2) where seg.contains("_") || seg.lowercased().contains("pset") || seg.lowercased().contains("hw") || seg.lowercased().contains("lab") {
                    add(seg)
                }
            }

            // 4. Explicit assignment/repo slugs with underscores or hyphens in title/text (e.g. `08_PSet_Shell`, `monorepo-magnus-em`)
            let scan = title + "\n" + String(text.prefix(900))
            if let slugRx = try? NSRegularExpression(pattern: #"\b(?:\d{1,2}_[A-Za-z0-9_]{3,}|[A-Za-z]+(?:[-_][A-Za-z0-9]+){2,})\b"#) {
                for m in slugRx.matches(in: scan, range: NSRange(scan.startIndex..., in: scan)).prefix(6) {
                    if let r = Range(m.range, in: scan) {
                        let s = String(scan[r])
                        if !s.lowercased().hasPrefix("http") && !s.allSatisfy({ $0.isNumber || $0 == "-" || $0 == "_" }) {
                            add(s)
                        }
                    }
                }
            }
            return Array(out.prefix(10))
        }

        private static let genericArtifacts: Set<String> = [
            "visual studio code", "google chrome", "finder", "desktop", "documents", "downloads",
            "main", "master", "tree", "blob", "readme", "readme.md", "untitled", "new tab",
            "focus", "code", "users", "home", "index", "github", "localhost", "pset", "homework",
        ]

        static func extractAssignments(in text: String) -> [String] {
            var found: [String] = []
            // Match `08_PSet_Shell` or `PSet 8`, `Problem Set 8`, `HW 5`, `Lab 3`, `Quiz 4`
            let patterns = [
                #"\b\d{1,2}_(?:pset|hw|lab)[A-Za-z0-9_]*\b"#,
                #"\b(?:pset|problem set|hw|homework|lab|quiz|midterm|exam)\s*#?\s*\d{1,2}(?:\s*\([A-Za-z0-9\s-]{2,20}\))?"#,
            ]
            for pat in patterns {
                guard let rx = try? NSRegularExpression(pattern: pat, options: .caseInsensitive) else { continue }
                for m in rx.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    guard let r = Range(m.range, in: text) else { continue }
                    let raw = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let canonical = canonicalAssignment(raw)
                    if !canonical.isEmpty && !found.contains(where: { $0.caseInsensitiveCompare(canonical) == .orderedSame }) {
                        found.append(canonical)
                    }
                }
            }
            return Array(found.prefix(4))
        }

        private static func canonicalAssignment(_ raw: String) -> String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            // Turn `08_PSet_Shell` into `PSet 8 (Shell)`
            if let rx = try? NSRegularExpression(pattern: #"^0?(\d{1,2})_pset(?:_([A-Za-z0-9]+))?$"#, options: .caseInsensitive),
               let m = rx.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let numR = Range(m.range(at: 1), in: trimmed) {
                let num = String(trimmed[numR])
                if m.range(at: 2).location != NSNotFound, let nameR = Range(m.range(at: 2), in: trimmed) {
                    return "PSet \(num) (\(trimmed[nameR]))"
                }
                return "PSet \(num)"
            }
            // Normalize `pset 8` / `PSET 08` -> `PSet 8`
            if let rx = try? NSRegularExpression(pattern: #"^(?:pset|problem set)\s*#?\s*0?(\d{1,2})\b"#, options: .caseInsensitive),
               let m = rx.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
               let numR = Range(m.range(at: 1), in: trimmed) {
                return "PSet \(trimmed[numR])"
            }
            return trimmed
        }

        private struct Mention {
            var course: String?
            var assignment: String?
            var label: String
            var hasPriorityCue: Bool
            var contextSnippet: String
        }

        private static func prioritizedMentions(in text: String, courses: [String], assignments: [String]) -> [Mention] {
            let lower = text.lowercased()
            let priorityCues = ["first", "priority", "#1", "start with", "cliff", "due", "urgent", "next", "today", "do now"]
            var out: [Mention] = []

            if !courses.isEmpty {
                for (i, course) in courses.prefix(3).enumerated() {
                    let cLower = course.lowercased()
                    let cNum = cLower.split(separator: " ").last.map(String.init) ?? cLower
                    let pos = lower.range(of: cLower)?.lowerBound ?? lower.range(of: cNum)?.lowerBound
                    let windowSnippet: String = {
                        guard let pos else { return String(text.prefix(400)) }
                        let start = lower.index(pos, offsetBy: -80, limitedBy: lower.startIndex) ?? lower.startIndex
                        let end = lower.index(pos, offsetBy: 220, limitedBy: lower.endIndex) ?? lower.endIndex
                        return String(lower[start..<end])
                    }()
                    let localAssignment = extractAssignments(in: windowSnippet).first ?? (i == 0 ? assignments.first : nil)
                    let hasCue = priorityCues.contains { windowSnippet.contains($0) }
                    let label: String = {
                        if let a = localAssignment { return "\(course) · \(a)" }
                        if let name = CoachCourse.name(of: course) { return "\(course) · \(name)" }
                        return course
                    }()
                    let lineSnippet: String = {
                        guard let pos else { return windowSnippet }
                        let lineStart = lower[..<pos].lastIndex(of: "\n").map { lower.index(after: $0) } ?? lower.startIndex
                        let start = max(lineStart, lower.index(pos, offsetBy: -80, limitedBy: lower.startIndex) ?? lower.startIndex)
                        let end = lower.index(pos, offsetBy: 220, limitedBy: lower.endIndex) ?? lower.endIndex
                        return String(lower[start..<end])
                    }()
                    out.append(Mention(course: course, assignment: localAssignment, label: label,
                                       hasPriorityCue: hasCue, contextSnippet: lineSnippet))
                }
            } else if let a = assignments.first {
                let hasCue = priorityCues.contains { lower.contains($0) }
                out.append(Mention(course: nil, assignment: a, label: a, hasPriorityCue: hasCue,
                                   contextSnippet: String(text.prefix(400))))
            }

            return out.sorted { lhs, rhs in
                if lhs.hasPriorityCue != rhs.hasPriorityCue { return lhs.hasPriorityCue }
                if (lhs.assignment != nil) != (rhs.assignment != nil) { return lhs.assignment != nil }
                return false
            }
        }

        private static func resolveCourses(
            explicit: String?,
            title: String,
            topic: String,
            summary: String,
            text: String,
            url: String?,
            context: CoachCourse.Context
        ) -> [String] {
            var result: [String] = []
            func append(_ code: String) {
                let canonical = CoachCourse.codes(in: code, context: context).first ?? code
                if !result.contains(where: { DayStory.sameCourse($0, canonical) }) {
                    result.append(canonical)
                }
            }
            if let explicit, !explicit.isEmpty { append(explicit) }
            let hay = [title, topic, summary, url ?? "", String(text.prefix(1200))].joined(separator: "\n")
            for c in CoachCourse.codes(in: hay, context: context) {
                append(c)
            }
            // Match roster aliases (e.g. "Computer Systems", "3231", "Discrete Math", "DeltaNet" / "7770")
            let hayLower = hay.lowercased()
            for entry in CoachCourse.activeRoster {
                let checks = [entry.name.lowercased()] + entry.aliases.map { $0.lowercased() }
                if checks.contains(where: { alias in
                    alias.count >= 4 && containsWholeWord(alias, in: hayLower)
                }) {
                    append(entry.code)
                }
            }
            return result
        }

        private static func resolveCategory(
            explicit: String?,
            course: String?,
            allowed: Set<String>,
            fallbackCourses: [CoachCourse.Course]
        ) -> String? {
            if let explicit, allowed.contains(explicit), !FocusCategories.isLife(explicit) { return explicit }
            if let course {
                if let match = fallbackCourses.first(where: { DayStory.sameCourse($0.code, course) }),
                   let cat = match.category, allowed.contains(cat) {
                    return cat
                }
                if let inferred = StudyRecall.courseCategory(course), allowed.contains(inferred) {
                    return inferred
                }
            }
            for fallback in ["SWE", "HW", "Coding", "Study", "Deep Work"] where allowed.contains(fallback) {
                return fallback
            }
            return nil
        }

        private static func threadID(course: String?, assignment: String?, artifact: String?, fallbackTopic: String) -> String {
            func slug(_ s: String) -> String {
                s.lowercased()
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { !$0.isEmpty }
                    .prefix(5)
                    .joined(separator: "-")
            }
            if let course, !course.isEmpty {
                let cSlug = slug(course)
                if let assignment, !assignment.isEmpty {
                    // Canonicalize `PSet 8 (Shell)` and `PSet 8` to the same ID `course:cpsc-3231:pset-8`!
                    let baseAssign = assignment.components(separatedBy: " (").first ?? assignment
                    return "course:\(cSlug):\(slug(baseAssign))"
                }
                return "course:\(cSlug)"
            }
            if let artifact, !artifact.isEmpty {
                return "artifact:\(slug(artifact))"
            }
            return "topic:\(slug(fallbackTopic))"
        }

        private static func buildThreadTitle(course: String?, assignment: String?, artifact: String?, topic: String, category: String) -> String {
            if let course, !course.isEmpty {
                if let assignment, !assignment.isEmpty {
                    return "\(course) · \(assignment)"
                }
                if let name = CoachCourse.name(of: course) {
                    return "\(course) · \(name)"
                }
                return course
            }
            if let assignment, !assignment.isEmpty { return assignment }
            if let artifact, !artifact.isEmpty, topic.count > 50 || topic.isEmpty { return artifact }
            return String(topic.prefix(64))
        }

        private static func cleanTopicTitle(_ raw: String) -> String {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            for suffix in [" - Google Chrome", " - YouTube", " — Visual Studio Code", " | GitHub"] {
                if s.hasSuffix(suffix) { s = String(s.dropLast(suffix.count)) }
            }
            return s.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private static func artifactFits(_ artifact: String, course: String?, assignment: String?) -> Bool {
            let a = artifact.lowercased()
            if let assignment {
                let nums = assignment.components(separatedBy: CharacterSet.decimalDigits.inverted).filter { !$0.isEmpty }
                if let n = nums.first, a.contains("pset") || a.contains("hw") || a.contains("lab") {
                    return a.contains(n) || a.contains("0\(n)")
                }
            }
            if let course, let num = course.split(separator: " ").last {
                if a.contains(num.lowercased()) { return true }
            }
            return a.contains("zoo") || a.contains("monorepo") || a.contains("pset") || a.contains("shell")
        }

        private static func extractKeywords(title: String, topic: String, summary: String, concepts: [String], text: String) -> [String] {
            var out: [String] = []
            for c in concepts {
                let clean = c.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if clean.count >= 3 && clean.count <= 40 && !stopWords.contains(clean) && !out.contains(clean) {
                    out.append(clean)
                }
                for tok in tokenize(clean) where !out.contains(tok) { out.append(tok) }
            }
            for tok in tokenize(title + " " + topic + " " + summary) where !out.contains(tok) {
                out.append(tok)
            }
            for tok in tokenize(text).prefix(20) where !out.contains(tok) {
                out.append(tok)
            }
            return Array(out.prefix(28))
        }

        /// General semantic concept-family expansion: only triggered when the user's own screen/planning
        /// text explicitly contains core seed concepts from a CS/Math/ML/Finance domain family.
        /// Keeps the graph completely universal while bridging e.g. `08_PSet_Shell` / `fork` / `exec` →
        /// `"The Weird Way Linux Creates Processes"`.
        static func expandDomainKeywords(from raw: [String]) -> [String] {
            let joined = raw.joined(separator: " ").lowercased()
            var out: [String] = []

            let families: [(triggers: [String], expansions: [String])] = [
                (
                    ["08_pset_shell", "mini-shell", "minishell", "fork", "exec", "waitpid", "process api", "fork bomb", "xv6", "syscall"],
                    ["process", "processes", "linux", "unix", "fork", "exec", "wait", "pid", "shell", "syscall", "signal", "signals", "pipe", "pipes", "pstree", "parent", "child", "kernel", "memory"]
                ),
                (
                    ["virtual memory", "page table", "tlb", "malloc", "allocator", "cache line", "assembly", "x86", "gdb", "valgrind"],
                    ["memory", "virtual", "paging", "cache", "heap", "stack", "pointer", "pointers", "assembly", "registers", "linux", "kernel", "malloc"]
                ),
                (
                    ["deltanet", "linear attention", "transformer", "backpropagation", "catastrophic forgetting", "pytorch", "neural network", "kv cache"],
                    ["transformer", "attention", "neural", "gradient", "backprop", "pytorch", "tensor", "weights", "loss", "training", "forgetting", "sequence"]
                ),
                (
                    ["probabilistic programming", "mcmc", "bayesian", "gibbs", "metropolis", "variational inference", "markov chain"],
                    ["probability", "bayesian", "posterior", "prior", "sampling", "mcmc", "distribution", "inference", "markov", "likelihood"]
                ),
                (
                    ["discrete math", "combinatorics", "graph theory", "bijection", "induction", "pigeonhole", "recurrence", "partial order", "poset"],
                    ["proof", "theorem", "induction", "combinatorics", "counting", "graph", "vertices", "edges", "bijection", "relation", "modular", "recurrence"]
                ),
                (
                    ["concurrency", "mutex", "semaphore", "deadlock", "lock-free", "futex", "pthreads", "thread pool"],
                    ["thread", "threads", "mutex", "lock", "deadlock", "race", "atomic", "concurrency", "scheduler", "synchronization"]
                ),
            ]

            for fam in families {
                if fam.triggers.contains(where: joined.contains) {
                    for e in fam.expansions where !out.contains(e) {
                        out.append(e)
                    }
                }
            }

            for item in raw {
                let clean = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if clean.count >= 3 && clean.count <= 32 && !clean.contains("·") && !stopWords.contains(clean) && !out.contains(clean) {
                    out.append(clean)
                }
                for tok in tokenize(clean) where !out.contains(tok) { out.append(tok) }
            }
            return Array(out.prefix(40))
        }

        private static func mergeUnique(_ a: [String], _ b: [String], limit: Int) -> [String] {
            var out: [String] = []
            var seen: Set<String> = []
            for item in a + b {
                let k = item.lowercased()
                guard !k.isEmpty, seen.insert(k).inserted else { continue }
                out.append(item)
                if out.count >= limit { break }
            }
            return out
        }

        private static func containsWholeWord(_ word: String, in text: String) -> Bool {
            let pat = #"\b"# + NSRegularExpression.escapedPattern(for: word) + #"\b"#
            return text.range(of: pat, options: .regularExpression) != nil
        }

        static func tokenize(_ s: String) -> [String] {
            s.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 && !stopWords.contains($0) && !$0.allSatisfy(\.isNumber) }
        }

        private static let stopWords: Set<String> = [
            "the", "and", "for", "with", "that", "this", "from", "your", "have", "what", "when", "where",
            "about", "into", "chrome", "google", "safari", "window", "untitled", "page", "file", "edit",
            "view", "help", "search", "open", "close", "save", "copy", "paste", "return", "true", "false",
            "none", "null", "void", "const", "class", "function", "import", "using", "public", "private",
            "should", "would", "could", "after", "before", "also", "already", "more", "other", "some", "there",
            "their", "they", "them", "then", "than", "been", "were", "will", "just", "like", "only", "over", "very",
            "much", "many", "most", "here", "which", "while", "these", "those", "each", "every", "need", "want",
            "make", "made", "work", "next", "days", "hours", "time", "medium", "fast", "account", "people", "free",
            "information", "always", "bookmark", "comment", "comments", "live", "allow", "access", "https", "http",
            "chatgpt", "claude", "gemini", "settings", "profile", "share", "anything", "today", "really", "know",
            "think", "still", "even", "back", "first", "last", "good", "well", "best", "does", "doing", "youtube",
            "video", "watching", "weird", "way", "how", "why", "creates", "overview", "review", "outline", "plan",
            "study", "catch", "code", "visual", "studio", "readme", "github", "com", "edu", "www", "org",
            "editing", "showing", "viewing", "student", "info", "name", "fields", "filled", "placeholders", "template",
            "inbox", "gmail", "mail", "email", "emails", "user", "own", "document", "titled", "list",
            "are", "its", "was", "has", "can", "not", "all", "one", "two", "including", "with", "from", "task", "style",
        ]
    }
}
