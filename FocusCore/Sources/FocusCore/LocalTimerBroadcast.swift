import Foundation
import CryptoKit
import MultipeerConnectivity

/// Account-scoped HMAC authentication for `LocalTimerBroadcast`.
/// Prevents Macs belonging to different users on the same home or campus Wi-Fi
/// from auto-connecting over MultipeerConnectivity and hijacking each other's timers.
public enum LocalTimerAuth {
    public static let secretKey = "localSyncSecret.v1"

    public struct InviteProof: Codable, Sendable {
        public let v: Int
        public let ts: Int64
        public let nonce: String
        public let mac: Data
    }

    public struct SignedEnvelope: Codable, Sendable {
        public let v: Int
        public let payload: Data
        public let mac: Data
    }

    public static func loadOrCreateSecret(defaults: UserDefaults = .standard, syncToCloud: Bool = true) -> Data {
        if let raw = defaults.string(forKey: secretKey),
           let data = Data(base64Encoded: raw),
           data.count >= 32 {
            return data
        }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let encoded = data.base64EncodedString()
        if syncToCloud {
            SyncedDefaults.shared.set(encoded, forKey: secretKey)
        } else {
            defaults.set(encoded, forKey: secretKey)
        }
        return data
    }

    public static func accountFingerprint(secret: Data) -> String {
        var input = Data("focus-lan-v2|".utf8)
        input.append(secret)
        let digest = SHA256.hash(data: input)
        return digest.prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    public static func makeInviteContext(secret: Data, peerName: String, now: Date = Date(), nonce: String = UUID().uuidString) -> Data? {
        let ts = Int64(now.timeIntervalSince1970)
        let key = SymmetricKey(data: secret)
        let msg = Data("invite|\(peerName)|\(ts)|\(nonce)".utf8)
        let mac = Data(HMAC<SHA256>.authenticationCode(for: msg, using: key))
        return try? JSONEncoder().encode(InviteProof(v: 2, ts: ts, nonce: nonce, mac: mac))
    }

    public static func verifyInviteContext(_ context: Data?, secret: Data, peerName: String, now: Date = Date(), maxSkewSeconds: TimeInterval = 300) -> Bool {
        guard let context,
              let proof = try? JSONDecoder().decode(InviteProof.self, from: context),
              proof.v == 2,
              !proof.nonce.isEmpty else {
            return false
        }
        let skew = abs(now.timeIntervalSince1970 - TimeInterval(proof.ts))
        guard skew <= maxSkewSeconds else { return false }
        let key = SymmetricKey(data: secret)
        let msg = Data("invite|\(peerName)|\(proof.ts)|\(proof.nonce)".utf8)
        return HMAC<SHA256>.isValidAuthenticationCode(proof.mac, authenticating: msg, using: key)
    }

    public static func wrapEnvelope(_ payload: Data, secret: Data) -> Data? {
        let key = SymmetricKey(data: secret)
        let mac = Data(HMAC<SHA256>.authenticationCode(for: payload, using: key))
        return try? JSONEncoder().encode(SignedEnvelope(v: 2, payload: payload, mac: mac))
    }

    public static func unwrapEnvelope(_ data: Data, secret: Data) -> Data? {
        guard let env = try? JSONDecoder().decode(SignedEnvelope.self, from: data),
              env.v == 2 else {
            return nil
        }
        let key = SymmetricKey(data: secret)
        guard HMAC<SHA256>.isValidAuthenticationCode(env.mac, authenticating: env.payload, using: key) else {
            return nil
        }
        return env.payload
    }
}

/// Same-wifi instant timer state broadcast over Bonjour + Apple's
/// MultipeerConnectivity. Used as a fast-path on top of the
/// CloudKit-backed `TimerStateSync` — when both devices are on the
/// same local network, state changes propagate in tens of ms.
///
/// Peers are strictly authenticated via an iCloud-KVS-synced per-account
/// `localSyncSecret.v1` (fingerprint filter + HMAC invite challenge + signed
/// message envelopes) so multiple Focus users on the same Wi-Fi never collide.
public final class LocalTimerBroadcast: NSObject, ObservableObject {
    /// Bonjour service type. Must be 1-15 chars, alphanumeric + hyphen.
    /// Apple advertises as `_focus-timer._tcp.local.`
    public static let serviceType = "focus-timer"

    public struct Message: Codable, Sendable {
        public let deviceID: String
        public let phase: String       // "idle" | "work" | "breakPhase"
        public let isRunning: Bool
        public let totalSeconds: Double
        public let label: String
        public let breakKindsRaw: [String]
        public let startTime: Date?
        public let endTime: Date?
        public let remainingSeconds: Double
        public let timestamp: Date
        /// The stamped state; the fields above are for builds before it.
        public let live: LiveState?

