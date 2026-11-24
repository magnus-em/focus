import Foundation

/// Pure state machine for surgical native-app friction ("Comms Gate").
/// When an unpaused focus block runs and the user switches into a gated app
/// (default: Messages), the gate proposes returning to the study app or
/// taking a bounded peep window (e.g. 2 min) instead of blunt OS-wide DND.
public enum CommsGate {
    public static let defaultGatedBundles: [String] = [
        "com.apple.MobileSMS",
    ]

    public struct Config: Codable, Equatable, Sendable {
        public var enabled: Bool
        public var gatedBundles: [String]
        public var peepSeconds: Int
        public var scheduledIntervalMinutes: Int
        public var scheduledWindowMinutes: Int

        public init(enabled: Bool = true,
                    gatedBundles: [String] = CommsGate.defaultGatedBundles,
                    peepSeconds: Int = 120,
                    scheduledIntervalMinutes: Int = 0,
                    scheduledWindowMinutes: Int = 3) {
            self.enabled = enabled
            self.gatedBundles = gatedBundles
            self.peepSeconds = max(30, min(600, peepSeconds))
            self.scheduledIntervalMinutes = max(0, scheduledIntervalMinutes)
            self.scheduledWindowMinutes = max(1, min(15, scheduledWindowMinutes))
        }
    }

    public struct PeepWindow: Codable, Equatable, Sendable {
        public var bundle: String
        public var appName: String
        public var startedAt: Date
        public var expiresAt: Date

        public func remaining(at now: Date) -> TimeInterval {
            max(0, expiresAt.timeIntervalSince(now))
        }
    }

    public struct LogEvent: Codable, Equatable, Sendable {
        public enum Outcome: String, Codable, Sendable {
            case deflected, peepGranted, peepExpiredReturned, peepExpiredContinued, snoozed
        }
        public var at: Date
        public var bundle: String
        public var appName: String
        public var focusCategory: String
        public var outcome: Outcome
        public var peepSeconds: Int?

        public init(at: Date, bundle: String, appName: String, focusCategory: String, outcome: Outcome, peepSeconds: Int? = nil) {
            self.at = at; self.bundle = bundle; self.appName = appName
            self.focusCategory = focusCategory; self.outcome = outcome; self.peepSeconds = peepSeconds
        }
    }

    public enum Action: Equatable, Sendable {
        case none
        case showGate(bundle: String, appName: String, focusCategory: String)
        case showPeepExpired(bundle: String, appName: String, focusCategory: String)
        case dismiss
    }

    public struct Engine: Equatable, Sendable {
        public var activePeep: PeepWindow?
        public var snoozedUntil: [String: Date] = [:]
        public var lastGateBundle: String?
        public var gateShowingFor: String?
        public var expiredPromptedFor: String?

        public init() {}

        public func inScheduledWindow(streakSeconds: TimeInterval, config: Config) -> Bool {
            guard config.scheduledIntervalMinutes > 0 else { return false }
            let period = Double(config.scheduledIntervalMinutes * 60)
            guard streakSeconds >= period else { return false }
            let mod = streakSeconds.truncatingRemainder(dividingBy: period)
            return mod < Double(config.scheduledWindowMinutes * 60)
        }

        public mutating func tick(frontBundle: String?, frontAppName: String?, isFocusing: Bool,
                                  focusCategory: String?, streakSeconds: TimeInterval,
                                  config: Config, now: Date) -> Action {
            guard config.enabled, isFocusing, let category = focusCategory, !category.isEmpty else {
                activePeep = nil
                if gateShowingFor != nil || expiredPromptedFor != nil {
                    gateShowingFor = nil
                    expiredPromptedFor = nil
                    return .dismiss
                }
                return .none
            }
            // Clear expired snoozes
            snoozedUntil = snoozedUntil.filter { $0.value > now }

            guard let bundle = frontBundle, config.gatedBundles.contains(bundle) else {
                if let peep = activePeep, peep.expiresAt <= now { activePeep = nil }
                if gateShowingFor != nil || expiredPromptedFor != nil {
                    gateShowingFor = nil
                    expiredPromptedFor = nil
                    return .dismiss
                }
                return .none
            }

            let appName = (frontAppName?.isEmpty == false ? frontAppName! : bundle)

            // Active peep window check
            if let peep = activePeep, peep.bundle == bundle {
                if now < peep.expiresAt {
                    if gateShowingFor != nil {
                        gateShowingFor = nil
                        return .dismiss
                    }
                    return .none
                } else {
                    activePeep = nil
                    if expiredPromptedFor != bundle {
                        expiredPromptedFor = bundle
                        gateShowingFor = bundle
                        return .showPeepExpired(bundle: bundle, appName: appName, focusCategory: category)
                    }
                    return .none
                }
            }

            // Scheduled comms window or snooze bypass
            if inScheduledWindow(streakSeconds: streakSeconds, config: config) { return .none }
            if let until = snoozedUntil[bundle], until > now { return .none }

            if gateShowingFor != bundle {
                gateShowingFor = bundle
                lastGateBundle = bundle
                expiredPromptedFor = nil
                return .showGate(bundle: bundle, appName: appName, focusCategory: category)
            }
            return .none
        }

        public mutating func grantPeep(bundle: String, appName: String, seconds: Int, now: Date) {
            activePeep = PeepWindow(bundle: bundle, appName: appName, startedAt: now,
                                    expiresAt: now.addingTimeInterval(TimeInterval(seconds)))
            gateShowingFor = nil
            expiredPromptedFor = nil
        }

        public mutating func snooze(bundle: String, minutes: Int = 20, now: Date) {
            snoozedUntil[bundle] = now.addingTimeInterval(TimeInterval(minutes * 60))
            activePeep = nil
            gateShowingFor = nil
            expiredPromptedFor = nil
        }

        public mutating func deflected() {
            activePeep = nil
            gateShowingFor = nil
            expiredPromptedFor = nil
        }
    }

    public struct Summary: Equatable, Sendable {
        public var deflected: Int
        public var peeps: Int
        public var snoozed: Int

        public init(deflected: Int = 0, peeps: Int = 0, snoozed: Int = 0) {
            self.deflected = deflected
            self.peeps = peeps
            self.snoozed = snoozed
        }

        public var deflectionRate: Double {
            let total = deflected + peeps + snoozed
            return total > 0 ? Double(deflected) / Double(total) : 0
        }
    }

    public static func summarize(_ events: [LogEvent]) -> Summary {
        var deflected = 0, peeps = 0, snoozed = 0
        for e in events {
            switch e.outcome {
            case .deflected, .peepExpiredReturned: deflected += 1
            case .peepGranted, .peepExpiredContinued: peeps += 1
            case .snoozed: snoozed += 1
            }
        }
        return Summary(deflected: deflected, peeps: peeps, snoozed: snoozed)
    }
}
