import Foundation

/// Maps a user's plain-English one-sentence off-Mac description (e.g. "went to the gym",
/// "had lunch", "quantum mechanics lecture", "worked on stat mech pset on paper")
/// to one of their active Focus categories.
///
/// Runs instantly offline with deterministic rules first so everyday activities never fail
/// even when Apple Intelligence or Cloud AI is unavailable, with an optional fast Grok fallback.
public enum AwayDescriptionClassifier {
    private struct PatternRule {
        let target: String
        let phrases: [String]
        let words: [String]
    }

    private static let lifeRules: [PatternRule] = [
        PatternRule(
            target: "Exercise",
            phrases: [
                "work out", "worked out", "working out", "hit the gym", "at the gym", "to the gym",
                "went for a run", "go for a run", "bike ride", "went climbing", "went swimming",
                "weight lifting", "lifting weights", "strength training", "physical therapy",
                "played basketball", "played tennis", "played soccer", "played squash", "played pickleball",
            ],
            words: [
                "gym", "workout", "workouts", "exercise", "exercised", "exercising",
                "lift", "lifted", "lifting", "weights", "run", "ran", "running", "jog", "jogged", "jogging",
                "swim", "swam", "swimming", "climb", "climbed", "climbing", "boulder", "bouldering",
                "yoga", "pilates", "cardio", "rowing", "hike", "hiked", "hiking", "cycling",
                "basketball", "tennis", "soccer", "squash", "boxing", "crossfit", "treadmill", "peloton",
            ]
        ),
        PatternRule(
            target: "Sleep",
            phrases: [
                "went to bed", "went to sleep", "took a nap", "take a nap", "power nap",
                "fell asleep", "dozed off", "slept in",
            ],
            words: [
                "sleep", "slept", "sleeping", "nap", "napped", "napping", "asleep", "dozed", "bedtime",
            ]
        ),
        PatternRule(
            target: "Class",
            phrases: [
                "in class", "went to class", "had class", "attended class", "office hours",
                "group meeting", "lab meeting", "advisor meeting", "meeting with advisor",
                "problem session", "discussion section", "ta section", "journal club",
            ],
            words: [
                "lecture", "lectures", "seminar", "seminars", "colloquium", "recitation", "class", "classes",
            ]
        ),
        PatternRule(
            target: "Meals",
            phrases: [
                "grabbed food", "got food", "made food", "cooked dinner", "made dinner", "made lunch",
                "made breakfast", "got coffee", "grabbed coffee", "dining hall", "went to eat",
                "ate lunch", "ate dinner", "ate breakfast", "had lunch", "had dinner", "had breakfast",
                "had brunch", "got lunch", "got dinner", "got breakfast",
            ],
            words: [
                "breakfast", "lunch", "dinner", "brunch", "meal", "meals", "ate", "eating",
                "cook", "cooked", "cooking", "snack", "coffee", "cafe", "restaurant", "cafeteria", "food",
            ]
        ),
        PatternRule(
            target: "Commute",
            phrases: [
                "walked home", "walked to", "walking to", "walking home", "biked home", "biked to",
                "drove home", "drove to", "driving to", "on the bus", "on the train", "on bart",
                "to campus", "from campus", "to the lab", "from the lab", "to work", "from work",
            ],
            words: [
                "commute", "commuted", "commuting", "transit", "bus", "bart", "subway", "metro",
                "train", "uber", "lyft", "drove", "driving", "airport", "flight",
            ]
        ),
        PatternRule(
            target: "Chores",
            phrases: [
                "grocery store", "grocery shopping", "did laundry", "doing laundry", "did dishes",
                "doing dishes", "cleaned apartment", "cleaned room", "cleaned kitchen",
                "ran errands", "running errands", "post office", "dry cleaning", "doctor appointment",
                "dentist appointment", "got a haircut", "went shopping",
            ],
            words: [
                "chore", "chores", "groceries", "grocery", "laundry", "cleaned", "cleaning",
                "dishes", "errand", "errands", "haircut", "dentist", "doctor", "pharmacy",
                "tidied", "vacuum", "vacuumed", "trash", "cleaning",
            ]
        ),
        PatternRule(
            target: "Social",
            phrases: [
                "hung out", "hanging out", "with friends", "with family", "with roommate",
                "with roommates", "called mom", "called dad", "called brother", "called my",
                "phone call", "caught up with", "chatted with", "talked with", "grabbed drinks",
                "went out with",
            ],
            words: [
                "hangout", "friends", "friend", "party", "drinks", "bar", "facetime", "family",
                "date", "visiting", "visited", "socializing", "social",
            ]
        ),
        PatternRule(
            target: "Leisure",
            phrases: [
                "watched tv", "watching tv", "watched a movie", "watching a movie", "watched news",
                "watching news", "reading news", "read the news", "video games", "played games",
                "on facebook", "on reddit", "on youtube", "on twitter", "on instagram", "on tiktok",
                "watched sports", "watched football", "watched basketball", "watched soccer",
                "messed around", "fucked around", "scrolled",
            ],
            words: [
                "news", "facebook", "youtube", "netflix", "hulu", "tv", "movie", "movies",
                "gaming", "games", "scrolling", "scrolled", "reddit", "twitter", "tiktok",
                "instagram", "chilled", "chilling", "relaxed", "relaxing", "podcast", "leisure",
            ]
        ),
        PatternRule(
            target: "Admin",
            phrases: [
                "checked email", "answered emails", "answering emails", "paid bills", "paying bills",
                "filled out forms", "course registration", "booked flights", "scheduled",
            ],
            words: [
                "email", "emails", "inbox", "forms", "paperwork", "taxes", "bills",
                "reimbursement", "admin", "logistics", "appointment", "lease", "rent",
            ]
        ),
        PatternRule(
            target: "Journaling",
            phrases: ["wrote in journal", "journal entry", "daily reflection"],
            words: ["journal", "journaled", "journaling", "diary", "reflected", "reflection"]
        ),
        PatternRule(
            target: "Reading",
            phrases: ["read a book", "reading a book", "read a chapter", "reading an article", "read an essay"],
            words: ["book", "novel", "essay", "biography", "kindle", "reading"]
        ),
        PatternRule(
            target: "Break",
            phrases: ["took a break", "taking a break", "short break", "took a shower", "took a walk", "went for a walk"],
            words: ["break", "rest", "rested", "resting", "shower", "showered", "walk", "walked", "stretched"]
        ),
    ]

