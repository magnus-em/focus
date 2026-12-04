import Foundation

/// Lightweight on-device TF-IDF + weighted kNN classifier trained from the user's
/// verified corrections (`screen-corrections.jsonl`), checked blocks (`screen-checks.json`),
/// and high-confidence cloud episodes. Sits between deterministic invariants and the
/// 3B FoundationModels prompt so familiar patterns classify accurately in microseconds.
public struct LocalScreenClassifier: Sendable {
    public struct Example: Codable, Equatable, Sendable {
        public var app: String
        public var bundle: String
        public var title: String
        public var textExcerpt: String
        public var category: String
        public var weight: Double
        public var at: Date

        public init(app: String, bundle: String = "", title: String, textExcerpt: String = "",
                    category: String, weight: Double = 1.0, at: Date = Date()) {
            self.app = app; self.bundle = bundle; self.title = title; self.textExcerpt = textExcerpt
            self.category = category; self.weight = weight; self.at = at
        }
    }

    public struct Prediction: Equatable, Sendable {
        public var category: String
        public var confidence: Double
        public var margin: Double
        public var votes: Int
        public var topMatchTitle: String
    }

    private struct Vectorized {
        var example: Example
        var weights: [String: Double]
        var norm: Double
    }

    private let vectors: [Vectorized]
    private let idf: [String: Double]
    public let exampleCount: Int

    public init(examples: [Example], maxExamples: Int = 1500) {
        let usable = Array(examples
            .filter { !$0.category.isEmpty && LearnedTitlePolicy.reason($0.title) == nil }
            .sorted { $0.at > $1.at }
            .prefix(maxExamples))
        self.exampleCount = usable.count
        guard !usable.isEmpty else {
            self.vectors = []
            self.idf = [:]
            return
        }
        var docFreq: [String: Int] = [:]
        let tokenLists = usable.map { Self.features(app: $0.app, bundle: $0.bundle, title: $0.title, text: $0.textExcerpt) }
        for bag in tokenLists {
            for term in bag.keys { docFreq[term, default: 0] += 1 }
        }
        let n = Double(usable.count)
        var computedIDF: [String: Double] = [:]
        for (term, df) in docFreq {
            computedIDF[term] = log((n + 1.0) / (Double(df) + 1.0)) + 1.0
        }
        self.idf = computedIDF
        var built: [Vectorized] = []
        built.reserveCapacity(usable.count)
        for idx in usable.indices {
            let ex = usable[idx]
            let bag = tokenLists[idx]
            var weighted: [String: Double] = [:]
            var sumSq = 0.0
            for (term, tf) in bag {
                let w = (1.0 + log(Double(tf))) * (computedIDF[term] ?? 1.0)
                weighted[term] = w
                sumSq += w * w
            }
            let norm = sqrt(sumSq)
            guard norm > 0 else { continue }
            built.append(Vectorized(example: ex, weights: weighted, norm: norm))
        }
        self.vectors = built
    }

