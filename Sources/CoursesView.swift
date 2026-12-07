import FocusCore
import SwiftUI

/// Courses & Finals Command Center:
/// Per-course study pages aggregating semester day records, upcoming exam plans,
/// a persistent Misconception / Shaky Notebook, pull-based Finals Drills with
/// confidence calibration, and an editable multi-semester Course Roster.
struct CoursesView: View {
    @ObservedObject private var hub = CourseHubStore.shared
    @ObservedObject private var roster = CourseRosterStore.shared
    @ObservedObject var timerManager: TimerManager
    var recallStore: RecallStore? = nil
    var initialCourseCode: String? = nil
    var openAsk: (String, String?) -> Void

    @State private var selectedCode: String?
    @State private var drillCourse: CourseHub.CourseSummary?
    @State private var manageRoster = false
    @State private var newTopicText = ""

    private var selected: CourseHub.CourseSummary? {
        if let code = selectedCode, let match = hub.courses.first(where: { $0.entry.code == code }) {
            return match
        }
        return hub.courses.first
    }

    var body: some View {
        HStack(spacing: 0) {
            courseListSidebar
                .frame(width: 260)
            Divider().opacity(0.5)
            detailArea
        }
        .onAppear {
            hub.refresh()
            if let initialCourseCode {
                selectedCode = initialCourseCode
            } else if selectedCode == nil {
                selectedCode = hub.courses.first?.entry.code
            }
        }
        .onChange(of: initialCourseCode) { _, code in
            if let code { selectedCode = code }
        }
        .onChange(of: hub.courses) { _, next in
            if selectedCode == nil || !next.contains(where: { $0.entry.code == selectedCode }) {
                selectedCode = next.first?.entry.code
            }
        }
        .sheet(item: $drillCourse) { course in
            CourseDrillSheet(course: course, recallStore: recallStore, openAsk: openAsk)
        }
        .sheet(isPresented: $manageRoster) {
            CourseRosterSheet()
        }
    }

    // MARK: - Left Course List

