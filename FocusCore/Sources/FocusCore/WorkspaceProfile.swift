import Foundation

/// Optional workflow modules that sit cleanly on top of Focus's universal core
/// (Today, Week, Circle, Insights, Settings). Disabled modules stay hidden in
/// the standalone sidebar and popover, and their background pollers stay idle.
public enum FocusModule: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    case courses
    case interviewPrep
    case recruiting
    case reader
    case notes
    case strategist
    case aiUsage
    case siteBlocker

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .courses: "Courses & Exams"
        case .interviewPrep: "Interview Prep"
        case .recruiting: "Recruiting"
        case .reader: "Reading List"
        case .notes: "Notes"
        case .strategist: "Executive Strategist"
        case .aiUsage: "AI Usage"
        case .siteBlocker: "Site Blocker"
        }
    }

    public var subtitle: String {
        switch self {
        case .courses: "Semester course pages, calendar classes, and exam radar"
        case .interviewPrep: "SWE, Quant, and ML spaced-repetition bank, LeetCode sync, and timed mocks"
        case .recruiting: "Job application pipeline, passive confirmation tracking, and interview invites"
        case .reader: "Save articles, arXiv papers, and PDFs for distraction-free reading"
        case .notes: "Quick distraction dump and scratchpad checklist"
        case .strategist: "Multi-horizon north star, wake-up contingency ladder, and life context"
        case .aiUsage: "Measure time and word volume spent working with AI tools"
        case .siteBlocker: "OS-level firewall and /etc/hosts site blocking (requires admin helper)"
        }
    }

    public var symbol: String {
        switch self {
        case .courses: "books.vertical"
        case .interviewPrep: "chevron.left.forwardslash.chevron.right"
        case .recruiting: "briefcase"
        case .reader: "book"
        case .notes: "square.and.pencil"
        case .strategist: "compass.drawing"
        case .aiUsage: "sparkles"
        case .siteBlocker: "hand.raised"
        }
    }
}

/// Starter templates presented during onboarding and switchable in Settings → Workspace.
public enum WorkflowPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case general
    case student
    case softwareEngineer
    case financeConsulting
    case researcher
    case techInterviewPrep
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .general: "General Deep Work"
        case .student: "Student"
        case .softwareEngineer: "Software Engineer"
        case .financeConsulting: "Finance & Consulting"
        case .researcher: "Research & Writing"
        case .techInterviewPrep: "CS + Quant / SWE Prep"
        case .custom: "Custom"
        }
    }

    public var subtitle: String {
        switch self {
        case .general: "Clean focus timer, automatic tracking, calendar story, and Circle"
        case .student: "Study, homework, essays, plus course pages and exam radar"
        case .softwareEngineer: "Coding, architecture, reviews, deep learning, and AI usage"
        case .financeConsulting: "Models, decks, research, writing, and scheduled calls"
        case .researcher: "Writing, experiments, literature, and PDF/arXiv reading list"
        case .techInterviewPrep: "Full SWE/Quant/ML interview prep hub, recruiting pipeline, and courses"
        case .custom: "Tailor your own categories and enabled modules"
        }
    }

    public var symbol: String {
        switch self {
        case .general: "scope"
        case .student: "graduationcap"
        case .softwareEngineer: "terminal"
        case .financeConsulting: "chart.bar.doc.horizontal"
        case .researcher: "doc.text.magnifyingglass"
        case .techInterviewPrep: "chevron.left.forwardslash.chevron.right"
        case .custom: "slider.horizontal.3"
        }
    }

    public static var onboardingChoices: [WorkflowPreset] {
        [.general, .student, .softwareEngineer, .financeConsulting, .researcher, .techInterviewPrep]
    }
}

/// Immutable engine semantics decoupled from user-facing category names.
public enum CategoryRole: Codable, Equatable, Hashable, Sendable {
    /// Counts toward daily focus goal, unbroken streak, and vivid Pod presence.
    /// `bucket` maps to the 3 OKLab vivid focus hue families (0 = blue, 1 = orange, 2 = purple).
    case deepWork(bucket: Int)
    /// Scheduled context like Class or Meetings: tracked without distraction nudges.
    case scheduled
    /// Non-goal healthy habits (Reading, Exercise, Journaling).
    case wellbeing
    case sleep
    case life
    case freeTime

