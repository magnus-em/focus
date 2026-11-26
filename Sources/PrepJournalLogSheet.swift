import AppKit
import FocusCore
import SwiftUI

/// Multi-problem freeform session journal logger.
/// Lets the user dump natural notes about one or more problems ("spent almost 3 hours on heaters
/// and course schedule trying new approaches..."), parses them into editable structured rep cards
/// via AI (Grok -> Apple Intelligence -> local rules), and saves all confirmed reps in one click.
struct PrepJournalLogSheet: View {
    @ObservedObject var store: PrepStore
    var initialText: String = ""
    var autoParseOnAppear: Bool = false

    @Environment(\.dismiss) private var dismiss
    @State private var journalText: String
    @State private var isParsing = false
    @State private var parseSource: PrepNoteParser.Source? = nil
    @State private var drafts: [EntryDraft] = []
    @State private var error: String? = nil

    struct EntryDraft: Identifiable {
        let id = UUID()
        var matchedItem: PrepItem?
        var title: String
        var track: ProblemDomain
        var mode: PrepRepMode
        var rating: Confidence?
        var minutes: Int
        var timed: Bool
        var hintLevel: Int
        var aiAssisted: Bool
        var failureMode: PrepFailureMode?
        var assertsFirst: Bool?
        var statedComplexity: Bool?
        var selfCaughtBugs: Int?
        var externalBugs: Int?
        var approaches: [String]
        var takeaway: String
        var notes: String
        var showDetails = false
        var redo: PrepRedoSoon? = nil

        var canSave: Bool {
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && rating != nil
        }

        var effectiveSeconds: Double? {
            timed ? Double(max(1, minutes) * 60) : nil
        }
    }

    init(store: PrepStore, initialText: String = "", autoParseOnAppear: Bool = false) {
        self.store = store
        self.initialText = initialText
        self.autoParseOnAppear = autoParseOnAppear
        _journalText = State(initialValue: initialText)
    }