    private var courseListSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Courses")
                        .font(.system(size: 18, weight: .semibold))
                    Text(roster.doc.currentSemester)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button { manageRoster = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .iconTarget(32, height: 32)
                }
                .buttonStyle(.plainHit)
                .help("Edit course roster & semester")
            }
            .padding(16)

            Divider().opacity(0.4)

            ScrollView {
                VStack(spacing: 6) {
                    ForEach(hub.courses) { course in
                        courseSidebarRow(course)
                    }
                }
                .padding(10)
            }
        }
        .background(Color.primary.opacity(0.02))
    }

    private func courseSidebarRow(_ course: CourseHub.CourseSummary) -> some View {
        let isSel = selected?.entry.code == course.entry.code
        let tint = categoryColor(course.entry.category)
        return Button { selectedCode = course.entry.code } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(tint).frame(width: 8, height: 8)
                    Text(course.entry.code)
                        .font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    if let days = course.daysUntilExam {
                        Text(days == 0 ? "Today" : "\(days)d")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(days <= 7 ? Color.orange : Color.secondaryText)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill((days <= 7 ? Color.orange : Color.secondaryText).opacity(0.14)))
                    }
                }
                Text(course.entry.name)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    if course.openShakyCount > 0 {
                        Label("\(course.openShakyCount) shaky", systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.orange)
                    }
                    if course.pendingDrillCount > 0 {
                        Text("\(course.pendingDrillCount) drills")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    if course.recentMinutes7d >= 1 {
                        Text(durationText(minutes: course.recentMinutes7d) + " / 7d")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSel ? tint.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHit)
    }

    // MARK: - Detail Area

    @ViewBuilder
    private var detailArea: some View {
        if let course = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    heroCard(course)
                    shakyNotebookCard(course)
                    topicsCard(course)
                    if let digest = course.latestDigest {
                        digestCard(digest, course: course)
                    }
                }
                .padding(28)
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 10) {
                Text("No active courses")
                    .font(.system(size: 16, weight: .semibold))
                Button("Manage courses") { manageRoster = true }
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func heroCard(_ course: CourseHub.CourseSummary) -> some View {
        let tint = categoryColor(course.entry.category)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(course.entry.code)
                            .font(.system(size: 24, weight: .semibold))
                        Text(course.entry.category)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(tint.opacity(0.15)))
                    }
                    Text(course.entry.name)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                if let exam = course.nextExam, let days = course.daysUntilExam {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(exam.kind) in \(days) day\(days == 1 ? "" : "s")")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(days <= 10 ? Color.orange : .primary)
                        Text(exam.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                    }
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "arrow.right.circle.fill")
                    .foregroundStyle(tint)
                Text(course.recommendedAction)
                    .font(.system(size: 13.5, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.08)))

            HStack(spacing: 10) {
                Button {
                    timerManager.switchTo(course.entry.category)
                } label: {
                    Label("Start \(course.entry.code)", systemImage: "play.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint))
                }
                .buttonStyle(.plainHit)

                Button { drillCourse = course } label: {
                    Label(course.drillQuestions.isEmpty ? "No drills yet" : "Finals drill (\(course.drillQuestions.count))",
                          systemImage: "brain.head.profile")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plainHit)
                .disabled(course.drillQuestions.isEmpty)

                Button {
                    openAsk("Quiz me one question at a time on my weakest \(course.entry.code) (\(course.entry.name)) concepts before the exam.",
                            "Course: \(course.entry.code) \(course.entry.name)")
                } label: {
                    Label("Ask Focus to quiz me", systemImage: "sparkles")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)

                Spacer()
            }

            if let exam = course.nextExam, !exam.plan.isEmpty {
                Divider().opacity(0.4)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Calendar prep plan")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                    ForEach(exam.plan, id: \.date) { step in
                        HStack(spacing: 8) {
                            Text(step.date.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                                .frame(width: 52, alignment: .leading)
                            Text(step.what)
                                .font(.system(size: 12.5))
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func shakyNotebookCard(_ course: CourseHub.CourseSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Misconception & shaky notebook")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Concepts flagged shaky across your nightly day records. Mark solid once you can derive them cold.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                if course.openShakyCount > 0 {
                    Text("\(course.openShakyCount) open")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.orange)
                }
            }

            if course.shaky.isEmpty {
                Text("No shaky concepts logged yet for \(course.entry.code). As Focus writes nightly day records from your study sessions, weak spots collect here automatically.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(course.shaky) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Button { hub.toggleShakySolid(item.id) } label: {
                                Image(systemName: item.isSolid ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 15))
                                    .foregroundStyle(item.isSolid ? Color.good : Color.orange)
                                    .iconTarget(28, height: 28)
                            }
                            .buttonStyle(.plainHit)
                            .help(item.isSolid ? "Mark shaky again" : "Mark solid")

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.text)
                                    .font(.system(size: 13))
                                    .strikethrough(item.isSolid)
                                    .foregroundStyle(item.isSolid ? Color.secondaryText : .primary)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("Last seen \(item.lastSeen.formatted(date: .abbreviated, time: .omitted))" + (item.mentions > 1 ? " · flagged \(item.mentions)×" : ""))
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.secondaryText)
                            }
                            Spacer()
                            if let prep = PrepStore.shared {
                                let promoted = prep.isCourseShakyPromoted(course: course.entry.code, text: item.text)
                                Button {
                                    _ = prep.promoteCourseShakyToFundamental(
                                        course: course.entry.code,
                                        text: item.text,
                                        category: course.entry.category
                                    )
                                } label: {
                                    Text(promoted ? "In Prep ✓" : "Add to Prep")
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(promoted ? Color.good : .primary)
                                        .padding(.horizontal, 9)
                                        .frame(height: 26)
                                        .background(Capsule().fill(promoted ? Color.good.opacity(0.14) : Color.primary.opacity(0.07)))
                                }
                                .buttonStyle(.plainHit)
                                .disabled(promoted)
                                .help("Promote this misconception into your permanent Interview Prep fundamentals bank")
                            }
                            Button {
                                openAsk("Walk me through this \(course.entry.code) weak spot and quiz me on it: \(item.text)",
                                        "Course: \(course.entry.code) \(course.entry.name)")
                            } label: {
                                Text("Explain & quiz")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .padding(.horizontal, 9)
                                    .frame(height: 26)
                                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                            }
                            .buttonStyle(.plainHit)

                            Button { hub.dismissShaky(item.id) } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.secondaryText)
                                    .iconTarget(24, height: 24)
                            }
                            .buttonStyle(.plainHit)
                            .help("Dismiss")
                        }
                        .padding(.vertical, 8)
                        if item.id != course.shaky.last?.id { Divider().opacity(0.35) }
                    }
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func topicsCard(_ course: CourseHub.CourseSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Semester topics")
                        .font(.system(size: 15, weight: .semibold))
                    Text("\(course.topics.count) topics covered across \(course.totalDaysStudied) study day\(course.totalDaysStudied == 1 ? "" : "s"). Add syllabus items you still need to review.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
            }

            if !course.topics.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 180), spacing: 8)], alignment: .leading, spacing: 8) {
                    ForEach(course.topics) { t in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(t.hasShaky ? Color.orange : (t.daysSeen == 0 ? Color.secondaryText.opacity(0.4) : Color.good))
                                .frame(width: 6, height: 6)
                            Text(t.name)
                                .font(.system(size: 12))
                                .lineLimit(2)
                            Spacer(minLength: 2)
                            if t.daysSeen > 0 {
                                Text("\(t.daysSeen)d")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Add syllabus topic (e.g. Pumping lemma, Page tables)…", text: $newTopicText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { addTopic(for: course) }
                Button("Add") { addTopic(for: course) }
                    .disabled(newTopicText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func digestCard(_ digest: String, course: CourseHub.CourseSummary) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Latest study digest")
                .font(.system(size: 14, weight: .semibold))
            Text(digest)
                .font(.system(size: 13))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func addTopic(for course: CourseHub.CourseSummary) {
        hub.addTopic(course: course.entry.code, topic: newTopicText)
        newTopicText = ""
    }
}

// MARK: - Pull-Based Finals Retrieval Drill

private struct CourseDrillSheet: View {
    @Environment(\.dismiss) private var dismiss
    let course: CourseHub.CourseSummary
    var recallStore: RecallStore?
    var openAsk: (String, String?) -> Void

    @State private var index = 0
    @State private var attempt = ""
    @State private var confidence = 1
    @State private var revealed = false
    @State private var completedCount = 0
    @State private var promoteMissed = true

    private var questions: [CourseHub.DrillQuestion] {
        Array(course.drillQuestions.prefix(5))
    }

    private var current: CourseHub.DrillQuestion? {
        questions.indices.contains(index) ? questions[index] : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(course.entry.code) Finals Drill")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Pull-based retrieval from your real study sessions & shaky notebook")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Text("\(min(index + 1, max(1, questions.count))) / \(questions.count)")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
                Button("Done") { dismiss() }
            }

            if let q = current {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Text(q.topic)
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(Capsule().fill(categoryColor(course.entry.category).opacity(0.15)))
                            Text(q.source)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                        }

                        AutoSizingMathView(content: q.prompt, fontSize: 15)
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.secondary))

                        if !revealed {
                            TextField("Write your recall from memory before revealing…", text: $attempt, axis: .vertical)
                                .textFieldStyle(.roundedBorder)
                                .lineLimit(3...6)

                            HStack(spacing: 10) {
                                Text("How sure are you?")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(Color.secondaryText)
                                Picker("Confidence", selection: $confidence) {
                                    Text("Not sure").tag(0)
                                    Text("Fairly").tag(1)
                                    Text("Sure").tag(2)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 240)
                                Spacer()
                                Button("Reveal answer") { revealed = true }
                                    .buttonStyle(.borderedProminent)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Reference answer")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(Color.secondaryText)
                                AutoSizingMathView(content: q.answer, fontSize: 14)
                            }
                            .padding(14)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.good.opacity(0.08)))

                            HStack(spacing: 10) {
                                Toggle("Add missed to Recall cards", isOn: $promoteMissed)
                                    .font(.system(size: 12))
                                Spacer()
                                Button("Ask Focus") {
                                    dismiss()
                                    openAsk("Explain this \(course.entry.code) question in depth: \(q.prompt)",
                                            "My attempt: \(attempt)")
                                }
                            }

                            HStack(spacing: 10) {
                                gradeButton("Forgot", grade: 0, color: .red)
                                gradeButton("Partial", grade: 1, color: .orange)
                                gradeButton("Got it", grade: 2, color: Color.good)
                            }
                        }
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 32))
                        .foregroundStyle(Color.good)
                    Text("Drill complete (\(completedCount) checked)")
                        .font(.system(size: 16, weight: .semibold))
                    Text("Your confidence calibration and weak spots have been updated.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.secondaryText)
                    Button("Close") { dismiss() }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(22)
        .frame(width: 640, height: 540)
        .onAppear {
            FocusActivityTracker.shared.set(.init(
                category: course.entry.category, title: "\(course.entry.code) Finals Drill",
                summary: "Active retrieval practice for \(course.entry.name)", course: course.entry.code,
                source: "in-app:course-drill"
            ))
        }
        .onDisappear {
            FocusActivityTracker.shared.clear(source: "in-app:course-drill")
        }
    }

    private func gradeButton(_ title: String, grade: Int, color: Color) -> some View {
        Button {
            guard let q = current else { return }
            CourseHubStore.shared.recordDrillResult(
                question: q, confidence: confidence, grade: grade,
                recallStore: promoteMissed ? recallStore : nil
            )
            completedCount += 1
            attempt = ""
            confidence = 1
            revealed = false
            index += 1
        } label: {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(color.opacity(0.14)))
        }
        .buttonStyle(.plainHit)
    }
}