    public var isFocus: Bool {
        if case .deepWork = self { return true }
        return false
    }

    public var categoryGroup: CategoryGroup {
        switch self {
        case .deepWork(let bucket):
            switch bucket {
            case 0: return .school
            case 1: return .career
            default: return .learning
            }
        case .scheduled: return .school
        case .wellbeing: return .wellbeing
        case .sleep: return .sleep
        case .life: return .life
        case .freeTime: return .freeTime
        }
    }
}

public struct CategoryDefinition: Codable, Equatable, Identifiable, Sendable {
    public var id: String { name.lowercased() }
    public var name: String
    public var role: CategoryRole
    public var icon: String?
    public var classifierHint: String
    /// Lowercased app names or URL substrings used by Tier-0 (macOS 14/15 / zero-LLM) classification.
    public var appPriors: [String]

    public init(name: String, role: CategoryRole, icon: String? = nil,
                classifierHint: String = "", appPriors: [String] = []) {
        self.name = name
        self.role = role
        self.icon = icon
        self.classifierHint = classifierHint
        self.appPriors = appPriors
    }
}

public struct WorkspaceProfile: Codable, Equatable, Sendable {
    public var preset: WorkflowPreset
    public var enabledModules: Set<FocusModule>
    /// Display names for the 3 vivid focus buckets (index 0 = blue, 1 = orange, 2 = purple).
    public var bucketNames: [String]
    public var categories: [CategoryDefinition]
    /// Plain-English 1-line context injected into AI summaries & insights instead of hardcoded personas.
    public var personaSummary: String
    /// Default daily focus goal (hours) suggested by this preset.
    public var defaultDailyGoalHours: Int
    /// Target unbroken distraction-free stretch in minutes (powers the Deep ring in Circle).
    public var deepStretchTargetMinutes: Int
    /// Standalone Mac app behavior: open the main Focus window when launched normally.
    public var openWindowOnLaunch: Bool
    /// Personal rule classifying work on the Focus repo itself as Admin (Magnus's dev setup only).
    public var enableFocusProjectAdminRule: Bool
    /// True only when auto-migrated from an existing pre-generalization personal install.
    public var isLegacyPersonalInstall: Bool
    public var updatedAt: Date

    public init(
        preset: WorkflowPreset,
        enabledModules: Set<FocusModule>,
        bucketNames: [String],
        categories: [CategoryDefinition],
        personaSummary: String,
        defaultDailyGoalHours: Int = 4,
        deepStretchTargetMinutes: Int = 45,
        openWindowOnLaunch: Bool = true,
        enableFocusProjectAdminRule: Bool = false,
        isLegacyPersonalInstall: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.preset = preset
        self.enabledModules = enabledModules
        self.bucketNames = bucketNames.count >= 3 ? Array(bucketNames.prefix(3)) : ["Focus", "Career", "Projects"]
        self.categories = categories
        self.personaSummary = personaSummary
        self.defaultDailyGoalHours = max(1, min(14, defaultDailyGoalHours))
        self.deepStretchTargetMinutes = max(15, min(180, deepStretchTargetMinutes))
        self.openWindowOnLaunch = openWindowOnLaunch
        self.enableFocusProjectAdminRule = enableFocusProjectAdminRule
        self.isLegacyPersonalInstall = isLegacyPersonalInstall
        self.updatedAt = updatedAt
    }

    public var tagNames: [String] { categories.map(\.name) }
    public var focusTagNames: [String] { categories.filter { $0.role.isFocus }.map(\.name) }
    public var lifeTagNames: [String] { categories.filter { !$0.role.isFocus }.map(\.name) }

    public func isEnabled(_ module: FocusModule) -> Bool {
        enabledModules.contains(module)
    }