    private var canSaveAll: Bool {
        !drafts.isEmpty && drafts.allSatisfy(\.canSave)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            journalInputBox

            if isParsing {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Parsing your session into structured reps…")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                }
                .padding(.vertical, 6)
            }

            if !drafts.isEmpty {
                HStack(spacing: 8) {
                    Text("\(drafts.count) \(drafts.count == 1 ? "problem" : "problems") ready to log")
                        .font(.system(size: 13, weight: .semibold))
                    if let parseSource {
                        Text("· parsed via \(parseSource.rawValue)")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    Button {
                        addBlankDraft()
                    } label: {
                        Label("Add problem", systemImage: "plus")
                            .font(.system(size: 11.5, weight: .medium))
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plainHit)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach($drafts) { $draft in
                            JournalDraftCard(
                                store: store,
                                draft: $draft,
                                onRemove: { drafts.removeAll { $0.id == draft.id } }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 410)
            } else if !isParsing {
                emptyHintCard
            }

            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }

            footer
        }
        .padding(22)
        .frame(width: 660)
        .onAppear {
            if autoParseOnAppear && !journalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && drafts.isEmpty {
                parse()
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Log prep thoughts")
                    .font(.system(size: 19, weight: .semibold))
                Text("Type freely about one or multiple problems — approaches tried, visual sketching, bugs, time spent. AI fills the structured fields and you tweak anything with buttons.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }

    private var journalInputBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $journalText)
                    .font(.system(size: 13.5))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 96, maxHeight: 150)
                    .padding(10)
                if journalText.isEmpty {
                    Text("e.g. Spent almost 3 hours on Heaters and Course Schedule trying new approaches. For Course Schedule I figured out 3-state DFS instead of Kahn's and used my iPad to visualize graphs — feels solid. Heaters was shaky on binary search boundary cases.")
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
                Text(Coach.client != nil ? "Uses Grok fast · falls back offline" : "Local parser (turn on Cloud AI in Settings for richer extraction)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Button {
                    parse()
                } label: {
                    HStack(spacing: 5) {
                        if isParsing {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "sparkles").font(.system(size: 11.5, weight: .semibold))
                        }
                        Text(drafts.isEmpty ? "Parse with AI" : "Re-parse")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .foregroundStyle(.white)
                    .background(Capsule().fill(Color.accentColor))
                }
                .buttonStyle(.plainHit)
                .disabled(isParsing || journalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut("p", modifiers: [.command, .shift])
            }
        }
    }

    private var emptyHintCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 14))
                .foregroundStyle(Color.accentColor)
            Text("Deep explorations (trying new approaches, sketching on iPad) won't penalize your timed interview pace — they log your full study time and schedule a clean cold check-in.")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.035)))
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
            Spacer()
            if drafts.isEmpty {
                Button("Parse with AI") { parse() }
                    .disabled(isParsing || journalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            } else {
                if !canSaveAll {
                    Text("Pick Got it / Shaky / Struggled on each card")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.orange)
                }
                Button("Save \(drafts.count == 1 ? "rep" : "\(drafts.count) reps")") { saveAll() }
                    .disabled(!canSaveAll)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .controlSize(.large)
    }

    private func parse() {
        let trimmed = journalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isParsing else { return }
        isParsing = true
        error = nil
        Task { @MainActor in
            let result = await store.parseSessionJournal(text: trimmed)
            isParsing = false
            parseSource = result.source
            drafts = result.entries.map { entry in
                let matched = entry.matchedItemID.flatMap { store.item(for: $0) }
                let mins = entry.parsed.minutes
                return EntryDraft(
                    matchedItem: matched,
                    title: matched?.title ?? entry.problemTitle,
                    track: matched?.track ?? entry.track,
                    mode: entry.parsed.mode ?? .timed,
                    rating: entry.parsed.rating,
                    minutes: mins ?? matched?.targetMinutes ?? 30,
                    timed: mins != nil,
                    hintLevel: entry.parsed.hintLevel ?? 0,
                    aiAssisted: entry.parsed.aiAssisted ?? false,
                    failureMode: entry.parsed.failureMode,
                    assertsFirst: entry.parsed.assertsFirst,
                    statedComplexity: entry.parsed.statedComplexity,
                    selfCaughtBugs: entry.parsed.selfCaughtBugs,
                    externalBugs: entry.parsed.externalBugs,
                    approaches: entry.parsed.approaches,
                    takeaway: entry.parsed.takeaway ?? "",
                    notes: entry.notes,
                    redo: entry.parsed.redo
                )
            }
            if drafts.isEmpty {
                error = "Couldn't find a problem in that note — try naming the problem or add one manually."
            }
        }
    }

    private func addBlankDraft() {
        drafts.append(EntryDraft(
            matchedItem: nil,
            title: "",
            track: .swe,
            mode: .timed,
            rating: nil,
            minutes: 25,
            timed: true,
            hintLevel: 0,
            aiAssisted: false,
            failureMode: nil,
            assertsFirst: nil,
            statedComplexity: nil,
            selfCaughtBugs: nil,
            externalBugs: nil,
            approaches: [],
            takeaway: "",
            notes: "",
            showDetails: false
        ))
    }

    private func saveAll() {
        guard canSaveAll else { return }
        let now = Date()
        var failed = false
        for (idx, draft) in drafts.enumerated() {
            guard let rating = draft.rating else { continue }
            let item: PrepItem
            if let matched = draft.matchedItem {
                item = matched
            } else {
                let format: PrepFormat = draft.track == .swe ? .algorithm : (draft.track == .quant ? .probability : .mlCoding)
                item = store.addCustomItem(
                    title: draft.title,
                    track: draft.track,
                    format: format,
                    topic: draft.track.categories.first ?? "",
                    difficulty: .medium,
                    targetMinutes: PrepTargets.minutes(track: draft.track, format: format, difficulty: .medium),
                    url: "",
                    prompt: ""
                )
            }
            // Space timestamps by 1s so multiple reps saved together preserve clean ordering.
            let at = now.addingTimeInterval(Double(idx))
            let ok = store.logRep(
                item: item,
                rating: rating,
                seconds: draft.effectiveSeconds,
                usedHelp: draft.hintLevel > 0,
                failureMode: draft.failureMode,
                notes: draft.notes,
                at: at,
                assertsFirst: draft.assertsFirst,
                hintLevel: draft.hintLevel,
                selfCaughtBugs: draft.selfCaughtBugs,
                externalBugs: draft.externalBugs,
                statedComplexity: draft.statedComplexity,
                fromBlank: draft.mode == .timed,
                aiAssisted: draft.aiAssisted,
                aiWindowSeconds: draft.aiAssisted ? 60 : 0,
                mode: draft.mode,
                approaches: draft.approaches,
                takeaway: draft.takeaway.isEmpty ? nil : draft.takeaway,
                redo: draft.redo
            )
            if !ok { failed = true }
        }
        if failed {
            error = "One or more reps couldn't be saved — try again."
        } else {
            dismiss()
        }
    }
}

