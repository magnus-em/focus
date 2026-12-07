import Charts
import FocusCore
import SwiftUI

/// The week's day stories, built off the main thread for the Week page, then
/// the three weeks before and the day records, for the Exams card.
@MainActor
final class WeekStoryModel: ObservableObject {
    struct Day: Identifiable {
        let date: Date
        let story: DayStory.Story
        var id: Date { date }
    }

    @Published private(set) var days: [Day] = []
    /// The 21 days before `days`, oldest first.
    @Published private(set) var earlier: [Day] = []
    /// Every saved day record, for what each course covered this semester.
    @Published private(set) var records: [CoachDay.Record] = []
    private var task: Task<Void, Never>?
    private var key = ""

    func refresh(endDay: Date, sessions: [WorkSession], live: Set<UUID>, focus: Set<String>, categories: Set<String>) {
        let cal = Calendar.current
        let dates = (0..<28).reversed().compactMap { cal.date(byAdding: .day, value: -$0, to: cal.startOfDay(for: endDay)) }
        guard let rangeStart = dates.first, let lastDay = dates.last,
              let rangeEnd = cal.date(byAdding: .day, value: 1, to: lastDay) else { return }
        let newKey = "\(endDay.timeIntervalSince1970)|\(sessions.count)|\(Int(Date().timeIntervalSince1970 / 300))"
        guard newKey != key else { return }
        key = newKey
        let now = Date()
        let prefixes = ClassCalendar.shared.coursePrefixes
        let allTracked: [DayStory.Tracked] = sessions.compactMap { s in
            let end = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard s.startTime < rangeEnd, end > rangeStart else { return nil }
            return DayStory.Tracked(start: s.startTime, end: end,
                                    label: s.type == .work ? (s.label ?? "Focus") : "Break",
                                    running: live.contains(s.id))
        }
        let eventsByDay = ClassCalendar.shared.classes(from: rangeStart, to: rangeEnd).mapValues { list in
            list.map { DayStory.CalendarEvent(start: $0.start, end: $0.end, title: $0.title) }
        }
        let cachedRecords = CoachDayWorker.shared.records
        let allSpans = ScreenWatcher.shared.spans
        let allNotes = ScreenWatcher.shared.activityNotes
        let ignored = Set(ScreenWatcher.userIgnored.keys)
        let weekDates = Array(dates.suffix(7))
        let beforeDates = Array(dates.prefix(21))
        let weekContext = CoachDayWorker.courseContext(for: weekDates)
        let beforeContext = CoachDayWorker.courseContext(for: beforeDates)

        let build: @Sendable ([Date], CoachCourse.Context) -> [Day] = { slice, context in
            let bgCal = Calendar.current
            return slice.map { day in
                let end = bgCal.date(byAdding: .day, value: 1, to: day)!
                let tracked = allTracked.filter { $0.start < end && $0.end > day }
                let (screen, notes) = ScreenWatcher.macScreen(spans: allSpans, notes: allNotes, ignored: ignored,
                                                              from: day, to: min(end, now))
                let record = cachedRecords[CoachDay.dayKey(day)] ?? CoachDayWorker.loadRecord(for: day)
                let events = eventsByDay[day] ?? []
                let observations = DayStoryModel.observations(for: day)
                return Day(date: day, story: DayStory.build(day: day, now: now, tracked: tracked, record: record,
                                                            observations: observations, events: events, screen: screen,
                                                            notes: notes, focus: focus, coursePrefixes: prefixes,
                                                            categories: categories,
                                                            course: CoachCourse.resolver(observations, context: context)))
            }
        }
        task?.cancel()
        task = Task { [weak self] in
            let built = await Task.detached(priority: .utility) { build(weekDates, weekContext) }.value
            guard !Task.isCancelled, let self else { return }
            self.days = built
            let (older, records) = await Task.detached(priority: .utility) {
                (build(beforeDates, beforeContext), Self.allRecords())
            }.value
            guard !Task.isCancelled else { return }
            self.earlier = older
            self.records = records
        }
    }

    nonisolated private static func allRecords() -> [CoachDay.Record] {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/days", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? decoder.decode(CoachDay.Record.self, from: $0) }
        }
    }
}

/// Where the week's time went against courses, exams and interview prep,
/// and which days still have something to fix.
struct WeekPage: View {
    let endDay: Date
    let sessions: [WorkSession]
    let live: Set<UUID>
    let problems: [ProblemEntry]
    let focus: Set<String>
    @ObservedObject var settings: AppSettings
    var prep: PrepStore? = nil
    var openPrep: (() -> Void)? = nil
    var openCourse: ((String) -> Void)? = nil
    let onSelectDay: (Date) -> Void

    @StateObject private var model = WeekStoryModel()
    private var storyCategories: Set<String> { Set(settings.tags + ["Break", "Sleep"]) }
    @ObservedObject private var calendar = ClassCalendar.shared
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared
    @State private var openLists: Set<String> = []

