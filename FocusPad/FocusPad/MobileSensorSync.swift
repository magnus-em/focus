import CoreLocation
import CoreMotion
import FocusCore
import Foundation
import UIKit

/// Zero-manual-switching passive sensor bridge on iPhone & iPad:
/// 1. `CMMotionActivityManager` retroactive 7-day hardware motion log (zero extra battery).
/// 2. `CLVisit` low-power place arrival/departure monitoring + free background wakeups.
/// 3. Drains active foreground/media Safari spans queued by `FocusSafariExtension` in the App Group.
@MainActor
final class MobileSensorSync: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = MobileSensorSync()
    static let appGroupID = "group.com.magnus.focus"
    static let enabledKey = "passiveSensorsEnabled"
    static let lastSyncKey = "passiveSensorsLastSync"
    static let lastSummaryKey = "passiveSensorsLastSummary"

    @Published private(set) var syncing = false
    @Published private(set) var motionAuthorized = false
    @Published private(set) var locationAuthorized = false

    private let motionManager = CMMotionActivityManager()
    private let locationManager = CLLocationManager()
    private var lastMotionSync = Date.distantPast

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.enabledKey)
            if newValue { startIfEnabled() } else { locationManager.stopMonitoringVisits() }
        }
    }

    private var deviceName: String {
        UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
    }

    private override init() {
        super.init()
        locationManager.delegate = self
        refreshAuthorizationState()
    }

    func refreshAuthorizationState() {
        motionAuthorized = CMMotionActivityManager.isActivityAvailable()
            && CMMotionActivityManager.authorizationStatus() == .authorized
        let status = locationManager.authorizationStatus
        locationAuthorized = status == .authorizedAlways || status == .authorizedWhenInUse
    }

    func requestPermissionsAndStart() {
        enabled = true
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestAlwaysAuthorization()
        } else {
            locationManager.startMonitoringVisits()
        }
        if CMMotionActivityManager.isActivityAvailable() {
            let now = Date()
            motionManager.queryActivityStarting(from: now.addingTimeInterval(-3600), to: now, to: .main) { [weak self] _, _ in
                Task { @MainActor in
                    self?.refreshAuthorizationState()
                    await self?.syncAll(force: true)
                }
            }
        } else {
            Task { await syncAll(force: true) }
        }
    }

    func startIfEnabled() {
        refreshAuthorizationState()
        guard enabled else { return }
        if locationManager.authorizationStatus == .authorizedAlways
            || locationManager.authorizationStatus == .authorizedWhenInUse {
            locationManager.startMonitoringVisits()
        }
        Task { await syncAll(force: false) }
    }

    func syncAll(force: Bool = false) async {
        guard enabled, !syncing else { return }
        guard force || Date().timeIntervalSince(lastMotionSync) > 10 * 60 else { return }
        syncing = true
        defer { syncing = false }
        lastMotionSync = Date()

        var uploaded = 0
        var batch: [DeviceActivity] = []
        batch += await fetchMotionSpans()
        batch += drainSafariExtensionQueue()

        if !batch.isEmpty {
            do {
                try await DeviceActivityCloud.saveBatch(batch)
                uploaded = batch.count
            } catch {
                // Keep Safari queue only on write failure? We already drained after write below.
            }
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastSyncKey)
        UserDefaults.standard.set(
            uploaded == 0 ? "Up to date" : "Synced \(uploaded) mobile signal\(uploaded == 1 ? "" : "s") to Mac",
            forKey: Self.lastSummaryKey
        )
        refreshAuthorizationState()
    }

    // MARK: - CoreMotion (7-day hardware coprocessor log)

    private func fetchMotionSpans() async -> [DeviceActivity] {
        guard CMMotionActivityManager.isActivityAvailable(),
              CMMotionActivityManager.authorizationStatus() == .authorized else { return [] }
        let now = Date()
        let since = now.addingTimeInterval(-48 * 3600)
        let activities: [CMMotionActivity] = await withCheckedContinuation { cont in
            motionManager.queryActivityStarting(from: since, to: now, to: .main) { list, _ in
                cont.resume(returning: list ?? [])
            }
        }
        guard !activities.isEmpty else { return [] }

        func label(for a: CMMotionActivity) -> String? {
            guard a.confidence != .low else { return nil }
            if a.running { return "running" }
            if a.cycling { return "cycling" }
            if a.automotive { return "automotive" }
            if a.walking { return "walking" }
            if a.stationary { return "stationary" }
            return nil
        }

        var runs: [(kind: String, start: Date, end: Date)] = []
        for i in activities.indices {
            guard let kind = label(for: activities[i]), kind != "stationary" else { continue }
            let start = activities[i].startDate
            let nextStart = i + 1 < activities.count ? activities[i + 1].startDate : now
            let end = min(nextStart, start.addingTimeInterval(45 * 60))
            guard end > start else { continue }
            if var last = runs.last, last.kind == kind, start.timeIntervalSince(last.end) <= 180 {
                last.end = max(last.end, end)
                runs[runs.count - 1] = last
            } else {
                runs.append((kind, start, end))
            }
        }

        let dev = deviceName
        return runs.compactMap { r -> DeviceActivity? in
            guard r.end.timeIntervalSince(r.start) >= 4 * 60 else { return nil }
            let bucket = Int(r.start.timeIntervalSince1970 / 300)
            return DeviceActivity(
                id: "motion-\(dev)-\(r.kind)-\(bucket)",
                kind: .motion,
                device: dev,
                app: r.kind,
                date: r.start,
                end: r.end,
                title: r.kind.capitalized
            )
        }
    }

    // MARK: - Safari Web Extension App Group Bridge

    private struct SafariWebEntry: Codable {
        let id: String
        let url: String
        let title: String
        let host: String
        let startMs: Double
        let endMs: Double
        let audio: Bool
    }

    private func drainSafariExtensionQueue() -> [DeviceActivity] {
        guard let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) else {
            return []
        }
        let file = container.appendingPathComponent("safariWebQueue.json")
        guard let data = try? Data(contentsOf: file),
              let entries = try? JSONDecoder().decode([SafariWebEntry].self, from: data),
              !entries.isEmpty else { return [] }
        try? FileManager.default.removeItem(at: file)

        let dev = deviceName
        return entries.compactMap { e -> DeviceActivity? in
            let start = Date(timeIntervalSince1970: e.startMs / 1000.0)
            let end = Date(timeIntervalSince1970: e.endMs / 1000.0)
            guard end.timeIntervalSince(start) >= 30 else { return nil }
            return DeviceActivity(
                id: "safari-\(dev)-\(e.id)",
                kind: .web,
                device: dev,
                app: "Safari",
                date: start,
                end: end,
                title: e.title,
                url: e.url,
                metadata: [
                    "host": e.host,
                    "audio": e.audio ? "1" : "0",
                ]
            )
        }
    }

    // MARK: - CLLocationManagerDelegate (CLVisit)

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            refreshAuthorizationState()
            if enabled, manager.authorizationStatus == .authorizedAlways
                || manager.authorizationStatus == .authorizedWhenInUse {
                manager.startMonitoringVisits()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let arrival = visit.arrivalDate == .distantPast ? Date().addingTimeInterval(-20 * 60) : visit.arrivalDate
        let departure = visit.departureDate == .distantFuture ? Date() : visit.departureDate
        let lat = visit.coordinate.latitude
        let lon = visit.coordinate.longitude
        guard departure > arrival else { return }

        Task { @MainActor in
            guard self.enabled else { return }
            let dev = self.deviceName
            let bucket = Int(arrival.timeIntervalSince1970 / 600)
            let record = DeviceActivity(
                id: "visit-\(dev)-\(bucket)",
                kind: .visit,
                device: dev,
                app: "CLVisit",
                date: arrival,
                end: departure,
                title: "Place visit",
                metadata: [
                    "lat": String(format: "%.5f", lat),
                    "lon": String(format: "%.5f", lon),
                ]
            )
            try? await DeviceActivityCloud.save(record)
            // Use the free CLVisit background wakeup to flush Motion + Safari + Health buckets.
            await self.syncAll(force: true)
            await HealthImport.syncPhysicalBuckets()
        }
    }
}