    public func groupName(for group: CategoryGroup) -> String {
        switch group {
        case .school: return bucketNames.indices.contains(0) ? bucketNames[0] : group.rawValue
        case .career: return bucketNames.indices.contains(1) ? bucketNames[1] : group.rawValue
        case .learning: return bucketNames.indices.contains(2) ? bucketNames[2] : group.rawValue
        default: return group.rawValue
        }
    }

    public func definition(for name: String) -> CategoryDefinition? {
        let low = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return categories.first { $0.name.lowercased() == low }
    }

    public func classifierHintsByCategory() -> [String: String] {
        var out: [String: String] = [:]
        for c in categories where !c.classifierHint.isEmpty {
            out[c.name] = c.classifierHint
        }
        return out
    }

    // MARK: - Presets

    private static var standardLifeCategories: [CategoryDefinition] {
        [
            CategoryDefinition(
                name: "Reading", role: .wellbeing, icon: "book.fill",
                classifierHint: "educational long-form reading: articles, essays, books, papers, or documentation read to learn",
                appPriors: ["books", "kindle", "readwise", "substack.com", "arxiv.org"]
            ),
            CategoryDefinition(
                name: "Journaling", role: .wellbeing, icon: "book.closed.fill",
                classifierHint: "writing a personal journal or reflecting on goals and the day",
                appPriors: ["journal", "day one"]
            ),
            CategoryDefinition(
                name: "Exercise", role: .wellbeing, icon: "figure.run",
                classifierHint: "working out, running, gym, or physical training"
            ),
            CategoryDefinition(
                name: "Sleep", role: .sleep, icon: "bed.double.fill",
                classifierHint: "sleep or overnight rest"
            ),
            CategoryDefinition(
                name: "Meals", role: .life, icon: "fork.knife",
                classifierHint: "eating, cooking, or meal breaks"
            ),
            CategoryDefinition(
                name: "Chores", role: .life, icon: "basket.fill",
                classifierHint: "errands, cleaning, or household chores"
            ),
            CategoryDefinition(
                name: "Commute", role: .life, icon: "tram.fill",
                classifierHint: "traveling or commuting"
            ),
            CategoryDefinition(
                name: "Admin", role: .life, icon: "tray.full.fill",
                classifierHint: "email, calendars, forms, system settings, and general logistics",
                appPriors: ["mail", "calendar", "system settings", "settings", "gmail", "outlook"]
            ),
            CategoryDefinition(
                name: "Leisure", role: .freeTime, icon: "gamecontroller.fill",
                classifierHint: "entertainment, streaming, games, social media feeds, and casual browsing",
                appPriors: ["youtube.com", "netflix", "twitch", "reddit.com", "instagram", "tiktok", "x.com", "twitter.com", "spotify"]
            ),
            CategoryDefinition(
                name: "Social", role: .freeTime, icon: "person.2.fill",
                classifierHint: "messaging, hanging out, and social chats",
                appPriors: ["messages", "whatsapp", "imessage", "facetime"]
            ),
        ]
    }

