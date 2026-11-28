import AppKit
import FocusCore
import SwiftUI

// MARK: - Window controller

@MainActor
final class PrepWindowController: NSObject, ObservableObject, NSWindowDelegate {
    private var window: NSWindow?

    func open(store: PrepStore, settings: AppSettings, openZetamac: @escaping () -> Void) {
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = PrepHubView(store: store, settings: settings, openZetamac: openZetamac)
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = "Interview Prep"
        w.setContentSize(NSSize(width: 1140, height: 820))
        w.minSize = NSSize(width: 940, height: 640)
        w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        w.isReleasedWhenClosed = false
        w.center()
        w.delegate = self
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}

// MARK: - Shared visual helpers (DESIGN.md)

private func prepCardSurface<S: View>(_ content: S, cornerRadius: CGFloat = 18) -> some View {
    content
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
}

private func prepPill(_ text: String, color: Color, filled: Bool = false) -> some View {
    Text(text)
        .font(.system(size: 11, weight: .medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(filled ? Color.white : (color == .secondary ? Color.secondaryText : color))
        .background(Capsule().fill(filled ? color : color.opacity(0.14)))
}

private func relativeDay(_ d: Date) -> String {
    let days = Calendar.current.dateComponents(
        [.day],
        from: Calendar.current.startOfDay(for: d),
        to: Calendar.current.startOfDay(for: Date())
    ).day ?? 0
    switch days {
    case ..<0: return "in \(-days)d"
    case 0:    return "today"
    case 1:    return "yesterday"
    default:   return "\(days)d ago"
    }
}

private func openExternal(_ urlString: String) {
    if let url = URL(string: urlString), !urlString.isEmpty { NSWorkspace.shared.open(url) }
}

/// Shared launch bar giving every coding problem one-click access to a blank VS Code scratch file
/// alongside its LeetCode / NeetCode / external problem link.
struct PrepLaunchButtons: View {
    @ObservedObject var store: PrepStore
    let item: PrepItem
    var compact: Bool = true

    private var fontSize: CGFloat { compact ? 11.5 : 13 }
    private var height: CGFloat { compact ? 26 : 34 }
    private var hPad: CGFloat { compact ? 9 : 12 }
    private var cornerRadius: CGFloat { compact ? 8 : 10 }

    var body: some View {
        HStack(spacing: compact ? 6 : 8) {
            if item.supportsVSCode {
                Button {
                    let fresh = NSEvent.modifierFlags.contains(.option)
                    store.openInVSCode(for: item, fresh: fresh)
                } label: {
                    Label("VS Code", systemImage: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, hPad)
                        .frame(height: height)
                        .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)
                .help("Open blank Python file in VS Code (⌥-click for a fresh blank redo)")
                .contextMenu {
                    Button("Open in VS Code") { store.openInVSCode(for: item, fresh: false) }
                    Button("New blank redo in VS Code") { store.openInVSCode(for: item, fresh: true) }
                    Divider()
                    Button("Reveal file in Finder") { store.revealStarterInFinder(for: item) }
                }
            }

            if let lcURL = item.leetCodeURL {
                Button {
                    openExternal(lcURL)
                } label: {
                    Label("LeetCode", systemImage: "arrow.up.right.square")
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, hPad)
                        .frame(height: height)
                        .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plainHit)
                .help("Open problem on LeetCode")

                if let ncURL = item.neetCodeURL {
                    Button {
                        openExternal(ncURL)
                    } label: {
                        Label("NeetCode", systemImage: "arrow.up.right.square")
                            .font(.system(size: fontSize, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, hPad)
                            .frame(height: height)
                            .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Open problem on NeetCode")
                }
            } else if !item.url.isEmpty {
                Button {
                    openExternal(item.url)
                } label: {
                    Label(item.externalLinkLabel, systemImage: "arrow.up.right.square")
                        .font(.system(size: fontSize, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, hPad)
                        .frame(height: height)
                        .background(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plainHit)
                .help("Open problem link")
            }
        }
    }
}

private struct PrepRichText: View {
    let text: String
    var fontSize: CGFloat = 13

    var body: some View {
        if text.contains("$") {
            AutoSizingMathView(content: text, fontSize: fontSize)
        } else {
            Text(.init(text))
                .font(.system(size: fontSize))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

// MARK: - Main Interview Prep Hub

struct PrepHubView: View {
    @ObservedObject var store: PrepStore
    @ObservedObject var settings: AppSettings
    var openZetamac: () -> Void = {}
    var openAsk: (String, String?) -> Void = { _, _ in }
    var initialTab: Tab = .today

    enum Tab: String, CaseIterable, Identifiable {
        case today = "Today", targets = "Targets", bank = "Bank", readiness = "Readiness"
        var id: String { rawValue }
    }

    enum BankStatus: String, CaseIterable, Identifiable {
        case all = "All", todo = "To do", due = "Due", solid = "Solid"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .today
    @State private var bankTrack: ProblemDomain? = nil
    @State private var bankQuery = ""
    @State private var bankDifficulty: ProblemDifficulty? = nil
    @State private var bankStatus: BankStatus = .all
    @State private var bankTopic: String? = nil
    @State private var bankLCList: LCList? = nil
    @State private var bankFormat: PrepFormat? = nil
    @State private var selectedItemID: String? = nil

    @State private var logTarget: PrepItem? = nil
    @State private var queueAddQuery = ""
    @State private var queueDropTarget: String? = nil
    @State private var logSuggestedMinutes: Int? = nil
    @State private var logSyncTarget: PendingSyncRep? = nil
    @State private var editingRep: PrepRep? = nil
    @State private var showJournalLog = false
    @State private var quickJournalText = ""
    @State private var quickJournalAutoParse = false
    @State private var showAddCustom = false
    @State private var showPlanSettings = false
    @State private var readinessTrack: ProblemDomain = .swe
    @State private var showAllDays = false
    @State private var showOffTargetRedos = false
    @State private var showOtherTracks = false
    @State private var showInlinePrompt = true
    @State private var revealedHints: [String: Int] = [:]
    @State private var revealedAnswers: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            switch tab {
            case .today:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        todayTab
                    }
                    .padding(20)
                    .frame(maxWidth: 960, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            case .targets:
                PrepTargetsTabView(
                    store: store,
                    startAndOpen: startAndOpen,
                    onLogItem: { item, mins in
                        logSuggestedMinutes = mins
                        logTarget = item
                    },
                    openAsk: openAsk
                )
            case .bank:
                bankTab
            case .readiness:
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        readinessTab
                    }
                    .padding(20)
                    .frame(maxWidth: 960, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(minWidth: 940, minHeight: 640)
        .onAppear {
            tab = initialTab
            if selectedItemID == nil { selectedItemID = store.dailyPlan.slots.first?.item.id ?? store.catalog.first?.id }
            store.refreshTodayDetectedActivity()
        }
        .sheet(item: $logTarget, onDismiss: { logSuggestedMinutes = nil }) { item in
            PrepDebriefSheet(store: store, item: item, stopwatch: nil, suggestedMinutes: logSuggestedMinutes, openAsk: openAsk)
        }
        .sheet(item: $logSyncTarget) { pending in
            PrepDebriefSheet(store: store, item: store.item(for: pending), stopwatch: nil,
                             pendingSync: pending, openAsk: openAsk)
        }
        .sheet(item: $store.pendingSyncForDebrief) { pending in
            PrepDebriefSheet(store: store, item: store.item(for: pending), stopwatch: nil,
                             pendingSync: pending, openAsk: openAsk)
        }
        .sheet(item: $editingRep) { rep in
            PrepDebriefSheet(store: store, item: store.item(for: rep.itemID), stopwatch: nil,
                             editingRep: rep, openAsk: openAsk)
        }
        .sheet(item: $store.pendingDebrief) { sw in
            PrepDebriefSheet(store: store, item: sw.itemID.flatMap { store.item(for: $0) }, stopwatch: sw, openAsk: openAsk)
        }
        .sheet(isPresented: $showJournalLog) {
            PrepJournalLogSheet(store: store, initialText: quickJournalText, autoParseOnAppear: quickJournalAutoParse)
                .onDisappear {
                    quickJournalText = ""
                    quickJournalAutoParse = false
                }
        }
        .sheet(item: $store.finishedMockForDebrief) { mock in
            PrepMockDebriefSheet(store: store, mock: mock, onFollowUp: openAsk)
        }
        .sheet(isPresented: $showAddCustom) {
            AddCustomPrepSheet(store: store) { created in
                selectedItemID = created.id
                tab = .bank
            }
        }
    }

    // MARK: Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Interview Prep")
                    .font(.system(size: 16, weight: .semibold))
                Text("SWE · Quant · ML · \(store.state.config.dailyMinMinutes)–\(store.state.config.dailyTargetMinutes)m daily")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer()
            Picker("", selection: $tab) {
                ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 340)
            Spacer()
            Button {
                quickJournalAutoParse = false
                showJournalLog = true
            } label: {
                Label("Log thoughts", systemImage: "square.and.pencil")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .foregroundStyle(Color.accentColor)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
            }
            .buttonStyle(.plainHit)
            .help("Type freely about one or multiple problems — AI parses into structured logs")

            Button {
                showAddCustom = true
            } label: {
                Label("Add problem", systemImage: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plainHit)
            .help("Add a custom SWE, Quant, or ML problem")

            Button {
                showPlanSettings.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 13, weight: .medium))
                    .iconTarget(32)
                    .background(Circle().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plainHit)
            .help("Daily budget, track split, and upcoming interview")
            .accessibilityLabel("Prep plan settings")
            .popover(isPresented: $showPlanSettings, arrowEdge: .bottom) {
                PrepSettingsPopover(store: store)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: Today tab

    @ViewBuilder
    private var todayTab: some View {
        let activeList = store.activeTargetList
        let isFocusedTrackFinal = activeList != nil
        if let mock = store.activeMock {
            PrepActiveMockCard(store: store, mock: mock)
        }
        if let running = store.state.running {
            activeStopwatchCard(running)
        }
        todayBudgetHero
        if let activeList {
            CompanyFinalBanner(
                store: store,
                list: activeList,
                openTargetsTab: { tab = .targets },
                startAndOpen: startAndOpen,
                onLogItem: { item, mins in
                    logSuggestedMinutes = mins
                    logTarget = item
                }
            )
        }
        if !store.state.unloggedStopwatches.isEmpty && store.pendingDebrief == nil {
            unloggedStopwatchesCard
        }
        workedOnTodayCard
        if !store.olderPendingSync.isEmpty {
            pendingSyncInboxCard
        }
        dailyQueueCard
        quickJournalStrip
        if isFocusedTrackFinal {
            let plannedIDs = Set(store.dailyPlan.slots.map(\.item.id))
            let targetExtraDue = store.focusedDueQueue.filter { !plannedIDs.contains($0.itemID) }
            if !targetExtraDue.isEmpty {
                moreDueRedosCard(items: targetExtraDue, title: "More target redos due")
            }
            let offTarget = store.offTargetDueQueue
            if !offTarget.isEmpty {
                DisclosureGroup(isExpanded: $showOffTargetRedos) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(offTarget.prefix(8), id: \.itemID) { state in
                            dueRedoRow(state)
                        }
                    }
                    .padding(.top, 10)
                } label: {
                    HStack(spacing: 8) {
                        Text("\(offTarget.count) off-target redos paused during \(activeList?.company ?? "final")")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                        Spacer()
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.035)))
            }
            if store.activeMock == nil {
                DisclosureGroup(isExpanded: $showOtherTracks) {
                    VStack(alignment: .leading, spacing: 12) {
                        PrepMockLauncherCard(store: store)
                        mentalMathStrip
                    }
                    .padding(.top, 10)
                } label: {
                    Text("Other tracks & mocks (Quant, ML, Zetamac)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.035)))
            }
        } else {
            if store.activeMock == nil {
                PrepMockLauncherCard(store: store)
            }
            mentalMathStrip
            let plannedIDs = Set(store.dailyPlan.slots.map(\.item.id))
            let extraDue = store.dueQueue.filter { !plannedIDs.contains($0.itemID) }
            if !extraDue.isEmpty {
                moreDueRedosCard(items: extraDue, title: "More cold redos due")
            }
        }
    }

    private var todayBudgetHero: some View {
        let mins = store.todayPrepMinutes
        let trackMins = store.todayTrackMinutes()
        let floorMin = Double(store.state.config.dailyMinMinutes)
        let targetMin = Double(max(store.selectedBudget, store.state.config.dailyMinMinutes))
        let metFloor = mins >= floorMin
        let progress = min(1.0, mins / max(1, targetMin))

        return prepCardSurface(
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 18) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.08), lineWidth: 9)
                        Circle()
                            .trim(from: 0, to: progress)
                            .stroke(metFloor ? Color.good : ProblemDomain.swe.color,
                                    style: StrokeStyle(lineWidth: 9, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text(PrepClock.minutesLabel(mins))
                                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                            Text("of \(PrepClock.minutesLabel(targetMin))")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    .frame(width: 96, height: 96)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(metFloor
                                 ? (mins >= targetMin ? "Daily target hit" : "1h floor hit — keep stacking")
                                 : "\(PrepClock.minutesLabel(floorMin - mins)) to your 1h floor")
                                .font(.system(size: 18, weight: .semibold))
                            if store.activeTargetList == nil,
                               let interview = store.state.config.upcomingInterview,
                               let d = interview.daysLeft(from: Date()) {
                                prepPill("\(interview.title) · \(d == 0 ? "today" : "\(d)d")",
                                         color: interview.track?.color ?? ProblemDomain.swe.color)
                            }
                        }
                        HStack(spacing: 14) {
                            let visibleTracks: [ProblemDomain] = {
                                guard let active = store.activeTargetList else { return ProblemDomain.allCases }
                                return ProblemDomain.allCases.filter { $0 == active.track || (trackMins[$0] ?? 0) >= 0.5 }
                            }()
                            ForEach(visibleTracks, id: \.self) { track in
                                HStack(spacing: 5) {
                                    Circle().fill(track.color).frame(width: 7, height: 7)
                                    Text(track.rawValue).font(.system(size: 12, weight: .medium))
                                    Text(PrepClock.minutesLabel(trackMins[track] ?? 0))
                                        .font(.system(size: 12).monospacedDigit())
                                        .foregroundStyle(Color.secondaryText)
                                }
                            }
                            Text("· \(store.todayRatedCount) rep\(store.todayRatedCount == 1 ? "" : "s") rated")
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                            if let active = store.activeTargetList, visibleTracks.count < ProblemDomain.allCases.count {
                                Text("· other tracks paused for \(active.company)")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                        HStack(spacing: 6) {
                            Text("Today's budget")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                            ForEach([60, 90, 120], id: \.self) { b in
                                Button {
                                    store.selectedBudget = b
                                } label: {
                                    Text(b == 60 ? "1h" : b == 90 ? "1.5h" : "2h")
                                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .padding(.horizontal, 10)
                                        .frame(height: 28)
                                        .foregroundStyle(store.selectedBudget == b ? Color.primary : Color.secondaryText)
                                        .background(Capsule().fill(store.selectedBudget == b ? Color.primary.opacity(0.12) : Color.primary.opacity(0.04)))
                                }
                                .buttonStyle(.plainHit)
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    if let running = store.state.running {
                        Button {
                            store.discardStopwatch()
                        } label: {
                            Label("Cancel", systemImage: "xmark")
                                .font(.system(size: 14, weight: .medium))
                                .padding(.horizontal, 14)
                                .frame(height: 40)
                                .foregroundStyle(Color.secondaryText)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plainHit)
                        .help("Cancel \(running.title ?? "this attempt"). Nothing is logged.")
                        Button {
                            _ = store.stopStopwatch(openDebrief: true)
                        } label: {
                            Label("Stop & debrief", systemImage: "stop.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .foregroundStyle(.white)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.red))
                        }
                        .buttonStyle(.plainHit)
                        .help("Stop \(running.title ?? "rep") and rate how it went (⌃⌥⌘])")
                    } else if let first = store.dailyPlan.slots.first?.item {
                        Button {
                            startAndOpen(first)
                        } label: {
                            Label("Start next", systemImage: "play.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .foregroundStyle(.white)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(first.track.color))
                        }
                        .buttonStyle(.plainHit)
                        .help("Start \(first.title) (\(first.track.rawValue), \(first.targetMinutes)m)")
                    }
                }
            }
        )
    }

    private var quickJournalStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
            TextField("Worked off-timer or explored new approaches? Dump how it went (e.g. \"~3h on Heaters & Course Schedule, figured out 3-state DFS…\")",
                      text: $quickJournalText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit {
                    guard !quickJournalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    quickJournalAutoParse = true
                    showJournalLog = true
                }
            Button {
                quickJournalAutoParse = !quickJournalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                showJournalLog = true
            } label: {
                Text(quickJournalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Log thoughts" : "Parse & log")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .foregroundStyle(quickJournalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.primary : Color.white)
                    .background(Capsule().fill(quickJournalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.primary.opacity(0.07) : Color.accentColor))
            }
            .buttonStyle(.plainHit)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75))
    }

    private func activeStopwatchCard(_ running: RunningPrepAttempt) -> some View {
        let elapsed = running.elapsed(at: store.now)
        let targetSec = Double(running.targetMinutes * 60)
        let over = elapsed > targetSec
        let item = running.itemID.flatMap { store.item(for: $0) }
        let nextFU = running.isFollowUp ? nil : item.flatMap { store.nextFollowUp(for: $0.id) }

        return prepCardSurface(
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            prepPill(running.track.rawValue, color: running.track.color)
                            prepPill(running.difficulty.rawValue, color: running.difficulty.color)
                            if running.isFollowUp {
                                prepPill("Follow-up round", color: .accentColor, filled: true)
                            }
                            if let item, !item.topic.isEmpty {
                                Text(item.topic).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            }
                            if running.peekedHelp {
                                prepPill("Hint peeked", color: .orange)
                            }
                        }
                        Text(item?.displayTitle ?? running.title ?? "Timed interview rep")
                            .font(.system(size: 18, weight: .semibold))
                            .lineLimit(2)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(PrepClock.format(elapsed))
                            .font(.system(size: 32, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(over ? Color.red : Color.primary)
                        Text(over ? "over \(running.targetMinutes)m target" : "target \(running.targetMinutes):00 · ⌃⌥⌘]")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(over ? Color.red : Color.secondaryText)
                    }
                }

                if running.isFollowUp, let fuPrompt = running.followUpPrompt, !fuPrompt.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Active follow-up")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text(fuPrompt)
                                .font(.system(size: 13))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.09)))
                } else if let nextFU {
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Round 2 \(nextFU.list.company) follow-up ready")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                            Text(nextFU.followUp.prompt)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 6)
                        Button {
                            _ = store.stopStopwatch(openDebrief: true)
                        } label: {
                            Text("Base done → Follow-up")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 11).frame(height: 30)
                                .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                                .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plainHit)
                        .help("Lock in base solve time, rate it, and launch a 20m follow-up timer")
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.06)))
                }

                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule().fill(over ? Color.red : running.track.color)
                            .frame(width: max(6, g.size.width * min(1, elapsed / max(1, targetSec))))
                    }
                }
                .frame(height: 6)

                HStack(spacing: 10) {
                    if let item {
                        PrepLaunchButtons(store: store, item: item, compact: false)
                    }
                    if let item, item.hasInlinePrompt {
                        Button {
                            showInlinePrompt.toggle()
                        } label: {
                            Label(showInlinePrompt ? "Hide prompt" : "Show prompt", systemImage: "doc.text")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 12).frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plainHit)
                    }
                    Spacer()
                    Button {
                        store.discardStopwatch()
                    } label: {
                        Label("Cancel", systemImage: "xmark")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Cancel this attempt. Nothing is logged.")
                    Button {
                        _ = store.stopStopwatch(openDebrief: true)
                    } label: {
                        Label("Stop & debrief", systemImage: "stop.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.red))
                    }
                    .buttonStyle(.plainHit)
                }

                if let item, item.hasInlinePrompt, showInlinePrompt {
                    Divider()
                    inlinePromptView(item, trackRunningPeek: true)
                }
            }
        )
    }