// MARK: - Manage Multi-Semester Course Roster

struct CourseRosterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var roster = CourseRosterStore.shared

    @State private var newCode = ""
    @State private var newName = ""
    @State private var newCategory = WorkspaceProfileStore.shared.profile.focusTagNames.first ?? "Coursework"
    @State private var newAliases = ""
    @State private var nextSemesterName = "Spring 2027"
    @State private var showNewSemester = false

    private var categoryChoices: [String] {
        let focus = WorkspaceProfileStore.shared.profile.focusTagNames
        return focus.contains("Reading") ? focus : focus + ["Reading"]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Course roster · \(roster.doc.currentSemester)")
                        .font(.system(size: 18, weight: .semibold))
                    Text("Synced across devices. Drives calendar class detection, exams, Wrong? picker, and AI summaries.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button("Scan calendar") { roster.scanCalendarForNewCourses() }
                Button("New semester…") { showNewSemester = true }
            }

            if !roster.discoveredCalendarCodes.isEmpty {
                HStack(spacing: 6) {
                    Text("Found on calendar:")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                    ForEach(roster.discoveredCalendarCodes, id: \.self) { code in
                        Button("+ \(code)") {
                            newCode = code
                            let fallback = WorkspaceProfileStore.shared.profile.focusTagNames.first ?? "Coursework"
                            if let guessed = StudyRecall.courseCategory(code), categoryChoices.contains(guessed) {
                                newCategory = guessed
                            } else {
                                newCategory = fallback
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            List {
                Section("Active courses") {
                    ForEach(roster.activeEntries) { entry in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(entry.code) — \(entry.name)")
                                    .font(.system(size: 13, weight: .semibold))
                                Text("Category: \(entry.category)" + (entry.aliases.isEmpty ? "" : " · Aliases: \(entry.aliases.joined(separator: ", "))"))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.secondaryText)
                            }
                            Spacer()
                            Button("Archive") { roster.setArchived(entry.id, archived: true) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                if !roster.archivedEntries.isEmpty {
                    Section("Archived") {
                        ForEach(roster.archivedEntries) { entry in
                            HStack {
                                Text("\(entry.code) — \(entry.name) (\(entry.semester))")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Color.secondaryText)
                                Spacer()
                                Button("Restore") { roster.setArchived(entry.id, archived: false) }
                                    .buttonStyle(.borderless)
                                Button("Delete", role: .destructive) { roster.delete(entry.id) }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
            .frame(minHeight: 200)

            VStack(alignment: .leading, spacing: 8) {
                Text("Add course").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    TextField("Code (e.g. CPSC 4240)", text: $newCode).frame(width: 145)
                    TextField("Course title", text: $newName)
                    Picker("Category", selection: $newCategory) {
                        ForEach(categoryChoices, id: \.self) { Text($0).tag($0) }
                    }.labelsHidden().frame(width: 90)
                }
                HStack(spacing: 8) {
                    TextField("Calendar aliases, comma-separated (optional)", text: $newAliases)
                    Button("Add") {
                        let aliases = newAliases.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                        roster.add(code: newCode, name: newName, category: newCategory, aliases: aliases)
                        newCode = ""; newName = ""; newAliases = ""
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(newCode.trimmingCharacters(in: .whitespaces).isEmpty || newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
            }
        }
        .padding(20)
        .frame(width: 600, height: 520)
        .alert("Start new semester?", isPresented: $showNewSemester) {
            TextField("Semester name", text: $nextSemesterName)
            Button("Archive current & start") {
                roster.archiveCurrentAndStartSemester(nextSemesterName)
                roster.scanCalendarForNewCourses()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Archives \(roster.doc.currentSemester)'s courses (keeping past history intact) and scans your calendar for new classes.")
        }
    }
}
