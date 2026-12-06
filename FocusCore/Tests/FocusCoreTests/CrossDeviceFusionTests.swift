import XCTest
@testable import FocusCore

final class CrossDeviceFusionTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: -5 * 3600)!
        return c
    }

    private func date(_ hour: Int, _ minute: Int, _ second: Int = 0) -> Date {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 6
        comps.hour = hour; comps.minute = minute; comps.second = second
        comps.timeZone = cal.timeZone
        return cal.date(from: comps)!
    }

    func testAntiInflationMergesBounceCapsUnclosedAndRejectsSleepAndMacOverlap() {
        let dayStart = date(0, 0)
        let dayEnd = date(23, 59)

        let events: [DeviceActivity] = [
            // 1. Instagram opened at 2:00 PM, Control Center bounce at 2:02:00 -> 2:02:08, closed at 2:06:00
            DeviceActivity(id: "e1", kind: .open, device: "iPhone", app: "Instagram", date: date(14, 0), category: "Leisure"),
            DeviceActivity(id: "e2", kind: .close, device: "iPhone", app: "Instagram", date: date(14, 2, 0)),
            DeviceActivity(id: "e3", kind: .open, device: "iPhone", app: "Instagram", date: date(14, 2, 8), category: "Leisure"),
            DeviceActivity(id: "e4", kind: .close, device: "iPhone", app: "Instagram", date: date(14, 6, 0)),
            // 2. Unclosed Instagram open at 3:00 PM (user locked phone) -> capped at 5m prior, NOT hours!
            DeviceActivity(id: "e5", kind: .open, device: "iPhone", app: "Instagram", date: date(15, 0), category: "Leisure"),
            // 3. Phantom 3:00 AM open during Sleep -> rejected completely
            DeviceActivity(id: "e6", kind: .open, device: "iPhone", app: "Safari", date: date(3, 0), category: "Leisure"),
            // 4. Unclosed Messages open at 4:00 PM while Mac is actively typed on -> capped to 2m glance
            DeviceActivity(id: "e7", kind: .open, device: "iPhone", app: "Messages", date: date(16, 0), category: "Social"),
        ]

        let result = CrossDeviceFusion.fuse(
            deviceActivities: events,
            footprints: [],
            macEvidence: [
                .init(start: date(15, 55), end: date(16, 40), title: "VS Code", active: true)
            ],
            tracked: [
                .init(start: date(1, 0), end: date(8, 0), label: "Sleep")
            ],
            places: [],
            from: dayStart, to: dayEnd, now: date(18, 0), calendar: cal
        )

        XCTAssertEqual(result.appSpans.count, 3)
        // Bounce merged into single 6m Instagram span
        XCTAssertEqual(result.appSpans[0].app, "Instagram")
        XCTAssertEqual(result.appSpans[0].minutes, 6, accuracy: 0.1)
        // Unclosed Instagram capped at 5m prior
        XCTAssertEqual(result.appSpans[1].app, "Instagram")
        XCTAssertEqual(result.appSpans[1].minutes, 5, accuracy: 0.1)
        XCTAssertTrue(result.appSpans[1].wasCapped)
        // Mac active dominance caps Messages to <= 2m glance
        XCTAssertEqual(result.appSpans[2].app, "Messages")
        XCTAssertLessThanOrEqual(result.appSpans[2].minutes, 2.01)
    }

    func testCookingWhileWatchingCoreDumpedProducesDualLayerAmbientStudy() {
        let dayStart = date(0, 0)
        let dayEnd = date(23, 59)
        let home = CrossDeviceFusion.PlaceLabel(
            name: "Home", category: "Home", latitude: 41.3111, longitude: -72.9267, isHome: true
        )

        // User is at Home (CLVisit), Mac is away 17:15-17:45, standing + light steps in kitchen,
        // and watched a 14m Core Dumped Linux video on iPhone YouTube at 17:20!
        let signals: [DeviceActivity] = [
            DeviceActivity(
                id: "v1", kind: .visit, device: "iPhone", app: "CLVisit",
                date: date(16, 0), end: date(19, 0),
                metadata: ["lat": "41.3111", "lon": "-72.9267"]
            ),
            DeviceActivity(
                id: "h1", kind: .healthBucket, device: "iPhone", app: "Health",
                date: date(17, 15), end: date(17, 25),
                metadata: ["steps": "35", "stand": "8"]
            ),
            DeviceActivity(
                id: "h2", kind: .healthBucket, device: "iPhone", app: "Health",
                date: date(17, 25), end: date(17, 40),
                metadata: ["steps": "48", "stand": "12"]
            ),
        ]

        let youtubeWatch = CrossDeviceFusion.MobileFootprint(
            id: "yt:SwIPOf2YAgI:1720",
            start: date(17, 20),
            estimatedDuration: 14 * 60,
            title: "The Weird Way Linux Creates Processes",
            channel: "Core Dumped",
            url: "https://www.youtube.com/watch?v=SwIPOf2YAgI",
            app: "YouTube",
            device: "iPhone",
            source: .youtubeMobile,
            category: "SWE",
            course: "CPSC 3231",
            audioActive: true
        )

        let result = CrossDeviceFusion.fuse(
            deviceActivities: signals,
            footprints: [youtubeWatch],
            macEvidence: [
                .init(start: date(16, 0), end: date(17, 12), title: "VS Code", active: true),
                .init(start: date(17, 45), end: date(18, 30), title: "VS Code", active: true),
            ],
            tracked: [
                .init(start: date(16, 0), end: date(17, 12), label: "SWE"),
                .init(start: date(17, 45), end: date(18, 30), label: "SWE"),
            ],
            places: [home],
            from: dayStart, to: dayEnd, now: date(18, 30), calendar: cal
        )

        // Layer 1: Cooking / Kitchen inferred as Meals (17:15-17:40)
        XCTAssertEqual(result.physicalBlocks.count, 1)
        XCTAssertEqual(result.physicalBlocks[0].category, "Meals")
        XCTAssertEqual(result.physicalBlocks[0].label, "Cooking / Kitchen")

        // Layer 2: Core Dumped attached as Concurrent Ambient Study (SWE · CPSC 3231, 14m)
        XCTAssertEqual(result.concurrentActivities.count, 1)
        let ambient = result.concurrentActivities[0]
        XCTAssertEqual(ambient.category, "SWE")
        XCTAssertEqual(ambient.course, "CPSC 3231")
        XCTAssertEqual(ambient.attachedToPrimary, "Meals")
        XCTAssertTrue(ambient.isStudy)
        XCTAssertEqual(ambient.minutes, 14, accuracy: 0.1)
        XCTAssertEqual(result.ambientStudyMinutes, 14, accuracy: 0.1)
    }

    func testYouTubeDeduplicationDropsVideoAlreadyWatchedOnMac() {
        let dayStart = date(0, 0)
        let dayEnd = date(23, 59)

        let yt = CrossDeviceFusion.MobileFootprint(
            id: "yt:SwIPOf2YAgI:1650",
            start: date(16, 50),
            estimatedDuration: 14 * 60,
            title: "The Weird Way Linux Creates Processes",
            channel: "Core Dumped",
            url: "https://www.youtube.com/watch?v=SwIPOf2YAgI",
            app: "YouTube",
            device: "iPhone",
            source: .youtubeMobile,
            category: "SWE",
            course: "CPSC 3231"
        )

        let result = CrossDeviceFusion.fuse(
            deviceActivities: [],
            footprints: [yt],
            macEvidence: [
                .init(
                    start: date(16, 48), end: date(17, 2),
                    title: "(805) The Weird Way Linux Creates Processes - YouTube",
                    url: "https://www.youtube.com/watch?v=SwIPOf2YAgI",
                    active: true
                )
            ],
            tracked: [.init(start: date(16, 48), end: date(17, 2), label: "SWE")],
            places: [],
            from: dayStart, to: dayEnd, now: date(18, 0), calendar: cal
        )

        XCTAssertTrue(result.concurrentActivities.isEmpty)
    }

    func testCoreMotionWalkingAndLabeledGymInferPhysicalBlocks() {
        let dayStart = date(0, 0)
        let dayEnd = date(23, 59)
        let gym = CrossDeviceFusion.PlaceLabel(
            name: "Payne Whitney Gym", category: "Exercise",
            latitude: 41.3145, longitude: -72.9310, isHome: false
        )

        let signals: [DeviceActivity] = [
            DeviceActivity(id: "m1", kind: .motion, device: "iPhone", app: "walking", date: date(11, 0), end: date(11, 14)),
            DeviceActivity(
                id: "v1", kind: .visit, device: "iPhone", app: "CLVisit",
                date: date(11, 15), end: date(12, 10),
                metadata: ["lat": "41.3145", "lon": "-72.9310"]
            ),
        ]

        let result = CrossDeviceFusion.fuse(
            deviceActivities: signals,
            footprints: [],
            macEvidence: [],
            tracked: [],
            places: [gym],
            from: dayStart, to: dayEnd, now: date(13, 0), calendar: cal
        )

        XCTAssertEqual(result.physicalBlocks.count, 2)
        XCTAssertEqual(result.physicalBlocks[0].category, "Commute")
        XCTAssertEqual(result.physicalBlocks[0].minutes, 14, accuracy: 0.1)
        XCTAssertEqual(result.physicalBlocks[1].category, "Exercise")
        XCTAssertEqual(result.physicalBlocks[1].label, "Payne Whitney Gym")
    }
}
