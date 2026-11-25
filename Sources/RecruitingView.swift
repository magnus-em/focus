import AppKit
import FocusCore
import SwiftUI

/// Recruiting Command Center — Goal #1 workspace.
/// Reconciles passive application confirmations (`RecruitingEvidence`), calendar OA/interviews,
/// and manual targets into a low-friction pipeline + "Apply Next" launchpad.
struct RecruitingView: View {
    @ObservedObject private var store = RecruitingStore.shared
    @ObservedObject var timerManager: TimerManager
    var openPrep: () -> Void
    var openAsk: (String, String?) -> Void

    enum Filter: String, CaseIterable, Identifiable {
        case active = "Active"
        case targets = "Targets"
        case applied = "Applied"
        case interviewing = "Interviewing"
        case stale = "Follow up"
        case all = "All"
        var id: String { rawValue }
    }

    @State private var filter: Filter = .active
    @State private var trackFilter: ProblemDomain? = nil
    @State private var query = ""
    @State private var editingEntry: RecruitingPipeline.Entry? = nil
    @State private var addingNew = false

    private var filteredEntries: [RecruitingPipeline.Entry] {
        let now = Date()
        let staleCutoff = now.addingTimeInterval(-14 * 86400)
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.entries
            .filter { e in
                switch filter {
                case .active: return e.stage.isActive
                case .targets: return e.stage == .target
                case .applied: return e.stage == .applied
                case .interviewing: return e.stage.isInterviewStage
                case .stale: return e.stage == .applied && (e.appliedAt ?? e.updatedAt) < staleCutoff
                case .all: return true
                }
            }
            .filter { trackFilter == nil || $0.track == trackFilter }
            .filter { q.isEmpty || $0.company.lowercased().contains(q) || $0.role.lowercased().contains(q) || $0.notes.lowercased().contains(q) }
            .sorted { a, b in
                if a.stage.isInterviewStage != b.stage.isInterviewStage { return a.stage.isInterviewStage }
                if let da = a.nextDate, let db = b.nextDate, da != db { return da < db }
                if (a.nextDate != nil) != (b.nextDate != nil) { return a.nextDate != nil }
                return a.updatedAt > b.updatedAt
            }
    }

