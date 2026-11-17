import Foundation
import FocusCore

/// The LeetCode attempt stopwatch (`LeetCodeAttempts`), device-local in
/// UserDefaults so a relaunch mid-attempt keeps counting.
@MainActor
final class LeetCodeAttemptStore: ObservableObject {
    static let shared = LeetCodeAttemptStore()
    private static let key = "leetCode.attempts.v1"

    @Published private(set) var state: LeetCodeAttempts
    /// Ticks once a second while an attempt runs. A TimelineView in the
    /// menu bar label re-rendered itself in a loop and froze the app (11/17).
    @Published private(set) var now = Date()
    private var ticker: Timer?
    /// The problem you're on, from the LeetCode store (title, slug, difficulty).
    var currentProblem: () -> (title: String, slug: String, difficulty: String)? = { nil }
    weak var timer: TimerManager?
    /// Opens the solve log for a stopped attempt (LeetCode window).
    var onStopped: ((LeetCodeAttempt) -> Void)?

    private init() {
        state = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(LeetCodeAttempts.self, from: $0) } ?? LeetCodeAttempts()
        updateTicker()
    }

    private func updateTicker() {
        now = Date()
        if state.running == nil { ticker?.invalidate(); ticker = nil; return }
        guard ticker == nil else { return }
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.now = Date() }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    var isRunning: Bool { state.running != nil }

    func start() {
        let p = currentProblem()
        state.start(at: Date(), title: p?.title, slug: p?.slug, difficulty: p?.difficulty)
        if let timer, !(timer.isActive && !timer.isOnBreak && timer.currentLabel == FocusCategories.leetCode) {
            timer.switchTo(FocusCategories.leetCode)
        }
        SyncLog.event("lcAttemptStart", ["problem": p?.slug ?? ""])
        save()
    }

    @discardableResult
    func stop() -> LeetCodeAttempt? {
        let a = state.stop(at: Date())
        SyncLog.event("lcAttemptStop", ["seconds": Int(a?.seconds ?? 0), "problem": a?.slug ?? ""])
        save()
        if let a { onStopped?(a) }
        return a
    }

    @discardableResult
    func toggle() -> LeetCodeAttempt? {
        if isRunning { return stop() }
        start()
        return nil
    }

    func discard() { state.discard(); save() }

    func remove(_ id: UUID) { state.remove(id); save() }

    func replace(_ a: LeetCodeAttempt) { state.replace(a); save() }

    private func save() {
        updateTicker()
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}
