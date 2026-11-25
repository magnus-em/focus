import Foundation
import CoreData
import Combine

/// Tracks the health of SwiftData's CloudKit mirroring from its own event
/// stream. An iCloud account probe can succeed while the mirror itself is
/// failing (e.g. entitlement errors at setup), which is how the Mac once went
/// months without syncing unnoticed — so health is judged from these events.
@MainActor
public final class CloudSyncMonitor: ObservableObject {
    public static let shared = CloudSyncMonitor()

    public struct Snapshot: Codable, Equatable {
        public var lastSetup: Date?
        public var lastImport: Date?
        public var lastExport: Date?
        public var lastErrorDate: Date?
        public var lastErrorMessage: String?
        /// True when a hard failure occurred (or repeated transient failures persisted).
        public var lastEventFailed = false
        public var consecutiveTransientFailures = 0

        public init(lastSetup: Date? = nil, lastImport: Date? = nil, lastExport: Date? = nil,
                    lastErrorDate: Date? = nil, lastErrorMessage: String? = nil,
                    lastEventFailed: Bool = false, consecutiveTransientFailures: Int = 0) {
            self.lastSetup = lastSetup; self.lastImport = lastImport; self.lastExport = lastExport
            self.lastErrorDate = lastErrorDate; self.lastErrorMessage = lastErrorMessage
            self.lastEventFailed = lastEventFailed
            self.consecutiveTransientFailures = consecutiveTransientFailures
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lastSetup = try c.decodeIfPresent(Date.self, forKey: .lastSetup)
            lastImport = try c.decodeIfPresent(Date.self, forKey: .lastImport)
            lastExport = try c.decodeIfPresent(Date.self, forKey: .lastExport)
            lastErrorDate = try c.decodeIfPresent(Date.self, forKey: .lastErrorDate)
            lastErrorMessage = try c.decodeIfPresent(String.self, forKey: .lastErrorMessage)
            lastEventFailed = try c.decodeIfPresent(Bool.self, forKey: .lastEventFailed) ?? false
            consecutiveTransientFailures = try c.decodeIfPresent(Int.self, forKey: .consecutiveTransientFailures) ?? 0
        }
    }

    public enum Health: Equatable {
        case unknown, healthy, stale, failing
    }

    @Published public private(set) var snapshot: Snapshot

    /// No successful mirror event of any kind for this long counts as stale.
    /// Imports only fire when another device changed something, so a quiet
    /// iPad must not make a Mac that's exporting fine look broken.
    public static let staleAfter: TimeInterval = 3 * 24 * 3600

    private static let defaultsKey = "cloudSyncMonitor.snapshot"
    private var observer: NSObjectProtocol?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            snapshot = saved
        } else {
            snapshot = Snapshot()
        }
    }

    /// Call once at launch, before the ModelContainer starts syncing.
    public func start() {
        guard observer == nil else { return }
        // object: nil — SwiftData owns the NSPersistentCloudKitContainer, so
        // we can't name it; it's the only one in the process.
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.endDate != nil else { return }
            let type = event.type
            let succeeded = event.succeeded
            let end = event.endDate ?? Date()
            let message = event.error.map(Self.describe)
            let transient = event.error.map(Self.isTransient) ?? false
            MainActor.assumeIsolated {
                self?.record(type: type, succeeded: succeeded, end: end, errorMessage: message, transient: transient)
            }
        }
    }

    public var health: Health {
        let s = snapshot
        if s.lastEventFailed { return .failing }
        guard let last = [s.lastSetup, s.lastImport, s.lastExport].compactMap({ $0 }).max()
        else { return .unknown }
        return Date().timeIntervalSince(last) > Self.staleAfter ? .stale : .healthy
    }

    private func record(type: NSPersistentCloudKitContainer.EventType, succeeded: Bool,
                        end: Date, errorMessage: String?, transient: Bool) {
        var s = snapshot
        let name: String
        switch type {
        case .setup: name = "setup"; if succeeded { s.lastSetup = end }
        case .import: name = "import"; if succeeded { s.lastImport = end }
        case .export: name = "export"; if succeeded { s.lastExport = end }
        @unknown default: name = "unknown"
        }
        if succeeded {
            s.lastEventFailed = false
            s.consecutiveTransientFailures = 0
        } else if transient {
            s.lastErrorDate = end
            s.lastErrorMessage = "\(name) (transient): \(errorMessage ?? "unknown error")"
            s.consecutiveTransientFailures += 1
            // Only escalate repeated transient errors (e.g. prolonged offline/throttling) to `.failing`.
            if s.consecutiveTransientFailures >= 3 { s.lastEventFailed = true }
            SyncLog.event("ckMirrorTransient", ["type": name, "count": s.consecutiveTransientFailures, "error": errorMessage ?? ""])
        } else {
            s.lastEventFailed = true
            s.consecutiveTransientFailures = 0
            s.lastErrorDate = end
            s.lastErrorMessage = "\(name): \(errorMessage ?? "unknown error")"
            SyncLog.event("ckMirrorFailed", ["type": name, "error": errorMessage ?? ""])
        }
        snapshot = s
        if let data = try? JSONEncoder().encode(s) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }

    /// Superseded/cancelled mirror requests (`NSCocoaErrorDomain 134419`) and temporary
    /// CloudKit network/throttling blips recover automatically on the next cycle.
    nonisolated public static func isTransient(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == 134419 { return true }
        if ns.domain == "CKErrorDomain", [3, 4, 6, 7, 23].contains(ns.code) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isTransient(underlying)
        }
        return false
    }

    nonisolated public static func describe(_ error: Error) -> String {
        let ns = error as NSError
        var parts = ["\(ns.localizedDescription) (\(ns.domain) \(ns.code))"]
        if let reason = ns.userInfo[NSLocalizedFailureReasonErrorKey] as? String, !reason.isEmpty {
            parts.append(reason)
        }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError {
            parts.append("underlying: \(underlying.localizedDescription) (\(underlying.domain) \(underlying.code))")
        }
        if let partials = ns.userInfo["CKPartialErrors"] as? [AnyHashable: NSError], let first = partials.values.first {
            parts.append("partial(\(partials.count)): \(first.localizedDescription) (\(first.domain) \(first.code))")
        }
        return parts.joined(separator: " | ")
    }
}
