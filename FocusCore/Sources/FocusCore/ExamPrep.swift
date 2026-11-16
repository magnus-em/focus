import Foundation

/// The Week page's Exams card (user 11/16, on the old card: "not really helpful"). It listed
/// "3231 Final — review begins", "3231 Final — final review / charge laptop" and "3231 Final
/// exam" as three exams, each with the same 8h 54m of SWE on the timer, and the 30-day window
/// hid the Discrete Math final 32 days out. Now: one row per exam, the user's own prep events
/// as its plan, and what Focus saw of that course (time on screen by week, the topics of the
/// semester, where you got stuck).
public enum ExamPrep {
    public struct Event: Equatable, Sendable {
        public var title: String
        public var start: Date
        /// Not marked free on the calendar. The user's prep reminders are free.
        public var busy: Bool

        public init(title: String, start: Date, busy: Bool) {
            self.title = title
            self.start = start
            self.busy = busy
        }
    }

    public struct Step: Equatable, Sendable {
        public var what: String
        public var date: Date
    }

    public struct Exam: Equatable, Sendable, Identifiable {
        public var course: CoachCourse.Course
        /// "Final", "Midterm 2", "Exam 1".
        public var kind: String
        public var date: Date
        /// The calendar's title, kept for the debrief log.
        public var title: String
        /// False when the title calls the time a placeholder or TBD.
        public var timeConfirmed: Bool
        /// Prep events for this exam before it, oldest first.
        public var plan: [Step]

        /// Same as before 11/16, so saved debrief keys still match.
        public var id: String { "\(title)|\(date.timeIntervalSince1970)" }
        public var category: String? { course.category }
        /// "Computer Systems final".
        public var name: String { "\(CoachCourse.name(of: course.code) ?? course.code) \(kind.lowercased())" }

        /// "CPSC 3231" for a day that called the course "CPSC 323".
        public func covers(_ code: String) -> Bool { DayStory.sameCourse(course.code, code) }
    }

    private struct Parsed {
        var event: Event
        var course: CoachCourse.Course
        var kind: String
        var note: String?
        var prep: Bool
    }