// MARK: - Individual Draft Card

private struct JournalDraftCard: View {
    @ObservedObject var store: PrepStore
    @Binding var draft: PrepJournalLogSheet.EntryDraft
    let onRemove: () -> Void

    @State private var showPicker = false
    @State private var pickerQuery = ""
    @State private var showTimeEditor = false
    @State private var newApproach = ""

    private static let ratings: [(Confidence, String)] = [
        (.solid, "Got it"),
        (.shaky, "Shaky"),
        (.struggled, "Struggled"),
    ]

    private static let hintLabels: [(Int, String)] = [
        (0, "Cold"),
        (1, "Nudge"),
        (2, "Approach"),
        (3, "Solution"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Top bar: matched problem + swap + remove
            HStack(spacing: 8) {
                Circle().fill(draft.track.color).frame(width: 8, height: 8)
                if let item = draft.matchedItem {
                    Text(item.displayTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(item.difficulty.rawValue)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(item.difficulty.color)
                    if !item.topic.isEmpty {
                        Text("· \(item.topic)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                    }
                } else {
                    TextField("Problem title", text: $draft.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold))
                    Text("New custom")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.orange.opacity(0.14)))
                        .foregroundStyle(.orange)
                }
                Spacer(minLength: 4)
                Button("Match") { showPicker.toggle() }
                    .buttonStyle(.plainHit)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
                    .popover(isPresented: $showPicker, arrowEdge: .bottom) { catalogPicker }
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                        .iconTarget(24)
                }
                .buttonStyle(.plainHit)
                .accessibilityLabel("Remove problem")
            }

            // Easy buttons row: Rating + Mode + Time + Hint + AI
            HStack(spacing: 6) {
                ForEach(Self.ratings, id: \.0) { r, label in
                    let on = draft.rating == r
                    Button { draft.rating = r } label: {
                        Text(label)
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .foregroundStyle(on ? r.color : Color.secondaryText)
                            .background(Capsule().fill(on ? r.color.opacity(0.18) : Color.primary.opacity(0.05)))
                            .overlay(Capsule().strokeBorder(on ? r.color.opacity(0.75) : (draft.rating == nil ? Color.orange.opacity(0.4) : .clear), lineWidth: 1))
                    }
                    .buttonStyle(.plainHit)
                }

                Divider().frame(height: 18).opacity(0.5)

                Button {
                    draft.mode = draft.mode == .timed ? .explore : .timed
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: draft.mode == .explore ? "lightbulb.fill" : "stopwatch")
                            .font(.system(size: 10.5))
                        Text(draft.mode.rawValue)
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .foregroundStyle(draft.mode == .explore ? Color.indigo : Color.secondaryText)
                    .background(Capsule().fill(draft.mode == .explore ? Color.indigo.opacity(0.15) : Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plainHit)
                .help("Timed = interview pace · Deep dive = exploring approaches without pace penalty")

                Button { showTimeEditor.toggle() } label: {
                    Text(draft.timed ? PrepClock.minutesLabel(Double(draft.minutes)) : "Untimed")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .foregroundStyle(draft.timed ? Color.primary : Color.secondaryText)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)
                .popover(isPresented: $showTimeEditor, arrowEdge: .bottom) { timeEditor }

                Menu {
                    ForEach(Self.hintLabels, id: \.0) { level, title in
                        Button(level == draft.hintLevel ? "✓ \(title)" : title) {
                            draft.hintLevel = level
                        }
                    }
                } label: {
                    let lbl = Self.hintLabels.first { $0.0 == draft.hintLevel }?.1 ?? "Cold"
                    Text(lbl)
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .foregroundStyle(draft.hintLevel > 0 ? Color.orange : Color.secondaryText)
                        .background(Capsule().fill(draft.hintLevel > 0 ? Color.orange.opacity(0.14) : Color.primary.opacity(0.05)))
                }
                .menuStyle(.button)
                .buttonStyle(.plainHit)
                .menuIndicator(.hidden)

                Button { draft.aiAssisted.toggle() } label: {
                    Text(draft.aiAssisted ? "AI used" : "No AI")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .foregroundStyle(draft.aiAssisted ? Color.orange : Color.secondaryText)
                        .background(Capsule().fill(draft.aiAssisted ? Color.orange.opacity(0.16) : Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plainHit)

                Spacer(minLength: 2)

                Button { draft.showDetails.toggle() } label: {
                    Image(systemName: draft.showDetails ? "chevron.up" : "slider.horizontal.3")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .iconTarget(26)
                }
                .buttonStyle(.plainHit)
                .help("Edit extracted approaches, slowdown, and habits")
            }

            // Extracted structured chips (approaches, slowdown, habits)
            if hasExtractedChips {
                FlowLayout(spacing: 6) {
                    ForEach(draft.approaches, id: \.self) { app in
                        HStack(spacing: 4) {
                            Text(app).font(.system(size: 11, weight: .medium))
                            Button { draft.approaches.removeAll { $0 == app } } label: {
                                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
                            }
                            .buttonStyle(.plainHit)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .foregroundStyle(draft.track.color)
                        .background(Capsule().fill(draft.track.color.opacity(0.13)))
                    }
                    if let fm = draft.failureMode {
                        removableChip("Slowdown: \(fm.rawValue)", color: .orange) { draft.failureMode = nil }
                    }
                    if let a = draft.assertsFirst {
                        removableChip(a ? "Asserts first ✓" : "Skipped asserts", color: a ? Color.good : .orange) { draft.assertsFirst = nil }
                    }
                    if let c = draft.statedComplexity {
                        removableChip(c ? "Complexity O(__) ✓" : "Complexity rough", color: c ? Color.good : .orange) { draft.statedComplexity = nil }
                    }
                    if let b = draft.selfCaughtBugs, b > 0 {
                        removableChip("\(b) self-caught bug\(b == 1 ? "" : "s")", color: Color.good) { draft.selfCaughtBugs = nil }
                    }
                    if let b = draft.externalBugs, b > 0 {
                        removableChip("\(b) external bug\(b == 1 ? "" : "s")", color: .orange) { draft.externalBugs = nil }
                    }
                }
            }

            if let redo = draft.redo {
                HStack(spacing: 6) {
                    removableChip("↻ Do it again: \(redo.rawValue.lowercased())", color: .accentColor) { draft.redo = nil }
                }
            }

            if !draft.takeaway.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "lightbulb").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    TextField("Takeaway", text: $draft.takeaway)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.04)))
            }

