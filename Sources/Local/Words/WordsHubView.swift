#if FOCUS_LOCAL
import SwiftUI

struct WordsHubView: View {
    @ObservedObject var store = WordsStore.shared
    @State private var showImport = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 14)

            Divider().opacity(0.5)

            switch store.mode {
            case .library:
                WordsLibraryPane(store: store)
            case .practice:
                WordsPracticePane(store: store)
            case .talk:
                WordsTalkPane(store: store)
            }
        }
        .onAppear { store.reload() }
        .sheet(isPresented: $showImport) {
            WordsImportSheet(store: store, isPresented: $showImport)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("Words")
                        .font(.system(size: 24, weight: .semibold))
                    Text("Local only")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                        .help("Compiled only into your personal Focus build; excluded from public releases.")
                }
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .monospacedDigit()
            }

            Spacer(minLength: 12)

            modePicker

            Button {
                showImport = true
            } label: {
                Label("Import", systemImage: "square.and.arrow.down")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.secondary.opacity(0.11))
                    )
            }
            .buttonStyle(.plainHit)
            .help("Bulk import words from a pasted list")
        }
    }

    private var subtitle: String {
        let total = store.words.count
        let due = store.dueWords.count
        let active = store.masteredCount
        if total == 0 {
            return "Active vocabulary trainer — move words from recognition into speech."
        }
        return "\(total) saved · \(due) due for practice · \(active) active"
    }

    private var modePicker: some View {
        HStack(spacing: 3) {
            ForEach(WordsStore.Mode.allCases) { mode in
                let selected = store.mode == mode
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if mode != .practice { store.practiceFocusWordID = nil }
                        store.mode = mode
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: icon(for: mode))
                            .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        Text(mode.rawValue)
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        if mode == .practice && !store.dueWords.isEmpty {
                            Text("\(store.dueWords.count)")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(selected ? Color.accentColor : Color.secondaryText)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule().fill(selected ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.14))
                                )
                        }
                    }
                    .foregroundStyle(selected ? Color.primary : Color.secondaryText)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor))
                                .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plainHit)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.secondary.opacity(0.10))
        )
    }

    private func icon(for mode: WordsStore.Mode) -> String {
        switch mode {
        case .library: "text.book.closed"
        case .practice: "brain.head.profile"
        case .talk: "waveform"
        }
    }
}

// MARK: - Library pane

private struct WordsLibraryPane: View {
    @ObservedObject var store: WordsStore
    @State private var filter: LibraryFilter = .all

