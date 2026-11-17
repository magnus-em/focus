import AppKit
import FocusCore
import SwiftUI

// MARK: - Window controller

@MainActor
final class LeetCodeWindowController: NSObject, ObservableObject, NSWindowDelegate {
    private var window: NSWindow?

    func open(store: LeetCodeStore, settings: AppSettings) {
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = LeetCodeView(store: store, catalog: store.catalog, settings: settings)
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = "LeetCode"
        w.setContentSize(NSSize(width: 1120, height: 800))
        w.minSize = NSSize(width: 920, height: 620)
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.isReleasedWhenClosed = false
        w.center()
        w.delegate = self
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}

private let lcOrange = Color(red: 0.98, green: 0.63, blue: 0.16)

private extension ProblemDifficulty {
    var short: String {
        switch self { case .easy: return "Easy"; case .medium: return "Med."; case .hard: return "Hard" }
    }
}

private func openOnLeetCode(_ p: LCProblem) {
    if let url = URL(string: p.url) { NSWorkspace.shared.open(url) }
}

private func relative(_ d: Date) -> String {
    let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: d),
                                               to: Calendar.current.startOfDay(for: Date())).day ?? 0
    switch days {
    case 0: return "today"
    case 1: return "yesterday"
    default: return "\(days)d ago"
    }
}

// MARK: - Main view

struct LeetCodeView: View {
    @ObservedObject var store: LeetCodeStore
    @ObservedObject var catalog: LeetCodeCatalog
    @ObservedObject var settings: AppSettings
    var initialTab: Tab = .grind

    enum StatusFilter: String, CaseIterable, Identifiable {
        case all = "All", todo = "To do", solved = "Solved", review = "Review"
        var id: String { rawValue }
    }
    enum Tab: String, CaseIterable, Identifiable {
        case grind = "Grind", stats = "Stats"
        var id: String { rawValue }
    }
    enum PickMode { case smart, random }

    @State private var query = ""
    @State private var difficulty: ProblemDifficulty?
    @State private var status: StatusFilter = .all
    @State private var pattern: String?
    @State private var list: LCList?
    @AppStorage("leetCode.hidePremium") private var hidePremium = true
    @State private var selectedSlug: String?
    @State private var tab: Tab = .grind
    @State private var logTarget: LCProblem?
    @State private var pick: LCPick?
    @State private var pickMode: PickMode = .smart
    @State private var showAllDays = false

    private var filtered: [LCProblem] {
        var pool = catalog.problems
        if hidePremium { pool = pool.filter { !$0.paidOnly } }
        if let difficulty { pool = pool.filter { $0.difficulty == difficulty } }
        if let pattern { pool = pool.filter { $0.category == pattern } }
        if let list { pool = pool.filter { $0.isIn(list) } }
        switch status {
        case .all: break
        case .todo: pool = pool.filter { !store.solvedSlugs.contains($0.slug) }
        case .solved: pool = pool.filter { store.solvedSlugs.contains($0.slug) }
        case .review:
            let due = Set(store.reviewQueue.map(\.problem.slug))
            pool = pool.filter { due.contains($0.slug) }
        }
        return catalog.search(query, in: pool)
    }

    private var selectedProblem: LCProblem? { selectedSlug.flatMap(catalog.problem(slug:)) }

