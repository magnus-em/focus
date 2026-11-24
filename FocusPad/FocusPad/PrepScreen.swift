import FocusCore
import SwiftData
import SwiftUI

/// Mobile Interview Prep companion for iPhone & iPad:
/// 1. Shows synced daily Prep progress & upcoming interview from Mac (`prep.mobileSummary.v1`).
/// 2. Interactive Quant Classics & ML Theory flashcards (hints -> reveal -> rate, saved into shared SwiftData).
/// 3. Built-in 2-minute Mental Math (Zetamac) sprint.
struct PadPrepScreen: View {
    @Environment(\.modelContext) private var modelContext
    @State private var summary: PrepMobileSummary?
    @State private var mode: Mode = .drills
    @State private var drillTrack: ProblemDomain = .quant
    @State private var deck: [PrepItem] = []
    @State private var deckIndex = 0
    @State private var revealedHints = 0
    @State private var showAnswer = false
    @State private var sessionRated = 0

    enum Mode: String, CaseIterable, Identifiable {
        case drills = "Flash Drills"
        case sprint = "Math Sprint"
        var id: String { rawValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                summaryBanner
                Picker("Mode", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)

                switch mode {
                case .drills:
                    flashDrillView
                case .sprint:
                    PadMathSprintView()
                }
            }
            .padding()
        }
        .onAppear {
            loadSummary()
            if deck.isEmpty { buildDeck() }
        }
        .onChange(of: drillTrack) { _, _ in buildDeck() }
    }

    @ViewBuilder
    private var summaryBanner: some View {
        if let s = summary {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Today's Prep")
                        .font(.headline)
                    Spacer()
                    Text("\(Int(s.todayMinutes.rounded())) / \(s.dailyTargetMinutes)m")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: min(1.0, s.todayMinutes / max(1, Double(s.dailyTargetMinutes))))
                    .tint(s.todayMinutes >= Double(s.dailyTargetMinutes) * 0.65 ? .green : .accentColor)
                HStack(spacing: 12) {
                    Text("\(s.weekReps) reps this week")
                    if !s.dueCards.isEmpty { Text("· \(s.dueCards.count) due") }
                    if let next = s.upcomingTitle, let dt = s.upcomingDate {
                        let d = max(0, Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: Calendar.current.startOfDay(for: dt)).day ?? 0)
                        Text("· \(next) in \(d)d")
                            .foregroundStyle(.orange)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        }
    }

    private var flashDrillView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Picker("Track", selection: $drillTrack) {
                    Text("Quant Classics").tag(ProblemDomain.quant)
                    Text("ML Theory").tag(ProblemDomain.ml)
                    Text("Practical SWE").tag(ProblemDomain.swe)
                }
                .pickerStyle(.segmented)
            }

            if let item = deck[safe: deckIndex] {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(item.topic)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                            .foregroundStyle(Color.accentColor)
                        Text(item.difficulty.rawValue)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(deckIndex + 1) / \(deck.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    Text(item.title)
                        .font(.title3.weight(.semibold))

                    if !item.prompt.isEmpty {
                        Text(item.prompt)
                            .font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if revealedHints > 0, !item.hints.isEmpty {
                        hintsBox(hints: Array(item.hints.prefix(revealedHints)))
                    }

                    if showAnswer, !item.answer.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Solution")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.green)
                            Text(item.answer)
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.green.opacity(0.09)))
                    }

                    HStack(spacing: 10) {
                        if !showAnswer {
                            if revealedHints < item.hints.count {
                                Button("Hint (\(revealedHints + 1)/\(item.hints.count))") {
                                    revealedHints += 1
                                }
                                .buttonStyle(.bordered)
                            }
                            Button("Reveal answer") { showAnswer = true }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button("Missed") { rate(item, .struggled) }
                                .buttonStyle(.bordered)
                                .tint(.red)
                            Button("Shaky") { rate(item, .shaky) }
                                .buttonStyle(.bordered)
                                .tint(.orange)
                            Button("Solid") { rate(item, .solid) }
                                .buttonStyle(.borderedProminent)
                                .tint(.green)
                        }
                        Spacer()
                        Button {
                            advance()
                        } label: {
                            Image(systemName: "forward.fill")
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.top, 4)
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))

                if sessionRated > 0 {
                    Text("\(sessionRated) rep\(sessionRated == 1 ? "" : "s") logged to Focus iCloud this session.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func loadSummary() {
        if let raw = UserDefaults.standard.string(forKey: PrepMobileSummary.kvsKey),
           let data = raw.data(using: .utf8) {
            let dec = JSONDecoder()
            dec.dateDecodingStrategy = .iso8601
            if let decoded = try? dec.decode(PrepMobileSummary.self, from: data) {
                summary = decoded
            }
        }
    }

    private func buildDeck() {
        switch drillTrack {
        case .quant: deck = PrepCatalog.quantClassics.shuffled()
        case .ml: deck = PrepCatalog.mlTheory.shuffled()
        case .swe: deck = PrepCatalog.practicalSWE.shuffled()
        }
        deckIndex = 0
        revealedHints = 0
        showAnswer = false
    }

    private func hintsBox(hints: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(hints.indices, id: \.self) { idx in
                Text("Hint \(idx + 1): \(hints[idx])")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(.tertiarySystemGroupedBackground)))
    }

    private func rate(_ item: PrepItem, _ confidence: Confidence) {
        let entry = ProblemEntry(
            id: UUID(),
            date: Date(),
            title: item.title,
            domain: item.track,
            categories: [item.topic],
            difficulty: item.difficulty,
            source: "FocusPad",
            needsReview: confidence != .solid,
            confidence: confidence,
            notes: "Mobile flash drill",
            url: item.url,
            solveMinutes: nil
        )
        modelContext.insert(StoredProblem(value: entry))
        try? modelContext.save()
        sessionRated += 1
        advance()
    }

    private func advance() {
        revealedHints = 0
        showAnswer = false
        if deckIndex + 1 < deck.count {
            deckIndex += 1
        } else {
            deck.shuffle()
            deckIndex = 0
        }
    }
}

