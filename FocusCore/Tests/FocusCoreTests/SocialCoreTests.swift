import Foundation
import XCTest
@testable import FocusCore

final class SocialCoreTests: XCTestCase {
    func testEdgeProjectionRedactsFieldsByPrivacyTierAndGhostMode() {
        let now = Date(timeIntervalSince1970: 1_796_050_000)
        let input = SocialProjector.PresenceInput(
            userId: "u1",
            displayName: "Magnus Melbourne",
            rawStatus: .drifting,
            verification: .verifiedDesk,
            categoryName: "SWE",
            colorToken: "blue",
            sanitizedHeadline: "Fixing https://github.com/secret/repo with me@yale.edu on CPSC 3231",
            blockStartedAt: now.addingTimeInterval(-1800),
            unbrokenStreakStartedAt: now.addingTimeInterval(-1200),
            todayVerifiedMinutes: 140,
            todayTotalFocusMinutes: 155,
            dailyGoalMinutes: 240,
            longestStretchMinutes: 52,
            pactEnabled: true,
            seq: 4,
            now: now
        )

        let tier0 = SocialProjector.projectPresence(input, tier: .pulse, ghostMode: false)
        XCTAssertEqual(tier0.status, .focusing) // drifting hidden below tier 3
        XCTAssertNil(tier0.categoryLabel)
        XCTAssertNil(tier0.headline)
        XCTAssertNil(tier0.unbrokenStreakStartedAt)

        let tier1 = SocialProjector.projectPresence(input, tier: .category, ghostMode: false)
        XCTAssertEqual(tier1.status, .focusing)
        XCTAssertEqual(tier1.categoryLabel, "SWE")
        XCTAssertNil(tier1.headline)
        XCTAssertNotNil(tier1.unbrokenStreakStartedAt)

        let tier2 = SocialProjector.projectPresence(input, tier: .story, ghostMode: false)
        XCTAssertEqual(tier2.status, .focusing)
        XCTAssertNotNil(tier2.headline)
        XCTAssertFalse(tier2.headline!.contains("https://"))
        XCTAssertFalse(tier2.headline!.contains("me@yale.edu"))

        let tier3 = SocialProjector.projectPresence(input, tier: .pact, ghostMode: false)
        XCTAssertEqual(tier3.status, .drifting)
        XCTAssertTrue(tier3.pactEnabled)

        let ghost = SocialProjector.projectPresence(input, tier: .pact, ghostMode: true)
        XCTAssertEqual(ghost.status, .ghost)
        XCTAssertEqual(ghost.todayVerifiedMinutes, 0)
        XCTAssertNil(ghost.categoryLabel)
        XCTAssertNil(ghost.headline)
    }

    func testRewardMailboxQueuesDuringFocusAndUnlocksAtBlockEnd() {
        var box = SocialRewardMailbox()
        let cheer = SocialRewardEvent(kind: .cheer, fromUserId: "u2", fromName: "Alex", emoji: "🔥", message: "Alex cheered your 50m stretch")
        let eyes = SocialRewardEvent(kind: .eyesBack, fromUserId: "u2", fromName: "Alex", emoji: "👀", message: "Alex: Eyes back!")

        box.receive(cheer, isFocusing: true)
        XCTAssertEqual(box.queuedDuringFocus.count, 1)
        XCTAssertEqual(box.delivered.count, 0)

        // Opt-in Eyes Back breaks through immediately when drifting.
        box.receive(eyes, isFocusing: true)
        XCTAssertEqual(box.delivered.count, 1)

        let unlocked = box.unlockOnBlockEnd()
        XCTAssertEqual(unlocked.count, 1)
        XCTAssertEqual(unlocked.first?.kind, .cheer)
        XCTAssertEqual(box.delivered.count, 2)
        XCTAssertEqual(box.queuedDuringFocus.count, 0)
    }

    func testFairScoringGoalFloorCapAndCoopMultiplier() {
        // 5-min goal is floored to 60m so tiny goals cannot game points.
        let gamed = SocialScoring.dailyPoints(verifiedMinutes: 30, lockedGoalMinutes: 5, longestStretchMinutes: 30, deepTargetMinutes: 45)
        XCTAssertEqual(gamed, 50 + 67)

        // Co-op 1.5x combo bonus applies to verified co-op minutes, still capped at 200 Focus + 100 Deep = 300.
        let solo = SocialScoring.dailyPoints(verifiedMinutes: 120, lockedGoalMinutes: 240, longestStretchMinutes: 45, deepTargetMinutes: 45, coopVerifiedMinutes: 0)
        let coop = SocialScoring.dailyPoints(verifiedMinutes: 120, lockedGoalMinutes: 240, longestStretchMinutes: 45, deepTargetMinutes: 45, coopVerifiedMinutes: 120)
        XCTAssertEqual(solo, 150)
        XCTAssertEqual(coop, 175)

        let capped = SocialScoring.dailyPoints(verifiedMinutes: 900, lockedGoalMinutes: 240, longestStretchMinutes: 180, deepTargetMinutes: 45, coopVerifiedMinutes: 400)
        XCTAssertEqual(capped, 300)
    }