    private var cal: Calendar { Calendar.current }
    private var start: Date { cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: endDay))! }
    private var end: Date { cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: endDay))! }

    struct CourseRow: Identifiable {
        var code: String
        var category: String
        var minutes: Double
        var days: Int
        var activity: [String: Int]
        var shaky: Int
        var id: String { code }
        var observations: Int { activity.values.reduce(0, +) }
        var practice: Double? {
            guard observations >= 5 else { return nil }
            return Double(["solving", "writing", "coding"].reduce(0) { $0 + (activity[$1] ?? 0) }) / Double(observations)
        }
    }

    /// One row per course across the week; a day that called it "CPSC 323" and
    /// one that called it "CPSC 3231" land on the same row, under the name with more time.
    private var courses: [CourseRow] {
        let names = DayStory.weekCourseNames(model.days.map(\.story.courses))
        var rows: [String: CourseRow] = [:]
        for d in model.days {
            for c in d.story.courses {
                let code = names[c.code] ?? c.code
                var row = rows[code] ?? CourseRow(code: code, category: c.category, minutes: 0, days: 0, activity: [:], shaky: 0)
                row.minutes += c.minutes
                row.days += c.minutes >= 5 ? 1 : 0
                row.shaky += c.shaky.filter { !ExamPrep.onlySaysUnseen($0) }.count
                for (k, v) in c.activity { row.activity[k, default: 0] += v }
                rows[code] = row
            }
        }
        return rows.values.filter { $0.minutes >= 10 }.sorted { $0.minutes > $1.minutes }
    }

    private var trackedByCategory: [(label: String, minutes: Double)] {
        var minutes: [String: Double] = [:]
        for s in sessions where s.isFocus {
            let e = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            let m = max(0, min(e, end).timeIntervalSince(max(s.startTime, start))) / 60
            if m > 0 { minutes[s.label ?? "Focus", default: 0] += m }
        }
        return minutes.map { ($0.key, $0.value) }.sorted { $0.minutes > $1.minutes }
    }

    /// Focus categories with nothing this week, and when they last had time.
    private var quiet: [(label: String, last: Date?)] {
        let tracked = Set(trackedByCategory.map(\.label))
        return settings.tags.filter { focus.contains($0) && !tracked.contains($0) }.map { label in
            (label, sessions.filter { $0.isFocus && ($0.label ?? "Focus") == label && $0.startTime < start }.map(\.startTime).max())
        }
    }

    private var lastLeetCode: Date? {
        let repLast = prep?.reps.map(\.date).max()
        let legacyLast = problems.filter { $0.domain == .swe }.map(\.date).max()
        return [repLast, legacyLast].compactMap { $0 }.max()
    }
    private var prepRepsThisWeek: [PrepRep] {
        (prep?.reps ?? []).filter { $0.date >= start && $0.date < end }
    }
    private var leetCodeThisWeek: Int {
        let fromPrep = prepRepsThisWeek.count
        return fromPrep > 0 ? fromPrep : problems.filter { $0.domain == .swe && $0.date >= start && $0.date < end }.count
    }

    private var dismissed: Set<String> { Set(UserDefaults.standard.stringArray(forKey: DayStoryPage.dismissedKey) ?? []) }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            if let line = headline {
                VStack(alignment: .leading, spacing: 6) {
                    Text("The week in short").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                    Text(line)
                        .font(.system(size: 22, weight: .medium)).lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 720, alignment: .leading)
                }
            }
            if profileStore.isEnabled(.courses) {
                coursesCard
            }
            if profileStore.isEnabled(.interviewPrep), let prep { prepWeekCard(prep) }
            if profileStore.isEnabled(.courses) {
                examsCard
            }
            fixesCard
        }
        .onAppear { model.refresh(endDay: endDay, sessions: sessions, live: live, focus: focus, categories: storyCategories) }
        .onChange(of: endDay) { _, _ in model.refresh(endDay: endDay, sessions: sessions, live: live, focus: focus, categories: storyCategories) }
        .onChange(of: sessions.count) { _, _ in model.refresh(endDay: endDay, sessions: sessions, live: live, focus: focus, categories: storyCategories) }
    }

    /// A judgement, not a recap of the card below: the nearest exam and how
    /// its course went, else the course that got the most, then the goal
    /// that's been quiet longest.
    private var headline: String? {
        var parts: [String] = []
        let rows = profileStore.isEnabled(.courses) ? courses : []
        if let (row, exam) = rows.lazy.compactMap({ r in nextExam(for: r).map { (r, $0) } })
            .min(by: { $0.1.date < $1.1.date }), daysUntil(exam.date) <= 30 {
            var line = "The \(exam.name) is \(examWhen(exam)). \(row.code) had \(durationText(minutes: row.minutes)) on your screen this week"
            if let p = row.practice {
                line += p < 0.25 ? ", mostly reading and asking AI; test yourself more" : p >= 0.5 ? ", much of it solving on your own" : ""
            }
            parts.append(line + ".")
        } else if let top = rows.first {
            var line = "\(top.code) got the most study time (\(durationText(minutes: top.minutes)) on screen)"
            if let p = top.practice {
                line += p < 0.25 ? ", mostly reading and asking AI" : p >= 0.5 ? ", much of it solving on your own" : ""
            }
            parts.append(line + ".")
        } else if let top = trackedByCategory.first {
            parts.append("\(top.label) got the most tracked time: \(durationText(minutes: top.minutes)).")
        }
        if let stale = quiet.compactMap({ q in q.last.map { (q.label, $0) } }).max(by: { $0.1 < $1.1 }) {
            parts.append("Nothing on \(stale.0) since \(stale.1.formatted(.dateTime.month(.abbreviated).day())).")
        }
        if profileStore.isEnabled(.interviewPrep), parts.count < 2, let last = lastLeetCode, leetCodeThisWeek == 0 {
            parts.append("No interview prep logged since \(last.formatted(.dateTime.month(.abbreviated).day())).")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: Interview Prep (7 days)

    private func prepWeekCard(_ prep: PrepStore) -> some View {
        let isCurrentWeek = cal.isDateInToday(endDay)
        let trackMins = prep.trackMinutes(endingOn: endDay)
        let totalMins = trackMins.values.reduce(0, +)
        let minWeekly = Double(prep.state.config.dailyMinMinutes * 7)
        let targetWeekly = Double(prep.state.config.dailyTargetMinutes * 7)
        let dueCount = isCurrentWeek ? prep.focusedDueQueue.count : 0
        let inboxCount = isCurrentWeek ? prep.state.pendingSync.count : 0
        let activeTarget = isCurrentWeek ? prep.activeTargetList : nil
        let ratedCount = prepRepsThisWeek.filter { !$0.unrated }.count
        let weeklyGoalStr: String = {
            func fmt(_ m: Int) -> String { m % 60 == 0 ? "\(m / 60)h" : String(format: "%.1fh", Double(m) / 60.0) }
            return "\(fmt(prep.state.config.dailyMinMinutes * 7))–\(fmt(prep.state.config.dailyTargetMinutes * 7))"
        }()
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle("Interview prep",
                             subtitle: "SWE, Quant & ML across these 7 days · weekly goal \(weeklyGoalStr)")
                Spacer(minLength: 8)
                if let openPrep {
                    Button("Open Prep Hub", action: openPrep)
                        .buttonStyle(.plainHit)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 28) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(PrepClock.minutesLabel(totalMins))
                        .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(totalMins >= minWeekly ? Color.good : .primary)
                    Text(totalMins >= targetWeekly ? "weekly target met"
                         : totalMins >= minWeekly ? "daily floor met · \(PrepClock.minutesLabel(targetWeekly - totalMins)) to target"
                         : "\(PrepClock.minutesLabel(max(0, minWeekly - totalMins))) under \(weeklyGoalStr) floor")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(prepRepsThisWeek.count)")
                        .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    Text(ratedCount == prepRepsThisWeek.count ? "reps logged" : "reps (\(ratedCount) rated)")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
                if let activeTarget {
                    let p = prep.targetProgress(for: activeTarget)
                    let shortName = activeTarget.company.split(separator: " ").first.map(String.init) ?? activeTarget.company
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(p.tier1BasesCold)/\(p.tier1Total)")
                            .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(activeTarget.track.color)
                        Text("\(shortName) Tier-1 cold · \(p.tier1FollowUpsCoded)/\(p.tier1FollowUpsTotal) FU")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    }
                } else if isCurrentWeek && (dueCount > 0 || inboxCount > 0) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(dueCount + inboxCount)")
                            .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(dueCount > 0 ? Color.attention : Color.accentColor)
                        Text([dueCount > 0 ? "\(dueCount) due redos" : nil, inboxCount > 0 ? "\(inboxCount) to rate" : nil]
                             .compactMap { $0 }.joined(separator: " · "))
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 16) {
                ForEach(ProblemDomain.allCases, id: \.self) { track in
                    let m = trackMins[track, default: 0]
                    let reps = prepRepsThisWeek.filter { $0.track == track }.count
                    let share = totalMins > 0 ? m / totalMins : 0
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(track.color).frame(width: 7, height: 7)
                            Text(track.rawValue).font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Text(PrepClock.minutesLabel(m)).font(.system(size: 12)).monospacedDigit().foregroundStyle(Color.secondaryText)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.07))
                                Capsule().fill(track.color).frame(width: m > 0 ? max(4, geo.size.width * CGFloat(share)) : 0)
                            }
                        }
                        .frame(height: 5)
                        Text("\(reps) \(reps == 1 ? "rep" : "reps")").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: Courses and goals

    private var coursesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle("Courses and goals", subtitle: "How long each course was on your screen this week, as Focus saw it, and how you studied it. Below: goals that went quiet.")
            let rows = courses
            if rows.isEmpty {
                Text("No course work seen this week. Course time shows up once cloud AI has seen some study.")
                    .font(.system(size: 13)).foregroundStyle(Color.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if !rows.isEmpty {
                HStack(spacing: 12) {
                    Color.clear.frame(width: 8, height: 1)
                    Text("Course").frame(width: 96, alignment: .leading)
                    Text("On screen").frame(width: 70, alignment: .leading)
                    Text("How you studied").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondaryText)
            }
            ForEach(rows) { row in
                Button { openCourse?(row.code) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Circle().fill(CategoryGroup.shade(of: row.category)).frame(width: 8, height: 8)
                        Text(row.code).font(.system(size: 14, weight: .semibold)).frame(width: 96, alignment: .leading)
                        Text(durationText(minutes: row.minutes)).font(.system(size: 14)).monospacedDigit()
                            .frame(width: 70, alignment: .leading)
                        Text(how(row)).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if openCourse != nil {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plainHit)
                .disabled(openCourse == nil)
            }
            if !quiet.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(quiet.prefix(4), id: \.label) { q in
                        HStack(spacing: 8) {
                            Circle().fill(CategoryGroup.shade(of: q.label)).frame(width: 6, height: 6)
                            Text(q.last.map { "\(q.label): nothing this week, last on \($0.formatted(.dateTime.month(.abbreviated).day()))" }
                                 ?? "\(q.label): never tracked")
                                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func how(_ row: CourseRow) -> String {
        var bits: [String] = []
        bits.append(row.days == 1 ? "on 1 day" : "on \(row.days) days")
        if let p = row.practice {
            let top = row.activity.max { $0.value < $1.value }?.key
            let mostly = ["asking-ai": "mostly asking AI", "reading": "mostly reading", "watching": "mostly watching",
                          "solving": "mostly solving", "writing": "mostly writing", "coding": "mostly coding"][top ?? ""]
            bits.append("\(Int((p * 100).rounded()))% solving problems yourself")
            if let mostly, p < 0.5 { bits.append(mostly) }
        }
        if row.shaky > 0 { bits.append(row.shaky == 1 ? "struggled with 1 topic" : "struggled with \(row.shaky) topics") }
        return bits.joined(separator: " · ")
    }

    private func nextExam(for row: CourseRow) -> ClassCalendar.Exam? {
        calendar.exams.first { $0.covers(row.code) }
    }

    private func daysUntil(_ date: Date) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: Date()), to: cal.startOfDay(for: date)).day ?? 0
    }

    private func examWhen(_ exam: ClassCalendar.Exam) -> String {
        let d = daysUntil(exam.date)
        return d <= 0 ? "today" : d == 1 ? "tomorrow" : "in \(d) days"
    }

    // MARK: Exams

    /// One row per exam on the calendar (only on this week's page: the exams
    /// are the ones still ahead), with the course's time on screen over four
    /// weeks and what the day records saw of it all semester.
    @ViewBuilder
    private var examsCard: some View {
        let exams = Array(calendar.exams.prefix(4))
        if cal.isDateInToday(endDay), !exams.isEmpty {
            let stories = (model.earlier + model.days).map {
                ExamPrep.Day(date: $0.date, courses: $0.story.courses, seen: $0.story.hasCoach)
            }
            let weeks = exams.map { ExamPrep.weeks(of: $0, days: stories, endingOn: endDay) }
            VStack(alignment: .leading, spacing: 16) {
                SectionTitle("Exams", subtitle: "From your calendar, with what Focus saw of each course: time on screen, what you studied and where you got stuck")
                ForEach(Array(exams.enumerated()), id: \.element.id) { i, exam in
                    if i > 0 { Divider() }
                    let coverage = ExamPrep.coverage(of: exam, records: model.records)
                    let lastStudied = ([coverage.lastDay] + stories.filter { d in
                        d.courses.contains { exam.covers($0.code) && $0.minutes >= 5 }
                    }.map(\.date)).compactMap { $0 }.max()
                    examRow(exam, weeks: weeks[i], coverage: coverage, lastStudied: lastStudied)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
            .id("week-exams")
        }
    }

    private func examRow(_ exam: ClassCalendar.Exam, weeks: [ExamPrep.Week],
                         coverage: ExamPrep.Coverage, lastStudied: Date?) -> some View {
        let days = daysUntil(exam.date)
        let color = CategoryGroup.shade(of: exam.category ?? "")
        let plan = exam.plan.filter { $0.date >= cal.startOfDay(for: Date()) }
        return HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Text(days <= 0 ? "Today" : "\(days)")
                    .font(.system(size: days <= 0 ? 15 : 22, weight: .semibold, design: .rounded).monospacedDigit())
                if days > 0 { Text(days == 1 ? "day" : "days").font(.system(size: 11)).foregroundStyle(Color.secondaryText) }
            }
            .frame(width: 52)
            .foregroundStyle(days <= 3 ? Color.attention : .primary)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Circle().fill(color).frame(width: 8, height: 8)
                            Text(exam.name.prefix(1).uppercased() + exam.name.dropFirst()).font(.system(size: 14, weight: .semibold))
                            Text(exam.course.code).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            if let openCourse {
                                Button { openCourse(exam.course.code) } label: {
                                    Text("Open course →")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                                .buttonStyle(.plainHit)
                            }
                        }
                        Text(exam.timeConfirmed
                             ? exam.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                             : exam.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) + ", time not confirmed")
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        (Text("Your plan  ").fontWeight(.medium)
                         + Text(plan.isEmpty ? "nothing on your calendar to prepare for it yet"
                                : plan.map { "\($0.date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())): \($0.what)" }
                                    .joined(separator: " · ")))
                            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    studyTime(weeks, lastStudied: lastStudied)
                }
                coverageView(exam, coverage)
            }
        }
    }

    /// The last 7 days as a number and the three weeks before in words
    /// (review 11/16: unlabeled bars made the reader guess at "almost nothing").
    private func studyTime(_ weeks: [ExamPrep.Week], lastStudied: Date?) -> some View {
        let recent = weeks.last?.minutes ?? 0
        let before = weeks.dropLast()
        let beforeMinutes = before.reduce(0) { $0 + $1.minutes }
        let beforeText = model.earlier.isEmpty ? " "
            : !before.contains(where: \.seen) ? "no screen summaries the 3 weeks before"
            : beforeMinutes >= 1 ? "\(durationText(minutes: beforeMinutes)) in the 3 weeks before" : "none in the 3 weeks before"
        return VStack(alignment: .trailing, spacing: 1) {
            Text(recent >= 1 ? durationText(minutes: recent) : "None")
                .font(.system(size: 15, weight: .semibold).monospacedDigit())
            Text("on screen, last 7 days").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            Text(beforeText).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                .help(before.map { w in
                    "Week of \(w.start.formatted(.dateTime.month(.abbreviated).day())): "
                        + (w.seen ? durationText(minutes: w.minutes) : "no screen summaries")
                }.joined(separator: "\n"))
            if recent < 1, let lastStudied {
                Text("last on \(lastStudied.formatted(.dateTime.month(.abbreviated).day()))")
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            }
        }
    }

    /// Where you got stuck first: three weeks out, what's still shaky matters
    /// more than what's been done (review 11/16).
    @ViewBuilder
    private func coverageView(_ exam: ClassCalendar.Exam, _ coverage: ExamPrep.Coverage) -> some View {
        if coverage.topics.isEmpty && coverage.stuck.isEmpty {
            Text(model.earlier.isEmpty ? " " : "Focus's day summaries haven't seen study for \(exam.course.code) yet.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if !coverage.stuck.isEmpty {
                    let stuckKey = exam.id + "|stuck"
                    let stuck = openLists.contains(stuckKey) ? coverage.stuck : Array(coverage.stuck.prefix(3))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Where you got stuck this semester, newest first")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondaryText)
                        ForEach(Array(stuck.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(item.day.formatted(.dateTime.month(.abbreviated).day()))
                                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.secondaryText)
                                    .frame(width: 44, alignment: .leading)
                                Text(item.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: 676, alignment: .leading)
                            }
                        }
                        if coverage.stuck.count > 3 { showAll(stuckKey, count: coverage.stuck.count) }
                    }
                }
                if !coverage.topics.isEmpty {
                    let topicsKey = exam.id + "|topics"
                    let open = openLists.contains(topicsKey)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("What you studied this semester, on \(coverage.days) \(coverage.days == 1 ? "day" : "days"), newest first")
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondaryText)
                        // Whole topics only (review 11/16: a line limit cut "set-associative ca…").
                        let shown = open ? coverage.topics : Array(coverage.topics.prefix(8))
                        let more = coverage.topics.count > 8
                        FlowLayout(spacing: 5) {
                            ForEach(Array(shown.enumerated()), id: \.offset) { i, topic in
                                Text(topic.text + (i < shown.count - 1 || more ? " ·" : ""))
                                    .font(.system(size: 13)).fixedSize()
                            }
                            if more {
                                showAll(topicsKey, count: coverage.topics.count,
                                        label: open ? "Show fewer" : "\(coverage.topics.count - shown.count) more")
                            }
                        }
                        .frame(maxWidth: 720, alignment: .leading)
                    }
                }
            }
        }
    }

    private func showAll(_ key: String, count: Int, label: String? = nil) -> some View {
        let open = openLists.contains(key)
        return Button {
            if open { openLists.remove(key) } else { openLists.insert(key) }
        } label: {
            HStack(spacing: 4) {
                Text(label ?? (open ? "Show fewer" : "Show all \(count)"))
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
            }
        }
        .buttonStyle(.plainHit).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.secondaryText)
        .frame(minHeight: 36).padding(.vertical, -10)
    }

    // MARK: Days to fix

    @ViewBuilder
    private var fixesCard: some View {
        let hidden = dismissed
        let days = model.days.reversed().compactMap { d -> (Date, [DayStory.Fix])? in
            let fixes = d.story.fixes.filter { !hidden.contains($0.id) }
            return fixes.isEmpty ? nil : (d.date, fixes)
        }
        if !days.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Days with something to fix", subtitle: "Days where your log disagrees with your calendar or with what the screen saw. Open one to fix it on its Day page.")
                ForEach(days, id: \.0) { day, fixes in
                    HStack(spacing: 12) {
                        Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                            .font(.system(size: 13, weight: .medium)).frame(width: 140, alignment: .leading)
                        Text(summary(fixes)).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("Open") { onSelectDay(day) }
                            .buttonStyle(.plainHit).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accentColor)
                            .frame(minHeight: 36)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
        }
    }

    private func summary(_ fixes: [DayStory.Fix]) -> String {
        let minutes = fixes.reduce(0) { $0 + $1.minutes }
        let calendarCount = fixes.filter { if case .calendar = $0.kind { return true }; return false }.count
        let untracked = fixes.filter { if case .untracked = $0.kind { return true }; return false }.count
        let screen = fixes.count - calendarCount - untracked
        var bits = ["\(fixes.count == 1 ? "1 thing" : "\(fixes.count) things"), \(durationText(minutes: minutes)) in all"]
        if calendarCount > 0 { bits.append(calendarCount == 1 ? "a class tracked as something else" : "\(calendarCount) classes tracked as something else") }
        if untracked > 0 { bits.append(untracked == 1 ? "1 gap with nothing logged" : "\(untracked) gaps with nothing logged") }
        if screen > 0 { bits.append(screen == 1 ? "1 stretch the screen saw differently" : "\(screen) stretches the screen saw differently") }
        return bits.joined(separator: " · ")
    }
}