    public func predict(app: String, bundle: String = "", title: String, text: String = "",
                        allowedCategories: Set<String>? = nil,
                        k: Int = 7, minSimilarity: Double = 0.45, minMargin: Double = 0.15) -> Prediction? {
        guard !vectors.isEmpty, !ScreenClassificationPolicy.showsNoTask(app: app, title: title) else { return nil }
        let queryBag = Self.features(app: app, bundle: bundle, title: title, text: text)
        var qVec: [String: Double] = [:]
        var qSq = 0.0
        for (term, tf) in queryBag {
            guard let idfVal = idf[term] else { continue }
            let w = (1.0 + log(Double(tf))) * idfVal
            qVec[term] = w
            qSq += w * w
        }
        let qNorm = sqrt(qSq)
        guard qNorm > 0 else { return nil }

        var scored: [(sim: Double, ex: Example)] = []
        scored.reserveCapacity(32)
        for v in vectors {
            if let allowed = allowedCategories, !allowed.contains(v.example.category) { continue }
            var dot = 0.0
            for (term, qw) in qVec {
                if let vw = v.weights[term] { dot += qw * vw }
            }
            let sim = dot / (qNorm * v.norm)
            if sim >= minSimilarity {
                scored.append((sim, v.example))
            }
        }
        guard !scored.isEmpty else { return nil }
        scored.sort { $0.sim > $1.sim }
        let top = scored.prefix(k)

        var categoryScore: [String: Double] = [:]
        var categoryVotes: [String: Int] = [:]
        var bestTitleByCat: [String: String] = [:]
        var bestWeightByCat: [String: Double] = [:]
        for item in top {
            let score = item.sim * item.sim * max(0.2, item.ex.weight)
            categoryScore[item.ex.category, default: 0] += score
            categoryVotes[item.ex.category, default: 0] += 1
            if bestTitleByCat[item.ex.category] == nil {
                bestTitleByCat[item.ex.category] = item.ex.title
                bestWeightByCat[item.ex.category] = item.ex.weight
            }
        }
        let ranked = categoryScore.sorted { $0.value > $1.value }
        guard let first = ranked.first else { return nil }
        let totalScore = ranked.reduce(0.0) { $0 + $1.value }
        let share = totalScore > 0 ? first.value / totalScore : 0
        let secondShare = ranked.count > 1 && totalScore > 0 ? ranked[1].value / totalScore : 0
        let margin = share - secondShare
        let votes = categoryVotes[first.key] ?? 0
        let topSim = top.first(where: { $0.ex.category == first.key })?.sim ?? 0

        // Require either a strong multi-vote consensus or a high single-neighbor match with shared subject words.
        // 11/27: one of Grok's readings (teacher weight 0.65) of a Claude mock-interview chat as Admin
        // was "1 verified window" on its own and switched LeetCode → Admin; a lone match must be yours.
        let strongSingle = topSim >= 0.60 && margin >= minMargin && (bestWeightByCat[first.key] ?? 0) >= 1
            && LearnedTitlePolicy.sharesWord(title, bestTitleByCat[first.key] ?? "")
        guard (votes >= 2 && margin >= minMargin) || strongSingle else { return nil }

        // Deterministic safety invariants always have final veto.
        let checked = ScreenClassificationPolicy.evaluate(category: first.key, app: app, title: title, text: text, source: .learned)
        guard !checked.uncertain, let finalCat = checked.category else { return nil }
        // A similarity vote is a guess, like the model's: it must also pass the model's evidence checks.
        // 12/3: ChatGPT's "Anduril SWE Return Offers" matched 7 Anduril prep chats and read LeetCode.
        if finalCat == first.key {
            let evidence = ScreenClassificationPolicy.evaluate(category: finalCat, app: app, title: title, text: text, source: .model)
            guard !evidence.uncertain, evidence.category == finalCat else { return nil }
        }
        return Prediction(category: finalCat, confidence: topSim, margin: margin, votes: votes,
                          topMatchTitle: bestTitleByCat[first.key] ?? "")
    }

    static func features(app: String, bundle: String, title: String, text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        let cleanApp = app.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanApp.isEmpty { counts["app:\(cleanApp)", default: 0] += 1 }
        if !bundle.isEmpty { counts["bnd:\(bundle.lowercased())", default: 0] += 1 }

        let subject = LearnedTitlePolicy.subject(title)
        let titleTokens = tokenize(subject.isEmpty ? title : subject)
        for t in titleTokens { counts["t:\(t)", default: 0] += 3 }
        if titleTokens.count >= 2 {
            for i in 0..<(titleTokens.count - 1) {
                counts["tb:\(titleTokens[i])_\(titleTokens[i + 1])", default: 0] += 3
            }
        }
        for t in tokenize(String(text.prefix(600))).prefix(40) {
            counts["b:\(t)", default: 0] += 1
        }
        return counts
    }

    private static let stopWords: Set<String> = [
        "the", "and", "for", "with", "that", "this", "from", "your", "have", "what", "when", "where",
        "about", "into", "page", "chrome", "google", "safari", "window", "untitled", "new", "tab",
    ]

