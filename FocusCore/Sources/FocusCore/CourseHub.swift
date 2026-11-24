import Foundation

/// Pure read-model powering Course Pages, Misconception / Shaky Notebook, and Pull-Based Finals Drills.
/// Aggregates immutable nightly `CoachDay.Record`s + calendar `ExamPrep.Exam`s + `CoachCourse.RosterEntry`
/// with a small user-state overlay (`Progress`) so nightly day-record rewrites never clobber mastery checks.
public enum CourseHub {
    public struct ShakyItem: Identifiable, Equatable, Sendable {
        public var id: String
        public var course: String
        public var text: String
        public var firstSeen: Date
        public var lastSeen: Date
        public var mentions: Int
        public var isSolid: Bool

        public init(id: String, course: String, text: String, firstSeen: Date, lastSeen: Date, mentions: Int, isSolid: Bool) {
            self.id = id; self.course = course; self.text = text
            self.firstSeen = firstSeen; self.lastSeen = lastSeen; self.mentions = mentions; self.isSolid = isSolid
        }
    }

    public struct DrillQuestion: Identifiable, Equatable, Sendable {
        public var id: String
        public var course: String
        public var topic: String
        public var prompt: String
        public var answer: String
        public var source: String
        public var day: Date
        public var fromShaky: Bool
        public var lastGrade: Int?
        public var lastAnsweredAt: Date?
    }

    public struct TopicSummary: Identifiable, Equatable, Sendable {
        public var id: String { name.lowercased() }
        public var name: String
        public var daysSeen: Int
        public var lastSeen: Date
        public var hasShaky: Bool
    }

    public struct CourseSummary: Identifiable, Equatable, Sendable {
        public var id: String { entry.code }
        public var entry: CoachCourse.RosterEntry
        public var nextExam: ExamPrep.Exam?
        public var daysUntilExam: Int?
        public var totalDaysStudied: Int
        public var lastStudied: Date?
        public var recentMinutes7d: Double
        public var priorMinutes21d: Double
        public var topics: [TopicSummary]
        public var shaky: [ShakyItem]
        public var drillQuestions: [DrillQuestion]
        public var latestDigest: String?
        public var recommendedAction: String

        public var openShakyCount: Int { shaky.filter { !$0.isSolid }.count }
        public var pendingDrillCount: Int { drillQuestions.filter { ($0.lastGrade ?? 0) < 2 }.count }
    }

    public struct Progress: Codable, Equatable, Sendable {
        public var solidShakyIDs: Set<String>
        public var dismissedShakyIDs: Set<String>
        public var questionGrades: [String: QuestionResult]
        public var customTopics: [String: [String]]

        public struct QuestionResult: Codable, Equatable, Sendable {
            public var grade: Int
            public var answeredAt: Date
            public init(grade: Int, answeredAt: Date = Date()) {
                self.grade = grade; self.answeredAt = answeredAt
            }
        }

        public init(solidShakyIDs: Set<String> = [], dismissedShakyIDs: Set<String> = [],
                    questionGrades: [String: QuestionResult] = [:], customTopics: [String: [String]] = [:]) {
            self.solidShakyIDs = solidShakyIDs; self.dismissedShakyIDs = dismissedShakyIDs
            self.questionGrades = questionGrades; self.customTopics = customTopics
        }
    }

