import AppKit
import FocusCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Company Final Mode Banner (pinned on Interview Prep → Today)

struct CompanyFinalBanner: View {
    @ObservedObject var store: PrepStore
    let list: PrepTargetList
    var openTargetsTab: () -> Void
    var startAndOpen: ((PrepItem) -> Void)? = nil
    var onLogItem: ((PrepItem, Int?) -> Void)? = nil
    @State private var showChecklist = false
    @State private var showSprintGrid = true
    @State private var openSprintTile: String?

    private var progress: PrepTargetProgress {
        store.targetProgress(for: list)
    }

    private var activeTier1: [PrepTargetItem] {
        list.tier1Items.filter { !$0.alreadyAsked }
    }

    private var dateBadgeText: String? {
        guard let d = list.interviewDate else { return nil }
        let fmt = d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if let days = progress.daysUntilInterview {
            if days < 0 { return "Passed · \(fmt)" }
            if days == 0 { return "Today · \(fmt)" }
            if days == 1 { return "Tomorrow · \(fmt)" }
            return "\(days)d left · \(fmt)"
        }
        return fmt
    }

    var body: some View {
        let p = progress
        let statuses = Dictionary(uniqueKeysWithValues: activeTier1.map { ($0.itemID, store.itemStatus(for: $0)) })
        let untouchedCount = statuses.values.filter { $0.stage == .untouched }.count
        let needsWorkCount = statuses.values.filter { $0.stage == .needsWork }.count

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "scope")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(list.track.color)
                        Text("\(list.company) · \(list.role)")
                            .font(.system(size: 15, weight: .semibold))
                        if let badge = dateBadgeText {
                            Text(badge)
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(list.track.color)
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .background(Capsule().fill(list.track.color.opacity(0.16)))
                        }
                        Text(p.phase.rawValue)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    HStack(spacing: 6) {
                        Text("Bases cold \(p.tier1BasesCold)/\(p.tier1Total)")
                            .foregroundStyle(p.tier1BasesCold == p.tier1Total ? Color.good : Color.primary.opacity(0.88))
                        Text("·").foregroundStyle(Color.secondaryText)
                        Text("2nd-day \(p.tier1SecondDayVerified)/\(p.tier1Total)")
                            .foregroundStyle(Color.primary.opacity(0.85))
                        Text("·").foregroundStyle(Color.secondaryText)
                        Text("Follow-ups \(p.tier1FollowUpsCoded)/\(p.tier1FollowUpsTotal)")
                            .foregroundStyle(Color.primary.opacity(0.85))
                        if needsWorkCount > 0 || untouchedCount > 0 {
                            Text("·").foregroundStyle(Color.secondaryText)
                            Text("\(untouchedCount) untouched · \(needsWorkCount) shaky")
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    .font(.system(size: 12).monospacedDigit())
                    Text("\(p.paceLine) — \(p.phase.guidance)")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    showChecklist.toggle()
                } label: {
                    Label("Rules", systemImage: showChecklist ? "chevron.up" : "checklist")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plainHit)
                .help("Pre-flight interview habits checklist")

                Button {
                    openTargetsTab()
                } label: {
                    Text("Targets (\(list.items.count))")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plainHit)

                Button {
                    store.startMock(preset: .swe60)
                } label: {
                    Label("60m Mock", systemImage: "timer")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Capsule().fill(list.track.color))
                }
                .buttonStyle(.plainHit)
            }

            if showChecklist && !list.weaknessChecklist.isEmpty {
                Divider().opacity(0.45)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pre-flight habits (read before every timed rep)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                    ForEach(list.weaknessChecklist, id: \.self) { rule in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "checkmark.circle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(list.track.color)
                                .padding(.top, 1)
                            Text(rule)
                                .font(.system(size: 12))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if !activeTier1.isEmpty {
                Divider().opacity(0.4)
                HStack {
                    Text("Top \(activeTier1.count) by how often \(list.company.components(separatedBy: " (").first ?? list.company) asks them · click any to start, follow up, or log")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                    Spacer()
                    Button(showSprintGrid ? "Hide board" : "Show board") {
                        withAnimation(.easeInOut(duration: 0.15)) { showSprintGrid.toggle() }
                    }
                    .buttonStyle(.plainHit)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
                }

                if showSprintGrid {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 215), spacing: 8)], spacing: 8) {
                        ForEach(activeTier1) { target in
                            let st = statuses[target.itemID] ?? store.itemStatus(for: target)
                            sprintTile(target: target, status: st)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.background.secondary)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(list.track.color.opacity(0.28), lineWidth: 1))
        )
    }

    private func sprintTile(target: PrepTargetItem, status: PrepTargetItemStatus) -> some View {
        let item = store.item(for: target.itemID)
        let isRunning = store.state.running?.itemID == target.itemID
        let detected = store.todayDetectedActivity.first { $0.item.id == target.itemID }
        let dotColor = isRunning ? list.track.color : stageColor(status)
        let statusLabel: String = {
            if isRunning { return "Timing now" }
            if detected != nil && !status.loggedToday { return "On screen" }
            return status.badgeText
        }()
        let bgFill: Color = isRunning
            ? list.track.color.opacity(0.12)
            : (status.stage == .ready || status.stage == .secondDay ? Color.good.opacity(0.08) : Color.primary.opacity(0.04))

        let actions = sprintActions(target: target, item: item, detected: detected)
        return Button {
            openSprintTile = target.itemID
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text("#\(target.rank)")
                        .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color.secondaryText)
                    Text(target.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if status.loggedToday {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.good)
                    }
                }
                HStack(spacing: 5) {
                    Circle().fill(dotColor).frame(width: 6, height: 6)
                    Text(statusLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(dotColor)
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    if let likelihood = target.likelihood {
                        likelihoodChip(likelihood)
                    }
                    if status.followUpsTotal > 0 {
                        let allDone = status.followUpsCoded >= status.followUpsTotal
                        Text(allDone ? "✓ FU" : "\(status.followUpsCoded)/\(status.followUpsTotal) FU")
                            .font(.system(size: 10, weight: .semibold).monospacedDigit())
                            .foregroundStyle(allDone ? Color.good : Color.secondaryText)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(allDone ? Color.good.opacity(0.14) : Color.primary.opacity(0.06)))
                    }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(bgFill))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(isRunning ? list.track.color.opacity(0.45) : Color.primary.opacity(0.05), lineWidth: isRunning ? 1 : 0.5))
        }
        .buttonStyle(.plainHit)
        .help("\(target.title) — \(status.detail)")
        .contextMenu { actions }
        .popover(isPresented: Binding(
            get: { openSprintTile == target.itemID },
            set: { if !$0, openSprintTile == target.itemID { openSprintTile = nil } }
        ), arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(target.title)
                    .font(.system(size: 13, weight: .semibold))
                Text(status.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 6)
                actions
                    .labelStyle(.titleAndIcon)
                    .buttonStyle(SprintActionStyle())
            }
            .padding(12)
            .frame(width: 280, alignment: .leading)
            .environment(\.dismissSprintTile, { openSprintTile = nil })
        }
    }

    @ViewBuilder
    private func sprintActions(target: PrepTargetItem, item: PrepItem?, detected: PrepScreenActivity.DetectedProblem?) -> some View {
            if let item {
            Button {
                if let startAndOpen { startAndOpen(item) } else { store.start(item: item) }
            } label: {
                Label("Start timed base (\(item.targetMinutes)m)", systemImage: "play.fill")
            }
            if let nextFU = target.nextFollowUp {
                Button {
                    store.startFollowUp(item: item, followUp: nextFU, targetMinutes: 20)
                    if item.supportsVSCode { store.openInVSCode(for: item, fresh: false, followUp: nextFU) }
                } label: {
                    Label("Start 20m follow-up", systemImage: "arrow.turn.down.right")
                }
            }
            Divider().padding(.vertical, 3)
            if item.supportsVSCode {
                Button {
                    store.openInVSCode(for: item, fresh: false)
                } label: {
                    Label("Open in VS Code", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
            if let urlStr = item.leetCodeURL, let url = URL(string: urlStr) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Open on LeetCode", systemImage: "arrow.up.right.square")
                }
            }
            if let onLogItem {
                Button {
                    onLogItem(item, detected?.activeMinutes)
                } label: {
                    Label("Log rep…", systemImage: "square.and.pencil")
                }
            }
        }
        Divider().padding(.vertical, 3)
        Button {
            openTargetsTab()
        } label: {
            Label("Inspect follow-ups in Targets", systemImage: "list.bullet.rectangle")
        }
    }

    private func likelihoodChip(_ text: String) -> some View {
        let strong = text.lowercased().hasPrefix("very") || text.lowercased().hasPrefix("recent")
        let medium = strong || text.lowercased().hasPrefix("likely") || text.lowercased().hasPrefix("reported")
        return Text(text)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(strong ? Color.white : (medium ? list.track.color : Color.secondaryText))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(strong ? list.track.color : (medium ? list.track.color.opacity(0.14) : Color.primary.opacity(0.06))))
            .fixedSize()
    }

    private func stageColor(_ s: PrepTargetItemStatus) -> Color {
        switch s.stage {
        case .ready, .secondDay: return Color.good
        case .baseCold:          return s.isSeedDoneOnly ? Color.accentColor : Color.good
        case .needsWork:         return Color.orange
        case .untouched:         return Color.secondaryText
        }
    }
}

