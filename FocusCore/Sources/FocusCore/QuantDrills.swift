import Foundation

/// Rapid quant mental-math, Bayes/EV lightning, and 90% confidence calibration drills
/// (Jane Street / Optiver / Five Rings style).
public enum QuantDrills {
    public struct FlashItem: Identifiable, Equatable, Sendable {
        public var id: String
        public var category: String
        public var prompt: String
        public var exactAnswer: Double
        public var tolerance: Double
        public var displayAnswer: String
        public var explanation: String

        public init(id: String, category: String, prompt: String, exactAnswer: Double,
                    tolerance: Double, displayAnswer: String, explanation: String) {
            self.id = id; self.category = category; self.prompt = prompt
            self.exactAnswer = exactAnswer; self.tolerance = tolerance
            self.displayAnswer = displayAnswer; self.explanation = explanation
        }

        public func isCorrect(_ guess: Double) -> Bool {
            abs(guess - exactAnswer) <= tolerance
        }
    }

    public struct CalibrationQuestion: Identifiable, Equatable, Sendable {
        public var id: String
        public var domain: String
        public var prompt: String
        public var unit: String
        public var trueValue: Double
        public var note: String

        public init(id: String, domain: String, prompt: String, unit: String, trueValue: Double, note: String) {
            self.id = id; self.domain = domain; self.prompt = prompt
            self.unit = unit; self.trueValue = trueValue; self.note = note
        }

        public func contains(low: Double, high: Double) -> Bool {
            let lo = min(low, high), hi = max(low, high)
            return trueValue >= lo && trueValue <= hi
        }
    }

    public struct CalibrationEntry: Codable, Equatable, Sendable {
        public var at: Date
        public var questionID: String
        public var low: Double
        public var high: Double
        public var trueValue: Double
        public var hit: Bool

        public init(at: Date = Date(), questionID: String, low: Double, high: Double, trueValue: Double) {
            self.at = at
            self.questionID = questionID
            self.low = min(low, high)
            self.high = max(low, high)
            self.trueValue = trueValue
            self.hit = trueValue >= self.low && trueValue <= self.high
        }
    }

    public struct CalibrationStats: Equatable, Sendable {
        public var total: Int
        public var hits: Int
        public var coverage: Double? { total > 0 ? Double(hits) / Double(total) : nil }

        public var verdict: String {
            guard total >= 5, let cov = coverage else { return "Log at least 5 intervals to measure calibration" }
            let pct = Int((cov * 100).rounded())
            if cov < 0.78 { return "Overconfident (\(pct)% hit rate vs 90% target) — widen your tails!" }
            if cov > 0.96 { return "Underconfident (\(pct)% hit rate vs 90% target) — tighten your bounds." }
            return "Well calibrated (\(pct)% hit rate vs 90% target)"
        }

        public static func compute(_ entries: [CalibrationEntry]) -> CalibrationStats {
            CalibrationStats(total: entries.count, hits: entries.filter(\.hit).count)
        }
    }

    /// Generates a fresh Quant Flash problem (fractions, ATM option pricing, Kelly, Bayes odds, EV).
    public static func randomFlash(seed: Int? = nil) -> FlashItem {
        var rng = SeededRNG(seed: UInt64(bitPattern: Int64(seed ?? Int.random(in: 1...1_000_000))))
        func pick<T>(_ arr: [T]) -> T { arr[Int(rng.next() % UInt64(arr.count))] }
        let kind = Int(rng.next() % 5)
        switch kind {
        case 0:
            // ATM European call approx: C ≈ 0.4 * S * sigma * sqrt(T)
            let S = pick([50.0, 100.0, 120.0, 200.0, 250.0])
            let sig = pick([0.16, 0.20, 0.30, 0.32, 0.40])
            let ans = 0.4 * S * sig * 0.5 // T = 0.25 yr -> sqrt(T) = 0.5
            return FlashItem(
                id: "atm-\(Int(S))-\(Int(sig * 100))",
                category: "Options Math",
                prompt: "ATM 3-month call ($T = 0.25$ yr) with $S = \(Int(S))$ and $\\sigma = \(Int(sig * 100))\\%$. Quick fair price ($0.4\\,S\\sigma\\sqrt{T}$)?",
                exactAnswer: ans, tolerance: max(0.25, ans * 0.04),
                displayAnswer: String(format: "%.2f", ans),
                explanation: "$0.4 \\times \(Int(S)) \\times \(sig) \\times 0.5 = \(String(format: "%.2f", ans))$"
            )
        case 1:
            // Daily move break-even from annual vol: sigma / 16 (since sqrt(252) ≈ 15.87)
            let v = pick([16, 24, 32, 40, 48, 64])
            let ans = Double(v) / 16.0
            return FlashItem(
                id: "vol-\(v)",
                category: "Vol & Greeks",
                prompt: "Annual implied vol is \(v)%. Roughly what is the 1-day break-even move in % (using $\\sqrt{252} \\approx 16$)?",
                exactAnswer: ans, tolerance: 0.15,
                displayAnswer: String(format: "%.2f%%", ans),
                explanation: "\(v)% / 16 = \(String(format: "%.2f%%", ans))"
            )
        case 2:
            // Kelly fraction on biased coin paying even money: f* = 2p - 1 (in %)
            let p = pick([55, 60, 62, 65, 70, 75])
            let ans = Double(2 * p - 100)
            return FlashItem(
                id: "kelly-\(p)",
                category: "Kelly Sizing",
                prompt: "Even-money bet wins with probability \(p)%. Optimal Kelly fraction of bankroll (in %)?",
                exactAnswer: ans, tolerance: 0.5,
                displayAnswer: "\(Int(ans))%",
                explanation: "$f^* = 2p - 1 = 2(\(p)\\%) - 100\\% = \(Int(ans))\\%$"
            )
        case 3:
            // Bayes odds updating: prior 1:k, likelihood ratio LR -> posterior %
            let k = pick([1, 2, 3, 4])
            let lr = pick([2, 3, 4, 6])
            let ans = (Double(lr) / Double(lr + k)) * 100.0
            return FlashItem(
                id: "bayes-\(k)-\(lr)",
                category: "Bayes Odds",
                prompt: "Prior odds of H are 1:\(k). You see evidence \(lr)× more likely under H than ¬H. Posterior probability of H (in %)?",
                exactAnswer: ans, tolerance: 1.0,
                displayAnswer: String(format: "%.1f%%", ans),
                explanation: "Posterior odds = \(lr):\(k) → \(lr)/(\(lr + k)) = \(String(format: "%.1f%%", ans))"
            )
        default:
            // Expected max of n iid Uniform(0, M): M * n / (n + 1)
            let n = pick([3, 4, 5, 7, 9])
            let m = pick([10, 20, 60, 100])
            let ans = Double(m * n) / Double(n + 1)
            return FlashItem(
                id: "order-\(n)-\(m)",
                category: "Order Stats",
                prompt: "Draw \(n) i.i.d. Uniform(0, \(m)) numbers. What is the expected value of the maximum?",
                exactAnswer: ans, tolerance: 0.3,
                displayAnswer: String(format: "%.2f", ans),
                explanation: "$E[U_{(n)}] = \\frac{\(n)}{\(n+1)} \\times \(m) = \(String(format: "%.2f", ans))$"
            )
        }
    }

