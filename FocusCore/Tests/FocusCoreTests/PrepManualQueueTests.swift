import XCTest
@testable import FocusCore

final class PrepManualQueueTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ id: String, minutes: Int = 25) -> PrepItem {
        PrepItem(id: id, track: .swe, format: .algorithm, title: id.uppercased(), topic: "Graphs",
                 difficulty: .medium, frequency: 5, lcSlug: id, lcListMask: 1)
    }

    private func slot(_ id: String) -> PrepPlanner.Slot {
        PrepPlanner.Slot(id: "s-\(id)", kind: .primary, item: item(id), estimatedMinutes: 25,
                         reason: "planner \(id)", candidateCount: 3)
    }

    private var byID: [String: PrepItem] {
        Dictionary(uniqueKeysWithValues: ["a", "b", "c", "d", "x"].map { ($0, item($0)) })
    }

    func testUserEntriesComeFirstAndKeepPlannerReason() {
        let plan = PrepPlanner.Plan(budgetMinutes: 90, slots: [slot("a"), slot("b"), slot("c")], summary: "", trackOrder: [.swe])
        let out = PrepManualQueue.apply([PrepQueueEntry(itemID: "x", addedAt: t0), PrepQueueEntry(itemID: "b", addedAt: t0)],
                                        to: plan, catalogByID: byID)
        XCTAssertEqual(out.slots.map(\.item.id), ["x", "b", "a", "c"])
        XCTAssertEqual(out.slots[0].reason, "Added by you")
        XCTAssertEqual(out.slots[1].reason, "planner b")
        XCTAssertEqual(out.slots[0].kind, .yourPick)
    }

    func testPlannerSlotsDropWhenOverBudget() {
        let plan = PrepPlanner.Plan(budgetMinutes: 60, slots: [slot("a"), slot("b")], summary: "", trackOrder: [.swe])
        let out = PrepManualQueue.apply([PrepQueueEntry(itemID: "x", addedAt: t0), PrepQueueEntry(itemID: "c", addedAt: t0)],
                                        to: plan, catalogByID: byID)
        XCTAssertEqual(out.slots.map(\.item.id), ["x", "c"])
    }

    func testEntryLeavesOnceLoggedAfterAdding() {
        let q = [PrepQueueEntry(itemID: "a", addedAt: t0), PrepQueueEntry(itemID: "b", addedAt: t0)]
        let before = PrepRep(itemID: "a", title: "A", track: .swe, topic: "Graphs", difficulty: .medium,
                             date: t0.addingTimeInterval(-3600), rating: .solid, seconds: 900, targetMinutes: 25, usedHelp: false)
        XCTAssertEqual(PrepManualQueue.open(q, reps: [before], catalogByID: byID).map(\.itemID), ["a", "b"])
        let after = PrepRep(itemID: "a", title: "A", track: .swe, topic: "Graphs", difficulty: .medium,
                            date: t0.addingTimeInterval(600), rating: .solid, seconds: 900, targetMinutes: 25, usedHelp: false)
        XCTAssertEqual(PrepManualQueue.open(q, reps: [after], catalogByID: byID).map(\.itemID), ["b"])
    }

    func testMovingPinsRowsDownToTheMovedOne() {
        let moved = PrepManualQueue.move("c", to: 0, displayed: ["a", "b", "c", "d"], queue: [], now: t0)
        XCTAssertEqual(moved.map(\.itemID), ["c", "a", "b"])
        let down = PrepManualQueue.move("a", to: 1, displayed: ["a", "b", "c", "d"], queue: [], now: t0)
        XCTAssertEqual(down.map(\.itemID), ["b", "a"])
    }

    func testMovingKeepsExistingPinsAndTheirAddedTime() {
        let earlier = t0.addingTimeInterval(-7200)
        let queue = [PrepQueueEntry(itemID: "x", addedAt: earlier), PrepQueueEntry(itemID: "b", addedAt: earlier)]
        let moved = PrepManualQueue.move("x", to: 1, displayed: ["x", "b", "a", "c"], queue: queue, now: t0)
        XCTAssertEqual(moved.map(\.itemID), ["b", "x"])
        XCTAssertEqual(moved.first { $0.itemID == "x" }?.addedAt, earlier)
    }

    func testOldStateWithoutQueueStillDecodes() throws {
        let data = Data(#"{"metaByID":{},"pendingSync":[],"dismissedSyncIDs":[],"unloggedStopwatches":[],"customItems":[],"migratedLegacyAttempts":true}"#.utf8)
        let state = try JSONDecoder().decode(PrepPersistedState.self, from: data)
        XCTAssertTrue(state.migratedLegacyAttempts)
        XCTAssertTrue(state.manualQueue.isEmpty)
    }
}