// MARK: - Targets Tab (Full Company Target List, Follow-ups & CSV Importer)

struct PrepTargetsTabView: View {
    @ObservedObject var store: PrepStore
    var startAndOpen: (PrepItem) -> Void
    var onLogItem: (PrepItem, Int?) -> Void
    var openAsk: (String, String?) -> Void

    private enum Tier1Filter: String, CaseIterable, Identifiable {
        case all = "All"
        case needsBase = "Needs base"
        case followUps = "Follow-ups"
        case cold = "Base cold"
        var id: String { rawValue }
    }

    @State private var selectedListID: String?
    @State private var tier1Filter: Tier1Filter = .all
    @State private var showStudyNotes = false
    @State private var showTier2 = false
    @State private var showGenericFollowUps = false
    @State private var addingFollowUpForItemID: String?
    @State private var newFollowUpText = ""
    @State private var showImportSheet = false
    @State private var importStatus: String?

    private var currentList: PrepTargetList? {
        if let id = selectedListID, let hit = store.targetLists.first(where: { $0.id == id }) { return hit }
        return store.activeTargetList ?? store.targetLists.first
    }

    private func filteredTier1(_ items: [PrepTargetItem]) -> [PrepTargetItem] {
        switch tier1Filter {
        case .all:
            return items
        case .needsBase:
            return items.filter { !$0.alreadyAsked && store.itemStatus(for: $0).needsBaseWork }
        case .followUps:
            return items.filter { !$0.alreadyAsked && !$0.uncodedFollowUps.isEmpty }
        case .cold:
            return items.filter { !$0.alreadyAsked && !store.itemStatus(for: $0).needsBaseWork }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topBar
                if let list = currentList {
                    listHeaderCard(list)
                    tierSection(
                        title: "Tier 1 — High Frequency Core",
                        subtitle: "Ranked by interview frequency; click follow-up pills to advance Unreviewed → Can explain → Coded, or click ▶ 20m to time Round 2.",
                        list: list,
                        items: filteredTier1(list.tier1Items),
                        showFilterBar: true
                    )
                    DisclosureGroup(isExpanded: $showTier2) {
                        VStack(spacing: 8) {
                            ForEach(list.tier2Items) { target in
                                targetRow(target, in: list)
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        HStack(spacing: 8) {
                            Text("Tier 2 — Backup Coverage (\(list.tier2Items.count))")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Open only if ahead on Tier 1")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                            Spacer()
                        }
                    }
                    .padding(16)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))

                    if !list.genericFollowUps.isEmpty {
                        genericFollowUpsCard(list)
                    }
                } else {
                    VStack(spacing: 10) {
                        Text("No company target lists yet")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Import a CSV export from Google Sheets to build a ranked interview final list with follow-ups.")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondaryText)
                        Button("Import CSV…") { showImportSheet = true }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(40)
                }
            }
            .padding(20)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $showImportSheet) {
            ImportTargetCSVSheet(store: store) { imported, msg in
                selectedListID = imported.id
                importStatus = msg
            }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            if store.targetLists.count > 1 {
                Picker("Target list", selection: Binding(
                    get: { currentList?.id ?? "" },
                    set: { selectedListID = $0 }
                )) {
                    ForEach(store.targetLists) { l in
                        Text("\(l.company) — \(l.role)").tag(l.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 280)
            }
            if let importStatus {
                Text(importStatus)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.good)
            }
            Spacer()
            Button {
                showStudyNotes.toggle()
            } label: {
                Label(showStudyNotes ? "Hide notes" : "Show notes",
                      systemImage: showStudyNotes ? "eye.slash" : "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(showStudyNotes ? Color.accentColor : Color.secondaryText)
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(showStudyNotes ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plainHit)
            .help("Reveal or hide personal study notes & algorithm hints (hidden by default for blind practice)")

            Button {
                showImportSheet = true
            } label: {
                Label("Import Sheets CSV…", systemImage: "square.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plainHit)
        }
    }

    private func listHeaderCard(_ list: PrepTargetList) -> some View {
        let prog = store.targetProgress(for: list)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(list.company)
                            .font(.system(size: 18, weight: .semibold))
                        Text(list.role)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Text("Bases cold: \(prog.tier1BasesCold)/\(prog.tier1Total) · 2nd-day verified: \(prog.tier1SecondDayVerified)/\(prog.tier1Total) · Tier-1 follow-ups: \(prog.tier1FollowUpsCoded)/\(prog.tier1FollowUpsTotal) · \(prog.paceLine)")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(list.track.color)
                    if !list.roundNotes.isEmpty {
                        Text(list.roundNotes)
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 6) {
                    Toggle("Drive Today's queue", isOn: Binding(
                        get: { list.active },
                        set: { store.setTargetListActive(list.id, active: $0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .fixedSize()

                    DatePicker(
                        "Interview",
                        selection: Binding(
                            get: { list.interviewDate ?? PrepTargetSeeds.defaultAndurilDate() },
                            set: { store.setTargetInterviewDate(listID: list.id, date: $0) }
                        ),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.compact)
                    .controlSize(.small)
                    .fixedSize()
                }
            }

            if !list.weaknessChecklist.isEmpty {
                Divider().opacity(0.45)
                FlowLayout(spacing: 6) {
                    ForEach(list.weaknessChecklist, id: \.self) { w in
                        Text(w)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.85))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.orange.opacity(0.10)))
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func tierSection(title: String, subtitle: String, list: PrepTargetList, items: [PrepTargetItem], showFilterBar: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 8)
                if showFilterBar {
                    Picker("", selection: $tier1Filter) {
                        ForEach(Tier1Filter.allCases) { f in
                            Text(f.rawValue).tag(f)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 290)
                }
            }
            if items.isEmpty {
                Text("No Tier-1 problems in this filter.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .padding(.vertical, 6)
            } else {
                ForEach(items) { target in
                    targetRow(target, in: list)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func targetRow(_ target: PrepTargetItem, in list: PrepTargetList) -> some View {
        let catalogItem = store.item(for: target.itemID)
        let state = store.reviewStates[target.itemID]
        let itemStatus = store.itemStatus(for: target)
        let statusInfo = displayStatus(status: itemStatus, target: target)
        let todayRep = store.todayReps.first(where: { $0.itemID == target.itemID })
        let detectedToday = store.todayDetectedActivity.first(where: { $0.item.id == target.itemID })
        let allHistory = store.history(of: target.itemID)
        let lastRatedBase = allHistory.first(where: { !$0.unrated && !$0.isFollowUp }) ?? allHistory.first(where: { !$0.unrated })
        let lastUnrated = allHistory.first(where: { $0.unrated })

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text("#\(target.rank)")
                    .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(target.alreadyAsked ? Color.secondaryText : list.track.color)
                    .frame(width: 28, alignment: .leading)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(catalogItem?.displayTitle ?? target.title)
                            .font(.system(size: 13.5, weight: .semibold))
                            .strikethrough(target.alreadyAsked, color: .secondary)
                        Text(statusInfo.text)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(statusInfo.color)
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Capsule().fill(statusInfo.color.opacity(0.14)))
                        if let likelihood = target.likelihood {
                            Text(likelihood)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.secondaryText)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                        if itemStatus.followUpsTotal > 0 {
                            let allFU = itemStatus.followUpsCoded >= itemStatus.followUpsTotal
                            Text(allFU ? "FU ✓" : "\(itemStatus.followUpsCoded)/\(itemStatus.followUpsTotal) FU")
                                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                .foregroundStyle(allFU ? Color.good : Color.secondaryText)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(allFU ? Color.good.opacity(0.12) : Color.primary.opacity(0.06)))
                        }
                        if let todayRep {
                            let mins = todayRep.seconds.map { " · \(PrepClock.minutesLabel($0 / 60))" } ?? ""
                            let fuTag = todayRep.isFollowUp ? "FU " : ""
                            Label("Logged today (\(fuTag)\(todayRep.rating.rawValue)\(mins))", systemImage: "checkmark.circle.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.good)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(Color.good.opacity(0.14)))
                        } else if let detected = detectedToday {
                            Label("On screen today · ~\(detected.activeMinutes)m (unlogged)", systemImage: "eye")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Color.orange)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.14)))
                        } else if let state, state.hasDistinctDayCleanRedo {
                            Label("Clean 2+ days", systemImage: "checkmark.seal.fill")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.good)
                        }
                    }
                    if todayRep == nil {
                        if let lastRep = lastRatedBase {
                            let mins = lastRep.seconds.map { " · \(PrepClock.minutesLabel($0 / 60))" } ?? ""
                            let modeStr = lastRep.mode == .explore ? " · Deep dive" : ""
                            let aiStr = lastRep.isAIAssisted ? " · AI" : ""
                            Text("Last timed rep \(lastRep.date.formatted(.dateTime.month(.abbreviated).day())): \(lastRep.rating.rawValue)\(modeStr)\(aiStr)\(mins)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        } else if let unrated = lastUnrated {
                            let mins = unrated.seconds.map { " (\(PrepClock.minutesLabel($0 / 60)))" } ?? ""
                            let seedHint = target.seedStatus == .done ? " · Seed: Done (verify timed cold)" : " — needs timed cold rep"
                            Text("Accepted on LeetCode \(unrated.date.formatted(.dateTime.month(.abbreviated).day()))\(mins), unrated\(seedHint)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        } else if !target.alreadyAsked {
                            Text(itemStatus.detail)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    if showStudyNotes && !target.notes.isEmpty {
                        Text(target.notes)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)

                if let item = catalogItem {
                    HStack(spacing: 6) {
                        Button {
                            onLogItem(item, detectedToday?.activeMinutes)
                        } label: {
                            Text("Log")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(detectedToday != nil ? Color.orange : Color.secondaryText)
                                .padding(.horizontal, 9).frame(height: 28)
                                .background(Capsule().fill(detectedToday != nil ? Color.orange.opacity(0.14) : Color.primary.opacity(0.05)))
                        }
                        .buttonStyle(.plainHit)

                        Button {
                            startAndOpen(item)
                        } label: {
                            Label("Start", systemImage: "play.fill")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10).frame(height: 28)
                                .background(Capsule().fill(list.track.color))
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }

            if let item = catalogItem, item.supportsVSCode || !item.url.isEmpty {
                PrepLaunchButtons(store: store, item: item, compact: true)
                    .padding(.leading, 38)
            }

            // First-class follow-ups row
            if !target.followUps.isEmpty || addingFollowUpForItemID == target.itemID {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(target.followUps) { fu in
                        HStack(alignment: .center, spacing: 8) {
                            Button {
                                store.cycleFollowUpStatus(listID: list.id, itemID: target.itemID, followUpID: fu.id)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: followUpIcon(fu.status))
                                        .font(.system(size: 10.5))
                                    Text(fu.status.rawValue)
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .foregroundStyle(followUpColor(fu.status))
                                .padding(.horizontal, 7).frame(height: 22)
                                .background(Capsule().fill(followUpColor(fu.status).opacity(0.14)))
                            }
                            .buttonStyle(.plainHit)
                            .help("Click to cycle: Unreviewed → Can explain → Coded")

                            VStack(alignment: .leading, spacing: 2) {
                                Text(fu.prompt)
                                    .font(.system(size: 12))
                                    .foregroundStyle(fu.status == .coded ? Color.secondaryText : .primary)
                                    .strikethrough(fu.status == .coded, color: .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                if showStudyNotes && !fu.notes.isEmpty {
                                    Text("Hint: \(fu.notes)")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.secondaryText)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            Spacer(minLength: 4)

                            if let item = catalogItem, fu.status != .coded {
                                Button {
                                    store.startFollowUp(item: item, followUp: fu, targetMinutes: 20)
                                    if item.supportsVSCode { store.openInVSCode(for: item, fresh: false, followUp: fu) }
                                } label: {
                                    Label("20m", systemImage: "play.fill")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(list.track.color)
                                        .padding(.horizontal, 7).frame(height: 22)
                                        .background(Capsule().fill(list.track.color.opacity(0.13)))
                                }
                                .buttonStyle(.plainHit)
                                .help("Start a timed 20m follow-up round for this variation")
                            }

                            Button {
                                openAsk(
                                    "Grill me on this \(list.company) interview follow-up for \(target.title): \"\(fu.prompt)\". Ask me to clarify edge cases, write 3 asserts first, and critique my complexity.",
                                    target.notes
                                )
                            } label: {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.secondaryText)
                                    .iconTarget(24)
                            }
                            .buttonStyle(.plainHit)
                            .help("Practice this follow-up with Ask Focus")
                        }
                    }

                    if addingFollowUpForItemID == target.itemID {
                        HStack(spacing: 6) {
                            TextField("New follow-up variation…", text: $newFollowUpText)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12))
                                .onSubmit { commitNewFollowUp(listID: list.id, itemID: target.itemID) }
                            Button("Add") { commitNewFollowUp(listID: list.id, itemID: target.itemID) }
                                .controlSize(.small)
                                .disabled(newFollowUpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            Button("Cancel") { addingFollowUpForItemID = nil; newFollowUpText = "" }
                                .controlSize(.small)
                        }
                    } else {
                        Button {
                            addingFollowUpForItemID = target.itemID
                            newFollowUpText = ""
                        } label: {
                            Label("Add follow-up", systemImage: "plus")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.secondaryText)
                        }
                        .buttonStyle(.plainHit)
                        .padding(.top, 2)
                    }
                }
                .padding(.leading, 38)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
    }

    private func genericFollowUpsCard(_ list: PrepTargetList) -> some View {
        DisclosureGroup(isExpanded: $showGenericFollowUps) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(list.genericFollowUps, id: \.self) { line in
                    HStack(alignment: .top, spacing: 8) {
                        Text("•").foregroundStyle(Color.secondaryText)
                        Text(line).font(.system(size: 12.5)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 8)
        } label: {
            Text("Generic follow-ups & scaling patterns (\(list.genericFollowUps.count))")
                .font(.system(size: 14, weight: .semibold))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func commitNewFollowUp(listID: String, itemID: String) {
        let clean = newFollowUpText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        store.addFollowUp(listID: listID, itemID: itemID, prompt: clean)
        addingFollowUpForItemID = nil
        newFollowUpText = ""
    }

    private func displayStatus(status: PrepTargetItemStatus, target: PrepTargetItem) -> (text: String, color: Color) {
        if target.alreadyAsked { return ("Asked in screen", Color.secondaryText) }
        switch status.stage {
        case .ready, .secondDay:
            return (status.badgeText, Color.good)
        case .baseCold:
            return (status.badgeText, status.isSeedDoneOnly ? Color.accentColor : Color.good)
        case .needsWork:
            return (status.badgeText, Color.orange)
        case .untouched:
            return (status.badgeText, status.hasUnratedAccept ? Color.accentColor : Color.secondaryText)
        }
    }

    private func followUpIcon(_ s: PrepFollowUp.Status) -> String {
        switch s {
        case .unreviewed: "circle"
        case .canExplain: "bubble.left"
        case .coded: "checkmark.circle.fill"
        }
    }

    private func followUpColor(_ s: PrepFollowUp.Status) -> Color {
        switch s {
        case .unreviewed: Color.orange
        case .canExplain: Color.accentColor
        case .coded: Color.good
        }
    }
}

// MARK: - CSV Import Sheet

private struct ImportTargetCSVSheet: View {
    @ObservedObject var store: PrepStore
    var onImported: (PrepTargetList, String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var company = ""
    @State private var role = "SWE Final Round"
    @State private var track: ProblemDomain = .swe
    @State private var csvText = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import Company Tracker (CSV)")
                .font(.system(size: 17, weight: .semibold))
            Text("Export your Google Sheet as CSV (columns like LC #, Problem, Tier, Rank, Status, Notes, Follow-ups separated by ';').")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)

            HStack(spacing: 10) {
                TextField("Company (e.g. Anduril, Stripe)", text: $company)
                    .textFieldStyle(.roundedBorder)
                TextField("Role", text: $role)
                    .textFieldStyle(.roundedBorder)
                Picker("Track", selection: $track) {
                    ForEach(ProblemDomain.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().frame(width: 90)
            }

            HStack {
                Button("Choose CSV file…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [.commaSeparatedText, .plainText]
                    if panel.runModal() == .OK, let u = panel.url,
                       let text = try? String(contentsOf: u, encoding: .utf8) {
                        csvText = text
                        if company.isEmpty {
                            company = u.deletingPathExtension().lastPathComponent
                        }
                    }
                }
                Spacer()
                if !csvText.isEmpty {
                    Text("\(csvText.split(separator: "\n").count) lines loaded")
                        .font(.system(size: 11.5)).foregroundStyle(Color.secondaryText)
                }
            }

            TextEditor(text: $csvText)
                .font(.system(size: 11.5, design: .monospaced))
                .frame(height: 150)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12)))

            if let error {
                Text(error).font(.system(size: 12)).foregroundStyle(.orange)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Import target list") {
                    let cleanCompany = company.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanCompany.isEmpty, !csvText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        error = "Enter a company name and load or paste CSV rows."
                        return
                    }
                    let res = store.importTargetCSV(csvText, company: cleanCompany, role: role, track: track)
                    guard res.matchedCount > 0 else {
                        error = "No rows matched the LeetCode catalog. Check that a 'LC #' or 'Problem' header exists."
                        return
                    }
                    let msg = "Imported \(res.matchedCount) problems" + (res.unmatchedRows.isEmpty ? "" : " (\(res.unmatchedRows.count) unmatched)")
                    onImported(res.list, msg)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        .frame(width: 560)
    }
}

// MARK: - Interview Habits Analytics Card (Readiness tab)

struct PrepHabitsCard: View {
    let summary: PrepAnalytics.HabitsSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Interview habits (last 28 days)")
                    .font(.system(size: 15, weight: .semibold))
                Text("Tracks your process execution on logged debriefs — asserts first, zero hints, self-caught bugs, and clean complexity.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
            }

            if summary.totalLogged == 0 {
                Text("Log your next rep using the quick habits row on the debrief sheet to start charting your weekly interview execution.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
            } else {
                HStack(spacing: 10) {
                    habitMetric("Cold unassisted", pct: summary.coldRate,
                                detail: "\(summary.coldUnassistedCount)/\(summary.totalLogged) · \(summary.aiAssistedCount) AI")
                    habitMetric("Asserts first", pct: summary.assertsRate, detail: "\(summary.assertsYes)/\(summary.assertsLogged) reps")
                    habitMetric("Zero hints", pct: summary.zeroHintRate,
                                detail: summary.avgHintLevel.map { String(format: "avg lvl %.1f", $0) } ?? "—")
                    habitMetric("Self-caught", pct: summary.selfCaughtBugShare,
                                detail: "\(summary.selfCaughtBugs) self · \(summary.externalBugs) ext")
                    habitMetric("Clean O(__)", pct: summary.cleanComplexityRate,
                                detail: "\(summary.complexityClean)/\(summary.complexityLogged) reps")
                }

                let activeWeeks = summary.weekly.filter { $0.logged > 0 }
                if !activeWeeks.isEmpty {
                    Divider().opacity(0.45)
                    HStack(spacing: 10) {
                        ForEach(activeWeeks) { wk in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(wk.weekStart.formatted(.dateTime.month(.abbreviated).day()))
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.secondaryText)
                                Text("Asserts \(wk.assertsRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—") · 0-hint \(wk.zeroHintRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")")
                                    .font(.system(size: 11).monospacedDigit())
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
                        }
                        Spacer()
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func habitMetric(_ title: String, pct: Double?, detail: String) -> some View {
        let color: Color = pct.map { $0 >= 0.75 ? .good : ($0 >= 0.45 ? .orange : .red) } ?? .secondaryText
        return VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.secondaryText)
            Text(pct.map { "\(Int(($0 * 100).rounded()))%" } ?? "—")
                .font(.system(size: 20, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(color)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
    }
}

private struct DismissSprintTileKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var dismissSprintTile: () -> Void {
        get { self[DismissSprintTileKey.self] }
        set { self[DismissSprintTileKey.self] = newValue }
    }
}

/// Menu-like rows in the sprint tile popover; closes the popover after the action runs.
private struct SprintActionStyle: ButtonStyle {
    @Environment(\.dismissSprintTile) private var dismiss

    func makeBody(configuration: Configuration) -> some View {
        SprintActionRow(configuration: configuration, dismiss: dismiss)
    }

    private struct SprintActionRow: View {
        let configuration: ButtonStyleConfiguration
        let dismiss: () -> Void
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.system(size: 12.5))
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.06 : 0))))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .onChange(of: configuration.isPressed) { _, pressed in
                    if !pressed { DispatchQueue.main.async { dismiss() } }
                }
        }
    }
}