    public static func forPreset(_ preset: WorkflowPreset, now: Date = Date()) -> WorkspaceProfile {
        switch preset {
        case .general, .custom:
            let focus: [CategoryDefinition] = [
                CategoryDefinition(
                    name: "Deep Work", role: .deepWork(bucket: 0), icon: "scope",
                    classifierHint: "focused primary work: writing, building, analyzing, or problem solving",
                    appPriors: ["notion", "obsidian", "pages", "word", "docs.google.com", "figma", "linear"]
                ),
                CategoryDefinition(
                    name: "Projects", role: .deepWork(bucket: 1), icon: "hammer.fill",
                    classifierHint: "hands-on project execution, coding, design, or shipping deliverables",
                    appPriors: ["xcode", "visual studio code", "cursor", "terminal", "github.com"]
                ),
                CategoryDefinition(
                    name: "Learning", role: .deepWork(bucket: 2), icon: "sparkles",
                    classifierHint: "studying new material, tutorials, textbooks, or deliberate skill building",
                    appPriors: ["coursera", "khanacademy", "anki", "mit.edu", "arxiv.org"]
                ),
                CategoryDefinition(
                    name: "Meetings", role: .scheduled, icon: "person.2.wave.2.fill",
                    classifierHint: "live meetings, calls, or scheduled sessions",
                    appPriors: ["zoom", "meet.google.com", "microsoft teams"]
                ),
            ]
            return WorkspaceProfile(
                preset: preset,
                enabledModules: [.notes, .reader],
                bucketNames: ["Deep Work", "Projects", "Learning"],
                categories: focus + standardLifeCategories,
                personaSummary: "A focused knowledge worker building consistent, distraction-free deep work habits.",
                defaultDailyGoalHours: 4,
                deepStretchTargetMinutes: 45,
                openWindowOnLaunch: true,
                enableFocusProjectAdminRule: false,
                isLegacyPersonalInstall: false,
                updatedAt: now
            )

        case .student:
            let focus: [CategoryDefinition] = [
                CategoryDefinition(
                    name: "Study", role: .deepWork(bucket: 0), icon: "book.pages.fill",
                    classifierHint: "studying lecture notes, reviewing concepts, and preparing for exams",
                    appPriors: ["anki", "quizlet", "goodnotes", "notability", "preview", "canvas"]
                ),
                CategoryDefinition(
                    name: "HW", role: .deepWork(bucket: 0), icon: "pencil.and.list.clipboard",
                    classifierHint: "assignments, problem sets, essays, and graded coursework",
                    appPriors: ["gradescope", "overleaf", "docs.google.com", "word", "edstem"]
                ),
                CategoryDefinition(
                    name: "Projects", role: .deepWork(bucket: 2), icon: "hammer.fill",
                    classifierHint: "labs, coding projects, research, or independent building",
                    appPriors: ["xcode", "visual studio code", "cursor", "jupyter", "colab"]
                ),
                CategoryDefinition(
                    name: "Recruiting", role: .deepWork(bucket: 1), icon: "briefcase.fill",
                    classifierHint: "internship or job applications, resume editing, and career prep",
                    appPriors: ["handshake", "greenhouse.io", "lever.co", "linkedin.com/jobs"]
                ),
                CategoryDefinition(
                    name: "Class", role: .scheduled, icon: "graduationcap.fill",
                    classifierHint: "attending a scheduled lecture, seminar, or section"
                ),
            ]
            return WorkspaceProfile(
                preset: .student,
                enabledModules: [.courses, .notes, .reader],
                bucketNames: ["School", "Career", "Projects"],
                categories: focus + standardLifeCategories,
                personaSummary: "A university student balancing coursework, exams, and deep focus stretches.",
                defaultDailyGoalHours: 5,
                deepStretchTargetMinutes: 45,
                openWindowOnLaunch: true,
                enableFocusProjectAdminRule: false,
                isLegacyPersonalInstall: false,
                updatedAt: now
            )

        case .softwareEngineer:
            let focus: [CategoryDefinition] = [
                CategoryDefinition(
                    name: "Coding", role: .deepWork(bucket: 0), icon: "chevron.left.forwardslash.chevron.right",
                    classifierHint: "writing, debugging, testing, and compiling production or personal code",
                    appPriors: ["xcode", "visual studio code", "cursor", "zed", "neovim", "terminal", "iterm", "warp", "ghostty"]
                ),
                CategoryDefinition(
                    name: "Design & Docs", role: .deepWork(bucket: 1), icon: "doc.richtext.fill",
                    classifierHint: "system design docs, RFCs, architecture diagrams, PR reviews, and issue triage",
                    appPriors: ["github.com", "linear", "notion", "figma", "excalidraw", "jira"]
                ),
                CategoryDefinition(
                    name: "Learning", role: .deepWork(bucket: 2), icon: "sparkles",
                    classifierHint: "studying papers, systems internals, ML, or engineering deep dives",
                    appPriors: ["arxiv.org", "developer.apple.com", "rust-lang.org", "pytorch.org"]
                ),
                CategoryDefinition(
                    name: "Meetings", role: .scheduled, icon: "video.fill",
                    classifierHint: "standups, 1:1s, design reviews, and calls",
                    appPriors: ["zoom", "meet.google.com", "slack huddle"]
                ),
            ]
            return WorkspaceProfile(
                preset: .softwareEngineer,
                enabledModules: [.notes, .reader, .aiUsage],
                bucketNames: ["Engineering", "Design & Planning", "Learning"],
                categories: focus + standardLifeCategories,
                personaSummary: "A software engineer optimizing for long, uninterrupted deep coding blocks.",
                defaultDailyGoalHours: 5,
                deepStretchTargetMinutes: 50,
                openWindowOnLaunch: true,
                enableFocusProjectAdminRule: false,
                isLegacyPersonalInstall: false,
                updatedAt: now
            )

        case .financeConsulting:
            let focus: [CategoryDefinition] = [
                CategoryDefinition(
                    name: "Models", role: .deepWork(bucket: 0), icon: "tablecells.fill",
                    classifierHint: "financial modeling, spreadsheet analysis, valuation, and quantitative work",
                    appPriors: ["microsoft excel", "numbers", "sheets.google.com", "bloomberg", "factset", "capital iq"]
                ),
                CategoryDefinition(
                    name: "Decks", role: .deepWork(bucket: 1), icon: "rectangle.stack.fill",
                    classifierHint: "building client presentations, memos, pitchbooks, and executive summaries",
                    appPriors: ["microsoft powerpoint", "keynote", "slides.google.com", "microsoft word", "docs.google.com"]
                ),
                CategoryDefinition(
                    name: "Research", role: .deepWork(bucket: 2), icon: "magnifyingglass.circle.fill",
                    classifierHint: "reading filings (10-K/10-Q), industry reports, market research, and diligence",
                    appPriors: ["sec.gov", "edgar", "bamsec", "pitchbook", "wsj.com", "ft.com"]
                ),
                CategoryDefinition(
                    name: "Calls", role: .scheduled, icon: "phone.fill",
                    classifierHint: "client calls, team syncs, and expert interviews",
                    appPriors: ["zoom", "microsoft teams", "meet.google.com"]
                ),
            ]
            return WorkspaceProfile(
                preset: .financeConsulting,
                enabledModules: [.notes, .reader],
                bucketNames: ["Analysis", "Deliverables", "Research"],
                categories: focus + standardLifeCategories,
                personaSummary: "A finance/consulting professional focused on high-output analytical and client work.",
                defaultDailyGoalHours: 6,
                deepStretchTargetMinutes: 45,
                openWindowOnLaunch: true,
                enableFocusProjectAdminRule: false,
                isLegacyPersonalInstall: false,
                updatedAt: now
            )

        case .researcher:
            let focus: [CategoryDefinition] = [
                CategoryDefinition(
                    name: "Writing", role: .deepWork(bucket: 0), icon: "doc.text.fill",
                    classifierHint: "drafting papers, LaTeX manuscripts, theses, grants, and proofs",
                    appPriors: ["overleaf", "texshop", "obsidian", "notion", "word", "docs.google.com"]
                ),
                CategoryDefinition(
                    name: "Experiments", role: .deepWork(bucket: 1), icon: "flask.fill",
                    classifierHint: "running simulations, notebooks, data analysis, and lab code",
                    appPriors: ["jupyter", "visual studio code", "cursor", "rstudio", "matlab", "wandb.ai", "terminal"]
                ),
                CategoryDefinition(
                    name: "Literature", role: .deepWork(bucket: 2), icon: "books.vertical.fill",
                    classifierHint: "reading academic papers, citations, Zotero/PDF notes, and literature reviews",
                    appPriors: ["zotero", "arxiv.org", "scholar.google.com", "semanticscholar.org", "preview"]
                ),
                CategoryDefinition(
                    name: "Seminars", role: .scheduled, icon: "person.3.fill",
                    classifierHint: "lab meetings, seminars, advising, and talks",
                    appPriors: ["zoom", "meet.google.com"]
                ),
            ]
            return WorkspaceProfile(
                preset: .researcher,
                enabledModules: [.notes, .reader, .aiUsage],
                bucketNames: ["Writing", "Experiments", "Literature"],
                categories: focus + standardLifeCategories,
                personaSummary: "A researcher balancing deep manuscript writing, experiments, and reading literature.",
                defaultDailyGoalHours: 5,
                deepStretchTargetMinutes: 50,
                openWindowOnLaunch: true,
                enableFocusProjectAdminRule: false,
                isLegacyPersonalInstall: false,
                updatedAt: now
            )

        case .techInterviewPrep:
            return legacyPersonalDefault(isLegacy: false, now: now)
        }
    }