    private static func tokenize(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count >= 2 && !stopWords.contains($0) }
    }

    /// Teacher-student distillation from `screen-cloud-disagreements.jsonl`.
    /// Only promotes `(app, title, cloudCategory)` tuples that reach consensus
    /// (`>= minConsensus` occurrences), pass deterministic invariants, and have
    /// a non-generic title — weighted well below explicit user corrections (0.65 vs 2.8)
    /// so user corrections always dominate.
    public static func distilledExamples(fromDisagreementLines lines: [String],
                                         since: Date,
                                         now: Date = Date(),
                                         minConsensus: Int = 2,
                                         teacherWeight: Double = 0.65) -> [Example] {
        struct RawRow: Decodable {
            var at: String?
            var app: String?
            var title: String?
            var cloud: String?
            var local: String?
        }
        struct Key: Hashable {
            var app: String
            var title: String
        }
        let iso = ISO8601DateFormatter()
        let dec = JSONDecoder()
        var votes: [Key: [String: (count: Int, latest: Date)]] = [:]
        for line in lines where !line.isEmpty {
            guard let data = line.data(using: .utf8),
                  let row = try? dec.decode(RawRow.self, from: data),
                  let app = row.app, !app.isEmpty,
                  let title = row.title, !title.isEmpty,
                  let cloud = row.cloud, !cloud.isEmpty else { continue }
            let at = row.at.flatMap { iso.date(from: $0) } ?? now
            guard at >= since, at <= now.addingTimeInterval(3600) else { continue }
            guard LearnedTitlePolicy.reason(title) == nil,
                  !ScreenClassificationPolicy.showsNoTask(app: app, title: title),
                  ScreenClassificationPolicy.cloudLabelFits(category: cloud, app: app, title: title) else { continue }
            let key = Key(app: app, title: title)
            var bucket = votes[key, default: [:]]
            let prev = bucket[cloud] ?? (0, .distantPast)
            bucket[cloud] = (prev.count + 1, max(prev.latest, at))
            votes[key] = bucket
        }

        var out: [Example] = []
        for (key, cats) in votes {
            let ranked = cats.sorted { $0.value.count > $1.value.count }
            guard let top = ranked.first, top.value.count >= minConsensus else { continue }
            let total = ranked.reduce(0) { $0 + $1.value.count }
            guard Double(top.value.count) / Double(max(1, total)) >= 0.7 else { continue }
            let checked = ScreenClassificationPolicy.evaluate(category: top.key, app: key.app, title: key.title, text: "", source: .learned)
            guard !checked.uncertain, let finalCat = checked.category else { continue }
            out.append(Example(app: key.app, bundle: "", title: key.title, textExcerpt: "",
                               category: finalCat, weight: teacherWeight, at: top.value.latest))
        }
        return out
    }
}

/// Offline replay evaluator for benchmarking policy + local classifier accuracy on real logs.
public enum ScreenClassificationReplay {
    public struct Case: Sendable {
        public var app: String
        public var bundle: String
        public var title: String
        public var text: String
        public var modelProposal: String?
        public var truth: String

        public init(app: String, bundle: String = "", title: String, text: String = "",
                    modelProposal: String?, truth: String) {
            self.app = app; self.bundle = bundle; self.title = title; self.text = text
            self.modelProposal = modelProposal; self.truth = truth
        }
    }

    public struct Report: Equatable, Sendable {
        public var total: Int
        public var correct: Int
        public var uncertain: Int
        public var wrong: Int
        public var ruleHits: [String: Int]
        public var confusions: [String: Int]

        public var accuracy: Double { total > 0 ? Double(correct) / Double(total) : 0 }
        public var uncertainRate: Double { total > 0 ? Double(uncertain) / Double(total) : 0 }
    }

    public static func evaluate(cases: [Case], classifier: LocalScreenClassifier? = nil) -> Report {
        var correct = 0, uncertain = 0, wrong = 0
        var ruleHits: [String: Int] = [:]
        var confusions: [String: Int] = [:]

        for c in cases {
            var predicted: String?
            var ruleID: String?
            let hardInput = ScreenClassificationPolicy.EvalInput(category: nil, app: c.app, title: c.title, text: c.text, source: .model)
            if let hard = ScreenClassificationPolicy.rules.first(where: { $0.stage == .hardInvariant && $0.apply(hardInput) != nil }),
               let decision = hard.apply(hardInput) {
                predicted = decision.uncertain ? nil : decision.category
                ruleID = hard.id
            } else if let pred = classifier?.predict(app: c.app, bundle: c.bundle, title: c.title, text: c.text) {
                predicted = pred.category
                ruleID = "local-knn"
            } else {
                let res = ScreenClassificationPolicy.evaluateWithTrace(category: c.modelProposal, app: c.app, title: c.title, text: c.text)
                predicted = res.decision.uncertain ? nil : res.decision.category
                ruleID = res.ruleID
            }
            if let ruleID { ruleHits[ruleID, default: 0] += 1 }
            if let predicted {
                if predicted == c.truth { correct += 1 }
                else {
                    wrong += 1
                    confusions["\(predicted) -> \(c.truth)", default: 0] += 1
                }
            } else {
                uncertain += 1
            }
        }
        return Report(total: cases.count, correct: correct, uncertain: uncertain, wrong: wrong,
                      ruleHits: ruleHits, confusions: confusions)
    }
}