    var body: some View {
        let items = filtered
        HStack(spacing: 0) {
            browser(items)
                .frame(width: 440)
            Divider()
            VStack(spacing: 0) {
                if let a = store.unassignedAttempt { assignBanner(a) }
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 220)
                .padding(.vertical, 10)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        switch tab {
                        case .grind: grindTab(items)
                        case .stats: statsTab
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 920, minHeight: 620)
        .onAppear { tab = initialTab }
        .overlay(alignment: .top) { celebrationBanner }
        .onChange(of: selectedSlug) { _, slug in
            if let slug, let problem = catalog.problem(slug: slug) { store.start(problem) }
        }
        .sheet(item: $logTarget) { p in
            LCLogSheet(problem: p, suggestedMinutes: store.elapsedMinutes(for: p)) { details in
                let saved = store.log(p, confidence: details.confidence, minutes: details.minutes,
                    usedHelp: details.usedHelp, notes: details.notes, title: details.title,
                    difficulty: details.difficulty, categories: details.categories)
                if saved, pick?.problem.slug == p.slug { pick = nil }
                return saved
            }
        }
        .sheet(item: $store.finishingPractice) { session in
            LCLogSheet(problem: store.problem(for: session), suggestedMinutes: session.minutes, suggestedSeconds: session.seconds > 0 ? session.seconds : nil,
                       allowUnsolved: true, workedAt: session.startedAt, draft: session.draftDetails,
                       onDefer: { store.keepPracticeDetails(id: session.id, details: $0) }) { details in
                store.completePractice(session, details: details)
            }
        }
    }

    // MARK: Browser

    private func browser(_ items: [LCProblem]) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                TextField("Search by number or title — “146”, “lru cache”", text: $query)
                    .textFieldStyle(.plain)
                    .onSubmit { if let first = items.first { selectedSlug = first.slug } }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary).iconTarget(28) }
                        .buttonStyle(.plainHit).padding(-7)
                }
            }
            .font(.system(size: 12))
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))

            HStack(spacing: 5) {
                filterChip("All", selected: difficulty == nil, color: .secondary) { difficulty = nil }
                ForEach(ProblemDifficulty.allCases, id: \.self) { d in
                    filterChip(d.rawValue, selected: difficulty == d, color: d.color) {
                        difficulty = difficulty == d ? nil : d
                    }
                }
                Spacer()
                Picker("", selection: $status) {
                    ForEach(StatusFilter.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 210)
            }

            HStack(spacing: 10) {
                Menu {
                    Button("Any pattern") { pattern = nil }
                    Divider()
                    ForEach(ProblemDomain.swe.categories, id: \.self) { c in Button(c) { pattern = c } }
                } label: { Text(pattern ?? "Pattern").font(.system(size: 11)) }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                Menu {
                    Button("All problems") { list = nil }
                    Divider()
                    ForEach(LCList.allCases) { l in Button(l.title) { list = l } }
                } label: { Text(list?.title ?? "List").font(.system(size: 11)) }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                if pattern != nil || list != nil || difficulty != nil || status != .all || !query.isEmpty {
                    Button("Clear filters") {
                        pattern = nil; list = nil; difficulty = nil; status = .all; query = ""
                    }
                    .buttonStyle(.plainHit)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("Hide premium", isOn: $hidePremium)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 10))
            }

            HStack {
                Text("\(items.count) problems")
                Spacer()
                Text("\(store.uniqueSolved) solved")
            }
            .font(.system(size: 10))
            .foregroundStyle(.tertiary)

            List(items, selection: $selectedSlug) { p in
                LCRow(problem: p, status: store.status(of: p), active: store.activeSlug == p.slug)
                    .contextMenu {
                        Button("Open on LeetCode") { openOnLeetCode(p) }
                        Button("Start timer") { store.start(p); selectedSlug = p.slug }
                        Button("Log it…") { logTarget = p }
                    }
            }
            .listStyle(.inset)
            .onChange(of: selectedSlug) { _, slug in if slug != nil { tab = .grind } }
        }
        .padding(12)
    }

    private func filterChip(_ label: String, selected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .foregroundStyle(selected ? color : Color.secondary)
                .background(Capsule().fill(selected ? color.opacity(0.16) : Color.secondary.opacity(0.07)))
        }
        .buttonStyle(.plainHit)
    }

    // MARK: Grind tab

    @ViewBuilder
    private func grindTab(_ items: [LCProblem]) -> some View {
        todayCard
        if let p = store.activeProblem { activeCard(p) }
        practiceSessionsCard
        if let p = selectedProblem, p.slug != store.activeSlug { problemCard(p) }
        pickCard(items)
        if !store.reviewQueue.isEmpty { reviewCard }
        paceCard
    }

    private var todayCard: some View {
        let goal = store.dailyGoal
        let count = store.todayCount
        let last7 = store.count(lastDays: 7)
        let prior7 = store.count(lastDays: 7, endingDaysAgo: 7)
        return HStack(alignment: .center, spacing: 18) {
            ZStack {
                Circle().stroke(lcOrange.opacity(0.15), lineWidth: 9)
                Circle()
                    .trim(from: 0, to: min(1, Double(count) / Double(max(goal, 1))))
                    .stroke(count >= goal ? Color.green : lcOrange, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut, value: count)
                VStack(spacing: 0) {
                    Text("\(count)/\(goal)")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text("today").font(.system(size: 9)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 92, height: 92)

            VStack(alignment: .leading, spacing: 6) {
                Text(count >= goal ? "Goal hit. Keep stacking." : "\(goal - count) to go today")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(store.todayNew) new · \(store.todayRedo) redo · \(store.todayPoints) pts")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Text("Daily goal").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Stepper("\(goal)", value: Binding(get: { goal }, set: { store.setDailyGoal($0) }), in: 1...30)
                        .font(.system(size: 11, weight: .medium))
                        .fixedSize()
                }
            }
            Spacer()
            statBlock(value: "\(store.streak)", label: store.streakAtRisk ? "streak — on the line" : "day streak",
                      sub: "best \(store.bestStreak)", icon: "flame.fill",
                      color: store.streakAtRisk ? .red : (store.streak > 0 ? lcOrange : .secondary))
            statBlock(value: "\(last7)", label: "last 7 days",
                      sub: prior7 > 0 ? "\(last7 >= prior7 ? "+" : "")\(last7 - prior7) vs prior week" : "—",
                      icon: "calendar", color: .blue)
        }
        .padding(14)
        .glassCard(cornerRadius: 12)
    }

    private func statBlock(value: String, label: String, sub: String, icon: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 12)).foregroundStyle(color)
                Text(value).font(.system(size: 22, weight: .bold, design: .rounded))
            }
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Text(sub).font(.system(size: 9)).foregroundStyle(.tertiary)
        }
        .frame(minWidth: 96, alignment: .leading)
    }

    private var practiceSessionsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Practice sessions").font(.system(size: 15, weight: .semibold))
            Text("Work is saved automatically. Finish the log when you’re ready.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            if store.recentPractice.isEmpty {
                Text("Choose a problem or open a LeetCode problem page to begin.")
                    .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
            }
            ForEach(store.recentPractice.filter { $0.id != store.practice.activeID }.prefix(5)) { session in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.title).font(.system(size: 13, weight: .medium))
                        Text("\(durationText(minutes: session.seconds / 60)) · \(session.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(session.outcome == .draft ? "Details pending" : session.outcome == .solved ? "Solve logged" : "Not solved yet")")
                            .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    if session.outcome == .draft {
                        Button("Resume") { store.resumePractice(session) }
                        Button("Finish log") { store.reviewPractice(session) }
                    } else if session.outcome == .unsolved {
                        Button("Try again") { store.start(store.problem(for: session)) }
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.primary.opacity(0.05)))
    }

    private func activeCard(_ p: LCProblem) -> some View {
        let seconds = Int(store.activeSeconds)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.system(size: 22, weight: .semibold, design: .monospaced))
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.workingOnProblem ? "Working on" : "Paused problem")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    Text(p.number > 0 ? "\(p.number). \(p.title)" : p.title)
                        .font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    Text(p.category.isEmpty ? "Check difficulty and pattern when you log" : "\(p.difficulty.rawValue) · \(p.category)")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 0)
            }
            HStack {
                Button("Open problem") { openOnLeetCode(p) }
                Spacer()
                if store.workingOnProblem {
                    Button("Done with problem") { store.finishPractice() }
                        .buttonStyle(.borderedProminent)
                } else if let session = store.activePractice {
                    Button("Resume") { store.resumePractice(session) }
                }
            }
            .controlSize(.large)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(Color.primary.opacity(0.05)))
    }

    /// A stopped attempt Focus couldn't put a problem on: pick it on the left.
    private func assignBanner(_ a: LeetCodeAttempt) -> some View {
        let target = selectedProblem ?? store.activeProblem
        return HStack(spacing: 10) {
            Image(systemName: "stopwatch").foregroundStyle(lcOrange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Which problem was your \(LeetCodeAttempts.clock(a.seconds)) attempt?").font(.system(size: 13, weight: .semibold))
                Text(target.map { "Selected: \($0.title)" } ?? "Pick it in the list on the left.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Not logging it") { store.unassignedAttempt = nil }
            Button(target.map { "Log as \($0.title)" } ?? "Log") { if let target { store.assignAttempt(to: target) } }
                .buttonStyle(.borderedProminent).tint(lcOrange)
                .disabled(target == nil)
        }
        .padding(12)
        .background(lcOrange.opacity(0.12))
    }

    private func problemCard(_ p: LCProblem) -> some View {
        let history = store.history(of: p)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(p.number). \(p.title)").font(.system(size: 16, weight: .semibold))
                if p.paidOnly { Image(systemName: "lock.fill").foregroundStyle(.tertiary) }
                Spacer()
                Button { selectedSlug = nil } label: { Image(systemName: "xmark").foregroundStyle(.tertiary).iconTarget() }
                    .buttonStyle(.plainHit).padding(-11)
            }
            HStack(spacing: 6) {
                pill(p.difficulty.rawValue, color: p.difficulty.color)
                pill(p.category, color: .blue)
                pill("\(Int(p.acceptance))% acceptance", color: .secondary)
                ForEach(LCList.allCases.filter { p.isIn($0) }) { l in pill(l.title, color: .yellow) }
            }
            if !p.tags.isEmpty {
                Text(p.tags.prefix(8).map { $0.replacingOccurrences(of: "-", with: " ") }.joined(separator: " · "))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
            }
            HStack(spacing: 8) {
                Button {
                    store.start(p)
                    openOnLeetCode(p)
                } label: { Label("Start + open", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                    .tint(lcOrange)
                Button("Open on LeetCode") { openOnLeetCode(p) }
                Button("Log it…") { logTarget = p }
            }
            let timed = LeetCodeAttemptStore.shared.state.done.filter { $0.slug == p.slug }
            if !timed.isEmpty {
                Divider()
                Text("STOPWATCH").font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(.tertiary)
                ForEach(timed.suffix(10).reversed()) { a in
                    HStack(spacing: 8) {
                        Circle().fill(a.withinTarget ? Color.green : Color.red).frame(width: 7, height: 7)
                        Text(a.start.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        Text(LeetCodeAttempts.clock(a.seconds)).font(.system(size: 11, weight: .medium).monospacedDigit())
                        Text("target \(a.targetMinutes) min").font(.system(size: 10)).foregroundStyle(.secondary)
                        Spacer()
                        if !store.isLogged(a) { Button("Log it") { store.logAttempt(a) }.controlSize(.small) }
                    }
                }
            }
            if !history.isEmpty {
                Divider()
                Text("YOUR ATTEMPTS").font(.system(size: 9, weight: .bold)).tracking(1).foregroundStyle(.tertiary)
                ForEach(history) { a in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(a.entry.confidence.color).frame(width: 7, height: 7)
                        Text(a.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                        Text(a.entry.confidence.rawValue).font(.system(size: 11, weight: .medium))
                        if let m = a.entry.solveMinutes { Text("\(m)m").font(.system(size: 11)).foregroundStyle(.secondary) }
                        if a.entry.needsReview { Text("used help").font(.system(size: 10)).foregroundStyle(.orange) }
                        if !a.entry.notes.isEmpty {
                            Text("— \(a.entry.notes)").font(.system(size: 11)).italic().lineLimit(2)
                        }
                        Spacer()
                    }
                    .contextMenu { Button("Delete this attempt", role: .destructive) { store.delete(a) } }
                }
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 12)
    }

    private func pill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color == .secondary ? Color.secondary : color)
            .background(Capsule().fill(color.opacity(0.13)))
    }

    private func pickCard(_ items: [LCProblem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionLabel("What next?")
                Spacer()
                Button {
                    pickMode = .smart
                    pick = store.smartPick(includePremium: !hidePremium)
                } label: { Label("Smart pick", systemImage: "sparkles") }
                Button {
                    pickMode = .random
                    pick = store.randomPick(from: items, includePremium: !hidePremium)
                } label: { Label("Random", systemImage: "dice") }
                    .help("Random unsolved problem from the current filters")
            }
            if let pick {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(pick.problem.number). \(pick.problem.title)")
                            .font(.system(size: 14, weight: .semibold))
                        HStack(spacing: 6) {
                            pill(pick.problem.difficulty.rawValue, color: pick.problem.difficulty.color)
                            pill(pick.problem.category, color: .blue)
                            pill("\(Int(pick.problem.acceptance))%", color: .secondary)
                        }
                        ForEach(pick.reasons, id: \.self) { r in
                            Label(r, systemImage: "arrow.turn.down.right")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        Button {
                            store.start(pick.problem)
                            selectedSlug = pick.problem.slug
                            openOnLeetCode(pick.problem)
                        } label: { Label("Start", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                            .tint(lcOrange)
                        Button("Another") {
                            self.pick = pickMode == .smart
                                ? store.smartPick(includePremium: !hidePremium)
                                : store.randomPick(from: items, includePremium: !hidePremium)
                        }
                    }
                }
            } else {
                Text("Smart pick aims at your weakest pattern and the difficulty you're under-doing, favouring NeetCode 150 / Grind 169 problems. Random respects the filters on the left.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 12)
    }

    private var reviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionLabel("Redo queue")
                Text("\(store.reviewQueue.count) due").font(.system(size: 10, weight: .semibold)).foregroundStyle(.orange)
                Spacer()
                Button("Show all") { status = .review }
                    .buttonStyle(.plainHit)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            ForEach(store.reviewQueue.prefix(5)) { a in
                HStack(spacing: 8) {
                    Circle().fill(a.entry.confidence.color).frame(width: 7, height: 7)
                    Text("\(a.problem.number). \(a.problem.title)").font(.system(size: 12)).lineLimit(1)
                    Text(a.entry.needsReview ? "used help" : a.entry.confidence.rawValue.lowercased())
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("from \(relative(a.date))").font(.system(size: 10)).foregroundStyle(.tertiary)
                    Button("Redo") {
                        store.start(a.problem)
                        selectedSlug = a.problem.slug
                        openOnLeetCode(a.problem)
                    }
                    .controlSize(.small)
                }
            }
            Text("Shaky, struggled or hinted solves come back after 1–3 days. Redo them cold.")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .glassCard(cornerRadius: 12)
    }

    private var paceCard: some View {
        let target = settings.leetCodeTarget
        let solved = store.uniqueSolved
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionLabel("Grind target")
                Spacer()
                Stepper("\(target) problems", value: $settings.leetCodeTarget, in: 10...1000, step: 10)
                    .font(.system(size: 11, weight: .medium))
                    .fixedSize()
                if store.deadline != nil {
                    DatePicker("by", selection: Binding(
                        get: { store.deadline ?? Date() },
                        set: { settings.leetCodeDeadline = $0 }
                    ), in: Date()..., displayedComponents: .date)
                    .font(.system(size: 11))
                    .fixedSize()
                } else {
                    Button("Set deadline") {
                        settings.leetCodeDeadline = Calendar.current.date(byAdding: .day, value: 21, to: Date())
                    }
                }
            }
            ProgressView(value: Double(min(solved, target)), total: Double(max(target, 1)))
                .tint(lcOrange)
            HStack(alignment: .firstTextBaseline) {
                Text("\(solved)/\(target) unique solved")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                if let needed = store.neededPerDay, let left = store.daysLeft {
                    let onPace = store.recentPace >= needed
                    Label(onPace ? "On pace" : "Behind pace",
                          systemImage: onPace ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(onPace ? .green : .orange)
                    Text("need \(String(format: "%.1f", needed))/day for \(left)d · doing \(String(format: "%.1f", store.recentPace))/day")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            if let projected = store.projectedTotal, let d = store.deadline {
                Text("At your last-7-day pace you'll reach ~\(projected) by \(d.formatted(.dateTime.month(.abbreviated).day())).")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .glassCard(cornerRadius: 12)
    }

    // MARK: Stats tab

    @ViewBuilder
    private var statsTab: some View {
        let reps = store.reps
        if reps.isEmpty {
            Text("Log a problem and this fills in: how each week went, the problems you’ve redone and whether they got better, and which patterns still trip you up.")
                .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            thisWeekCard(reps)
            redoCard(reps)
            weeksCard(reps)
            patternsCard(reps)
            repsCard(reps)
        }
        catalogFooter
    }

    private func secs(_ s: Double?) -> String { s.map { LeetCodeAttempts.clock($0) } ?? "—" }
    private func pct(_ x: Double?) -> String { x.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }

    private func thisWeekCard(_ reps: [LeetCodeProgress.Rep]) -> some View {
        let w = LeetCodeProgress.lastSevenDays(reps, now: Date())
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                sectionLabel("Last 7 days")
                Text("vs the 7 before").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                Spacer()
                Text("\(store.uniqueSolved) problems done all-time").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            }
            HStack(alignment: .top, spacing: 0) {
                weekStat("\(w.now.reps)", "problems logged", change: w.before.reps == 0 ? nil : "\(w.now.reps - w.before.reps >= 0 ? "+" : "")\(w.now.reps - w.before.reps)",
                         better: w.now.reps >= w.before.reps)
                weekStat(pct(w.now.cleanShare), "got it, no help", change: delta(w.now.cleanShare, w.before.cleanShare),
                         better: (w.now.cleanShare ?? 0) >= (w.before.cleanShare ?? 0))
                weekStat(pct(w.now.onPaceShare), "within interview time", change: delta(w.now.onPaceShare, w.before.onPaceShare),
                         better: (w.now.onPaceShare ?? 0) >= (w.before.onPaceShare ?? 0))
                weekStat(secs(w.now.medianMediumSeconds), "typical Medium", change: timeDelta(w.now.medianMediumSeconds, w.before.medianMediumSeconds),
                         better: (w.now.medianMediumSeconds ?? 0) <= (w.before.medianMediumSeconds ?? .infinity))
            }
            Text("Interview time: Easy 15 min, Medium 25, Hard 40.")
                .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
        }
        .padding(16)
        .glassCard(cornerRadius: 12)
    }

    private func delta(_ a: Double?, _ b: Double?) -> String? {
        guard let a, let b else { return nil }
        let d = Int(((a - b) * 100).rounded())
        return d == 0 ? "same" : "\(d > 0 ? "+" : "")\(d) pts"
    }

    private func timeDelta(_ a: Double?, _ b: Double?) -> String? {
        guard let a, let b else { return nil }
        let d = a - b
        return abs(d) < 30 ? "same" : "\(LeetCodeAttempts.clock(abs(d))) \(d < 0 ? "faster" : "slower")"
    }

    private func weekStat(_ value: String, _ label: String, change: String?, better: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
            Text(label).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            if let change {
                Text(change).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(change == "same" ? Color.secondaryText : better ? Color.green : Color.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func repChip(_ r: LeetCodeProgress.Rep) -> some View {
        HStack(spacing: 4) {
            Circle().fill(r.rating.color).frame(width: 7, height: 7)
            Text(r.rating.rawValue).font(.system(size: 11, weight: .medium))
            if let s = r.seconds {
                Text(LeetCodeAttempts.clock(s)).font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(r.onPace == true ? Color.primary : Color.orange)
            }
            if r.usedHelp { Text("help").font(.system(size: 10)).foregroundStyle(.orange) }
        }
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
        .help(r.date.formatted(date: .abbreviated, time: .shortened))
    }

    @ViewBuilder
    private func redoCard(_ reps: [LeetCodeProgress.Rep]) -> some View {
        let redos = LeetCodeProgress.redos(reps)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionLabel("Problems you’ve redone")
                Spacer()
                if !redos.isEmpty {
                    Text("\(redos.filter(\.improved).count) of \(redos.count) got better")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                }
            }
            if redos.isEmpty {
                Text("When you do a problem again, each go shows here side by side, so you can see it get easier.")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
            ForEach(redos.prefix(12)) { r in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(r.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(r.difficulty.rawValue).font(.system(size: 11)).foregroundStyle(r.difficulty.color)
                        Spacer()
                        if r.improved { Label("better", systemImage: "arrow.up.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.green) }
                        else if r.worse { Label("worse", systemImage: "arrow.down.right").font(.system(size: 11, weight: .medium)).foregroundStyle(.orange) }
                    }
                    HStack(spacing: 4) {
                        ForEach(Array(r.reps.suffix(5).enumerated()), id: \.element.id) { i, rep in
                            if i > 0 { Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(.tertiary) }
                            repChip(rep)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { selectedSlug = r.slug; tab = .grind }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 12)
    }

    private func weeksCard(_ reps: [LeetCodeProgress.Rep]) -> some View {
        let weeks = LeetCodeProgress.weeks(reps, now: Date()).filter { $0.reps > 0 }
        return VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Week by week")
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    ForEach(["Week of", "Logged", "Got it, no help", "In time", "Typical Medium"], id: \.self) {
                        Text($0).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondaryText)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(weeks, id: \.start) { w in
                    GridRow {
                        Text(w.start.formatted(.dateTime.month(.abbreviated).day()))
                        Text("\(w.reps)").monospacedDigit()
                        Text(pct(w.cleanShare)).monospacedDigit()
                        Text(pct(w.onPaceShare)).monospacedDigit()
                        Text(secs(w.medianMediumSeconds)).monospacedDigit()
                    }
                    .font(.system(size: 12))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 12)
    }

    private func patternsCard(_ reps: [LeetCodeProgress.Rep]) -> some View {
        let patterns = LeetCodeProgress.patterns(reps)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                sectionLabel("By pattern")
                Text("weakest first · click to find more").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    ForEach(["Pattern", "Problems", "Got it, no help", "Typical time", "Last"], id: \.self) {
                        Text($0).font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondaryText)
                    }
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                ForEach(patterns) { p in
                    GridRow {
                        Button(p.name) { pattern = p.name; status = .todo }
                            .buttonStyle(.plainHit).foregroundStyle(Color.primary)
                        Text("\(p.problems)").monospacedDigit()
                        Text("\(p.clean) of \(p.reps)").monospacedDigit()
                            .foregroundStyle(p.cleanShare >= 0.7 ? Color.primary : Color.orange)
                        Text(secs(p.medianSeconds)).monospacedDigit()
                        Text(relative(p.last)).foregroundStyle(Color.secondaryText)
                    }
                    .font(.system(size: 12))
                }
            }
            let untouched = ProblemDomain.swe.categories.filter { c in !patterns.contains { $0.name == c } }
            if !untouched.isEmpty {
                Text("Not started: " + untouched.joined(separator: ", "))
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 12)
    }

    private func repsCard(_ reps: [LeetCodeProgress.Rep]) -> some View {
        let days = LeetCodeProgress.days(reps)
        return VStack(alignment: .leading, spacing: 10) {
            sectionLabel("Everything you’ve logged")
            ForEach(days.prefix(showAllDays ? days.count : 7), id: \.day) { d in
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondaryText)
                    ForEach(d.reps) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(r.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                            Text(r.difficulty.rawValue).font(.system(size: 11)).foregroundStyle(r.difficulty.color)
                            repChip(r)
                            if !r.notes.isEmpty {
                                Text(r.notes).font(.system(size: 11)).foregroundStyle(Color.secondaryText).lineLimit(1)
                            }
                            Spacer()
                        }
                        .contextMenu { Button("Delete", role: .destructive) { store.deleteRep(id: r.id) } }
                    }
                }
            }
            if days.count > 7 {
                Button(showAllDays ? "Show fewer" : "Show all \(days.count) days") { showAllDays.toggle() }
                    .buttonStyle(.link).font(.system(size: 12))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: 12)
    }

    private var catalogFooter: some View {
        HStack(spacing: 8) {
            Text("\(catalog.problems.count) LeetCode algorithm problems · list from \(String(catalog.generated.prefix(10)))")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            if let msg = catalog.refreshMessage {
                Text(msg).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer()
            if catalog.isRefreshing { ProgressView().controlSize(.small) }
            Button("Update from LeetCode") { Task { await catalog.refreshFromLeetCode() } }
                .disabled(catalog.isRefreshing)
                .controlSize(.small)
        }
    }

    private func sectionLabel(_ t: String) -> some View {
        Text(t).font(.system(size: 15, weight: .semibold))
    }

    @ViewBuilder
    private var celebrationBanner: some View {
        if let text = store.celebration {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(lcOrange)
                Text(text).font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassCard(in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .padding(.top, 12)
            .transition(.move(edge: .top).combined(with: .opacity))
            .task(id: text) {
                try? await Task.sleep(for: .seconds(4))
                withAnimation { store.celebration = nil }
            }
        }
    }
}

// MARK: - Row

private struct LCRow: View {
    let problem: LCProblem
    let status: LCStatus
    let active: Bool

    var body: some View {
        HStack(spacing: 8) {
            statusIcon.frame(width: 14)
            Text("\(problem.number)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 36, alignment: .trailing)
            Text(problem.title).font(.system(size: 12)).lineLimit(1)
            if problem.paidOnly {
                Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.tertiary)
            }
            if active {
                Image(systemName: "stopwatch.fill").font(.system(size: 10)).foregroundStyle(lcOrange)
            }
            Spacer(minLength: 4)
            if problem.isIn(.neetcode150) || problem.isIn(.blind75) || problem.isIn(.grind169) {
                Image(systemName: "star.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(.yellow)
                    .help(LCList.allCases.filter { problem.isIn($0) }.map(\.title).joined(separator: ", "))
            }
            Text("\(Int(problem.acceptance))%")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 28, alignment: .trailing)
            Text(problem.difficulty.short)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(problem.difficulty.color)
                .frame(width: 34, alignment: .leading)
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch status {
        case .todo:
            Image(systemName: "circle").font(.system(size: 10)).foregroundStyle(.quaternary)
        case .solved(let c):
            Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(c.color)
        case .reviewDue:
            Image(systemName: "arrow.clockwise.circle.fill").font(.system(size: 11)).foregroundStyle(.orange)
        }
    }
}

// MARK: - Log sheet

struct LCLogSheet: View {
    let problem: LCProblem
    /// From a practice draft: closing keeps the answers for later.
    let allowUnsolved: Bool
    let workedAt: Date?
    let onSave: (LeetCodeLogDetails) -> Bool
    let onDefer: ((LeetCodePracticeState.Details) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var difficulty: ProblemDifficulty?
    @State private var categories: Set<String>
    @State private var rating: Confidence?
    @State private var minutes: Int
    @State private var timed: Bool
    @State private var usedHelp = false
    @State private var notes = ""
    @State private var editing: Bool
    @State private var error: String?
    private let stopwatch: Double?

    init(problem: LCProblem, suggestedMinutes: Int?, suggestedSeconds: Double? = nil, allowUnsolved: Bool = false,
         workedAt: Date? = nil, previewReady: Bool = false, draft: LeetCodePracticeState.Details? = nil,
         onDefer: ((LeetCodePracticeState.Details) -> Void)? = nil, onSave: @escaping (LeetCodeLogDetails) -> Bool) {
        self.problem = problem; self.allowUnsolved = allowUnsolved; self.workedAt = workedAt; self.onSave = onSave; self.onDefer = onDefer
        stopwatch = suggestedSeconds
        let known = !(problem.number == 0 && problem.category.isEmpty)
        _title = State(initialValue: draft?.title ?? problem.title)
        _difficulty = State(initialValue: draft?.difficulty ?? (known ? problem.difficulty : nil))
        _categories = State(initialValue: Set(draft?.categories ?? problem.categories))
        _rating = State(initialValue: draft?.confidence ?? (previewReady ? .solid : nil))
        let suggested = suggestedSeconds.map { max(1, Int(($0 / 60).rounded())) } ?? suggestedMinutes
        _minutes = State(initialValue: draft?.minutes ?? suggested ?? 20)
        _timed = State(initialValue: draft.map { $0.minutes != nil } ?? (suggested != nil))
        _usedHelp = State(initialValue: draft?.usedHelp ?? false)
        _notes = State(initialValue: draft?.notes ?? "")
        _editing = State(initialValue: !known)
    }

    private var accent: Color { categoryColor(FocusCategories.leetCode) }
    private var ready: Bool {
        rating != nil && difficulty != nil && !categories.isEmpty
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private static let ratings: [(Confidence, String, String)] = [
        (.solid, "Got it", "Could do it again cold"),
        (.shaky, "Shaky", "Got there, wouldn’t bet on it"),
        (.struggled, "Struggled", "Didn’t get it or needed the answer"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title.isEmpty ? "Log this problem" : title)
                    .font(.system(size: 20, weight: .semibold)).lineLimit(2)
                HStack(spacing: 6) {
                    Text([difficulty?.rawValue, categories.sorted().first].compactMap { $0 }.joined(separator: " · "))
                        .foregroundStyle(Color.secondaryText)
                    Button(editing ? "Done" : "Edit") { editing.toggle() }
                        .buttonStyle(.link)
                }
                .font(.system(size: 12))
            }
            if editing { detailsEditor }

            VStack(alignment: .leading, spacing: 8) {
                Text("How did it go?").font(.system(size: 13, weight: .semibold))
                HStack(spacing: 8) {
                    ForEach(Array(Self.ratings.enumerated()), id: \.offset) { i, r in
                        Button { rating = r.0 } label: {
                            VStack(spacing: 3) {
                                Text(r.1).font(.system(size: 14, weight: .semibold))
                                Text(r.2).font(.system(size: 10)).foregroundStyle(Color.secondaryText)
                                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 64)
                            .background(RoundedRectangle(cornerRadius: 10)
                                .fill(rating == r.0 ? r.0.color.opacity(0.22) : Color.primary.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 10)
                                .stroke(rating == r.0 ? r.0.color : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plainHit)
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                        .accessibilityAddTraits(rating == r.0 ? .isSelected : [])
                    }
                }
            }

            HStack(spacing: 10) {
                Text("Time").font(.system(size: 13, weight: .semibold)).frame(width: 44, alignment: .leading)
                if timed {
                    Stepper("\(minutes) min", value: $minutes, in: 1...600).fixedSize()
                    if let stopwatch, minutes == max(1, Int((stopwatch / 60).rounded())) {
                        Text("stopwatch \(LeetCodeAttempts.clock(stopwatch))")
                            .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    Button("No time") { timed = false }.buttonStyle(.link).font(.system(size: 11))
                } else {
                    Button("Add time") { timed = true }
                    Spacer()
                }
            }
            Toggle("Used hints, AI or the solution", isOn: $usedHelp)
            TextField("Note: the trick, or what tripped you up (optional)", text: $notes, axis: .vertical)
                .lineLimit(1...3).textFieldStyle(.roundedBorder)

            if let error { Text(error).font(.system(size: 12)).foregroundStyle(.orange) }
            HStack {
                Button(allowUnsolved ? "Later" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !ready {
                    Text(rating == nil ? "Pick how it went" : "Add difficulty and pattern")
                        .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                }
                Button("Log it") { save() }
                    .disabled(!ready).keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent).tint(accent)
            }
            .controlSize(.large)
        }
        .font(.system(size: 13))
        .padding(22).frame(width: 470)
        .onDisappear {
            onDefer?(.init(title: title, difficulty: difficulty, categories: categories.sorted(), solved: nil,
                           confidence: rating, minutes: timed ? minutes : nil, usedHelp: usedHelp, notes: notes))
        }
    }

    private var detailsEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Problem title", text: $title).textFieldStyle(.roundedBorder)
            Picker("Difficulty", selection: $difficulty) {
                Text("Choose").tag(ProblemDifficulty?.none)
                ForEach(ProblemDifficulty.allCases, id: \.self) { Text($0.rawValue).tag(ProblemDifficulty?.some($0)) }
            }
            .pickerStyle(.segmented)
            Menu {
                ForEach(ProblemDomain.swe.categories, id: \.self) { category in
                    Button {
                        if categories.contains(category) { categories.remove(category) } else { categories.insert(category) }
                    } label: {
                        if categories.contains(category) { Label(category, systemImage: "checkmark") } else { Text(category) }
                    }
                }
            } label: { Text(categories.isEmpty ? "Choose a pattern" : categories.sorted().joined(separator: ", ")).lineLimit(1) }
            .fixedSize()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
    }

    private func save() {
        guard let rating, let difficulty else { return }
        let details = LeetCodeLogDetails(title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            difficulty: difficulty, categories: categories.sorted(), solved: true, confidence: rating,
            minutes: timed ? minutes : nil, usedHelp: usedHelp, notes: notes.trimmingCharacters(in: .whitespacesAndNewlines))
        if onSave(details) { dismiss() } else { error = "Couldn’t save. Your answers are kept; try again." }
    }
}
