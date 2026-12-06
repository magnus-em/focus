import Foundation

/// Pure multi-source cross-device fusion engine.
///
/// Combines passive mobile content footprints (YouTube mobile watch history,
/// synced Chrome history, iOS Safari Web Extension active/media sessions, iPad
/// note/PDF edits, Podcasts), hardware physical sensors (CoreMotion 7d log,
/// CLVisit places, HealthKit 5-min step/stand buckets), and anti-inflation
/// mobile foreground events with Mac ground truth to produce:
/// 1. Inflation-resistant mobile app spans (clipping zombie/ghost sessions).
/// 2. Inferred physical blocks during Mac-away stretches (Commute, Exercise, Cooking/Meals).
/// 3. Dual-Layer `ConcurrentActivity` overlays (Layer 2: Ambient Study / Media)
///    that attach alongside primary physical blocks without double-counting 24h wall clock.
public enum CrossDeviceFusion {
    public struct ConcurrentActivity: Codable, Equatable, Sendable, Identifiable {
        public enum Source: String, Codable, Sendable {
            case youtubeMobile
            case chromeSynced
            case safariExtension
            case ipadNotes
            case podcast
            case iosApp
        }

        public var id: String
        public var start: Date
        public var end: Date
        public var category: String
        public var course: String?
        public var title: String
        public var detail: String?
        public var url: String?
        public var device: String
        public var source: Source
        public var isStudy: Bool
        /// The primary physical/tracked category this activity overlapped (e.g. "Meals", "Commute"),
        /// or nil when it happened during a stationary untracked stretch.
        public var attachedToPrimary: String?
        public var confidence: Double

        public var minutes: Double { max(0, end.timeIntervalSince(start) / 60) }

        public init(
            id: String, start: Date, end: Date, category: String, course: String? = nil,
            title: String, detail: String? = nil, url: String? = nil, device: String,
            source: Source, isStudy: Bool, attachedToPrimary: String? = nil, confidence: Double = 0.85
        ) {
            self.id = id; self.start = start; self.end = end; self.category = category
            self.course = course; self.title = title; self.detail = detail; self.url = url
            self.device = device; self.source = source; self.isStudy = isStudy
            self.attachedToPrimary = attachedToPrimary; self.confidence = confidence
        }
    }

    public struct MobileFootprint: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var start: Date
        public var end: Date?
        public var estimatedDuration: TimeInterval?
        public var title: String
        public var channel: String?
        public var url: String?
        public var app: String
        public var device: String
        public var source: ConcurrentActivity.Source
        public var category: String?
        public var course: String?
        public var audioActive: Bool

