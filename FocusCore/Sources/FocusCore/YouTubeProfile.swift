import Foundation

/// Compiles the user's YouTube "by-hand" hide/open log (`Focus/youtube/feed-log.jsonl`)
/// into a personalized, backtested taste profile (`Focus/youtube/profile.json`) that
/// sharpens both instant rule filtering and Grok batch judging.
public struct YouTubeTasteProfile: Codable, Equatable, Sendable {
    public var compiledAt: Date
    public var model: String
    public var rubric: String
    public var hideChannels: [String: String]
    public var keepChannels: [String]
    public var hideMarks: [Mark]
    public var keepMarks: [String]
    public var backtest: Backtest?
    public var sourceHideCount: Int
    public var sourceOpenCount: Int

    public struct Mark: Codable, Equatable, Sendable {
        public var mark: String
        public var why: String
        public init(mark: String, why: String) { self.mark = mark; self.why = why }
    }

    public struct Backtest: Codable, Equatable, Sendable {
        public var heldOutHides: Int
        public var caughtHides: Int
        public var heldOutOpens: Int
        public var falsePositives: [String]

        public var hideRecall: Double { heldOutHides > 0 ? Double(caughtHides) / Double(heldOutHides) : 0 }
        public var openPrecision: Double {
            heldOutOpens > 0 ? Double(heldOutOpens - falsePositives.count) / Double(heldOutOpens) : 1
        }
    }

    public init(compiledAt: Date = Date(), model: String = "", rubric: String = "",
                hideChannels: [String: String] = [:], keepChannels: [String] = [],
                hideMarks: [Mark] = [], keepMarks: [String] = [], backtest: Backtest? = nil,
                sourceHideCount: Int = 0, sourceOpenCount: Int = 0) {
        self.compiledAt = compiledAt; self.model = model; self.rubric = rubric
        self.hideChannels = hideChannels; self.keepChannels = keepChannels
        self.hideMarks = hideMarks; self.keepMarks = keepMarks; self.backtest = backtest
        self.sourceHideCount = sourceHideCount; self.sourceOpenCount = sourceOpenCount
    }
}

public enum YouTubeFilterTrainer {
    public struct LogRow: Equatable, Sendable {
        public var event: String
        public var id: String?
        public var title: String
        public var channel: String
        public var at: String
    }

    public struct Dataset: Equatable, Sendable {
        public var hiddenVideos: [YouTubeFeed.Video]
        public var openedVideos: [YouTubeFeed.Video]
        public var skippedVideos: [YouTubeFeed.Video]
        public var hiddenChannels: [String]

        public init(hiddenVideos: [YouTubeFeed.Video] = [],
                    openedVideos: [YouTubeFeed.Video] = [],
                    skippedVideos: [YouTubeFeed.Video] = [],
                    hiddenChannels: [String] = []) {
            self.hiddenVideos = hiddenVideos
            self.openedVideos = openedVideos
            self.skippedVideos = skippedVideos
            self.hiddenChannels = hiddenChannels
        }

        public var totalSignals: Int { hiddenVideos.count + openedVideos.count + hiddenChannels.count }
    }

    public static func parseLog(_ jsonl: String) -> [LogRow] {
        jsonl.split(separator: "\n").compactMap { line in
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let event = obj["event"] as? String else { return nil }
            return LogRow(event: event,
                          id: obj["id"] as? String,
                          title: obj["title"] as? String ?? "",
                          channel: obj["channel"] as? String ?? "",
                          at: obj["at"] as? String ?? "")
        }
    }