        public init(deviceID: String, live s: LiveState) {
            self.deviceID = deviceID
            phase = s.phase.rawValue
            isRunning = s.isRunning
            totalSeconds = s.totalSeconds
            label = s.label
            breakKindsRaw = s.breakKinds.map(\.rawValue)
            startTime = s.phase == .idle ? s.ended?.start : s.start
            endTime = s.phase == .idle ? s.ended?.end : s.endTime
            remainingSeconds = s.remainingSeconds
            timestamp = s.sentAt
            live = s
        }

        public var state: LiveState? {
            if let live { return live }
            guard let p = LiveState.Phase(rawValue: phase) else { return nil }
            let stamp = LiveStamp(at: timestamp, device: deviceID)
            let remaining = isRunning ? (endTime?.timeIntervalSince(timestamp) ?? remainingSeconds) : remainingSeconds
            return LiveState(phase: p, blockID: nil, start: startTime, label: label,
                             breakKinds: breakKindsRaw.compactMap(BreakKind.init(rawValue:)),
                             totalSeconds: totalSeconds, remainingSeconds: remaining, isRunning: isRunning,
                             sentAt: timestamp, created: stamp, updated: stamp,
                             ended: p == .idle ? startTime.map { LiveEnded(id: nil, start: $0, end: endTime ?? timestamp) } : nil,
                             legacy: true)
        }
    }

    public let deviceID: String
    private let secretLock = NSLock()
    private var _syncSecret: Data
    private let peer: MCPeerID
    private let session: MCSession
    private var advertiser: MCNearbyServiceAdvertiser
    private let browser: MCNearbyServiceBrowser
    private var kvsObserver: NSObjectProtocol?

    private var syncSecret: Data {
        secretLock.lock()
        defer { secretLock.unlock() }
        return _syncSecret
    }

    private var accountFingerprint: String {
        LocalTimerAuth.accountFingerprint(secret: syncSecret)
    }

    /// Called on the main thread when a peer sends us state.
    public var onMessage: ((Message) -> Void)?

    /// Called on the main thread the moment a new peer transitions to
    /// `.connected`. The engine should respond by re-broadcasting its
    /// current state, idle included, so the new peer learns about a session
    /// that started (or stopped) before Multipeer was reachable.
    ///
    /// Without this, the canonical bug is: device A starts a timer (no
    /// peers connected → `mpSendSkipNoPeers`), then device B launches and
    /// connects to A via Multipeer. B receives no state. CloudKit's silent
    /// push may or may not arrive on B (often doesn't on macOS), so B
    /// stays idle while A is running for an unbounded amount of time.
    public var onPeerConnected: (() -> Void)?

    public init(deviceID: String, secret: Data? = nil) {
        self.deviceID = deviceID
        let initialSecret = secret ?? LocalTimerAuth.loadOrCreateSecret()
        self._syncSecret = initialSecret

        #if os(macOS)
        let displayName = "Mac-\(deviceID.prefix(8))"
        #else
        let displayName = "iPad-\(deviceID.prefix(8))"
        #endif

        self.peer = MCPeerID(displayName: displayName)
        self.session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        let fp = LocalTimerAuth.accountFingerprint(secret: initialSecret)
        self.advertiser = MCNearbyServiceAdvertiser(
            peer: peer,
            discoveryInfo: ["acct": fp, "v": "2"],
            serviceType: Self.serviceType
        )
        self.browser = MCNearbyServiceBrowser(peer: peer, serviceType: Self.serviceType)

        super.init()

        session.delegate = self
        advertiser.delegate = self
        browser.delegate = self

        #if !targetEnvironment(simulator)
        advertiser.startAdvertisingPeer()
        browser.startBrowsingForPeers()
        if secret == nil {
            kvsObserver = NotificationCenter.default.addObserver(
                forName: SyncedDefaults.didImportRemoteChanges,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.refreshSecretFromDefaults()
            }
        }
        #endif
    }

    deinit {
        if let kvsObserver { NotificationCenter.default.removeObserver(kvsObserver) }
        advertiser.stopAdvertisingPeer()
        browser.stopBrowsingForPeers()
        session.disconnect()
    }

    private func refreshSecretFromDefaults() {
        guard let raw = UserDefaults.standard.string(forKey: LocalTimerAuth.secretKey),
              let updated = Data(base64Encoded: raw),
              updated.count >= 32 else { return }
        secretLock.lock()
        let changed = updated != _syncSecret
        if changed { _syncSecret = updated }
        secretLock.unlock()
        guard changed else { return }
        advertiser.stopAdvertisingPeer()
        let nextAdvertiser = MCNearbyServiceAdvertiser(
            peer: peer,
            discoveryInfo: ["acct": LocalTimerAuth.accountFingerprint(secret: updated), "v": "2"],
            serviceType: Self.serviceType
        )
        nextAdvertiser.delegate = self
        advertiser = nextAdvertiser
        advertiser.startAdvertisingPeer()
        SyncLog.event("mpSecretRotated", ["acct": String(accountFingerprint.prefix(6))])
    }