    private var unloggedStopwatchesCard: some View {
        prepCardSurface(
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Stopped attempts waiting for debrief",
                             subtitle: "Rate how each timed rep went so your spaced repetition and readiness stats stay accurate.")
                ForEach(store.state.unloggedStopwatches.reversed()) { sw in
                    HStack(spacing: 10) {
                        Circle().fill(sw.track.color).frame(width: 8, height: 8)
                        Text(sw.title ?? "Timed rep").font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(PrepClock.format(sw.seconds))
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(sw.withinTarget ? Color.primary : Color.orange)
                        Text(relativeDay(sw.endedAt)).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        Spacer()
                        Button("Dismiss") { store.dismissUnlogged(sw.id) }
                            .buttonStyle(.plainHit).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                            .frame(minHeight: 30)
                        Button {
                            store.pendingDebrief = sw
                        } label: {
                            Text("Debrief")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Capsule().fill(sw.track.color.opacity(0.16)))
                                .foregroundStyle(sw.track.color)
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }
        )
    }

    private var workedOnTodayCard: some View {
        let logged = store.todayReps
        let acceptedToday = store.todayPendingSync
        let detected = store.todayDetectedActivity
        let subtitle: String = {
            var parts: [String] = []
            parts.append("\(logged.count) logged")
            if !acceptedToday.isEmpty {
                parts.append("\(acceptedToday.count) accepted on LeetCode (unrated)")
            }
            if !detected.isEmpty {
                parts.append("\(detected.count) seen on screen (not logged)")
            }
            return parts.joined(separator: " · ") + " — only logged reps count toward cold mastery & spaced repetition."
        }()

        return prepCardSurface(
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    SectionTitle("Worked on today", subtitle: subtitle)
                    Spacer(minLength: 8)
                    if !settings.leetCodeUsername.trimmingCharacters(in: .whitespaces).isEmpty {
                        Button {
                            Task { await store.syncNow() }
                        } label: {
                            Label(store.syncing ? "Syncing…" : "Sync LeetCode", systemImage: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                                .foregroundStyle(Color.secondaryText)
                        }
                        .buttonStyle(.plainHit)
                        .disabled(store.syncing)
                        .help("Pull recent accepted LeetCode submissions now")
                    }
                }

                if logged.isEmpty && acceptedToday.isEmpty && detected.isEmpty {
                    Text("Nothing logged or seen on screen today yet. Start a slot below, click Log thoughts, or Sync LeetCode.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.secondaryText)
                } else {
                    if !logged.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(logged) { rep in
                                let nextFU = store.nextFollowUp(for: rep.itemID)
                                let repItem = store.item(for: rep.itemID)
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.good)
                                    Text(rep.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                    if rep.isFollowUp {
                                        prepPill("Follow-up", color: .accentColor)
                                    }
                                    repBadge(rep)
                                    if let back = openRedo(for: rep) {
                                        prepPill(back <= Date() ? "↻ Redo now" : "↻ \(redoWhen(back))", color: .accentColor)
                                            .help(store.reviewStates[rep.itemID]?.requestedRedoFocus.map { "You asked for this back from blank · \($0)" } ?? "You asked for this back from blank")
                                    }
                                    if !rep.approaches.isEmpty {
                                        Text(rep.approaches.prefix(2).joined(separator: " · "))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(rep.track.color)
                                            .lineLimit(1)
                                    }
                                    let blurb = (rep.takeaway?.isEmpty == false) ? rep.takeaway! : rep.notes
                                    if !blurb.isEmpty {
                                        Text(blurb)
                                            .font(.system(size: 12))
                                            .foregroundStyle(Color.secondaryText)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 6)
                                    if store.state.running == nil, let repItem, let nextFU {
                                        Button {
                                            store.startFollowUp(item: repItem, followUp: nextFU.followUp, targetMinutes: 20)
                                            if repItem.supportsVSCode { store.openInVSCode(for: repItem, fresh: false, followUp: nextFU.followUp) }
                                        } label: {
                                            Label("Follow-up 20m", systemImage: "arrow.turn.down.right")
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(Color.accentColor)
                                                .padding(.horizontal, 9).frame(height: 26)
                                                .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                        }
                                        .buttonStyle(.plainHit)
                                        .help("Start Round 2 follow-up: \(nextFU.followUp.prompt)")
                                    }
                                    Text(rep.date.formatted(date: .omitted, time: .shortened))
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(Color.secondaryText)
                                    Menu {
                                        redoMenuItems(for: rep)
                                    } label: {
                                        Image(systemName: "arrow.counterclockwise")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(openRedo(for: rep) != nil ? Color.accentColor : Color.secondaryText)
                                            .frame(width: 26, height: 26)
                                            .background(Capsule().fill(Color.primary.opacity(0.05)))
                                    }
                                    .menuStyle(.button)
                                    .buttonStyle(.plainHit)
                                    .menuIndicator(.hidden)
                                    .fixedSize()
                                    .help("Do it again soon from a blank file")
                                    Button("Edit") { editingRep = rep }
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(Color.secondaryText)
                                        .padding(.horizontal, 8).frame(height: 26)
                                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                                        .buttonStyle(.plainHit)
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.good.opacity(0.06)))
                                .contextMenu {
                                    Menu("Do it again") { redoMenuItems(for: rep) }
                                    Button("Edit rep…") { editingRep = rep }
                                    Button("Delete rep", role: .destructive) { store.deleteRep(id: rep.id) }
                                }
                            }
                        }
                    }

