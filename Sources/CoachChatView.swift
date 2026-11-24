import AppKit
import FocusCore
import SwiftUI

/// Persistent thread & tool-calling state for "Ask Focus".
@MainActor
final class CoachChatStore: ObservableObject {
    static let shared = CoachChatStore()

    @Published private(set) var threads: [CoachChat.Thread] = []
    @Published var selectedThreadID: UUID
    @Published var busy = false
    @Published var activeToolStatus: String?
    @Published var error: String?
    @Published var lastUndo: [SessionStore.ReviewUndo] = []
    @Published var lastUndoLabel: String?

    /// Wired by `FocusApp` so inline log-fix cards apply cleanly with Undo.
    var applyLogFix: (([LogCorrection.Block]) -> [SessionStore.ReviewUndo])?
    var undoLogFix: (([SessionStore.ReviewUndo]) -> Void)?
    var categoriesProvider: () -> [String] = { ["Math", "SWE", "LeetCode", "AI", "HW", "Quant", "Recruiting", "Reading", "Class", "Admin", "Leisure"] }
    var todayLogProvider: () -> [(start: Date, end: Date, label: String)] = { [] }

    private static let threadsURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Focus/coach/chats/threads.json")

    private init() {
        let loaded = Self.loadThreads()
        if let first = loaded.first {
            threads = loaded
            selectedThreadID = first.id
        } else {
            let fresh = CoachChat.Thread(title: "New chat")
            threads = [fresh]
            selectedThreadID = fresh.id
        }
    }

    var currentThread: CoachChat.Thread {
        threads.first { $0.id == selectedThreadID } ?? threads[0]
    }

    @discardableResult
    func newThread(title: String = "New chat", contextHint: String? = nil) -> CoachChat.Thread {
        let t = CoachChat.Thread(title: title, contextHint: contextHint)
        threads.insert(t, at: 0)
        selectedThreadID = t.id
        error = nil
        saveThreads()
        return t
    }

    func deleteThread(_ id: UUID) {
        threads.removeAll { $0.id == id }
        if threads.isEmpty {
            let fresh = CoachChat.Thread(title: "New chat")
            threads = [fresh]
            selectedThreadID = fresh.id
        } else if selectedThreadID == id {
            selectedThreadID = threads[0].id
        }
        saveThreads()
    }

    func openWithPrompt(_ prompt: String, context: String? = nil, autoSend: Bool = true) {
        let shortTitle = String(prompt.prefix(42))
        let t = newThread(title: shortTitle, contextHint: context)
        selectedThreadID = t.id
        if autoSend {
            send(prompt)
        }
    }

    func send(_ text: String) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, !busy else { return }
        guard Coach.client != nil || RecallCoach.isConfigured else {
            error = "Turn on Cloud AI (Settings → Tracking → Cloud AI) or add an Anthropic key."
            return
        }

        let threadID = selectedThreadID
        let priorTurns = currentThread.turns
        let contextHint = currentThread.contextHint

        appendTurn(.init(fromUser: true, text: q, at: Date()), to: threadID)
        if priorTurns.isEmpty {
            renameThread(threadID, to: String(q.prefix(48)))
        }
        error = nil
        busy = true
        activeToolStatus = nil

        FocusActivityTracker.shared.set(.init(
            category: "Reading", title: "Ask Focus: \(String(q.prefix(48)))",
            summary: "Studying and reviewing with Ask Focus", source: "in-app:ask"
        ))