    public static func stableID(course: String, text: String) -> String {
        let norm = text.lowercased()
            .replacingOccurrences(of: #"[^a-z0-9]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return AIChats.hash("\(course.uppercased())|\(norm)")
    }

    public static func build(roster: [CoachCourse.RosterEntry],
                             records: [CoachDay.Record],
                             exams: [ExamPrep.Exam],
                             minutesByCourse7d: [String: Double] = [:],
                             minutesByCourse21d: [String: Double] = [:],
                             progress: Progress = Progress(),
                             now: Date = Date(),
                             calendar: Calendar = .current) -> [CourseSummary] {
        let parser = DateFormatter()
        parser.calendar = calendar
        parser.timeZone = calendar.timeZone
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd"

        let datedRecords: [(day: Date, record: CoachDay.Record)] = records.compactMap { r in
            parser.date(from: r.day).map { (calendar.startOfDay(for: $0), r) }
        }.sorted { $0.day > $1.day }

        return roster.filter { !$0.archived }.map { entry in
            let matchesCourse: (String?) -> Bool = { code in
                guard let code else { return false }
                return DayStory.sameCourse(entry.code, code)
            }

            let exam = exams
                .filter { DayStory.sameCourse(entry.code, $0.course.code) && $0.date >= calendar.startOfDay(for: now) }
                .sorted { $0.date < $1.date }
                .first
            let daysUntil = exam.map {
                max(0, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: $0.date)).day ?? 0)
            }

            var studiedDays = Set<Date>()
            var topicMap: [String: (name: String, days: Set<Date>, last: Date)] = [:]
            var shakyMap: [String: (text: String, first: Date, last: Date, count: Int)] = [:]
            var latestDigest: String?
            var drills: [DrillQuestion] = []
            var seenQuestionIDs = Set<String>()

            for (day, rec) in datedRecords {
                for s in rec.content.study where matchesCourse(s.course) {
                    studiedDays.insert(day)
                    if latestDigest == nil, !s.digest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        latestDigest = s.digest
                    }
                    for raw in s.topics {
                        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty, !ExamPrep.isLogistics(clean) else { continue }
                        let key = clean.lowercased()
                        var cur = topicMap[key] ?? (clean, Set<Date>(), day)
                        cur.days.insert(day)
                        if day > cur.last { cur.last = day }
                        topicMap[key] = cur
                    }
                    for raw in s.shaky {
                        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !clean.isEmpty, !ExamPrep.onlySaysUnseen(clean) else { continue }
                        let sid = stableID(course: entry.code, text: clean)
                        guard !progress.dismissedShakyIDs.contains(sid) else { continue }
                        if var cur = shakyMap[sid] {
                            cur.first = min(cur.first, day)
                            cur.last = max(cur.last, day)
                            cur.count += 1
                            shakyMap[sid] = cur
                        } else {
                            shakyMap[sid] = (clean, day, day, 1)
                        }
                    }
                }
                for q in rec.content.questions where matchesCourse(q.course) {
                    let qid = stableID(course: entry.code, text: q.question)
                    guard seenQuestionIDs.insert(qid).inserted else { continue }
                    let res = progress.questionGrades[qid]
                    drills.append(DrillQuestion(
                        id: qid, course: entry.code, topic: q.topic, prompt: q.question,
                        answer: q.answer, source: q.source, day: day, fromShaky: false,
                        lastGrade: res?.grade, lastAnsweredAt: res?.answeredAt
                    ))
                }
            }

            // Include user-added syllabus topics
            for raw in progress.customTopics[entry.code] ?? [] {
                let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let key = clean.lowercased()
                if topicMap[key] == nil {
                    topicMap[key] = (clean, [], .distantPast)
                }
            }

            let shakyItems: [ShakyItem] = shakyMap.map { id, v in
                ShakyItem(id: id, course: entry.code, text: v.text, firstSeen: v.first,
                          lastSeen: v.last, mentions: v.count, isSolid: progress.solidShakyIDs.contains(id))
            }.sorted {
                if $0.isSolid != $1.isSolid { return !$0.isSolid }
                if $0.mentions != $1.mentions { return $0.mentions > $1.mentions }
                return $0.lastSeen > $1.lastSeen
            }

            // Convert open shaky items without a matching question into self-explanation drills
            for item in shakyItems where !item.isSolid {
                let qid = "shaky:\(item.id)"
                guard seenQuestionIDs.insert(qid).inserted else { continue }
                let res = progress.questionGrades[qid]
                drills.append(DrillQuestion(
                    id: qid, course: entry.code, topic: "Weak spot",
                    prompt: "Explain and work through from memory: \(item.text)",
                    answer: "Check your notes or ask Focus to walk through this misconception step by step.",
                    source: "Flagged shaky on \(item.lastSeen.formatted(date: .abbreviated, time: .omitted))",
                    day: item.lastSeen, fromShaky: true,
                    lastGrade: res?.grade, lastAnsweredAt: res?.answeredAt
                ))
            }