    public func send(_ message: Message) {
        guard !session.connectedPeers.isEmpty else {
            SyncLog.event("mpSendSkipNoPeers", [
                "phase": message.phase,
                "isRunning": message.isRunning,
            ])
            return
        }
        guard let payload = try? JSONEncoder().encode(message),
              let data = LocalTimerAuth.wrapEnvelope(payload, secret: syncSecret) else { return }
        SyncLog.event("mpSend", [
            "phase": message.phase,
            "isRunning": message.isRunning,
            "totalSeconds": message.totalSeconds,
            "label": message.label,
            "startTime": SyncLog.opt(message.startTime),
            "endTime": SyncLog.opt(message.endTime),
            "remaining": message.remainingSeconds,
            "peers": session.connectedPeers.count,
        ])
        try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }

    public var connectedPeerCount: Int { session.connectedPeers.count }
}

// MARK: - Delegates

extension LocalTimerBroadcast: MCSessionDelegate {
    public func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        // Connection state changes — log to console for debugging.
        let stateName: String
        switch state {
        case .notConnected: stateName = "notConnected"
        case .connecting:   stateName = "connecting"
        case .connected:    stateName = "connected"
        @unknown default:   stateName = "unknown"
        }
        SyncLog.event("mpPeerState", [
            "peer": peerID.displayName,
            "state": stateName,
            "totalPeers": session.connectedPeers.count,
        ])
        if state == .connected {
            // New peer reachable — let the engine push current state so the
            // peer doesn't miss a session that started before connection.
            let cb = onPeerConnected
            DispatchQueue.main.async { cb?() }
        }
        // NOTE: do NOT stop/restart advertiser+browser on disconnect.
        // MCNearbyServiceBrowser/Advertiser drive an internal NSNetService
        // on its own sync queue; rapid stop+start leaves a stale
        // CFRunLoopSource that crashes the next runloop iteration with
        // `_CFAssertMismatchedTypeID` inside `_BrowserCancel`. The
        // advertiser and browser are already running continuously —
        // when the peer comes back, `foundPeer` fires naturally.
    }

    public func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        guard let payload = LocalTimerAuth.unwrapEnvelope(data, secret: syncSecret) else {
            SyncLog.event("mpRecvAuthFail", ["peer": peerID.displayName])
            return
        }
        guard let msg = try? JSONDecoder().decode(Message.self, from: payload) else {
            SyncLog.event("mpRecvDecodeFail", ["peer": peerID.displayName])
            return
        }
        guard msg.deviceID != deviceID else { return }   // ignore self-echo
        SyncLog.event("mpRecv", [
            "peer": peerID.displayName,
            "fromDevice": String(msg.deviceID.prefix(8)),
            "phase": msg.phase,
            "isRunning": msg.isRunning,
            "totalSeconds": msg.totalSeconds,
            "label": msg.label,
            "startTime": SyncLog.opt(msg.startTime),
            "endTime": SyncLog.opt(msg.endTime),
            "remaining": msg.remainingSeconds,
            "msgTimestamp": msg.timestamp,
        ])
        DispatchQueue.main.async { [weak self] in
            self?.onMessage?(msg)
        }
    }

    public func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    public func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    public func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}
}

extension LocalTimerBroadcast: MCNearbyServiceAdvertiserDelegate {
    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser,
                           didReceiveInvitationFromPeer peerID: MCPeerID,
                           withContext context: Data?,
                           invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        let valid = LocalTimerAuth.verifyInviteContext(context, secret: syncSecret, peerName: peerID.displayName)
        if !valid {
            SyncLog.event("mpInviteRejected", ["peer": peerID.displayName])
            invitationHandler(false, nil)
            return
        }
        invitationHandler(true, session)
    }

    public func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        print("[LocalTimerBroadcast] failed to start advertising: \(error)")
    }
}

extension LocalTimerBroadcast: MCNearbyServiceBrowserDelegate {
    public func browser(_ browser: MCNearbyServiceBrowser,
                        foundPeer peerID: MCPeerID,
                        withDiscoveryInfo info: [String : String]?) {
        // Only invite peers sharing the same account-scoped sync secret fingerprint.
        guard info?["acct"] == accountFingerprint else { return }
        // Only one side needs to invite — use deterministic ordering by
        // displayName so we don't both try to invite each other.
        guard peerID.displayName > peer.displayName else { return }
        guard !session.connectedPeers.contains(peerID) else { return }
        let context = LocalTimerAuth.makeInviteContext(secret: syncSecret, peerName: peer.displayName)
        browser.invitePeer(peerID, to: session, withContext: context, timeout: 30)
    }

    public func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}

    public func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        print("[LocalTimerBroadcast] failed to start browsing: \(error)")
    }
}