    /// Exams in `events`, each with its plan. A prep event is one whose note
    /// (after the dash) says review, prep or study ("start-time placeholder"
    /// isn't), or a free event when the
    /// course has a busy one of the same kind; it goes to the next exam of
    /// that course and kind on or after it.
    public static func exams(in events: [Event], course: (String) -> CoachCourse.Course? = CoachCourse.enrolledCourse(forCalendarTitle:)) -> [Exam] {
        let parsed = events.compactMap { e -> Parsed? in
            let (head, note) = split(e.title)
            guard let kind = kind(in: head), let c = course(head) else { return nil }
            let prep = note.map { $0.range(of: #"(?i)\b(review|prep|study|begins?|starts?|practice)\b(?!-)"#, options: .regularExpression) != nil } ?? false
            return Parsed(event: e, course: c, kind: kind, note: note, prep: prep)
        }
        func key(_ p: Parsed) -> String { "\(p.course.code)|\(p.kind)" }
        let busyKeys = Set(parsed.filter { $0.event.busy && !$0.prep }.map(key))
        var seen = Set<String>()
        let isExam = { (p: Parsed) in !p.prep && (p.event.busy || !busyKeys.contains(key(p))) }
        var exams = parsed.filter(isExam)
            .filter { seen.insert("\(key($0))|\($0.event.start.timeIntervalSince1970)").inserted }
            .sorted { $0.event.start < $1.event.start }
            .map { p in
                Exam(course: p.course, kind: p.kind, date: p.event.start, title: p.event.title,
                     timeConfirmed: p.event.title.range(of: #"(?i)\b(placeholder|tbd|tba|tentative|unconfirmed)\b"#,
                                                        options: .regularExpression) == nil,
                     plan: [])
            }
        for p in parsed where !isExam(p) {
            guard let i = exams.firstIndex(where: { "\($0.course.code)|\($0.kind)" == key(p) && $0.date >= p.event.start }) else { continue }
            let what = p.note.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? p.event.title
            exams[i].plan.append(Step(what: what, date: p.event.start))
        }
        for i in exams.indices { exams[i].plan.sort { $0.date < $1.date } }
        return exams
    }

    /// "3231 Final — review begins" → ("3231 Final", "review begins"). Only a
    /// dash splits: "CPSC 3231: Exam 1" keeps its colon.
    static func split(_ title: String) -> (head: String, note: String?) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let r = t.range(of: #"\s+[—–-]\s+"#, options: .regularExpression) else { return (t, nil) }
        let note = t[r.upperBound...].trimmingCharacters(in: .whitespaces)
        return (String(t[..<r.lowerBound]), note.isEmpty ? nil : note)
    }

    /// "Final", "Midterm 2", "Exam 1", or nil when the title names no exam.
    static func kind(in head: String) -> String? {
        guard head.range(of: #"(?i)\b(project|paper|report|presentations?|essay)\b"#, options: .regularExpression) == nil else { return nil }
        if head.range(of: #"(?i)\bfinal\b"#, options: .regularExpression) != nil { return "Final" }
        for word in ["Midterm", "Exam"] {
            guard let r = head.range(of: #"(?i)\b"# + word + #"\b(?:\s*(?:exam)?\s*#?\s*(\d+))?"#, options: .regularExpression) else { continue }
            let digits = head[r].filter(\.isNumber)
            return digits.isEmpty ? word : "\(word) \(digits)"
        }
        return nil
    }

    // MARK: What Focus saw

    public struct Item: Equatable, Sendable {
        public var text: String
        public var day: Date
    }

    public struct Coverage: Equatable, Sendable {
        /// Topics of every day record, newest first, each once.
        public var topics: [Item]
        /// Where the record says you got stuck, newest first; lines that only
        /// say the screen didn't show enough are left out.
        public var stuck: [Item]
        /// Days the records saw study of this course.
        public var days: Int
        public var lastDay: Date?
    }

    public static func coverage(of exam: Exam, records: [CoachDay.Record], calendar: Calendar = .current) -> Coverage {
        let parser = DateFormatter()
        parser.calendar = calendar
        parser.timeZone = calendar.timeZone
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"
        var topics: [Item] = [], stuck: [Item] = [], seenTopics = Set<String>(), seenStuck = Set<String>(), days = Set<Date>()
        let dated = records.compactMap { r in parser.date(from: r.day).map { (calendar.startOfDay(for: $0), r) } }
            .sorted { $0.0 > $1.0 }
        for (day, record) in dated {
            for s in record.content.study {
                guard let code = s.course, exam.covers(code) else { continue }
                days.insert(day)
                for t in s.topics {
                    let text = t.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty, !isLogistics(text), seenTopics.insert(text.lowercased()).inserted else { continue }
                    topics.append(Item(text: text, day: day))
                }
                for line in s.shaky {
                    let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty, !onlySaysUnseen(text), seenStuck.insert(text.lowercased()).inserted else { continue }
                    stuck.append(Item(text: text, day: day))
                }
            }
        }
        return Coverage(topics: topics, stuck: stuck, days: days.count, lastDay: days.max())
    }

    /// "PSet 06 compiler schedule", "std.string in D for PSET05", "CPSC 3231
    /// systems pages on mshah.io": the course's admin, not something to review.
    static func isLogistics(_ topic: String) -> Bool {
        topic.range(of: #"(?i)\b(p-?sets?\d*|problem sets?|schedule|deadlines?|due|piazza|canvas|syllabus|pages?|module view)\b"#,
                    options: .regularExpression) != nil
    }

    /// "Which problem or concept you worked is unclear from the screen." says
    /// nothing to study.
    public static func onlySaysUnseen(_ line: String) -> Bool {
        // Focus's notes to itself about the session, not something to study:
        // "The chat itself said allocator work … had not been practiced yet."
        if line.range(of: #"(?i)^(the (chat|screen|session|notes|page)|chatgpt)\b|\bstill at the\b|\bstage\b"#,
                      options: .regularExpression) != nil { return true }
        return line.range(of: #"(?i)\b(unclear|not visible|no visible|not on screen|no screen shows|no (?:answer|attempt|work|trace) (?:is|was|of yours)|garbled|only as a prompt|can(?:no|')t tell|not shown)\b"#,
                   options: .regularExpression) != nil
    }

    // MARK: Time on screen

    public struct Week: Equatable, Sendable {
        public var start: Date
        public var minutes: Double
        /// Some day of it had a day record or observations.
        public var seen: Bool
    }

    public struct Day: Sendable {
        public var date: Date
        public var courses: [DayStory.Course]
        public var seen: Bool

        public init(date: Date, courses: [DayStory.Course], seen: Bool) {
            self.date = date
            self.courses = courses
            self.seen = seen
        }
    }

    /// The course's minutes on screen in each 7-day stretch ending on `last`,
    /// oldest first; the last one is "the last 7 days".
    public static func weeks(of exam: Exam, days: [Day], endingOn last: Date, count: Int = 4,
                             calendar: Calendar = .current) -> [Week] {
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: last))!
        return (0..<count).reversed().map { back in
            let to = calendar.date(byAdding: .day, value: -7 * back, to: end)!
            let from = calendar.date(byAdding: .day, value: -7, to: to)!
            let inWeek = days.filter { $0.date >= from && $0.date < to }
            let minutes = inWeek.flatMap(\.courses).filter { exam.covers($0.code) }.reduce(0) { $0 + $1.minutes }
            return Week(start: from, minutes: minutes, seen: inWeek.contains(where: \.seen))
        }
    }
}
