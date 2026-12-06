#if FOCUS_LOCAL
import Combine
import SwiftUI

// MARK: - Practice Session

@MainActor
final class VocabPracticeSession: ObservableObject {
    enum CardKind { case retrieval, discrimination }

    struct Card {
        let wordID: UUID
        let kind: CardKind
    }

    enum Phase: Equatable {
        case loading
        case prompt
        case revealed
        case done
    }

    @Published var phase: Phase = .loading
    @Published var focusOnly: Bool = false
    @Published var index: Int = 0
    @Published var total: Int = 0

    // Retrieval
    @Published var situation: VocabSituation?
    @Published var guess: String = ""
    @Published var hintLevel: Int = 0
    @Published var matched: Bool = false
    @Published var gaveUp: Bool = false
    @Published var sentence: String = ""
    @Published var checkingSentence: Bool = false
    @Published var sentenceFeedback: VocabSentenceFeedback?

    // Discrimination
    @Published var discrimination: VocabDiscrimination?
    @Published var chosenOption: String?
    @Published var reasoning: String = ""
    @Published var explaining: Bool = false
    @Published var explanation: String?

    @Published var completedCount: Int = 0
    @Published var missedCount: Int = 0

    private var queue: [Card] = []
    private var reQueued: Set<UUID> = []
    private weak var store: WordsStore?
    private var promptStartedAt = Date()
    private var loadTask: Task<Void, Never>?

    var currentCard: Card? {
        guard index < queue.count else { return nil }
        return queue[index]
    }

    var currentWord: VocabWord? {
        guard let id = currentCard?.wordID, let store else { return nil }
        return store.words.first { $0.id == id }
    }

    var suggestedGrade: VocabRecallGrade {
        if gaveUp || !matched { return .missed }
        if hintLevel > 0 { return .hinted }
        let elapsed = Date().timeIntervalSince(promptStartedAt)
        return elapsed < 7 ? .easy : .effortful
    }

    func start(store: WordsStore, firstWordID: UUID? = nil) {
        self.store = store
        loadTask?.cancel()
        var words = store.practiceQueue(limit: 8, focusOnly: focusOnly)
        if let firstWordID, let target = store.words.first(where: { $0.id == firstWordID }) {
            words.removeAll { $0.id == firstWordID }
            words.insert(target, at: 0)
            words = Array(words.prefix(8))
        }
        queue = words.enumerated().map { idx, w in
            // Every 3rd card becomes a near-synonym discrimination drill once the word has been seen.
            let disc = (idx % 3 == 2) && (w.practice.reviews > 0 || !w.allSynonyms.isEmpty)
            return Card(wordID: w.id, kind: disc ? .discrimination : .retrieval)
        }
        index = 0
        total = queue.count
        completedCount = 0
        missedCount = 0
        reQueued = []
        loadCurrent()
    }

    func loadCurrent() {
        loadTask?.cancel()
        guard let card = currentCard, let word = currentWord, let store else {
            phase = .done
            return
        }
        phase = .loading
        situation = nil
        guess = ""
        hintLevel = 0
        matched = false
        gaveUp = false
        sentence = ""
        checkingSentence = false
        sentenceFeedback = nil
        discrimination = nil
        chosenOption = nil
        reasoning = ""
        explaining = false
        explanation = nil

        let otherTerms = store.words.filter { $0.id != word.id }.map(\.term)
        let allWords = store.words

        loadTask = Task {
            switch card.kind {
            case .retrieval:
                let sit = await VocabCoach.situation(for: word, avoiding: otherTerms)
                guard !Task.isCancelled else { return }
                self.situation = sit
                self.promptStartedAt = Date()
                self.phase = .prompt
            case .discrimination:
                let conf = await VocabCoach.confusables(for: word, list: allWords)
                guard !Task.isCancelled else { return }
                if word.practice.confusables != conf && conf.count >= 3 {
                    store.updatePractice(id: word.id) { $0.confusables = conf }
                }
                let d = await VocabCoach.discrimination(for: word, confusables: conf, otherTerms: otherTerms)
                guard !Task.isCancelled else { return }
                self.discrimination = d
                self.promptStartedAt = Date()
                self.phase = .prompt
            }
        }
    }

