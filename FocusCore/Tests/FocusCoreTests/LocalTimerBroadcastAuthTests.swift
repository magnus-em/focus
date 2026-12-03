import Foundation
import XCTest
@testable import FocusCore

final class LocalTimerBroadcastAuthTests: XCTestCase {
    func testSameSecretAuthenticatesInviteAndEnvelope() {
        let secret = Data((0..<32).map { UInt8($0) })
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let peerName = "Mac-12345678"

        let context = LocalTimerAuth.makeInviteContext(secret: secret, peerName: peerName, now: now, nonce: "abc")
        XCTAssertTrue(LocalTimerAuth.verifyInviteContext(context, secret: secret, peerName: peerName, now: now))

        let payload = Data("{\"phase\":\"work\"}".utf8)
        let wrapped = LocalTimerAuth.wrapEnvelope(payload, secret: secret)
        XCTAssertNotNil(wrapped)
        XCTAssertEqual(LocalTimerAuth.unwrapEnvelope(wrapped!, secret: secret), payload)
    }

    func testDifferentAccountSecretIsRejected() {
        let magnusSecret = Data((0..<32).map { UInt8($0) })
        let brotherSecret = Data((0..<32).map { UInt8(255 - $0) })
        let now = Date(timeIntervalSince1970: 1_796_000_000)

        XCTAssertNotEqual(
            LocalTimerAuth.accountFingerprint(secret: magnusSecret),
            LocalTimerAuth.accountFingerprint(secret: brotherSecret)
        )

        let context = LocalTimerAuth.makeInviteContext(secret: magnusSecret, peerName: "Mac-aaaaaaaa", now: now)
        XCTAssertFalse(LocalTimerAuth.verifyInviteContext(context, secret: brotherSecret, peerName: "Mac-aaaaaaaa", now: now))
        XCTAssertFalse(LocalTimerAuth.verifyInviteContext(nil, secret: brotherSecret, peerName: "Mac-aaaaaaaa", now: now))

        let payload = Data("{\"phase\":\"work\"}".utf8)
        let wrapped = LocalTimerAuth.wrapEnvelope(payload, secret: magnusSecret)!
        XCTAssertNil(LocalTimerAuth.unwrapEnvelope(wrapped, secret: brotherSecret))
    }

    func testTamperedPeerNameOrStaleInviteIsRejected() {
        let secret = Data((0..<32).map { UInt8($0 ^ 0x5A) })
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let context = LocalTimerAuth.makeInviteContext(secret: secret, peerName: "Mac-11111111", now: now)

        XCTAssertFalse(LocalTimerAuth.verifyInviteContext(context, secret: secret, peerName: "Mac-22222222", now: now))
        XCTAssertFalse(LocalTimerAuth.verifyInviteContext(context, secret: secret, peerName: "Mac-11111111",
                                                          now: now.addingTimeInterval(600)))
    }
}