            TextField("Notes for this problem", text: $draft.notes, axis: .vertical)
                .lineLimit(1...3)
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
                .textFieldStyle(.plain)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.03)))

            if draft.showDetails {
                detailsDrawer
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75))
    }

    private var hasExtractedChips: Bool {
        !draft.approaches.isEmpty || draft.failureMode != nil || draft.assertsFirst != nil
            || draft.statedComplexity != nil || (draft.selfCaughtBugs ?? 0) > 0 || (draft.externalBugs ?? 0) > 0
    }

    private func removableChip(_ text: String, color: Color, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.system(size: 11, weight: .medium))
            Button(action: onRemove) {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold))
            }
            .buttonStyle(.plainHit)
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .foregroundStyle(color)
        .background(Capsule().fill(color.opacity(0.13)))
    }

    private var detailsDrawer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.5)
            HStack(spacing: 6) {
                TextField("Add approach (e.g. 3-state DFS)", text: $newApproach)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .onSubmit { addApproach() }
                Button("Add") { addApproach() }
                    .controlSize(.small)
                    .disabled(newApproach.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            FlowLayout(spacing: 5) {
                ForEach(PrepFailureMode.allCases) { fm in
                    let on = draft.failureMode == fm
                    Button { draft.failureMode = on ? nil : fm } label: {
                        Text(fm.rawValue)
                            .font(.system(size: 11, weight: .medium))
                            .padding(.horizontal, 8).frame(height: 24)
                            .foregroundStyle(on ? Color.orange : Color.secondaryText)
                            .background(Capsule().fill(on ? Color.orange.opacity(0.16) : Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plainHit)
                }
            }
            HStack(spacing: 12) {
                triToggle("Asserts first", value: $draft.assertsFirst)
                triToggle("Complexity O(__)", value: $draft.statedComplexity)
                Spacer()
            }
        }
        .padding(.top, 2)
    }

    private func triToggle(_ label: String, value: Binding<Bool?>) -> some View {
        let state = value.wrappedValue
        return Button {
            switch state {
            case nil: value.wrappedValue = true
            case true: value.wrappedValue = false
            case false: value.wrappedValue = nil
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: state == true ? "checkmark.circle.fill" : (state == false ? "xmark.circle.fill" : "circle"))
                    .font(.system(size: 11))
                Text(label).font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(state == true ? Color.good : (state == false ? Color.orange : Color.secondaryText))
            .padding(.horizontal, 8).frame(height: 24)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
        }
        .buttonStyle(.plainHit)
    }

    private func addApproach() {
        let clean = newApproach.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if !draft.approaches.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            draft.approaches.append(clean)
        }
        newApproach = ""
    }

    private var timeEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Stepper("\(draft.minutes) min", value: $draft.minutes, in: 1...480, step: 5)
                    .fixedSize()
                    .onChange(of: draft.minutes) { _, _ in draft.timed = true }
                Spacer()
                Button(draft.timed ? "Untimed" : "Timed") { draft.timed.toggle() }
                    .controlSize(.small)
            }
            HStack(spacing: 5) {
                ForEach([15, 25, 45, 60, 90, 120], id: \.self) { preset in
                    Button(PrepClock.minutesLabel(Double(preset))) {
                        draft.minutes = preset
                        draft.timed = true
                    }
                    .controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(width: 290)
    }

    private var catalogPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Search catalog by title or #", text: $pickerQuery)
                .textFieldStyle(.roundedBorder)
            let q = pickerQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matches: [PrepItem] = {
                if q.isEmpty {
                    return PrepNoteParser.shortlistCandidates(in: draft.title + " " + draft.notes, catalog: store.catalog, limit: 10)
                }
                return Array(store.catalog.filter {
                    $0.title.lowercased().contains(q) || ($0.lcNumber.map(String.init) == q)
                }.prefix(12))
            }()
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(matches) { item in
                        Button {
                            draft.matchedItem = item
                            draft.title = item.title
                            draft.track = item.track
                            showPicker = false
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(item.track.color).frame(width: 7, height: 7)
                                Text(item.displayTitle).font(.system(size: 12.5)).lineLimit(1)
                                Spacer()
                                Text(item.topic).font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                            }
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04)))
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }
            .frame(height: 180)
        }
        .padding(12)
        .frame(width: 340)
    }
}