    func submitGuess() {
        guard let word = currentWord, let store else { return }
        let otherTerms = store.words.filter { $0.id != word.id }.map(\.term)
        let trimmed = guess.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // Accept either the single word or a full spoken/typed sentence containing it.
        if VocabMatcher.matches(trimmed, term: word.term, otherTerms: otherTerms) {
            matched = true
            reveal()
        } else if !VocabMatcher.ranges(of: word.term, in: trimmed, otherTerms: otherTerms).isEmpty {
            matched = true
            sentence = trimmed
            reveal()
        } else {
            // Wrong guess nudges up a hint rather than instantly failing so retrieval effort stays alive.
            hintLevel = min(hintLevel + 1, 3)
        }
    }

    func reveal(gaveUp: Bool = false) {
        self.gaveUp = gaveUp
        phase = .revealed
        if let word = currentWord {
            VocabPronunciation.shared.play(word: word)
        }
    }

    func checkSentence() {
        guard let word = currentWord else { return }
        let s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return }
        checkingSentence = true
        sentenceFeedback = nil
        Task {
            let fb = await VocabCoach.feedback(on: s, for: word)
            self.checkingSentence = false
            self.sentenceFeedback = fb
        }
    }

    func grade(_ grade: VocabRecallGrade) {
        guard let word = currentWord, let store else { return }
        store.updatePractice(id: word.id) { $0.record(grade, situation: situation?.scenario) }
        if grade == .missed {
            missedCount += 1
            if !reQueued.contains(word.id) {
                reQueued.insert(word.id)
                let insertAt = min(index + 3, queue.count)
                queue.insert(Card(wordID: word.id, kind: .retrieval), at: insertAt)
                total = queue.count
            }
        } else {
            completedCount += 1
        }
        index += 1
        loadCurrent()
    }

    func pickOption(_ option: String) {
        guard let word = currentWord, let disc = discrimination, let store else { return }
        chosenOption = option
        let correct = VocabMatcher.matches(option, term: word.term)
        let grade: VocabRecallGrade = correct ? .easy : .missed
        store.updatePractice(id: word.id) { $0.record(grade, situation: disc.scenario) }
        if correct { completedCount += 1 } else { missedCount += 1 }
        phase = .revealed
        VocabPronunciation.shared.play(word: word)

        let conf = disc.options.filter { $0 != word.term }
        explaining = true
        Task {
            let exp = await VocabCoach.explain(
                choice: option,
                reasoning: reasoning.trimmingCharacters(in: .whitespacesAndNewlines),
                word: word,
                scenario: disc.scenario,
                confusables: conf
            )
            self.explaining = false
            self.explanation = exp
        }
    }

    func nextAfterDiscrimination() {
        index += 1
        loadCurrent()
    }
}

// MARK: - Practice Pane

struct WordsPracticePane: View {
    @ObservedObject var store: WordsStore
    @StateObject private var session = VocabPracticeSession()
    @StateObject private var speech = VocabSpeechInput()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                topStrip

                if store.words.isEmpty {
                    emptyCard("Add a few words to your library first to start practicing.")
                } else {
                    switch session.phase {
                    case .loading:
                        loadingCard
                    case .prompt, .revealed:
                        if let card = session.currentCard, let word = session.currentWord {
                            switch card.kind {
                            case .retrieval:
                                retrievalView(word: word)
                            case .discrimination:
                                discriminationView(word: word)
                            }
                        }
                    case .done:
                        doneCard
                    }
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
        .onAppear {
            if session.total == 0 {
                session.start(store: store, firstWordID: store.practiceFocusWordID)
                store.practiceFocusWordID = nil
            }
        }
        .onChange(of: speech.transcript) { _, newValue in
            guard speech.isRecording, !newValue.isEmpty else { return }
            if session.phase == .prompt {
                session.guess = newValue
            } else if session.phase == .revealed {
                session.sentence = newValue
            }
        }
        .onDisappear { speech.stop() }
    }