            let openShakyLower = shakyItems.filter { !$0.isSolid }.map { $0.text.lowercased() }
            let topics = topicMap.values.map { t in
                let hasShaky = openShakyLower.contains { $0.contains(t.name.lowercased()) || t.name.lowercased().contains($0) }
                return TopicSummary(name: t.name, daysSeen: t.days.count, lastSeen: t.last, hasShaky: hasShaky)
            }.sorted {
                if $0.hasShaky != $1.hasShaky { return $0.hasShaky }
                return $0.lastSeen > $1.lastSeen
            }

            let orderedDrills = interleaveDrills(drills)
            let m7 = minutesByCourse7d.first { DayStory.sameCourse(entry.code, $0.key) }?.value ?? 0
            let m21 = minutesByCourse21d.first { DayStory.sameCourse(entry.code, $0.key) }?.value ?? 0
            let recAction = nextAction(entry: entry, exam: exam, daysUntil: daysUntil, shaky: shakyItems,
                                       drills: orderedDrills, recentMinutes7d: m7)

            return CourseSummary(
                entry: entry, nextExam: exam, daysUntilExam: daysUntil,
                totalDaysStudied: studiedDays.count, lastStudied: studiedDays.max(),
                recentMinutes7d: m7, priorMinutes21d: m21,
                topics: topics, shaky: shakyItems, drillQuestions: orderedDrills,
                latestDigest: latestDigest, recommendedAction: recAction
            )
        }
        .sorted { a, b in
            switch (a.daysUntilExam, b.daysUntilExam) {
            case let (da?, db?): if da != db { return da < db }
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): break
            }
            return a.openShakyCount > b.openShakyCount
        }
    }

    /// Interleaves drill questions across topics, prioritizing ungraded/missed and shaky items first.
    public static func interleaveDrills(_ questions: [DrillQuestion], limit: Int = 20) -> [DrillQuestion] {
        let prioritized = questions.sorted { a, b in
            let ga = a.lastGrade ?? -1, gb = b.lastGrade ?? -1
            if (ga < 2) != (gb < 2) { return ga < 2 }
            if a.fromShaky != b.fromShaky { return a.fromShaky }
            if ga != gb { return ga < gb }
            return a.day > b.day
        }
        var buckets: [[DrillQuestion]] = []
        var idxByTopic: [String: Int] = [:]
        for q in prioritized {
            let key = q.topic.lowercased()
            if let idx = idxByTopic[key] {
                buckets[idx].append(q)
            } else {
                idxByTopic[key] = buckets.count
                buckets.append([q])
            }
        }
        var out: [DrillQuestion] = []
        var round = 0
        while out.count < limit {
            var added = false
            for b in buckets where round < b.count {
                out.append(b[round])
                added = true
                if out.count >= limit { break }
            }
            if !added { break }
            round += 1
        }
        return out
    }

    private static func nextAction(entry: CoachCourse.RosterEntry, exam: ExamPrep.Exam?, daysUntil: Int?,
                                   shaky: [ShakyItem], drills: [DrillQuestion], recentMinutes7d: Double) -> String {
        let openShaky = shaky.filter { !$0.isSolid }
        if let first = openShaky.first {
            if let exam, let d = daysUntil, d <= 21 {
                return "\(exam.kind) in \(d)d — clear weak spot first: \(first.text)"
            }
            return "Clear weak spot: \(first.text)"
        }
        let ungraded = drills.filter { ($0.lastGrade ?? 0) < 2 }
        if !ungraded.isEmpty {
            return "Run a 5-min retrieval drill (\(ungraded.count) questions ready)"
        }
        if let exam, let d = daysUntil, d <= 21, recentMinutes7d < 120 {
            return "\(exam.kind) in \(d)d with only \(Int(recentMinutes7d.rounded()))m in the last 7 days — start a focused review block"
        }
        return "Start a focused \(entry.code) session"
    }
}
