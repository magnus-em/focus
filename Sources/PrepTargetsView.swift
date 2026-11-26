import AppKit
import FocusCore
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Company Final Mode Banner (pinned on Interview Prep → Today)

struct CompanyFinalBanner: View {
    @ObservedObject var store: PrepStore
    let list: PrepTargetList
    var openTargetsTab: () -> Void
    @State private var showChecklist = false

    private var progress: PrepTargetProgress {
        store.targetProgress(for: list)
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
                    Text("Bases cold: \(p.tier1BasesCold)/\(p.tier1Total) · 2nd-day verified: \(p.tier1SecondDayVerified)/\(p.tier1Total) · Follow-ups coded: \(p.tier1FollowUpsCoded)/\(p.tier1FollowUpsTotal)")
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Color.primary.opacity(0.85))
                    Text("\(p.paceLine) — \(p.phase.guidance)")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button {
                    showChecklist.toggle()
                } label: {
                    Label("Pre-flight rules", systemImage: showChecklist ? "chevron.up" : "checklist")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plainHit)

                Button {
                    openTargetsTab()
                } label: {
                    Text("All \(list.items.count) targets")
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plainHit)

                Button {
                    store.startMock(preset: .swe60)
                } label: {
                    Label("60m Final Mock", systemImage: "timer")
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
}

// MARK: - Targets Tab (Full Company Target List, Follow-ups & CSV Importer)

struct PrepTargetsTabView: View {
    @ObservedObject var store: PrepStore
    var startAndOpen: (PrepItem) -> Void
    var onLogItem: (PrepItem, Int?) -> Void
    var openAsk: (String, String?) -> Void

    @State private var selectedListID: String?
    @State private var showTier2 = true
    @State private var showGenericFollowUps = false
    @State private var addingFollowUpForItemID: String?
    @State private var newFollowUpText = ""
    @State private var showImportSheet = false
    @State private var importStatus: String?

    private var currentList: PrepTargetList? {
        if let id = selectedListID, let hit = store.targetLists.first(where: { $0.id == id }) { return hit }
        return store.activeTargetList ?? store.targetLists.first
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topBar
                if let list = currentList {
                    listHeaderCard(list)
                    tierSection(title: "Tier 1 — High Frequency", subtitle: "Ranked by interview frequency; click follow-up pills to advance Unreviewed → Can explain → Coded.", list: list, items: list.tier1Items)
                    DisclosureGroup(isExpanded: $showTier2) {
                        VStack(spacing: 8) {
                            ForEach(list.tier2Items) { target in
                                targetRow(target, in: list)
                            }
                        }
                        .padding(.top, 8)
                    } label: {
                        HStack {
                            Text("Tier 2 — Concept Coverage (\(list.tier2Items.count))")
                                .font(.system(size: 14, weight: .semibold))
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

    private func tierSection(title: String, subtitle: String, list: PrepTargetList, items: [PrepTargetItem]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
            ForEach(items) { target in
                targetRow(target, in: list)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func targetRow(_ target: PrepTargetItem, in list: PrepTargetList) -> some View {
        let catalogItem = store.item(for: target.itemID)
        let state = store.reviewStates[target.itemID]
        let statusInfo = displayStatus(target: target, state: state)
        let todayRep = store.todayReps.first(where: { $0.itemID == target.itemID })
        let detectedToday = store.todayDetectedActivity.first(where: { $0.item.id == target.itemID })
        let lastRep = store.history(of: target.itemID).first(where: { !$0.unrated })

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
                        if let todayRep {
                            let mins = todayRep.seconds.map { " · \(PrepClock.minutesLabel($0 / 60))" } ?? ""
                            Label("Logged today (\(todayRep.rating.rawValue)\(mins))", systemImage: "checkmark.circle.fill")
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
                        if let lastRep {
                            let mins = lastRep.seconds.map { " · \(PrepClock.minutesLabel($0 / 60))" } ?? ""
                            let modeStr = lastRep.mode == .explore ? " · Deep dive" : ""
                            Text("Last logged \(lastRep.date.formatted(.dateTime.month(.abbreviated).day())): \(lastRep.rating.rawValue)\(modeStr)\(mins)")
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        } else if !target.alreadyAsked {
                            Text("No logged reps in Focus yet")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    if !target.notes.isEmpty {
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

                            Text(fu.prompt)
                                .font(.system(size: 12))
                                .foregroundStyle(fu.status == .coded ? Color.secondaryText : .primary)
                                .strikethrough(fu.status == .coded, color: .secondary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer(minLength: 4)

                            if let item = catalogItem, fu.status != .coded {
                                Button {
                                    store.startFollowUp(item: item, followUp: fu, targetMinutes: 20)
                                    if item.supportsVSCode { store.openInVSCode(for: item, fresh: false) }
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

    private func displayStatus(target: PrepTargetItem, state: PrepScheduler.ReviewState?) -> (text: String, color: Color) {
        if target.alreadyAsked { return ("Asked in screen", Color.secondaryText) }
        if let state {
            switch state.mastery {
            case .mastered: return ("Mastered", Color.good)
            case .solid: return (state.hasDistinctDayCleanRedo ? "Clean" : "Solid (1 day)", Color.good)
            case .learning: return ("Learning", Color.accentColor)
            case .shaky: return ("Needs redo", Color.orange)
            case .untouched: break
            }
        }
        switch target.seedStatus {
        case .redo: return ("REDO", Color.orange)
        case .attempted: return ("Coded w/ help", Color.orange)
        case .notDone: return ("New", Color.accentColor)
        case .done: return ("Base done", Color.good)
        case .asked: return ("Asked in screen", Color.secondaryText)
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