                    if !acceptedToday.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Accepted on LeetCode today · rate to count")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.orange)
                            ForEach(acceptedToday) { pending in
                                pendingSyncRow(pending)
                            }
                        }
                    }

                    if !detected.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Seen on screen today · not logged yet")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.secondaryText)
                            ForEach(detected) { det in
                                HStack(spacing: 8) {
                                    Image(systemName: "eye")
                                        .font(.system(size: 12))
                                        .foregroundStyle(Color.orange)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(det.item.displayTitle)
                                            .font(.system(size: 13, weight: .medium))
                                            .lineLimit(1)
                                        Text("~\(det.activeMinutes)m active · \(det.sourceHint) · last seen \(det.lastSeen.formatted(date: .omitted, time: .shortened))")
                                            .font(.system(size: 11).monospacedDigit())
                                            .foregroundStyle(Color.secondaryText)
                                    }
                                    Spacer(minLength: 8)
                                    Button {
                                        logSuggestedMinutes = det.activeMinutes
                                        logTarget = det.item
                                    } label: {
                                        Text("Log rep")
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .padding(.horizontal, 10).frame(height: 28)
                                            .background(Capsule().fill(Color.orange.opacity(0.16)))
                                            .foregroundStyle(Color.orange)
                                    }
                                    .buttonStyle(.plainHit)
                                    Button {
                                        store.dismissDetectedToday(det.item.id)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 11))
                                            .foregroundStyle(Color.secondaryText)
                                            .iconTarget(28)
                                    }
                                    .buttonStyle(.plainHit)
                                    .help("Dismiss for today")
                                    .accessibilityLabel("Dismiss detected problem")
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.06)))
                            }
                        }
                    }
                }
            }
        )
    }

    private var pendingSyncInboxCard: some View {
        prepCardSurface(
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Earlier LeetCode solves waiting for rating",
                             subtitle: "Recent accepted submissions don't count as clean solves until you rate how they went.")
                ForEach(store.olderPendingSync.prefix(6)) { pending in
                    pendingSyncRow(pending)
                }
            }
        )
    }

    private func pendingSyncRow(_ pending: PendingSyncRep) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(pending.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("Accepted \(relativeDay(pending.acceptedAt))")
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: 8)
            ForEach(Confidence.allCases, id: \.self) { rating in
                Button {
                    store.ratePendingSync(pending, rating: rating, usedHelp: false)
                } label: {
                    Text(rating.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 9).frame(height: 28)
                        .background(Capsule().fill(rating.color.opacity(0.14)))
                        .foregroundStyle(rating.color)
                }
                .buttonStyle(.plainHit)
            }
            Button {
                store.ratePendingSync(pending, rating: .shaky, usedHelp: true)
            } label: {
                Text("Used help")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                    .foregroundStyle(Color.secondaryText)
            }
            .buttonStyle(.plainHit)
            Button {
                logSyncTarget = pending
            } label: {
                Text("Notes…")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .foregroundStyle(Color.accentColor)
            }
            .buttonStyle(.plainHit)
            .help("Write how it went and let AI fill structured fields")
            Button {
                store.dismissPendingSync(pending)
            } label: {
                Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(Color.secondaryText).iconTarget(28)
            }
            .buttonStyle(.plainHit)
            .help("Ignore this synced submission")
            .accessibilityLabel("Dismiss synced submission")
        }
    }

    private var dailyQueueCard: some View {
        let plan = store.dailyPlan
        return prepCardSurface(
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    SectionTitle(
                        "Today's optimal session (\(PrepClock.minutesLabel(Double(plan.totalEstimatedMinutes))))",
                        subtitle: plan.summary.isEmpty
                            ? "Cold redos first, then interleaved timed reps across your most under-invested tracks."
                            : plan.summary
                    )
                    Spacer()
                    if !store.state.manualQueue.isEmpty {
                        Button("Reset order") { store.resetQueueOrder() }
                            .buttonStyle(.plainHit)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                            .help("Go back to Focus's suggested order")
                    }
                }
                if plan.slots.isEmpty {
                    Text("You've cleared every slot in today's plan. Add a problem below or pick one in Bank.")
                        .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
                } else {
                    ForEach(Array(plan.slots.enumerated()), id: \.element.id) { index, slot in
                        planSlotRow(slot, index: index, count: plan.slots.count)
                            .overlay(alignment: .top) {
                                if queueDropTarget == slot.item.id {
                                    Capsule().fill(Color.accentColor).frame(height: 3).offset(y: -7)
                                }
                            }
                            .draggable(slot.item.id)
                            .dropDestination(for: String.self) { ids, _ in
                                guard let id = ids.first, id != slot.item.id else { return false }
                                store.moveInQueue(id, to: index)
                                return true
                            } isTargeted: { on in
                                if on { queueDropTarget = slot.item.id }
                                else if queueDropTarget == slot.item.id { queueDropTarget = nil }
                            }
                    }
                }
                queueAddField
            }
        )
    }

    private var queueAddMatches: [PrepItem] {
        let q = queueAddQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return [] }
        let queued = Set(store.dailyPlan.slots.map(\.item.id))
        let hits = store.catalog.filter { item in
            !queued.contains(item.id)
                && (item.title.lowercased().contains(q) || item.lcNumber.map(String.init) == q || item.lcSlug?.contains(q) == true)
        }
        return Array(hits.sorted { a, b in
            let pa = a.title.lowercased().hasPrefix(q), pb = b.title.lowercased().hasPrefix(q)
            if pa != pb { return pa }
            return a.title.count < b.title.count
        }.prefix(6))
    }

    private var queueAddField: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                TextField("Add a problem to the queue (name or LeetCode #)", text: $queueAddQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .onSubmit {
                        if let first = queueAddMatches.first { addToQueue(first) }
                    }
            }
            .padding(.horizontal, 12).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))

            ForEach(queueAddMatches) { item in
                Button { addToQueue(item) } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2, style: .continuous)
                            .fill(item.track.color).frame(width: 3, height: 16)
                        Text(item.displayTitle).font(.system(size: 13)).lineLimit(1)
                        prepPill(item.difficulty.rawValue, color: item.difficulty.color)
                        Spacer()
                        Text("Add").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 12).frame(height: 30)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plainHit)
            }
        }
    }

    private func addToQueue(_ item: PrepItem) {
        store.addToQueue(item.id)
        queueAddQuery = ""
    }

    private func planSlotRow(_ slot: PrepPlanner.Slot, index: Int, count: Int) -> some View {
        let item = slot.item
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.secondaryText.opacity(0.7))
                    .frame(width: 12)
                    .help("Drag to reorder")
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(item.track.color)
                    .frame(width: 4, height: 46)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(slot.kind.rawValue)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(slot.kind == .companyTarget ? item.track.color : (slot.kind == .coldRedo ? Color.orange : (slot.kind == .yourPick ? Color.accentColor : Color.secondaryText)))
                        prepPill(item.track.rawValue, color: item.track.color)
                        prepPill(item.difficulty.rawValue, color: item.difficulty.color)
                        Text("\(slot.estimatedMinutes)m")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                    }
                    Text(item.displayTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(slot.reason)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedItemID = item.id
                    tab = .bank
                }

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    if slot.candidateCount > 1 {
                        Button {
                            store.swapSlot(slot.id)
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.secondaryText)
                                .iconTarget(32)
                                .background(Circle().fill(Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plainHit)
                        .help("Swap for the next best candidate")
                        .accessibilityLabel("Swap problem")
                    }

                    Button {
                        copyGrillPrompt(for: item)
                    } label: {
                        Label("Grill", systemImage: "sparkles")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(item.track.color)
                            .padding(.horizontal, 10).frame(height: 32)
                            .background(Capsule().fill(item.track.color.opacity(0.10)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Copy a zero-spoiler \(PrepAgentPrompt.skill(for: item)) prompt for Antigravity / Claude (auto-logs back to Focus)")

                    Button {
                        logTarget = item
                    } label: {
                        Text("Log")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, 10).frame(height: 32)
                            .background(Capsule().fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)

                    if let nextFU = store.nextFollowUp(for: item.id) {
                        Button {
                            store.startFollowUp(item: item, followUp: nextFU.followUp, targetMinutes: 20)
                            if item.supportsVSCode { store.openInVSCode(for: item, fresh: false, followUp: nextFU.followUp) }
                        } label: {
                            Label("20m FU", systemImage: "arrow.turn.down.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .padding(.horizontal, 10).frame(height: 32)
                                .foregroundStyle(Color.accentColor)
                                .background(Capsule().fill(Color.accentColor.opacity(0.13)))
                        }
                        .buttonStyle(.plainHit)
                        .help("Start 20m follow-up: \(nextFU.followUp.prompt)")
                    }

                    Button {
                        startAndOpen(item)
                    } label: {
                        Label("Start", systemImage: "play.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 32)
                            .foregroundStyle(.white)
                            .background(Capsule().fill(item.track.color))
                    }
                    .buttonStyle(.plainHit)
                }
            }

            if item.supportsVSCode || !item.url.isEmpty {
                PrepLaunchButtons(store: store, item: item, compact: true)
                    .padding(.leading, 16)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
        .contextMenu {
            Button("Start timed rep") { startAndOpen(item) }
            if item.supportsVSCode {
                Button("Start timer + open in VS Code") {
                    store.start(item: item)
                    store.openInVSCode(for: item, fresh: false)
                }
                Button("Open in VS Code") { store.openInVSCode(for: item, fresh: false) }
                Button("New blank redo in VS Code") { store.openInVSCode(for: item, fresh: true) }
            }
            if let lcURL = item.leetCodeURL { Button("Open on LeetCode") { openExternal(lcURL) } }
            if let ncURL = item.neetCodeURL { Button("Open on NeetCode") { openExternal(ncURL) } }
            Button("Log rep…") { logTarget = item }
            Divider()
            if index > 0 {
                Button("Move to top") { store.moveInQueue(item.id, to: 0) }
                Button("Move up") { store.moveInQueue(item.id, by: -1) }
            }
            if index < count - 1 {
                Button("Move down") { store.moveInQueue(item.id, by: 1) }
            }
            Button("Remove from today's queue") { store.removeFromQueue(item.id) }
        }
    }

    private var mentalMathStrip: some View {
        prepCardSurface(
            HStack(spacing: 12) {
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ProblemDomain.quant.color)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(ProblemDomain.quant.color.opacity(0.14)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Quant mental math warmup (Zetamac)")
                        .font(.system(size: 13, weight: .semibold))
                    Text("2-minute arithmetic drill — ideal right before Quant probability reps.")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button {
                    openZetamac()
                } label: {
                    Text("Open Math Sprint")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(Capsule().fill(ProblemDomain.quant.color.opacity(0.15)))
                        .foregroundStyle(ProblemDomain.quant.color)
                }
                .buttonStyle(.plainHit)
            },
            cornerRadius: 16
        )
    }

    /// The rep's "do it again soon" time while that request is still open (nothing logged since).
    private func openRedo(for rep: PrepRep) -> Date? {
        guard let at = rep.redoAt, store.requestedRedo(for: rep.itemID) == at else { return nil }
        return at
    }

    private func redoWhen(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if cal.isDateInTomorrow(date) { return "tomorrow" }
        return date.formatted(.dateTime.weekday(.abbreviated))
    }

    @ViewBuilder
    private func redoMenuItems(for rep: PrepRep) -> some View {
        ForEach(PrepRedoSoon.allCases) { choice in
            Button(choice.rawValue) { store.setRedo(repID: rep.id, choice: choice) }
        }
        if openRedo(for: rep) != nil {
            Divider()
            Button("Don't bring it back early") { store.setRedo(repID: rep.id, choice: nil) }
        }
        Divider()
        if rep.noRedo {
            Button("Schedule redos again") { store.setNoRedo(repID: rep.id, false) }
        } else {
            Button("No redo (too easy)") { store.setNoRedo(repID: rep.id, true) }
        }
    }

    private func moreDueRedosCard(items: [PrepScheduler.ReviewState], title: String) -> some View {
        prepCardSurface(
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("\(title) (\(items.count))",
                             subtitle: "Ordered most overdue first. Redo cold without peeking.")
                ForEach(items.prefix(6), id: \.itemID) { state in
                    dueRedoRow(state)
                }
            }
        )
    }

    @ViewBuilder
    private func dueRedoRow(_ state: PrepScheduler.ReviewState) -> some View {
        if let item = store.item(for: state.itemID) {
            HStack(spacing: 10) {
                Circle().fill(item.track.color).frame(width: 7, height: 7)
                Text(item.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                prepPill(state.lastRating.rawValue, color: state.lastRating.color)
                Spacer()
                Text("last \(relativeDay(state.lastDate))")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                if item.supportsVSCode {
                    Button {
                        store.openInVSCode(for: item, fresh: NSEvent.modifierFlags.contains(.option))
                    } label: {
                        Label("VS Code", systemImage: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Open blank Python file in VS Code (⌥-click for a fresh blank redo)")
                }
                Button {
                    startAndOpen(item)
                } label: {
                    Text("Redo")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Capsule().fill(item.track.color.opacity(0.15)))
                        .foregroundStyle(item.track.color)
                }
                .buttonStyle(.plainHit)
            }
        }
    }

    // MARK: Bank tab

    private var filteredBank: [PrepItem] {
        var list = store.catalog
        if store.state.config.hidePremium { list = list.filter { !$0.lcPaidOnly } }
        if let bankTrack { list = list.filter { $0.track == bankTrack } }
        if let bankDifficulty { list = list.filter { $0.difficulty == bankDifficulty } }
        if let bankTopic { list = list.filter { $0.topic == bankTopic } }
        if let bankFormat { list = list.filter { $0.format == bankFormat } }
        if let bankLCList { list = list.filter { ($0.lcListMask & bankLCList.rawValue) != 0 } }

        switch bankStatus {
        case .all: break
        case .todo:
            list = list.filter { !store.solvedItemIDs.contains($0.id) }
        case .due:
            let due = Set(store.dueQueue.map(\.itemID))
            list = list.filter { due.contains($0.id) }
        case .solid:
            list = list.filter {
                let m = store.reviewStates[$0.id]?.mastery
                return m == .solid || m == .mastered
            }
        }

        let q = bankQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !q.isEmpty {
            if let num = Int(q) {
                let exact = list.filter { $0.lcNumber == num }
                let other = list.filter { $0.lcNumber != num && ($0.title.lowercased().contains(q) || ($0.lcNumber.map { String($0).hasPrefix(q) } ?? false)) }
                return exact + other
            }
            let terms = q.split(separator: " ").map(String.init)
            list = list.filter { item in
                let hay = "\(item.lcNumber.map(String.init) ?? "") \(item.title) \(item.topic) \(item.sourceLabel)".lowercased()
                return terms.allSatisfy { hay.contains($0) }
            }
        }
        return list
    }

    private var bankTab: some View {
        let items = filteredBank
        let selected = selectedItemID.flatMap { id in items.first { $0.id == id } } ?? items.first
        return HStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    trackChip("All", selected: bankTrack == nil, color: .primary) {
                        bankTrack = nil; bankTopic = nil; bankLCList = nil; bankFormat = nil
                    }
                    ForEach(ProblemDomain.allCases, id: \.self) { t in
                        trackChip(t.rawValue, selected: bankTrack == t, color: t.color) {
                            bankTrack = t; bankTopic = nil; bankLCList = nil; bankFormat = nil
                        }
                    }
                    Spacer()
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Color.secondaryText)
                    TextField("Search title, #146, topic, or source", text: $bankQuery)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                    if !bankQuery.isEmpty {
                        Button { bankQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Color.secondaryText).iconTarget(26)
                        }
                        .buttonStyle(.plainHit).padding(-6)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))

                HStack(spacing: 6) {
                    ForEach(ProblemDifficulty.allCases, id: \.self) { d in
                        Button {
                            bankDifficulty = bankDifficulty == d ? nil : d
                        } label: {
                            Text(d.rawValue)
                                .font(.system(size: 11, weight: .medium))
                                .padding(.horizontal, 8).frame(height: 26)
                                .foregroundStyle(bankDifficulty == d ? d.color : Color.secondaryText)
                                .background(Capsule().fill(bankDifficulty == d ? d.color.opacity(0.16) : Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plainHit)
                    }
                    Spacer()
                    Picker("", selection: $bankStatus) {
                        ForEach(BankStatus.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 196)
                }

                HStack(spacing: 10) {
                    let topics = bankTrack?.categories ?? ProblemDomain.allCases.flatMap(\.categories)
                    Menu {
                        Button("Any topic") { bankTopic = nil }
                        Divider()
                        ForEach(topics, id: \.self) { t in Button(t) { bankTopic = t } }
                    } label: {
                        Text(bankTopic ?? "Topic").font(.system(size: 12))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    if bankTrack == nil || bankTrack == .swe {
                        Menu {
                            Button("All SWE") { bankLCList = nil; bankFormat = nil }
                            Button("Practical & Systems") { bankLCList = nil; bankFormat = .practical }
                            Divider()
                            ForEach(LCList.allCases) { l in
                                Button(l.title) { bankFormat = nil; bankLCList = l }
                            }
                        } label: {
                            Text(bankFormat == .practical ? "Practical & Systems" : (bankLCList?.title ?? "List"))
                                .font(.system(size: 12))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    } else if bankTrack == .ml {
                        Menu {
                            Button("All ML") { bankFormat = nil }
                            Button("ML Coding (PyTorch/NumPy)") { bankFormat = .mlCoding }
                            Button("ML Theory & Systems") { bankFormat = .mlTheory }
                        } label: {
                            Text(bankFormat?.shortLabel ?? "Format").font(.system(size: 12))
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }

                    if bankTopic != nil || bankLCList != nil || bankFormat != nil || bankDifficulty != nil || bankStatus != .all || !bankQuery.isEmpty {
                        Button("Reset") {
                            bankTopic = nil; bankLCList = nil; bankFormat = nil; bankDifficulty = nil; bankStatus = .all; bankQuery = ""
                        }
                        .buttonStyle(.plainHit).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    Text("\(items.count) items")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(Color.secondaryText)
                }

                // Selecting a row ONLY previews it — never starts a timer or hijacks Focus.
                List(items, selection: $selectedItemID) { item in
                    BankItemRow(item: item, state: store.reviewStates[item.id], solved: store.solvedItemIDs.contains(item.id),
                                running: store.state.running?.itemID == item.id)
                        .tag(item.id)
                        .contextMenu {
                            Button("Start timed rep") { startAndOpen(item) }
                            if item.supportsVSCode {
                                Button("Start timer + open in VS Code") {
                                    store.start(item: item)
                                    store.openInVSCode(for: item, fresh: false)
                                }
                                Button("Open in VS Code") { store.openInVSCode(for: item, fresh: false) }
                                Button("New blank redo in VS Code") { store.openInVSCode(for: item, fresh: true) }
                            }
                            if let lcURL = item.leetCodeURL {
                                Button("Open on LeetCode") { openExternal(lcURL) }
                                if let ncURL = item.neetCodeURL { Button("Open on NeetCode") { openExternal(ncURL) } }
                            } else if !item.url.isEmpty {
                                Button("Open \(item.externalLinkLabel)") { openExternal(item.url) }
                            }
                            Button("Log rep…") { logTarget = item }
                            Divider()
                            Button("Add to today's queue") { store.addToQueue(item.id) }
                            Button("Do next (top of queue)") { store.addToQueue(item.id, atTop: true) }
                            if item.isCustom {
                                Divider()
                                Button("Delete custom item", role: .destructive) { store.deleteCustomItem(id: item.id) }
                            }
                        }
                }
                .listStyle(.inset)
            }
            .padding(14)
            .frame(width: 410)

            Divider()

            ScrollView {
                if let item = selected {
                    VStack(alignment: .leading, spacing: 16) {
                        bankDetailPane(item)
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text("No problems match these filters.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                        .padding(24)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func bankDetailPane(_ item: PrepItem) -> some View {
        let history = store.history(of: item.id)
        let review = store.reviewStates[item.id]
        let isRunningThis = store.state.running?.itemID == item.id

        return VStack(alignment: .leading, spacing: 16) {
            prepCardSurface(
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                prepPill(item.track.rawValue, color: item.track.color)
                                prepPill(item.difficulty.rawValue, color: item.difficulty.color)
                                prepPill(item.topic, color: .secondary)
                                prepPill("\(item.targetMinutes)m target", color: .secondary)
                                if item.frequency >= 5 { prepPill("High yield", color: Color.good) }
                            }
                            Text(item.displayTitle)
                                .font(.system(size: 20, weight: .semibold))
                            if !item.sourceLabel.isEmpty {
                                Text(item.sourceLabel)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                        Spacer()
                        if let review {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(review.mastery.rawValue)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(review.mastery == .mastered || review.mastery == .solid ? Color.good : Color.orange)
                                Text(review.isDue(at: Date()) ? "Due now" : "Next \(relativeDay(review.nextDue))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(review.isDue(at: Date()) ? Color.orange : Color.secondaryText)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        if isRunningThis {
                            Button {
                                _ = store.stopStopwatch(openDebrief: true)
                            } label: {
                                Label("Stop & debrief (\(PrepClock.format(store.state.running?.elapsed(at: store.now) ?? 0)))",
                                      systemImage: "stop.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .padding(.horizontal, 14).frame(height: 36)
                                    .foregroundStyle(.white)
                                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.red))
                            }
                            .buttonStyle(.plainHit)
                            Button {
                                store.discardStopwatch()
                            } label: {
                                Label("Cancel", systemImage: "xmark")
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 12).frame(height: 36)
                                    .foregroundStyle(Color.secondaryText)
                                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.06)))
                            }
                            .buttonStyle(.plainHit)
                            .help("Cancel this attempt. Nothing is logged.")
                        } else {
                            Button {
                                startAndOpen(item)
                            } label: {
                                Label(item.url.isEmpty ? "Start timed rep" : "Start + open", systemImage: "play.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .padding(.horizontal, 14).frame(height: 36)
                                    .foregroundStyle(.white)
                                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(item.track.color))
                            }
                            .buttonStyle(.plainHit)
                        }

                        PrepLaunchButtons(store: store, item: item, compact: false)

                        Button {
                            copyGrillPrompt(for: item)
                        } label: {
                            Label("Grill in Agent", systemImage: "sparkles")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(item.track.color)
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(item.track.color.opacity(0.10)))
                        }
                        .buttonStyle(.plainHit)
                        .help("Copy a zero-spoiler \(PrepAgentPrompt.skill(for: item)) prompt for Antigravity / Claude")

                        Button {
                            logTarget = item
                        } label: {
                            Text("Log rep…")
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plainHit)

                        Spacer()
                    }
                }
            )

            if item.hasInlinePrompt {
                prepCardSurface(inlinePromptView(item, trackRunningPeek: isRunningThis))
            }

            prepCardSurface(
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Your history",
                                 subtitle: history.isEmpty
                                    ? "No reps logged for this problem yet."
                                    : "\(history.count) rep\(history.count == 1 ? "" : "s") logged · right-click any row to delete")
                    ForEach(history) { rep in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Circle().fill(rep.unrated ? Color.secondary : rep.rating.color).frame(width: 7, height: 7)
                                Text(rep.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.system(size: 12).monospacedDigit())
                                    .foregroundStyle(Color.secondaryText)
                                Text(rep.unrated ? "Imported (unrated)" : rep.rating.rawValue)
                                    .font(.system(size: 12, weight: .semibold))
                                if rep.mode == .explore {
                                    prepPill("Deep dive", color: .indigo)
                                }
                                if let s = rep.seconds {
                                    Text(PrepClock.format(s))
                                        .font(.system(size: 12).monospacedDigit())
                                        .foregroundStyle(rep.mode == .explore ? Color.secondaryText : (rep.onPace == true ? Color.primary : Color.orange))
                                }
                                if rep.usedHelp {
                                    prepPill("help", color: .orange)
                                }
                                if let fm = rep.failureMode {
                                    prepPill(fm.rawValue, color: .secondary)
                                }
                                Spacer()
                                Button("Edit") { editingRep = rep }
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.secondaryText)
                                    .buttonStyle(.plainHit)
                            }
                            if !rep.approaches.isEmpty {
                                FlowLayout(spacing: 5) {
                                    ForEach(rep.approaches, id: \.self) { app in
                                        prepPill(app, color: item.track.color)
                                    }
                                }
                                .padding(.leading, 15)
                            }
                            if let takeaway = rep.takeaway, !takeaway.isEmpty {
                                Text(takeaway)
                                    .font(.system(size: 12, weight: .medium))
                                    .padding(.leading, 15)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !rep.notes.isEmpty {
                                Text(rep.notes)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondaryText)
                                    .lineLimit(3)
                                    .padding(.leading, 15)
                            }
                        }
                        .padding(.vertical, 3)
                        .contextMenu {
                            Menu("Do it again") { redoMenuItems(for: rep) }
                            Button("Edit rep…") { editingRep = rep }
                            Button("Delete rep", role: .destructive) { store.deleteRep(id: rep.id) }
                        }
                    }
                }
            )
        }
    }

    @ViewBuilder
    private func inlinePromptView(_ item: PrepItem, trackRunningPeek: Bool) -> some View {
        let hintsShown = revealedHints[item.id] ?? 0
        let answerShown = revealedAnswers.contains(item.id)

        VStack(alignment: .leading, spacing: 14) {
            SectionTitle("Prompt")
            PrepRichText(text: item.prompt, fontSize: 14)

            if !item.hints.isEmpty {
                Divider()
                HStack {
                    Text("Hints (\(hintsShown)/\(item.hints.count))")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if hintsShown < item.hints.count {
                        Button {
                            revealedHints[item.id] = hintsShown + 1
                            if trackRunningPeek { store.markRunningPeekedHelp(for: item.id) }
                        } label: {
                            Text(hintsShown == 0 ? "Peek hint 1" : "Next hint")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                                .foregroundStyle(.orange)
                        }
                        .buttonStyle(.plainHit)
                    } else if hintsShown > 0 {
                        Button("Hide hints") { revealedHints[item.id] = 0 }
                            .buttonStyle(.plainHit).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    }
                }
                if hintsShown > 0 {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(0..<hintsShown, id: \.self) { idx in
                            HStack(alignment: .top, spacing: 8) {
                                Text("\(idx + 1).")
                                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(.orange)
                                PrepRichText(text: item.hints[idx], fontSize: 13)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.06)))
                        }
                    }
                }
            }

            if !item.answer.isEmpty {
                Divider()
                HStack {
                    Text("Solution & verification checklist")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        if answerShown {
                            revealedAnswers.remove(item.id)
                        } else {
                            revealedAnswers.insert(item.id)
                            if trackRunningPeek { store.markRunningPeekedHelp(for: item.id) }
                        }
                    } label: {
                        Text(answerShown ? "Hide solution" : "Reveal solution")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10).frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plainHit)
                }
                if answerShown {
                    PrepRichText(text: item.answer, fontSize: 13)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
                }
            }
        }
    }

    // MARK: Readiness tab

    @ViewBuilder
    private var readinessTab: some View {
        let now = Date()
        let w = PrepAnalytics.lastSevenDays(store.reps, now: now)
        let weekTrackMins = store.weeklyTrackMinutes(now: now)
        let weekTotalMins = weekTrackMins.values.reduce(0, +)
        let priorMins = store.priorWeekPrepMinutes(now: now)
        let last7Reps = store.reps.filter { $0.date >= (Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: now)) ?? .distantPast) }
        let trackShares = PrepAnalytics.trackBalance(minutes: weekTrackMins, repsLast7: last7Reps, config: store.state.config, now: now)
        let failures = PrepAnalytics.failureModes(store.reps, days: 30, now: now)
        let redos = PrepAnalytics.redos(store.reps)

        // 0. Company Final Sprint Readiness (when active)
        if let activeList = store.activeTargetList {
            let p = store.targetProgress(for: activeList, now: now)
            let t1IDs = Set(activeList.tier1Items.filter { !$0.alreadyAsked }.map(\.itemID))
            let t1BaseReps = store.reps.filter { !$0.unrated && !$0.isFollowUp && t1IDs.contains($0.itemID) }
            let t1TimedSecs = t1BaseReps.filter { $0.mode == .timed }.compactMap(\.seconds).sorted()
            let t1MedianSec: Double? = t1TimedSecs.isEmpty ? nil : (t1TimedSecs.count % 2 == 1 ? t1TimedSecs[t1TimedSecs.count / 2] : (t1TimedSecs[t1TimedSecs.count / 2 - 1] + t1TimedSecs[t1TimedSecs.count / 2]) / 2)
            let t1ColdRate: Double? = t1BaseReps.isEmpty ? nil : Double(t1BaseReps.filter(\.isColdUnassisted).count) / Double(t1BaseReps.count)

            prepCardSurface(
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        SectionTitle("\(activeList.company) final readiness",
                                     subtitle: "\(p.paceLine) · \(p.phase.guidance)")
                        Spacer()
                        Button("Open Targets") { tab = .targets }
                            .buttonStyle(.plainHit)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(activeList.track.color)
                    }
                    HStack(alignment: .top, spacing: 16) {
                        readinessMetric(
                            "\(p.tier1BasesCold)/\(p.tier1Total)",
                            label: "Tier-1 bases cold",
                            delta: "\(p.remainingBases) left",
                            better: p.remainingBases == 0
                        )
                        readinessMetric(
                            "\(p.tier1SecondDayVerified)/\(p.tier1Total)",
                            label: "2nd-day verified",
                            delta: nil,
                            better: true
                        )
                        readinessMetric(
                            "\(p.tier1FollowUpsCoded)/\(p.tier1FollowUpsTotal)",
                            label: "Tier-1 follow-ups coded",
                            delta: "\(p.remainingTier1FollowUps) left",
                            better: p.remainingTier1FollowUps == 0
                        )
                        readinessMetric(
                            t1MedianSec.map(PrepClock.format) ?? "—",
                            label: "median Tier-1 base (goal ≤20m)",
                            delta: t1ColdRate.map { "\(Int(($0 * 100).rounded()))% cold" },
                            better: (t1MedianSec ?? 0) <= 1200
                        )
                    }
                }
            )
        }

        // 1. 7-day summary
        prepCardSurface(
            VStack(alignment: .leading, spacing: 14) {
                SectionTitle("Last 7 days",
                             subtitle: "Compared to the 7 days before. Interview-ready = Got it, no help, within target time. Unrated imports excluded.")
                HStack(alignment: .top, spacing: 16) {
                    readinessMetric(
                        PrepClock.minutesLabel(weekTotalMins),
                        label: "prep time (goal \(formatWeeklyHours(store.state.config.dailyMinMinutes * 7))–\(formatWeeklyHours(store.state.config.dailyTargetMinutes * 7)))",
                        delta: priorMins > 0 ? minutesDelta(weekTotalMins, priorMins) : nil,
                        better: weekTotalMins >= priorMins
                    )
                    readinessMetric(
                        "\(w.now.ratedReps)",
                        label: "rated reps",
                        delta: w.before.ratedReps > 0 ? intDelta(w.now.ratedReps, w.before.ratedReps) : nil,
                        better: w.now.ratedReps >= w.before.ratedReps
                    )
                    readinessMetric(
                        pct(w.now.readyShare),
                        label: "interview-ready",
                        delta: pctDelta(w.now.readyShare, w.before.readyShare),
                        better: (w.now.readyShare ?? 0) >= (w.before.readyShare ?? 0)
                    )
                    readinessMetric(
                        w.now.medianSWEMediumSeconds.map(PrepClock.format) ?? "—",
                        label: "typical SWE Medium",
                        delta: secondsDelta(w.now.medianSWEMediumSeconds, w.before.medianSWEMediumSeconds),
                        better: (w.now.medianSWEMediumSeconds ?? 0) <= (w.before.medianSWEMediumSeconds ?? .infinity)
                    )
                }
            }
        )

        // 2. Track balance + Failure modes side by side
        let activeFinalTrack = store.activeTargetList?.track
        HStack(alignment: .top, spacing: 16) {
            prepCardSurface(
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        SectionTitle(
                            "Track balance (7 days)",
                            subtitle: activeFinalTrack.map { "\(store.activeTargetList?.company ?? "Company") \($0.rawValue) Final active — other tracks paused." }
                                ?? "Actual time share vs your target split."
                        )
                        Spacer()
                        Button("Edit split") { showPlanSettings = true }
                            .buttonStyle(.plainHit).font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                    }
                    ForEach(trackShares) { s in
                        let paused = activeFinalTrack != nil && activeFinalTrack != s.track
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Circle().fill(s.track.color.opacity(paused ? 0.45 : 1)).frame(width: 8, height: 8)
                                Text(s.track.rawValue).font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(paused ? Color.secondaryText : Color.primary)
                                Text("\(PrepClock.minutesLabel(s.minutes)) · \(s.ratedReps) rep\(s.ratedReps == 1 ? "" : "s")")
                                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Color.secondaryText)
                                Spacer()
                                Text(paused ? "paused" : "\(Int((s.actualShare * 100).rounded()))% / \(Int((s.targetShare * 100).rounded()))%")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(!paused && s.actualShare + 0.08 < s.targetShare ? Color.orange : Color.secondaryText)
                            }
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.07))
                                    Capsule().fill(s.track.color)
                                        .frame(width: max(s.minutes > 0 ? 6 : 0, g.size.width * CGFloat(min(1, s.actualShare))))
                                    Rectangle().fill(Color.primary.opacity(0.45))
                                        .frame(width: 1.5, height: 10)
                                        .offset(x: g.size.width * CGFloat(min(1, s.targetShare)))
                                }
                            }
                            .frame(height: 8)
                        }
                    }
                }
            )

            prepCardSurface(
                VStack(alignment: .leading, spacing: 12) {
                    SectionTitle("Why reps missed (30 days)",
                                 subtitle: "Tagging failure modes during debrief reveals your biggest bottleneck.")
                    if failures.isEmpty {
                        Text("Tag a failure mode when a rep feels shaky or runs over time to see patterns here.")
                            .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
                    } else {
                        let maxCount = Double(failures.map(\.count).max() ?? 1)
                        ForEach(failures) { f in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(f.mode.rawValue).font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Text("\(f.count)").font(.system(size: 12, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(Color.secondaryText)
                                }
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.07))
                                        Capsule().fill(Color.orange.opacity(0.8))
                                            .frame(width: max(6, g.size.width * CGFloat(Double(f.count) / maxCount)))
                                    }
                                }
                                .frame(height: 6)
                            }
                        }
                    }
                }
            )
        }

        // 3. Redo progression
        if !redos.isEmpty {
            prepCardSurface(
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        SectionTitle("Cold redo progression",
                                     subtitle: "Repeated problems side by side — \(redos.filter(\.improved).count) of \(redos.count) got better.")
                        Spacer()
                    }
                    ForEach(redos.prefix(10)) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Circle().fill(row.track.color).frame(width: 7, height: 7)
                                Text(row.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(row.difficulty.rawValue).font(.system(size: 11)).foregroundStyle(row.difficulty.color)
                                Spacer()
                                if row.improved {
                                    Label("better", systemImage: "arrow.up.right")
                                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.good)
                                } else if row.worse {
                                    Label("worse", systemImage: "arrow.down.right")
                                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                                }
                            }
                            HStack(spacing: 5) {
                                ForEach(Array(row.reps.suffix(5).enumerated()), id: \.element.id) { idx, rep in
                                    if idx > 0 { Image(systemName: "arrow.right").font(.system(size: 9)).foregroundStyle(Color.secondaryText) }
                                    repBadge(rep)
                                }
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedItemID = row.itemID
                            tab = .bank
                        }
                    }
                }
            )
        }

        // 3b. Interview process habits (asserts first, hint level, self-caught bugs, complexity)
        PrepHabitsCard(summary: store.habitsSummary)

        // 4. Topic readiness per track
        let topics = PrepAnalytics.topics(store.reps, track: readinessTrack)
        let untouched = readinessTrack.categories.filter { c in !topics.contains { $0.topic == c } }
        prepCardSurface(
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionTitle("Topic readiness", subtitle: "Weakest first — click any topic to practice it in Bank.")
                    Spacer()
                    Picker("", selection: $readinessTrack) {
                        ForEach(ProblemDomain.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 210)
                }
                if topics.isEmpty {
                    Text("No rated \(readinessTrack.rawValue) reps yet. Start a rep from Today to populate this table.")
                        .font(.system(size: 13)).foregroundStyle(Color.secondaryText)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 7) {
                        GridRow {
                            ForEach(["Topic", "Problems", "Interview-ready", "Typical time", "Last"], id: \.self) {
                                Text($0).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.secondaryText)
                            }
                        }
                        Divider().gridCellUnsizedAxes(.horizontal)
                        ForEach(topics) { row in
                            GridRow {
                                Button(row.topic) {
                                    bankTrack = readinessTrack
                                    bankTopic = row.topic
                                    bankStatus = .todo
                                    tab = .bank
                                }
                                .buttonStyle(.plainHit)
                                .font(.system(size: 13, weight: .medium))
                                Text("\(row.uniqueItems)").monospacedDigit()
                                Text("\(row.readyReps) of \(row.ratedReps)").monospacedDigit()
                                    .foregroundStyle(row.readyShare >= 0.7 ? Color.good : Color.orange)
                                Text(row.medianSeconds.map(PrepClock.format) ?? "—").monospacedDigit()
                                Text(relativeDay(row.lastDate)).foregroundStyle(Color.secondaryText)
                            }
                            .font(.system(size: 12))
                        }
                    }
                }
                if !untouched.isEmpty {
                    Text("Not started: \(untouched.joined(separator: ", "))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        )

        // 5. Daily log
        let days = PrepAnalytics.byDay(store.reps)
        if !days.isEmpty {
            prepCardSurface(
                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Recent log", subtitle: "Every logged rep across SWE, Quant, and ML · right-click to delete.")
                    ForEach(days.prefix(showAllDays ? days.count : 7), id: \.day) { d in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(d.day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.secondaryText)
                            ForEach(d.reps) { rep in
                                HStack(spacing: 8) {
                                    Circle().fill(rep.track.color).frame(width: 7, height: 7)
                                    Text(rep.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                    repBadge(rep)
                                    if !rep.approaches.isEmpty {
                                        Text(rep.approaches.prefix(2).joined(separator: " · "))
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(rep.track.color)
                                            .lineLimit(1)
                                    }
                                    let blurb = (rep.takeaway?.isEmpty == false) ? rep.takeaway! : rep.notes
                                    if !blurb.isEmpty {
                                        Text(blurb).font(.system(size: 12)).foregroundStyle(Color.secondaryText).lineLimit(1)
                                    }
                                    Spacer()
                                    Button("Edit") { editingRep = rep }
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Color.secondaryText)
                                        .buttonStyle(.plainHit)
                                }
                                .contextMenu {
                                    Menu("Do it again") { redoMenuItems(for: rep) }
                                    Button("Edit rep…") { editingRep = rep }
                                    Button("Delete", role: .destructive) { store.deleteRep(id: rep.id) }
                                }
                            }
                        }
                    }
                    if days.count > 7 {
                        Button(showAllDays ? "Show fewer" : "Show all \(days.count) days") { showAllDays.toggle() }
                            .buttonStyle(.plainHit).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.secondaryText)
                    }
                }
            )
        }

        // 6. Catalog & sync footer
        HStack(spacing: 10) {
            Text("\(store.catalog.count) total items · \(store.lcCatalog.problems.count) LeetCode + \(PrepCatalog.builtInNonLC.count) curated Quant/ML/Systems")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
            Spacer()
            if !settings.leetCodeUsername.trimmingCharacters(in: .whitespaces).isEmpty {
                Button(store.syncing ? "Syncing…" : "Sync LeetCode") { Task { await store.syncNow() } }
                    .disabled(store.syncing)
                    .controlSize(.small)
            }
            Button(store.lcCatalog.isRefreshing ? "Updating…" : "Refresh catalog") {
                Task { await store.lcCatalog.refreshFromLeetCode() }
            }
            .disabled(store.lcCatalog.isRefreshing)
            .controlSize(.small)
        }
    }

    // MARK: Small helpers

    private func formatWeeklyHours(_ minutes: Int) -> String {
        if minutes % 60 == 0 { return "\(minutes / 60)h" }
        return String(format: "%.1fh", Double(minutes) / 60.0)
    }

    private func startAndOpen(_ item: PrepItem) {
        store.start(item: item)
        if !item.url.isEmpty {
            openExternal(item.url)
        } else {
            selectedItemID = item.id
            showInlinePrompt = true
            tab = .today
        }
    }

    private func copyGrillPrompt(for item: PrepItem) {
        let nextFU = store.nextFollowUp(for: item.id)
        let built = PrepAgentPrompt.build(
            item: item,
            reps: store.history(of: item.id),
            targetNote: nextFU?.item.notes,
            followUp: nextFU?.followUp.prompt
        )
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(built.prompt, forType: .string)
        AutopilotToast.shared.showNotice(
            title: "Copied \(built.skill) grill",
            detail: "Paste into Antigravity or Claude · auto-logs back to Focus",
            accent: item.track.color
        )
    }

    private func trackChip(_ label: String, selected: Bool, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 11).frame(height: 28)
                .foregroundStyle(selected ? color : Color.secondaryText)
                .background(Capsule().fill(selected ? color.opacity(0.16) : Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plainHit)
    }

    private func readinessMetric(_ value: String, label: String, delta: String?, better: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value).font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
            Text(label).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            if let delta {
                Text(delta).font(.system(size: 11, weight: .medium))
                    .foregroundStyle(delta == "same" ? Color.secondaryText : (better ? Color.good : Color.orange))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func repBadge(_ r: PrepRep) -> some View {
        HStack(spacing: 4) {
            Circle().fill(r.unrated ? Color.secondary : r.rating.color).frame(width: 6, height: 6)
            Text(r.unrated ? "unrated" : r.rating.rawValue).font(.system(size: 11, weight: .medium))
            if r.mode == .explore {
                Text("deep dive").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.indigo)
            }
            if let s = r.seconds {
                Text(PrepClock.format(s)).font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(r.mode == .explore ? Color.secondaryText : (r.onPace == true ? Color.primary : Color.orange))
            }
            if r.usedHelp { Text("help").font(.system(size: 11)).foregroundStyle(.orange) }
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
    }

    private func pct(_ x: Double?) -> String { x.map { "\(Int(($0 * 100).rounded()))%" } ?? "—" }
    private func intDelta(_ a: Int, _ b: Int) -> String { a == b ? "same" : "\(a > b ? "+" : "")\(a - b)" }
    private func pctDelta(_ a: Double?, _ b: Double?) -> String? {
        guard let a, let b else { return nil }
        let d = Int(((a - b) * 100).rounded())
        return d == 0 ? "same" : "\(d > 0 ? "+" : "")\(d) pts"
    }
    private func secondsDelta(_ a: Double?, _ b: Double?) -> String? {
        guard let a, let b else { return nil }
        let d = a - b
        return abs(d) < 30 ? "same" : "\(PrepClock.format(abs(d))) \(d < 0 ? "faster" : "slower")"
    }
    private func minutesDelta(_ a: Double, _ b: Double) -> String {
        let d = Int((a - b).rounded())
        return abs(d) < 5 ? "same" : "\(d > 0 ? "+" : "-")\(PrepClock.minutesLabel(Double(abs(d))))"
    }
}