    private enum LibraryFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case focus = "Focus"
        case due = "Due"
        var id: String { rawValue }
    }

    private var visibleWords: [VocabWord] {
        let base = store.filtered
        switch filter {
        case .all: return base
        case .focus: return base.filter(\.practice.focus)
        case .due: return base.filter { $0.practice.isDue() }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            wordListColumn
                .frame(width: 286)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))

            Divider().opacity(0.5)

            if let word = store.selected {
                WordDetailPane(word: word, store: store)
            } else {
                emptyDetail
            }
        }
    }

    private var wordListColumn: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                searchAddField

                if let err = store.error {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let wotd = store.wordOfTheDay(), store.query.trimmingCharacters(in: .whitespaces).isEmpty {
                    wordOfTheDayCard(wotd)
                }

                filterStrip
            }
            .padding(14)

            Divider().opacity(0.45)

            if visibleWords.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Text(emptyListLabel)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                        .multilineTextAlignment(.center)
                    if !store.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            Task { await store.addCurrentQuery() }
                        } label: {
                            Label("Look up “\(store.query.trimmingCharacters(in: .whitespacesAndNewlines))”", systemImage: "plus.circle.fill")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    Spacer()
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(visibleWords) { word in
                            wordRow(word)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private var emptyListLabel: String {
        if !store.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Not in your list yet."
        }
        switch filter {
        case .all: return "No words saved yet.\nType a word above to look it up."
        case .focus: return "No Focus words starred yet.\nStar words you want to practice first."
        case .due: return "All caught up — no words due right now."
        }
    }

    private var searchAddField: some View {
        let trimmed = store.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let exactExists = store.words.contains { $0.term.caseInsensitiveCompare(trimmed) == .orderedSame }
        return HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.secondaryText)
            TextField("Search or add a word…", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .onSubmit { Task { await store.addCurrentQuery() } }

            if store.loading {
                ProgressView().controlSize(.small)
            } else if !trimmed.isEmpty {
                if !exactExists {
                    Button {
                        Task { await store.addCurrentQuery() }
                    } label: {
                        Text("Add")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor))
                    }
                    .buttonStyle(.plainHit)
                    .help("Look up and add “\(trimmed)”")
                }
                Button {
                    store.query = ""
                    store.error = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                .buttonStyle(.plainHit)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 34)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(.background.secondary)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func wordOfTheDayCard(_ word: VocabWord) -> some View {
        Button {
            store.selectedID = word.id
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Word of the day")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Spacer()
                    Button {
                        VocabPronunciation.shared.play(word: word)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .frame(width: 24, height: 24)
                    }
                    .buttonStyle(.plainHit)
                    .help("Pronounce \(word.term)")
                    .accessibilityLabel("Pronounce \(word.term)")
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(word.term)
                        .font(.system(size: 19, weight: .semibold, design: .serif))
                        .foregroundStyle(Color.primary)
                    if let pos = word.primaryPartOfSpeech {
                        Text(pos)
                            .font(.system(size: 11))
                            .italic()
                            .foregroundStyle(Color.secondaryText)
                    }
                }
                Text(word.primaryDefinition)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.background.secondary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        store.selectedID == word.id ? Color.accentColor.opacity(0.4) : Color.primary.opacity(0.06),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plainHit)
    }

    private var filterStrip: some View {
        HStack(spacing: 6) {
            ForEach(LibraryFilter.allCases) { f in
                let selected = filter == f
                let count: Int = switch f {
                case .all: store.words.count
                case .focus: store.focusCount
                case .due: store.dueWords.count
                }
                Button {
                    filter = f
                } label: {
                    HStack(spacing: 4) {
                        Text(f.rawValue)
                        Text("\(count)")
                            .monospacedDigit()
                            .foregroundStyle(selected ? Color.accentColor : Color.secondaryText)
                    }
                    .font(.system(size: 11, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        Capsule().fill(selected ? Color.accentColor.opacity(0.13) : Color.secondary.opacity(0.09))
                    )
                }
                .buttonStyle(.plainHit)
            }
            Spacer(minLength: 0)
        }
    }

    private func wordRow(_ word: VocabWord) -> some View {
        let selected = store.selected?.id == word.id
        return Button {
            store.selectedID = word.id
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(word.term)
                            .font(.system(size: 13.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        if word.practice.focus {
                            Image(systemName: "star.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.orange)
                        }
                    }
                    Text(word.primaryDefinition)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                VocabMasteryDots(mastery: word.practice.mastery, practiced: word.practice.reviews > 0 || word.practice.spontaneousUses > 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.accentColor.opacity(0.13))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plainHit)
        .contextMenu {
            Button("Practice “\(word.term)”") {
                store.open(mode: .practice, focusWordID: word.id)
            }
            Button(word.practice.focus ? "Remove from Focus" : "Star for Focus") {
                store.toggleFocus(id: word.id)
            }
            Divider()
            Button("Remove", role: .destructive) {
                store.delete(word)
            }
        }
    }

    private var emptyDetail: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.book.closed")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(Color.secondaryText)
            Text("Select a word")
                .font(.system(size: 16, weight: .semibold))
            Text("Look up new words on the left, or jump into Practice to turn recognition into active speech.")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Word Detail

private struct WordDetailPane: View {
    let word: VocabWord
    @ObservedObject var store: WordsStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroHeader
                masteryCard
                primaryDefinitionCard
                if word.definitions.count > 1 {
                    otherSensesCard
                }
                if !word.allSynonyms.isEmpty {
                    chipsCard(title: "Synonyms", items: word.allSynonyms, tint: Color.accentColor)
                }
                if !word.allAntonyms.isEmpty {
                    chipsCard(title: "Antonyms", items: word.allAntonyms, tint: .orange)
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
    }

    private var heroHeader: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text(word.term)
                    .font(.system(size: 40, weight: .semibold, design: .serif))
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    if let pos = word.primaryPartOfSpeech {
                        Text(pos)
                            .font(.system(size: 13, weight: .medium))
                            .italic()
                            .foregroundStyle(Color.secondaryText)
                    }
                    if let phonetic = word.phonetic, !phonetic.isEmpty {
                        Text(phonetic)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Button {
                        VocabPronunciation.shared.play(word: word)
                    } label: {
                        Label("Pronounce", systemImage: "speaker.wave.2.fill")
                            .labelStyle(.iconOnly)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.accentColor.opacity(0.12)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Listen to pronunciation")
                    .accessibilityLabel("Pronounce \(word.term)")
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 8) {
                Button {
                    store.toggleFocus(id: word.id)
                } label: {
                    Label(word.practice.focus ? "Focused" : "Focus", systemImage: word.practice.focus ? "star.fill" : "star")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(word.practice.focus ? .orange : Color.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(word.practice.focus ? Color.orange.opacity(0.14) : Color.secondary.opacity(0.10))
                        )
                }
                .buttonStyle(.plainHit)
                .help("Star words you understand but want to start using in speech")

                Button {
                    store.open(mode: .practice, focusWordID: word.id)
                } label: {
                    Label("Practice", systemImage: "brain.head.profile")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.accentColor)
                        )
                }
                .buttonStyle(.plainHit)
                .help("Run a retrieval drill starting with “\(word.term)”")

                Menu {
                    Button("Remove “\(word.term)”", role: .destructive) {
                        store.delete(word)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                        .frame(width: 36, height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Color.secondary.opacity(0.10))
                        )
                }
                .menuStyle(.button)
                .buttonStyle(.plainHit)
                .menuIndicator(.hidden)
                .help("More actions")
                .accessibilityLabel("More actions for \(word.term)")
            }
        }
    }

    private var masteryCard: some View {
        let practiced = word.practice.reviews > 0 || word.practice.spontaneousUses > 0
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                SectionTitle(
                    "Production ladder",
                    subtitle: practiced ? word.practice.mastery.label : "Not practiced yet — ready for first retrieval"
                )
                Spacer()
                Text(dueStatusText)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(word.practice.isDue() ? Color.attention : Color.secondaryText)
            }

            HStack(spacing: 8) {
                ForEach(VocabMastery.allCases, id: \.self) { tier in
                    let reached = practiced && tier <= word.practice.mastery
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule()
                            .fill(reached ? VocabMasteryDots.color(word.practice.mastery) : Color.secondary.opacity(0.16))
                            .frame(height: 6)
                        Text(tier.shortLabel)
                            .font(.system(size: 11, weight: reached ? .semibold : .regular))
                            .foregroundStyle(reached ? Color.primary : Color.secondaryText)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if practiced {
                HStack(spacing: 16) {
                    Label("\(word.practice.reviews) review\(word.practice.reviews == 1 ? "" : "s")", systemImage: "repeat")
                    if word.practice.spontaneousUses > 0 {
                        Label("\(word.practice.spontaneousUses) spontaneous", systemImage: "waveform")
                            .foregroundStyle(Color.good)
                    }
                    if word.practice.lapses > 0 {
                        Label("\(word.practice.lapses) miss\(word.practice.lapses == 1 ? "" : "es")", systemImage: "arrow.counterclockwise")
                    }
                }
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Color.secondaryText)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var dueStatusText: String {
        guard let due = word.practice.due else { return "Due now" }
        if due <= Date() { return "Due now" }
        let days = max(1, Int((due.timeIntervalSinceNow / 86_400).rounded()))
        return days == 1 ? "Next in 1 day" : "Next in \(days) days"
    }

    private var primaryDefinitionCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Primary meaning")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.secondaryText)
            Text(word.primaryDefinition)
                .font(.system(size: 16))
                .fixedSize(horizontal: false, vertical: true)
            if let example = word.primaryExample {
                Text("“\(example)”")
                    .font(.system(size: 15, design: .serif))
                    .italic()
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var otherSensesCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Other senses")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.secondaryText)
            ForEach(Array(word.definitions.dropFirst().enumerated()), id: \.offset) { idx, def in
                if idx > 0 { Divider().opacity(0.4) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(def.partOfSpeech)
                        .font(.system(size: 11, weight: .semibold))
                        .italic()
                        .foregroundStyle(Color.secondaryText)
                    Text(def.definition)
                        .font(.system(size: 14))
                        .fixedSize(horizontal: false, vertical: true)
                    if let ex = def.example, !ex.isEmpty {
                        Text("“\(ex)”")
                            .font(.system(size: 13, design: .serif))
                            .italic()
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func chipsCard(title: String, items: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.secondaryText)
            VocabFlowLayout(spacing: 6) {
                ForEach(items, id: \.self) { item in
                    let inLibrary = store.words.contains { $0.term.caseInsensitiveCompare(item) == .orderedSame }
                    Button {
                        Task { await store.lookupAndAdd(item) }
                    } label: {
                        HStack(spacing: 4) {
                            Text(item)
                            if !inLibrary {
                                Image(systemName: "plus")
                                    .font(.system(size: 9, weight: .bold))
                                    .opacity(0.7)
                            }
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(tint.opacity(0.11)))
                    }
                    .buttonStyle(.plainHit)
                    .help(inLibrary ? "Jump to “\(item)”" : "Look up and add “\(item)” to your list")
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }
}

// MARK: - Import Sheet

private struct WordsImportSheet: View {
    @ObservedObject var store: WordsStore
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Import words")
                .font(.system(size: 20, weight: .semibold))
            Text("Paste one word per line (commas also work). Focus will look up definitions and save them to your local Words library.")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondaryText)

            TextEditor(text: $store.importText)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .frame(minHeight: 220)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.background.secondary)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )

            if let p = store.importProgress {
                Text(p)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
            }

            HStack {
                Button("Done") { isPresented = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    Task { await store.importPastedList() }
                } label: {
                    if store.importing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("Look up all")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.importing || store.importText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520, height: 450)
    }
}

// MARK: - Shared local helpers

struct VocabMasteryDots: View {
    let mastery: VocabMastery
    let practiced: Bool

    static func color(_ m: VocabMastery) -> Color {
        switch m {
        case .recognized: return Color.secondaryText
        case .effortful: return .orange
        case .easy: return Color.good
        case .spontaneous: return .purple
        }
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(VocabMastery.allCases, id: \.self) { m in
                Circle()
                    .fill(practiced && m <= mastery ? Self.color(mastery) : Color.secondary.opacity(0.22))
                    .frame(width: 5, height: 5)
            }
        }
        .help(practiced ? mastery.label : "Not practiced yet")
    }
}

struct VocabFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, w: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxWidth {
                w = max(w, x - spacing)
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        w = max(w, x - spacing)
        return CGSize(width: max(0, w), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
#endif