private struct PadMathSprintView: View {
    @AppStorage("padZetamacBest") private var bestScore = 0
    @State private var active = false
    @State private var secondsLeft = 120
    @State private var score = 0
    @State private var prompt = ""
    @State private var expected = 0
    @State private var input = ""
    @State private var timer: Timer?

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Mental Math Sprint")
                        .font(.headline)
                    Text("2-minute Zetamac-style arithmetic")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if bestScore > 0 {
                    Text("Best \(bestScore)")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if active {
                HStack {
                    Label("\(secondsLeft / 60):\(String(format: "%02d", secondsLeft % 60))", systemImage: "timer")
                        .font(.title3.weight(.semibold).monospacedDigit())
                        .foregroundStyle(secondsLeft <= 15 ? .red : .primary)
                    Spacer()
                    Text("Score \(score)")
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundStyle(.green)
                }

                Text(prompt)
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .padding(.vertical, 12)

                TextField("Answer", text: $input)
                    .keyboardType(.numberPad)
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(.tertiarySystemGroupedBackground)))
                    .onChange(of: input) { _, val in
                        if let n = Int(val.trimmingCharacters(in: .whitespaces)), n == expected {
                            score += 1
                            input = ""
                            nextQuestion()
                        }
                    }

                Button("End sprint", role: .destructive) { stop() }
                    .buttonStyle(.bordered)
            } else {
                if score > 0 {
                    Text("Last run: \(score)")
                        .font(.title2.weight(.bold))
                }
                Button {
                    start()
                } label: {
                    Text("Start 2-minute sprint")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .onDisappear { timer?.invalidate() }
    }

    private func start() {
        score = 0
        secondsLeft = 120
        input = ""
        active = true
        nextQuestion()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            if secondsLeft > 1 {
                secondsLeft -= 1
            } else {
                stop()
            }
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        active = false
        if score > bestScore { bestScore = score }
    }

    private func nextQuestion() {
        let op = Int.random(in: 0..<4)
        switch op {
        case 0: // Add
            let a = Int.random(in: 2...100), b = Int.random(in: 2...100)
            prompt = "\(a) + \(b)"; expected = a + b
        case 1: // Sub
            let a = Int.random(in: 2...100), b = Int.random(in: 2...100)
            prompt = "\(a + b) − \(a)"; expected = b
        case 2: // Mul
            let a = Int.random(in: 2...12), b = Int.random(in: 2...100)
            prompt = "\(a) × \(b)"; expected = a * b
        default: // Div
            let a = Int.random(in: 2...12), b = Int.random(in: 2...100)
            prompt = "\(a * b) ÷ \(a)"; expected = b
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
