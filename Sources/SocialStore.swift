import Foundation
import Combine
import SwiftUI
import FocusCore

/// Manages Focus Social Pods, strict local edge-projection, the Reward Mailbox,
/// live Co-Op sprints, and the WebSocket/REST transport to the Cloudflare Pod
/// Durable Object backend (with an optional Local Preview Pod for offline/solo exploration).
@MainActor
final class SocialStore: ObservableObject {
    static let shared = SocialStore()

    enum ConnectionState: Equatable {
        case localPreview
        case connecting
        case connected
        case reconnecting
        case offline(String)

        var label: String {
            switch self {
            case .localPreview: "Preview mode"
            case .connecting: "Connecting…"
            case .connected: "Live"
            case .reconnecting: "Reconnecting…"
            case .offline: "Offline"
            }
        }
    }

    struct PersistedState: Codable {
        var userId: String
        var displayName: String
        var serverURL: String
        var authToken: String
        var ghostUntil: Date?
        var menuBarPodIndicator: Bool
        var selectedPodId: String?
        var pods: [SocialPod]
        var mailbox: SocialRewardMailbox
        var lastTapByUser: [String: Date]
        var lastEyesBackByUser: [String: Date]
        var lastOvertakeByUser: [String: Date]
        var lastLeadByUser: [String: Int]
    }

    @Published private(set) var userId: String
    @Published var displayName: String
    @Published var serverURL: String
    @Published var authToken: String
    @Published private(set) var ghostUntil: Date?
    @Published var menuBarPodIndicator: Bool
    @Published var selectedPodId: String?
    @Published private(set) var pods: [SocialPod] = []
    @Published private(set) var mailbox = SocialRewardMailbox()
    @Published private(set) var connectionState: ConnectionState = .localPreview
    @Published private(set) var myLivePresence: SocialPresence?
    @Published private(set) var myTodayRibbon: SocialDayRibbon?
    @Published private(set) var clockOffsetMs: Int64 = 0
    @Published private(set) var statusMessage: String?

    private weak var timerManager: TimerManager?
    private weak var sessionStore: SessionStore?
    private weak var settings: AppSettings?
    private var started = false
    private var seq: UInt64 = 0
    private var lastEdgeSignature: String = ""
    private var wasFocusRunning = false
    private var coopDriftStartedAt: Date?
    private var warnedCoopDrift = false
    private var lastTapByUser: [String: Date] = [:]
    private var lastEyesBackByUser: [String: Date] = [:]
    private var lastOvertakeByUser: [String: Date] = [:]
    private var lastLeadByUser: [String: Int] = [:]

    private var heartbeatTimer: Timer?
    private var tickTimer: Timer?
    private var subs: Set<AnyCancellable> = []

    // WebSocket transport state
    private var webSocketTask: URLSessionWebSocketTask?
    private var wsReceiveTask: Task<Void, Never>?
    private var reconnectAttempts = 0
    private var reconnectTask: Task<Void, Never>?

