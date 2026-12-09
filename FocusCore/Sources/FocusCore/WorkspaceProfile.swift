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

    public static let generalAddOns: [FocusModule] = [.notes, .courses, .reader, .siteBlocker, .aiUsage]
    public static let specializedAddOns: [FocusModule] = [.interviewPrep, .recruiting]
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
        case .general: "Clean focus timer, automatic verification, 24-hour day story, and Circle"
        case .student: "Study, assignments, projects, and optional calendar class tracking"
        case .softwareEngineer: "Coding, architecture, reviews, and long uninterrupted deep blocks"
        case .financeConsulting: "Models, decks, research, writing, and scheduled calls"
        case .researcher: "Writing, experiments, literature, and uninterrupted deep blocks"
        case .techInterviewPrep: "Full SWE/Quant/ML interview prep hub, recruiting pipeline, and courses"
        case .custom: "Tailor your own categories and enabled add-ons"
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
        [.general, .student, .softwareEngineer, .financeConsulting, .researcher]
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
    /// User's own natural-language description of their work, lifestyle, and goals from setup.
    public var userLifeDescription: String
    /// When true, Focus periodically refines category hints/priors and structure from observed work.
    public var adaptiveCategoriesEnabled: Bool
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
        userLifeDescription: String = "",
        adaptiveCategoriesEnabled: Bool = false,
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
        self.userLifeDescription = userLifeDescription
        self.adaptiveCategoriesEnabled = adaptiveCategoriesEnabled
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case preset, enabledModules, bucketNames, categories, personaSummary,
             defaultDailyGoalHours, deepStretchTargetMinutes, openWindowOnLaunch,
             enableFocusProjectAdminRule, isLegacyPersonalInstall,
             userLifeDescription, adaptiveCategoriesEnabled, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let preset = try c.decode(WorkflowPreset.self, forKey: .preset)
        let enabledModules = try c.decode(Set<FocusModule>.self, forKey: .enabledModules)
        let bucketNames = try c.decode([String].self, forKey: .bucketNames)
        let categories = try c.decode([CategoryDefinition].self, forKey: .categories)
        let personaSummary = try c.decode(String.self, forKey: .personaSummary)
        let defaultDailyGoalHours = try c.decodeIfPresent(Int.self, forKey: .defaultDailyGoalHours) ?? 4
        let deepStretchTargetMinutes = try c.decodeIfPresent(Int.self, forKey: .deepStretchTargetMinutes) ?? 45
        let openWindowOnLaunch = try c.decodeIfPresent(Bool.self, forKey: .openWindowOnLaunch) ?? true
        let enableFocusProjectAdminRule = try c.decodeIfPresent(Bool.self, forKey: .enableFocusProjectAdminRule) ?? false
        let isLegacyPersonalInstall = try c.decodeIfPresent(Bool.self, forKey: .isLegacyPersonalInstall) ?? false
        let userLifeDescription = try c.decodeIfPresent(String.self, forKey: .userLifeDescription) ?? ""
        let adaptiveCategoriesEnabled = try c.decodeIfPresent(Bool.self, forKey: .adaptiveCategoriesEnabled) ?? !isLegacyPersonalInstall
        let updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        self.init(
            preset: preset,
            enabledModules: enabledModules,
            bucketNames: bucketNames,
            categories: categories,
            personaSummary: personaSummary,
            defaultDailyGoalHours: defaultDailyGoalHours,
            deepStretchTargetMinutes: deepStretchTargetMinutes,
            openWindowOnLaunch: openWindowOnLaunch,
            enableFocusProjectAdminRule: enableFocusProjectAdminRule,
            isLegacyPersonalInstall: isLegacyPersonalInstall,
            userLifeDescription: userLifeDescription,
            adaptiveCategoriesEnabled: adaptiveCategoriesEnabled,
            updatedAt: updatedAt
        )
    }

    public var tagNames: [String] { categories.map(\.name) }
    public var focusTagNames: [String] { categories.filter { $0.role.isFocus }.map(\.name) }
    public var lifeTagNames: [String] { categories.filter { !$0.role.isFocus }.map(\.name) }

    /// True when the workspace uses the clean binary "Focus vs. Distractions" setup
    /// (single `"Focus"` category; Focus automatically pieces together topics worked on).
    public var isSimpleFocusMode: Bool {
        !isLegacyPersonalInstall && focusTagNames.count == 1 && focusTagNames.first?.caseInsensitiveCompare("Focus") == .orderedSame
    }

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

    public static var standardLifeCategories: [CategoryDefinition] {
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
                classifierHint: "email (Gmail, Berkeley Mail, Apple Mail, Outlook), calendars, forms, system settings, and general logistics",
                appPriors: ["mail", "calendar", "system settings", "settings", "gmail", "outlook", "bmail"]
            ),
            CategoryDefinition(
                name: "Leisure", role: .freeTime, icon: "gamecontroller.fill",
                classifierHint: "reading or watching news, Facebook, Reddit, X, Instagram, TikTok, casual YouTube, streaming, games, shopping, and casual browsing",
                appPriors: ["youtube.com", "netflix", "twitch", "reddit.com", "instagram", "tiktok", "x.com", "twitter.com", "facebook.com", "spotify"]
            ),
            CategoryDefinition(
                name: "Social", role: .freeTime, icon: "person.2.fill",
                classifierHint: "messaging, hanging out, and social chats",
                appPriors: ["messages", "whatsapp", "imessage", "facetime"]
            ),
        ]
    }

    /// Ultra-clean binary mode: a single `"Focus"` category paired with standard life/distraction buckets.
    /// Eliminates category-switching friction while Grok & local screen tracking piece together what you worked on.
    public static func simpleFocus(userDescription: String = "", dailyGoalHours: Int = 4, now: Date = Date()) -> WorkspaceProfile {
        let cleaned = userDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        let hint = cleaned.isEmpty
            ? "all real focused work, study, research, coding, writing, papers, problem sets, notebooks, and educational videos"
            : "all real focused work matching the user's goals (\(String(cleaned.prefix(180)))): coding, research, study, writing, papers, problem sets, notebooks, and technical docs/lectures"
        let focus = CategoryDefinition(
            name: "Focus",
            role: .deepWork(bucket: 0),
            icon: "scope",
            classifierHint: hint,
            appPriors: [
                "visual studio code", "cursor", "xcode", "zed", "terminal", "iterm", "warp", "ghostty",
                "overleaf", "mathematica", "wolfram", "jupyter", "rstudio", "matlab", "pymol", "zotero",
                "skim", "preview", "obsidian", "notion", "docs.google.com", "github.com", "arxiv.org",
                "gradescope", "canvas", "bcourses.berkeley.edu", "piazza", "edstem", "scholar.google.com",
                "pubs.acs.org", "nature.com", "science.org", "aps.org", "aip.org",
            ]
        )
        let persona = cleaned.isEmpty
            ? "A focused user tracking genuine deep work versus distractions on their Mac."
            : String(cleaned.prefix(260))
        return WorkspaceProfile(
            preset: .custom,
            enabledModules: [],
            bucketNames: ["Focus", "Focus", "Focus"],
            categories: [focus] + standardLifeCategories,
            personaSummary: persona,
            defaultDailyGoalHours: max(1, min(14, dailyGoalHours)),
            deepStretchTargetMinutes: 45,
            openWindowOnLaunch: true,
            enableFocusProjectAdminRule: false,
            isLegacyPersonalInstall: false,
            userLifeDescription: cleaned,
            adaptiveCategoriesEnabled: false,
            updatedAt: now
        )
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
                enabledModules: [],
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
                    name: "Assignments", role: .deepWork(bucket: 0), icon: "pencil.and.list.clipboard",
                    classifierHint: "assignments, problem sets, essays, and graded coursework",
                    appPriors: ["gradescope", "overleaf", "docs.google.com", "word", "edstem"]
                ),
                CategoryDefinition(
                    name: "Projects", role: .deepWork(bucket: 2), icon: "hammer.fill",
                    classifierHint: "labs, coding projects, research, or independent building",
                    appPriors: ["xcode", "visual studio code", "cursor", "jupyter", "colab"]
                ),
                CategoryDefinition(
                    name: "Class", role: .scheduled, icon: "graduationcap.fill",
                    classifierHint: "attending a scheduled lecture, seminar, or section"
                ),
            ]
            return WorkspaceProfile(
                preset: .student,
                enabledModules: [],
                bucketNames: ["School", "Focus", "Projects"],
                categories: focus + standardLifeCategories,
                personaSummary: "A university student balancing coursework, exams, and deep focus stretches.",
                defaultDailyGoalHours: 4,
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
                enabledModules: [],
                bucketNames: ["Engineering", "Design & Planning", "Learning"],
                categories: focus + standardLifeCategories,
                personaSummary: "A software engineer optimizing for long, uninterrupted deep coding blocks.",
                defaultDailyGoalHours: 4,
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
                enabledModules: [],
                bucketNames: ["Analysis", "Deliverables", "Research"],
                categories: focus + standardLifeCategories,
                personaSummary: "A finance/consulting professional focused on high-output analytical and client work.",
                defaultDailyGoalHours: 4,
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
                    classifierHint: "drafting papers, LaTeX manuscripts, derivations, problem-set writeups, theses, and grants",
                    appPriors: ["overleaf", "texshop", "texmaker", "tectonic", ".tex", "obsidian", "notion", "word", "docs.google.com", "goodnotes", "notability"]
                ),
                CategoryDefinition(
                    name: "Experiments", role: .deepWork(bucket: 1), icon: "flask.fill",
                    classifierHint: "running simulations, quantum chemistry or physics calculations, Mathematica, notebooks, data analysis, and research code",
                    appPriors: ["jupyter", "visual studio code", "cursor", "rstudio", "matlab", "mathematica", "wolfram", "wandb.ai", "terminal", "iterm", "pyscf", "q-chem", "orca_out", "gaussian", "avogadro", "pymol", "vmd", "chemdraw", "github.com", "savio", "lawrencium", "slurm"]
                ),
                CategoryDefinition(
                    name: "Literature", role: .deepWork(bucket: 2), icon: "books.vertical.fill",
                    classifierHint: "reading academic papers, textbooks, physics/chemistry lectures, coursework, citations, and Zotero/PDF notes",
                    appPriors: ["zotero", "mendeley", "arxiv.org", "scholar.google.com", "semanticscholar.org", "pubs.acs.org", "pubs.aip.org", "aip.scitation.org", "journals.aps.org", "aps.org", "nature.com", "science.org", "sciencedirect.com", "springer.com", "wiley.com", "libretexts.org", "physics.stackexchange", "chemistry.stackexchange", "math.stackexchange", "bcourses.berkeley.edu", "canvas", "gradescope", "piazza", "edstem", "skim", "pdf expert", "preview", ".pdf"]
                ),
                CategoryDefinition(
                    name: "Seminars", role: .scheduled, icon: "person.3.fill",
                    classifierHint: "classes, lectures, lab meetings, group meetings, seminars, advising, and talks",
                    appPriors: ["zoom", "meet.google.com"]
                ),
            ]
            return WorkspaceProfile(
                preset: .researcher,
                enabledModules: [],
                bucketNames: ["Writing", "Experiments", "Literature"],
                categories: focus + standardLifeCategories,
                personaSummary: "A graduate researcher balancing papers and derivations, simulations and code, coursework/literature, and seminars.",
                defaultDailyGoalHours: 4,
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
            defaultDailyGoalHours: 4,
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
        "photos", "photo booth", "spotify", "tv", "music", "podcasts", "chess", "steam"
    ]

    private static let distractionDomains: [String] = [
        "reddit.com", "instagram.com", "tiktok.com", "x.com", "twitter.com",
        "netflix.com", "twitch.tv", "hulu.com", "disneyplus.com", "espn.com",
        "news.ycombinator.com", "youtube.com/shorts", "threads.net", "threads.com",
        "facebook.com", "fb.com", "messenger.com", "bsky.app",
    ]

    public static func isDistractionURL(_ url: String?) -> Bool {
        guard let url, !url.isEmpty else { return false }
        let low = url.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let host = URL(string: low)?.host {
            for domain in distractionDomains {
                if domain.contains("/") {
                    if low.contains(domain) { return true }
                } else if host == domain || host.hasSuffix("." + domain) {
                    return true
                }
            }
            return false
        }
        return distractionDomains.contains { low.contains($0) }
    }

    public static func classify(
        app: String,
        title: String,
        url: String? = nil,
        text: String = "",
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

        // 1. Universal social/messaging & entertainment checks first (works with or without browser extension URL).
        if distractionApps.contains(appLow) || ScreenClassificationPolicy.isPersonalMediaApp(app: app) {
            if ["messages", "whatsapp", "telegram", "signal", "facetime"].contains(appLow), let social = pick("Social") {
                return Result(category: social, reason: "Messaging app (\(app))")
            }
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "Entertainment app (\(app))")
            }
        }
        if isDistractionURL(url) || ScreenClassificationPolicy.isSocialFeed(title: title) {
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "Social feed or distraction site")
            }
        }
        if ScreenClassificationPolicy.isNewspaper(title: title, url: url)
            || ScreenClassificationPolicy.isNewsVideo(title: title, text: text) {
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "News site or broadcast")
            }
        }
        for domain in distractionDomains where titleLow.contains(domain) {
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "Distraction site (\(domain))")
            }
        }
        if ScreenClassificationPolicy.isYouTubeHome(title: title)
            || titleLow.hasPrefix("home - youtube")
            || urlLow == "https://www.youtube.com/"
            || urlLow == "https://youtube.com/"
            || urlLow.contains("youtube.com/shorts")
            || titleLow.contains("#shorts") {
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "YouTube feed or Shorts")
            }
        }

        // 2. YouTube videos: route academic/technical lectures to study instead of blanket Leisure.
        let isYouTube = ScreenClassificationPolicy.isVideo(title: title)
            || urlLow.contains("youtube.com") || urlLow.contains("youtu.be")
        if isYouTube {
            if ScreenClassificationPolicy.isTechnicalVideo(title: title, text: text) {
                let preferred = ["Literature", "Coursework", "Study", "Learning", "Research", "Math", "AI", "SWE", "Deep Work"]
                if let target = preferred.compactMap(pick).first
                    ?? profile.focusTagNames.compactMap(pick).first {
                    return Result(category: target, reason: "Technical or academic lecture video")
                }
            }
            if let leisure = pick("Leisure") {
                return Result(category: leisure, reason: "Entertainment video on YouTube")
            }
        }

        // 3. Mail threads cleanly resolve to Admin without needing the LLM.
        if ScreenClassificationPolicy.isMailThread(app: app, title: title, url: url), let admin = pick("Admin") {
            return Result(category: admin, reason: "Email (\(app))")
        }

        // 4. Active profile's focus categories before life categories.
        let ordered = profile.categories.sorted { a, b in
            (a.role.isFocus ? 0 : 1) < (b.role.isFocus ? 0 : 1)
        }
        for def in ordered where availableSet.contains(def.name.lowercased()) {
            guard !def.appPriors.isEmpty else { continue }
            for prior in def.appPriors {
                let p = prior.lowercased()
                if matchesPrior(p, appLow: appLow, titleLow: titleLow, urlLow: urlLow) {
                    if let matched = pick(def.name) {
                        return Result(category: matched, reason: "Matched \(def.name) workflow prior (\(prior))")
                    }
                }
            }
        }
        return nil
    }

    private static func matchesPrior(_ prior: String, appLow: String, titleLow: String, urlLow: String) -> Bool {
        if appLow == prior { return true }
        if prior.hasPrefix(".") {
            return titleLow.contains(prior) || urlLow.contains(prior)
        }
        if prior.count <= 4 && !prior.contains(".") {
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: prior) + #"\b"#
            return appLow.range(of: pattern, options: .regularExpression) != nil
                || titleLow.range(of: pattern, options: .regularExpression) != nil
                || urlLow.range(of: pattern, options: .regularExpression) != nil
        }
        return appLow.contains(prior) || (!urlLow.isEmpty && urlLow.contains(prior)) || titleLow.contains(prior)
    }
}

/// Shared copy & target for the ~4h cognitive ceiling on deep focused learning.
public enum DeepFocusGuidance {
    public static let cognitiveCeilingHours = 4
    public static let shortNote = "Cognitive science puts the real daily limit of deep focus while learning around 4 hours."

    public static func settingsNote(forDailyGoalHours hours: Int) -> String {
        if hours <= 0 {
            return "Daily goal bar is off. Cognitive science puts the real daily limit of deep focus while learning around 4 hours."
        }
        if hours <= cognitiveCeilingHours {
            return "Default is 4h — cognitive science puts the real daily limit of deep focus while learning around 4 hours."
        }
        return "Cognitive science suggests ~4h/day is near the true limit for deep learning focus — adjust anytime."
    }
}
