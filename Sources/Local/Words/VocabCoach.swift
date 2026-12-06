#if FOCUS_LOCAL
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

struct VocabSituation: Hashable {
    var scenario: String
    var question: String
}

struct VocabSentenceFeedback: Hashable {
    var usesCorrectly: Bool
    var feedback: String
    var improved: String?
}

struct VocabDiscrimination: Hashable {
    var scenario: String
    var options: [String]
}

struct VocabUsageVerdict: Hashable {
    var term: String
    var appropriate: Bool
    var note: String
}

#if canImport(FoundationModels)
@available(macOS 26.0, *)
@Generable
private struct VocabGeneratedSituation {
    @Guide(description: "A vivid, concrete scenario of 1 to 3 sentences that a reader would naturally sum up with the target word. It must NOT contain the target word or any form of it.")
    var scenario: String
    @Guide(description: "A short question that asks for the single word capturing the scenario, without giving it away, e.g. 'What word describes how he responded?'")
    var question: String
}

@available(macOS 26.0, *)
@Generable
private struct VocabGeneratedFeedback {
    @Guide(description: "True only if the sentence uses the target word with its correct meaning and grammar.")
    var usesCorrectly: Bool
    @Guide(description: "One or two sentences of specific, direct feedback about how the word was used. Address the writer as 'you'.")
    var feedback: String
    @Guide(description: "A rewritten version of the writer's sentence that is more natural or precise and still uses the target word. Only the sentence itself, no commentary. Empty string if the original is already good.")
    var improved: String
}

@available(macOS 26.0, *)
@Generable
private struct VocabGeneratedConfusables {
    @Guide(description: "Single English words that are near-synonyms people often confuse with the target word, in the same part of speech. Never the target word itself.", .count(3))
    var words: [String]
}

@available(macOS 26.0, *)
@Generable
private struct VocabGeneratedDiscrimination {
    @Guide(description: "A 2 to 3 sentence scenario containing exactly one blank written as _____ where the target word is the most precise fit, although the alternatives might seem plausible. None of the candidate words may appear.")
    var scenario: String
}

@available(macOS 26.0, *)
@Generable
private struct VocabGeneratedExplanation {
    @Guide(description: "Two to four sentences explaining what distinguishes the target word from each alternative in this scenario, and whether the learner's reasoning was right. Address the learner as 'you'.")
    var explanation: String
}

@available(macOS 26.0, *)
@Generable
private struct VocabGeneratedTopic {
    @Guide(description: "A question addressed directly to the speaker ('you') about their own experiences or opinions, which they could talk about for 60 seconds. One or two sentences. It must not mention any of the target words.")
    var topic: String
}

@available(macOS 26.0, *)
@Generable
private struct VocabGeneratedVerdict {
    @Guide(description: "True if the word was used with its correct meaning in a way that fits the context.")
    var appropriate: Bool
    @Guide(description: "One short sentence on why the usage worked or did not.")
    var note: String
}
#endif

