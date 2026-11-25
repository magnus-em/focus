import Foundation
import FocusCore

/// Compiles `Focus/youtube/feed-log.jsonl` (your by-hand hides & opens) via Grok/Claude
/// into a backtested `YouTubeTasteProfile` saved at `Focus/youtube/profile.json`.
@MainActor
final class YouTubeFilterCompiler: ObservableObject {
    static let shared = YouTubeFilterCompiler()

    @Published private(set) var activeProfile: YouTubeTasteProfile?
    @Published private(set) var candidateProfile: YouTubeTasteProfile?
    @Published private(set) var datasetCounts: (hides: Int, opens: Int, channels: Int) = (0, 0, 0)
    @Published private(set) var compiling = false
    @Published private(set) var status = ""

    nonisolated static var dir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/youtube", isDirectory: true)
    }
    nonisolated static var logURL: URL { dir.appendingPathComponent("feed-log.jsonl") }
    nonisolated static var profileURL: URL { dir.appendingPathComponent("profile.json") }
    private static let lastAutoAttemptKey = "youtubeFilter.lastAutoCompileAttempt"

    private init() {
        reload()
    }

    /// Quietly auto-compiles and applies the personal YouTube taste profile in the background
    /// when `feed-log.jsonl` has enough signals (`>= 10`) and either no profile exists yet or
    /// the current profile is >7d old with >=15 new signals. Rate-limited to once per 24h.
    func autoCompileIfNeeded() async {
        guard !compiling, Coach.client != nil || RecallCoach.isConfigured else { return }
        let now = Date()
        let lastAttempt = UserDefaults.standard.double(forKey: Self.lastAutoAttemptKey)
        if lastAttempt > 0, now.timeIntervalSince1970 - lastAttempt < 24 * 3600 { return }

        let dataset = await Task.detached(priority: .utility) { Self.loadDataset() }.value
        datasetCounts = (dataset.hiddenVideos.count, dataset.openedVideos.count, dataset.hiddenChannels.count)
        guard dataset.totalSignals >= 10 else { return }

        let needsCompile: Bool
        if let active = activeProfile {
            let ageDays = now.timeIntervalSince(active.compiledAt) / 86400
            let prevSignals = active.sourceHideCount + active.sourceOpenCount
            let newSignals = max(0, dataset.totalSignals - prevSignals)
            needsCompile = ageDays >= 7 && newSignals >= 15
        } else {
            needsCompile = true
        }
        guard needsCompile else { return }

        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastAutoAttemptKey)
        await compile()
        if let candidate = candidateProfile {
            let safeToApply: Bool
            if let bt = candidate.backtest {
                let fpRate = bt.heldOutOpens > 0 ? Double(bt.falsePositives.count) / Double(bt.heldOutOpens) : 0
                safeToApply = bt.caughtHides > 0 && (bt.falsePositives.isEmpty || fpRate <= 0.10)
            } else {
                safeToApply = !candidate.hideChannels.isEmpty || !candidate.hideMarks.isEmpty
            }
            if safeToApply {
                applyCandidate()
                SyncLog.event("youtubeAutoCompile", ["applied": true, "signals": dataset.totalSignals])
            } else {
                SyncLog.event("youtubeAutoCompile", ["applied": false, "reason": "backtest-fp", "signals": dataset.totalSignals])
            }
        }
    }

    func reload() {
        activeProfile = Self.loadProfile()
        refreshCounts()
    }

    func refreshCounts() {
        let ds = Self.loadDataset()
        datasetCounts = (ds.hiddenVideos.count, ds.openedVideos.count, ds.hiddenChannels.count)
    }

    func compile() async {
        guard !compiling else { return }
        compiling = true
        status = "Reading YouTube hide/open log…"
        defer { compiling = false }

        let dataset = await Task.detached(priority: .utility) { Self.loadDataset() }.value
        datasetCounts = (dataset.hiddenVideos.count, dataset.openedVideos.count, dataset.hiddenChannels.count)
        guard dataset.totalSignals >= 3 else {
            status = "Need at least 3 hidden/opened videos in feed-log.jsonl (found \(dataset.totalSignals)). Hide a few videos on YouTube in By-hand mode first."
            return
        }

        let (train, holdout) = YouTubeFilterTrainer.split(dataset)
        let prompt = YouTubeFilterTrainer.compilerPrompt(for: train)
        status = "Synthesizing filter from \(train.hiddenVideos.count) hides & \(train.openedVideos.count) opens…"

        do {
            let replyData: Data
            let modelName: String
            if let client = Coach.client {
                let model = XAIClient.Model.strong
                let est = XAIClient.estimateUSD(model: model, text: YouTubeFilterTrainer.compilerSystem + prompt,
                                                images: 0, maxOutputTokens: 3000, reasoningEffort: "low")
                let reply = try await Coach.budget.run(estimateUSD: est, model: model, purpose: "youtube-compile") {
                    try await client.complete(model: model, system: YouTubeFilterTrainer.compilerSystem, text: prompt,
                                              schema: YouTubeFilterTrainer.compilerSchema, reasoningEffort: "low",
                                              maxOutputTokens: 3000, timeout: 180)
                }
                replyData = reply.json
                modelName = reply.model
            } else if RecallCoach.isConfigured {
                let r = try await RecallCoach.insights(system: YouTubeFilterTrainer.compilerSystem, user: prompt,
                                                       schema: YouTubeFilterTrainer.compilerSchema)
                replyData = r.json
                modelName = RecallCoach.model
            } else {
                status = "Turn on Cloud AI (xAI key) or add an Anthropic key in Settings to compile your YouTube filter."
                return
            }

            var profile = try YouTubeFilterTrainer.parseCompiled(replyData, model: modelName, dataset: dataset)
            let evalSet = holdout.hiddenVideos.isEmpty ? dataset : holdout
            profile.backtest = YouTubeFilterTrainer.backtest(profile: profile, holdout: evalSet)
            candidateProfile = profile
            if let bt = profile.backtest {
                status = "Compiled! Backtest caught \(bt.caughtHides)/\(bt.heldOutHides) held-out hides, \(bt.falsePositives.count) false positives on \(bt.heldOutOpens) opens."
            } else {
                status = "Compiled filter ready to apply."
            }
        } catch {
            status = "Compile failed: \(error.localizedDescription)"
        }
    }

    func applyCandidate() {
        guard let candidate = candidateProfile else { return }
        saveProfile(candidate)
        activeProfile = candidate
        candidateProfile = nil
        status = "Applied compiled YouTube filter (re-judging feed)."
        Task { await YouTubeFeedFilter.shared.reloadProfile() }
    }

    func clearProfile() {
        try? FileManager.default.removeItem(at: Self.profileURL)
        activeProfile = nil
        candidateProfile = nil
        status = "Cleared compiled YouTube filter; back to built-in rules."
        Task { await YouTubeFeedFilter.shared.reloadProfile() }
    }

    private func saveProfile(_ profile: YouTubeTasteProfile) {
        try? FileManager.default.createDirectory(at: Self.dir, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? enc.encode(profile) {
            try? data.write(to: Self.profileURL, options: .atomic)
        }
    }

    nonisolated static func loadProfile() -> YouTubeTasteProfile? {
        guard let data = try? Data(contentsOf: profileURL) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(YouTubeTasteProfile.self, from: data)
    }

    nonisolated static func loadDataset() -> YouTubeFilterTrainer.Dataset {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else {
            return YouTubeFilterTrainer.Dataset(hiddenVideos: [], openedVideos: [], skippedVideos: [], hiddenChannels: [])
        }
        return YouTubeFilterTrainer.buildDataset(from: YouTubeFilterTrainer.parseLog(text))
    }
}