    public static func buildDataset(from rows: [LogRow]) -> Dataset {
        var hiddenIDs = Set<String>()
        var openedIDs = Set<String>()
        var hiddenChannelKeys = Set<String>()
        var channelNameByKey: [String: String] = [:]
        var videoByID: [String: YouTubeFeed.Video] = [:]

        for r in rows {
            let ck = YouTubeFeed.channelKey(r.channel)
            if !ck.isEmpty && !r.channel.isEmpty { channelNameByKey[ck] = r.channel }
            if let id = r.id, !id.isEmpty, !r.title.isEmpty {
                videoByID[id] = YouTubeFeed.Video(id: id, title: r.title, channel: r.channel)
            }
            switch r.event {
            case "hide":
                if let id = r.id { hiddenIDs.insert(id) }
            case "unhide":
                if let id = r.id { hiddenIDs.remove(id) }
            case "open":
                if let id = r.id { openedIDs.insert(id) }
            case "hideChannel":
                if !ck.isEmpty { hiddenChannelKeys.insert(ck) }
            case "unhideChannel":
                if !ck.isEmpty { hiddenChannelKeys.remove(ck) }
            default:
                break
            }
        }
        openedIDs.subtract(hiddenIDs)
        let hidden = hiddenIDs.compactMap { videoByID[$0] }.sorted { $0.id < $1.id }
        let opened = openedIDs.compactMap { videoByID[$0] }.sorted { $0.id < $1.id }
        let skipped = videoByID.values.filter { !hiddenIDs.contains($0.id) && !openedIDs.contains($0.id) }
            .sorted { $0.id < $1.id }
        let channels = hiddenChannelKeys.compactMap { channelNameByKey[$0] }.sorted()
        return Dataset(hiddenVideos: hidden, openedVideos: opened, skippedVideos: skipped, hiddenChannels: channels)
    }

    /// Deterministic 80/20 split for held-out validation.
    public static func split(_ dataset: Dataset) -> (train: Dataset, holdout: Dataset) {
        func partition<T>(_ items: [T]) -> ([T], [T]) {
            var tr: [T] = [], ho: [T] = []
            for (i, item) in items.enumerated() {
                if items.count >= 5 && i % 5 == 4 { ho.append(item) } else { tr.append(item) }
            }
            return (tr, ho)
        }
        let (hTr, hHo) = partition(dataset.hiddenVideos)
        let (oTr, oHo) = partition(dataset.openedVideos)
        let (sTr, sHo) = partition(dataset.skippedVideos)
        return (
            Dataset(hiddenVideos: hTr, openedVideos: oTr, skippedVideos: sTr, hiddenChannels: dataset.hiddenChannels),
            Dataset(hiddenVideos: hHo, openedVideos: oHo, skippedVideos: sHo, hiddenChannels: dataset.hiddenChannels)
        )
    }

    public static var compilerSystem: String {
        let profile = WorkspaceTaxonomy.active
        let who = profile.isLegacyPersonalInstall ? "a Yale CS student" : profile.personaSummary
        return """
        You are compiling a personal YouTube feed filter for \(who) from their real hide/open history.
        Study the hidden videos, hidden channels, and opened videos below. Synthesize:
        1. rubric: a concise 3-6 sentence judging rubric explaining what this user wants to keep vs hide, focusing on nuanced boundaries evident in their choices.
        2. hideChannels: channels clearly worth auto-hiding (object mapping channel name -> 1-2 word reason like "clickbait", "politics", "gaming"). Never include channels whose videos appear in OPENED.
        3. keepChannels: high-signal channels appearing in OPENED that should always pass.
        4. hideMarks: specific whole-word title phrases (2-4 words or unambiguous nouns, lowercase) that reliably catch hidden videos WITHOUT matching opened videos. Each has mark + 1-2 word why.
        5. keepMarks: lowercase title phrases reliably associated with opened videos.
        Be conservative on hideMarks so false positives on opened videos stay near zero. Return JSON only.
        """
    }

    public static let compilerSchema: [String: Any] = [
        "type": "object",
        "additionalProperties": false,
        "required": ["rubric", "hideChannels", "keepChannels", "hideMarks", "keepMarks"],
        "properties": [
            "rubric": ["type": "string"],
            "hideChannels": [
                "type": "array",
                "items": [
                    "type": "object", "additionalProperties": false,
                    "required": ["channel", "why"],
                    "properties": ["channel": ["type": "string"], "why": ["type": "string"]],
                ],
            ],
            "keepChannels": ["type": "array", "items": ["type": "string"]],
            "hideMarks": [
                "type": "array",
                "items": [
                    "type": "object", "additionalProperties": false,
                    "required": ["mark", "why"],
                    "properties": ["mark": ["type": "string"], "why": ["type": "string"]],
                ],
            ],
            "keepMarks": ["type": "array", "items": ["type": "string"]],
        ],
    ]