// MARK: - Bank Row

private struct BankItemRow: View {
    let item: PrepItem
    let state: PrepScheduler.ReviewState?
    let solved: Bool
    let running: Bool

    var body: some View {
        HStack(spacing: 8) {
            statusGlyph.frame(width: 14)
            Circle().fill(item.track.color).frame(width: 6, height: 6)
            Text(item.displayTitle).font(.system(size: 13)).lineLimit(1)
            if item.lcPaidOnly {
                Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(Color.secondaryText)
            }
            if running {
                Image(systemName: "stopwatch.fill").font(.system(size: 11)).foregroundStyle(item.track.color)
            }
            Spacer(minLength: 4)
            if item.frequency >= 5 {
                Image(systemName: "star.fill").font(.system(size: 9)).foregroundStyle(.yellow)
            }
            Text("\(item.targetMinutes)m")
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.secondaryText)
            Text(item.difficulty == .medium ? "Med" : item.difficulty.rawValue)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(item.difficulty.color)
                .frame(width: 34, alignment: .trailing)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private var statusGlyph: some View {
        if let state {
            if state.isDue(at: Date()) {
                Image(systemName: "arrow.clockwise.circle.fill").font(.system(size: 12)).foregroundStyle(.orange)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(state.lastRating.color)
            }
        } else if solved {
            Image(systemName: "checkmark.circle").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
        } else {
            Image(systemName: "circle").font(.system(size: 11)).foregroundStyle(Color.primary.opacity(0.2))
        }
    }
}

// MARK: - Debrief Sheet (Journal-first + Easy Buttons + AI Auto-Fill)

struct PrepDebriefSheet: View {
    @ObservedObject var store: PrepStore
    let initialItem: PrepItem?
    let stopwatch: CompletedStopwatch?
    let pendingSync: PendingSyncRep?
    let editingRep: PrepRep?
    let openAsk: (String, String?) -> Void