        public init(
            id: String, start: Date, end: Date? = nil, estimatedDuration: TimeInterval? = nil,
            title: String, channel: String? = nil, url: String? = nil, app: String,
            device: String, source: ConcurrentActivity.Source, category: String? = nil,
            course: String? = nil, audioActive: Bool = false
        ) {
            self.id = id; self.start = start; self.end = end; self.estimatedDuration = estimatedDuration
            self.title = title; self.channel = channel; self.url = url; self.app = app
            self.device = device; self.source = source; self.category = category
            self.course = course; self.audioActive = audioActive
        }
    }

    public struct PlaceLabel: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var category: String
        public var latitude: Double
        public var longitude: Double
        public var radiusMeters: Double
        public var isHome: Bool

        public init(
            id: String = UUID().uuidString, name: String, category: String,
            latitude: Double, longitude: Double, radiusMeters: Double = 140, isHome: Bool = false
        ) {
            self.id = id; self.name = name; self.category = category
            self.latitude = latitude; self.longitude = longitude
            self.radiusMeters = radiusMeters; self.isHome = isHome
        }
    }

    public struct UnlabeledPlace: Equatable, Sendable, Identifiable {
        public var id: String { "\(Int((latitude * 1000).rounded()))_\(Int((longitude * 1000).rounded()))" }
        public var latitude: Double
        public var longitude: Double
        public var visitCount: Int
        public var lastVisit: Date
        public var totalMinutes: Double
    }

    public struct InferredPhysicalBlock: Equatable, Sendable, Identifiable {
        public var id: String
        public var start: Date
        public var end: Date
        public var category: String
        public var label: String
        public var reason: String
        public var device: String
        public var confidence: Double

        public var minutes: Double { max(0, end.timeIntervalSince(start) / 60) }
    }

    public struct CleanAppSpan: Equatable, Sendable, Identifiable {
        public var id: String { "\(device)-\(app)-\(Int(start.timeIntervalSince1970))" }
        public var start: Date
        public var end: Date
        public var device: String
        public var app: String
        public var category: String?
        public var wasCapped: Bool
        public var audioActive: Bool

        public var minutes: Double { max(0, end.timeIntervalSince(start) / 60) }
    }

    public struct MacEvidence: Equatable, Sendable {
        public var start: Date
        public var end: Date
        public var title: String
        public var url: String?
        public var active: Bool

        public init(start: Date, end: Date, title: String = "", url: String? = nil, active: Bool = true) {
            self.start = start; self.end = end; self.title = title; self.url = url; self.active = active
        }
    }

    public struct TrackedSpan: Equatable, Sendable {
        public var start: Date
        public var end: Date
        public var label: String

        public init(start: Date, end: Date, label: String) {
            self.start = start; self.end = end; self.label = label
        }
    }

    public struct Result: Equatable, Sendable {
        public var appSpans: [CleanAppSpan]
        public var physicalBlocks: [InferredPhysicalBlock]
        public var concurrentActivities: [ConcurrentActivity]
        public var unlabeledPlaces: [UnlabeledPlace]

        public init(
            appSpans: [CleanAppSpan] = [],
            physicalBlocks: [InferredPhysicalBlock] = [],
            concurrentActivities: [ConcurrentActivity] = [],
            unlabeledPlaces: [UnlabeledPlace] = []
        ) {
            self.appSpans = appSpans
            self.physicalBlocks = physicalBlocks
            self.concurrentActivities = concurrentActivities
            self.unlabeledPlaces = unlabeledPlaces
        }

        public var ambientStudyMinutes: Double {
            let studyIntervals = concurrentActivities
                .filter { $0.isStudy && $0.attachedToPrimary != nil }
                .map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
            return unionMinutes(studyIntervals)
        }

        public var totalMobileStudyMinutes: Double {
            let studyIntervals = concurrentActivities
                .filter(\.isStudy)
                .map { DateInterval(start: $0.start, end: max($0.start, $0.end)) }
            return unionMinutes(studyIntervals)
        }
    }

    public static let bounceMergeSeconds: TimeInterval = 15
    public static let macOverlapGlanceCapSeconds: TimeInterval = 120
    public static let defaultVideoDurationSeconds: TimeInterval = 10 * 60
    public static let maxFootprintDurationSeconds: TimeInterval = 45 * 60

    /// Full cross-device fusion over `[from, to)` for a day (or rolling window).
    public static func fuse(
        deviceActivities: [DeviceActivity],
        footprints: [MobileFootprint],
        macEvidence: [MacEvidence],
        tracked: [TrackedSpan],
        places: [PlaceLabel],
        from: Date,
        to: Date,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Result {
        let macActive = mergeIntervals(macEvidence.filter(\.active).map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
        let sleepIntervals = mergeIntervals(tracked.filter { $0.label == "Sleep" }.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })
        let workoutIntervals = mergeIntervals(tracked.filter { $0.label == "Exercise" }.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) })

        let appSpans = cleanAppSpans(
            deviceActivities: deviceActivities,
            macActive: macActive,
            sleepIntervals: sleepIntervals,
            workoutIntervals: workoutIntervals,
            from: from, to: to, now: now
        )

        let (physicalBlocks, unlabeledPlaces) = inferPhysicalBlocks(
            deviceActivities: deviceActivities,
            macActive: macActive,
            tracked: tracked,
            places: places,
            from: from, to: to, calendar: calendar
        )

        // Include Safari Web Extension `.web` records as high-fidelity footprints.
        let safariWebFootprints: [MobileFootprint] = deviceActivities
            .filter { $0.kind == .web && ($0.end ?? $0.date) > from && $0.date < to }
            .map { w in
                let duration = w.end.map { max(60, $0.timeIntervalSince(w.date)) }
                return MobileFootprint(
                    id: "web:\(w.id)",
                    start: w.date,
                    end: w.end,
                    estimatedDuration: duration,
                    title: w.title.isEmpty ? (w.url ?? w.app) : w.title,
                    channel: w.metadata?["host"],
                    url: w.url,
                    app: w.app.isEmpty ? "Safari" : w.app,
                    device: w.device,
                    source: .safariExtension,
                    category: w.category,
                    course: w.metadata?["course"],
                    audioActive: w.metadata?["audio"] == "1"
                )
            }

        let concurrent = buildConcurrentActivities(
            footprints: footprints + safariWebFootprints,
            appSpans: appSpans,
            macEvidence: macEvidence,
            macActive: macActive,
            tracked: tracked,
            physicalBlocks: physicalBlocks,
            from: from, to: to, now: now
        )

        return Result(
            appSpans: appSpans,
            physicalBlocks: physicalBlocks,
            concurrentActivities: concurrent,
            unlabeledPlaces: unlabeledPlaces
        )
    }

    // MARK: - 1. Anti-Inflation Gate for Mobile App Opens/Closes

    public static func cleanAppSpans(
        deviceActivities: [DeviceActivity],
        macActive: [DateInterval],
        sleepIntervals: [DateInterval],
        workoutIntervals: [DateInterval],
        from: Date,
        to: Date,
        now: Date
    ) -> [CleanAppSpan] {
        let openClose = deviceActivities.filter { $0.kind == .open || $0.kind == .close }
        var out: [CleanAppSpan] = []

        for device in Set(openClose.map(\.device)).sorted() {
            let events = openClose
                .filter { $0.device == device }
                .sorted { $0.date < $1.date }

            // Debounce Control Center / Notification Center pull quirks:
            // `close` followed within < 15s by `open` of the same app is one continuous stretch.
            var cleaned: [DeviceActivity] = []
            var idx = 0
            while idx < events.count {
                let cur = events[idx]
                if cur.kind == .close,
                   idx + 1 < events.count,
                   events[idx + 1].kind == .open,
                   events[idx + 1].app.caseInsensitiveCompare(cur.app) == .orderedSame,
                   events[idx + 1].date.timeIntervalSince(cur.date) <= bounceMergeSeconds {
                    idx += 2
                    continue
                }
                cleaned.append(cur)
                idx += 1
            }

            for (i, e) in cleaned.enumerated() where e.kind == .open && e.date < to {
                let audioActive = e.metadata?["audio"] == "1"
                let isLocked = e.metadata?["locked"] == "1"
                if isLocked && !audioActive { continue }

                let nextEvent = (i + 1 < cleaned.count) ? cleaned[i + 1] : nil
                let hasMatchingClose = nextEvent.map {
                    $0.kind == .close && $0.app.caseInsensitiveCompare(e.app) == .orderedSame
                } ?? false
                let priorCap = unclosedPriorSeconds(app: e.app, category: e.category, audioActive: audioActive)
                let rawEnd: Date
                let wasCapped: Bool
                if hasMatchingClose, let closeEvent = nextEvent {
                    let hardMax = audioActive ? 45 * 60.0 : 30 * 60.0
                    let capped = min(closeEvent.date, e.date.addingTimeInterval(hardMax))
                    rawEnd = capped
                    wasCapped = closeEvent.date > capped
                } else {
                    let upperBound = min(now, nextEvent?.date ?? now)
                    let priorEnd = e.date.addingTimeInterval(priorCap)
                    rawEnd = min(upperBound, priorEnd)
                    wasCapped = upperBound > priorEnd
                }

                // Clip at Sleep or non-audio Workout intervals (rejects overnight/pocket ghosts).
                let start = max(e.date, from)
                var end = min(rawEnd, to)
                if overlaps(DateInterval(start: start, end: max(start, end)), anyOf: sleepIntervals) {
                    continue
                }
                if !audioActive, overlaps(DateInterval(start: start, end: max(start, end)), anyOf: workoutIntervals) {
                    continue
                }

                // Mac Ground-Truth Dominance: if user is actively typing/clicking on Mac,
                // cap unclosed/overlapping mobile app spans to a brief glance unless audio playing.
                if !audioActive {
                    if let firstMac = macActive.first(where: { $0.end > start && $0.start < end }) {
                        if firstMac.start <= start {
                            end = min(end, start.addingTimeInterval(macOverlapGlanceCapSeconds))
                        } else {
                            end = min(end, firstMac.start.addingTimeInterval(macOverlapGlanceCapSeconds))
                        }
                    }
                }

                guard end.timeIntervalSince(start) >= 20 else { continue }

                if var last = out.last,
                   last.device == device,
                   last.app.caseInsensitiveCompare(e.app) == .orderedSame,
                   start.timeIntervalSince(last.end) <= 60 {
                    last.end = max(last.end, end)
                    last.wasCapped = last.wasCapped || wasCapped
                    last.audioActive = last.audioActive || audioActive
                    out[out.count - 1] = last
                } else {
                    out.append(CleanAppSpan(
                        start: start, end: end, device: device, app: e.app,
                        category: e.category, wasCapped: wasCapped, audioActive: audioActive
                    ))
                }
            }
        }
        return out.sorted { $0.start < $1.start }
    }

    /// Tight duration priors when iOS did not fire `App Closed` (e.g. screen locked directly).
    public static func unclosedPriorSeconds(app: String, category: String?, audioActive: Bool) -> TimeInterval {
        let low = app.lowercased()
        if audioActive || low.contains("youtube") || low.contains("podcast") || low.contains("video") {
            return 15 * 60
        }
        if low.contains("notability") || low.contains("goodnotes") || low.contains("kindle")
            || low.contains("books") || low.contains("reading") || low.contains("anki")
            || low.contains("pdf") || low.contains("safari") {
            return 15 * 60
        }
        if let category, !FocusCategories.isLife(category) {
            return 12 * 60
        }
        return 5 * 60
    }

    // MARK: - 2. Content Footprints & Dual-Layer Concurrent Activities

    public static func buildConcurrentActivities(
        footprints: [MobileFootprint],
        appSpans: [CleanAppSpan],
        macEvidence: [MacEvidence],
        macActive: [DateInterval],
        tracked: [TrackedSpan],
        physicalBlocks: [InferredPhysicalBlock],
        from: Date,
        to: Date,
        now: Date
    ) -> [ConcurrentActivity] {
        let sorted = footprints
            .filter { $0.start < to && ($0.end ?? $0.start.addingTimeInterval(maxFootprintDurationSeconds)) > from }
            .sorted { $0.start < $1.start }

        var out: [ConcurrentActivity] = []
        var seenIDs = Set<String>()

        for (idx, fp) in sorted.enumerated() {
            guard seenIDs.insert(fp.id).inserted else { continue }
            // Skip if the exact same video/URL/title was already on the Mac screen near this timestamp.
            if wasSeenOnMac(fp, in: macEvidence) { continue }

            let start = max(fp.start, from)
            let rawEnd: Date
            if let explicitEnd = fp.end, explicitEnd > fp.start {
                rawEnd = min(explicitEnd, fp.start.addingTimeInterval(maxFootprintDurationSeconds))
            } else {
                var duration = min(fp.estimatedDuration ?? defaultVideoDurationSeconds, maxFootprintDurationSeconds)
                // Bound by next footprint from the same source/device.
                if let nextSame = sorted[(idx + 1)...].first(where: { $0.source == fp.source && $0.start > fp.start }) {
                    duration = min(duration, max(60, nextSame.start.timeIntervalSince(fp.start)))
                }
                // Bound by Mac active return (if user wasn't at Mac at `fp.start`, returning to Mac ends mobile watch).
                let atMacAtStart = macActive.contains { $0.contains(fp.start) }
                if !atMacAtStart, let nextMac = macActive.first(where: { $0.start > fp.start.addingTimeInterval(60) }) {
                    duration = min(duration, nextMac.start.timeIntervalSince(fp.start))
                }
                // Bound by matching app close if we have a clean app span around `fp.start`.
                if let span = appSpans.first(where: { $0.start <= fp.start.addingTimeInterval(120) && $0.end >= fp.start }) {
                    duration = min(duration, max(60, span.end.timeIntervalSince(fp.start)))
                }
                rawEnd = min(now, fp.start.addingTimeInterval(max(60, duration)))
            }

            let end = min(rawEnd, to)
            guard end.timeIntervalSince(start) >= 60 else { continue }

            let category = fp.category ?? inferFallbackCategory(fp)
            let isStudy = !FocusCategories.isLife(category) && category != "Break"
            let interval = DateInterval(start: start, end: end)
            let primary = overlappingPrimaryLabel(interval, tracked: tracked, physical: physicalBlocks)
            let detail = fp.channel.flatMap { $0.isEmpty ? nil : $0 } ?? fp.app

            out.append(ConcurrentActivity(
                id: fp.id,
                start: start,
                end: end,
                category: category,
                course: fp.course,
                title: fp.title,
                detail: detail,
                url: fp.url,
                device: fp.device,
                source: fp.source,
                isStudy: isStudy,
                attachedToPrimary: primary,
                confidence: fp.source == .safariExtension || fp.source == .ipadNotes ? 0.92 : 0.84
            ))
        }
        return out
    }

    private static func wasSeenOnMac(_ fp: MobileFootprint, in macEvidence: [MacEvidence]) -> Bool {
        let videoID = fp.url.flatMap(youtubeVideoID)
        let normTitle = normalizeKey(fp.title)
        let normURL = fp.url.map(normalizeURL)

        for ev in macEvidence {
            guard abs(ev.start.timeIntervalSince(fp.start)) <= 12 * 60 || (ev.start <= fp.start && ev.end >= fp.start) else {
                continue
            }
            if let videoID, let evURL = ev.url, youtubeVideoID(evURL) == videoID { return true }
            if let normURL, let evURL = ev.url, normalizeURL(evURL) == normURL { return true }
            if normTitle.count >= 10 {
                let evTitle = normalizeKey(ev.title)
                if evTitle.contains(normTitle) || normTitle.contains(evTitle) { return true }
            }
        }
        return false
    }

    private static func inferFallbackCategory(_ fp: MobileFootprint) -> String {
        if let url = fp.url, ScreenClassificationPolicy.isLeetCodePractice(title: fp.title, url: url) {
            return FocusCategories.leetCode
        }
        if ScreenClassificationPolicy.supportsMLStudy(title: fp.title, text: fp.channel ?? "") {
            return "AI"
        }
        if ScreenClassificationPolicy.isTechnicalVideo(title: fp.title, text: fp.channel ?? "") {
            return "SWE"
        }
        if fp.source == .ipadNotes { return "HW" }
        return fp.source == .youtubeMobile ? "Leisure" : "Reading"
    }

    private static func overlappingPrimaryLabel(
        _ interval: DateInterval,
        tracked: [TrackedSpan],
        physical: [InferredPhysicalBlock]
    ) -> String? {
        var best: (label: String, overlap: TimeInterval)?
        for t in tracked {
            let ov = overlapSeconds(interval, DateInterval(start: t.start, end: max(t.start, t.end)))
            if ov >= 60, best.map({ ov > $0.overlap }) ?? true {
                best = (t.label, ov)
            }
        }
        if let best { return best.label }
        for p in physical {
            let ov = overlapSeconds(interval, DateInterval(start: p.start, end: max(p.start, p.end)))
            if ov >= 60, best.map({ ov > $0.overlap }) ?? true {
                best = (p.category, ov)
            }
        }
        return best?.label
    }

    // MARK: - 3. Physical Context Inference (CoreMotion + CLVisit + HealthKit Buckets)

    public static func inferPhysicalBlocks(
        deviceActivities: [DeviceActivity],
        macActive: [DateInterval],
        tracked: [TrackedSpan],
        places: [PlaceLabel],
        from: Date,
        to: Date,
        calendar: Calendar = .current
    ) -> ([InferredPhysicalBlock], [UnlabeledPlace]) {
        let covered = mergeIntervals(
            tracked.map { DateInterval(start: $0.start, end: max($0.start, $0.end)) } + macActive
        )
        var inferred: [InferredPhysicalBlock] = []
        var rawUnlabeled: [(lat: Double, lon: Double, start: Date, end: Date)] = []

        // A. CoreMotion spans: walking/automotive (>= 5m) -> Commute; running/cycling (>= 10m) -> Exercise.
        let motions = deviceActivities.filter { $0.kind == .motion && ($0.end ?? $0.date) > from && $0.date < to }
        for m in motions {
            guard let end = m.end, end > m.date else { continue }
            let kind = m.app.lowercased()
            let category: String
            let label: String
            let minSecs: TimeInterval
            if kind == "running" || kind == "cycling" {
                category = "Exercise"
                label = kind == "running" ? "Run (CoreMotion)" : "Cycling (CoreMotion)"
                minSecs = 10 * 60
            } else if kind == "walking" || kind == "automotive" {
                category = "Commute"
                label = kind == "walking" ? "Walking (CoreMotion)" : "Transit / Driving (CoreMotion)"
                minSecs = 5 * 60
            } else {
                continue
            }
            for gap in subtract(DateInterval(start: max(m.date, from), end: min(end, to)), subtracting: covered) where gap.duration >= minSecs {
                inferred.append(InferredPhysicalBlock(
                    id: "motion:\(m.id):\(Int(gap.start.timeIntervalSince1970))",
                    start: gap.start, end: gap.end,
                    category: category, label: label,
                    reason: "\(Int(gap.duration / 60))m \(kind) detected on \(m.device)",
                    device: m.device, confidence: 0.88
                ))
            }
        }

        // B. CLVisit place stays: match known PlaceLabels; collect unknown frequent stays.
        let visits = deviceActivities.filter { $0.kind == .visit && ($0.end ?? $0.date) > from && $0.date < to }
        var homeIntervals: [DateInterval] = []
        for v in visits {
            guard let end = v.end, end > v.date,
                  let latStr = v.metadata?["lat"], let lonStr = v.metadata?["lon"],
                  let lat = Double(latStr), let lon = Double(lonStr) else { continue }
            let span = DateInterval(start: max(v.date, from), end: min(end, to))
            if let place = matchPlace(lat: lat, lon: lon, in: places) {
                if place.isHome {
                    homeIntervals.append(span)
                } else {
                    for gap in subtract(span, subtracting: covered) where gap.duration >= 10 * 60 {
                        inferred.append(InferredPhysicalBlock(
                            id: "visit:\(v.id):\(Int(gap.start.timeIntervalSince1970))",
                            start: gap.start, end: gap.end,
                            category: place.category, label: place.name,
                            reason: "At \(place.name) (\(Int(gap.duration / 60))m via CLVisit)",
                            device: v.device, confidence: 0.85
                        ))
                    }
                }
            } else if span.duration >= 15 * 60 {
                rawUnlabeled.append((lat, lon, span.start, span.end))
            }
        }

        // C. HealthKit 5-min step/stand buckets at Home during meal hours -> Cooking / Meals hint.
        let buckets = deviceActivities
            .filter { $0.kind == .healthBucket && ($0.end ?? $0.date) > from && $0.date < to }
            .sorted { $0.date < $1.date }
        let existingCovered = mergeIntervals(covered + inferred.map { DateInterval(start: $0.start, end: $0.end) })
        var kitchenRun: (start: Date, end: Date, steps: Int, standMins: Double, device: String)?
        func flushKitchenRun() {
            guard let run = kitchenRun else { return }
            kitchenRun = nil
            let dur = run.end.timeIntervalSince(run.start)
            guard dur >= 12 * 60, run.steps >= 20, run.steps <= 600, run.standMins >= 5 else { return }
            for gap in subtract(DateInterval(start: run.start, end: run.end), subtracting: existingCovered) where gap.duration >= 10 * 60 {
                inferred.append(InferredPhysicalBlock(
                    id: "kitchen:\(Int(gap.start.timeIntervalSince1970))",
                    start: gap.start, end: gap.end,
                    category: "Meals",
                    label: "Cooking / Kitchen",
                    reason: "Standing & moving at home during mealtime (\(run.steps) steps, Mac away)",
                    device: run.device,
                    confidence: 0.72
                ))
            }
        }

        for b in buckets {
            guard let end = b.end, end > b.date else { continue }
            let steps = Int(Double(b.metadata?["steps"] ?? "0") ?? 0)
            let stand = Double(b.metadata?["stand"] ?? "0") ?? 0
            let interval = DateInterval(start: max(b.date, from), end: min(end, to))
            let atHome = homeIntervals.isEmpty || overlaps(interval, anyOf: homeIntervals)
            let mealHour = isMealHour(interval.start, calendar: calendar)
            let isKitchenMotion = atHome && mealHour && (steps >= 5 || stand >= 2) && steps <= 250
            if isKitchenMotion {
                if var cur = kitchenRun, interval.start.timeIntervalSince(cur.end) <= 10 * 60 {
                    cur.end = max(cur.end, interval.end)
                    cur.steps += steps
                    cur.standMins += stand
                    kitchenRun = cur
                } else {
                    flushKitchenRun()
                    kitchenRun = (interval.start, interval.end, steps, stand, b.device)
                }
            } else {
                flushKitchenRun()
            }
        }
        flushKitchenRun()

        // Cluster unlabeled visits within 140m.
        var clusters: [UnlabeledPlace] = []
        for u in rawUnlabeled {
            let mins = u.end.timeIntervalSince(u.start) / 60
            if let i = clusters.firstIndex(where: { haversineMeters(u.lat, u.lon, $0.latitude, $0.longitude) <= 140 }) {
                clusters[i].visitCount += 1
                clusters[i].lastVisit = max(clusters[i].lastVisit, u.end)
                clusters[i].totalMinutes += mins
            } else {
                clusters.append(UnlabeledPlace(latitude: u.lat, longitude: u.lon, visitCount: 1, lastVisit: u.end, totalMinutes: mins))
            }
        }

        return (inferred.sorted { $0.start < $1.start }, clusters.sorted { $0.totalMinutes > $1.totalMinutes })
    }

    // MARK: - Helpers

    public static func youtubeVideoID(_ urlString: String) -> String? {
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else { return nil }
        if host.contains("youtu.be") {
            let id = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return id.isEmpty ? nil : id
        }
        guard host.contains("youtube.com") else { return nil }
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = comps.queryItems?.first(where: { $0.name == "v" })?.value, !v.isEmpty {
            return v
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        if parts.count >= 2, parts[0] == "shorts" || parts[0] == "live" || parts[0] == "embed" {
            return parts[1]
        }
        return nil
    }

    public static func haversineMeters(_ lat1: Double, _ lon1: Double, _ lat2: Double, _ lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180
        let dLon = (lon2 - lon1) * .pi / 180
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180) * cos(lat2 * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * atan2(sqrt(a), sqrt(max(0, 1 - a)))
    }

    private static func matchPlace(lat: Double, lon: Double, in places: [PlaceLabel]) -> PlaceLabel? {
        places
            .map { ($0, haversineMeters(lat, lon, $0.latitude, $0.longitude)) }
            .filter { $0.1 <= $0.0.radiusMeters }
            .min { $0.1 < $1.1 }?
            .0
    }

    private static func isMealHour(_ date: Date, calendar: Calendar) -> Bool {
        let h = calendar.component(.hour, from: date)
        let m = calendar.component(.minute, from: date)
        let mins = h * 60 + m
        return (7 * 60 ... 10 * 60 + 30).contains(mins)
            || (11 * 60 + 30 ... 14 * 60 + 30).contains(mins)
            || (17 * 60 ... 21 * 60 + 30).contains(mins)
    }

    private static func normalizeKey(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: #"\(\d+\)\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: " - youtube", with: "")
            .replacingOccurrences(of: "🔊", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func normalizeURL(_ s: String) -> String {
        var out = s.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = out.firstIndex(of: "#") { out = String(out[..<hash]) }
        if out.hasSuffix("/") { out.removeLast() }
        return out
    }

    private static func mergeIntervals(_ intervals: [DateInterval]) -> [DateInterval] {
        let valid = intervals.filter { $0.duration > 0 }.sorted { $0.start < $1.start }
        var out: [DateInterval] = []
        for iv in valid {
            if let last = out.last, iv.start <= last.end {
                out[out.count - 1] = DateInterval(start: last.start, end: max(last.end, iv.end))
            } else {
                out.append(iv)
            }
        }
        return out
    }

    private static func unionMinutes(_ intervals: [DateInterval]) -> Double {
        mergeIntervals(intervals).reduce(0) { $0 + $1.duration / 60 }
    }

    private static func overlaps(_ a: DateInterval, anyOf list: [DateInterval]) -> Bool {
        list.contains { $0.start < a.end && $0.end > a.start }
    }

    private static func overlapSeconds(_ a: DateInterval, _ b: DateInterval) -> TimeInterval {
        max(0, min(a.end, b.end).timeIntervalSince(max(a.start, b.start)))
    }

    private static func subtract(_ base: DateInterval, subtracting cutouts: [DateInterval]) -> [DateInterval] {
        guard base.duration > 0 else { return [] }
        var cursor = base.start
        var out: [DateInterval] = []
        for c in cutouts where c.end > base.start && c.start < base.end {
            if c.start > cursor {
                out.append(DateInterval(start: cursor, end: min(c.start, base.end)))
            }
            cursor = max(cursor, c.end)
            if cursor >= base.end { break }
        }
        if cursor < base.end {
            out.append(DateInterval(start: cursor, end: base.end))
        }
        return out
    }
}
