import Foundation
import FocusCore

/// Persists passive mobile content footprints and labeled `CLVisit` places,
/// runs `CrossDeviceFusion` against Mac ground truth (`ScreenWatcher`,
/// `PresenceMonitor`, `SessionStore`, `WorkContextStore`), and publishes
/// Dual-Layer `ConcurrentActivity` overlays + inferred physical blocks.
@MainActor
final class CrossDeviceStore: ObservableObject {
    static let shared = CrossDeviceStore()

    @Published private(set) var footprints: [CrossDeviceFusion.MobileFootprint] = []
    @Published private(set) var places: [CrossDeviceFusion.PlaceLabel] = []
    @Published private(set) var todayResult = CrossDeviceFusion.Result(
        appSpans: [], physicalBlocks: [], concurrentActivities: [], unlabeledPlaces: []
    )
    @Published private(set) var lastUpdatedAt: Date?

    private weak var settings: AppSettings?
    private weak var sessionStore: SessionStore?
    private let ioQueue = DispatchQueue(label: "focus.crossdevice.io", qos: .utility)
    private var refreshTimer: Timer?
    private static let keepDays: TimeInterval = 30 * 86400

    private var baseDir: URL {
        FocusModelContainer.appSupportFocusDir
    }
    private var footprintsURL: URL { baseDir.appendingPathComponent("mobile-footprints.json") }
    private var placesURL: URL { baseDir.appendingPathComponent("mobile-places.json") }

    private init() {
        loadFromDisk()
    }

