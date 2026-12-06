#if FOCUS_LOCAL
import AVFoundation
import Foundation

struct VocabDefinition: Codable, Hashable {
    let partOfSpeech: String
    let definition: String
    let example: String?
    var synonyms: [String] = []
    var antonyms: [String] = []
}

enum VocabMastery: Int, Codable, CaseIterable, Comparable {
    case recognized, effortful, easy, spontaneous

    static func < (a: VocabMastery, b: VocabMastery) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .recognized: return "Recognized"
        case .effortful: return "Retrieved with effort"
        case .easy: return "Retrieved easily"
        case .spontaneous: return "Used spontaneously"
        }
    }

    var shortLabel: String {
        switch self {
        case .recognized: return "Recognized"
        case .effortful: return "With effort"
        case .easy: return "Easy"
        case .spontaneous: return "Spontaneous"
        }
    }
}

enum VocabRecallGrade: String, Codable, CaseIterable {
    case missed, hinted, effortful, easy

    var label: String {
        switch self {
        case .missed: return "Missed"
        case .hinted: return "With a hint"
        case .effortful: return "With effort"
        case .easy: return "Easily"
        }
    }
}

struct VocabPractice: Codable, Hashable {
    var mastery: VocabMastery = .recognized
    var step: Int = 0
    var due: Date? = nil
    var lastReviewed: Date? = nil
    var reviews: Int = 0
    var lapses: Int = 0
    var spontaneousUses: Int = 0
    var focus: Bool = false
    var recentSituations: [String] = []
    var confusables: [String] = []

    static let intervals: [Double] = [1, 3, 7, 14, 30, 60]

    var isNew: Bool { due == nil }

    func isDue(at now: Date = Date()) -> Bool {
        guard let due else { return true }
        return due <= now
    }

    mutating func record(_ grade: VocabRecallGrade, situation: String?, now: Date = Date()) {
        reviews += 1
        lastReviewed = now
        let day: TimeInterval = 86_400
        let interval = Self.intervals[min(step, Self.intervals.count - 1)]

        switch grade {
        case .missed:
            lapses += 1
            step = 0
            mastery = .recognized
            due = now.addingTimeInterval(10 * 60)
        case .hinted:
            step = max(step - 1, 0)
            mastery = min(mastery, .effortful)
            due = now.addingTimeInterval(day)
        case .effortful:
            step += 1
            if mastery != .spontaneous { mastery = .effortful }
            due = now.addingTimeInterval(max(1, (interval * 0.6).rounded()) * day)
        case .easy:
            step += 1
            mastery = max(mastery, .easy)
            due = now.addingTimeInterval(interval * day)
        }

        if let situation, !situation.isEmpty {
            recentSituations = Array(([String(situation.prefix(240))] + recentSituations).prefix(6))
        }
    }

    mutating func recordSpontaneousUse(now: Date = Date()) {
        spontaneousUses += 1
        mastery = .spontaneous
        lastReviewed = now
        step = max(step, 3)
        let next = now.addingTimeInterval(Self.intervals[min(step, Self.intervals.count - 1)] * 86_400)
        if let due, due > next { return }
        due = next
    }

    enum CodingKeys: String, CodingKey {
        case mastery, step, due, lastReviewed, reviews, lapses, spontaneousUses, focus, recentSituations, confusables
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mastery = try c.decodeIfPresent(VocabMastery.self, forKey: .mastery) ?? .recognized
        step = try c.decodeIfPresent(Int.self, forKey: .step) ?? 0
        due = try c.decodeIfPresent(Date.self, forKey: .due)
        lastReviewed = try c.decodeIfPresent(Date.self, forKey: .lastReviewed)
        reviews = try c.decodeIfPresent(Int.self, forKey: .reviews) ?? 0
        lapses = try c.decodeIfPresent(Int.self, forKey: .lapses) ?? 0
        spontaneousUses = try c.decodeIfPresent(Int.self, forKey: .spontaneousUses) ?? 0
        focus = try c.decodeIfPresent(Bool.self, forKey: .focus) ?? false
        recentSituations = try c.decodeIfPresent([String].self, forKey: .recentSituations) ?? []
        confusables = try c.decodeIfPresent([String].self, forKey: .confusables) ?? []
    }
}

struct VocabWord: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var term: String
    var phonetic: String?
    var audioURL: String? = nil
    var definitions: [VocabDefinition]
    var addedAt: Date = Date()
    var practice: VocabPractice = VocabPractice()

    var primaryDefinition: String {
        definitions.first?.definition ?? "No definition saved."
    }

    var primaryExample: String? {
        definitions.compactMap(\.example).first { !$0.isEmpty }
    }

    var primaryPartOfSpeech: String? {
        definitions.first?.partOfSpeech
    }

    var allSynonyms: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for d in definitions {
            for s in d.synonyms where !seen.contains(s.lowercased()) {
                seen.insert(s.lowercased())
                out.append(s)
            }
        }
        return out
    }

    var allAntonyms: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for d in definitions {
            for s in d.antonyms where !seen.contains(s.lowercased()) {
                seen.insert(s.lowercased())
                out.append(s)
            }
        }
        return out
    }

    enum CodingKeys: String, CodingKey {
        case id, term, phonetic, audioURL, definitions, addedAt, practice
    }

    init(
        id: UUID = UUID(),
        term: String,
        phonetic: String? = nil,
        audioURL: String? = nil,
        definitions: [VocabDefinition],
        addedAt: Date = Date(),
        practice: VocabPractice = VocabPractice()
    ) {
        self.id = id
        self.term = term
        self.phonetic = phonetic
        self.audioURL = audioURL
        self.definitions = definitions
        self.addedAt = addedAt
        self.practice = practice
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        term = try c.decode(String.self, forKey: .term)
        phonetic = try c.decodeIfPresent(String.self, forKey: .phonetic)
        audioURL = try c.decodeIfPresent(String.self, forKey: .audioURL)
        definitions = try c.decode([VocabDefinition].self, forKey: .definitions)
        addedAt = try c.decodeIfPresent(Date.self, forKey: .addedAt) ?? Date()
        practice = try c.decodeIfPresent(VocabPractice.self, forKey: .practice) ?? VocabPractice()
    }
}

