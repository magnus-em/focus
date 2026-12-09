import Foundation

public enum ScreenClassificationPolicy {
    public enum Source: Sendable {
        case model, learned, held
    }

    public struct Decision: Equatable, Sendable {
        public var category: String?
        public var reason: String
        public var uncertain: Bool
    }

    public struct EvalInput: Sendable {
        public var category: String?
        public var app: String
        public var title: String
        public var text: String
        public var source: Source

        public init(category: String?, app: String, title: String, text: String, source: Source = .model) {
            self.category = category; self.app = app; self.title = title; self.text = text; self.source = source
        }
    }

    public enum RuleStage: String, Sendable {
        case hardInvariant, readingGuard, modelGuard, categoryEvidence
    }

    public struct Rule: Sendable {
        public var id: String
        public var stage: RuleStage
        public var apply: @Sendable (EvalInput) -> Decision?
    }

    public static let rules: [Rule] = [
        // Stage 1: Hard invariants (independent of model/learned/held source)
        Rule(id: "empty-assistant", stage: .hardInvariant) { i in
            isEmptyAssistantScreen(app: i.app, title: i.title, text: i.text)
                ? Decision(category: nil, reason: "A new or empty chat does not show the task", uncertain: true) : nil
        },
        Rule(id: "focus-project-admin", stage: .hardInvariant) { i in
            (WorkspaceTaxonomy.enableFocusProjectAdminRule && isFocusProjectWork(title: i.title, text: i.text))
                ? Decision(category: "Admin", reason: "Your rule: work on the Focus project is Admin", uncertain: false) : nil
        },
        Rule(id: "leetcode-practice", stage: .hardInvariant) { i in
            (WorkspaceTaxonomy.isModuleEnabled(.interviewPrep) && isLeetCodePractice(title: i.title))
                ? Decision(category: FocusCategories.leetCode, reason: "LeetCode or NeetCode interview practice", uncertain: false) : nil
        },
        Rule(id: "coding-practice", stage: .hardInvariant) { i in
            (WorkspaceTaxonomy.isModuleEnabled(.interviewPrep) && WorkspaceTaxonomy.active.tagNames.contains("SWE") && isCodingPractice(title: i.title))
                ? Decision(category: "SWE", reason: "A coding practice site", uncertain: false) : nil
        },
        Rule(id: "news-video", stage: .hardInvariant) { i in
            isNewsVideo(title: i.title, text: i.text)
                ? Decision(category: "Leisure", reason: "Watching a news clip or broadcast", uncertain: false) : nil
        },
        Rule(id: "comedy-video", stage: .hardInvariant) { i in
            isEntertainmentVideo(title: i.title) && isComedyShow(title: i.title)
                ? Decision(category: "Leisure", reason: "A comedy sketch or late-night clip", uncertain: false) : nil
        },
        Rule(id: "journal-app", stage: .hardInvariant) { i in
            isJournalApp(app: i.app)
                ? Decision(category: "Journaling", reason: "A journal app", uncertain: false) : nil
        },
        Rule(id: "placeholder-or-signin", stage: .hardInvariant) { i in
            (isPlaceholderPage(app: i.app, title: i.title) || isSignInForm(app: i.app, title: i.title, text: i.text))
                ? Decision(category: nil, reason: "An empty tab or block page does not show the task", uncertain: true) : nil
        },
        Rule(id: "youtube-home", stage: .hardInvariant) { i in
            isYouTubeHome(title: i.title)
                ? Decision(category: "Leisure", reason: "The YouTube home feed", uncertain: false) : nil
        },
        // 12/6: Apple Photos ("Search" / empty fullscreen title) was hallucinated as SWE by the 3B model
        // anchored on runningCategory="SWE", poisoning SessionContinuity and WorkContext for 10 min.
        Rule(id: "personal-media-app", stage: .hardInvariant) { i in
            isPersonalMediaApp(app: i.app)
                ? Decision(category: "Leisure", reason: "Personal media or entertainment app", uncertain: false) : nil
        },
        Rule(id: "visible-ml-study", stage: .hardInvariant) { i in
            // 12/4: the Yale Mail Spam folder was AI for 3 snapshots from ML newsletter subject lines.
            guard WorkspaceTaxonomy.active.tagNames.contains("AI"),
                  !isSocialFeed(title: i.title), !isMailThread(app: i.app, title: i.title) else { return nil }
            let body = (isVideo(title: i.title) || isGenericAssistantWindow(app: i.app, title: i.title)) ? "" : i.text
            return supportsMLStudy(title: i.title, text: body)
                ? Decision(category: "AI", reason: "Visible ML/deep-learning study or research material", uncertain: false) : nil
        },

        // Stage 2: Reading guards (apply to any source)
        Rule(id: "reading-not-video", stage: .readingGuard) { i in
            (i.category == "Reading" && isVideo(title: i.title))
                ? Decision(category: nil, reason: "Reading means reading; a video needs a fresh label", uncertain: true) : nil
        },
        Rule(id: "reading-alternative", stage: .readingGuard) { i in
            guard i.category == "Reading", let alternative = readingAlternative(title: i.title) else { return nil }
            return i.source == .model
                ? Decision(category: alternative, reason: "Reading is educational long-form material; this shows browsing or an errand", uncertain: false)
                : Decision(category: nil, reason: "Earlier Reading label conflicts with the visible browsing or errand; needs a fresh label", uncertain: true)
        },

        // Stage 3: Model-only guards
        Rule(id: "model-social-feed", stage: .modelGuard) { i in
            (i.source == .model && isSocialFeed(title: i.title) && i.category != nil && i.category != "Leisure")
                ? Decision(category: "Leisure", reason: "A social media feed", uncertain: false) : nil
        },
        Rule(id: "model-assistant-blog", stage: .modelGuard) { i in
            guard i.source == .model, i.category == "Admin", browsers.contains(normalized(i.app)),
                  !assistantErrandMarks.contains(where: normalized(i.title).contains) else { return nil }
            let inTitle = assistantBrands.contains(where: normalized(i.title).contains)
            // 11/25: a Claude-made slide deck on AI ("The Last Boring Slide") named the brands only in its body.
            let body = normalized(String(i.text.prefix(4000)))
            let inBody = !isMailThread(app: i.app, title: i.title)
                && assistantBrands.contains(where: body.contains)
                && !assistantErrandMarks.contains(where: body.contains)
            guard inTitle || inBody else { return nil }
            return Decision(category: nil, reason: "A page about an AI assistant is not an errand or Focus-project work", uncertain: true)
        },
        // 11/27: "circular queue visual" and "ring buffer" searches for Design Circular Queue were Leisure
        // and switched LeetCode → Leisure, then back 2 min later.
        Rule(id: "coding-search-not-life", stage: .modelGuard) { i in
            guard let c = i.category, ["Leisure", "Admin", "Social"].contains(c),
                  isSearchResults(title: i.title), searchNamesCodingSubject(i.title) else { return nil }
            return Decision(category: nil, reason: "Searching a coding subject is part of the work, not a break from it", uncertain: true)
        },
        // 11/27: an Anduril mock interview ("Return the minimum radius…") in a Claude chat and in an
        // Antigravity chat of the focus workspace was Admin (Grok, then a kNN match on Grok's reading)
        // and switched LeetCode → Admin.
        Rule(id: "admin-not-problem-statement", stage: .modelGuard) { i in
            (i.category == "Admin" && showsProblemStatement(i.text))
                ? Decision(category: nil, reason: "A coding problem statement is interview practice, not an errand", uncertain: true) : nil
        },
        Rule(id: "model-video-not-admin", stage: .modelGuard) { i in
            guard i.source == .model, i.category == "Admin", isVideo(title: i.title) else { return nil }
            if isTechnicalVideo(title: i.title, text: i.text) {
                return Decision(category: nil, reason: "A technical video needs subject classification, not Admin", uncertain: true)
            }
            return Decision(category: "Leisure", reason: "A video is not an errand", uncertain: false)
        },
        // 12/6: `Code :: README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]` was Admin 8× in a row
        // while Admin ran; setting up or reading a course problem set in an editor/repo is coursework, not Admin.
        Rule(id: "model-pset-editor-not-admin", stage: .modelGuard) { i in
            guard i.source == .model, i.category == "Admin",
                  !(WorkspaceTaxonomy.enableFocusProjectAdminRule && isFocusProjectWork(title: i.title, text: i.text)),
                  !showsCoursePlanning(title: i.title, text: i.text),
                  (isCodeEditor(app: i.app) || browsers.contains(normalized(i.app))),
                  isCourseworkCodeAssignment(title: i.title, text: i.text) else { return nil }
            return Decision(category: nil, reason: "A course problem set or coding workspace is coursework, not Admin", uncertain: true)
        },
        Rule(id: "model-shopping-leisure", stage: .modelGuard) { i in
            (i.source == .model && i.category == "Admin" && isShopping(title: i.title, text: i.text))
                ? Decision(category: "Leisure", reason: "Shopping is Leisure, not an errand", uncertain: false) : nil
        },
        Rule(id: "model-interview-scheduling", stage: .modelGuard) { i in
            (i.source == .model && i.category == "Recruiting" && !isMailThread(app: i.app, title: i.title) && showsInterviewScheduling(title: i.title, text: i.text))
                ? Decision(category: "Admin", reason: "Scheduling an interview is an errand", uncertain: false) : nil
        },
        Rule(id: "model-job-application", stage: .modelGuard) { i in
            guard WorkspaceTaxonomy.active.tagNames.contains("Recruiting"),
                  i.source == .model, i.category == "Admin" || i.category == "SWE",
                  showsJobApplication(title: i.title, text: i.category == "Admin" ? i.text : "") else { return nil }
            return Decision(category: "Recruiting", reason: "A job or internship application", uncertain: false)
        },
        // 12/4: an Apple Note "SWE Internship" (behavioral round, Anduril) switched Recruiting → SWE, and
        // a "SWE Tier List: Tech Company Rankings" page plus the user's own LinkedIn profile switched Leisure → SWE.
        Rule(id: "model-swe-career-page", stage: .modelGuard) { i in
            guard i.source == .model, isCodingCategoryName(i.category), !isCodeEditor(app: i.app),
                  showsCareerPage(title: i.title, text: i.text), !showsCodingProblem(title: i.title, text: i.text) else { return nil }
            return (WorkspaceTaxonomy.active.tagNames.contains("Recruiting") && supportsRecruiting(title: i.title, text: i.text))
                ? Decision(category: "Recruiting", reason: "A page about jobs or internships, not coding", uncertain: false)
                : Decision(category: nil, reason: "A page about software jobs or companies is not coding", uncertain: true)
        },
        // 12/7 (custom categories): LinkedIn profiles, a "2026 Grad … Job Market" YouTube video and Blind threads
        // were Coursework for 10+ min, auto-switching Leisure → Coursework; the SWE rule above never saw them.
        Rule(id: "model-study-career-page", stage: .modelGuard) { i in
            guard i.source == .model, let c = i.category, c != "SWE", c != "Recruiting", c != "Break", c != "Class",
                  !FocusCategories.isLife(c), !isCareerCategoryName(c), !isCodeEditor(app: i.app),
                  showsCareerTitle(i.title) || showsCareerTalk(normalized(String(i.title.prefix(240))) + "\n" + normalized(String(i.text.prefix(2400)))),
                  !showsCodingProblem(title: i.title, text: i.text) else { return nil }
            return (showsCareerTitle(i.title) && WorkspaceTaxonomy.active.tagNames.contains("Recruiting") && supportsRecruiting(title: i.title, text: i.text))
                ? Decision(category: "Recruiting", reason: "A page about jobs or careers, not study", uncertain: false)
                : Decision(category: nil, reason: "A page about jobs or careers is not \(c)", uncertain: true)
        },
        // 12/8 (custom categories): SNL sketches, a Senate-hearing clip, iPhone Duo reviews and a travel video were
        // Research (summaries copied from the recent task, "YouTube video about CPU caches"), auto-switching Leisure → Research 4×.
        Rule(id: "model-study-video-no-subject", stage: .modelGuard) { i in
            guard i.source != .learned, let c = i.category, c != "Recruiting", c != "Break", c != "Class",
                  !FocusCategories.isLife(c), isVideo(title: i.title), !isYouTubeHome(title: i.title),
                  !isTechnicalVideo(title: i.title, text: i.text), !videoNamesCategory(c, title: i.title) else { return nil }
            return Decision(category: nil, reason: "A video whose title names no \(c) subject is not \(c)", uncertain: true)
        },
        // 12/8: "How CPUs Run Functions" and "How Cache Works Inside a CPU" were Leisure for 6 min mid-study
        // and switched Research → Leisure; the same video was Research ten minutes later.
        Rule(id: "model-technical-video-not-leisure", stage: .modelGuard) { i in
            (i.source == .model && i.category == "Leisure" && isVideo(title: i.title) && !isEntertainmentVideo(title: i.title)
             && !isNewsVideo(title: i.title, text: i.text) && (showsProgrammingSubject(i.title) || supportsMLStudy(title: i.title, text: "")))
                ? Decision(category: nil, reason: "A programming or computer-systems video may be study; it needs a fresh label", uncertain: true) : nil
        },
        Rule(id: "model-interview-mail", stage: .modelGuard) { i in
            guard WorkspaceTaxonomy.active.tagNames.contains("Recruiting"),
                  i.source == .model, i.category == nil || i.category == "Admin" || i.category == "SWE",
                  isMailThread(app: i.app, title: i.title),
                  showsInterviewInvite(title: i.title, text: i.text) else { return nil }
            return Decision(category: "Recruiting", reason: "An interview or OA email", uncertain: false)
        },
        Rule(id: "model-no-task-apps", stage: .modelGuard) { i in
            guard i.source == .model else { return nil }
            let app = normalized(i.app)
            if app == "finder" { return Decision(category: nil, reason: "A Finder folder lists files; it does not show the task", uncertain: true) }
            if app == "reminders" { return Decision(category: nil, reason: "A to-do list names tasks; it does not show which one you're doing", uncertain: true) }
            if app == "calendar" { return Decision(category: nil, reason: "A calendar shows plans; it does not show what you're doing", uncertain: true) }
            if isVideoCall(app: i.app) { return Decision(category: nil, reason: "A call window does not show what the call is about", uncertain: true) }
            if ["screen sharing", "activity monitor", "system settings", "system preferences", "find my"].contains(app) {
                return Decision(category: nil, reason: "Someone else's screen or a system utility does not show your task", uncertain: true)
            }
            return nil
        },
        Rule(id: "model-swe-slides", stage: .modelGuard) { i in
            (i.source == .model && isCodingCategoryName(i.category) && isSlideEditor(app: i.app, title: i.title))
                ? Decision(category: nil, reason: "Editing slides is not coding", uncertain: true) : nil
        },
        Rule(id: "model-swe-reading-about-programming", stage: .modelGuard) { i in
            guard i.source == .model, isCodingCategoryName(i.category), browsers.contains(normalized(i.app)),
                  isVideo(title: i.title) ? !showsProgrammingSubject(i.title) : showsResearchWriteup(title: i.title, text: i.text) else { return nil }
            return Decision(category: nil, reason: "Reading or watching something about programming is not coding", uncertain: true)
        },
        Rule(id: "model-swe-editor-source-file", stage: .modelGuard) { i in
            (i.source == .model && isCodingCategoryName(i.category) && isCodeEditor(app: i.app)
             && !editsSourceFile(title: i.title) && !isCodeWorkspaceOrAssignment(title: i.title, text: i.text))
                ? Decision(category: nil, reason: "A code editor without a source file open does not show coding", uncertain: true) : nil
        },
        Rule(id: "model-math-language-course", stage: .modelGuard) { i in
            (i.source == .model && i.category == "Math" && isLanguageCourse(title: i.title) && !showsMathWork(i.text))
                ? Decision(category: nil, reason: "A language course or test is not math", uncertain: true) : nil
        },
        Rule(id: "model-mail-not-study", stage: .modelGuard) { i in
            guard i.source == .model, let c = i.category, !["Admin", "Recruiting", "Leisure", "Social"].contains(c),
                  isMailThread(app: i.app, title: i.title) else { return nil }
            return Decision(category: nil, reason: "An email mentioning a subject is not work on it", uncertain: true)
        },
        Rule(id: "model-math-chat-evidence", stage: .modelGuard) { i in
            (i.source == .model && i.category == "Math" && isAssistantApp(i.app) && !showsMathSubject(title: i.title, text: i.text))
                ? Decision(category: nil, reason: "A chat with no math in it is not math", uncertain: true) : nil
        },
        Rule(id: "model-math-web-evidence", stage: .modelGuard) { i in
            (i.source == .model && i.category == "Math" && browsers.contains(normalized(i.app))
             && !normalized(i.title).contains(".pdf") && !showsMathSubject(title: i.title, text: i.text))
                ? Decision(category: nil, reason: "A web page with no math on it is not math", uncertain: true) : nil
        },
        Rule(id: "model-math-science-magazine", stage: .modelGuard) { i in
            guard i.source == .model, i.category == "Math",
                  showsMaterialCuriosity(title: i.title, text: i.text) || isScienceMagazine(title: i.title) else { return nil }
            return supportsEducationalReading(title: i.title, text: i.text)
                ? Decision(category: "Reading", reason: "An educational explainer, without mathematics or coursework", uncertain: false)
                : Decision(category: nil, reason: "Curiosity alone does not establish coursework or educational long-form reading", uncertain: true)
        },

        // Stage 4: Category evidence validators
        Rule(id: "nil-category", stage: .categoryEvidence) { i in
            i.category == nil ? Decision(category: nil, reason: "Not enough evidence to identify the task", uncertain: true) : nil
        },
        Rule(id: "recruiting-evidence", stage: .categoryEvidence) { i in
            (i.category == "Recruiting" && i.source == .model && !supportsRecruiting(title: i.title, text: i.text))
                ? Decision(category: nil, reason: "Recruiting needs something about jobs, applications or recruiters on screen", uncertain: true) : nil
        },
        // 12/6: a Claude chat "Quant vs SWE first-year comp" (pay, then debt) was Quant for 15 min over two
        // auto-switches, and its work thread carried Quant to a Jane Street blog post on SWE interviews.
        Rule(id: "quant-evidence", stage: .categoryEvidence) { i in
            guard i.category == "Quant", i.source == .model, !supportsQuantPractice(title: i.title, text: i.text) else { return nil }
            return (WorkspaceTaxonomy.active.tagNames.contains("Recruiting") && supportsRecruiting(title: i.title, text: i.text))
                ? Decision(category: "Recruiting", reason: "Talk about quant firms or pay is the job search, not quant practice", uncertain: false)
                : Decision(category: nil, reason: "Quant needs a probability, estimation or trading problem on screen", uncertain: true)
        },
        Rule(id: "leetcode-chat-evidence", stage: .categoryEvidence) { i in
            (i.category == FocusCategories.leetCode && i.source == .model && isAssistantApp(i.app) && !showsCodingProblem(title: i.title, text: i.text))
                ? Decision(category: nil, reason: "LeetCode in a chat needs a coding problem, algorithm or data structure on screen", uncertain: true) : nil
        },
        Rule(id: "leetcode-browser-evidence", stage: .categoryEvidence) { i in
            (i.category == FocusCategories.leetCode && i.source == .model && browsers.contains(normalized(i.app))
             && !isLeetCodePractice(title: i.title) && !isCodingPractice(title: i.title) && !showsCodingProblem(title: i.title, text: i.text))
                ? Decision(category: nil, reason: "LeetCode in a browser needs a coding problem, algorithm or practice site on screen", uncertain: true) : nil
        },
        Rule(id: "reading-search-or-evidence", stage: .categoryEvidence) { i in
            guard i.category == "Reading" else { return nil }
            if isSearchResults(title: i.title) {
                return Decision(category: nil, reason: "Search results are not long-form reading", uncertain: true)
            }
            if i.source == .model && !supportsEducationalReading(title: i.title, text: i.text) {
                return Decision(category: nil, reason: "Not enough evidence of an educational article, book, paper or substantial explainer", uncertain: true)
            }
            return nil
        },
        Rule(id: "ai-ml-evidence", stage: .categoryEvidence) { i in
            guard i.category == "AI" else { return nil }
            guard supportsMLStudy(title: i.title, text: i.text) else {
                let prefix = i.source == .learned ? "Earlier AI label needs fresh evidence. " : ""
                return Decision(category: nil,
                                reason: prefix + "AI means studying or researching ML/deep learning; an assistant or model integration alone is not evidence",
                                uncertain: true)
            }
            return Decision(category: "AI", reason: "Visible ML/deep-learning study or research material", uncertain: false)
        },
    ]