    /// Exact compatibility profile for existing pre-generalization installs (zero regression for Magnus).
    public static func legacyPersonalDefault(isLegacy: Bool = true, now: Date = Date()) -> WorkspaceProfile {
        let focus: [CategoryDefinition] = [
            CategoryDefinition(
                name: "Math", role: .deepWork(bucket: 0), icon: "function",
                classifierHint: "mathematics work: logic, proofs, combinatorics, linear algebra, probability, math problem sets and lectures",
                appPriors: ["overleaf", "desmos", "wolframalpha"]
            ),
            CategoryDefinition(
                name: "SWE", role: .deepWork(bucket: 0), icon: "chevron.left.forwardslash.chevron.right",
                classifierHint: "programming coursework and software engineering: writing, reading or compiling code, debugging, and systems work",
                appPriors: ["xcode", "visual studio code", "cursor", "terminal", "iterm", "github.com"]
            ),
            CategoryDefinition(
                name: "HW", role: .deepWork(bucket: 0), icon: "pencil.and.list.clipboard",
                classifierHint: "homework for non-math classes: essays, problem sets, and assigned coursework",
                appPriors: ["gradescope", "canvas", "edstem"]
            ),
            CategoryDefinition(
                name: "LeetCode", role: .deepWork(bucket: 1), icon: "curlybraces",
                classifierHint: "coding interview practice: LeetCode, NeetCode, data structure and algorithm problems, and timed mocks",
                appPriors: ["leetcode.com", "neetcode.io", "hackerrank.com", "codesignal.com"]
            ),
            CategoryDefinition(
                name: "Recruiting", role: .deepWork(bucket: 1), icon: "briefcase.fill",
                classifierHint: "internship and job search: applications, career pages, resumes, recruiter emails, and company research",
                appPriors: ["greenhouse.io", "lever.co", "ashbyhq.com", "handshake", "linkedin.com/jobs"]
            ),
            CategoryDefinition(
                name: "Quant", role: .deepWork(bucket: 1), icon: "function",
                classifierHint: "quant interview prep: probability puzzles, brainteasers, mental math, QuantGuide",
                appPriors: ["quantguide.io", "zetamac", "tradermath"]
            ),
            CategoryDefinition(
                name: "AI", role: .deepWork(bucket: 2), icon: "sparkles",
                classifierHint: "deliberately studying or researching machine learning and deep learning architectures, papers, and model training",
                appPriors: ["arxiv.org", "pytorch.org", "huggingface.co", "wandb.ai"]
            ),
            CategoryDefinition(
                name: "Class", role: .scheduled, icon: "graduationcap.fill",
                classifierHint: "attending scheduled class lectures or sections"
            ),
        ]
        var modules = Set(FocusModule.allCases)
        if !isLegacy {
            modules.remove(.siteBlocker)
        }
        return WorkspaceProfile(
            preset: .techInterviewPrep,
            enabledModules: modules,
            bucketNames: ["School", "Career", "Learning & projects"],
            categories: focus + standardLifeCategories,
            personaSummary: isLegacy
                ? "A Yale CS student preparing for quant, ML, and SWE interviews while balancing systems and math coursework."
                : "A technical student or engineer balancing coursework, deep projects, and SWE/Quant/ML interview prep.",
            defaultDailyGoalHours: 5,
            deepStretchTargetMinutes: 45,
            openWindowOnLaunch: !isLegacy,
            enableFocusProjectAdminRule: isLegacy,
            isLegacyPersonalInstall: isLegacy,
            updatedAt: now
        )
    }