    private enum ManualField: Hashable {
        case rating, mode, time, hint, ai, failureMode, redo
    }

    private struct Snapshot {
        let mode: PrepRepMode
        let rating: Confidence?
        let minutes: Int
        let timed: Bool
        let hintLevel: Int
        let aiAssisted: Bool
        let failureMode: PrepFailureMode?
        let assertsFirst: Bool?
        let statedComplexity: Bool?
        let selfCaughtBugs: Int?
        let externalBugs: Int?
        let approaches: [String]
        let takeaway: String
        let redoChoice: PrepRedoSoon?
    }

    @Environment(\.dismiss) private var dismiss
    @State private var chosenItem: PrepItem?
    @State private var search = ""
    @State private var rating: Confidence? = nil
    @State private var mode: PrepRepMode
    @State private var minutes: Int
    @State private var timed: Bool
    @State private var hintLevel: Int
    @State private var aiAssisted: Bool
    @State private var failureMode: PrepFailureMode? = nil
    @State private var assertsFirst: Bool? = nil
    @State private var statedComplexity: Bool? = nil
    @State private var selfCaughtBugs: Int? = nil
    @State private var externalBugs: Int? = nil
    @State private var approaches: [String] = []
    @State private var takeaway: String = ""
    @State private var notes = ""
    @State private var redoChoice: PrepRedoSoon? = nil
    @State private var keptRedoAt: Date? = nil
    @State private var noRedo = false
    @State private var redoFocus = ""

    @State private var touched: Set<ManualField> = []
    @State private var isParsing = false
    @State private var parseStatus: String? = nil
    @State private var preParseSnapshot: Snapshot? = nil
    @State private var showDetails = false
    @State private var showTimeEditor = false
    @State private var newApproach = ""
    @State private var followUpCompletion: PrepFollowUp.Status = .coded
    @State private var followUpStatusTouched = false
    @State private var error: String? = nil

    init(store: PrepStore, item: PrepItem?, stopwatch: CompletedStopwatch?, previewRating: Confidence? = nil,
         pendingSync: PendingSyncRep? = nil,
         editingRep: PrepRep? = nil,
         suggestedMinutes: Int? = nil,
         openAsk: @escaping (String, String?) -> Void = { _, _ in }) {
        self.store = store
        self.initialItem = item
        self.stopwatch = stopwatch
        self.pendingSync = pendingSync
        self.editingRep = editingRep
        self.openAsk = openAsk
        _chosenItem = State(initialValue: item)
        if let rep = editingRep {
            _rating = State(initialValue: rep.rating)
            _mode = State(initialValue: rep.mode)
            let repMin = rep.seconds.map { max(1, Int(($0 / 60).rounded())) }
            _minutes = State(initialValue: repMin ?? item?.targetMinutes ?? 25)
            _timed = State(initialValue: rep.seconds != nil)
            _hintLevel = State(initialValue: rep.hintLevel ?? (rep.usedHelp ? 1 : 0))
            _aiAssisted = State(initialValue: rep.aiAssisted ?? false)
            _failureMode = State(initialValue: rep.failureMode)
            _assertsFirst = State(initialValue: rep.assertsFirst)
            _statedComplexity = State(initialValue: rep.statedComplexity)
            _selfCaughtBugs = State(initialValue: rep.selfCaughtBugs)
            _externalBugs = State(initialValue: rep.externalBugs)
            _approaches = State(initialValue: rep.approaches)
            _takeaway = State(initialValue: rep.takeaway ?? "")
            _notes = State(initialValue: rep.notes)
            _keptRedoAt = State(initialValue: rep.redoAt)
            _noRedo = State(initialValue: rep.noRedo && rep.redoAt == nil)
            _redoFocus = State(initialValue: rep.redoFocus ?? "")
        } else {
            _rating = State(initialValue: previewRating)
            let peeked = stopwatch?.peekedHelp ?? false
            let detectedAI = stopwatch?.detectedAIAssist ?? false
            _hintLevel = State(initialValue: peeked ? 1 : 0)
            _aiAssisted = State(initialValue: detectedAI)
            let exactMin = stopwatch.map { max(1, Int(($0.seconds / 60).rounded())) } ?? suggestedMinutes.map { max(1, $0) }
            let target = item?.targetMinutes ?? 25
            _minutes = State(initialValue: exactMin ?? target)
            _timed = State(initialValue: stopwatch != nil || suggestedMinutes != nil)
            // If a single stopwatch or detected session ran well past 2× target, default to Deep dive (user can flip back in 1 tap).
            let longExplore = (exactMin ?? 0) >= max(60, target * 2)
            _mode = State(initialValue: longExplore ? .explore : .timed)
        }
    }