    /// Curated 90% Confidence Interval questions (quant benchmarks, CS latencies, math/Fermi facts).
    public static let calibrationBank: [CalibrationQuestion] = [
        CalibrationQuestion(id: "cal:sqrt252", domain: "Quant", prompt: "Square root of 252 (annual trading days)", unit: "", trueValue: 15.875, note: "Standard annualization factor (~16)"),
        CalibrationQuestion(id: "cal:ln1000", domain: "Math", prompt: "Natural log of 1,000 ($\\ln 1000$)", unit: "", trueValue: 6.908, note: "3 × ln(10) ≈ 3 × 2.3026"),
        CalibrationQuestion(id: "cal:h100-ridge", domain: "ML Systems", prompt: "NVIDIA H100 BF16 arithmetic-intensity ridge point (Peak TFLOPS / HBM TB/s)", unit: "FLOPs/byte", trueValue: 295, note: "989 TFLOPS / 3.35 TB/s ≈ 295"),
        CalibrationQuestion(id: "cal:dram-ns", domain: "CS Systems", prompt: "Typical modern server DRAM access latency", unit: "ns", trueValue: 80, note: "Roughly 60–100 ns (~200–300 CPU cycles)"),
        CalibrationQuestion(id: "cal:yale-undergrads", domain: "Fermi", prompt: "Approximate Yale College undergraduate enrollment", unit: "students", trueValue: 6600, note: "~6,500–6,800 across 14 residential colleges"),
        CalibrationQuestion(id: "cal:nyc-sf-miles", domain: "Fermi", prompt: "Great-circle flight distance from NYC (JFK) to San Francisco (SFO)", unit: "miles", trueValue: 2586, note: "~2,586 statute miles"),
        CalibrationQuestion(id: "cal:normal-2sigma", domain: "Quant", prompt: "Percentage of a Standard Normal distribution lying within $[-2, +2]$", unit: "%", trueValue: 95.45, note: "2Φ(2) − 1 ≈ 95.45%"),
        CalibrationQuestion(id: "cal:2pow20", domain: "CS Systems", prompt: "Exact value of $2^{20}$ (1 MiB in bytes)", unit: "bytes", trueValue: 1048576, note: "1,024 × 1,024 = 1,048,576"),
        CalibrationQuestion(id: "cal:e-cubed", domain: "Math", prompt: "Value of $e^3$", unit: "", trueValue: 20.086, note: "2.71828³ ≈ 20.09"),
        CalibrationQuestion(id: "cal:llama70b-kv", domain: "ML Systems", prompt: "KV-cache size in GB for Llama-3 70B (80 layers, 8 KV heads, d=128, BF16) at S=8192, B=1", unit: "GB", trueValue: 2.68, note: "2 × 80 × 8 × 128 × 2 × 8192 bytes ≈ 2.68 GB"),
        CalibrationQuestion(id: "cal:sp500-daily-vol", domain: "Quant", prompt: "Rough 1-day standard deviation of S&P 500 when VIX is 16 (in %)", unit: "%", trueValue: 1.0, note: "16% / √252 ≈ 1.01%"),
        CalibrationQuestion(id: "cal:birthday-50", domain: "Quant", prompt: "Minimum people in a room for >50% chance two share a birthday", unit: "people", trueValue: 23, note: "Classic birthday paradox = 23"),
        CalibrationQuestion(id: "cal:sec-per-year", domain: "Fermi", prompt: "Seconds in one 365-day year (in millions)", unit: "million s", trueValue: 31.536, note: "π × 10⁷ ≈ 31.54 million seconds"),
        CalibrationQuestion(id: "cal:earth-circum-km", domain: "Fermi", prompt: "Equatorial circumference of the Earth", unit: "km", trueValue: 40075, note: "~40,075 km (~24,901 miles)"),
        CalibrationQuestion(id: "cal:10-factorial", domain: "Math", prompt: "Value of $10!$ (in millions)", unit: "million", trueValue: 3.6288, note: "3,628,800"),
    ]

    private struct SeededRNG {
        var state: UInt64
        init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }
}