    public func encoded() -> Data? {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? e.encode(self)
    }

    public static func decode(_ data: Data) -> WorkspaceProfile? {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(WorkspaceProfile.self, from: data)
    }
}

/// Thread-safe runtime bridge exposing the active `WorkspaceProfile` to pure
/// `FocusCore` helpers (`CategoryGroup`, `ScreenClassificationPolicy`, `ScreenLabeler`).
public enum WorkspaceTaxonomy {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _active: WorkspaceProfile = .legacyPersonalDefault(isLegacy: true)

    public static var active: WorkspaceProfile {
        lock.lock()
        defer { lock.unlock() }
        return _active
    }

    public static func apply(_ profile: WorkspaceProfile) {
        lock.lock()
        _active = profile
        lock.unlock()
    }

    public static func resetToLegacyDefault() {
        apply(.legacyPersonalDefault(isLegacy: true))
    }

    public static func group(for label: String) -> CategoryGroup? {
        active.definition(for: label)?.role.categoryGroup
    }

    public static func icon(for label: String) -> String? {
        active.definition(for: label)?.icon
    }

    public static func displayGroupName(_ group: CategoryGroup) -> String {
        active.groupName(for: group)
    }

    public static var enableFocusProjectAdminRule: Bool {
        active.enableFocusProjectAdminRule
    }