        Task { @MainActor in
            defer {
                busy = false
                activeToolStatus = nil
            }
            let worker = CoachDayWorker.shared
            let evidence = [await worker.todayEvidence(), Self.prepContext()]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
            let recentRecords = worker.recentRecords(days: 7)

            var toolOutputs: [CoachChat.ToolOutput] = []
            var toolLabels: [String] = []
            var pendingProposal: CoachChat.Proposal? = nil

            do {
                var finalAnswer: String? = nil
                // Bounded ReAct loop: up to 3 tool rounds + 1 final answer step.
                for step in 0..<4 {
                    let prompt = CoachChat.agentPrompt(
                        records: recentRecords,
                        today: evidence.isEmpty ? nil : evidence,
                        history: priorTurns,
                        question: q,
                        toolOutputs: toolOutputs,
                        contextHint: contextHint
                    )
                    let isLastStep = (step == 3)
                    let responseData = try await runModel(
                        system: isLastStep ? CoachChat.system : CoachChat.agentSystem,
                        prompt: prompt,
                        schema: isLastStep ? CoachChat.schema : CoachChat.agentSchema
                    )

                    if isLastStep {
                        let answer = ((try? JSONSerialization.jsonObject(with: responseData)) as? [String: Any])?["answer"] as? String
                        finalAnswer = answer ?? "(no answer)"
                        break
                    }

                    let parsed = try CoachChat.parseAgentResponse(responseData)
                    if let ans = parsed.answer, parsed.toolCalls.isEmpty {
                        finalAnswer = ans
                        break
                    }
                    if parsed.toolCalls.isEmpty {
                        finalAnswer = parsed.answer ?? "(no answer)"
                        break
                    }
                    for call in parsed.toolCalls.prefix(3) {
                        activeToolStatus = describeTool(call)
                        let out = await executeTool(call)
                        toolOutputs.append(out)
                        toolLabels.append(out.summary)
                        if let prop = out.proposal { pendingProposal = prop }
                    }
                    if let ans = parsed.answer {
                        finalAnswer = ans
                        break
                    }
                }
                appendTurn(.init(
                    fromUser: false,
                    text: finalAnswer ?? "(no answer)",
                    toolsUsed: toolLabels.isEmpty ? nil : toolLabels,
                    proposal: pendingProposal,
                    at: Date()
                ), to: threadID)
            } catch {
                self.error = CoachDayWorker.describe(error)
            }
        }
    }

    func applyProposal(turnIndex: Int) {
        guard let tIdx = threads.firstIndex(where: { $0.id == selectedThreadID }),
              threads[tIdx].turns.indices.contains(turnIndex),
              let prop = threads[tIdx].turns[turnIndex].proposal,
              !prop.applied else { return }
        if prop.kind == .logFix {
            let categories = categoriesProvider()
            let now = Date()
            if let raw = LogCorrection.parse(prop.payload, categories: categories) {
                let blocks = LogCorrection.validate(raw, now: now, categories: categories, log: todayLogProvider())
                if !blocks.isEmpty, let undos = applyLogFix?(blocks) {
                    lastUndo = undos
                    lastUndoLabel = prop.detail
                    threads[tIdx].turns[turnIndex].proposal?.applied = true
                    saveThreads()
                }
            }
        }
    }

    func performUndo() {
        guard !lastUndo.isEmpty else { return }
        undoLogFix?(lastUndo)
        lastUndo = []
        lastUndoLabel = nil
    }

    // MARK: - Model Execution

    private func runModel(system: String, prompt: String, schema: [String: Any]) async throws -> Data {
        if let client = Coach.client {
            let model = XAIClient.Model.strong
            let estimate = XAIClient.estimateUSD(model: model, text: system + prompt, images: 0,
                                                 maxOutputTokens: 4000, reasoningEffort: "low")
            let reply = try await Coach.budget.run(estimateUSD: estimate, model: model, purpose: "chat") {
                try await client.complete(model: model, system: system, text: prompt,
                                          schema: schema, reasoningEffort: "low",
                                          maxOutputTokens: 4000, timeout: 300)
            }
            return reply.json
        }
        let r = try await RecallCoach.insights(system: system, user: prompt, schema: schema)
        return r.json
    }

    // MARK: - Local Tool Execution

    private func describeTool(_ call: CoachChat.ToolCall) -> String {
        switch call.tool {
        case CoachChat.ToolName.searchDays.rawValue: return "Searching semester day records for \"\(call.query)\"…"
        case CoachChat.ToolName.courseStatus.rawValue: return "Checking course status (\(call.query.isEmpty ? "all" : call.query))…"
        case CoachChat.ToolName.searchReading.rawValue: return "Searching Reading List & highlights…"
        case CoachChat.ToolName.searchAIChats.rawValue: return "Searching past AI prompts…"
        case CoachChat.ToolName.prepStatus.rawValue: return "Reading Interview Prep readiness…"
        case CoachChat.ToolName.recruitingStatus.rawValue: return "Checking Recruiting pipeline…"
        case CoachChat.ToolName.proposeLogFix.rawValue: return "Parsing log fix preview…"
        default: return "Checking Focus data…"
        }
    }

    private func executeTool(_ call: CoachChat.ToolCall) async -> CoachChat.ToolOutput {
        let q = call.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let ql = q.lowercased()
        switch call.tool {
        case CoachChat.ToolName.searchDays.rawValue:
            let maxDays = max(7, min(180, call.days ?? 90))
            let cutoff = CoachDay.dayKey(Calendar.current.date(byAdding: .day, value: -maxDays, to: Date()) ?? .distantPast)
            let records = await Task.detached(priority: .utility) { CourseHubStore.loadAllDayRecords() }.value
                .filter { $0.day >= cutoff }
                .sorted { $0.day > $1.day }
            let matched = records.filter { r in
                if ql.isEmpty { return true }
                if r.day.contains(ql) || r.content.headline.lowercased().contains(ql) { return true }
                return r.content.study.contains { s in
                    (s.course?.lowercased().contains(ql) ?? false)
                        || s.digest.lowercased().contains(ql)
                        || s.topics.contains { $0.lowercased().contains(ql) }
                        || s.shaky.contains { $0.lowercased().contains(ql) }
                }
            }
            let lines = matched.prefix(12).map { r -> String in
                let studyBits = r.content.study.map { s in
                    "\(s.course ?? s.category): topics [\(s.topics.prefix(5).joined(separator: ", "))]"
                        + (s.shaky.isEmpty ? "" : " | shaky: \(s.shaky.prefix(2).joined(separator: "; "))")
                }.joined(separator: " ; ")
                return "- \(r.day): \(r.content.headline)" + (studyBits.isEmpty ? "" : "\n  \(studyBits)")
            }
            return .init(tool: call.tool, summary: "Searched \(records.count) day records (\(matched.count) hits)",
                         result: lines.isEmpty ? "No matching day records." : lines.joined(separator: "\n"))

        case CoachChat.ToolName.courseStatus.rawValue:
            CourseHubStore.shared.refresh()
            let all = CourseHubStore.shared.courses
            let picked = (ql.isEmpty || ql == "all") ? all : all.filter {
                $0.entry.code.lowercased().contains(ql) || $0.entry.name.lowercased().contains(ql)
            }
            let lines = picked.map { c -> String in
                let examStr = c.nextExam.map { "\($0.kind) in \(c.daysUntilExam ?? 0)d (\($0.date.formatted(date: .abbreviated, time: .shortened)))" } ?? "no exam scheduled"
                let shaky = c.shaky.filter { !$0.isSolid }.prefix(6).map(\.text)
                let topics = c.topics.prefix(10).map(\.name)
                return """
                \(c.entry.code) — \(c.entry.name) [\(c.entry.category)]
                  Exam: \(examStr) | 7d: \(Int(c.recentMinutes7d))m | Studied days: \(c.totalDaysStudied)
                  Open shaky (\(shaky.count)): \(shaky.isEmpty ? "none" : shaky.joined(separator: "; "))
                  Topics: \(topics.isEmpty ? "none" : topics.joined(separator: ", "))
                  Recommended next: \(c.recommendedAction)
                """
            }
            return .init(tool: call.tool, summary: "Checked \(picked.count) course(s)",
                         result: lines.isEmpty ? "No matching courses found." : lines.joined(separator: "\n"))

        case CoachChat.ToolName.searchReading.rawValue:
            let items = ReaderStore.shared.items.filter { item in
                if ql.isEmpty { return true }
                return item.title.lowercased().contains(ql)
                    || (item.author?.lowercased().contains(ql) ?? false)
                    || item.tags.contains { $0.lowercased().contains(ql) }
                    || item.highlights.contains { $0.text.lowercased().contains(ql) || ($0.note?.lowercased().contains(ql) ?? false) }
            }
            let lines = items.prefix(8).map { item -> String in
                let hl = item.highlights.prefix(4).map { "  > \"\($0.text.prefix(180))\"" + ($0.note.map { " [Note: \($0)]" } ?? "") }.joined(separator: "\n")
                return "- \(item.title) (\(item.host), \(item.location.title), \(Int(item.progress * 100))% read)" + (hl.isEmpty ? "" : "\n\(hl)")
            }
            return .init(tool: call.tool, summary: "Searched Reading List (\(items.count) hits)",
                         result: lines.isEmpty ? "No matching articles or highlights." : lines.joined(separator: "\n"))

        case CoachChat.ToolName.searchAIChats.rawValue:
            let days = max(1, min(90, call.days ?? 21))
            let start = Calendar.current.date(byAdding: .day, value: -days, to: Date()) ?? .distantPast
            let msgs = await Task.detached(priority: .utility) { AIChatStore.load(from: start, to: Date()) }.value
                .filter { ql.isEmpty || $0.text.lowercased().contains(ql) || ($0.conversation?.lowercased().contains(ql) ?? false) }
            let lines = msgs.suffix(12).map { m in
                "- [\(m.at.formatted(date: .abbreviated, time: .shortened)) · \(m.tool)] \(String(m.text.prefix(200)))"
            }
            return .init(tool: call.tool, summary: "Searched AI prompts (\(msgs.count) matches)",
                         result: lines.isEmpty ? "No matching AI prompts." : lines.joined(separator: "\n"))

        case CoachChat.ToolName.prepStatus.rawValue:
            let text = Self.prepContext(detailed: true) ?? "Interview Prep Hub unavailable."
            return .init(tool: call.tool, summary: "Checked Interview Prep Hub", result: text)

        case CoachChat.ToolName.recruitingStatus.rawValue:
            let store = RecruitingStore.shared
            let s = store.stats
            var lines = [
                "Recruiting Pipeline: \(s.appliedThisWeek) applied this week, \(s.applied) active applied, \(s.interviewing) interviewing, \(s.targets) targets, \(s.staleCount) stale (>14d)."
            ]
            if !s.upcomingInterviews.isEmpty {
                lines.append("Upcoming interviews/OAs:")
                for e in s.upcomingInterviews.prefix(6) {
                    lines.append("- \(e.company) (\(e.stage.rawValue), \(e.track.rawValue)): \(e.nextDate?.formatted(date: .abbreviated, time: .shortened) ?? "") \(e.nextAction)")
                }
            }
            if !s.staleEntries.isEmpty {
                lines.append("Stale (>14d needing follow-up): " + s.staleEntries.prefix(6).map(\.company).joined(separator: ", "))
            }
            return .init(tool: call.tool, summary: "Checked Recruiting pipeline (\(store.entries.count) entries)",
                         result: lines.joined(separator: "\n"))

        case CoachChat.ToolName.proposeLogFix.rawValue:
            let categories = categoriesProvider()
            let now = Date()
            guard let raw = LogCorrection.parse(q, categories: categories) else {
                return .init(tool: call.tool, summary: "Log fix parse failed",
                             result: "Could not parse times/categories from \"\(q)\". Ask the student for exact start/end times and category.")
            }
            let blocks = LogCorrection.validate(raw, now: now, categories: categories, log: todayLogProvider())
            guard !blocks.isEmpty else {
                return .init(tool: call.tool, summary: "No valid log ranges",
                             result: "Parsed ranges were invalid or outside the last 36h.")
            }
            let fmt: (Date) -> String = { $0.formatted(date: .omitted, time: .shortened) }
            let preview = blocks.map { "\(fmt($0.start))–\(fmt($0.end)): \($0.category ?? "Break")" }.joined(separator: " · ")
            let prop = CoachChat.Proposal(kind: .logFix, title: "Apply log fix?", detail: preview, payload: q)
            return .init(tool: call.tool, summary: "Prepared log fix preview",
                         result: "Preview ready for user confirmation (not applied yet): \(preview)",
                         proposal: prop)

        default:
            return .init(tool: call.tool, summary: "Unknown tool", result: "Unsupported tool \(call.tool).")
        }
    }

    // MARK: - Persistence & Helpers

    private func appendTurn(_ turn: CoachChat.Turn, to threadID: UUID) {
        if let idx = threads.firstIndex(where: { $0.id == threadID }) {
            threads[idx].turns.append(turn)
            threads[idx].updatedAt = Date()
            let moved = threads.remove(at: idx)
            threads.insert(moved, at: 0)
            saveThreads()
        }
    }

    private func renameThread(_ threadID: UUID, to title: String) {
        if let idx = threads.firstIndex(where: { $0.id == threadID }) {
            threads[idx].title = title
            saveThreads()
        }
    }

    private func saveThreads() {
        let url = Self.threadsURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let trimmed = Array(threads.prefix(40))
        if let data = try? enc.encode(trimmed) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func loadThreads() -> [CoachChat.Thread] {
        guard let data = try? Data(contentsOf: threadsURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([CoachChat.Thread].self, from: data)) ?? []
    }

    static func prepContext(detailed: Bool = false) -> String? {
        guard let prep = PrepStore.shared else { return nil }
        let now = Date()
        let today = prep.todayTrackMinutes(now: now)
        let week = prep.weeklyTrackMinutes(now: now)
        let weekStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now)) ?? .distantPast
        let w = PrepAnalytics.window(prep.reps.filter { $0.date >= weekStart })
        let failures = PrepAnalytics.failureModes(prep.reps, days: 30, now: now).prefix(5)
        let due = prep.dueQueue.prefix(detailed ? 10 : 5).compactMap { state -> String? in
            guard let item = prep.item(for: state.itemID) else { return nil }
            return "\(item.title) [\(item.track.rawValue)]"
        }
        let fmtTracks: ([ProblemDomain: Double]) -> String = { m in
            ProblemDomain.allCases.map { "\($0.rawValue) \(PrepClock.minutesLabel(m[$0, default: 0]))" }.joined(separator: ", ")
        }
        var lines = [
            "INTERVIEW PREP HUB (goal \(prep.state.config.dailyMinMinutes)–\(prep.state.config.dailyTargetMinutes)m/day):",
            "- Today: \(PrepClock.minutesLabel(today.values.reduce(0, +))) (\(fmtTracks(today)))",
            "- Last 7 days: \(PrepClock.minutesLabel(week.values.reduce(0, +))) (\(fmtTracks(week))); \(w.ratedReps) rated reps"
                + (w.readyShare.map { ", \(Int(($0 * 100).rounded()))% interview-ready" } ?? ""),
        ]
        if let u = prep.state.config.upcomingInterview {
            let trackName = u.track?.rawValue ?? "All tracks"
            lines.append("- Upcoming interview: \(u.title) (\(trackName)) on \(u.date.formatted(date: .abbreviated, time: .omitted))")
        }
        if !due.isEmpty {
            lines.append("- Due cold redos (\(prep.dueQueue.count)): " + due.joined(separator: "; "))
        }
        if !failures.isEmpty {
            lines.append("- Top failure modes (30d): " + failures.map { "\($0.mode.rawValue) (\($0.count)×)" }.joined(separator: ", "))
        }
        if detailed {
            for track in ProblemDomain.allCases {
                let weak = PrepAnalytics.topics(prep.reps, track: track).prefix(3)
                if !weak.isEmpty {
                    lines.append("- Weakest \(track.rawValue) topics: " + weak.map { "\($0.topic) (\(Int($0.readyShare * 100))% ready)" }.joined(separator: ", "))
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Legacy standalone window wrapper (still routes `focus://coach`).
@MainActor
final class CoachChatWindow: NSObject, NSWindowDelegate {
    static let shared = CoachChatWindow()
    private var window: NSWindow?

    func open() {
        if let openSection = QuickSwitch.shared?.openSection {
            openSection(.ask)
            return
        }
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: CoachChatView()))
        w.title = "Ask Focus"
        w.setContentSize(NSSize(width: 720, height: 660))
        w.minSize = NSSize(width: 480, height: 460)
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.isReleasedWhenClosed = false
        w.center()
        w.delegate = self
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}

struct CoachChatView: View {
    @ObservedObject private var store = CoachChatStore.shared
    @State private var input = ""
    @State private var showThreads = true
    @AppStorage(Coach.enabledKey) private var coachEnabled = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            if showThreads {
                threadSidebar
                    .frame(width: 215)
                Divider().opacity(0.5)
            }
            chatPane
        }
        .frame(minWidth: 420, minHeight: 460)
        .onAppear { focused = true }
        .onDisappear { FocusActivityTracker.shared.clear(source: "in-app:ask") }
    }

    private var threadSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Conversations")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { _ = store.newThread() } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                        .iconTarget(28, height: 28)
                }
                .buttonStyle(.plainHit)
                .help("New chat")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider().opacity(0.4)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(store.threads) { t in
                        let selected = t.id == store.selectedThreadID
                        HStack(spacing: 6) {
                            Button { store.selectedThreadID = t.id } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title)
                                        .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                                        .lineLimit(1)
                                    Text(t.updatedAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Color.secondaryText)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plainHit)

                            if store.threads.count > 1 {
                                Button { store.deleteThread(t.id) } label: {
                                    Image(systemName: "trash")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.secondaryText.opacity(0.7))
                                        .iconTarget(22, height: 22)
                                }
                                .buttonStyle(.plainHit)
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? Color.accentColor.opacity(0.14) : Color.clear)
                        )
                    }
                }
                .padding(8)
            }
        }
        .background(Color.primary.opacity(0.02))
    }

    private var chatPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { showThreads.toggle() } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                        .iconTarget(28, height: 28)
                }
                .buttonStyle(.plainHit)
                .help("Toggle conversation history")

                Text(store.currentThread.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                if let undoText = store.lastUndoLabel {
                    Button { store.performUndo() } label: {
                        Label("Undo \(undoText)", systemImage: "arrow.uturn.backward")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 26)
                            .background(Capsule().fill(Color.orange.opacity(0.15)))
                    }
                    .buttonStyle(.plainHit)
                }
                Button { _ = store.newThread() } label: {
                    Text("New chat")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 8).frame(height: 26)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)
                .disabled(store.busy)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)

            Divider().opacity(0.4)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if store.currentThread.turns.isEmpty { intro }
                        ForEach(Array(store.currentThread.turns.enumerated()), id: \.offset) { idx, t in
                            bubble(t, index: idx).id(idx)
                        }
                        if store.busy {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text(store.activeToolStatus ?? "Thinking…")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondaryText)
                            }
                            .id(-1)
                        }
                        if let error = store.error {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: 780, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: store.currentThread.turns.count) { _, count in
                    if count > 0 { proxy.scrollTo(count - 1, anchor: .bottom) }
                }
            }

            Divider().opacity(0.5)

            HStack(alignment: .bottom, spacing: 8) {
                TextField("Ask across your semester, courses, prep, reading list, or fix today's log…",
                          text: $input, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .lineLimit(1...6)
                    .focused($focused)
                    .onSubmit { sendCurrent() }
                Button("Send") { sendCurrent() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(store.busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(12)
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ask Focus")
                .font(.system(size: 20, weight: .semibold))
            Text("Grounded in all your semester day records, course shaky notebooks, Interview Prep Hub, Recruiting pipeline, Reading List highlights, and AI chats — with KaTeX math and one-click log fixes.")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            if !coachEnabled && !RecallCoach.isConfigured {
                Text(Coach.consent)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Turn on cloud AI") { coachEnabled = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(CoachChat.suggestions + [
                    "Fix my log: lunch 12:30 to 1:10 then Math until now",
                    "Search my Reading List highlights on attention or transformers",
                ], id: \.self) { s in
                    Button { store.send(s) } label: {
                        Text(s)
                            .font(.system(size: 12.5))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plainHit)
                }
            }
            .padding(.top, 4)
        }
    }

    private func bubble(_ t: CoachChat.Turn, index: Int) -> some View {
        HStack {
            if t.fromUser { Spacer(minLength: 80) }
            VStack(alignment: .leading, spacing: 8) {
                if let tools = t.toolsUsed, !tools.isEmpty {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10))
                        Text(tools.joined(separator: " · "))
                            .font(.system(size: 11))
                    }
                    .foregroundStyle(Color.secondaryText)
                }

                if !t.fromUser && hasLatex(t.text) {
                    AutoSizingMathView(content: t.text, fontSize: 13.5)
                } else {
                    Text(LocalizedStringKey(t.text))
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let prop = t.proposal {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(prop.title)
                                .font(.system(size: 12, weight: .semibold))
                            Text(prop.detail)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                        }
                        Spacer()
                        if prop.applied {
                            Label("Applied", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.good)
                        } else {
                            Button("Apply") { store.applyProposal(turnIndex: index) }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.background.secondary))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(t.fromUser ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.05))
            )
            if !t.fromUser { Spacer(minLength: 40) }
        }
    }

    private func hasLatex(_ s: String) -> Bool {
        s.contains("$") || s.contains("\\(") || s.contains("\\[")
    }

    private func sendCurrent() {
        let text = input
        input = ""
        store.send(text)
    }
}