    func testDeskTapAndOvertakeAntiSpamGuards() {
        let now = Date(timeIntervalSince1970: 1_796_060_000)
        let deepSender = SocialPresence(
            userId: "u1", displayName: "Magnus", status: .focusing, verification: .verifiedDesk,
            unbrokenStreakStartedAt: now.addingTimeInterval(-900), sentAt: now
        )
        let shallowSender = SocialPresence(
            userId: "u1", displayName: "Magnus", status: .focusing, verification: .verifiedDesk,
            unbrokenStreakStartedAt: now.addingTimeInterval(-120), sentAt: now
        )
        let idleBrother = SocialPresence(userId: "u2", displayName: "Alex", status: .idle, sentAt: now)

        XCTAssertTrue(SocialScoring.canSendDeskTap(sender: deepSender, recipient: idleBrother, lastTapToRecipientAt: nil, now: now))
        XCTAssertFalse(SocialScoring.canSendDeskTap(sender: shallowSender, recipient: idleBrother, lastTapToRecipientAt: nil, now: now))
        XCTAssertFalse(SocialScoring.canSendDeskTap(sender: deepSender, recipient: idleBrother, lastTapToRecipientAt: now.addingTimeInterval(-600), now: now))

        XCTAssertFalse(SocialScoring.shouldFireOvertake(previousLeadMinutes: -2, newLeadMinutes: 5, lastAlertAt: nil, now: now))
        XCTAssertTrue(SocialScoring.shouldFireOvertake(previousLeadMinutes: -2, newLeadMinutes: 16, lastAlertAt: nil, now: now))
        XCTAssertFalse(SocialScoring.shouldFireOvertake(previousLeadMinutes: -2, newLeadMinutes: 16, lastAlertAt: now.addingTimeInterval(-300), now: now))
    }