    /// Fast deterministic classification of a plain-English off-Mac sentence.
    /// Returns a category guaranteed to exist in `categories`, or `nil` if ambiguous.
    public static func classify(_ rawText: String, categories: [String], lifeTags: Set<String> = FocusCategories.lifeTags) -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !categories.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        let words = Set(lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty })

        func pick(_ desired: String) -> String? {
            categories.first { $0.caseInsensitiveCompare(desired) == .orderedSame }
        }

        // 1. Direct match against a category name (e.g. "worked on quantum mechanics on paper",
        //    "stat mech pset", "research calculations", "exercise").
        //    Exception: if the sentence explicitly says "lecture" / "class" / "seminar" and "Class" is available,
        //    prefer "Class" over the subject category so attending a lecture logs as Class.
        let attendingClass = containsAnyPhrase(lower, ["in class", "went to class", "had class", "attended class", "office hours"])
            || !words.isDisjoint(with: ["lecture", "lectures", "seminar", "colloquium", "recitation"])
        if attendingClass, let cls = pick("Class") {
            return cls
        }

        let focusCategories = categories.filter { $0 != "Break" && !lifeTags.contains($0) }
        if let matchedFocus = matchFocusCategory(lower: lower, words: words, focusCategories: focusCategories) {
            return matchedFocus
        }

        // 2. Match well-known everyday life categories (Exercise, Sleep, Class, Meals, Commute, Chores,
        //    Social, Leisure, Admin, Journaling, Reading, Break).
        //    If both Meals and Social appear ("dinner with friends"), Meals or Social are both sensible;
        //    check Social phrases like "with friends" / "drinks" / "party" vs pure meal words.
        let explicitSocialMeal = lower.contains("with friends") || lower.contains("with family") || lower.contains("drinks with")
        if explicitSocialMeal, let social = pick("Social") {
            return social
        }

        for rule in lifeRules {
            guard let target = pick(rule.target) else { continue }
            if containsAnyPhrase(lower, rule.phrases) || !words.isDisjoint(with: rule.words) {
                return target
            }
        }

        // 3. Paper/whiteboard study mentions with no specific class name → primary focus category.
        let studyOfflinePhrases = ["on paper", "whiteboard", "problem set", "pset", "derivation", "derivations",
                                   "textbook", "homework", "studying", "studied", "flashcards", "ipad"]
        if containsAnyPhrase(lower, studyOfflinePhrases), let primary = focusCategories.first {
            return primary
        }

        return nil
    }

    /// Optional fast Grok fallback when deterministic matching and Apple Intelligence both return nil.
    public static func classifyWithGrok(
        _ rawText: String,
        categories: [String],
        grokClient: XAIClient
    ) async -> String? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !categories.isEmpty else { return nil }
        let system = """
        Classify a user's short off-Mac activity note into EXACTLY ONE category from the allowed list.
        Rules:
        - Gym / working out / running / sports = Exercise
        - Breakfast / lunch / dinner / eating / coffee = Meals
        - Sleeping / napping = Sleep
        - Attending a lecture / seminar / group meeting = Class
        - Reading or watching news / Facebook / TV / scrolling / relaxing = Leisure
        - Email / errands / forms / scheduling = Admin
        - Studying a subject on paper/iPad/whiteboard = the matching focus category
        Return strict JSON only.
        """
        let schema: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["category"],
            "properties": [
                "category": ["type": "string", "enum": categories],
            ],
        ]
        struct Reply: Decodable { var category: String }
        let prompt = "Allowed categories: \(categories.joined(separator: ", "))\nUser note: \(String(trimmed.prefix(300)))"
        guard let reply = try? await grokClient.complete(
            model: XAIClient.Model.fast,
            system: system,
            text: prompt,
            schema: schema,
            reasoningEffort: "low",
            maxOutputTokens: 60,
            timeout: 10
        ), let decoded = try? JSONDecoder().decode(Reply.self, from: reply.json) else {
            return nil
        }
        return categories.first { $0.caseInsensitiveCompare(decoded.category) == .orderedSame }
    }

    private static func matchFocusCategory(lower: String, words: Set<String>, focusCategories: [String]) -> String? {
        let stopTokens: Set<String> = ["and", "the", "for", "with", "of", "in", "to", "intro", "advanced", "general", "work", "deep"]
        var best: (category: String, score: Int)?
        for cat in focusCategories {
            let catLow = cat.lowercased()
            if lower.contains(catLow) {
                let score = 100 + catLow.count
                if best == nil || score > best!.score { best = (cat, score) }
                continue
            }
            let catTokens = catLow.components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { $0.count >= 3 && !stopTokens.contains($0) }
            let hits = catTokens.filter { tok in
                words.contains(tok) || words.contains(where: { $0.hasPrefix(tok) || (tok.count >= 5 && tok.hasPrefix($0) && $0.count >= 4) })
            }.count
            if hits > 0 {
                let score = hits * 20
                if best == nil || score > best!.score { best = (cat, score) }
            }
            // Common abbreviations ("qm" → Quantum Mechanics, "stat mech" → Statistical Mechanics)
            if catLow.contains("quantum"), (words.contains("qm") || words.contains("quantum") || words.contains("sakurai") || words.contains("griffiths")) {
                let score = 50
                if best == nil || score > best!.score { best = (cat, score) }
            }
            if catLow.contains("stat") && catLow.contains("mech"),
               (lower.contains("stat mech") || words.contains("statmech") || words.contains("boltzmann") || words.contains("thermodynamics")) {
                let score = 50
                if best == nil || score > best!.score { best = (cat, score) }
            }
        }
        return best?.category
    }

    private static func containsAnyPhrase(_ lower: String, _ phrases: [String]) -> Bool {
        phrases.contains { phrase in
            let pattern = #"\b"# + NSRegularExpression.escapedPattern(for: phrase) + #"\b"#
            return lower.range(of: pattern, options: .regularExpression) != nil
        }
    }
}