/// On-device Apple Intelligence trainer with deterministic dictionary fallbacks when unavailable.
enum VocabCoach {
    static var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability { return true }
        }
        #endif
        return false
    }

    static var unavailableReason: String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return nil
            case .unavailable(.appleIntelligenceNotEnabled): return "Apple Intelligence is turned off"
            case .unavailable(.deviceNotEligible): return "This Mac doesn't support Apple Intelligence"
            case .unavailable(.modelNotReady): return "The on-device model is still downloading"
            case .unavailable: return "The on-device model is unavailable"
            }
        }
        #endif
        return "Requires macOS 26 with Apple Intelligence"
    }

    private static let settings = [
        "an office meeting", "a family dinner", "a sports team", "a political campaign", "a historical court",
        "a science lab", "a trip abroad", "a friendship", "a novel's main character", "an online forum",
        "a negotiation over money", "a classroom", "a hospital", "a restaurant kitchen", "a courtroom",
        "a startup", "a small town", "a theater rehearsal", "a job interview", "a scientific debate",
        "a neighborhood dispute", "a wedding", "a museum", "an apartment search", "a chess tournament",
    ]

    private static func describe(_ word: VocabWord) -> String {
        let senses = word.definitions.prefix(3)
            .map { "(\($0.partOfSpeech)) \($0.definition)" }
            .joined(separator: "\n")
        return "Target word: \(word.term)\nMeanings:\n\(senses)"
    }

    #if canImport(FoundationModels)
    @available(macOS 26.0, *)
    private static func session() -> LanguageModelSession {
        LanguageModelSession(instructions: """
            You write material for a vocabulary trainer that helps an adult native English speaker \
            move words from passive recognition into active, spontaneous speech. Be concrete and \
            natural, and never use the target word where you are told not to.
            """)
    }
    #endif

    // MARK: Retrieval

    static func situation(for word: VocabWord, avoiding otherTerms: [String]) async -> VocabSituation {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            let setting = settings.randomElement()!
            let recent = word.practice.recentSituations.prefix(4).map { "- \($0)" }.joined(separator: "\n")
            let prompt = """
                \(describe(word))

                Write a new scenario set in \(setting) that a reader would sum up with "\(word.term)".
                \(recent.isEmpty ? "" : "It must be clearly different from these earlier scenarios:\n\(recent)")
                """
            if let g = try? await session().respond(
                to: prompt, generating: VocabGeneratedSituation.self,
                options: GenerationOptions(temperature: 1.0)
            ).content {
                return VocabSituation(
                    scenario: VocabMatcher.mask(word.term, in: g.scenario, otherTerms: otherTerms),
                    question: VocabMatcher.mask(word.term, in: g.question, otherTerms: otherTerms)
                )
            }
        }
        #endif
        return fallbackSituation(for: word, otherTerms: otherTerms)
    }

    static func fallbackSituation(for word: VocabWord, otherTerms: [String]) -> VocabSituation {
        var cues: [VocabSituation] = word.definitions.compactMap { d in
            guard let ex = d.example, !ex.isEmpty else { return nil }
            return VocabSituation(
                scenario: "“\(VocabMatcher.mask(word.term, in: ex, otherTerms: otherTerms))”",
                question: "Which word fills the blank?"
            )
        }
        cues += word.definitions.prefix(4).map { d in
            VocabSituation(
                scenario: VocabMatcher.mask(word.term, in: d.definition, otherTerms: otherTerms),
                question: "Which \(d.partOfSpeech) means this?"
            )
        }
        let recent = Set(word.practice.recentSituations)
        return cues.filter { !recent.contains($0.scenario) }.randomElement()
            ?? cues.randomElement()
            ?? VocabSituation(scenario: word.primaryDefinition, question: "Which word means this?")
    }

    static func feedback(on sentence: String, for word: VocabWord) async -> VocabSentenceFeedback? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            let prompt = """
                \(describe(word))

                The learner wrote this sentence to show they can use "\(word.term)":
                \(sentence)

                Judge whether it uses the word correctly and naturally.
                """
            guard let g = try? await session().respond(to: prompt, generating: VocabGeneratedFeedback.self).content
            else { return nil }
            let improved = g.improved.trimmingCharacters(in: .whitespacesAndNewlines)
            let isRewrite = !improved.isEmpty
                && improved.caseInsensitiveCompare(sentence) != .orderedSame
                && !VocabMatcher.ranges(of: word.term, in: improved).isEmpty
            return VocabSentenceFeedback(usesCorrectly: g.usesCorrectly, feedback: g.feedback, improved: isRewrite ? improved : nil)
        }
        #endif
        return nil
    }

    // MARK: Discrimination

    static func confusables(for word: VocabWord, list: [VocabWord]) async -> [String] {
        if word.practice.confusables.count >= 3 { return word.practice.confusables }
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable,
           let g = try? await session().respond(
               to: "\(describe(word))\n\nList near-synonyms that are easy to confuse with \"\(word.term)\".",
               generating: VocabGeneratedConfusables.self
           ).content {
            let words = g.words
                .map { VocabMatcher.normalize($0) }
                .filter { !$0.isEmpty && !$0.contains(" ") && !VocabMatcher.matches($0, term: word.term) }
            if words.count >= 3 { return Array(Set(words)).prefix(3).map { $0 } }
        }
        #endif
        let pos = word.primaryPartOfSpeech
        let fromList = list.filter { $0.id != word.id && $0.primaryPartOfSpeech == pos }.map(\.term).shuffled()
        let pool = word.allSynonyms.filter { !$0.contains(" ") } + fromList
        return Array(pool.filter { !VocabMatcher.matches($0, term: word.term) }.prefix(3))
    }

    static func discrimination(for word: VocabWord, confusables: [String], otherTerms: [String]) async -> VocabDiscrimination {
        let options = ([word.term] + confusables).shuffled()
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            let prompt = """
                \(describe(word))
                Alternatives: \(confusables.joined(separator: ", "))

                Write a scenario where "\(word.term)" is the most precise word for the blank.
                Set it in \(settings.randomElement()!).
                """
            for _ in 0..<2 {
                guard let g = try? await session().respond(
                    to: prompt, generating: VocabGeneratedDiscrimination.self,
                    options: GenerationOptions(temperature: 0.9)
                ).content else { continue }
                var scenario = g.scenario
                for w in [word.term] + confusables {
                    scenario = VocabMatcher.mask(w, in: scenario, otherTerms: otherTerms)
                }
                if scenario.components(separatedBy: "_____").count == 2, scenario.count <= 450 {
                    return VocabDiscrimination(scenario: scenario, options: options)
                }
            }
        }
        #endif
        let s = fallbackSituation(for: word, otherTerms: otherTerms)
        return VocabDiscrimination(scenario: s.scenario, options: options)
    }

    static func explain(choice: String, reasoning: String, word: VocabWord, scenario: String, confusables: [String]) async -> String? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            let prompt = """
                \(describe(word))
                Alternatives: \(confusables.joined(separator: ", "))
                Scenario: \(scenario)

                The learner chose "\(choice)" and explained: \(reasoning.isEmpty ? "(no explanation)" : reasoning)
                """
            return try? await session().respond(to: prompt, generating: VocabGeneratedExplanation.self).content.explanation
        }
        #endif
        return nil
    }

    // MARK: Spontaneous use

    private static let fallbackTopics = [
        "Describe someone you've worked with whose behavior surprised you.",
        "Talk about a decision you regret, and what you'd do differently.",
        "What makes a leader trustworthy, or not?",
        "Describe a heated argument you witnessed and how it resolved.",
        "Talk about how money changes the way people treat each other.",
        "Describe a time someone took credit for something they didn't do.",
        "What's a popular idea you think is wrong, and why?",
    ]

    static func topic(inviting targets: [VocabWord]) async -> String {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable, !targets.isEmpty {
            let meanings = targets.map { "- \($0.term): \($0.primaryDefinition)" }.joined(separator: "\n")
            let prompt = """
                The learner is practicing these words:
                \(meanings)

                Write one short speaking prompt (under 40 words) about a specific memory or opinion, \
                where a thoughtful answer would naturally call for several of these words. \
                Never write the words themselves in the prompt.
                """
            if let g = try? await session().respond(
                to: prompt, generating: VocabGeneratedTopic.self,
                options: GenerationOptions(temperature: 1.0)
            ).content {
                var topic = g.topic
                for t in targets { topic = VocabMatcher.mask(t.term, in: topic) }
                if !topic.contains("_____"), topic.count <= 300 { return topic }
            }
        }
        #endif
        return fallbackTopics.randomElement()!
    }

    static func judge(usageOf word: VocabWord, in excerpt: String) async -> VocabUsageVerdict? {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *), isAvailable {
            let prompt = """
                \(describe(word))

                Spoken excerpt (speech-to-text, so ignore punctuation and small transcription errors):
                \(excerpt)

                Was "\(word.term)" used with its correct meaning in a way that fits?
                """
            guard let g = try? await session().respond(to: prompt, generating: VocabGeneratedVerdict.self).content
            else { return nil }
            return VocabUsageVerdict(term: word.term, appropriate: g.appropriate, note: g.note)
        }
        #endif
        return nil
    }
}
#endif