    private var topStrip: some View {
        HStack(spacing: 12) {
            if session.total > 0 {
                let done = min(session.index, session.total)
                Text("Card \(min(session.index + 1, session.total)) of \(session.total)")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)

                ProgressView(value: Double(done), total: Double(max(1, session.total)))
                    .frame(width: 140)
            }

            if store.focusCount > 0 {
                Toggle("Focus only (\(store.focusCount))", isOn: $session.focusOnly)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                    .onChange(of: session.focusOnly) { _, _ in
                        speech.stop()
                        session.start(store: store)
                    }
            }

            Spacer()

            HStack(spacing: 5) {
                Circle()
                    .fill(VocabCoach.isAvailable ? Color.good : Color.secondaryText.opacity(0.5))
                    .frame(width: 6, height: 6)
                Text(VocabCoach.isAvailable ? "Apple Intelligence" : "Dictionary cues")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
            }
            .help(VocabCoach.unavailableReason ?? "Generating fresh scenarios on-device with Apple Intelligence.")

            Button {
                speech.stop()
                session.start(store: store)
            } label: {
                Label("Restart", systemImage: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondaryText)
            }
            .buttonStyle(.plainHit)
        }
    }

    private var loadingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Preparing a fresh scenario…")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 56)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func emptyCard(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 14))
            .foregroundStyle(Color.secondaryText)
            .padding(28)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: Retrieval card

    private func retrievalView(word: VocabWord) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let sit = session.situation {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Thought → word")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                    Text(sit.scenario)
                        .font(.system(size: 17, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(sit.question)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
            }

            if session.phase == .prompt {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        TextField("Type or say the word…", text: $session.guess)
                            .textFieldStyle(.plain)
                            .font(.system(size: 15))
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                            .onSubmit {
                                speech.stop()
                                session.submitGuess()
                            }

                        micButton

                        Button("Check") {
                            speech.stop()
                            session.submitGuess()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(session.guess.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let err = speech.error {
                        Text(err).font(.system(size: 12)).foregroundStyle(.red)
                    }

                    if session.hintLevel > 0 {
                        hintBanner(for: word, level: session.hintLevel)
                    }

                    HStack(spacing: 10) {
                        if session.hintLevel < 3 {
                            Button {
                                session.hintLevel += 1
                            } label: {
                                Label(nextHintTitle(session.hintLevel), systemImage: "lightbulb")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            .buttonStyle(.bordered)
                        }
                        Spacer()
                        Button("Show answer") {
                            speech.stop()
                            session.reveal(gaveUp: true)
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .buttonStyle(.plainHit)
                    }
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
            } else {
                revealedCard(word: word)
            }
        }
    }

    private func nextHintTitle(_ current: Int) -> String {
        switch current {
        case 0: return "Hint: first letter"
        case 1: return "Hint: word pattern"
        default: return "Hint: definition"
        }
    }

    private func hintBanner(for word: VocabWord, level: Int) -> some View {
        let first = word.term.prefix(1).uppercased()
        let pattern = word.term.enumerated().map { idx, ch in
            (idx == 0 || idx == word.term.count - 1 || ch == " ") ? String(ch) : "•"
        }.joined()

        return VStack(alignment: .leading, spacing: 4) {
            if level >= 1 {
                Text("Starts with “\(first)” · \(word.term.count) letters" + (word.primaryPartOfSpeech.map { " (\($0))" } ?? ""))
                    .font(.system(size: 12.5, weight: .medium))
            }
            if level >= 2 {
                Text("Pattern: \(pattern)")
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(Color.secondaryText)
            }
            if level >= 3 {
                Text("Meaning: \(word.primaryDefinition)")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.09)))
    }

    private func revealedCard(word: VocabWord) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            // Answer summary
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(word.term)
                        .font(.system(size: 32, weight: .semibold, design: .serif))
                    if let phonetic = word.phonetic, !phonetic.isEmpty {
                        Text(phonetic)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Button {
                        VocabPronunciation.shared.play(word: word)
                    } label: {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.accentColor.opacity(0.12)))
                    }
                    .buttonStyle(.plainHit)
                    .help("Pronounce \(word.term)")
                    .accessibilityLabel("Pronounce \(word.term)")

                    Spacer()

                    Label(
                        session.matched ? "Retrieved" : "Missed",
                        systemImage: session.matched ? "checkmark.circle.fill" : "xmark.circle.fill"
                    )
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(session.matched ? Color.good : .orange)
                }

                Text(word.primaryDefinition)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))

            // Optional active sentence check
            VStack(alignment: .leading, spacing: 10) {
                Text("Use “\(word.term)” in your own sentence (optional)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                HStack(spacing: 8) {
                    TextField("Write or speak a fresh sentence using \(word.term)…", text: $session.sentence)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.09), lineWidth: 1))
                        .onSubmit {
                            speech.stop()
                            session.checkSentence()
                        }
                    micButton
                    Button {
                        speech.stop()
                        session.checkSentence()
                    } label: {
                        if session.checkingSentence {
                            ProgressView().controlSize(.small)
                        } else {
                            Text("Check usage")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.checkingSentence || session.sentence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !VocabCoach.isAvailable)
                }

                if let fb = session.sentenceFeedback {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Image(systemName: fb.usesCorrectly ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(fb.usesCorrectly ? Color.good : .orange)
                            Text(fb.usesCorrectly ? "Natural usage" : "Needs a tweak")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(fb.usesCorrectly ? Color.good : .orange)
                        }
                        Text(fb.feedback)
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                        if let improved = fb.improved {
                            Text("Sharper: “\(improved)”")
                                .font(.system(size: 13, design: .serif))
                                .italic()
                                .foregroundStyle(Color.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill((fb.usesCorrectly ? Color.good : Color.orange).opacity(0.09))
                    )
                }
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))

            // Grade bar
            VStack(alignment: .leading, spacing: 10) {
                Text("How did retrieval feel?")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                HStack(spacing: 8) {
                    ForEach(VocabRecallGrade.allCases, id: \.self) { g in
                        let suggested = g == session.suggestedGrade
                        Button {
                            speech.stop()
                            session.grade(g)
                        } label: {
                            Text(g.label)
                                .font(.system(size: 13, weight: suggested ? .semibold : .medium))
                                .foregroundStyle(suggested ? .white : Color.primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(suggested ? Color.accentColor : Color.secondary.opacity(0.11))
                                )
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
        }
    }

    // MARK: Discrimination card

    private func discriminationView(word: VocabWord) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let disc = session.discrimination {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Near-synonym precision")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(disc.scenario)
                        .font(.system(size: 17, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Pick the most precise word for the blank.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondaryText)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))

                VStack(alignment: .leading, spacing: 12) {
                    if session.phase == .prompt {
                        TextField("Optional: why this one over the others?", text: $session.reasoning)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(disc.options, id: \.self) { opt in
                            let isTarget = VocabMatcher.matches(opt, term: word.term)
                            let isPicked = session.chosenOption == opt
                            let fillColor: Color = {
                                guard session.phase == .revealed else { return Color.secondary.opacity(0.11) }
                                if isTarget { return Color.good.opacity(0.18) }
                                if isPicked { return Color.red.opacity(0.15) }
                                return Color.secondary.opacity(0.07)
                            }()

                            Button {
                                session.pickOption(opt)
                            } label: {
                                HStack {
                                    Text(opt)
                                        .font(.system(size: 15, weight: .semibold, design: .serif))
                                    Spacer()
                                    if session.phase == .revealed && isTarget {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.good)
                                    } else if session.phase == .revealed && isPicked && !isTarget {
                                        Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 44)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fillColor))
                            }
                            .buttonStyle(.plainHit)
                            .disabled(session.phase == .revealed)
                        }
                    }

                    if session.phase == .revealed {
                        if session.explaining {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Comparing nuances…")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Color.secondaryText)
                            }
                            .padding(.top, 4)
                        } else if let explanation = session.explanation {
                            Text(explanation)
                                .font(.system(size: 13.5))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(12)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.secondary.opacity(0.08)))
                        } else {
                            Text("\(word.term): \(word.primaryDefinition)")
                                .font(.system(size: 13.5))
                                .foregroundStyle(Color.secondaryText)
                        }

                        HStack {
                            Spacer()
                            Button("Continue") { session.nextAfterDiscrimination() }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                        }
                    }
                }
                .padding(18)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
            }
        }
    }

    private var doneCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(Color.good)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Session complete")
                        .font(.system(size: 20, weight: .semibold))
                    Text("\(session.completedCount) retrieved · \(session.missedCount) missed")
                        .font(.system(size: 13).monospacedDigit())
                        .foregroundStyle(Color.secondaryText)
                }
            }

            Text("The final rung on the ladder is spontaneous speech. Try a 60-second talk to see which words come out unprompted.")
                .font(.system(size: 13.5))
                .foregroundStyle(Color.secondaryText)

            HStack(spacing: 10) {
                Button("Practice another set") {
                    session.start(store: store)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)

                Button("Try a 60s Talk") {
                    store.mode = .talk
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var micButton: some View {
        Button {
            Task { await speech.toggle() }
        } label: {
            Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(speech.isRecording ? .red : Color.accentColor)
                .frame(width: 38, height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(speech.isRecording ? Color.red.opacity(0.14) : Color.accentColor.opacity(0.12))
                )
        }
        .buttonStyle(.plainHit)
        .help(speech.isRecording ? "Stop dictation" : "Speak your answer")
        .accessibilityLabel(speech.isRecording ? "Stop dictation" : "Speak your answer")
    }
}

// MARK: - 60s Spontaneous Talk

@MainActor
final class VocabTalkSession: ObservableObject {
    struct Hit: Identifiable {
        let id: UUID
        let word: VocabWord
        let excerpt: String
        var verdict: VocabUsageVerdict?
        var counts: Bool
    }

    @Published var topic: String = ""
    @Published var loadingTopic: Bool = false
    @Published var targets: [VocabWord] = []
    @Published var secondsRemaining: Int = 60
    @Published var running: Bool = false
    @Published var finished: Bool = false
    @Published var transcript: String = ""
    @Published var hits: [Hit] = []
    @Published var judging: Bool = false
    @Published var saved: Bool = false

    private var timer: Timer?
    private weak var store: WordsStore?

    func prepare(store: WordsStore) {
        self.store = store
        stopTimer()
        running = false
        finished = false
        saved = false
        hits = []
        transcript = ""
        secondsRemaining = 60
        let pool = store.words.sorted {
            if $0.practice.focus != $1.practice.focus { return $0.practice.focus }
            return $0.practice.mastery < $1.practice.mastery
        }
        targets = Array(pool.prefix(12).shuffled().prefix(4))
        loadingTopic = true
        let picked = targets
        Task {
            let t = await VocabCoach.topic(inviting: picked)
            self.topic = t
            self.loadingTopic = false
        }
    }

    func start(speech: VocabSpeechInput) {
        saved = false
        finished = false
        hits = []
        transcript = ""
        secondsRemaining = 60
        running = true
        Task { await speech.start() }
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self, weak speech] _ in
            Task { @MainActor in
                guard let self, self.running else { return }
                if self.secondsRemaining > 1 {
                    self.secondsRemaining -= 1
                } else {
                    self.secondsRemaining = 0
                    if let speech { self.finish(speech: speech) }
                }
            }
        }
    }

    func finish(speech: VocabSpeechInput) {
        stopTimer()
        running = false
        finished = true
        speech.stop()
        if !speech.transcript.isEmpty { transcript = speech.transcript }
        evaluateHits()
    }

    private func evaluateHits() {
        guard let store else { return }
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { hits = []; return }
        let allTerms = store.words.map(\.term)
        var found: [Hit] = []
        for word in store.words {
            let others = allTerms.filter { $0 != word.term }
            let ranges = VocabMatcher.ranges(of: word.term, in: text, otherTerms: others)
            if let first = ranges.first {
                let start = text.index(first.lowerBound, offsetBy: -90, limitedBy: text.startIndex) ?? text.startIndex
                let end = text.index(first.upperBound, offsetBy: 90, limitedBy: text.endIndex) ?? text.endIndex
                let excerpt = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
                found.append(Hit(id: word.id, word: word, excerpt: excerpt, verdict: nil, counts: true))
            }
        }
        hits = found
        guard !found.isEmpty, VocabCoach.isAvailable else { return }
        judging = true
        Task {
            for i in found.indices {
                let verdict = await VocabCoach.judge(usageOf: found[i].word, in: found[i].excerpt)
                if let verdict, let idx = self.hits.firstIndex(where: { $0.id == found[i].id }) {
                    self.hits[idx].verdict = verdict
                    self.hits[idx].counts = verdict.appropriate
                }
            }
            self.judging = false
        }
    }

    func save() {
        guard let store else { return }
        for hit in hits where hit.counts {
            store.updatePractice(id: hit.word.id) { $0.recordSpontaneousUse() }
        }
        saved = true
    }

    func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