    private static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/social/state.json")
    }

    private init() {
        if let data = try? Data(contentsOf: Self.fileURL),
           let decoded = Self.decoder.decodeOrNil(PersistedState.self, from: data) {
            self.userId = decoded.userId
            self.displayName = decoded.displayName
            self.serverURL = decoded.serverURL
            self.authToken = decoded.authToken
            self.ghostUntil = decoded.ghostUntil
            self.menuBarPodIndicator = decoded.menuBarPodIndicator
            self.selectedPodId = decoded.selectedPodId
            self.pods = decoded.pods
            self.mailbox = decoded.mailbox
            self.lastTapByUser = decoded.lastTapByUser
            self.lastEyesBackByUser = decoded.lastEyesBackByUser
            self.lastOvertakeByUser = decoded.lastOvertakeByUser
            self.lastLeadByUser = decoded.lastLeadByUser
        } else {
            let uid = "u_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
            let firstName = NSFullUserName().split(separator: " ").first.map(String.init) ?? "You"
            self.userId = uid
            self.displayName = firstName
            self.serverURL = ""
            self.authToken = ""
            self.ghostUntil = nil
            self.menuBarPodIndicator = true
            let previewPod = Self.makeStarterPreviewPod(myUserId: uid, myName: firstName)
            self.pods = [previewPod]
            self.selectedPodId = previewPod.id
        }
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    // MARK: - Lifecycle

    func start(timerManager: TimerManager, sessionStore: SessionStore, settings: AppSettings) {
        self.timerManager = timerManager
        self.sessionStore = sessionStore
        self.settings = settings
        guard !started else { return }
        started = true
        wasFocusRunning = timerManager.isFocusRunning

        timerManager.objectWillChange
            .debounce(for: .milliseconds(400), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.evaluateLocalEdge(force: false) }
            .store(in: &subs)

        sessionStore.$sessions
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMyRibbonAndPresence(forceEdge: false) }
            .store(in: &subs)

        FocusStreakStore.shared.objectWillChange
            .debounce(for: .seconds(2), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.evaluateLocalEdge(force: false) }
            .store(in: &subs)

        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.sendLeaseHeartbeat()
                self?.refreshMyRibbonAndPresence(forceEdge: false)
            }
        }

        // 5s monitor for Co-Op shared-flame drift hysteresis (10s private warning -> 20s breach).
        tickTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkCoopDriftAndCompletion()
            }
        }

        refreshMyRibbonAndPresence(forceEdge: true)
        if !normalizedServerBaseURL.isEmpty {
            Task { [weak self] in
                await self?.ensureRegisteredIfNeeded()
                self?.connectSocket()
            }
        }
    }

    private struct RegisterResponse: Codable {
        let userId: String
        let displayName: String
        let token: String
    }

    /// Silently registers this Mac with the baked-in Focus Social backend and stores
    /// the returned 90-day signed Bearer token — zero login wall or token pasting.
    func ensureRegisteredIfNeeded() async {
        let base = normalizedServerBaseURL
        guard !base.isEmpty, authToken.isEmpty else { return }
        guard let url = URL(string: "\(base)/v1/auth/register") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "userId": userId,
            "displayName": displayName,
        ])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let decoded = Self.decoder.decodeOrNil(RegisterResponse.self, from: data) else { return }
        if !decoded.token.isEmpty {
            authToken = decoded.token
            save()
        }
    }

    // MARK: - Computed Helpers

    var isGhostMode: Bool {
        guard let until = ghostUntil else { return false }
        return until > Date()
    }

    var isUserFocusing: Bool {
        timerManager?.isFocusRunning ?? false
    }

    var selectedPod: SocialPod? {
        if let id = selectedPodId, let pod = pods.first(where: { $0.id == id }) {
            return pod
        }
        return pods.first
    }

    /// Count of other members in any Pod currently in an active focus block.
    var liveFocusingFriendsCount: Int {
        var seen: Set<String> = []
        for pod in pods {
            for m in pod.members where m.userId != userId && m.isLiveFocusing {
                seen.insert(m.userId)
            }
        }
        return seen.count
    }

    /// First live focusing friend for the ambient popover/menu-bar line.
    var primaryLiveFriend: SocialPresence? {
        for pod in pods {
            if let m = pod.members.first(where: { $0.userId != userId && $0.isLiveFocusing }) {
                return m
            }
        }
        return nil
    }

    /// Best peer today focus minutes for the Today Ghost progress marker.
    var todayGhostLeader: (name: String, minutes: Int, progress: Double)? {
        guard let pod = selectedPod else { return nil }
        let peers = pod.members.filter { $0.userId != userId && $0.todayVerifiedMinutes > 0 }
        guard let top = peers.max(by: { $0.focusRingProgress < $1.focusRingProgress }) else { return nil }
        return (top.displayName, top.todayVerifiedMinutes, min(1.0, top.focusRingProgress))
    }

    var activeCoop: SocialCoopSession? {
        pods.compactMap(\.activeCoop).first(where: { $0.status == .active && $0.participantIds.contains(userId) })
    }

    var maxActivePrivacyTier: SocialPrivacyTier {
        pods.map(\.myPrivacyTier).max() ?? .pulse
    }

    var anyPactOptIn: Bool {
        pods.contains(where: { $0.myPactOptIn && $0.myPrivacyTier >= .pact })
    }

    /// Baked-in production URL from `Info.plist` (`FocusSocialServerURL`), so friends never configure a server manually.
    static var bundledServerURL: String {
        (Bundle.main.infoDictionary?["FocusSocialServerURL"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    /// Permanent direct download URL for Focus.dmg baked into `Info.plist`.
    static var bundledDownloadURL: String {
        let raw = (Bundle.main.infoDictionary?["FocusDownloadURL"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg" : raw
    }

    var normalizedServerBaseURL: String {
        let custom = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return custom.isEmpty ? Self.bundledServerURL : custom
    }

    /// Clean single link to text to a brother or friend: opens the 1-page download + Pod join page.
    func shareInviteURL(for pod: SocialPod) -> String {
        let base = normalizedServerBaseURL
        if !base.isEmpty {
            return "\(base)/join/\(pod.inviteCode)"
        }
        return Self.bundledDownloadURL
    }

    /// Friendly 1-line invite text ready to paste straight into iMessage or a group chat.
    func shareInviteMessage(for pod: SocialPod) -> String {
        let base = normalizedServerBaseURL
        if !base.isEmpty {
            return "Join \(pod.name) on Focus: \(base)/join/\(pod.inviteCode)"
        }
        return "Download Focus for Mac (\(Self.bundledDownloadURL)) and join \(pod.name) with code \(pod.inviteCode)"
    }

    // MARK: - Profile & Settings Actions

    func updateDisplayName(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        displayName = trimmed
        refreshMyRibbonAndPresence(forceEdge: true)
        save()
    }

    func setGhostMode(hours: Double?) {
        if let hours, hours > 0 {
            ghostUntil = Date().addingTimeInterval(hours * 3600)
        } else {
            ghostUntil = nil
        }
        evaluateLocalEdge(force: true)
        save()
    }

    func configureServer(url: String, token: String) {
        serverURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        authToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        save()
        disconnectSocket()
        if normalizedServerBaseURL.isEmpty {
            connectionState = .localPreview
        } else {
            connectSocket()
        }
    }

    func setPodPrivacy(_ tier: SocialPrivacyTier, for podId: String) {
        guard let idx = pods.firstIndex(where: { $0.id == podId }) else { return }
        pods[idx].myPrivacyTier = tier
        if tier < .pact { pods[idx].myPactOptIn = false }
        evaluateLocalEdge(force: true)
        save()
    }

    func setPodPactOptIn(_ optIn: Bool, for podId: String) {
        guard let idx = pods.firstIndex(where: { $0.id == podId }) else { return }
        pods[idx].myPactOptIn = optIn
        if optIn && pods[idx].myPrivacyTier < .pact {
            pods[idx].myPrivacyTier = .pact
        }
        evaluateLocalEdge(force: true)
        save()
    }

    // MARK: - Pod Management

    func createPod(name: String, style: SocialPodStyle) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let code = SocialPod.generateInviteCode()
        let myMember = myLivePresence ?? SocialPresence(userId: userId, displayName: displayName)
        var pod = SocialPod(
            name: trimmed,
            inviteCode: code,
            style: style,
            myPrivacyTier: style == .brotherPact ? .pact : .story,
            myPactOptIn: style == .brotherPact,
            members: [myMember],
            todayRibbons: myTodayRibbon.map { [$0] } ?? [],
            bossFight: SocialBossFight(
                weekLabel: Self.currentWeekLabel(),
                bossName: "Sunday Citadel",
                totalHP: max(600, (settings?.dailyGoal ?? 4) * 60 * 5),
                damageDealt: SocialScoring.bossDamage(
                    verifiedMinutes: myMember.todayVerifiedMinutes,
                    longestStretchMinutes: myMember.longestStretchMinutes
                ),
                damageByUser: [userId: myMember.todayVerifiedMinutes]
            ),
            isLocalPreview: normalizedServerBaseURL.isEmpty
        )

        if !normalizedServerBaseURL.isEmpty {
            await ensureRegisteredIfNeeded()
            if let created = await postCreatePod(name: trimmed, style: style) {
                pod.id = created.podId
                pod.inviteCode = created.inviteCode
                pod.isLocalPreview = false
            }
        }

        // Replace starter preview Pod once the user creates a real Pod.
        if !pod.isLocalPreview {
            pods.removeAll { $0.isLocalPreview }
        }
        pods.insert(pod, at: 0)
        selectedPodId = pod.id
        statusMessage = "Created pod \"\(pod.name)\" · tap Share invite to text your link"
        save()
        if !normalizedServerBaseURL.isEmpty { connectSocket() }
    }

    func joinPod(inviteCode: String) async {
        let code = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return }
        if let existing = pods.first(where: { $0.inviteCode.caseInsensitiveCompare(code) == .orderedSame }) {
            selectedPodId = existing.id
            statusMessage = "Already in \(existing.name)"
            return
        }

        if !normalizedServerBaseURL.isEmpty {
            await ensureRegisteredIfNeeded()
            if let joined = await postJoinPod(inviteCode: code) {
                var pod = joined
                pod.isLocalPreview = false
                pods.removeAll { $0.isLocalPreview }
                pods.insert(pod, at: 0)
                selectedPodId = pod.id
                statusMessage = "Joined \(pod.name)"
                save()
                connectSocket()
                return
            }
        }

        // Local/offline fallback: create a pending Pod shell bound to that invite code so onboarding never errors.
        let myMember = myLivePresence ?? SocialPresence(userId: userId, displayName: displayName)
        let pod = SocialPod(
            name: "Pod \(code)",
            inviteCode: code,
            style: .brotherPact,
            myPrivacyTier: .story,
            myPactOptIn: false,
            members: [myMember],
            todayRibbons: myTodayRibbon.map { [$0] } ?? [],
            isLocalPreview: normalizedServerBaseURL.isEmpty
        )
        pods.insert(pod, at: 0)
        selectedPodId = pod.id
        statusMessage = normalizedServerBaseURL.isEmpty
            ? "Saved invite \(code) — connect your Focus Social server URL to sync live."
            : "Could not reach server for \(code); saved locally."
        save()
    }

    func removePod(_ podId: String) {
        pods.removeAll { $0.id == podId }
        if selectedPodId == podId { selectedPodId = pods.first?.id }
        save()
    }

    // MARK: - Social Interactions (Co-Op, Cheer, Desk Tap, Eyes Back, Wager)

    func joinMemberBlock(_ member: SocialPresence, in podId: String) {
        guard let idx = pods.firstIndex(where: { $0.id == podId }) else { return }
        let now = Date()
        let targetEnd: Date = {
            if let end = member.blockTargetEndAt, end > now.addingTimeInterval(300) {
                return end
            }
            return now.addingTimeInterval(Double(settings?.workMinutes ?? 25) * 60)
        }()

        let coop: SocialCoopSession
        if var existing = pods[idx].activeCoop, existing.status == .active {
            if !existing.participantIds.contains(userId) { existing.participantIds.append(userId) }
            if !existing.participantIds.contains(member.userId) { existing.participantIds.append(member.userId) }
            coop = existing
        } else {
            coop = SocialCoopSession(
                podId: podId,
                creatorId: member.userId,
                participantIds: [member.userId, userId],
                startedAt: now,
                endsAt: targetEnd
            )
        }
        pods[idx].activeCoop = coop
        coopDriftStartedAt = nil
        warnedCoopDrift = false

        // Launch or keep local focus timer synchronized.
        if let timer = timerManager, !timer.isFocusRunning {
            timer.startFocus()
        }

        if !normalizedServerBaseURL.isEmpty {
            sendEnvelope(SocialWireEnvelope(
                type: "COOP_JOIN",
                podId: podId,
                targetUserId: member.userId,
                proposedEndsAtMs: Int64(targetEnd.timeIntervalSince1970 * 1000)
            ))
        }
        evaluateLocalEdge(force: true)
        save()

        AutopilotToast.shared.showNotice(
            title: "Locked in with \(member.displayName)",
            detail: "Shared unbroken flame active · \(max(1, Int(targetEnd.timeIntervalSince(now) / 60)))m together",
            accent: CategoryGroup.school.color
        )
    }

    func leaveActiveCoop(in podId: String) {
        guard let idx = pods.firstIndex(where: { $0.id == podId }),
              var coop = pods[idx].activeCoop else { return }
        coop.participantIds.removeAll { $0 == userId }
        if coop.participantIds.count < 2 {
            coop.status = .cancelled
            pods[idx].activeCoop = nil
        } else {
            pods[idx].activeCoop = coop
        }
        coopDriftStartedAt = nil
        warnedCoopDrift = false
        if !normalizedServerBaseURL.isEmpty {
            sendEnvelope(SocialWireEnvelope(type: "COOP_LEAVE", podId: podId))
        }
        save()
    }

    func sendCheer(emoji: String, to member: SocialPresence, in podId: String) {
        if !normalizedServerBaseURL.isEmpty {
            sendEnvelope(SocialWireEnvelope(type: "SEND_CHEER", podId: podId, targetUserId: member.userId, emoji: emoji))
        }
        AutopilotToast.shared.showNotice(
            title: "Sent \(emoji) to \(member.displayName)",
            detail: "Queued quietly in their Reward Mailbox until their block ends.",
            accent: Color.good
        )
    }

    func sendDeskTap(to member: SocialPresence, in podId: String) {
        let now = Date()
        guard let me = myLivePresence,
              SocialScoring.canSendDeskTap(sender: me, recipient: member, lastTapToRecipientAt: lastTapByUser[member.userId], now: now) else {
            statusMessage = "Stay verified in focus for 10+ min before tapping an idle desk."
            return
        }
        lastTapByUser[member.userId] = now
        if !normalizedServerBaseURL.isEmpty {
            sendEnvelope(SocialWireEnvelope(type: "DESK_TAP", podId: podId, targetUserId: member.userId))
        }
        AutopilotToast.shared.showNotice(
            title: "Tapped \(member.displayName)'s desk",
            detail: "Invited them to lock in alongside your active stretch.",
            accent: CategoryGroup.school.color
        )
        save()
    }

    func sendEyesBack(to member: SocialPresence, in podId: String) {
        let now = Date()
        guard let pod = pods.first(where: { $0.id == podId }),
              SocialScoring.canSendEyesBack(
                senderPactOptIn: pod.myPactOptIn,
                recipient: member,
                lastNudgeToRecipientAt: lastEyesBackByUser[member.userId],
                now: now
              ) else {
            statusMessage = "Eyes back requires mutual Accountability Pact while your friend is drifting."
            return
        }
        lastEyesBackByUser[member.userId] = now
        if !normalizedServerBaseURL.isEmpty {
            sendEnvelope(SocialWireEnvelope(type: "EYES_BACK", podId: podId, targetUserId: member.userId))
        }
        AutopilotToast.shared.showNotice(
            title: "Sent 👀 to \(member.displayName)",
            detail: "Gentle return nudge delivered.",
            accent: Color.attention
        )
        save()
    }

    func createWager(in podId: String, opponent: SocialPresence, metric: SocialWager.Metric, stakeText: String) {
        guard let idx = pods.firstIndex(where: { $0.id == podId }) else { return }
        let now = Date()
        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .day, value: 7, to: start) ?? now.addingTimeInterval(7 * 86400)
        let myGoal = max(SocialScoring.minCompetitiveGoalMinutes, (settings?.dailyGoal ?? 4) * 60)
        let oppGoal = max(SocialScoring.minCompetitiveGoalMinutes, opponent.dailyGoalMinutes)
        let myPts = SocialScoring.dailyPoints(
            verifiedMinutes: myLivePresence?.todayVerifiedMinutes ?? 0,
            lockedGoalMinutes: myGoal,
            longestStretchMinutes: myLivePresence?.longestStretchMinutes ?? 0,
            deepTargetMinutes: WorkspaceProfileStore.shared.profile.deepStretchTargetMinutes
        )
        let oppPts = SocialScoring.dailyPoints(
            verifiedMinutes: opponent.todayVerifiedMinutes,
            lockedGoalMinutes: oppGoal,
            longestStretchMinutes: opponent.longestStretchMinutes,
            deepTargetMinutes: opponent.deepTargetMinutes
        )
        let wager = SocialWager(
            podId: podId,
            title: "\(displayName) vs \(opponent.displayName)",
            metric: metric,
            stakeText: stakeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Bragging rights" : stakeText,
            startsAt: start,
            endsAt: end,
            participantIds: [userId, opponent.userId],
            lockedGoalMinutesByUser: [userId: myGoal, opponent.userId: oppGoal],
            scoresByUser: [userId: myPts, opponent.userId: oppPts]
        )
        pods[idx].wagers.insert(wager, at: 0)
        save()
    }

    func markMailboxRead() {
        mailbox.markAllRead()
        save()
    }

    // MARK: - Local Edge Projection & Mailbox Unlock

    func refreshMyRibbonAndPresence(forceEdge: Bool) {
        guard let store = sessionStore, let settings else { return }
        let now = Date()
        let rollover = currentRolloverStart(for: now)
        let end = rollover.addingTimeInterval(24 * 3600)
        let lifeSet = Set(settings.lifeTags)
        var blocks: [SocialProjector.RibbonBlockInput] = []

        for s in store.sessions where s.startTime < end && TimeIntegrity.end(of: s) > rollover {
            let isBreak = s.type != .work
            let isFocus = !isBreak && !lifeSet.contains(s.label ?? "")
            blocks.append(.init(
                start: s.startTime,
                end: TimeIntegrity.end(of: s),
                label: s.label,
                isBreak: isBreak,
                isFocus: isFocus,
                verified: settings.screenWatch || !isFocus,
                edited: false
            ))
        }
        if let live = timerManager?.currentInProgressSession, live.startTime < end {
            let isFocus = !lifeSet.contains(live.label ?? "")
            blocks.append(.init(
                start: live.startTime,
                end: now,
                label: live.label,
                isBreak: false,
                isFocus: isFocus,
                verified: settings.screenWatch,
                edited: false
            ))
        }

        let liveStretchMin = FocusStreakStore.shared.since.map { Int(now.timeIntervalSince($0) / 60.0) } ?? 0
        let longestStretch = max(liveStretchMin, Self.estimateLongestTodayBlockMinutes(blocks))
        let goalMins = max(60, settings.dailyGoal * 60)
        let deepTarget = WorkspaceProfileStore.shared.profile.deepStretchTargetMinutes
        let dayKey = ISO8601DateFormatter.dayOnly.string(from: rollover)
        let isRest = StrategistStore.shared.lifeContext.mode == .recovery || StrategistStore.shared.lifeContext.mode == .travel

        let calTotals = FocusStats.focusCategoryMinutes(
            store.sessions,
            live: timerManager?.currentInProgressSession,
            on: now,
            through: now,
            lifeTags: lifeSet
        )
        let calendarTodayFocusMins = Int(calTotals.values.reduce(0, +).rounded())
        var ribbon = SocialProjector.buildDayRibbon(
            userId: userId,
            displayName: displayName,
            localDayKey: dayKey,
            rolloverStart: rollover,
            blocks: blocks,
            dailyGoalMinutes: goalMins,
            longestUnbrokenMinutes: longestStretch,
            deepTargetMinutes: deepTarget,
            restDay: isRest,
            headline: nil,
            tier: maxActivePrivacyTier,
            now: now
        )
        if calendarTodayFocusMins > ribbon.totalFocusMinutes {
            ribbon.totalFocusMinutes = calendarTodayFocusMins
            if settings.screenWatch {
                ribbon.verifiedFocusMinutes = max(ribbon.verifiedFocusMinutes, calendarTodayFocusMins)
            }
        }
        myTodayRibbon = ribbon
        syncMyRibbonIntoPods(ribbon)
        evaluateLocalEdge(force: forceEdge)
    }

    private func evaluateLocalEdge(force: Bool) {
        guard let timer = timerManager, let settings else { return }
        let now = Date()
        let currentlyFocusing = timer.isFocusRunning

        // Reward Mailbox unlock: transitioning out of a focus block releases queued rewards in one calm burst.
        if wasFocusRunning && !currentlyFocusing {
            let unlocked = mailbox.unlockOnBlockEnd()
            if !unlocked.isEmpty {
                let summary = unlocked.prefix(2).map(\.message).joined(separator: " · ")
                AutopilotToast.shared.showNotice(
                    title: "Reward Mailbox (\(unlocked.count) new)",
                    detail: summary,
                    accent: Color.good
                )
            }
            save()
        }
        wasFocusRunning = currentlyFocusing

        let streak = FocusStreakStore.shared
        let isDrifting = currentlyFocusing && streak.away.map { now.timeIntervalSince($0.since) >= 90 } == true
        let rawStatus: SocialPresenceStatus = {
            if StrategistStore.shared.lifeContext.mode == .recovery { return .restDay }
            if !timer.isActive { return .idle }
            if timer.isOnBreak { return .onBreak }
            if isDrifting { return .drifting }
            if currentlyFocusing { return .focusing }
            let group = CategoryGroup.of(timer.currentLabel)
            if group == .wellbeing { return .wellbeing }
            if group == .school { return .scheduled }
            return .idle
        }()

        let verification: SocialVerification = {
            if !settings.screenWatch { return .manualTimer }
            return PresenceMonitor.shared.isAway ? .offScreen : .verifiedDesk
        }()

        let countdown = FocusCategories.countdown(total: timer.totalTime)
        let targetEnd: Date? = (currentlyFocusing && countdown > 0)
            ? now.addingTimeInterval(max(0, timer.timeRemaining))
            : nil

        let verifiedMins = myTodayRibbon?.verifiedFocusMinutes ?? 0
        let totalMins = myTodayRibbon?.totalFocusMinutes ?? verifiedMins
        let longest = max(
            myTodayRibbon?.longestUnbrokenMinutes ?? 0,
            streak.since.map { Int(now.timeIntervalSince($0) / 60.0) } ?? 0
        )

        let input = SocialProjector.PresenceInput(
            userId: userId,
            displayName: displayName,
            rawStatus: rawStatus,
            verification: verification,
            categoryName: timer.isActive ? (timer.isOnBreak ? "Break" : timer.currentLabel) : nil,
            colorToken: SocialProjector.colorToken(for: timer.currentLabel, isBreak: timer.isOnBreak),
            sanitizedHeadline: nil,
            blockStartedAt: timer.isActive ? timer.sessionStartTime : nil,
            blockTargetEndAt: targetEnd,
            unbrokenStreakStartedAt: currentlyFocusing ? streak.since : nil,
            todayVerifiedMinutes: verifiedMins,
            todayTotalFocusMinutes: totalMins,
            dailyGoalMinutes: max(60, settings.dailyGoal * 60),
            longestStretchMinutes: longest,
            deepTargetMinutes: WorkspaceProfileStore.shared.profile.deepStretchTargetMinutes,
            activeCoopID: activeCoop?.id,
            friendStreakDays: pods.first?.members.first(where: { $0.userId == userId })?.friendStreakDays ?? 0,
            pactEnabled: anyPactOptIn,
            seq: seq + 1,
            now: now
        )

        let projected = SocialProjector.projectPresence(input, tier: maxActivePrivacyTier, ghostMode: isGhostMode)
        let signature = "\(projected.status.rawValue)|\(projected.verification.rawValue)|\(projected.categoryLabel ?? "")|\(projected.todayVerifiedMinutes / 5)|\(projected.activeCoopID?.uuidString ?? "")|\(isGhostMode)"

        myLivePresence = projected
        syncMyPresenceIntoPods(projected)

        if force || signature != lastEdgeSignature {
            seq += 1
            lastEdgeSignature = signature
            if !normalizedServerBaseURL.isEmpty {
                sendEnvelope(SocialWireEnvelope(type: "PRESENCE_EDGE", podId: selectedPod?.id, presence: projected))
            }
        }
    }

    private func checkCoopDriftAndCompletion() {
        let now = Date()
        for idx in pods.indices {
            guard var coop = pods[idx].activeCoop, coop.status == .active, coop.participantIds.contains(userId) else { continue }
            if now >= coop.endsAt {
                coop.status = .completed
                pods[idx].activeCoop = nil
                let mins = max(1, Int(coop.endsAt.timeIntervalSince(coop.startedAt) / 60))
                let clean = coop.isFlameIntact
                let ev = SocialRewardEvent(
                    kind: .coopCompleted,
                    fromUserId: userId,
                    fromName: pods[idx].name,
                    emoji: clean ? "🔥" : "✓",
                    message: clean ? "Clean Duo complete (\(mins)m unbroken together!)" : "Focus Together finished (\(mins)m)"
                )
                mailbox.receive(ev, isFocusing: false)
                AutopilotToast.shared.showNotice(title: clean ? "Clean Duo complete" : "Shared block complete", detail: ev.message, accent: Color.good)
                save()
                continue
            }

            if coop.isFlameIntact, let away = FocusStreakStore.shared.away {
                if coopDriftStartedAt == nil { coopDriftStartedAt = away.since }
                let driftSec = now.timeIntervalSince(coopDriftStartedAt ?? now)
                if driftSec >= 10 && driftSec < 20 && !warnedCoopDrift {
                    warnedCoopDrift = true
                    AutopilotToast.shared.showNotice(
                        title: "Return in 10s to save duo flame",
                        detail: "Your shared Focus Together streak is still intact.",
                        accent: Color.attention
                    )
                } else if driftSec >= 20 {
                    coop.flameBrokenAt = now
                    coop.flameBrokenBy = userId
                    pods[idx].activeCoop = coop
                    warnedCoopDrift = false
                    if !normalizedServerBaseURL.isEmpty {
                        sendEnvelope(SocialWireEnvelope(type: "COOP_DRIFT_BREACH", podId: pods[idx].id))
                    }
                    save()
                }
            } else {
                coopDriftStartedAt = nil
                warnedCoopDrift = false
            }
        }
    }

    private func syncMyPresenceIntoPods(_ presence: SocialPresence) {
        for i in pods.indices {
            let podProjected = SocialProjector.projectPresence(
                .init(
                    userId: presence.userId,
                    displayName: presence.displayName,
                    rawStatus: presence.status,
                    verification: presence.verification,
                    categoryName: presence.categoryLabel,
                    colorToken: presence.colorToken,
                    sanitizedHeadline: presence.headline,
                    blockStartedAt: presence.blockStartedAt,
                    blockTargetEndAt: presence.blockTargetEndAt,
                    unbrokenStreakStartedAt: presence.unbrokenStreakStartedAt,
                    todayVerifiedMinutes: presence.todayVerifiedMinutes,
                    todayTotalFocusMinutes: presence.todayTotalFocusMinutes,
                    dailyGoalMinutes: presence.dailyGoalMinutes,
                    longestStretchMinutes: presence.longestStretchMinutes,
                    deepTargetMinutes: presence.deepTargetMinutes,
                    activeCoopID: presence.activeCoopID,
                    friendStreakDays: presence.friendStreakDays,
                    pactEnabled: pods[i].myPactOptIn,
                    seq: presence.seq,
                    now: presence.sentAt
                ),
                tier: pods[i].myPrivacyTier,
                ghostMode: isGhostMode
            )
            if let mIdx = pods[i].members.firstIndex(where: { $0.userId == userId }) {
                pods[i].members[mIdx] = podProjected
            } else {
                pods[i].members.insert(podProjected, at: 0)
            }
        }
    }

    private func syncMyRibbonIntoPods(_ ribbon: SocialDayRibbon) {
        for i in pods.indices {
            if let rIdx = pods[i].todayRibbons.firstIndex(where: { $0.userId == userId }) {
                pods[i].todayRibbons[rIdx] = ribbon
            } else {
                pods[i].todayRibbons.insert(ribbon, at: 0)
            }
            if var boss = pods[i].bossFight {
                let myDmg = SocialScoring.bossDamage(
                    verifiedMinutes: ribbon.verifiedFocusMinutes,
                    longestStretchMinutes: ribbon.longestUnbrokenMinutes
                )
                boss.damageByUser[userId] = myDmg
                boss.damageDealt = boss.damageByUser.values.reduce(0, +)
                pods[i].bossFight = boss
            }
        }
    }

    // MARK: - WebSocket & REST Transport (Cloudflare Workers + Durable Objects)

    private func connectSocket() {
        let base = normalizedServerBaseURL
        guard !base.isEmpty, let podId = selectedPod?.id else {
            connectionState = .localPreview
            return
        }
        let wsBase = base
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        guard let url = URL(string: "\(wsBase)/v1/pods/\(podId)/ws") else {
            connectionState = .offline("Invalid server URL")
            return
        }

        disconnectSocket()
        connectionState = reconnectAttempts == 0 ? .connecting : .reconnecting

        var req = URLRequest(url: url)
        if !authToken.isEmpty {
            req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization")
        }
        req.setValue(userId, forHTTPHeaderField: "X-Focus-User-Id")
        req.setValue(displayName, forHTTPHeaderField: "X-Focus-Display-Name")

        let task = URLSession.shared.webSocketTask(with: req)
        webSocketTask = task
        task.resume()

        let hello = SocialWireEnvelope(
            type: "HELLO",
            podId: podId,
            clientNowMs: Int64(Date().timeIntervalSince1970 * 1000),
            presence: myLivePresence
        )
        sendEnvelope(hello)

        wsReceiveTask = Task { [weak self] in
            await self?.receiveLoop(task: task, podId: podId)
        }
    }

    private func disconnectSocket() {
        reconnectTask?.cancel()
        reconnectTask = nil
        wsReceiveTask?.cancel()
        wsReceiveTask = nil
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
    }

    private func receiveLoop(task: URLSessionWebSocketTask, podId: String) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                reconnectAttempts = 0
                if connectionState != .connected { connectionState = .connected }
                let data: Data
                switch message {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: continue
                }
                if let env = Self.decoder.decodeOrNil(SocialWireEnvelope.self, from: data) {
                    handleIncomingEnvelope(env, fallbackPodId: podId)
                }
            } catch {
                guard !Task.isCancelled else { return }
                scheduleReconnect()
                return
            }
        }
    }

    private func scheduleReconnect() {
        guard !normalizedServerBaseURL.isEmpty else {
            connectionState = .localPreview
            return
        }
        connectionState = .reconnecting
        reconnectAttempts += 1
        let baseDelay = min(60.0, pow(2.0, Double(min(reconnectAttempts, 6))))
        let jitter = Double.random(in: 0.2...1.5)
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(baseDelay + jitter))
            guard !Task.isCancelled else { return }
            self?.connectSocket()
        }
    }

    private func sendLeaseHeartbeat() {
        guard !normalizedServerBaseURL.isEmpty, connectionState == .connected else { return }
        sendEnvelope(SocialWireEnvelope(type: "HEARTBEAT", podId: selectedPod?.id, presence: myLivePresence))
        if let ribbon = myTodayRibbon, let podId = selectedPod?.id {
            Task { await postRibbon(ribbon, podId: podId) }
        }
    }

    private func sendEnvelope(_ env: SocialWireEnvelope) {
        guard let task = webSocketTask,
              let data = try? Self.encoder.encode(env),
              let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    private func handleIncomingEnvelope(_ env: SocialWireEnvelope, fallbackPodId: String) {
        let podId = env.podId ?? fallbackPodId
        let now = Date()
        switch env.type {
        case "WELCOME":
            if let serverMs = env.serverNowMs {
                let clientMs = Int64(now.timeIntervalSince1970 * 1000)
                clockOffsetMs = serverMs - clientMs
            }
            if let idx = pods.firstIndex(where: { $0.id == podId }) {
                if let members = env.members, !members.isEmpty {
                    pods[idx].members = members
                }
                if let coop = env.coop {
                    pods[idx].activeCoop = coop
                }
                pods[idx].isLocalPreview = false
            }

        case "MEMBER_UPDATED":
            guard let member = env.presence, let idx = pods.firstIndex(where: { $0.id == podId }) else { return }
            if let mIdx = pods[idx].members.firstIndex(where: { $0.userId == member.userId }) {
                pods[idx].members[mIdx] = member
            } else {
                pods[idx].members.append(member)
            }
            checkOvertake(peer: member, now: now)

        case "COOP_UPDATED", "COOP_STARTED", "COOP_FLAME_BROKE":
            if let idx = pods.firstIndex(where: { $0.id == podId }) {
                pods[idx].activeCoop = env.coop
            }

        case "REWARD_EVENT":
            guard let ev = env.event else { return }
            mailbox.receive(ev, isFocusing: isUserFocusing)
            if !isUserFocusing || ev.kind == .eyesBack {
                AutopilotToast.shared.showNotice(
                    title: ev.fromName,
                    detail: ev.message,
                    accent: ev.kind == .eyesBack ? Color.attention : Color.good
                )
            }
            save()

        default:
            break
        }
    }

    private func checkOvertake(peer: SocialPresence, now: Date) {
        guard peer.userId != userId, let me = myLivePresence else { return }
        let newLead = peer.todayVerifiedMinutes - me.todayVerifiedMinutes
        let prevLead = lastLeadByUser[peer.userId] ?? newLead
        lastLeadByUser[peer.userId] = newLead
        if SocialScoring.shouldFireOvertake(
            previousLeadMinutes: prevLead,
            newLeadMinutes: newLead,
            lastAlertAt: lastOvertakeByUser[peer.userId],
            now: now
        ) {
            lastOvertakeByUser[peer.userId] = now
            let ev = SocialRewardEvent(
                kind: .overtake,
                fromUserId: peer.userId,
                fromName: peer.displayName,
                emoji: "⚡️",
                message: "\(peer.displayName) passed your verified total (+\(newLead)m ahead)"
            )
            mailbox.receive(ev, isFocusing: isUserFocusing)
            if !isUserFocusing {
                AutopilotToast.shared.showNotice(title: "\(peer.displayName) passed you", detail: ev.message, accent: CategoryGroup.career.color)
            }
        }
    }

    // MARK: - REST Helpers

    private struct CreatePodResponse: Codable {
        let podId: String
        let inviteCode: String
    }

    private func postCreatePod(name: String, style: SocialPodStyle) async -> CreatePodResponse? {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty { req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization") }
        req.setValue(userId, forHTTPHeaderField: "X-Focus-User-Id")
        req.setValue(displayName, forHTTPHeaderField: "X-Focus-Display-Name")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": name, "style": style.rawValue])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 || (resp as? HTTPURLResponse)?.statusCode == 201 else { return nil }
        return Self.decoder.decodeOrNil(CreatePodResponse.self, from: data)
    }

    private func postJoinPod(inviteCode: String) async -> SocialPod? {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods/join") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty { req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization") }
        req.setValue(userId, forHTTPHeaderField: "X-Focus-User-Id")
        req.setValue(displayName, forHTTPHeaderField: "X-Focus-Display-Name")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["inviteCode": inviteCode])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.decoder.decodeOrNil(SocialPod.self, from: data)
    }

    private func postRibbon(_ ribbon: SocialDayRibbon, podId: String) async {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods/\(podId)/ribbons/\(ribbon.localDayKey)") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "PUT"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty { req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization") }
        req.setValue(userId, forHTTPHeaderField: "X-Focus-User-Id")
        req.httpBody = try? Self.encoder.encode(ribbon)
        _ = try? await URLSession.shared.data(for: req)
    }

    // MARK: - Persistence & Preview Fixtures

    private func save() {
        let state = PersistedState(
            userId: userId,
            displayName: displayName,
            serverURL: serverURL,
            authToken: authToken,
            ghostUntil: ghostUntil,
            menuBarPodIndicator: menuBarPodIndicator,
            selectedPodId: selectedPodId,
            pods: pods,
            mailbox: mailbox,
            lastTapByUser: lastTapByUser,
            lastEyesBackByUser: lastEyesBackByUser,
            lastOvertakeByUser: lastOvertakeByUser,
            lastLeadByUser: lastLeadByUser
        )
        guard let data = try? Self.encoder.encode(state) else { return }
        let dir = Self.fileURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: Self.fileURL, options: .atomic)
    }

    private func currentRolloverStart(for now: Date) -> Date {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: now)
        let baseDay = hour < 4 ? (cal.date(byAdding: .day, value: -1, to: now) ?? now) : now
        return cal.date(bySettingHour: 4, minute: 0, second: 0, of: baseDay) ?? cal.startOfDay(for: now)
    }

    private static func currentWeekLabel(now: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "'Week of' MMM d"
        return f.string(from: now)
    }

    private static func estimateLongestTodayBlockMinutes(_ blocks: [SocialProjector.RibbonBlockInput]) -> Int {
        var best = 0
        for b in blocks where b.isFocus {
            let mins = Int(b.end.timeIntervalSince(b.start) / 60.0)
            if mins > best { best = mins }
        }
        return best
    }

    /// Clean starter preview Pod so Circle is immediately tangible & interactive before deploying the Worker.
    private static func makeStarterPreviewPod(myUserId: String, myName: String) -> SocialPod {
        let now = Date()
        let dayKey = ISO8601DateFormatter.dayOnly.string(from: now)
        let brotherId = "preview_brother"
        let brother = SocialPresence(
            userId: brotherId,
            displayName: "Brother (Preview)",
            monogram: "BR",
            status: .focusing,
            verification: .verifiedDesk,
            colorToken: "blue",
            categoryLabel: "Deep Work",
            headline: "Working through afternoon block",
            blockStartedAt: now.addingTimeInterval(-38 * 60),
            blockTargetEndAt: now.addingTimeInterval(22 * 60),
            unbrokenStreakStartedAt: now.addingTimeInterval(-34 * 60),
            todayVerifiedMinutes: 195,
            todayTotalFocusMinutes: 205,
            dailyGoalMinutes: 240,
            longestStretchMinutes: 58,
            deepTargetMinutes: 45,
            friendStreakDays: 9,
            pactEnabled: true,
            seq: 1,
            sentAt: now
        )
        let me = SocialPresence(
            userId: myUserId,
            displayName: myName,
            status: .idle,
            verification: .verifiedDesk,
            colorToken: "blue",
            todayVerifiedMinutes: 0,
            todayTotalFocusMinutes: 0,
            dailyGoalMinutes: 240,
            longestStretchMinutes: 0,
            deepTargetMinutes: 45,
            friendStreakDays: 9,
            pactEnabled: true,
            seq: 1,
            sentAt: now
        )
        let brotherRibbon = SocialDayRibbon(
            userId: brotherId,
            displayName: "Brother (Preview)",
            localDayKey: dayKey,
            verifiedFocusMinutes: 195,
            totalFocusMinutes: 205,
            dailyGoalMinutes: 240,
            longestUnbrokenMinutes: 58,
            deepTargetMinutes: 45,
            distractionsPerFocusHour: 1.4,
            firstVerifiedFocusMin: 270, // 8:30 AM
            coopVerifiedMinutes: 45,
            cleanDuoCount: 1,
            headline: "Deep morning stretch + afternoon block",
            segments: [
                .init(startMin: 270, endMin: 345, kind: "deepWork", colorToken: "blue", verified: true),
                .init(startMin: 345, endMin: 365, kind: "break", colorToken: "soft", verified: true),
                .init(startMin: 365, endMin: 430, kind: "deepWork", colorToken: "orange", verified: true),
                .init(startMin: 560, endMin: 615, kind: "deepWork", colorToken: "blue", verified: true),
            ]
        )
        let cal = Calendar.current
        let weekStart = cal.startOfDay(for: now)
        let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) ?? now.addingTimeInterval(7 * 86400)
        return SocialPod(
            id: "preview-brothers",
            name: "Brothers (Preview)",
            inviteCode: "BROS-PREVIEW",
            style: .brotherPact,
            myPrivacyTier: .pact,
            myPactOptIn: true,
            members: [me, brother],
            todayRibbons: [brotherRibbon],
            bossFight: SocialBossFight(
                weekLabel: currentWeekLabel(now: now),
                bossName: "Sunday Citadel",
                totalHP: 2400,
                damageDealt: 1180,
                damageByUser: [brotherId: 720, myUserId: 460]
            ),
            wagers: [
                SocialWager(
                    podId: "preview-brothers",
                    title: "\(myName) vs Brother",
                    metric: .points,
                    stakeText: "Loser buys Chipotle",
                    startsAt: weekStart,
                    endsAt: weekEnd,
                    participantIds: [myUserId, brotherId],
                    lockedGoalMinutesByUser: [myUserId: 240, brotherId: 240],
                    scoresByUser: [myUserId: 640, brotherId: 710]
                )
            ],
            isLocalPreview: true
        )
    }
}

private extension JSONDecoder {
    func decodeOrNil<T: Decodable>(_ type: T.Type, from data: Data) -> T? {
        try? decode(type, from: data)
    }
}