    func testDayRibbonCompressionAndCrowns() {
        let base = Date(timeIntervalSince1970: 1_796_029_200) // arbitrary 4 AM anchor
        let blocks = [
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(240 * 60), end: base.addingTimeInterval(285 * 60), label: "SWE", isBreak: false, isFocus: true, verified: true),
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(286 * 60), end: base.addingTimeInterval(330 * 60), label: "SWE", isBreak: false, isFocus: true, verified: true),
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(330 * 60), end: base.addingTimeInterval(345 * 60), label: nil, isBreak: true, isFocus: false, verified: true),
        ]
        let r1 = SocialProjector.buildDayRibbon(
            userId: "u1", displayName: "Magnus", localDayKey: "2026-12-03", rolloverStart: base,
            blocks: blocks, dailyGoalMinutes: 240, longestUnbrokenMinutes: 64, distractionsPerFocusHour: 1.2
        )
        XCTAssertEqual(r1.segments.count, 2) // adjacent SWE blocks within 2m merged + Break
        XCTAssertEqual(r1.verifiedFocusMinutes, 89)
        XCTAssertEqual(r1.firstVerifiedFocusMin, 240)

        let r2 = SocialDayRibbon(
            userId: "u2", displayName: "Alex", localDayKey: "2026-12-03",
            verifiedFocusMinutes: 180, totalFocusMinutes: 180, dailyGoalMinutes: 240,
            longestUnbrokenMinutes: 48, distractionsPerFocusHour: 2.1, firstVerifiedFocusMin: 300
        )
        let crowns = SocialScoring.evaluateDailyCrowns(ribbons: [r1, r2])
        XCTAssertEqual(crowns.first(where: { $0.kind == .ringLeader })?.winnerUserId, "u2")
        XCTAssertEqual(crowns.first(where: { $0.kind == .deepestDiver })?.winnerUserId, "u1")
        XCTAssertEqual(crowns.first(where: { $0.kind == .earlyBird })?.winnerUserId, "u1")
    }

    func testFriendStreakFreezesAndRestDays() {
        let r1 = SocialScoring.advanceFriendStreak(currentDays: 10, freezesRemaining: 2, meClosedRing: true, friendClosedRing: true, meRestDay: false, friendRestDay: false)
        XCTAssertEqual(r1.days, 11)
        let r2 = SocialScoring.advanceFriendStreak(currentDays: 11, freezesRemaining: 2, meClosedRing: false, friendClosedRing: true, meRestDay: true, friendRestDay: false)
        XCTAssertEqual(r2.days, 11)
        XCTAssertEqual(r2.freezesRemaining, 2)
        let r3 = SocialScoring.advanceFriendStreak(currentDays: 11, freezesRemaining: 2, meClosedRing: false, friendClosedRing: true, meRestDay: false, friendRestDay: false)
        XCTAssertEqual(r3.days, 11)
        XCTAssertEqual(r3.freezesRemaining, 1)
    }

    func testVerifiedOverlapSubtractsAwayAndUnverifiedSpans() {
        let t0 = Date(timeIntervalSince1970: 1_796_050_000)
        // 60m timer block; screen verified 0..45m, Mac away 30..40m -> 35m verified.
        let screen = [
            DateInterval(start: t0, end: t0.addingTimeInterval(25 * 60)),
            DateInterval(start: t0.addingTimeInterval(25 * 60 + 15), end: t0.addingTimeInterval(45 * 60)),
        ]
        let away = [
            DateInterval(start: t0.addingTimeInterval(30 * 60), end: t0.addingTimeInterval(40 * 60)),
        ]
        let verified = SocialProjector.verifiedOverlapMinutes(
            blockStart: t0,
            blockEnd: t0.addingTimeInterval(60 * 60),
            screenFocusIntervals: screen,
            awayIntervals: away
        )
        XCTAssertEqual(verified, 35)
    }

    func testUnentitledProcessSkipsCloudKitWithoutTrapping() async throws {
        #if os(macOS)
        XCTAssertFalse(FocusModelContainer.hasCloudKitEntitlement)
        let (deviceChanges, _) = try await DeviceActivityCloud.changes(since: nil)
        XCTAssertTrue(deviceChanges.isEmpty)
        let (upserts, deleted, _) = try await ReadingListCloud.changes(since: nil)
        XCTAssertTrue(upserts.isEmpty)
        XCTAssertTrue(deleted.isEmpty)
        #endif
    }

    func testRibbonCategoryTotalsBlockDepthAndPeerOverlap() throws {
        let base = Date(timeIntervalSince1970: 1_796_029_200)
        let myBlocks = [
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(300 * 60), end: base.addingTimeInterval(360 * 60), label: "Coding", isBreak: false, isFocus: true, verified: true),
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(362 * 60), end: base.addingTimeInterval(392 * 60), label: "Math", isBreak: false, isFocus: true, verified: true),
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(450 * 60), end: base.addingTimeInterval(510 * 60), label: "Coding", isBreak: false, isFocus: true, verified: true),
        ]
        let mine = SocialProjector.buildDayRibbon(
            userId: "u1", displayName: "Magnus", localDayKey: "2026-12-06", rolloverStart: base,
            blocks: myBlocks, dailyGoalMinutes: 240, longestUnbrokenMinutes: 60, tier: .story
        )
        // Adjacent Coding + Math stay distinct segments because their categories differ.
        XCTAssertEqual(mine.segments.count, 3)
        XCTAssertEqual(mine.segments[0].category, "Coding")
        XCTAssertEqual(mine.segments[1].category, "Math")
        XCTAssertEqual(mine.categoryTotals.first?.category, "Coding")
        XCTAssertEqual(mine.categoryTotals.first?.minutes, 120)
        XCTAssertEqual(mine.categoryTotals.last?.category, "Math")
        XCTAssertEqual(mine.categoryTotals.last?.minutes, 30)
        // 300..392 merges into 1 logical focus block (2m gap <= 5m) + 450..510 = 2 blocks, avg 76m.
        XCTAssertEqual(mine.focusBlockStats.count, 2)
        XCTAssertEqual(mine.focusBlockStats.averageMinutes, 76)
        XCTAssertEqual(SocialDayRibbon.formatRolloverMinute(300), "9a")
        XCTAssertEqual(SocialDayRibbon.formatRolloverMinute(342), "9:42a")

        let peerBlocks = [
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(330 * 60), end: base.addingTimeInterval(420 * 60), label: "Writing", isBreak: false, isFocus: true, verified: true),
            SocialProjector.RibbonBlockInput(start: base.addingTimeInterval(480 * 60), end: base.addingTimeInterval(540 * 60), label: "Writing", isBreak: false, isFocus: true, verified: true),
        ]
        let peer = SocialProjector.buildDayRibbon(
            userId: "u2", displayName: "Brother", localDayKey: "2026-12-06", rolloverStart: base,
            blocks: peerBlocks, dailyGoalMinutes: 240, longestUnbrokenMinutes: 90, tier: .story
        )
        let overlap = SocialProjector.overlapWithPeers(myRibbon: mine, peerRibbons: [peer])
        // Overlaps: 330..360 (30m) + 362..392 (30m, 2m gap stays separate) + 480..510 (30m) = 90m.
        XCTAssertEqual(overlap.totalMinutes, 90)
        XCTAssertEqual(overlap.spans.count, 3)

        // Legacy JSON without `category`, `yesterdayRibbons`, or `weeklyHistoryByUser` decodes cleanly.
        let legacyPodJSON = """
        {"id":"p1","name":"Brothers","inviteCode":"ABCD-123","style":"Brother Pact","myPrivacyTier":2,"myPactOptIn":false,"members":[],"todayRibbons":[],"wagers":[],"isLocalPreview":false,"createdAt":0}
        """.data(using: .utf8)!
        let decodedPod = try JSONDecoder().decode(SocialPod.self, from: legacyPodJSON)
        XCTAssertTrue(decodedPod.yesterdayRibbons.isEmpty)
        XCTAssertTrue(decodedPod.weeklyHistoryByUser.isEmpty)
    }
}