/// Focus hours over a week, month, quarter or year. Bars are hours per day
/// at every zoom (a day, or a week's/month's daily average) so the goal line
/// reads the same everywhere.
struct FocusHistorySection: View {
    let sessions: [WorkSession]
    let goalHours: Double

    enum Range: String, CaseIterable, Identifiable {
        case week = "Week", month = "Month", quarter = "3 Months", year = "Year"
        var id: String { rawValue }
    }

    /// One category's slice of one bar, in stack order. Bars split by category (user, 11/15: the three groups were
    /// "too broad for this sort of graph"), drawn in shades of their group.
    struct Segment: Identifiable {
        let start: Date
        let label: String
        let hoursPerDay: Double
        /// Nothing stacked above it, so it keeps its full height.
        let isTop: Bool
        var id: String { "\(start.timeIntervalSince1970)|\(label)" }
    }

    /// A category over the whole range, in stack order (bottom first):
    /// School, Career, Learning & projects, each in `CategoryGroup.stackOrder`,
    /// then blocks without a category.
    struct Series: Identifiable {
        let label: String
        /// nil for focus blocks saved without a category (21.8 h, May to 11/7).
        let group: CategoryGroup?
        let minutes: Double
        var id: String { label }
    }

    static let noCategory = "No category"

    /// A neutral grey on top of the stack, so blocks without a category don't
    /// borrow a group's colour.
    private static let noCategoryColor = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.58, green: 0.58, blue: 0.58, alpha: 1)
            : NSColor(srgbRed: 0.74, green: 0.75, blue: 0.78, alpha: 1)
    })

    private static func color(_ label: String) -> Color {
        label == noCategory ? noCategoryColor : CategoryGroup.shade(of: label)
    }

    struct Summary {
        var segments: [Segment] = []
        var series: [Series] = []
        var buckets: [Date] = []
        var tallest: Double = 0
        var totalMinutes: Double = 0
        var days = 0
        var daysAtGoal = 0
        var previousPerDay: Double?
    }

    @AppStorage("focusHistoryRange") private var range: Range = .month
    @State private var summary = Summary()
    @State private var selected: Date?
    @State private var plotHeight: CGFloat = 170

    private var unit: Calendar.Component {
        switch range {
        case .week, .month: return .day
        case .quarter: return .weekOfYear
        case .year: return .month
        }
    }

    private var yStep: Double {
        let raw = max(summary.tallest, goalHours) * 1.08
        return raw <= 4 ? 1 : raw <= 8 ? 2 : raw <= 20 ? 5 : 10
    }
    private var yTop: Double { max(yStep, (max(summary.tallest, goalHours) * 1.08 / yStep).rounded(.up) * yStep) }
    private var hoursPerPoint: Double { yTop / Double(max(plotHeight, 1)) }

    private var span: String {
        switch range {
        case .week: "week"
        case .month: "month"
        case .quarter: "3 months"
        case .year: "year"
        }
    }

    /// A slice as drawn. Every slice is at least 4 pt tall, the extra taken
    /// from the bar's largest slice so the bar's height stays true (a 4-minute
    /// slice was a hairline that read as a border); a bar too short to pay for
    /// that keeps its true slices. Two slices both 6 pt or taller leave 1.5 pt
    /// of page between them; a smaller one sits flush, so it doesn't float.
    struct Drawn: Identifiable {
        let segment: Segment
        let low: Double
        let high: Double
        var id: String { segment.id }
    }

    private var drawn: [Drawn] {
        let minimum = 4 * hoursPerPoint, gap = 1.5 * hoursPerPoint
        var out: [Drawn] = []
        for bar in Dictionary(grouping: summary.segments, by: \.start).values {
            var heights = bar.map { max($0.hoursPerDay, minimum) }
            let extra = zip(heights, bar).reduce(0) { $0 + $1.0 - $1.1.hoursPerDay }
            if let big = heights.indices.max(by: { heights[$0] < heights[$1] }), heights[big] - extra >= minimum * 2 {
                heights[big] -= extra
            } else {
                heights = bar.map(\.hoursPerDay)
            }
            var low = 0.0
            for (i, (s, h)) in zip(bar, heights).enumerated() {
                let roomy = h >= minimum * 1.5 && i + 1 < heights.count && heights[i + 1] >= minimum * 1.5
                out.append(Drawn(segment: s, low: low, high: low + h - (roomy ? gap : 0)))
                low += h
            }
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                SectionTitle("How much you focused",
                             subtitle: "Focus hours a day on your timer, by category. Class, life time and breaks don't count. Hover a bar for details.")
                Spacer()
                Picker("Range", selection: $range) {
                    ForEach(Range.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 280)
            }
            if summary.days == 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("No focus blocks logged yet")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Start working normally — Focus tracks your sessions from the menu bar and charts your daily hours, goal streak, and category split here.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.background.secondary))
            } else {
                facts
                chart.frame(height: 200)
                if !summary.series.isEmpty {
                    legend
                }
            }
        }
        .onAppear(perform: refresh)
        .onChange(of: range) { _, _ in selected = nil; refresh() }
        .onChange(of: sessions.count) { _, _ in refresh() }
    }

    private var facts: some View {
        let perDay = summary.days > 0 ? summary.totalMinutes / Double(summary.days) : 0
        return HStack(alignment: .top, spacing: 36) {
            fact("Total", durationText(minutes: summary.totalMinutes), "over \(summary.days) day\(summary.days == 1 ? "" : "s")")
            fact("Per day", durationText(minutes: perDay), comparison(perDay))
            fact("Days at your \(goalHours.formatted())h goal", "\(summary.daysAtGoal) of \(summary.days)",
                 summary.days > 0 ? "\(Int((Double(summary.daysAtGoal) / Double(summary.days) * 100).rounded()))% of days" : "")
            Spacer(minLength: 0)
        }
    }

    private func comparison(_ perDay: Double) -> String {
        guard let prev = summary.previousPerDay, prev > 0 else { return "No earlier \(range.rawValue.lowercased()) to compare" }
        let change = (perDay - prev) / prev
        let pct = Int((abs(change) * 100).rounded())
        let span = range == .quarter ? "3 months" : range.rawValue.lowercased()
        if pct < 3 { return "About the same as the \(span) before" }
        return "\(change > 0 ? "Up" : "Down") \(pct)% from \(durationText(minutes: prev)) the \(span) before"
    }

    private func fact(_ label: String, _ value: String, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
            Text(value).font(.system(size: 22, weight: .semibold)).monospacedDigit()
            Text(caption).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 240, alignment: .leading)
    }

    private var chart: some View {
        let ticks = Array(stride(from: 0, through: yTop, by: yStep))
        let clearance = 14 * hoursPerPoint
        return Chart {
            ForEach(drawn) { d in
                BarMark(x: .value("When", d.segment.start, unit: unit), yStart: .value("From", d.low), yEnd: .value("To", d.high))
                    .foregroundStyle(Self.color(d.segment.label))
                    .cornerRadius(d.segment.isTop ? 3 : 0)
                    .opacity(selected == nil || Calendar.current.isDate(d.segment.start, equalTo: selected!, toGranularity: unit) ? 1 : 0.4)
            }
            RuleMark(y: .value("Goal", goalHours))
                .foregroundStyle(Color.secondaryText.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            if let s = selected, let bucket = summary.buckets.last(where: { $0 <= s }) {
                RuleMark(x: .value("When", bucket, unit: unit))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        readout(bucket)
                    }
            }
        }
        .chartYScale(domain: 0...yTop)
        .chartXSelection(value: $selected)
        .chartPlotStyle { plot in
            plot.onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { plotHeight = $0 }
        }
        .chartYAxis {
            // The goal's label sits in the axis, where no bar can cover it.
            AxisMarks(position: .leading, values: ticks) { v in
                AxisGridLine()
                AxisValueLabel {
                    if let h = v.as(Double.self), abs(h - goalHours) >= clearance { Text("\(h.formatted())h") }
                }
            }
            AxisMarks(position: .leading, values: [goalHours]) { _ in
                AxisValueLabel { Text("\(goalHours.formatted())h goal") }
            }
        }
        .chartXAxis {
            switch range {
            case .week: AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) }
            case .month: AxisMarks(values: .stride(by: .day, count: 7)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated).day(), centered: true) }
            case .quarter: AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) }
            case .year: AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true) }
            }
        }
    }

    /// Each group's name, then its categories with their total over the range.
    /// A group wraps as one piece, so a category never lands on a row away from
    /// its group's name.
    private var legend: some View {
        let groups = summary.series.reduce(into: [[Series]]()) { out, s in
            if let last = out.last?.last, last.group == s.group { out[out.count - 1].append(s) } else { out.append([s]) }
        }
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            FlowLayout(spacing: 10) {
                ForEach(groups, id: \.first!.id) { members in
                    HStack(spacing: 12) {
                        Text(members[0].group?.displayName ?? "Other").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.secondaryText)
                        ForEach(members) { s in
                            HStack(spacing: 5) {
                                RoundedRectangle(cornerRadius: 2).fill(Self.color(s.label)).frame(width: 9, height: 9)
                                Text(s.label).font(.system(size: 12))
                                Text(durationText(minutes: s.minutes)).font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                    }
                    .padding(.trailing, 14)
                    .fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text("Totals for the \(span)").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                .fixedSize()
        }
    }

    private func readout(_ bucket: Date) -> some View {
        let parts = Array(summary.segments.filter { $0.start == bucket }.reversed())
        let total = parts.reduce(0) { $0 + $1.hoursPerDay }
        let when: String = switch range {
        case .week, .month: bucket.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .quarter: "Week of " + bucket.formatted(.dateTime.month(.abbreviated).day())
        case .year: bucket.formatted(.dateTime.month(.wide).year())
        }
        return VStack(alignment: .leading, spacing: 3) {
            Text(when).font(.system(size: 12, weight: .semibold))
            Text(durationText(minutes: total * 60) + (unit == .day ? "" : " a day")).font(.system(size: 12)).monospacedDigit()
            ForEach(parts) { p in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(Self.color(p.label)).frame(width: 8, height: 8)
                    Text(p.label).font(.system(size: 11, weight: .medium))
                    Text(durationText(minutes: p.hoursPerDay * 60)).font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.background.secondary))
    }

    private func refresh() {
        summary = Self.build(sessions: sessions, range: range, unit: unit, goalHours: goalHours)
    }

    static func build(sessions: [WorkSession], range: Range, unit: Calendar.Component, goalHours: Double,
                      now: Date = Date(), calendar cal: Calendar = .current) -> Summary {
        let today = cal.startOfDay(for: now)
        let tomorrow = cal.date(byAdding: .day, value: 1, to: today)!
        let periodStart: Date = switch range {
        case .week: cal.date(byAdding: .day, value: -6, to: today)!
        case .month: cal.date(byAdding: .day, value: -29, to: today)!
        case .quarter: cal.dateInterval(of: .weekOfYear, for: cal.date(byAdding: .weekOfYear, value: -12, to: today)!)!.start
        case .year: cal.dateInterval(of: .month, for: cal.date(byAdding: .month, value: -11, to: today)!)!.start
        }
        let previousStart = cal.date(byAdding: .day, value: -(cal.dateComponents([.day], from: periodStart, to: tomorrow).day ?? 0), to: periodStart)!

        let focus = sessions.filter(\.isFocus)
        guard let firstDay = focus.map({ cal.startOfDay(for: $0.startTime) }).min() else { return Summary() }

        var byDay: [Date: [String: Double]] = [:]
        for s in focus {
            let trimmed = s.label?.trimmingCharacters(in: .whitespaces) ?? ""
            let label = trimmed.isEmpty ? noCategory : trimmed
            var a = max(s.startTime, previousStart)
            let end = min(s.startTime.addingTimeInterval(s.durationMinutes * 60), now)
            while a < end {
                let day = cal.startOfDay(for: a)
                let next = cal.date(byAdding: .day, value: 1, to: day)!
                byDay[day, default: [:]][label, default: 0] += min(end, next).timeIntervalSince(a) / 60
                a = next
            }
        }

        var out = Summary()
        let start = max(periodStart, firstDay)
        var rangeTotals: [String: Double] = [:]
        var day = start
        while day < tomorrow {
            let m = byDay[day]?.values.reduce(0, +) ?? 0
            for (k, v) in byDay[day] ?? [:] { rangeTotals[k, default: 0] += v }
            out.totalMinutes += m
            out.days += 1
            if m >= goalHours * 60 { out.daysAtGoal += 1 }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        let rank = Dictionary(uniqueKeysWithValues: CategoryGroup.allCases.enumerated().map { ($1, $0) })
        out.series = rangeTotals.filter { $0.value >= 1 }
            .map { Series(label: $0.key, group: $0.key == noCategory ? nil : CategoryGroup.of($0.key, isLife: false), minutes: $0.value) }
            .sorted { a, b in
                let ra = a.group.map { rank[$0]! } ?? rank.count, rb = b.group.map { rank[$0]! } ?? rank.count
                let order = CategoryGroup.stackOrder
                let oa = order.firstIndex { $0.caseInsensitiveCompare(a.label) == .orderedSame } ?? order.count
                let ob = order.firstIndex { $0.caseInsensitiveCompare(b.label) == .orderedSame } ?? order.count
                return (ra, oa, -a.minutes, a.label) < (rb, ob, -b.minutes, b.label)
            }

        var bucket = cal.dateInterval(of: unit, for: start)!.start
        while bucket < tomorrow {
            let next = cal.date(byAdding: unit, value: 1, to: bucket)!
            let from = max(bucket, start), to = min(next, tomorrow)
            let days = max(1, cal.dateComponents([.day], from: from, to: to).day ?? 1)
            var totals: [String: Double] = [:]
            var d = from
            while d < to {
                for (k, v) in byDay[d] ?? [:] { totals[k, default: 0] += v }
                d = cal.date(byAdding: .day, value: 1, to: d)!
            }
            out.buckets.append(bucket)
            let slices = out.series.compactMap { s in totals[s.label].map { (s.label, $0 / 60 / Double(days)) } }.filter { $0.1 > 0 }
            for (i, (label, hours)) in slices.enumerated() {
                out.segments.append(Segment(start: bucket, label: label, hoursPerDay: hours, isTop: i == slices.count - 1))
            }
            out.tallest = max(out.tallest, slices.reduce(0) { $0 + $1.1 })
            bucket = next
        }

        if firstDay < periodStart {
            let from = max(previousStart, firstDay)
            var m = 0.0, n = 0
            var d = from
            while d < periodStart { m += byDay[d]?.values.reduce(0, +) ?? 0; n += 1; d = cal.date(byAdding: .day, value: 1, to: d)! }
            if n > 0 { out.previousPerDay = m / Double(n) }
        }
        return out
    }
}