    public static func evaluateWithTrace(category: String?, app: String, title: String, text: String,
                                         source: Source = .model) -> (decision: Decision, ruleID: String?) {
        let input = EvalInput(category: category, app: app, title: title, text: text, source: source)
        for rule in rules {
            if let decision = rule.apply(input) {
                return (decision, rule.id)
            }
        }
        return (Decision(category: category, reason: "", uncertain: false), nil)
    }

    public static func evaluate(category: String?, app: String, title: String, text: String,
                                source: Source = .model) -> Decision {
        evaluateWithTrace(category: category, app: app, title: title, text: text, source: source).decision
    }

    public static func isEmptyAssistantScreen(app: String, title: String, text: String) -> Bool {
        let app = normalized(app)
        let title = normalized(title).components(separatedBy: " (").first ?? ""
        let assistant = ["chatgpt", "claude", "codex", "gemini", "antigravity"].contains { app.contains($0) }
        let generic = ["", app, "chatgpt", "claude", "codex", "gemini", "antigravity", "new chat", "new conversation", "untitled", "chat"].contains(title)
        guard assistant && generic else { return false }
        var content = normalized(String(text.prefix(2400)))
        // 10/23: ChatGPT's home ("What should we work on?") lists its own suggestions
        // ("Your 3231 PSET 6 deadlines…"); the model called that Admin mid-LeetCode.
        let home = ["what should we work on", "what's on your mind", "where should we begin", "ready when you are",
                    "how can i help you today"]
        if home.contains(where: content.contains) { return true }
        let boilerplate = ["what should we work on", "how can i help you", "how can i help", "ask anything",
                           "type a message", "send a message", "new chat", "start a new conversation", "new conversation", "start a conversation",
                           "search chats", "temporary chat", "chatgpt", "claude", "codex", "gemini", "antigravity"]
        for phrase in boilerplate { content = content.replacingOccurrences(of: phrase, with: " ") }
        let words = content.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.isEmpty || words.allSatisfy { ["chat", "work", "search", "tools", "message", "send", "today", "hello", "hi"].contains($0) }
    }