    private var activeItem: PrepItem? { chosenItem ?? initialItem }
    private var effectiveSeconds: Double? {
        guard timed else { return nil }
        if let sw = stopwatch, max(1, Int((sw.seconds / 60).rounded())) == minutes { return sw.seconds }
        return Double(minutes * 60)
    }

    private var hasStructuredChips: Bool {
        !approaches.isEmpty || failureMode != nil || assertsFirst != nil
            || statedComplexity != nil || (selfCaughtBugs ?? 0) > 0 || (externalBugs ?? 0) > 0
    }

    private static let ratings: [(Confidence, String, String)] = [
        (.solid, "Got it", "Solid / figured it out"),
        (.shaky, "Shaky", "Got there, still rough"),
        (.struggled, "Struggled", "Stuck or needed sol"),
    ]

    private static let hintChoices: [(Int, String)] = [
        (0, "Cold"),
        (1, "Nudge"),
        (2, "Approach"),
        (3, "Solution"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            problemHeader

            // 1. Easy structured buttons (1 tap, never overwritten by AI once tapped)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ForEach(Array(Self.ratings.enumerated()), id: \.offset) { idx, r in
                        Button {
                            rating = r.0
                            touched.insert(.rating)
                        } label: {
                            VStack(spacing: 2) {
                                Text(r.1).font(.system(size: 13.5, weight: .semibold))
                                Text(r.2).font(.system(size: 10.5)).foregroundStyle(Color.secondaryText)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 50)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(rating == r.0 ? r.0.color.opacity(0.20) : Color.primary.opacity(0.05)))
                            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(rating == r.0 ? r.0.color : .clear, lineWidth: 1.5))
                        }
                        .buttonStyle(.plainHit)
                        .keyboardShortcut(KeyEquivalent(Character("\(idx + 1)")), modifiers: .command)
                    }
                }

                // Single compact control bar: Mode · Time · Hint · AI
                HStack(spacing: 6) {
                    Button {
                        mode = mode == .timed ? .explore : .timed
                        touched.insert(.mode)
                        if mode == .explore && failureMode == .speed { failureMode = nil }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: mode == .explore ? "lightbulb.fill" : "stopwatch")
                                .font(.system(size: 11))
                            Text(mode.rawValue)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(mode == .explore ? Color.indigo : Color.primary)
                        .background(Capsule().fill(mode == .explore ? Color.indigo.opacity(0.15) : Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Timed = interview pace · Deep dive = exploring approaches without pace penalty")

                    Button { showTimeEditor.toggle() } label: {
                        HStack(spacing: 4) {
                            if let sw = stopwatch, timed, max(1, Int((sw.seconds / 60).rounded())) == minutes {
                                Text(PrepClock.format(sw.seconds))
                            } else {
                                Text(timed ? PrepClock.minutesLabel(Double(minutes)) : "Untimed")
                            }
                        }
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(timed ? Color.primary : Color.secondaryText)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plainHit)
                    .popover(isPresented: $showTimeEditor, arrowEdge: .bottom) { timePopover }

                    Menu {
                        ForEach(Self.hintChoices, id: \.0) { lvl, label in
                            Button(lvl == hintLevel ? "✓ \(label)" : label) {
                                hintLevel = lvl
                                touched.insert(.hint)
                            }
                        }
                    } label: {
                        let lbl = Self.hintChoices.first { $0.0 == hintLevel }?.1 ?? "Cold"
                        HStack(spacing: 4) {
                            Text(lbl).font(.system(size: 11.5, weight: .medium))
                            Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold))
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(hintLevel > 0 ? Color.orange : Color.secondaryText)
                        .background(Capsule().fill(hintLevel > 0 ? Color.orange.opacity(0.15) : Color.primary.opacity(0.05)))
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plainHit)
                    .menuIndicator(.hidden)
                    .help("Hint level: Cold (0), Nudge (1), Approach (2), Solution (3)")

                    Button {
                        aiAssisted.toggle()
                        touched.insert(.ai)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: aiAssisted ? "sparkles" : "checkmark.shield")
                                .font(.system(size: 10.5))
                            if let sw = stopwatch, sw.aiWindowSeconds >= 5, aiAssisted {
                                Text("AI (\(PrepClock.format(sw.aiWindowSeconds)))")
                            } else {
                                Text(aiAssisted ? "AI used" : "No AI")
                            }
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .foregroundStyle(aiAssisted ? Color.orange : Color.secondaryText)
                        .background(Capsule().fill(aiAssisted ? Color.orange.opacity(0.16) : Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Toggle whether an AI chat helped during this attempt")

                    Spacer(minLength: 4)

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { showDetails.toggle() }
                    } label: {
                        HStack(spacing: 3) {
                            Text("Details").font(.system(size: 11.5, weight: .medium))
                            Image(systemName: showDetails ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                    }
                    .buttonStyle(.plainHit)
                    .help("Manually edit approaches, slowdown, or bug counts")
                }

                // Always-visible 1-tap process habits strip (core interview habits)
                HStack(spacing: 6) {
                    triHabitPill("Asserts first", value: $assertsFirst)
                    triHabitPill("Complexity O(__)", value: $statedComplexity)
                    Spacer(minLength: 4)
                    Text("1-tap habits")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondaryText.opacity(0.75))
                }
            }

            // 2. Centerpiece freeform reflection box + AI parser trigger
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $notes)
                        .onChange(of: notes) { _, text in
                            guard !touched.contains(.redo) else { return }
                            redoChoice = PrepNoteParser.detectRedoRequest(in: text)
                        }
                        .font(.system(size: 13.5))
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110, maxHeight: 175)
                        .padding(10)
                    if notes.isEmpty {
                        Text("How did it go? Type freely — approaches you tried, visual thoughts, what clicked, bugs you caught… AI auto-fills the structured tracking fields.")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondaryText.opacity(0.65))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 1))

                HStack(spacing: 8) {
                    if let parseStatus {
                        Text(parseStatus)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                        if preParseSnapshot != nil {
                            Button("Undo") { undoParse() }
                                .buttonStyle(.plainHit)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    } else {
                        Text("⌘⇧P to parse reflection into structured fields")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    Button {
                        parseWithAI()
                    } label: {
                        HStack(spacing: 5) {
                            if isParsing {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "sparkles").font(.system(size: 11, weight: .semibold))
                            }
                            Text(isParsing ? "Parsing…" : "Parse with AI")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 27)
                        .foregroundStyle(notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Color.secondaryText : Color.accentColor)
                        .background(Capsule().fill(Color.accentColor.opacity(notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.05 : 0.14)))
                    }
                    .buttonStyle(.plainHit)
                    .disabled(isParsing || notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                }
            }

            // 3. Extracted structured summary chips (only populated fields appear)
            if hasStructuredChips || !takeaway.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if hasStructuredChips {
                        FlowLayout(spacing: 6) {
                            ForEach(approaches, id: \.self) { app in
                                removablePill(app, color: activeItem?.track.color ?? ProblemDomain.swe.color) {
                                    approaches.removeAll { $0 == app }
                                }
                            }
                            if let fm = failureMode {
                                removablePill("Slowdown: \(fm.rawValue)", color: .orange) {
                                    failureMode = nil
                                    touched.insert(.failureMode)
                                }
                            }
                            if let a = assertsFirst {
                                removablePill(a ? "Asserts first ✓" : "Skipped asserts", color: a ? Color.good : .orange) {
                                    assertsFirst = nil
                                }
                            }
                            if let c = statedComplexity {
                                removablePill(c ? "Complexity O(__) ✓" : "Complexity rough", color: c ? Color.good : .orange) {
                                    statedComplexity = nil
                                }
                            }
                            if let b = selfCaughtBugs, b > 0 {
                                removablePill("\(b) self-caught bug\(b == 1 ? "" : "s")", color: Color.good) {
                                    selfCaughtBugs = nil
                                }
                            }
                            if let b = externalBugs, b > 0 {
                                removablePill("\(b) external bug\(b == 1 ? "" : "s")", color: .orange) {
                                    externalBugs = nil
                                }
                            }
                        }
                    }
                    if !takeaway.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "lightbulb.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.accentColor)
                            TextField("Takeaway", text: $takeaway)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12, weight: .medium))
                            Button { takeaway = "" } label: {
                                Image(systemName: "xmark").font(.system(size: 9)).foregroundStyle(Color.secondaryText)
                            }
                            .buttonStyle(.plainHit)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
                    }
                }
            }

            // 4. Optional manual details drawer (collapsed by default)
            if showDetails {
                manualDetailsDrawer
            }

            // 5. Active company target follow-up (either debriefing a follow-up round, or queueing Round 2)
            if let sw = stopwatch, sw.isFollowUp, let fuPrompt = sw.followUpPrompt {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text("Follow-up round · update target status on save")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        ForEach(PrepFollowUp.Status.allCases, id: \.self) { st in
                            let selected = followUpCompletion == st
                            Button(st == .coded ? "Coded ✓" : st.rawValue) {
                                followUpCompletion = st
                                followUpStatusTouched = true
                            }
                            .font(.system(size: 11, weight: selected ? .semibold : .medium))
                            .padding(.horizontal, 7).frame(height: 22)
                            .background(Capsule().fill(selected ? (st == .coded ? Color.good : Color.accentColor) : Color.primary.opacity(0.06)))
                            .foregroundStyle(selected ? .white : Color.secondaryText)
                            .buttonStyle(.plainHit)
                        }
                    }
                    Text(fuPrompt)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.09)))
                .onChange(of: rating) { _, newVal in
                    guard !followUpStatusTouched, let newVal else { return }
                    followUpCompletion = newVal == .solid ? .coded : (newVal == .shaky ? .canExplain : .unreviewed)
                }
            } else if let item = activeItem, let next = store.nextFollowUp(for: item.id) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text("Next \(next.list.company) follow-up")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Spacer()
                        Button("Can explain") {
                            store.setFollowUpStatus(listID: next.list.id, itemID: next.item.itemID,
                                                    followUpID: next.followUp.id, status: .canExplain)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .buttonStyle(.plainHit)
                        .foregroundStyle(Color.accentColor)
                        Button("Coded ✓") {
                            store.setFollowUpStatus(listID: next.list.id, itemID: next.item.itemID,
                                                    followUpID: next.followUp.id, status: .coded)
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .buttonStyle(.plainHit)
                        .foregroundStyle(Color.good)
                    }
                    Text(next.followUp.prompt)
                        .font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.08)))
            }

            // 6. Schedule preview + "do it again soon"
            if let item = activeItem {
                VStack(alignment: .leading, spacing: 7) {
                    if let rating {
                        let nextDays = PrepScheduler.previewNextDays(
                            existingReps: store.history(of: item.id),
                            rating: rating,
                            usedHelp: hintLevel > 0 || aiAssisted,
                            seconds: effectiveSeconds,
                            targetMinutes: item.targetMinutes,
                            mode: mode
                        )
                        HStack(spacing: 6) {
                            Image(systemName: mode == .explore ? "lightbulb" : "calendar.badge.clock")
                                .foregroundStyle(mode == .explore ? Color.indigo : Color.secondaryText)
                            Text(schedulePreviewText(nextDays: nextDays))
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    redoSoonRow
                }
            }

            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.orange)
            }

            // 7. Action footer
            HStack {
                Button(stopwatch != nil ? "Later" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if let sw = stopwatch {
                    Button("Discard") {
                        store.dismissUnlogged(sw.id)
                        dismiss()
                    }
                    .help("Throw this attempt away. Nothing is logged and it won't ask again.")
                }
                if let item = activeItem {
                    Button {
                        let fm = failureMode?.rawValue ?? "complexity & edge cases"
                        let title = item.displayTitle
                        let track = item.track.rawValue
                        let prompt = item.prompt
                        if rating != nil { save() } else { dismiss() }
                        openAsk("Act as a sharp technical interviewer. I just completed \"\(title)\" (\(track), slowdown: \(fm)). Ask me 3 targeted follow-up questions one at a time on edge cases, scaling, complexity, or variations.",
                                prompt.isEmpty ? nil : prompt)
                    } label: {
                        Label("AI follow-ups", systemImage: "sparkles")
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                if rating == nil && !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button(isParsing ? "Parsing…" : "Parse with AI") { parseWithAI() }
                        .disabled(isParsing)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                } else {
                    if editingRep == nil, !(stopwatch?.isFollowUp ?? false),
                       let item = activeItem, let next = store.nextFollowUp(for: item.id) {
                        Button("Save & 20m follow-up") {
                            if save() {
                                store.startFollowUp(item: item, followUp: next.followUp, targetMinutes: 20)
                                if item.supportsVSCode { store.openInVSCode(for: item, fresh: false, followUp: next.followUp) }
                            }
                        }
                        .disabled(rating == nil || isParsing)
                        .buttonStyle(.borderedProminent)
                        .tint(.accentColor)
                        .help("Save this base rep and immediately start a 20m timer for: \(next.followUp.prompt)")
                    }
                    Button(editingRep != nil ? "Save changes" : "Save rep") { _ = save() }
                        .disabled(activeItem == nil || rating == nil || isParsing)
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(.borderedProminent)
                        .tint(activeItem?.track.color ?? ProblemDomain.swe.color)
                }
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 530)
    }

    // MARK: Do it again soon

    private var redoTarget: Date? {
        redoChoice.map { $0.date(after: Date()) } ?? keptRedoAt
    }

    private func schedulePreviewText(nextDays: Int) -> String {
        if noRedo && redoTarget == nil {
            return "No redo scheduled · it stays out of your queue unless you log it again"
        }
        let spaced = nextDays == 1 ? "tomorrow" : "in \(nextDays) days"
        if let at = redoTarget {
            let when = Calendar.current.isDateInToday(at)
                ? "at \(at.formatted(date: .omitted, time: .shortened))"
                : (Calendar.current.isDateInTomorrow(at) ? "tomorrow" : at.formatted(.dateTime.weekday(.wide)))
            return "Back in your queue \(when), blank file · spaced cold check after that"
        }
        if mode == .explore {
            return nextDays == 1 ? "Deep dive · cold timed check-in tomorrow" : "Deep dive · cold timed check-in \(spaced) (no pace penalty)"
        }
        return "Next cold redo: \(spaced)"
    }

    private var redoSoonRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(redoTarget != nil ? Color.accentColor : Color.secondaryText)
                Text("Do it again")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
                if redoChoice == nil, let kept = keptRedoAt {
                    redoChip(kept.formatted(date: .abbreviated, time: .shortened), selected: true) {
                        keptRedoAt = nil
                        touched.insert(.redo)
                    }
                }
                ForEach(PrepRedoSoon.allCases) { choice in
                    redoChip(choice.rawValue, selected: redoChoice == choice) {
                        redoChoice = redoChoice == choice ? nil : choice
                        if redoChoice != nil { keptRedoAt = nil; noRedo = false }
                        touched.insert(.redo)
                    }
                }
                redoChip("No redo", selected: noRedo) {
                    noRedo.toggle()
                    if noRedo { redoChoice = nil; keptRedoAt = nil }
                    touched.insert(.redo)
                }
                Spacer(minLength: 0)
            }
            .help("Bring this problem back from a blank file soon — e.g. after spending the session on one approach. A same-day redo doesn't count as the 2nd-day cold check.")
            if redoTarget != nil {
                TextField(approaches.first.map { "Focus for the redo (default: from blank: \($0))" } ?? "Focus for the redo (optional, e.g. try Kahn's BFS instead)",
                          text: $redoFocus)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
            }
        }
    }

    private func redoChip(_ label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                .padding(.horizontal, 8).frame(height: 24)
                .foregroundStyle(selected ? Color.accentColor : Color.secondaryText)
                .background(Capsule().fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plainHit)
    }

    // MARK: Subviews

    @ViewBuilder
    private var problemHeader: some View {
        if let item = activeItem {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    prepPill(item.track.rawValue, color: item.track.color)
                    prepPill(item.difficulty.rawValue, color: item.difficulty.color)
                    Text(item.topic).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    Spacer()
                    if initialItem == nil {
                        Button("Change") { chosenItem = nil }
                            .buttonStyle(.plainHit).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    }
                }
                Text(item.displayTitle).font(.system(size: 18, weight: .semibold)).lineLimit(2)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Which problem was this \(stopwatch.map { PrepClock.format($0.seconds) } ?? "") attempt?")
                    .font(.system(size: 16, weight: .semibold))
                TextField("Search catalog by title or #", text: $search)
                    .textFieldStyle(.roundedBorder)
                let hits = matchingItems
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(hits) { candidate in
                            Button {
                                chosenItem = candidate
                            } label: {
                                HStack {
                                    Circle().fill(candidate.track.color).frame(width: 7, height: 7)
                                    Text(candidate.displayTitle).font(.system(size: 13)).lineLimit(1)
                                    Spacer()
                                    Text(candidate.topic).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                                }
                                .padding(.horizontal, 8).padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                            }
                            .buttonStyle(.plainHit)
                        }
                    }
                }
                .frame(height: 110)
            }
        }
    }

    private func removablePill(_ text: String, color: Color, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 11.5, weight: .medium))
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
            }
            .buttonStyle(.plainHit)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .foregroundStyle(color)
        .background(Capsule().fill(color.opacity(0.14)))
    }

    private var timePopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Stepper("\(minutes) min", value: $minutes, in: 1...480, step: 5)
                    .fixedSize()
                    .onChange(of: minutes) { _, _ in
                        timed = true
                        touched.insert(.time)
                    }
                Spacer()
                Button(timed ? "Untimed" : "Add time") {
                    timed.toggle()
                    touched.insert(.time)
                }
                .controlSize(.small)
            }
            HStack(spacing: 5) {
                ForEach([15, 25, 45, 60, 90, 120], id: \.self) { preset in
                    Button(PrepClock.minutesLabel(Double(preset))) {
                        minutes = preset
                        timed = true
                        touched.insert(.time)
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(width: 300)
    }

    private var manualDetailsDrawer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                TextField("Add approach (e.g. 3-state DFS, iPad graph sketch)", text: $newApproach)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit { addApproach() }
                Button("Add") { addApproach() }
                    .controlSize(.small)
                    .disabled(newApproach.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("What slowed you down?")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
                FlowLayout(spacing: 5) {
                    ForEach(PrepFailureMode.allCases) { fm in
                        Button {
                            failureMode = failureMode == fm ? nil : fm
                            touched.insert(.failureMode)
                        } label: {
                            Text(fm.rawValue)
                                .font(.system(size: 11.5, weight: .medium))
                                .padding(.horizontal, 9).frame(height: 26)
                                .foregroundStyle(failureMode == fm ? Color.orange : Color.secondaryText)
                                .background(Capsule().fill(failureMode == fm ? Color.orange.opacity(0.18) : Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }

            HStack(spacing: 14) {
                Stepper("Self-caught bugs: \(selfCaughtBugs ?? 0)", value: Binding(
                    get: { selfCaughtBugs ?? 0 },
                    set: { selfCaughtBugs = $0 == 0 ? nil : $0 }
                ), in: 0...20)
                .font(.system(size: 11.5)).controlSize(.small)

                Stepper("External bugs: \(externalBugs ?? 0)", value: Binding(
                    get: { externalBugs ?? 0 },
                    set: { externalBugs = $0 == 0 ? nil : $0 }
                ), in: 0...20)
                .font(.system(size: 11.5)).controlSize(.small)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
    }

    private func triHabitPill(_ label: String, value: Binding<Bool?>) -> some View {
        let state = value.wrappedValue
        return Button {
            switch state {
            case nil: value.wrappedValue = true
            case true: value.wrappedValue = false
            case false: value.wrappedValue = nil
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: state == true ? "checkmark.circle.fill" : (state == false ? "xmark.circle.fill" : "circle"))
                    .font(.system(size: 11.5))
                Text(label).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(state == true ? Color.good : (state == false ? Color.orange : Color.secondaryText))
            .padding(.horizontal, 9).frame(height: 26)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plainHit)
        .help("Click to cycle: Unlogged → Yes → No")
    }

    private func addApproach() {
        let clean = newApproach.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if !approaches.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            approaches.append(clean)
        }
        newApproach = ""
    }

    // MARK: AI Parse & Apply

    private func parseWithAI() {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isParsing else { return }
        isParsing = true
        error = nil
        let before = Snapshot(
            mode: mode, rating: rating, minutes: minutes, timed: timed,
            hintLevel: hintLevel, aiAssisted: aiAssisted, failureMode: failureMode,
            assertsFirst: assertsFirst, statedComplexity: statedComplexity,
            selfCaughtBugs: selfCaughtBugs, externalBugs: externalBugs,
            approaches: approaches, takeaway: takeaway, redoChoice: redoChoice
        )
        Task { @MainActor in
            let parsed = await store.parseDebrief(text: trimmed, item: activeItem, stopwatch: stopwatch)
            isParsing = false
            preParseSnapshot = before
            let applied = applyParsed(parsed)
            if applied > 0 {
                parseStatus = "Filled \(applied) \(applied == 1 ? "field" : "fields") via \(parsed.source.rawValue)"
            } else {
                parseStatus = "Checked via \(parsed.source.rawValue) — nothing new to fill"
            }
        }
    }

    private func applyParsed(_ p: PrepNoteParser.ParsedRep) -> Int {
        var count = 0
        if !touched.contains(.mode), let m = p.mode {
            mode = m
            count += 1
        }
        if !touched.contains(.rating), let r = p.rating {
            rating = r
            count += 1
        }
        if !touched.contains(.time), stopwatch == nil, let m = p.minutes {
            minutes = m
            timed = true
            count += 1
        }
        if !touched.contains(.hint), let h = p.hintLevel {
            hintLevel = h
            count += 1
        }
        if !touched.contains(.ai), !(stopwatch?.detectedAIAssist ?? false), let ai = p.aiAssisted {
            aiAssisted = ai
            count += 1
        }
        if !touched.contains(.failureMode), let fm = p.failureMode {
            failureMode = fm
            count += 1
        }
        if let a = p.assertsFirst { assertsFirst = a; count += 1 }
        if let c = p.statedComplexity { statedComplexity = c; count += 1 }
        if let b = p.selfCaughtBugs { selfCaughtBugs = b == 0 ? nil : b; count += 1 }
        if let b = p.externalBugs { externalBugs = b == 0 ? nil : b; count += 1 }
        if !p.approaches.isEmpty {
            for app in p.approaches where !approaches.contains(where: { $0.caseInsensitiveCompare(app) == .orderedSame }) {
                approaches.append(app)
            }
            count += 1
        }
        if let t = p.takeaway, !t.isEmpty {
            takeaway = t
            count += 1
        }
        if !touched.contains(.redo), let r = p.redo, redoChoice != r {
            redoChoice = r
            noRedo = false
            keptRedoAt = nil
            count += 1
        }
        if let fuStatus = p.followUpStatus, let item = activeItem, let next = store.nextFollowUp(for: item.id) {
            store.setFollowUpStatus(listID: next.list.id, itemID: next.item.itemID,
                                    followUpID: next.followUp.id, status: fuStatus)
            count += 1
        }
        return count
    }

    private func undoParse() {
        guard let snap = preParseSnapshot else { return }
        mode = snap.mode
        rating = snap.rating
        minutes = snap.minutes
        timed = snap.timed
        hintLevel = snap.hintLevel
        aiAssisted = snap.aiAssisted
        failureMode = snap.failureMode
        assertsFirst = snap.assertsFirst
        statedComplexity = snap.statedComplexity
        selfCaughtBugs = snap.selfCaughtBugs
        externalBugs = snap.externalBugs
        approaches = snap.approaches
        takeaway = snap.takeaway
        redoChoice = snap.redoChoice
        preParseSnapshot = nil
        parseStatus = nil
    }

    private var matchingItems: [PrepItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return Array(store.dailyPlan.slots.map(\.item) + store.catalog.prefix(8)).prefix(8).map { $0 } }
        return Array(store.catalog.filter {
            $0.title.lowercased().contains(q) || ($0.lcNumber.map(String.init) == q)
        }.prefix(10))
    }

    @discardableResult
    private func save() -> Bool {
        guard let item = activeItem, let rating else { return false }
        let rawNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNotes: String = {
            guard let fuPrompt = stopwatch?.followUpPrompt, !fuPrompt.isEmpty else { return rawNotes }
            if rawNotes.isEmpty { return "Follow-up: \(fuPrompt)" }
            if rawNotes.lowercased().contains("follow-up") { return rawNotes }
            return "Follow-up (\(fuPrompt)): \(rawNotes)"
        }()
        // If the user typed notes without hitting Parse with AI, still pick up obvious approaches cheaply.
        let finalApproaches = approaches.isEmpty && !cleanNotes.isEmpty
            ? PrepNoteParser.extractApproaches(from: cleanNotes)
            : approaches
        let ok: Bool
        if let editing = editingRep {
            ok = store.updateRep(
                id: editing.id,
                item: item,
                rating: rating,
                seconds: effectiveSeconds,
                usedHelp: hintLevel > 0,
                failureMode: failureMode,
                notes: cleanNotes,
                assertsFirst: assertsFirst,
                hintLevel: hintLevel,
                selfCaughtBugs: selfCaughtBugs,
                externalBugs: externalBugs,
                statedComplexity: statedComplexity,
                fromBlank: mode == .timed,
                aiAssisted: aiAssisted,
                aiWindowSeconds: editing.aiWindowSeconds ?? (aiAssisted ? 60 : 0),
                mode: mode,
                approaches: finalApproaches,
                takeaway: takeaway.isEmpty ? nil : takeaway,
                redoAt: redoTarget,
                redoFocus: redoFocus,
                noRedo: noRedo
            )
        } else {
            ok = store.logRep(
                item: item,
                rating: rating,
                seconds: effectiveSeconds,
                usedHelp: hintLevel > 0,
                failureMode: failureMode,
                notes: cleanNotes,
                at: stopwatch?.endedAt ?? pendingSync?.acceptedAt ?? Date(),
                stopwatchID: stopwatch?.id,
                assertsFirst: assertsFirst,
                hintLevel: hintLevel,
                selfCaughtBugs: selfCaughtBugs,
                externalBugs: externalBugs,
                statedComplexity: statedComplexity,
                fromBlank: mode == .timed,
                aiAssisted: aiAssisted,
                aiWindowSeconds: stopwatch?.aiWindowSeconds ?? (aiAssisted ? 60 : 0),
                mode: mode,
                approaches: finalApproaches,
                takeaway: takeaway.isEmpty ? nil : takeaway,
                followUpID: stopwatch?.followUpID,
                followUpPrompt: stopwatch?.followUpPrompt,
                redo: redoChoice,
                redoFocus: redoFocus,
                noRedo: noRedo
            )
        }
        if ok {
            if let fuID = stopwatch?.followUpID, let match = store.targetItem(for: item.id) {
                store.setFollowUpStatus(listID: match.list.id, itemID: match.item.itemID,
                                        followUpID: fuID, status: followUpCompletion)
            }
            dismiss()
            return true
        } else {
            error = "Couldn't save right now — try again."
            return false
        }
    }
}

// MARK: - Add Custom Problem Sheet

private struct AddCustomPrepSheet: View {
    @ObservedObject var store: PrepStore
    var onCreated: (PrepItem) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var track: ProblemDomain = .swe
    @State private var format: PrepFormat = .practical
    @State private var topic = "Practical & Systems"
    @State private var difficulty: ProblemDifficulty = .medium
    @State private var targetMinutes = 25
    @State private var url = ""
    @State private var prompt = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Add custom prep problem")
                .font(.system(size: 18, weight: .semibold))
            Text("For HackerRank/CodeSignal mocks, company-specific systems questions, quant problems, or ML derivations.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)

            Picker("Track", selection: $track) {
                ForEach(ProblemDomain.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .onChange(of: track) { _, newTrack in
                topic = newTrack.categories.first ?? ""
                format = newTrack == .swe ? .practical : (newTrack == .quant ? .probability : .mlCoding)
                targetMinutes = PrepTargets.minutes(track: newTrack, format: format, difficulty: difficulty)
            }

            TextField("Title (e.g., Anduril Drone Telemetry Aggregator)", text: $title)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 12) {
                Picker("Topic", selection: $topic) {
                    ForEach(track.categories, id: \.self) { Text($0).tag($0) }
                }
                Picker("Difficulty", selection: $difficulty) {
                    ForEach(ProblemDifficulty.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 190)
            }

            HStack {
                Stepper("Target: \(targetMinutes) min", value: $targetMinutes, in: 5...90, step: 5).fixedSize()
                Spacer()
                if track == .ml {
                    Picker("Format", selection: $format) {
                        Text("ML Coding").tag(PrepFormat.mlCoding)
                        Text("ML Theory").tag(PrepFormat.mlTheory)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 190)
                }
            }

            TextField("Link (optional URL)", text: $url)
                .textFieldStyle(.roundedBorder)

            TextField("Prompt / notes (optional, supports $LaTeX$)", text: $prompt, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Add to Bank") {
                    let created = store.addCustomItem(
                        title: title, track: track, format: format, topic: topic,
                        difficulty: difficulty, targetMinutes: targetMinutes, url: url, prompt: prompt
                    )
                    onCreated(created)
                    dismiss()
                }
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(track.color)
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 470)
    }
}

// MARK: - Plan Settings Popover

private struct PrepSettingsPopover: View {
    @ObservedObject var store: PrepStore
    @State private var interviewTitle = ""
    @State private var interviewDate = Calendar.current.date(byAdding: .day, value: 14, to: Date()) ?? Date()
    @State private var interviewTrack: ProblemDomain? = nil
    @State private var hasInterview = false

    var body: some View {
        let cfg = store.state.config
        VStack(alignment: .leading, spacing: 14) {
            Text("Prep plan settings")
                .font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("Daily time budget").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.secondaryText)
                Stepper("Minimum floor: \(cfg.dailyMinMinutes) min", value: Binding(
                    get: { cfg.dailyMinMinutes },
                    set: { v in store.updateConfig { $0.dailyMinMinutes = v; $0.dailyTargetMinutes = max($0.dailyTargetMinutes, v) } }
                ), in: 30...150, step: 15)
                Stepper("Daily target: \(cfg.dailyTargetMinutes) min", value: Binding(
                    get: { cfg.dailyTargetMinutes },
                    set: { v in store.updateConfig { $0.dailyTargetMinutes = max($0.dailyMinMinutes, v) } }
                ), in: 60...180, step: 15)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("Track split (normalized automatically)")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.secondaryText)
                Stepper("SWE: \(cfg.sweWeight)%", value: Binding(
                    get: { cfg.sweWeight },
                    set: { v in store.updateConfig { $0.sweWeight = v } }
                ), in: 0...100, step: 5)
                Stepper("Quant: \(cfg.quantWeight)%", value: Binding(
                    get: { cfg.quantWeight },
                    set: { v in store.updateConfig { $0.quantWeight = v } }
                ), in: 0...100, step: 5)
                Stepper("ML: \(cfg.mlWeight)%", value: Binding(
                    get: { cfg.mlWeight },
                    set: { v in store.updateConfig { $0.mlWeight = v } }
                ), in: 0...100, step: 5)
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Toggle("Upcoming interview tilt", isOn: $hasInterview)
                    .font(.system(size: 13, weight: .medium))
                    .onChange(of: hasInterview) { _, on in
                        if on {
                            let title = interviewTitle.isEmpty ? "Interview" : interviewTitle
                            store.updateConfig { $0.upcomingInterview = UpcomingInterview(title: title, date: interviewDate, track: interviewTrack) }
                        } else {
                            store.updateConfig { $0.upcomingInterview = nil }
                        }
                    }
                if hasInterview {
                    TextField("Company / round", text: $interviewTitle)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: interviewTitle) { _, v in
                            store.updateConfig { $0.upcomingInterview?.title = v.isEmpty ? "Interview" : v }
                        }
                    DatePicker("Date", selection: $interviewDate, in: Date()..., displayedComponents: .date)
                        .onChange(of: interviewDate) { _, d in
                            store.updateConfig { $0.upcomingInterview?.date = d }
                        }
                    Picker("Tilt toward", selection: $interviewTrack) {
                        Text("All tracks").tag(ProblemDomain?.none)
                        ForEach(ProblemDomain.allCases, id: \.self) { Text($0.rawValue).tag(ProblemDomain?.some($0)) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: interviewTrack) { _, t in
                        store.updateConfig { $0.upcomingInterview?.track = t }
                    }
                }
            }

            Toggle("Hide LeetCode Premium", isOn: Binding(
                get: { cfg.hidePremium },
                set: { v in store.updateConfig { $0.hidePremium = v } }
            ))
            .font(.system(size: 12))
        }
        .font(.system(size: 13))
        .padding(16)
        .frame(width: 310)
        .onAppear {
            if let u = store.state.config.upcomingInterview {
                hasInterview = true
                interviewTitle = u.title
                interviewDate = u.date
                interviewTrack = u.track
            }
        }
    }
}

// MARK: - Popover Tab (replaces legacy ProblemsView)

struct PrepPopoverTab: View {
    @ObservedObject var store: PrepStore
    let openPrepHub: () -> Void
    let openZetamac: () -> Void

    var body: some View {
        let mins = store.todayPrepMinutes
        let floorMin = Double(store.state.config.dailyMinMinutes)
        let targetMin = Double(store.state.config.dailyTargetMinutes)
        let met = mins >= floorMin

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Daily 1–2h progress card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Today's interview prep")
                                .font(.system(size: 14, weight: .semibold))
                            Text("\(PrepClock.minutesLabel(mins)) of \(PrepClock.minutesLabel(floorMin))–\(PrepClock.minutesLabel(targetMin)) · \(store.todayRatedCount) reps")
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        }
                        Spacer()
                        Button {
                            openPrepHub()
                        } label: {
                            Text("Open Hub")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Capsule().fill(Color.primary.opacity(0.08)))
                        }
                        .buttonStyle(.plainHit)
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(met ? Color.good : ProblemDomain.swe.color)
                                .frame(width: max(mins > 0 ? 6 : 0, g.size.width * CGFloat(min(1, mins / max(1, targetMin)))))
                        }
                    }
                    .frame(height: 6)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.05)))

                if let activeList = store.activeTargetList {
                    let prog = store.targetProgress(for: activeList)
                    Button {
                        openPrepHub()
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Image(systemName: "scope")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(activeList.track.color)
                                Text(activeList.company)
                                    .font(.system(size: 12.5, weight: .semibold))
                                if let d = prog.daysUntilInterview, d >= 0 {
                                    Text(d == 0 ? "today" : "\(d)d left")
                                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(activeList.track.color)
                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                        .background(Capsule().fill(activeList.track.color.opacity(0.14)))
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color.secondaryText)
                            }
                            Text("Bases cold \(prog.tier1BasesCold)/\(prog.tier1Total) · 2nd-day \(prog.tier1SecondDayVerified)/\(prog.tier1Total) · FU \(prog.tier1FollowUpsCoded)/\(prog.tier1FollowUpsTotal)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(activeList.track.color.opacity(0.08)))
                    }
                    .buttonStyle(.plainHit)
                }

                if store.isRunning || !store.state.unloggedStopwatches.isEmpty {
                    PrepPopoverCard(store: store, openPrepHub: openPrepHub)
                }

                if !store.state.pendingSync.isEmpty {
                    Button {
                        openPrepHub()
                    } label: {
                        HStack {
                            Image(systemName: "tray.full.fill").foregroundStyle(ProblemDomain.swe.color)
                            Text("\(store.state.pendingSync.count) LeetCode solve\(store.state.pendingSync.count == 1 ? "" : "s") waiting to be rated")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ProblemDomain.swe.color.opacity(0.10)))
                    }
                    .buttonStyle(.plainHit)
                }

                VStack(alignment: .leading, spacing: 8) {
                    SectionTitle("Today's plan",
                                 subtitle: store.dailyPlan.summary.isEmpty ? "Optimal SWE, Quant, and ML queue." : store.dailyPlan.summary)
                    ForEach(store.dailyPlan.slots.prefix(4)) { slot in
                        HStack(spacing: 10) {
                            Circle().fill(slot.item.track.color).frame(width: 7, height: 7)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(slot.item.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text("\(slot.kind.rawValue) · \(slot.item.track.rawValue) · \(slot.estimatedMinutes)m")
                                    .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                            }
                            Spacer()
                            if slot.item.supportsVSCode {
                                Button {
                                    store.openInVSCode(for: slot.item, fresh: NSEvent.modifierFlags.contains(.option))
                                } label: {
                                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Color.secondaryText)
                                        .iconTarget(30)
                                        .background(Circle().fill(Color.primary.opacity(0.06)))
                                }
                                .buttonStyle(.plainHit)
                                .help("Open \(slot.item.title) in VS Code")
                                .accessibilityLabel("Open \(slot.item.title) in VS Code")
                            }
                            Button {
                                store.start(item: slot.item)
                                if !slot.item.url.isEmpty { openExternal(slot.item.url) } else { openPrepHub() }
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(slot.item.track.color)
                                    .iconTarget(30)
                                    .background(Circle().fill(slot.item.track.color.opacity(0.14)))
                            }
                            .buttonStyle(.plainHit)
                            .help("Start \(slot.item.title)")
                            .accessibilityLabel("Start \(slot.item.title)")
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
                    }
                }

                HStack(spacing: 8) {
                    if store.activeTargetList?.track == .swe {
                        Button {
                            store.startMock(preset: .swe60)
                            openPrepHub()
                        } label: {
                            Label("60m Final Mock", systemImage: "timer")
                                .font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(ProblemDomain.swe.color.opacity(0.12)))
                                .foregroundStyle(ProblemDomain.swe.color)
                        }
                        .buttonStyle(.plainHit)
                    } else {
                        Button {
                            openZetamac()
                        } label: {
                            Label("Math Sprint", systemImage: "plus.forwardslash.minus")
                                .font(.system(size: 12, weight: .medium))
                                .frame(maxWidth: .infinity, minHeight: 34)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plainHit)
                    }

                    Button {
                        openPrepHub()
                    } label: {
                        Label("Full Hub & Targets", systemImage: "arrow.up.right.square")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Single Unified Popover Card (replaces 4 competing LC/Sprint cards in TimerView)

struct PrepPopoverCard: View {
    @ObservedObject var store: PrepStore
    let openPrepHub: () -> Void

    var body: some View {
        let running = store.state.running
        let accent = running?.track.color ?? store.dailyPlan.slots.first?.item.track.color ?? ProblemDomain.swe.color
        let mins = store.todayPrepMinutes
        let floorMin = Double(store.state.config.dailyMinMinutes)
        let targetMin = Double(store.state.config.dailyTargetMinutes)

        VStack(alignment: .leading, spacing: 8) {
            if let r = running {
                let elapsed = r.elapsed(at: store.now)
                let over = elapsed > Double(r.targetMinutes * 60)
                let nextFU = r.isFollowUp ? nil : r.itemID.flatMap { store.nextFollowUp(for: $0) }
                HStack(spacing: 6) {
                    Circle().fill(r.track.color).frame(width: 7, height: 7)
                    Text(r.title ?? "Interview rep").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if r.isFollowUp {
                        Text("Follow-up")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    }
                    Spacer(minLength: 4)
                    Text("target \(r.targetMinutes):00")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if r.isFollowUp, let fuPrompt = r.followUpPrompt, !fuPrompt.isEmpty {
                    Text(fuPrompt)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(alignment: .center, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(PrepClock.format(elapsed))
                            .font(.system(size: 26, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(over ? Color.red : Color.primary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule().fill(over ? Color.red : r.track.color)
                                    .frame(width: g.size.width * min(1, elapsed / Double(max(1, r.targetMinutes * 60))))
                            }
                        }
                        .frame(width: 92, height: 4)
                    }
                    Spacer(minLength: 4)
                    if let runItem = r.itemID.flatMap({ store.item(for: $0) }), runItem.supportsVSCode {
                        Button {
                            store.openInVSCode(for: runItem, fresh: NSEvent.modifierFlags.contains(.option))
                        } label: {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.secondaryText)
                                .iconTarget(30)
                                .background(Circle().fill(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plainHit)
                        .help("Open in VS Code")
                        .accessibilityLabel("Open in VS Code")
                    }
                    Button { store.discardStopwatch() } label: {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.secondaryText).iconTarget(28)
                    }
                    .buttonStyle(.plainHit)
                    .help("Cancel this attempt. Nothing is logged.")
                    .accessibilityLabel("Cancel attempt")

                    Button {
                        _ = store.stopStopwatch(openDebrief: true)
                    } label: {
                        Label("Stop", systemImage: "stop.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(Capsule().fill(Color.red.opacity(0.18)))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plainHit)
                    .fixedSize(horizontal: true, vertical: false)
                }
                if let nextFU {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.turn.down.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                        Text(nextFU.followUp.prompt)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Button("Base done →") {
                            _ = store.stopStopwatch(openDebrief: true)
                        }
                        .buttonStyle(.plainHit)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                        .fixedSize(horizontal: true, vertical: false)
                        .help("Finish base solve and start 20m follow-up round")
                    }
                }
            } else {
                HStack {
                    Image(systemName: mins >= floorMin ? "checkmark.circle.fill" : "stopwatch")
                        .foregroundStyle(mins >= floorMin ? Color.good : accent)
                    Text("Interview prep · \(PrepClock.minutesLabel(mins)) / \(PrepClock.minutesLabel(floorMin))–\(PrepClock.minutesLabel(targetMin))")
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    Spacer()
                }
                if let unlogged = store.state.unloggedStopwatches.last {
                    HStack(spacing: 6) {
                        Text("\(unlogged.title ?? "Last rep") (\(PrepClock.format(unlogged.seconds))) unrated")
                            .font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Button("Debrief") {
                            store.pendingDebrief = unlogged
                            openPrepHub()
                        }
                        .buttonStyle(.plainHit)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Capsule().fill(accent.opacity(0.16)))
                        .foregroundStyle(accent)
                    }
                } else if let next = store.screenProblemNow() ?? store.dailyPlan.slots.first?.item {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Up next · \(next.track.rawValue) · \(next.targetMinutes)m")
                                .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                            Text(next.displayTitle).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        }
                        Spacer()
                        if next.supportsVSCode {
                            Button {
                                store.openInVSCode(for: next, fresh: NSEvent.modifierFlags.contains(.option))
                            } label: {
                                Image(systemName: "chevron.left.forwardslash.chevron.right")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Color.secondaryText)
                                    .iconTarget(30)
                                    .background(Circle().fill(Color.primary.opacity(0.06)))
                            }
                            .buttonStyle(.plainHit)
                            .help("Open \(next.title) in VS Code")
                            .accessibilityLabel("Open \(next.title) in VS Code")
                        }
                        Button {
                            store.start(item: next)
                            if !next.url.isEmpty { openExternal(next.url) } else { openPrepHub() }
                        } label: {
                            Label("Start", systemImage: "play.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Capsule().fill(next.track.color.opacity(0.16)))
                                .foregroundStyle(next.track.color)
                        }
                        .buttonStyle(.plainHit)
                        Button {
                            openPrepHub()
                        } label: {
                            Text("Hub")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 10).frame(height: 30)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }
            let footerStatus: String = {
                if let active = store.activeTargetList {
                    let p = store.targetProgress(for: active)
                    let shortName = active.company.split(separator: " ").first.map(String.init) ?? active.company
                    return "\(store.todayRatedCount) rated today · \(shortName) \(p.tier1BasesCold)/\(p.tier1Total) cold · ⌃⌥⌘]"
                }
                return "\(store.todayRatedCount) rated today · \(store.dueQueue.count) due · ⌃⌥⌘]"
            }()
            Text(footerStatus)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent.opacity(0.07)))
    }
}