    private var applyNextTargets: [RecruitingPipeline.Entry] {
        store.entries.filter { $0.stage == .target }.sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerBar
                kpiStrip
                if !store.pendingInvites.isEmpty {
                    detectedInvitesBanner
                }
                if !store.stats.upcomingInterviews.isEmpty {
                    upcomingBanner
                }
                if !applyNextTargets.isEmpty {
                    applyNextCard
                }
                pipelineCard
            }
            .padding(28)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .onAppear {
            store.reconcile()
            FocusActivityTracker.shared.set(.init(
                category: "Recruiting", title: "Recruiting Pipeline",
                summary: "Managing applications and interviews", source: "in-app:recruiting"
            ))
        }
        .onDisappear {
            FocusActivityTracker.shared.clear(source: "in-app:recruiting")
        }
        .sheet(isPresented: $addingNew) {
            RecruitingEntrySheet(entry: nil) { company, role, track, stage, url, nextDate, nextAction, referral, notes in
                store.addEntry(company: company, role: role, track: track, stage: stage, url: url,
                               nextDate: nextDate, nextAction: nextAction, referral: referral, notes: notes)
            }
        }
        .sheet(item: $editingEntry) { existing in
            RecruitingEntrySheet(entry: existing) { company, role, track, stage, url, nextDate, nextAction, referral, notes in
                var copy = existing
                copy.company = company; copy.role = role; copy.track = track; copy.stage = stage
                copy.url = url; copy.nextDate = nextDate; copy.nextAction = nextAction
                copy.referral = referral; copy.notes = notes
                store.updateEntry(copy)
            } onDelete: {
                store.deleteEntry(id: existing.id)
            }
        }
    }

    // MARK: - Header & KPIs

    private var headerBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Recruiting")
                    .font(.system(size: 26, weight: .semibold))
                Text("Auto-populated from application confirmations on screen and calendar invites. Upcoming interviews automatically tilt Interview Prep.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer()
            Button {
                timerManager.switchTo("Recruiting")
            } label: {
                Label("Start Recruiting", systemImage: "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(categoryColor("Recruiting")))
            }
            .buttonStyle(.plainHit)

            Button { addingNew = true } label: {
                Label("Add company", systemImage: "plus")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.07)))
            }
            .buttonStyle(.plainHit)
        }
    }

    private var kpiStrip: some View {
        HStack(spacing: 12) {
            kpiCard("Applied this week", value: "\(store.stats.appliedThisWeek)", accent: categoryColor("Recruiting"))
            kpiCard("Interviewing", value: "\(store.stats.interviewing)", accent: store.stats.interviewing > 0 ? Color.good : Color.secondaryText)
            kpiCard("In pipeline", value: "\(store.stats.applied)", accent: .primary)
            kpiCard("Target queue", value: "\(store.stats.targets)", accent: Color.secondaryText)
            kpiCard("Need follow-up", value: "\(store.stats.staleCount)", accent: store.stats.staleCount > 0 ? Color.orange : Color.secondaryText)
        }
    }

    private func kpiCard(_ label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 22, weight: .semibold).monospacedDigit())
                .foregroundStyle(accent)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.background.secondary))
    }

    // MARK: - Detected Interview Invites (from screen OCR / Gmail)

    private var detectedInvitesBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Detected interview invites", systemImage: "envelope.badge")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Text("From screen text · 1-click sync")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
            }
            ForEach(store.pendingInvites.prefix(4)) { invite in
                let key = RecruitingPipeline.companyKey(invite.company)
                let isExisting = store.entries.contains {
                    !$0.companyKey.isEmpty && ($0.companyKey == key || $0.companyKey.contains(key) || key.contains($0.companyKey))
                }
                HStack(spacing: 12) {
                    Circle().fill(invite.track.color).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(invite.company)
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(invite.stage.rawValue)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                        }
                        Text(invite.summary)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        store.acceptInvite(invite)
                    } label: {
                        Text(isExisting ? "Update stage" : "Add to pipeline")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    .buttonStyle(.plainHit)
                    Button {
                        store.dismissInvite(invite)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.secondaryText)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Dismiss detected invite")
                }
                .padding(.vertical, 3)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.background.secondary)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1))
        )
    }

    // MARK: - Upcoming Interviews Banner

    private var upcomingBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Upcoming OAs & interviews", systemImage: "calendar.badge.clock")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { openPrep() } label: {
                    Text("Open Interview Prep →")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(categoryColor("Recruiting"))
                }
                .buttonStyle(.plainHit)
            }
            ForEach(store.stats.upcomingInterviews.prefix(4)) { entry in
                HStack(spacing: 12) {
                    Circle().fill(entry.track.color).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.company) — \(entry.stage.rawValue)")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(entry.nextAction.isEmpty ? entry.role : entry.nextAction)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    if let d = entry.nextDate {
                        Text(d.formatted(date: .abbreviated, time: .shortened))
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(Color.orange)
                    }
                    Button {
                        openAsk("Build a focused prep plan for my \(entry.company) \(entry.stage.rawValue) (\(entry.track.rawValue)) based on my weak prep topics and recent sessions.",
                                "Upcoming interview: \(entry.company) \(entry.role) on \(entry.nextDate?.formatted() ?? "soon")")
                    } label: {
                        Text("Prep plan")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plainHit)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.background.secondary)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.orange.opacity(0.35), lineWidth: 1))
        )
    }

    // MARK: - Apply Next Launchpad

    private var applyNextCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Apply next")
                        .font(.system(size: 15, weight: .semibold))
                    Text("One click starts your Recruiting timer and opens the application page.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
            }
            ForEach(applyNextTargets.prefix(5)) { target in
                HStack(spacing: 12) {
                    Text(target.track.rawValue)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(target.track.color)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(target.track.color.opacity(0.14)))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(target.company).font(.system(size: 13.5, weight: .semibold))
                        Text(target.role).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    if !target.referral.isEmpty {
                        Text("Ref: \(target.referral)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Button {
                        timerManager.switchTo("Recruiting")
                        if let u = URL(string: target.url), !target.url.isEmpty {
                            NSWorkspace.shared.open(u)
                        }
                    } label: {
                        Text(target.url.isEmpty ? "Start block" : "Apply now")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(categoryColor("Recruiting")))
                    }
                    .buttonStyle(.plainHit)

                    Button {
                        store.setStage(id: target.id, stage: .applied)
                    } label: {
                        Text("Mark applied")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plainHit)
                }
                .padding(.vertical, 4)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: - Full Pipeline

    private var pipelineCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ForEach(Filter.allCases) { f in
                    Button { filter = f } label: {
                        Text(f.rawValue)
                            .font(.system(size: 12, weight: filter == f ? .semibold : .medium))
                            .foregroundStyle(filter == f ? Color.primary : Color.secondaryText)
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                            .background(Capsule().fill(filter == f ? Color.primary.opacity(0.11) : Color.clear))
                    }
                    .buttonStyle(.plainHit)
                }
                Spacer()
                Picker("Track", selection: $trackFilter) {
                    Text("All tracks").tag(ProblemDomain?.none)
                    ForEach(ProblemDomain.allCases, id: \.self) { t in
                        Text(t.rawValue).tag(ProblemDomain?.some(t))
                    }
                }
                .labelsHidden()
                .frame(width: 110)

                TextField("Search companies…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
            }

            if filteredEntries.isEmpty {
                VStack(spacing: 8) {
                    Text(store.entries.isEmpty ? "No applications logged yet" : "No companies match this filter")
                        .font(.system(size: 14, weight: .medium))
                    Text("Add target firms to your Apply Next queue, or submit an application in Chrome — Focus detects Greenhouse, Lever, Workday, Ashby, and confirmation emails automatically.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 460)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                VStack(spacing: 0) {
                    ForEach(filteredEntries) { entry in
                        pipelineRow(entry)
                        if entry.id != filteredEntries.last?.id { Divider().opacity(0.4) }
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func pipelineRow(_ entry: RecruitingPipeline.Entry) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.company)
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(entry.track.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(entry.track.color)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(entry.track.color.opacity(0.13)))
                    if entry.source != .manual {
                        Text(entry.source == .calendar ? "Calendar" : "Auto-detected")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.secondaryText)
                    }
                }
                HStack(spacing: 8) {
                    Text(entry.role)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                    if let d = entry.appliedAt {
                        Text("· Applied \(d.formatted(date: .abbreviated, time: .omitted))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.secondaryText)
                    }
                    if let next = entry.nextDate {
                        Text("· Next \(next.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Color.orange)
                    }
                }
            }
            Spacer()
            Menu {
                ForEach(RecruitingPipeline.Stage.allCases) { stage in
                    Button {
                        store.setStage(id: entry.id, stage: stage)
                    } label: {
                        if stage == entry.stage {
                            Label(stage.rawValue, systemImage: "checkmark")
                        } else {
                            Text(stage.rawValue)
                        }
                    }
                }
            } label: {
                Text(entry.stage.rawValue)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(stageColor(entry.stage))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(stageColor(entry.stage).opacity(0.14)))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if let u = URL(string: entry.url), !entry.url.isEmpty {
                Button { NSWorkspace.shared.open(u) } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                        .iconTarget(30, height: 30)
                }
                .buttonStyle(.plainHit)
                .help("Open careers link")
            }

            Button { editingEntry = entry } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .iconTarget(30, height: 30)
            }
            .buttonStyle(.plainHit)
            .help("Edit details")
        }
        .padding(.vertical, 10)
    }

    private func stageColor(_ s: RecruitingPipeline.Stage) -> Color {
        switch s {
        case .target: Color.secondaryText
        case .applied: .blue
        case .oa, .phone, .onsite: .orange
        case .offer: Color.good
        case .rejected, .withdrawn: .secondary
        }
    }
}