    public static func isFocusProjectWork(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        // ~/Code/focus-prep holds LeetCode starter files, not the app.
        let body = normalized(String(text.prefix(2400))).replacingOccurrences(of: "code/focus-prep", with: " ")
        // 10/18: "Logo ideas for Focus" / "Focus Logo Round 1" chats were SWE and drew six cards.
        let markers = ["focus app", "focus project", "focus tracker", "focus coach", "focus-coach", "focus-harness", "focuspad",
                       "focuscore", "screenwatcher.swift", "dashboardview.swift", "code/focus",
                       "focus.app", "focus-project", "magnus-em/focus",
                       "focus logo", "focus icon", "focus-logo", "logo ideas for focus", "logo for focus", "icon for focus"]
        if title == "focus" || markers.contains(where: { title.contains($0) }) { return true }
        // 11/24: Antigravity/Gemini runs with an empty window title (`""`), so Focus-repo
        // compound identifiers in OCR text must resolve to Admin even without a title or same-line verb.
        let unambiguous = ["focuscore", "focuspad", "focus.store", "focus-harness", "focus_briefing", "focus_log_prep_rep",
                           "screen-cloud-disagreements", "prompt-log.jsonl", "focus-app admin", "magnus-em/focus",
                           "code/focus/", "applications/focus.app"]
        if unambiguous.contains(where: body.contains) { return true }
        // 11/25: Antigravity heads each conversation with its workspace ("focus / Quant And ML Career
        // Roadmap"); without a Focus identifier on screen the model read those chats as Recruiting mid-LeetCode.
        let lines = body.components(separatedBy: "\n")
        // 11/27: a mock interview run inside a focus-workspace chat carried the header too.
        if showsProblemStatement(text) { return false }
        if body.contains("antigravity"),
           lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("focus / ") }) { return true }
        // 11/23: an agent window building Focus ("SessionContinuity.swift", "AwayPanel.swift",
        // "ScreenClassificationPolicy.swift" in its summary) was SWE and switched LeetCode → SWE.
        let identifiers = ["screenwatcher", "screenclassificationpolicy", "screencoach", "screenlabeler", "timermanager",
                           "sessionstore", "livetimercore", "dashboardview", "awaypanel", "focusstreak", "sessioncontinuity",
                           "focusactivitytracker", "livebriefing", "prepplanner", "prepstore", "promptlog", "daystory",
                           "prepnoteparser", "prepjournallogsheet", "autopilottoast", "prepview", "preptargets",
                           "prepcatalog", "prepcore", "localscreenclassifier", "cloudsyncmonitor", "recruitingpipeline",
                           "recruitingview", "strategiststore", "wakeupcardpanel", "settingsview", "daycalendarview",
                           "timerview", "readingcorrection", "focus-coach", "leetcode tracker", "install_ios.sh",
                           "deploy.sh", "sync.log", "screen-evidence"]
        if identifiers.filter(body.contains).count >= 2 { return true }
        let development = ["improve", "build", "implement", "redesign", "refactor", "debug", "develop", "review the codebase",
                           "install", "settings", "configure", "roadmap", "category", "work on", "working on",
                           "plan", "planning", "plugin", "feature", "tracker", "mcp",
                           "logo", "icon", "menu bar", "deploy", "commit"]
        // Marker and development word on one line: 10/23 a chat named "find focus app vision"
        // in ChatGPT's recents plus "What should we work on?" made three unrelated chats Admin.
        // A wrapped sentence counts as one line ("installing to" / "/Applications/Focus.app.").
        return lines.indices.contains { i in
            let line = i + 1 < lines.count ? lines[i] + " " + lines[i + 1] : lines[i]
            return markers.contains(where: line.contains) && development.contains(where: line.contains)
        }
    }

    private static let assistantBrands = ["chatgpt", "openai", "claude", "anthropic", "codex"]
    private static let assistantErrandMarks = ["billing", "account", "settings", "invoice", "api key", "usage", "receipt", "payment", "subscription"]

    /// HackerRank and CodeSignal are where interviews and their practice happen: 11/17 the user renamed an SWE
    /// block holding "2d array - ds | hackerrank" to LeetCode, and 11/18 a HackerRank mock interview pad
    /// ("Interview | Backend") auto-switched LeetCode → SWE twice during the interview prep sprint.
    public static func isLeetCodePractice(title: String, url: String? = nil) -> Bool {
        if let host = url.flatMap({ URL(string: $0)?.host?.lowercased() }),
           ["leetcode.com", "neetcode.io", "hackerrank.com", "codesignal.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
        let title = normalized(String(title.prefix(240)))
        if title == "focus-prep" || title.contains("— focus-prep") || title.contains("- focus-prep") || title.contains("| focus-prep") {
            return true
        }
        return ["leetcode", "neetcode", "hackerrank", "codesignal"].contains { title == $0 || title.hasSuffix("- " + $0) || title.hasSuffix("| " + $0) }
    }

    public static func isCodingPractice(title: String, url: String? = nil) -> Bool {
        let title = normalized(String(title.prefix(240)))
        let sites = ["leetcode", "neetcode", "codeforces", "atcoder"]
        if sites.contains(where: { title.hasSuffix("- \($0)") || title.hasSuffix("| \($0)") || title == $0 }) { return true }
        guard let host = url.flatMap({ URL(string: $0)?.host?.lowercased() }) else { return false }
        return sites.contains { host == "\($0).com" || host == "\($0).io" || host.hasSuffix(".\($0).com") || host == "\($0).jp" }
    }

    public static func showsJobApplication(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        let titleMarks = [".jobs", "careers", "job search", "job application", "internship", "resume", "cover letter",
                          "greenhouse", "lever.co", "workday", "handshake", "simplify jobs", "linkedin jobs"]
        if titleMarks.contains(where: title.contains) || containsWordBeginning("jobs", in: title) && !title.contains("steve jobs") {
            return true
        }
        guard !title.contains("inbox") else { return false }
        let body = normalized(String(text.prefix(2400)))
        let bodyMarks = ["job application", "internship", "greenhouse.io", "lever.co", "myworkdayjobs", "amazonjobs", "amazon.jobs",
                         "upload resume", "uploading resume", "upload your resume", "cover letter", "apply now",
                         "submit application", "applied to", "recruiter", "careers page"]
        return bodyMarks.filter(body.contains).count >= 2
    }

    public static func showsCareerPage(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        if title.hasSuffix("| linkedin") || title.hasSuffix("- linkedin") { return true }
        let titleMarks = ["tier list", "company ranking", "companies ranked", "best companies", "careers", "internship", "new grad"]
        if titleMarks.contains(where: title.contains) { return true }
        let page = title + "\n" + normalized(String(text.prefix(2400)))
        return page.contains("internship") || showsCareerTalk(page)
    }

    static func showsCareerTitle(_ raw: String) -> Bool {
        let title = normalized(String(raw.prefix(240)))
        if title.hasSuffix("| linkedin") || title.hasSuffix("- linkedin") || title.hasSuffix("linkedin") { return true }
        let marks = ["tier list", "company ranking", "companies ranked", "best companies", "careers", "internship", "new grad",
                     "job market", "hiring", "layoffs", "salary", "salaries", "levels.fyi", "glassdoor", "blind - anonymous",
                     "| tech industry", "offer negotiation"]
        return marks.contains(where: title.contains)
    }

    /// A user category that is itself about the job search ("Recruiting", "Job search", "Interview Prep").
    static func isCareerCategoryName(_ name: String) -> Bool {
        let n = name.lowercased()
        return ["recruit", "job", "career", "interview", "internship", "application", "networking"].contains(where: n.contains)
    }

    public static func showsInterviewInvite(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        guard !title.hasPrefix("inbox") else { return false }
        let page = title + "\n" + normalized(String(text.prefix(2400)))
        let strong = ["would like to zoom with you", "interview invitation", "coding interview",
                      "behavioral interview", "technical interview", "final round interview",
                      "onsite interview", "schedule your interview", "scheduling your next interview",
                      "invite you to interview", "moving forward to the next round", "online assessment"]
        if strong.contains(where: page.contains) { return true }
        let marks = ["interview", "recruiting team", "hiring team", "technical screen", "phone screen",
                     "final round", "superday", "onsite", "next steps", "availability", "modernloop",
                     "goodtime", "codesignal", "hackerrank", "zoom", "recruiter"]
        return marks.filter(page.contains).count >= 3
    }

    public static func showsInterviewScheduling(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        let body = normalized(String(text.prefix(2400)))
        let marks = ["modernloop", "goodtime", "calendly", "view availability", "submit availability", "your availability",
                     "scheduling your next interview", "schedule your interview", "times shown in", "select all ("]
        let found = marks.filter(body.contains).count
        return title.contains("availability") && found >= 1 || found >= 2
    }

    public static func supportsRecruiting(title: String, text: String) -> Bool {
        if showsJobApplication(title: title, text: text) { return true }
        // 12/7: a Claude chat "Anduril full-time offer negotiation" read no label, then Admin, for 10 min.
        let offerPage = normalized(String(title.prefix(240))) + " " + normalized(String(text.prefix(2400)))
        let offerMarks = ["offer negotiation", "negotiating the offer", "negotiate the offer", "full-time offer", "full time offer",
                          "return offer", "competing offer", "signing bonus", "sign-on bonus", "base salary", "total comp"]
        if offerMarks.contains(where: offerPage.contains) { return true }
        // 11/29: a ChatGPT chat on getting users for the user's own interview app ("Recruiting Discord",
        // "recruiting season" as channels) was Recruiting for 69 min across two auto-switches.
        if showsProductGrowth(title: title, text: text) { return false }
        let page = normalized(String(title.prefix(240))) + " " + normalized(String(text.prefix(2400)))
        let marks = ["linkedin", "handshake", "glassdoor", "levels.fyi", "recruit", "internship", "job posting", "job offer",
                     "offer letter", "hiring", "careers", "resume", "cover letter", "application status", "apply now",
                     "applied to", "networking", "coffee chat", "superday", "onsite interview", "phone screen"]
        return marks.contains(where: page.contains) || containsWordBeginning("jobs", in: page)
    }

    /// Quant interview practice on screen: a practice site, or probability/estimation/trading problem work.
    public static func supportsQuantPractice(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        let body = normalized(String(text.prefix(2400)))
        let titleMarks = ["quantguide", "zetamac", "probability", "brainteaser", "brain teaser", "expected value",
                          "green book", "heard on the street", "market making", "market-making", "mental math",
                          "stat 110", "puzzle", "dice", "coin flip", "martingale", "random walk", "fermi"]
        let career = showsCareerTalk(title + "\n" + body)
        if !career, titleMarks.contains(where: title.contains) { return true }
        let bodyMarks = ["probability", "expected value", "expectation", "brainteaser", "dice", "die roll", "coin flip",
                         "random variable", "variance", "martingale", "random walk", "bayes", "market making",
                         "fair value", "kelly", "optimal stopping", "mental math", "zetamac", "quantguide",
                         "black-scholes", "covariance", "estimator", "confidence interval", "binomial", "poisson",
                         "p(", "e[", "var("]
        let found = bodyMarks.filter(body.contains).count
        return found >= (career ? 5 : 3)
    }

    /// Growing a product (users, distribution, launch, pricing), not looking for a job.
    public static func showsProductGrowth(title: String, text: String) -> Bool {
        let page = normalized(String(title.prefix(240))) + "\n" + normalized(String(text.prefix(2400)))
        let marks = ["get users", "user acquisition", "acquiring users", "acquisition channel", "early adopters", "distribution",
                     "product hunt", "go-to-market", "marketing", "conversion", "retention", "word of mouth", "growth",
                     "launch", "competitor", "positioning", "pricing", "paying customers", "signups", "sign-ups", "seo",
                     "google ads", "upvotes", "landing page", "waitlist", "referral source", "users fast"]
        return marks.filter(page.contains).count >= 3
    }

    public static func isJournalApp(app: String, bundle: String = "") -> Bool {
        ["com.apple.journal", "com.bloombuilt.dayone-mac"].contains(bundle.lowercased())
            || ["journal", "day one"].contains(normalized(app))
    }

    public static func isPersonalMediaApp(app: String, bundle: String = "") -> Bool {
        let b = bundle.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if ["com.apple.photos", "com.apple.photobooth", "com.apple.music", "com.apple.tv",
            "com.apple.podcasts", "com.apple.news", "com.apple.chess", "com.spotify.client", "com.valvesoftware.steam"].contains(b) {
            return true
        }
        return ["photos", "photo booth", "music", "apple music", "tv", "apple tv",
                "podcasts", "news", "apple news", "spotify", "chess", "steam"].contains(normalized(app))
    }

    static func isCodingCategoryName(_ name: String?) -> Bool {
        guard let name else { return false }
        let n = name.lowercased()
        return n == "swe" || n == "coding"
    }

    public static func isSocialFeed(title: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        return ["• threads", "• instagram", "instagram photos", "tiktok", "facebook"].contains { title.contains($0) }
            || title == "facebook" || title.hasSuffix(" - facebook") || title.hasSuffix(" | facebook")
            || title.hasSuffix("instagram") || title.hasSuffix(" / x")
            || title == "reddit" || title.hasSuffix(" - reddit") || title.hasSuffix(" | reddit")
            || title.hasPrefix("r/") || title.contains(" : r/")
            || title.hasSuffix("— bluesky") || title.hasSuffix("- bluesky")
            || title == "twitch" || title.hasSuffix("- twitch")
            || title == "netflix" || title.hasSuffix("- netflix")
            || title.contains("#shorts") || title.hasPrefix("shorts - youtube")
            // 11/4: the LinkedIn home feed was Admin for 4 min and drew a card over Leisure (kept).
            || title.range(of: #"(^|\) )feed \| linkedin$"#, options: .regularExpression) != nil
            // 11/22: Hacker News and its threads were Math from a Riemann hypothesis headline.
            || title == "hacker news" || title.hasSuffix("| hacker news")
    }

    /// A blog post or paper presenting someone's results, not course material.
    static func showsResearchWriteup(title: String, text: String) -> Bool {
        let content = normalized(String(title.prefix(240)) + "\n" + String(text.prefix(2400)))
        let coursework = ["assignment", "homework", "problem set", "pset", "syllabus", "lecture", "due date", "gradescope",
                          "canvas", "cpsc", "lab "]
        guard !coursework.contains(where: content.contains) else { return false }
        let marks = ["et al", "tl;dr", "authors", "we define", "we propose", "we show", "we test", "we find", "we ask",
                     "in this paper", "in this post", "our results", "our experiments", "abstract", "limitations",
                     "related work", "arxiv"]
        return marks.filter(content.contains).count >= 2
    }

    private static func showsProgrammingSubject(_ title: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        if ["c++", "c#", "x86", "system design", "data structure", "web dev", "system call", "file system", "operating system"].contains(where: title.contains) { return true }
        return ["program", "code", "coding", "coder", "software", "python", "java", "typescript", "rust", "golang", "swift",
                "compiler", "assembly", "algorithm", "linux", "unix", "kernel", "git", "debug", "api",
                "backend", "frontend", "computer", "cs50", "database", "sql", "leetcode", "pointer", "malloc", "thread",
                "concurren", "memory", "cache", "cpu", "descriptor", "syscall", "process", "shell", "socket", "ipc",
                "filesystem", "bash", "terminal", "vim", "devops", "docker", "react", "tutorial", "engineer"]
            .contains { containsWordBeginning($0, in: title) }
    }

    public static func isMailThread(app: String, title: String, url: String? = nil) -> Bool {
        let title = normalized(String(title.prefix(240)))
        if let host = TrackingRuleSet.normalizedHost(from: url) {
            if ["mail.google.com", "outlook.live.com", "outlook.office.com", "outlook.office365.com",
                "mail.yahoo.com", "app.fastmail.com", "mail.proton.me", "superhuman.com",
                "icloud.com", "bmail.berkeley.edu"].contains(host) {
                if host == "icloud.com" {
                    return url?.lowercased().contains("/mail") == true || title.contains("mail")
                }
                return true
            }
        }
        return ["mail", "outlook", "spark", "superhuman", "mimestream", "airmail", "thunderbird"].contains(normalized(app))
            || ["- gmail", "university mail", "- outlook", "- mail", "- berkeley mail", "bmail", "- fastmail",
                "- proton mail", "- yahoo mail", "- icloud mail"].contains(where: title.hasSuffix)
            || title.contains("yale.edu - yale university")
            || title.contains("berkeley.edu - ")
            || title.contains("gmail.com - gmail")
    }

    private static func isLanguageCourse(title: String) -> Bool {
        let words = Set(normalized(String(title.prefix(240))).components(separatedBy: CharacterSet.alphanumerics.inverted))
        return ["german", "french", "spanish", "italian", "chinese", "mandarin", "japanese", "korean", "latin",
                "portuguese", "russian", "arabic", "hebrew", "greek", "gman", "fren", "span"].contains(where: words.contains)
    }

    private static func showsMathWork(_ text: String) -> Bool {
        let body = normalized(String(text.prefix(2400)))
        let marks = ["theorem", "proof", "equation", "integral", "derivative", "matrix", "lemma", "solve for", "∑", "∫", "≤", "≥"]
        return marks.filter(body.contains).count >= 2
    }

    public static func showsScienceSubject(title: String, text: String = "") -> Bool {
        let content = normalized(String(title.prefix(240)) + "\n" + String(text.prefix(1200)))
        let marks = [
            "quantum", "hamiltonian", "schrodinger", "wavefunction", "wave function", "eigenstate",
            "perturbation theory", "hartree", "fock", "density functional", "coupled cluster", "ccsd",
            "molecular orbital", "spectroscopy", "statistical mechanics", "stat mech", "partition function",
            "boltzmann", "thermodynamics", "chemical kinetics", "hilbert space", "commutator", "bra-ket",
            "dirac notation", "angular momentum", "spin-orbit", "feynman", "path integral", "lagrangian",
            "electrodynamics", "physical chemistry", "theoretical chemistry", "quantum chemistry",
            "quantum mechanics", "pyscf", "q-chem", "sakurai", "griffiths", "mcquarrie", "szabo",
            "mit ocw", "mit 8.04", "mit 8.05", "mit 5.61", "chem 220", "chem 221", "physics 221",
            "molecular dynamics", "monte carlo", "second quantization", "born-oppenheimer", "slater determinant"
        ]
        if marks.contains(where: { content.contains($0) }) { return true }
        let lectureMarks = ["lecture ", "derivation", "recitation", "seminar", "colloquium", "problem session"]
        let stemWords = ["physics", "chemistry", "chemical", "molecule", "molecular", "atomic", "electron",
                         "orbital", "entropy", "enthalpy", "gibbs", "operator", "potential", "scattering", "dft"]
        return lectureMarks.contains(where: { content.contains($0) })
            && stemWords.contains(where: { containsWordBeginning($0, in: content) })
    }

    public static func isNewsVideo(title: String, text: String = "") -> Bool {
        guard isVideo(title: title), !isYouTubeHome(title: title) else { return false }
        let t = normalized(String(title.prefix(240)))
        let body = normalized(String(text.prefix(1200)))
        let channels = [
            "cnn", "msnbc", "fox news", "bbc news", "cnbc", "bloomberg television", "bloomberg news",
            "nbc news", "abc news", "cbs news", "pbs newshour", "sky news", "al jazeera", "npr",
            "the daily show", "last week tonight", "breaking points", "democracy now",
            "wall street journal", "new york times", "washington post", "associated press", "reuters",
        ]
        if channels.contains(where: { c in
            t.contains(" | \(c)") || t.contains(" - \(c)") || t.hasPrefix("\(c):") || t.hasPrefix("\(c) ")
                || body.contains("\n\(c)\n") || body.contains("\(c) verified")
        }) {
            return true
        }
        if t.contains("breaking news") || t.contains("live news") || t.contains("evening news") || t.contains("world news tonight") {
            return true
        }
        return false
    }

    public static func isTechnicalVideo(title: String, text: String = "") -> Bool {
        guard isVideo(title: title), !isYouTubeHome(title: title), !isNewsVideo(title: title, text: text) else { return false }
        if isEntertainmentVideo(title: title) { return false }
        return showsProgrammingSubject(title) || supportsMLStudy(title: title, text: "")
            || showsMathSubject(title: title, text: "")
            || showsScienceSubject(title: title, text: text)
    }

    static func isEntertainmentVideo(title: String) -> Bool {
        guard isVideo(title: title) else { return false }
        let t = normalized(String(title.prefix(240)))
        return isComedyShow(title: title)
            || ["movie trailer", "i told my ai job interviewer", "caught with", "bodycam", "vlog", "prank", "podcast"]
                .contains(where: t.contains)
    }

    static func isComedyShow(title: String) -> Bool {
        let t = normalized(String(title.prefix(240)))
        if ["saturday night live", "comedy", "late night with", "the tonight show", "jimmy kimmel", "late show with",
            "weekend update", "cold open"].contains(where: t.contains) { return true }
        return t.range(of: #"(?:^|[\s(|\-])snl(?:$|[\s)|\-])"#, options: .regularExpression) != nil
    }

    /// A custom category can be about anything (guitar, cooking); a video whose title names it or one of its subjects fits.
    static func videoNamesCategory(_ category: String, title: String) -> Bool {
        let t = normalized(String(title.prefix(240)))
        var subjects = [normalized(category)]
        if let def = WorkspaceTaxonomy.active.definition(for: category) {
            subjects += def.appPriors.map(normalized).filter { $0.count >= 4 && !$0.contains(".") && !$0.contains(" ") }
        }
        return subjects.contains { $0.count >= 3 && containsWordBeginning($0, in: t) }
    }

    public static func isVideo(title: String) -> Bool {
        let title = normalized(String(title.prefix(240))).trimmingCharacters(in: CharacterSet.alphanumerics.union(.punctuationCharacters).inverted)
        return title.hasSuffix("- youtube") || isYouTubeHome(title: title)
    }

    public static func isYouTubeHome(title: String) -> Bool {
        let title = normalized(String(title.prefix(240))).trimmingCharacters(in: CharacterSet.alphanumerics.union(.punctuationCharacters).inverted)
        return title.range(of: #"^(\(\d+\+?\) )?youtube$"#, options: .regularExpression) != nil
    }

    // 10/21: career questions in an ML paper chat ("what research would Meta Superintelligence Labs
    // find most employable", "ML research pay outlook") were AI and drew six cards; all kept Leisure.
    private static func showsCareerTalk(_ page: String) -> Bool {
        // 11/26: a Claude research report on Summer 2027 internships was AI for 5 min (LeetCode → AI, then
        // Admin) from the sidebar's "Metalearning" / "DeltaNet … CPSC 7770" chat names.
        let marks = ["employable", "hiring", "levels.fyi", "new-grad", "new grad", "salary", "salaries", "compensation",
                     "job offer", "full-time offer", "recruiter", "pay outlook", "total comp", "interview loop",
                     "internship", "résumé", "resume", "referral", "final round", "warm intro"]
        return marks.filter(page.contains).count >= 2
    }

    // 11/11: Yale Course Search and a ChatGPT chat "Recommend Yale Classes" were AI for 40 min from the
    // deep-learning courses listed on them while Admin and Meals ran; picking courses is an errand, not study.
    static func showsCoursePlanning(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        if ["course search", "search yale courses", "courses.yale", "course selection", "course registration",
            "course planning", "class schedule", "which classes", "which courses"].contains(where: title.contains) { return true }
        if title.range(of: #"\b(?:recommend|choos|pick|plan|select)\w* (?:\w+ )?(?:classes|courses)\b"#, options: .regularExpression) != nil {
            return true
        }
        let body = normalized(String(text.prefix(2400)))
        let marks = ["course search", "registration", "add to worksheet", "worksheet", "prerequisite", "enroll",
                     "next semester", "spring 2027", "fall 2027", "which classes", "which courses", "course load",
                     "credits", "shopping period", "add/drop"]
        return marks.filter(body.contains).count >= 2
    }

    /// Grok fills only blank or unsure labels; it doesn't get to call a search page reading or journaling.
    public static func cloudLabelFits(category: String, app: String, title: String, text: String = "") -> Bool {
        if isPersonalMediaApp(app: app), category != "Leisure" { return false }
        if ["Reading", "Journaling"].contains(category), isSearchResults(title: title) { return false }
        if category == "Reading", isVideo(title: title) { return false }
        if category == "Admin", showsProblemStatement(text) { return false }
        if category == "Quant", !supportsQuantPractice(title: title, text: text) { return false }
        return true
    }

    static func searchNamesCodingSubject(_ title: String) -> Bool {
        let query = normalized(String(title.prefix(240)))
        if showsProgrammingSubject(query) || showsCodingProblem(title: query, text: "") { return true }
        return ["queue", "deque", "stack", "ring buffer", "circular buffer", "array", "heap", "hash table", "hashing",
                "bst", "recursion", "big o", "bitmask", "bit manipulation", "matrix traversal"]
            .contains { query.range(of: #"\b"# + NSRegularExpression.escapedPattern(for: $0), options: .regularExpression) != nil }
    }

    public static func isSearchResults(title: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        return ["- google search", "- bing", "at duckduckgo", "- search", "- perplexity"].contains { title.hasSuffix($0) }
    }

    /// Windows the model may describe but that never show the task (a calendar's plans, a folder,
    /// a list, a call, a system utility, an empty tab): no label, and no part of the recent-task context.
    public static func showsNoTask(app: String, title: String) -> Bool {
        ["calendar", "finder", "reminders", "screen sharing", "activity monitor", "system settings",
         "system preferences", "find my"].contains(normalized(app))
            || isVideoCall(app: app) || isPlaceholderPage(app: app, title: title)
    }

    /// An assistant window that names no conversation: its text is the sidebar, home or settings.
    public static func isGenericAssistantWindow(app: String, title: String) -> Bool {
        let app = normalized(app), title = normalized(title).trimmingCharacters(in: .whitespaces)
        if isAssistantApp(app) {
            return ["", app, "chatgpt", "claude", "codex", "gemini", "antigravity", "new chat", "new conversation", "untitled"].contains(title)
        }
        guard browsers.contains(app) else { return false }
        return title.range(of: #"^(?:(?:new (?:chat|session|conversation)|settings|untitled)\s*[-|–—]\s*)?(?:claude|chatgpt|gemini|google gemini|perplexity)$"#,
                           options: .regularExpression) != nil
    }

    public static func isAssistantApp(_ app: String) -> Bool {
        let app = normalized(app)
        return ["chatgpt", "claude", "codex", "gemini", "antigravity"].contains { app.contains($0) }
    }

    /// A coding-interview problem in an editor or assistant chat: the usual algorithm marks,
    /// or a problem statement ("Return the smallest r such that…", "Return an order…").
    public static func showsInterviewProblem(app: String, title: String, text: String) -> Bool {
        // 11/28: a Google AI Mode search on defaultdict for a union-find parent map switched LeetCode → SWE.
        guard isCodeEditor(app: app) || isAssistantApp(app) || isSearchResults(title: title) else { return false }
        if showsCodingProblem(title: title, text: text) || showsProblemStatement(text) { return true }
        return normalized(String(text.prefix(2400))).range(of: #"\b(?:bisect|heappush|heappop|deque)\b"#, options: .regularExpression) != nil
    }

    /// The statement of a coding problem ("Return the minimum radius…", `list[int]`, Example 1:), stricter than
    /// `showsCodingProblem`, whose marks (leetcode, graph, complexity) also fill chats about building Focus's prep tools.
    public static func showsProblemStatement(_ text: String) -> Bool {
        let content = normalized(String(text.prefix(4000)))
        if ["list[int]", "class solution", "example 1:", "constraints:"].contains(where: content.contains) { return true }
        return content.range(of: #"\breturn (?:the|an?) (?:smallest|largest|minimum|maximum|min|max|number|length|size|count|shortest|longest|order|index|indices|sum|cheapest|fewest|most|least)\b"#,
                             options: .regularExpression) != nil
    }

    private static func showsCodingProblem(title: String, text: String) -> Bool {
        let content = normalized(String(title.prefix(240)) + "\n" + String(text.prefix(2400)))
        // No "interview": ChatGPT's recents ("Review recent interview prep…") sit beside every chat.
        let marks = ["leetcode", "neetcode", "class solution", "example 1", "constraints:", "complexity", "o(n", "o(log", "o(1)",
                     "min heap", "max heap", "min-heap", "max-heap", "binary heap", "heapq", "heapify", "two pointer",
                     "sliding window", "dynamic programming", "binary search", "hash map", "hashmap", "linked list", "binary tree",
                     "bfs", "dfs", "topological", "backtracking", "memoization", "subarray", "substring", "nums", "prefix sum",
                     "monotonic", "union find", "union-find", "trie", "dijkstra", "greedy", "graph", "adjacency", "indegree",
                     "order book"]
        return marks.contains { content.range(of: #"\b"# + NSRegularExpression.escapedPattern(for: $0), options: .regularExpression) != nil }
    }

    private static func showsMathSubject(title: String, text: String) -> Bool {
        let content = normalized(String(title.prefix(240)) + "\n" + String(text.prefix(2400)))
        let words = ["math", "proof", "prove", "theorem", "lemma", "equation", "induction", "integral", "derivative",
                     "matrix", "matrices", "probability", "modulo", "permutation", "combinator", "bijection", "injective",
                     "surjective", "calculus", "algebra", "geometry", "vector", "eigen", "polynomial", "recurrence",
                     "graph theory", "vertices", "logarithm", "exponent", "factorial", "binomial", "expected value",
                     "variance", "set theory", "subset", "relation", "congruen", "prime", "divisib", "formula", "how many",
                     "count", "pset", "problem set", "homework", "exercise", "midterm", "exam", "math 244", "discrete"]
        if words.contains(where: { containsWordBeginning($0, in: content) }) { return true }
        if ["∑", "∫", "≤", "≥", "≠", "∈", "⊆", "∀", "∃", "√", "π", "²"].contains(where: content.contains) { return true }
        return content.range(of: #"\d\s*[-+*/^=<>]\s*\d|\b[a-z]\s*[=<>]\s*\d|\b[a-z]\s*\^\s*\d"#, options: .regularExpression) != nil
    }

    public static func isVideoCall(app: String) -> Bool {
        ["zoom", "zoom.us", "zoom workplace", "facetime", "microsoft teams", "webex"].contains(normalized(app))
    }

    public static func isSlideEditor(app: String, title: String) -> Bool {
        ["keynote", "microsoft powerpoint"].contains(normalized(app))
            || browsers.contains(normalized(app)) && normalized(title).hasSuffix("- google slides")
    }

    public static func isCodeEditor(app: String) -> Bool {
        ["code", "visual studio code", "cursor", "zed", "sublime text", "windsurf", "nova", "bbedit"].contains(normalized(app))
    }

    /// Editors title windows "file — workspace"; a bare workspace, the app name or a
    /// prose document (notes, a paper, a review) is not source code.
    public static func editsSourceFile(title: String) -> Bool {
        let file = normalized(title).components(separatedBy: " — ").first?
            .trimmingCharacters(in: CharacterSet(charactersIn: "● ").union(.whitespaces)) ?? ""
        if ["makefile", "dockerfile", "cmakelists.txt", "cargo.toml", "package.swift", "pyproject.toml", "package.json"].contains(file) {
            return true
        }
        guard let dot = file.lastIndex(of: "."), dot != file.startIndex else { return false }
        let ext = String(file[file.index(after: dot)...])
        guard !ext.isEmpty, ext.count <= 6, ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return !["md", "markdown", "txt", "rtf", "pdf", "docx", "doc", "tex", "bib", "csv", "log"].contains(ext)
    }

    /// A remote SSH workspace or course PSet / engineering repo open in a code editor
    /// (e.g. `README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]` or `08_PSet_Shell [SSH: ...]`).
    /// Keeps standalone prose docs (`von_oswald_review.md — Presentation`, `● notes.txt — hw`) excluded.
    public static func isCodeWorkspaceOrAssignment(title: String, text: String = "") -> Bool {
        let t = normalized(String(title.prefix(240)))
        if t.contains("[ssh:") || t.contains("[wsl:") || t.contains("[dev container:") || t.contains("[codespaces:") {
            return true
        }
        if t.range(of: #"(?:\d{1,2}_pset|pset[_ -]?\d|monorepo|xv6|minishell|mini-shell)"#, options: .regularExpression) != nil {
            return true
        }
        let parts = t.components(separatedBy: " — ")
        if parts.count >= 2, parts[0].hasPrefix("readme") {
            let ws = parts[1]
            if ws.contains("pset") || ws.contains("lab") || ws.contains("shell") || ws.contains("repo") || ws.contains("systems") {
                return true
            }
            let body = normalized(String(text.prefix(1200)))
            let codeMarks = ["makefile", "gcc", "clang", "fork(", "exec(", "ulimit", "git status", "git pull", "cargo ", "pytest", "npm "]
            if codeMarks.filter(body.contains).count >= 2 { return true }
        }
        return false
    }

    /// Course problem-set repo or editor workspace that must not be mislabeled `Admin`.
    public static func isCourseworkCodeAssignment(title: String, text: String) -> Bool {
        let t = normalized(String(title.prefix(240)))
        if isCodeWorkspaceOrAssignment(title: title, text: text) { return true }
        if t.contains("monorepo") && t.contains("pset") { return true }
        if t.range(of: #"\b\d{1,2}_pset_[a-z0-9_]+\b"#, options: .regularExpression) != nil { return true }
        let body = normalized(String(text.prefix(1400)))
        let psetMarks = ["pset", "problem set", "rubric", "starter code", "fork()", "makefile", "part0", "part2", "zoo.cs."]
        return psetMarks.filter(body.contains).count >= 3 && (t.contains("github") || t.contains("pset") || t.contains("ssh:"))
    }

    private static let browsers = ["google chrome", "safari", "arc", "firefox", "microsoft edge", "brave browser", "chromium"]

    public static func isPlaceholderPage(app: String, title: String) -> Bool {
        guard browsers.contains(normalized(app)) else { return false }
        let title = normalized(title).trimmingCharacters(in: .whitespaces)
        if ["", "new tab", "new incognito tab", "new private tab", "start page", "untitled", "blocked · focus"].contains(title) { return true }
        // 10/18: Canvas and Yale CAS sign-in pages were Admin and drew a card on the way to coursework.
        // 10/26: an inflight Wi-Fi portal's "Rewarded ad" and card offer were Leisure mid-LeetCode.
        // 11/30: JetBlue's Fly-Fi ad gate ("Adunit", or its bare flyfi.com URL before the title loads) was 4 min of Leisure mid-LeetCode.
        if ["rewarded ad", "adunit", "ad unit"].contains(title)
            || ["inflight", "in-flight", "captive portal", "wi-fi login", "wifi login", "flyfi.com", "deltawifi.com", "unitedwifi.com", "gogoinflight", "viasat.com/inflight"].contains(where: title.contains) {
            return true
        }
        return title.range(of: #"^(?:log ?in|sign ?in|central authentication service)(?:$|\s*[-|:·])"#, options: .regularExpression) != nil
            || title.hasSuffix("- sign in") || title.hasSuffix("| sign in")
    }

    /// 10/29: Gradescope's login and school picker, titled just "Gradescope", was Admin mid-Math.
    public static func isSignInForm(app: String, title: String, text: String) -> Bool {
        guard browsers.contains(normalized(app)), normalized(title).count <= 30 else { return false }
        let body = normalized(String(text.prefix(2400)))
        let marks = ["forgot your password", "forgot password", "remember me", "log in with", "sign in with",
                     "select your school", "school credentials", "single sign-on", "don't have an account", "keep me signed in"]
        return marks.filter(body.contains).count >= 2
    }

    public static func isShopping(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        let body = normalized(String(text.prefix(2400)))
        let errands = ["your orders", "order details", "order number", "your order", "return", "refund", "track package",
                       "invoice", "billing", "your account", "subscription"]
        if errands.contains(where: title.contains) { return false }
        let sites = ["amazon.com", "ebay.com", "walmart.com", "target.com", "bestbuy.com", "best buy", "etsy", "shopping cart", "shop online"]
        if sites.contains(where: title.contains) { return true }
        let bodyErrands = ["your orders", "order details", "order number", "return label", "start a return", "return or replace",
                           "refund", "track package", "invoice", "billing"]
        guard !bodyErrands.contains(where: body.contains) else { return false }
        let marks = ["add to cart", "buy now", "customer reviews", "customers liked", "in stock", "free delivery", "free shipping",
                     "before buying", "worth buying", "should i buy", "which one to buy", "best competitors", "cheaper", "costs about"]
        return marks.filter(body.contains).count >= 2
    }

    public static func isScienceMagazine(title: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        return ["quanta magazine", "scientific american", "new scientist", "nautilus", "aeon", "wired", "the atlantic",
                "new yorker", "popular science", "smithsonian magazine"].contains { title.hasSuffix($0) }
    }

    public static func isNewspaper(title: String, url: String? = nil) -> Bool {
        if let host = TrackingRuleSet.normalizedHost(from: url) {
            let newsHosts = [
                "nytimes.com", "wsj.com", "washingtonpost.com", "theguardian.com", "bbc.com", "bbc.co.uk",
                "cnn.com", "reuters.com", "apnews.com", "bloomberg.com", "economist.com", "ft.com",
                "politico.com", "axios.com", "vox.com", "slate.com", "msnbc.com", "cnbc.com", "npr.org",
                "pbs.org", "aljazeera.com", "sky.com", "thehill.com", "thedailybeast.com",
                "businessinsider.com", "forbes.com", "huffpost.com",
                "theverge.com", "techcrunch.com", "nypost.com", "latimes.com", "usatoday.com",
                "nbcnews.com", "abcnews.go.com", "cbsnews.com", "foxnews.com", "espn.com", "bleacherreport.com",
                "sfgate.com", "sfchronicle.com", "dailycal.org",
                "news.google.com", "news.yahoo.com", "drudgereport.com",
            ]
            if newsHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
                return true
            }
        }
        let title = normalized(String(title.prefix(240)))
        if title.hasPrefix("opinion |") || title.hasPrefix("opinion:") { return true }
        let papers = ["the new york times", "nytimes.com", "the washington post", "the wall street journal", "wsj",
                      "the guardian", "bbc news", "bbc", "cnn", "reuters", "bloomberg", "politico", "axios", "financial times",
                      "the economist", "los angeles times", "usa today", "nbc news", "abc news", "cbs news", "fox news", "ap news",
                      "msnbc", "cnbc", "npr", "pbs newshour", "al jazeera", "sky news", "the hill", "business insider",
                      "sfgate", "san francisco chronicle", "the daily californian",
                      "the verge", "techcrunch", "vox", "slate", "espn", "the new york post",
                      "yale daily news", "google news"]
        // 11/23: WSJ's front page, Chrome-cut to "The Wall Street Journal - Brea…mic News…", was Reading.
        return papers.contains { title == $0 || title.hasSuffix(" - \($0)") || title.hasSuffix(" | \($0)") || title.hasSuffix(" — \($0)")
            || title.hasPrefix("\($0) - ") || title.hasPrefix("\($0) | ") }
    }

    public static func readingAlternative(title: String) -> String? {
        let title = normalized(String(title.prefix(240)))
        if ["pay bill", "bill payment", "tax form", "account settings", "appointment booking", "course registration"].contains(where: title.contains) {
            return "Admin"
        }
        if isSocialFeed(title: title)
            || ["breaking news", "latest news", "top stories", "hacker news", "shopping cart", "shop online", "amazon.com", "ebay.com"].contains(where: title.contains)
            || title.hasSuffix(" - reddit") || title.hasSuffix(" | reddit") || title.hasPrefix("r/")
            // 11/1: an NYT opinion piece was Reading while Admin ran; newspapers are news, not study.
            || isNewspaper(title: title)
            // 10/29: Quanta's front page, "Science and Math News | Quanta Magazine", was Reading.
            || title.range(of: #"^[^|–—:]{0,40}\bnews\s*[|–—:-]"#, options: .regularExpression) != nil
            || title.range(of: #"^(?:news|home feed|for you|shopping|forums?)(?:$|\s*[-|:])"#, options: .regularExpression) != nil {
            return "Leisure"
        }
        return nil
    }

    public static func supportsEducationalReading(title: String, text: String) -> Bool {
        guard readingAlternative(title: title) == nil else { return false }
        let title = normalized(String(title.prefix(240)))
        let body = normalized(String(text.prefix(2400)))
        let explicit = ["textbook", "documentation", "tutorial", "beginner's guide", "beginners guide",
                        "introduction to", "explainer", "lecture notes", "understanding "]
        if explicit.contains(where: title.contains) { return true }
        let form = ["article", "essay", "chapter", "book", "paper", "journal", "read online", "epub"]
        let subject = ["learn", "explain", "concept", "history", "science", "psychology", "philosophy",
                       "economics", "biology", "physics", "engineering", "mathematics", "research", "evidence"]
        let content = title + "\n" + body
        if form.contains(where: { containsWordBeginning($0, in: content) }),
           subject.contains(where: { containsWordBeginning($0, in: content) }) { return true }
        let explanations = ["because ", "for example", "in other words", "defined as", "refers to", "means that"]
        return body.count >= 800 && explanations.filter(body.contains).count >= 2
    }

    private static func showsMaterialCuriosity(title: String, text: String) -> Bool {
        let content = normalized(String(title.prefix(240)) + "\n" + String(text.prefix(2400)))
        guard content.contains("sauna"), ["wool", "insulation", "hat", "material"].contains(where: { content.contains($0) }) else { return false }
        guard !["math", "equation", "proof", "calculus", "derive", "assignment", "homework", "course", "lecture"].contains(where: { containsWordBeginning($0, in: content) }) else { return false }
        return ["what", "why", "explain", "curious"].contains { containsWordBeginning($0, in: content) }
    }

    public static func supportsMLStudy(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        let body = normalized(String(text.prefix(2400))).components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
        let domains = ["machine learning", "deep learning", "neural network", "backpropagation", "transformer",
                       "gradient descent", "self attention", "self-attention", "transformer architecture",
                       "convolutional network", "reinforcement learning", "loss function", "language model training",
                       "diffusion model", "variational autoencoder", "generative adversarial network",
                       "support vector machine", "random forest", "supervised learning", "unsupervised learning",
                       "attention mechanism", "large language model", "representation learning", "contrastive learning",
                       "recurrent neural network", "policy gradient", "q-learning", "stochastic gradient",
                       "in-context learning", "meta-learning", "metalearning", "linear attention", "linear-attention", "pretraining",
                       "chain-of-thought", "chain of thought", "latent reasoning", "interpretability", "mech interp",
                       "hidden states", "scaling law", "rlhf", "fine-tuning", "next-token prediction", "scalable oversight",
                       "sequence model", "state space model", "few-shot learning", "catastrophic forgetting",
                       "multilayer perceptron", "weights and biases", "deltanet", "delta rule", "delta-rule",
                       "fast weight", "fast-weight", "kv cache", "mixture of experts", "mixture-of-experts"]
        let study = ["learn", "study", "research", "paper", "lecture", "tutorial", "derive", "derivation",
                     "explain", "understand", "notes", "course", "experiment", "implement", "train", "introduction"]
        let meta = ["focus app", "focuscore", "screen tracking", "screen watcher", "screenwatcher",
                    "activity tracking", "activity classifier", "classification policy", "dashboard",
                    "ai category", "ai means", "category means"]
        let titleWords = title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let titleHasDomain = domains.contains { title.contains($0) } || titleWords.contains("llm") || titleWords.contains("llms")
        let titleIsMeta = meta.contains { title.contains($0) }
        let transformerAttentionTitle = ["attention in transformer", "transformer attention", "multi-head attention", "multihead attention"]
            .contains { title.contains($0) }
        let knownMLCourseTitle = title.range(of: #"\b(?:cpsc|cs)\s*7770\b"#, options: .regularExpression) != nil
        let learningChapterTitle = title.range(
            of: #"(?:deep |machine )?learning chapter [0-9]+|(?:…|\.\.\.)earning chapter [0-9]+"#,
            options: .regularExpression
        ) != nil
        if (transformerAttentionTitle || knownMLCourseTitle || learningChapterTitle) && !titleIsMeta { return true }
        let subjectQuestion = title.range(
            of: #"^(?:\([0-9]+\+?\)\s*)?(?:what is|how does|how do|how might|why)\b"#,
            options: .regularExpression
        ) != nil
        if titleHasDomain && !titleIsMeta && (domains.contains(title) || subjectQuestion || study.contains(where: { containsWordBeginning($0, in: title) })) {
            return true
        }
        if title == "attention is all you need" || title.hasPrefix("attention is all you need (") {
            return true
        }
        // 10/28: a ChatGPT chat titled "Attention Simulates Gradient Descent" (von Oswald) was unlabeled
        // for 11 min whenever the visible reply named no ML term the body rules knew.
        // 11/8: the ChatGPT chat "Set up the bigram neural network" was unlabeled for 19 min.
        let titleTermCount = domains.filter { title.contains($0) }.count + (titleWords.contains("attention") ? 1 : 0)
            + (titleWords.contains("bigram") ? 1 : 0)
        if titleTermCount >= 2 && !titleIsMeta { return true }
        // A tracker discussing its model is evidence about building the tracker,
        // even when the discussion quotes the definition of the AI category.
        guard !meta.contains(where: { title.contains($0) || body.contains($0) }) else { return false }
        guard !showsCareerTalk(title + " " + body), !showsCoursePlanning(title: title, text: body) else { return false }
        // 10/27: slides walking through von Oswald et al. (ICML 2023) were Math for 31 min and drew five
        // AI → Math cards, all kept: the derivation slides cite the paper but name no ML term the rules knew.
        let citesMLVenue = (title + " " + body).range(of: #"\bet al\.?,? (?:\(?\d{4}\)?,? )?(?:icml|neurips|nips|iclr)\b|\b(?:icml|neurips|iclr) ?20\d\d\b"#,
                                                     options: .regularExpression) != nil
        if citesMLVenue { return true }
        // 11/2: building micrograd in JupyterLab (Value, .grad, backward, Neuron/MLP classes) was SWE for
        // 109 min while AI ran and drew six AI → SWE cards, all kept or answered AI.
        if ["micrograd", "makemore", "nanogpt", "nanochat"].contains(where: { title.contains($0) || body.contains($0) }) { return true }
        let codeWords = Set(body.components(separatedBy: CharacterSet.alphanumerics.inverted))
        let autograd = body.contains(".grad") && codeWords.contains("backward")
        let networkClass = ["class neuron", "class mlp", "class layer"].filter(body.contains).count
            + (body.range(of: #"\b(?:mlp|neuron) ?\("#, options: .regularExpression) != nil ? 1 : 0)
        // 11/6: micrograd's training loop (MLP(3, [4,4,1]), n.grad = 0, backward) and its draw_dot
        // graph code (n.grad, v._prev, n._op) were SWE for 38 min while AI ran; three cards, all kept.
        let valueGraph = body.contains(".grad") && body.contains("_prev") && body.contains("._op")
        // makemore's bigram counts: names.txt split into <S>/<E>-padded character pairs.
        let bigrams = body.contains("names.txt") && (body.contains("<s>") || body.contains("<e>") || containsWordBeginning("bigram", in: body))
        if valueGraph || bigrams { return true }
        // 11/7: the same bigram model with "." tokens (a count heatmap, names.txt only in the sidebar) and a
        // ChatGPT chat on keepdim/broadcasting for it were SWE/Math for 46 min while AI ran; seven cards, none taken.
        // 11/8: micro.py in the same workspace was SWE too.
        let notebookInMLWorkspace = title.range(of: #"\.(?:ipynb|py)\b.*[—–-] ?(?:ml|dl|machine[- ]learning|deep[- ]learning)\b"#,
                                                options: .regularExpression) != nil
        let characterModel = ["bigram model", "bigram language model", "character-level language", "character level language"]
            .contains(where: body.contains) || body.contains("next character") && body.contains("probabilit")
        let torch = codeWords.contains("torch") || codeWords.contains("pytorch")
        let tensorWork = ["keepdim", "broadcasting", "multinomial", "one_hot", "logits", "tensor", "names.txt"]
            .contains { body.contains($0) || title.contains($0) }
        if notebookInMLWorkspace || characterModel || torch && tensorWork { return true }
        let activation = ["tanh", "relu", "sigmoid", "softmax", "logits"].contains(where: codeWords.contains)
        if autograd && (activation || networkClass > 0) || networkClass >= 2 { return true }
        let hasStudyEvidence = study.contains { containsWordBeginning($0, in: title + " " + body) }
        let strongBodyDomain = ["softmax attention", "linear attention", "linear-attention", "self attention", "self-attention",
                                "multi-head attention", "multihead attention", "attention mechanism", "transformer architecture"]
            .contains { body.contains($0) }
            || body.contains("softmax") && body.contains("attention")
        if strongBodyDomain && hasStudyEvidence { return true }
        let keyValueMemoryStudy = body.contains("outer product") && body.contains("memory")
            && containsWordBeginning("key", in: body) && containsWordBeginning("value", in: body)
        if keyValueMemoryStudy && hasStudyEvidence { return true }
        let bodyWords = body.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let abbreviatedHits = ["relu", "mlp"].filter { bodyWords.contains($0) }.count
        // 10/21: the CPSC 7770 Canvas Files page ("Advanced Topics in Deep Learning") was Math.
        let courseHit = body.range(of: #"\b(?:cpsc|cs)\s*7770\b"#, options: .regularExpression) != nil ? 1 : 0
        let hits = domains.filter { body.contains($0) }.count + abbreviatedHits + courseHit
        return hits >= 2 && hasStudyEvidence
    }

    // 11/11: Chrome appends 🔊 to a tab playing audio, so with music on every title-ending rule missed
    // ("… - YouTube 🔊" was Admin, "… - Google Search 🔊" was Reading for 7 min).
    private static let playbackMarks = ["🔊", "🔇", "▶️", "⏸️", "▶", "⏸"]

    private static func normalized(_ value: String) -> String {
        var value = value.trimmingCharacters(in: .whitespaces)
        while let mark = playbackMarks.first(where: value.hasSuffix) {
            value = String(value.dropLast(mark.count)).trimmingCharacters(in: .whitespaces)
        }
        return value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func containsWordBeginning(_ prefix: String, in value: String) -> Bool {
        value.components(separatedBy: CharacterSet.alphanumerics.inverted).contains { $0.hasPrefix(prefix) }
    }
}

public struct LocalTaskContext: Sendable {
    private struct Observation: Codable, Sendable {
        var at: Date
        var app: String
        var title: String
        var category: String?
        var summary: String
        var excerpt: String
        var confirmed: Bool
        var uncertain: Bool
    }

    private var observations: [Observation] = []
    public let maximumAge: TimeInterval
    public let maximumObservations: Int

    public init(maximumAge: TimeInterval = 20 * 60, maximumObservations: Int = 8) {
        self.maximumAge = max(0, min(maximumAge, 60 * 60))
        self.maximumObservations = max(1, min(maximumObservations, 12))
    }

    public mutating func record(app: String, title: String, category: String?, summary: String, text: String,
                                confirmed: Bool = false, uncertain: Bool = false, at: Date = Date()) {
        // 11/17: a Yale Course Search page's CPSC 6810 listing became the model's summary of the next window.
        guard !ScreenClassificationPolicy.showsNoTask(app: app, title: title),
              !ScreenClassificationPolicy.showsCoursePlanning(title: title, text: text) else { return }
        observations.removeAll { at.timeIntervalSince($0.at) > maximumAge || $0.at > at }
        let observation = Observation(at: at, app: String(app.prefix(80)), title: String(title.prefix(160)),
                                      category: category.map { String($0.prefix(40)) }, summary: String(summary.prefix(160)),
                                      excerpt: String(text.prefix(240)), confirmed: confirmed, uncertain: uncertain)
        observations.removeAll { $0.app == observation.app && $0.title == observation.title }
        observations.append(observation)
        observations = Array(observations.suffix(maximumObservations))
    }

    public mutating func clear() { observations.removeAll() }

    public func promptContext(at: Date = Date(), characterBudget: Int = 1600) -> String {
        let budget = max(0, min(characterBudget, 1600))
        var recent = observations.filter { at.timeIntervalSince($0.at) <= maximumAge && $0.at <= at }.map { observation in
            var compact = observation
            compact.title = String(compact.title.prefix(100))
            compact.summary = String(compact.summary.prefix(100))
            compact.excerpt = String(compact.excerpt.prefix(80))
            return compact
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        while !recent.isEmpty {
            if let data = try? encoder.encode(recent), let json = String(data: data, encoding: .utf8), json.count <= budget {
                return json
            }
            recent.removeFirst()
        }
        return "[]"
    }
}