    public static func isModuleEnabled(_ module: FocusModule) -> Bool {
        active.isEnabled(module)
    }
}

/// Deterministic zero-LLM Tier-0 screen classifier for macOS 14/15 Macs (or Macs
/// without Apple Intelligence / Cloud AI). Maps universal distraction apps/domains
/// and active `WorkspaceProfile` app priors into clean category predictions.
public enum Tier0ScreenClassifier {
    public struct Result: Equatable, Sendable {
        public let category: String
        public let reason: String
    }

    private static let distractionApps: Set<String> = [
        "messages", "whatsapp", "telegram", "signal", "discord", "facetime",
        "tv", "music", "podcasts", "chess", "steam"
    ]

    private static let distractionDomains: [String] = [
        "reddit.com", "instagram.com", "tiktok.com", "x.com", "twitter.com",
        "netflix.com", "twitch.tv", "hulu.com", "disneyplus.com", "espn.com",
        "news.ycombinator.com", "youtube.com/shorts"
    ]

    public static func classify(
        app: String,
        title: String,
        url: String? = nil,
        availableCategories: [String],
        profile: WorkspaceProfile = WorkspaceTaxonomy.active
    ) -> Result? {
        let appLow = app.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let titleLow = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let urlLow = (url ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let availableSet = Set(availableCategories.map { $0.lowercased() })

        func pick(_ desired: String) -> String? {
            availableCategories.first { $0.caseInsensitiveCompare(desired) == .orderedSame }
        }

        // 1. Universal social/messaging & entertainment checks first.
        if distractionApps.contains(appLow) {
            if ["messages", "whatsapp", "telegram", "signal", "facetime"].contains(appLow), let social = pick("Social") {
                return Result(category: social, reason: "Messaging app (\(app))")
            }
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "Entertainment app (\(app))")
            }
        }
        for domain in distractionDomains where urlLow.contains(domain) || titleLow.contains(domain) {
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "Distraction site (\(domain))")
            }
        }
        if (titleLow == "youtube" || titleLow.hasPrefix("home - youtube") || urlLow == "https://www.youtube.com/" || urlLow == "https://youtube.com/"),
           let leisure = pick("Leisure") {
            return Result(category: leisure, reason: "YouTube home feed")
        }

        // 2. Active profile's focus categories before life categories.
        let ordered = profile.categories.sorted { a, b in
            (a.role.isFocus ? 0 : 1) < (b.role.isFocus ? 0 : 1)
        }
        for def in ordered where availableSet.contains(def.name.lowercased()) {
            guard !def.appPriors.isEmpty else { continue }
            for prior in def.appPriors {
                let p = prior.lowercased()
                if appLow == p || appLow.contains(p) || (!urlLow.isEmpty && urlLow.contains(p)) || titleLow.contains(p) {
                    if let matched = pick(def.name) {
                        return Result(category: matched, reason: "Matched \(def.name) workflow prior (\(prior))")
                    }
                }
            }
        }
        return nil
    }
}