    func start(settings: AppSettings, sessionStore: SessionStore? = nil) {
        self.settings = settings
        if let sessionStore { self.sessionStore = sessionStore }
        guard refreshTimer == nil else {
            refreshToday()
            return
        }
        refreshToday()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshToday() }
        }
    }

    func attach(sessionStore: SessionStore) {
        self.sessionStore = sessionStore
        refreshToday()
    }

    // MARK: - Ingestion

    /// Ingests normalized mobile content footprints (YouTube mobile history, synced
    /// Chrome history, iPad notes, Podcasts), classifying against `WorkContextStore`,
    /// `ScreenClassificationPolicy`, and course rules, and feeding study footprints
    /// straight into `WorkContextStore` so subsequent Mac sessions inherit context.
    func ingest(footprints incoming: [CrossDeviceFusion.MobileFootprint]) {
        guard !incoming.isEmpty else { return }
        let now = Date()
        let allowed = candidateCategories()
        var byID = Dictionary(footprints.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        var addedStudy: [CrossDeviceFusion.MobileFootprint] = []
        var changed = false

        for var fp in incoming {
            let existing = byID[fp.id]
            if fp.category == nil || fp.course == nil {
                let (cat, course) = classify(fp, allowedCategories: allowed, at: now)
                if fp.category == nil { fp.category = cat }
                if fp.course == nil { fp.course = course }
            }
            if existing != fp {
                byID[fp.id] = fp
                changed = true
                if existing == nil, let c = fp.category, !FocusCategories.isLife(c), c != "Break" {
                    addedStudy.append(fp)
                }
            }
        }

        guard changed else { return }
        let cutoff = now.addingTimeInterval(-Self.keepDays)
        footprints = byID.values
            .filter { $0.start >= cutoff }
            .sorted { $0.start < $1.start }
        saveFootprints()

        // Feed confirmed mobile study footprints into the persistent Working Context Graph.
        for fp in addedStudy where now.timeIntervalSince(fp.start) < 24 * 3600 {
            WorkContextStore.shared.ingestLocalSample(
                app: fp.app,
                title: fp.title,
                url: fp.url,
                text: [fp.title, fp.channel ?? ""].filter { !$0.isEmpty }.joined(separator: " — "),
                summary: "\(fp.device): \(fp.title)",
                category: fp.category,
                course: fp.course,
                at: fp.start,
                allowedCategories: allowed
            )
        }

        refreshToday()
    }

    // MARK: - Place Labeling

    func labelPlace(name: String, category: String, latitude: Double, longitude: Double, isHome: Bool = false) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        places.removeAll { CrossDeviceFusion.haversineMeters($0.latitude, $0.longitude, latitude, longitude) <= 140 }
        places.append(CrossDeviceFusion.PlaceLabel(
            name: trimmed, category: category, latitude: latitude, longitude: longitude,
            radiusMeters: 140, isHome: isHome
        ))
        savePlaces()
        refreshToday()
    }

    func removePlace(id: String) {
        places.removeAll { $0.id == id }
        savePlaces()
        refreshToday()
    }

    // MARK: - Fusion Queries

    func refreshToday() {
        todayResult = fused(for: Date())
        lastUpdatedAt = Date()
    }

    func fused(for day: Date) -> CrossDeviceFusion.Result {
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        let end = min(cal.date(byAdding: .day, value: 1, to: start)!, Date())
        guard end > start else {
            return CrossDeviceFusion.Result(appSpans: [], physicalBlocks: [], concurrentActivities: [], unlabeledPlaces: [])
        }

        let macSpans = ScreenWatcher.shared.spans(from: start, to: end)
        let macEvidence: [CrossDeviceFusion.MacEvidence] = macSpans.map { s in
            CrossDeviceFusion.MacEvidence(
                start: s.start, end: s.end, title: s.title, url: nil, active: s.active ?? true
            )
        }

        let sessions = sessionStore?.sessions ?? ScreenCoach.shared?.sessions ?? []
        let tracked: [CrossDeviceFusion.TrackedSpan] = sessions.compactMap { s in
            let sEnd = s.startTime.addingTimeInterval(s.durationMinutes * 60)
            guard sEnd > start && s.startTime < end else { return nil }
            return CrossDeviceFusion.TrackedSpan(
                start: max(s.startTime, start),
                end: min(sEnd, end),
                label: s.type == .work ? (s.label ?? "Focus") : "Break"
            )
        }

        return CrossDeviceFusion.fuse(
            deviceActivities: ScreenWatcher.shared.deviceActivities,
            footprints: footprints,
            macEvidence: macEvidence,
            tracked: tracked,
            places: places,
            from: start,
            to: end,
            now: Date(),
            calendar: cal
        )
    }

    func concurrentActivities(on day: Date) -> [CrossDeviceFusion.ConcurrentActivity] {
        Calendar.current.isDateInToday(day) ? todayResult.concurrentActivities : fused(for: day).concurrentActivities
    }

    func ambientStudyMinutes(on day: Date) -> Double {
        Calendar.current.isDateInToday(day) ? todayResult.ambientStudyMinutes : fused(for: day).ambientStudyMinutes
    }

    func overlappingConcurrent(for start: Date, end: Date, on day: Date) -> [CrossDeviceFusion.ConcurrentActivity] {
        concurrentActivities(on: day).filter { $0.end > start && $0.start < end }
    }

    /// Brief plain-text summary of today's mobile ambient study for briefings / MCP.
    func todayAmbientSummary() -> String? {
        let study = todayResult.concurrentActivities.filter { $0.isStudy }
        guard !study.isEmpty else { return nil }
        let mins = Int(todayResult.totalMobileStudyMinutes.rounded())
        let items = study.prefix(3).map { a -> String in
            let tag = [a.course, a.category].compactMap { $0 }.joined(separator: " ")
            let during = a.attachedToPrimary.map { " during \($0)" } ?? ""
            return "\(a.title) (\(tag), \(Int(a.minutes.rounded()))m\(during))"
        }
        return "\(mins)m mobile/ambient study: " + items.joined(separator: "; ")
    }

    // MARK: - Classification

    private func classify(
        _ fp: CrossDeviceFusion.MobileFootprint,
        allowedCategories: [String],
        at now: Date
    ) -> (String?, String?) {
        let combinedText = [fp.title, fp.channel ?? ""].filter { !$0.isEmpty }.joined(separator: " ")

        // 1. Working Context Graph match (connects e.g. Core Dumped Linux video -> CPSC 3231 SWE).
        if let match = WorkContextStore.shared.match(
            app: fp.app,
            title: fp.title,
            url: fp.url,
            text: combinedText,
            proposedCategory: fp.category,
            proposedUncertain: fp.category == nil,
            proposedSource: .model,
            allowedCategories: allowedCategories,
            at: now
        ) {
            return (match.category, match.course)
        }

        // 2. Deterministic policies & course code detection.
        let courseCtx = CoachCourse.Context(
            coursePrefixes: ClassCalendar.shared.coursePrefixes,
            classes: ClassCalendar.shared.classes(on: fp.start).map {
                CoachCourse.ClassEvent(start: $0.start, end: $0.end, title: $0.title)
            }
        )
        let detectedCourse = CoachCourse.codes(in: combinedText, context: courseCtx).first
        if let code = detectedCourse, let cat = ScreenCourse.category(of: code), allowedCategories.contains(cat) {
            return (cat, code)
        }
        if let url = fp.url, ScreenClassificationPolicy.isLeetCodePractice(title: fp.title, url: url),
           allowedCategories.contains(FocusCategories.leetCode) {
            return (FocusCategories.leetCode, nil)
        }
        if ScreenClassificationPolicy.supportsMLStudy(title: fp.title, text: combinedText),
           allowedCategories.contains("AI") {
            return ("AI", detectedCourse)
        }
        if ScreenClassificationPolicy.isTechnicalVideo(title: fp.title, text: combinedText),
           allowedCategories.contains("SWE") {
            return ("SWE", detectedCourse)
        }
        if fp.source == .ipadNotes, allowedCategories.contains("HW") {
            return ("HW", detectedCourse)
        }
        return (fp.category, detectedCourse)
    }

    private func candidateCategories() -> [String] {
        let tags = settings?.tags ?? ["HW", "Math", "SWE", "AI", "LeetCode", "Quant", "Recruiting", "Reading", "Admin", "Leisure"]
        return tags.filter { !FocusCategories.notFromScreen.contains($0) }
    }

    // MARK: - Persistence

    private func loadFromDisk() {
        let dec = JSONDecoder()
        if let data = try? Data(contentsOf: footprintsURL),
           let saved = try? dec.decode([CrossDeviceFusion.MobileFootprint].self, from: data) {
            footprints = saved
        }
        if let data = try? Data(contentsOf: placesURL),
           let saved = try? dec.decode([CrossDeviceFusion.PlaceLabel].self, from: data) {
            places = saved
        }
    }

    private func saveFootprints() {
        let snapshot = footprints
        let url = footprintsURL
        ioQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    private func savePlaces() {
        let snapshot = places
        let url = placesURL
        ioQueue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