    public static func compilerPrompt(for train: Dataset) -> String {
        var lines: [String] = []
        lines.append("EXPLICITLY HIDDEN CHANNELS (\(train.hiddenChannels.count)):")
        lines.append(train.hiddenChannels.isEmpty ? "(none)" : train.hiddenChannels.prefix(80).joined(separator: ", "))
        lines.append("\nHIDDEN VIDEOS (\(train.hiddenVideos.count)):")
        for v in train.hiddenVideos.prefix(160) {
            lines.append("- [\(v.channel)] \(v.title)")
        }
        lines.append("\nOPENED / WANTED VIDEOS (\(train.openedVideos.count)):")
        for v in train.openedVideos.prefix(120) {
            lines.append("- [\(v.channel)] \(v.title)")
        }
        if !train.skippedVideos.isEmpty {
            lines.append("\nSEEN AND IGNORED SAMPLE (\(min(40, train.skippedVideos.count)) of \(train.skippedVideos.count)):")
            for v in train.skippedVideos.prefix(40) {
                lines.append("- [\(v.channel)] \(v.title)")
            }
        }
        return lines.joined(separator: "\n")
    }

    public static func parseCompiled(_ json: Data, model: String, dataset: Dataset) throws -> YouTubeTasteProfile {
        guard let obj = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any],
              let rubric = obj["rubric"] as? String else { throw XAIClient.Failure.malformed }
        var hideCh: [String: String] = [:]
        if let arr = obj["hideChannels"] as? [[String: Any]] {
            for item in arr {
                guard let ch = item["channel"] as? String, !ch.isEmpty else { continue }
                let key = YouTubeFeed.channelKey(ch)
                guard !key.isEmpty else { continue }
                hideCh[key] = (item["why"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "taste"
            }
        }
        let keepCh = ((obj["keepChannels"] as? [String]) ?? []).map(YouTubeFeed.channelKey).filter { !$0.isEmpty }
        var hideMarks: [YouTubeTasteProfile.Mark] = []
        if let arr = obj["hideMarks"] as? [[String: Any]] {
            for item in arr {
                guard let mark = (item["mark"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                      mark.count >= 3 else { continue }
                let why = (item["why"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "taste"
                hideMarks.append(.init(mark: mark, why: why))
            }
        }
        let keepMarks = ((obj["keepMarks"] as? [String]) ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { $0.count >= 3 }
        // Guard: never let a compiled rule auto-hide a channel the user opened.
        let openedChannelKeys = Set(dataset.openedVideos.map { YouTubeFeed.channelKey($0.channel) })
        for k in openedChannelKeys { hideCh.removeValue(forKey: k) }

        return YouTubeTasteProfile(compiledAt: Date(), model: model, rubric: rubric,
                                   hideChannels: hideCh, keepChannels: Array(Set(keepCh)).sorted(),
                                   hideMarks: hideMarks, keepMarks: Array(Set(keepMarks)).sorted(),
                                   sourceHideCount: dataset.hiddenVideos.count + dataset.hiddenChannels.count,
                                   sourceOpenCount: dataset.openedVideos.count)
    }

    public static func backtest(profile: YouTubeTasteProfile, holdout: Dataset, userChannelRules: [String: Bool] = [:]) -> YouTubeTasteProfile.Backtest {
        var caught = 0
        for v in holdout.hiddenVideos {
            if let verdict = YouTubeFeed.quick(v, rules: userChannelRules, profile: profile), !verdict.keep {
                caught += 1
            }
        }
        var falsePositives: [String] = []
        for v in holdout.openedVideos {
            if let verdict = YouTubeFeed.quick(v, rules: userChannelRules, profile: profile), !verdict.keep {
                falsePositives.append(v.title)
            }
        }
        return YouTubeTasteProfile.Backtest(heldOutHides: holdout.hiddenVideos.count,
                                            caughtHides: caught,
                                            heldOutOpens: holdout.openedVideos.count,
                                            falsePositives: falsePositives)
    }
}