/// Loose inflection matcher ("sardonic" ↔ "sardonically") while preventing collisions
/// between distinct words both on the user's list ("presume" vs "presumptuous").
enum VocabMatcher {
    static func normalize(_ s: String) -> String {
        s.lowercased()
            .folding(options: .diacriticInsensitive, locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    static func matches(_ input: String, term: String, otherTerms: [String] = []) -> Bool {
        let a = normalize(input), b = normalize(term)
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        if otherTerms.contains(where: { normalize($0) == a }) { return false }
        let shared = zip(a, b).prefix(while: { $0 == $1 }).count
        let shorter = min(a.count, b.count)
        return shorter >= 4 && shared >= max(4, shorter - 3)
    }

    static func ranges(of term: String, in text: String, otherTerms: [String] = []) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { sub, range, _, _ in
            if let sub, matches(sub, term: term, otherTerms: otherTerms) { out.append(range) }
        }
        return out
    }

    static func mask(_ term: String, in text: String, otherTerms: [String] = []) -> String {
        var result = ""
        var cursor = text.startIndex
        for r in ranges(of: term, in: text, otherTerms: otherTerms) {
            result += text[cursor..<r.lowerBound]
            result += "_____"
            cursor = r.upperBound
        }
        result += text[cursor..<text.endIndex]
        return result
    }
}

enum VocabDictionaryError: LocalizedError {
    case notFound
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notFound: return "No definition found."
        case .network(let m): return m
        }
    }
}

enum VocabDictionaryAPI {
    private struct APIEntry: Decodable {
        let word: String
        let phonetic: String?
        let phonetics: [APIPhonetic]?
        let meanings: [Meaning]
    }
    private struct APIPhonetic: Decodable {
        let text: String?
        let audio: String?
    }
    private struct Meaning: Decodable {
        let partOfSpeech: String
        let definitions: [APIDefinition]
        let synonyms: [String]?
        let antonyms: [String]?
    }
    private struct APIDefinition: Decodable {
        let definition: String
        let example: String?
        let synonyms: [String]?
        let antonyms: [String]?
    }

    static func lookup(_ term: String) async throws -> VocabWord {
        let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty,
              let encoded = cleaned.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://api.dictionaryapi.dev/api/v2/entries/en/\(encoded)")
        else { throw VocabDictionaryError.network("Invalid term.") }

        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else {
            throw VocabDictionaryError.network("No response from dictionary.")
        }
        if http.statusCode == 404 { throw VocabDictionaryError.notFound }
        guard (200..<300).contains(http.statusCode) else {
            throw VocabDictionaryError.network("HTTP \(http.statusCode)")
        }

        let entries = try JSONDecoder().decode([APIEntry].self, from: data)
        guard let first = entries.first else { throw VocabDictionaryError.notFound }

        var defs: [VocabDefinition] = []
        for meaning in entries.flatMap(\.meanings) {
            let posSyns = meaning.synonyms ?? []
            let posAnts = meaning.antonyms ?? []
            for d in meaning.definitions {
                let syns = Array(Set((d.synonyms ?? []) + posSyns)).sorted()
                let ants = Array(Set((d.antonyms ?? []) + posAnts)).sorted()
                defs.append(VocabDefinition(
                    partOfSpeech: meaning.partOfSpeech,
                    definition: d.definition,
                    example: d.example,
                    synonyms: syns,
                    antonyms: ants
                ))
            }
        }

        let audio = entries
            .compactMap(\.phonetics)
            .flatMap { $0 }
            .compactMap(\.audio)
            .first { !$0.isEmpty }

        return VocabWord(term: first.word, phonetic: first.phonetic, audioURL: audio, definitions: defs)
    }
}

@MainActor
final class VocabPronunciation {
    static let shared = VocabPronunciation()

    private var player: AVPlayer?
    private var failureObserver: NSObjectProtocol?
    private let synthesizer = AVSpeechSynthesizer()

    func play(word: VocabWord) {
        if let urlString = word.audioURL, let url = URL(string: urlString) {
            playRemote(url: url, fallbackText: word.term)
        } else {
            speak(word.term)
        }
    }

    private func playRemote(url: URL, fallbackText: String) {
        if let obs = failureObserver {
            NotificationCenter.default.removeObserver(obs)
            failureObserver = nil
        }
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        self.player = p
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if let obs = self.failureObserver {
                    NotificationCenter.default.removeObserver(obs)
                    self.failureObserver = nil
                }
                self.speak(fallbackText)
            }
        }
        p.play()
    }

    private func speak(_ text: String) {
        let utt = AVSpeechUtterance(string: text)
        utt.voice = AVSpeechSynthesisVoice(language: "en-US")
        utt.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        synthesizer.speak(utt)
    }
}
#endif