private struct RecruitingEntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    let entry: RecruitingPipeline.Entry?
    let onSave: (String, String, ProblemDomain, RecruitingPipeline.Stage, String, Date?, String, String, String) -> Void
    var onDelete: (() -> Void)? = nil

    @State private var company = ""
    @State private var role = "SWE / Quant Intern"
    @State private var track: ProblemDomain = .swe
    @State private var stage: RecruitingPipeline.Stage = .target
    @State private var url = ""
    @State private var hasNextDate = false
    @State private var nextDate = Date().addingTimeInterval(3 * 86400)
    @State private var nextAction = ""
    @State private var referral = ""
    @State private var notes = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(entry == nil ? "Add company" : "Edit \(entry!.company)")
                .font(.system(size: 18, weight: .semibold))
            Form {
                TextField("Company", text: $company)
                TextField("Role", text: $role)
                Picker("Track", selection: $track) {
                    ForEach(ProblemDomain.allCases, id: \.self) { t in Text(t.rawValue).tag(t) }
                }
                Picker("Stage", selection: $stage) {
                    ForEach(RecruitingPipeline.Stage.allCases) { s in Text(s.rawValue).tag(s) }
                }
                TextField("Careers / portal URL", text: $url)
                TextField("Referral / contact", text: $referral)
                Toggle("Upcoming OA / interview date", isOn: $hasNextDate)
                if hasNextDate {
                    DatePicker("Date", selection: $nextDate)
                    TextField("Next step (e.g. OA deadline, Phone screen)", text: $nextAction)
                }
                TextField("Notes", text: $notes, axis: .vertical).lineLimit(3...6)
            }
            .formStyle(.grouped)

            HStack {
                if let onDelete {
                    Button("Delete", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    onSave(company, role, track, stage, url, hasNextDate ? nextDate : nil, nextAction, referral, notes)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460, height: 500)
        .onAppear {
            guard let e = entry else { return }
            company = e.company; role = e.role; track = e.track; stage = e.stage
            url = e.url; referral = e.referral; notes = e.notes; nextAction = e.nextAction
            if let d = e.nextDate { hasNextDate = true; nextDate = d }
        }
    }
}
