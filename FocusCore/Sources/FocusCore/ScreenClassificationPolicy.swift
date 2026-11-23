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

    public static func evaluate(category: String?, app: String, title: String, text: String,
                                source: Source = .model) -> Decision {
        if isEmptyAssistantScreen(app: app, title: title, text: text) {
            return Decision(category: nil, reason: "A new or empty chat does not show the task", uncertain: true)
        }
        if isFocusProjectWork(title: title, text: text) {
            return Decision(category: "Admin", reason: "Your rule: work on the Focus project is Admin", uncertain: false)
        }
        // 10/16: a LeetCode problem about order prices was called Math, twice, while SWE ran.
        if isLeetCodePractice(title: title) {
            return Decision(category: FocusCategories.leetCode, reason: "LeetCode or NeetCode interview practice", uncertain: false)
        }
        if isCodingPractice(title: title) {
            return Decision(category: "SWE", reason: "A coding practice site", uncertain: false)
        }
        // 10/16: an Apple Journal entry about a math midterm was called Math for 12 minutes.
        if isJournalApp(app: app) {
            return Decision(category: "Journaling", reason: "A journal app", uncertain: false)
        }
        // 10/14: New Tab and Focus's own block page were labeled Admin and drew cards.
        if isPlaceholderPage(app: app, title: title) || isSignInForm(app: app, title: title, text: text) {
            return Decision(category: nil, reason: "An empty tab or block page does not show the task", uncertain: true)
        }
        // 10/21: the YouTube home feed was AI because its recommendations listed deep-learning videos.
        if isYouTubeHome(title: title) {
            return Decision(category: "Leisure", reason: "The YouTube home feed", uncertain: false)
        }
        // 10/21: the model repeatedly called 3Blue1Brown's "Attention in transformers ·
        // Deep Learning Chapter 6" video Leisure, even with the attention equation visible.
        // 11/3: the X home feed was AI in four snapshots because posts in it named ML terms.
        // 11/6: a Tesla FSD video was AI because the recommendations beside it listed "building makemore".
        // 11/17: claude.ai's billing settings in a tab still titled "New session - Claude" were AI for 2 min
        // from the sidebar ("Metalearning" project, "CS 7770 final project ideas"); auto-switched Admin → AI, undone.
        if !isSocialFeed(title: title),
           supportsMLStudy(title: title, text: isVideo(title: title) || isGenericAssistantWindow(app: app, title: title) ? "" : text) {
            return Decision(category: "AI", reason: "Visible ML/deep-learning study or research material", uncertain: false)
        }
        if category == "Reading", isVideo(title: title) {
            return Decision(category: nil, reason: "Reading means reading; a video needs a fresh label", uncertain: true)
        }
        if category == "Reading", let alternative = readingAlternative(title: title) {
            return source == .model
                ? Decision(category: alternative, reason: "Reading is educational long-form material; this shows browsing or an errand", uncertain: false)
                : Decision(category: nil, reason: "Earlier Reading label conflicts with the visible browsing or errand; needs a fresh label", uncertain: true)
        }
        if source == .model {
            // 10/14: the model called Threads and Instagram feeds Admin and Reading.
            if isSocialFeed(title: title), category != nil, category != "Leisure" {
                return Decision(category: "Leisure", reason: "A social media feed", uncertain: false)
            }
            // 10/23: OpenAI's "Dreaming: Better memory for a more helpful ChatGPT" post was Admin mid-LeetCode.
            if category == "Admin", browsers.contains(normalized(app)), assistantBrands.contains(where: normalized(title).contains),
               !["billing", "account", "settings", "invoice", "api key", "usage"].contains(where: normalized(title).contains) {
                return Decision(category: nil, reason: "A page about an AI assistant is not an errand or Focus-project work", uncertain: true)
            }
            // 10/14: YouTube clips (SNL, tech interviews) were called Admin.
            if category == "Admin", isVideo(title: title) {
                return Decision(category: "Leisure", reason: "A video is not an errand", uncertain: false)
            }
            // 10/26: Amazon speaker searches and a ChatGPT chat comparing JBL speakers were
            // Admin and drew two cards over Leisure; both kept. Shopping is Leisure, orders and returns stay errands.
            if category == "Admin", isShopping(title: title, text: text) {
                return Decision(category: "Leisure", reason: "Shopping is Leisure, not an errand", uncertain: false)
            }
            // 11/15: an Anduril "Submit Availability" form and its ModernLoop status page ("scheduling your
            // next interview") were Recruiting and auto-switched Admin to Recruiting; undone, kept Admin.
            if category == "Recruiting", !isMailThread(app: app, title: title), showsInterviewScheduling(title: title, text: text) {
                return Decision(category: "Admin", reason: "Scheduling an interview is an errand", uncertain: false)
            }
            // 10/17: Amazon.jobs sign-up, a résumé upload in a job-application agent and a chat
            // about which internships to apply to were called Admin while Recruiting ran.
            if category == "Admin" || category == "SWE", showsJobApplication(title: title, text: category == "Admin" ? text : "") {
                return Decision(category: "Recruiting", reason: "A job or internship application", uncertain: false)
            }
            // 10/14: a Desktop folder list with course folders was called SWE.
            if normalized(app) == "finder" {
                return Decision(category: nil, reason: "A Finder folder lists files; it does not show the task", uncertain: true)
            }
            // 10/18: a Reminders list was Recruiting because its sidebar has lists named Recruiting and Networking.
            if normalized(app) == "reminders" {
                return Decision(category: nil, reason: "A to-do list names tasks; it does not show which one you're doing", uncertain: true)
            }
            // 10/19: a glance at Calendar and a Zoom window ("Upgrade to Zoom Pro") were Admin and drew two cards mid-AI.
            if normalized(app) == "calendar" {
                return Decision(category: nil, reason: "A calendar shows plans; it does not show what you're doing", uncertain: true)
            }
            if isVideoCall(app: app) {
                return Decision(category: nil, reason: "A call window does not show what the call is about", uncertain: true)
            }
            // 10/27: viewing a friend's screen over Screen Sharing, and glances at Activity Monitor and
            // System Settings → Displays, were Admin and drew five cards mid-AI and with nothing running; none taken.
            // 10/30: Find My's map (place names, distances) was Math in two cards and Leisure in two more.
            if ["screen sharing", "activity monitor", "system settings", "system preferences", "find my"].contains(normalized(app)) {
                return Decision(category: nil, reason: "Someone else's screen or a system utility does not show your task", uncertain: true)
            }
            // 10/27: Google Slides for an ML paper presentation was SWE ("editing a presentation") in three cards, all kept.
            if category == "SWE", isSlideEditor(app: app, title: title) {
                return Decision(category: nil, reason: "Editing slides is not coding", uncertain: true)
            }
            // 11/23: on a flight, reading a Hacker News link ("Programming in the Machine Code Space", a research
            // write-up on LLMs reading binaries) was SWE and auto-switched Leisure → SWE (undone, kept Leisure);
            // a New York Times Events talk on YouTube in between was SWE too, its summary copied from the article.
            if category == "SWE", browsers.contains(normalized(app)),
               isVideo(title: title) ? !showsProgrammingSubject(title) : showsResearchWriteup(title: title, text: text) {
                return Decision(category: nil, reason: "Reading or watching something about programming is not coding", uncertain: true)
            }
            // 10/22: VS Code with no folder open, then a review of in-context-learning papers
            // (von_oswald_review.md beside paper PDFs), was SWE: "Code editor interface visible."
            if category == "SWE", isCodeEditor(app: app), !editsSourceFile(title: title) {
                return Decision(category: nil, reason: "A code editor without a source file open does not show coding", uncertain: true)
            }
            // 11/6: a German placement test on Lingco was Math for 9 min ("a test title and instructions")
            // while HW ran, and a Yale Mail thread about placement exams was Math from "Math (Calculus)" in a list.
            if category == "Math", isLanguageCourse(title: title), !showsMathWork(text) {
                return Decision(category: nil, reason: "A language course or test is not math", uncertain: true)
            }
            if let category, !["Admin", "Recruiting", "Leisure", "Social"].contains(category), isMailThread(app: app, title: title) {
                return Decision(category: nil, reason: "An email mentioning a subject is not work on it", uncertain: true)
            }
            // 11/9: a ChatGPT chat about manic episodes was Math in a card over SWE; the model's reason
            // ("Discrete Math Midterm for CPSC 3231.") was a Calendar glance's summary from the recent-task context.
            if category == "Math", isAssistantApp(app), !showsMathSubject(title: title, text: text) {
                return Decision(category: nil, reason: "A chat with no math in it is not math", uncertain: true)
            }
            // 11/17: Yale's Title IX training (Workday, a Storyline player) was Math for 3 min, its summary
            // borrowed from a course-search page seen just before; auto-switched Leisure → Math, undone.
            if category == "Math", browsers.contains(normalized(app)), !normalized(title).contains(".pdf"),
               !showsMathSubject(title: title, text: text) {
                return Decision(category: nil, reason: "A web page with no math on it is not math", uncertain: true)
            }
            // 10/30: a Quanta biology article ("See Inside Cells Like Never Before") was Math from the
            // site's Mathematics nav link; popular-science magazines are reading, never coursework.
            if category == "Math", showsMaterialCuriosity(title: title, text: text) || isScienceMagazine(title: title) {
                return supportsEducationalReading(title: title, text: text)
                    ? Decision(category: "Reading", reason: "An educational explainer, without mathematics or coursework", uncertain: false)
                    : Decision(category: nil, reason: "Curiosity alone does not establish coursework or educational long-form reading", uncertain: true)
            }
        }
        guard let category else {
            return Decision(category: nil, reason: "Not enough evidence to identify the task", uncertain: true)
        }
        // 10/18: a Google search "diff between a compiler and an assembler" during an
        // assembly pset was called Recruiting ("a common task in the recruiting category").
        if category == "Recruiting", source == .model, !supportsRecruiting(title: title, text: text) {
            return Decision(category: nil, reason: "Recruiting needs something about jobs, applications or recruiters on screen", uncertain: true)
        }
        // 11/14: a ChatGPT chat quizzing the user on an IPC video (shared memory, system calls) was
        // LeetCode for 10 min and auto-switched SWE to LeetCode (undone); the reason just copied the title.
        if category == FocusCategories.leetCode, source == .model, isAssistantApp(app), !showsCodingProblem(title: title, text: text) {
            return Decision(category: nil, reason: "LeetCode in a chat needs a coding problem, algorithm or data structure on screen", uncertain: true)
        }
        if category == "Reading" {
            // 10/19: "nature machine intelligence - Google Search" was Reading.
            if isSearchResults(title: title) {
                return Decision(category: nil, reason: "Search results are not long-form reading", uncertain: true)
            }
            if source == .model && !supportsEducationalReading(title: title, text: text) {
                return Decision(category: nil, reason: "Not enough evidence of an educational article, book, paper or substantial explainer", uncertain: true)
            }
        }
        guard category == "AI" else {
            return Decision(category: category, reason: "", uncertain: false)
        }
        guard supportsMLStudy(title: title, text: text) else {
            let prefix = source == .learned ? "Earlier AI label needs fresh evidence. " : ""
            return Decision(category: nil,
                            reason: prefix + "AI means studying or researching ML/deep learning; an assistant or model integration alone is not evidence",
                            uncertain: true)
        }
        return Decision(category: category, reason: "Visible ML/deep-learning study or research material", uncertain: false)
    }

    private static func isEmptyAssistantScreen(app: String, title: String, text: String) -> Bool {
        let app = normalized(app)
        let title = normalized(title).components(separatedBy: " (").first ?? ""
        let assistant = ["chatgpt", "claude", "codex"].contains { app.contains($0) }
        let generic = ["", app, "chatgpt", "claude", "codex", "new chat", "new conversation", "untitled", "chat"].contains(title)
        guard assistant && generic else { return false }
        var content = normalized(String(text.prefix(2400)))
        // 10/23: ChatGPT's home ("What should we work on?") lists its own suggestions
        // ("Your 3231 PSET 6 deadlines…"); the model called that Admin mid-LeetCode.
        let home = ["what should we work on", "what's on your mind", "where should we begin", "ready when you are",
                    "how can i help you today"]
        if home.contains(where: content.contains) { return true }
        let boilerplate = ["what should we work on", "how can i help you", "how can i help", "ask anything",
                           "type a message", "send a message", "new chat", "start a new conversation", "new conversation", "start a conversation",
                           "search chats", "temporary chat", "chatgpt", "claude", "codex"]
        for phrase in boilerplate { content = content.replacingOccurrences(of: phrase, with: " ") }
        let words = content.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return words.isEmpty || words.allSatisfy { ["chat", "work", "search", "tools", "message", "send", "today", "hello", "hi"].contains($0) }
    }

    public static func isFocusProjectWork(title: String, text: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        let body = normalized(String(text.prefix(2400)))
        // 10/18: "Logo ideas for Focus" / "Focus Logo Round 1" chats were SWE and drew six cards.
        let markers = ["focus app", "focus project", "focuscore", "screenwatcher.swift", "dashboardview.swift", "code/focus",
                       "focus logo", "focus icon", "focus-logo", "logo ideas for focus", "logo for focus", "icon for focus"]
        if title == "focus" || markers.contains(where: { title.contains($0) }) { return true }
        let development = ["improve", "build", "implement", "redesign", "refactor", "debug", "develop", "review the codebase",
                           "install", "settings", "configure", "roadmap", "category", "work on", "working on",
                           "logo", "icon", "menu bar"]
        // Marker and development word on one line: 10/23 a chat named "find focus app vision"
        // in ChatGPT's recents plus "What should we work on?" made three unrelated chats Admin.
        return body.components(separatedBy: "\n").contains { line in
            markers.contains(where: line.contains) && development.contains(where: line.contains)
        }
    }

    private static let assistantBrands = ["chatgpt", "openai", "claude", "anthropic", "codex"]

    /// HackerRank and CodeSignal are where interviews and their practice happen: 11/17 the user renamed an SWE
    /// block holding "2d array - ds | hackerrank" to LeetCode, and 11/18 a HackerRank mock interview pad
    /// ("Interview | Backend") auto-switched LeetCode → SWE twice during the interview prep sprint.
    public static func isLeetCodePractice(title: String, url: String? = nil) -> Bool {
        if let host = url.flatMap({ URL(string: $0)?.host?.lowercased() }),
           ["leetcode.com", "neetcode.io", "hackerrank.com", "codesignal.com"].contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
        let title = normalized(String(title.prefix(240)))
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
        let page = normalized(String(title.prefix(240))) + " " + normalized(String(text.prefix(2400)))
        let marks = ["linkedin", "handshake", "glassdoor", "levels.fyi", "recruit", "internship", "job posting", "job offer",
                     "offer letter", "hiring", "careers", "resume", "cover letter", "application status", "apply now",
                     "applied to", "networking", "coffee chat", "superday", "onsite interview", "phone screen"]
        return marks.contains(where: page.contains) || containsWordBeginning("jobs", in: page)
    }

    public static func isJournalApp(app: String, bundle: String = "") -> Bool {
        ["com.apple.journal", "com.bloombuilt.dayone-mac"].contains(bundle.lowercased())
            || ["journal", "day one"].contains(normalized(app))
    }

    public static func isSocialFeed(title: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        return ["• threads", "• instagram", "instagram photos", "tiktok", "facebook"].contains { title.contains($0) }
            || title.hasSuffix("instagram") || title.hasSuffix(" / x")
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
                "concurren", "memory", "cache", "descriptor", "syscall", "process", "shell", "socket", "ipc",
                "filesystem", "bash", "terminal", "vim", "devops", "docker", "react", "tutorial", "engineer"]
            .contains { containsWordBeginning($0, in: title) }
    }

    public static func isMailThread(app: String, title: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        return ["mail", "outlook"].contains(normalized(app))
            || ["- gmail", "university mail", "- outlook", "- mail"].contains(where: title.hasSuffix)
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
        let marks = ["employable", "hiring", "levels.fyi", "new-grad", "new grad", "salary", "salaries", "compensation",
                     "job offer", "full-time offer", "recruiter", "pay outlook", "total comp", "interview loop"]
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
    public static func cloudLabelFits(category: String, app: String, title: String) -> Bool {
        if ["Reading", "Journaling"].contains(category), isSearchResults(title: title) { return false }
        if category == "Reading", isVideo(title: title) { return false }
        return true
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
            return ["", app, "chatgpt", "claude", "codex", "new chat", "new conversation", "untitled"].contains(title)
        }
        guard browsers.contains(app) else { return false }
        return title.range(of: #"^(?:(?:new (?:chat|session|conversation)|settings|untitled)\s*[-|–—]\s*)?(?:claude|chatgpt|gemini|google gemini|perplexity)$"#,
                           options: .regularExpression) != nil
    }

    public static func isAssistantApp(_ app: String) -> Bool {
        let app = normalized(app)
        return ["chatgpt", "claude", "codex"].contains { app.contains($0) }
    }

    /// A coding-interview problem in an editor or assistant chat: the usual algorithm marks,
    /// or a problem statement ("Return the smallest r such that…", "Return an order…").
    public static func showsInterviewProblem(app: String, title: String, text: String) -> Bool {
        guard isCodeEditor(app: app) || isAssistantApp(app) else { return false }
        if showsCodingProblem(title: title, text: text) { return true }
        let content = normalized(String(text.prefix(2400)))
        return content.range(of: #"\breturn (?:the|an?) (?:smallest|largest|minimum|maximum|min|max|number|length|size|count|shortest|longest|order|index|indices|sum|cheapest|fewest|most|least)\b"#,
                             options: .regularExpression) != nil
            || content.range(of: #"\b(?:bisect|heappush|heappop|deque)\b"#, options: .regularExpression) != nil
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
        guard let dot = file.lastIndex(of: "."), dot != file.startIndex else { return false }
        let ext = String(file[file.index(after: dot)...])
        guard !ext.isEmpty, ext.count <= 6, ext.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return !["md", "markdown", "txt", "rtf", "pdf", "docx", "doc", "tex", "bib", "csv", "log"].contains(ext)
    }

    private static let browsers = ["google chrome", "safari", "arc", "firefox", "microsoft edge", "brave browser", "chromium"]

    public static func isPlaceholderPage(app: String, title: String) -> Bool {
        guard browsers.contains(normalized(app)) else { return false }
        let title = normalized(title).trimmingCharacters(in: .whitespaces)
        if ["", "new tab", "new incognito tab", "new private tab", "start page", "untitled", "blocked · focus"].contains(title) { return true }
        // 10/18: Canvas and Yale CAS sign-in pages were Admin and drew a card on the way to coursework.
        // 10/26: an inflight Wi-Fi portal's "Rewarded ad" and card offer were Leisure mid-LeetCode.
        if title == "rewarded ad" || ["inflight", "in-flight", "captive portal", "wi-fi login", "wifi login"].contains(where: title.contains) {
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

    public static func isNewspaper(title: String) -> Bool {
        let title = normalized(String(title.prefix(240)))
        if title.hasPrefix("opinion |") || title.hasPrefix("opinion:") { return true }
        let papers = ["the new york times", "nytimes.com", "the washington post", "the wall street journal", "wsj",
                      "the guardian", "bbc news", "cnn", "reuters", "bloomberg", "politico", "axios", "financial times",
                      "the economist", "los angeles times", "usa today", "nbc news", "abc news", "cbs news", "fox news", "ap news",
                      "the verge", "the new york post", "yale daily news"]
        return papers.contains { title.hasSuffix(" - \($0)") || title.hasSuffix(" | \($0)") || title.hasSuffix(" — \($0)") }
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