struct WordsTalkPane: View {
    @ObservedObject var store: WordsStore
    @StateObject private var session = VocabTalkSession()
    @StateObject private var speech = VocabSpeechInput()
    @State private var showTargets = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                promptCard
                recorderCard
                if session.finished {
                    resultsCard
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 32)
            .padding(.vertical, 24)
        }
        .onAppear {
            if session.topic.isEmpty && !session.loadingTopic {
                session.prepare(store: store)
            }
        }
        .onChange(of: speech.transcript) { _, newValue in
            if session.running { session.transcript = newValue }
        }
        .onDisappear {
            session.stopTimer()
            speech.stop()
        }
    }

    private var promptCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("60-second unprompted talk")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Spacer()
                Button {
                    showTargets.toggle()
                } label: {
                    Text(showTargets ? "Hide targets" : "Peek targets")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                }
                .buttonStyle(.plainHit)

                Button {
                    speech.stop()
                    session.prepare(store: store)
                } label: {
                    Label("New topic", systemImage: "shuffle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                }
                .buttonStyle(.plainHit)
                .disabled(session.running)
            }

            if session.loadingTopic {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Crafting a speaking prompt…")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.secondaryText)
                }
            } else {
                Text(session.topic)
                    .font(.system(size: 19, weight: .medium, design: .serif))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Speak naturally for a minute. Any word from your library that surfaces spontaneously counts toward the top mastery tier.")
                .font(.system(size: 12.5))
                .foregroundStyle(Color.secondaryText)

            if showTargets && !session.targets.isEmpty {
                VocabFlowLayout(spacing: 6) {
                    ForEach(session.targets) { w in
                        Text(w.term)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.accentColor.opacity(0.11)))
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var recorderCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text(String(format: "0:%02d", session.secondsRemaining))
                    .font(.system(size: 32, weight: .semibold).monospacedDigit())
                    .foregroundStyle(session.running ? Color.accentColor : Color.primary)

                Spacer()

                if session.running {
                    Button {
                        session.finish(speech: speech)
                    } label: {
                        Label("Finish early", systemImage: "stop.circle.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(.red))
                    }
                    .buttonStyle(.plainHit)
                } else {
                    Button {
                        session.start(speech: speech)
                    } label: {
                        Label(session.finished ? "Record again" : "Start talking", systemImage: "mic.fill")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.accentColor))
                    }
                    .buttonStyle(.plainHit)
                    .disabled(session.loadingTopic)
                }
            }

            if let err = speech.error {
                Text(err).font(.system(size: 12)).foregroundStyle(.red)
            }

            if !session.transcript.isEmpty {
                Divider().opacity(0.45)
                Text(highlighted(session.transcript))
                    .font(.system(size: 14))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var resultsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionTitle(
                    "Detected library words",
                    subtitle: session.hits.isEmpty
                        ? "No library words surfaced in that minute — totally normal on the first few tries."
                        : "\(session.hits.count) word\(session.hits.count == 1 ? "" : "s") spotted in your speech."
                )
                Spacer()
                if session.judging {
                    ProgressView().controlSize(.small)
                }
            }

            if !session.hits.isEmpty {
                ForEach($session.hits) { $hit in
                    HStack(alignment: .top, spacing: 10) {
                        Toggle("", isOn: $hit.counts)
                            .labelsHidden()
                            .toggleStyle(.checkbox)
                            .padding(.top, 2)
                            .disabled(session.saved)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Text(hit.word.term)
                                    .font(.system(size: 15, weight: .semibold, design: .serif))
                                if let v = hit.verdict {
                                    Text(v.appropriate ? "Natural fit" : "Check meaning")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(v.appropriate ? Color.good : .orange)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill((v.appropriate ? Color.good : .orange).opacity(0.12)))
                                }
                            }
                            Text("“…\(hit.excerpt)…”")
                                .font(.system(size: 12.5))
                                .foregroundStyle(Color.secondaryText)
                            if let v = hit.verdict {
                                Text(v.note)
                                    .font(.system(size: 12.5))
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor).opacity(0.6)))
                }

                HStack {
                    Spacer()
                    if session.saved {
                        Label("Saved as spontaneous use", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.good)
                    } else if session.hits.contains(where: \.counts) {
                        Button("Count as spontaneous use") { session.save() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func highlighted(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        let terms = store.words.map(\.term)
        for hit in session.hits {
            for r in VocabMatcher.ranges(of: hit.word.term, in: text, otherTerms: terms.filter { $0 != hit.word.term }) {
                if let ar = Range(r, in: out) {
                    out[ar].foregroundColor = .accentColor
                    out[ar].font = .system(size: 14, weight: .bold)
                }
            }
        }
        return out
    }
}
#endif
