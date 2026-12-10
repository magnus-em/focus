import Foundation
import Combine
import SwiftUI
import FocusCore

/// Manages Focus Social Pods, strict local edge-projection, true screen-verified
/// focus overlap, the Reward Mailbox, synchronized Focus Together co-op sprints,
/// and multi-pod WebSocket + REST sync to the Cloudflare Pod Durable Object backend.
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
        var statusHeadline: String?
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
    @Published var statusHeadline: String = ""
    @Published private(set) var pods: [SocialPod] = []
    @Published private(set) var mailbox = SocialRewardMailbox()
    @Published private(set) var connectionState: ConnectionState = .localPreview
    @Published private(set) var myLivePresence: SocialPresence?
    @Published private(set) var myTodayRibbon: SocialDayRibbon?
    @Published private(set) var myYesterdayRibbon: SocialDayRibbon?
    @Published private(set) var myWeeklyHistory: [SocialDailyConsistency] = []
    @Published private(set) var clockOffsetMs: Int64 = 0
    @Published private(set) var statusMessage: String?
    @Published var pendingInviteCode: String?
    @Published private(set) var hasCustomDisplayName: Bool = false

    private weak var timerManager: TimerManager?
    private weak var sessionStore: SessionStore?
    private weak var settings: AppSettings?
    private var started = false
    private var seq: UInt64 = 0
    private var lastEdgeSignature: String = ""
    private var lastBackfilledDayKey: String = ""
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

    // Multi-Pod simultaneous WebSocket pool (up to 6 hibernatable PodRoom actors).
    private var sockets: [String: URLSessionWebSocketTask] = [:]
    private var receiveTasks: [String: Task<Void, Never>] = [:]
    private var reconnectTasks: [String: Task<Void, Never>] = [:]
    private var reconnectAttemptsByPod: [String: Int] = [:]
    private var connectedPods: Set<String> = []

    private static var fileURL: URL {
        FocusModelContainer.appSupportFocusDir
            .appendingPathComponent("social/state.json")
    }

    private init() {
        let hasLiveServer = !Self.bundledServerURL.isEmpty
        if let data = try? Data(contentsOf: Self.fileURL),
           let decoded = Self.decoder.decodeOrNil(PersistedState.self, from: data) {
            self.userId = decoded.userId
            self.displayName = decoded.displayName
            self.hasCustomDisplayName = true
            self.serverURL = decoded.serverURL
            self.authToken = decoded.authToken
            self.ghostUntil = decoded.ghostUntil
            self.menuBarPodIndicator = decoded.menuBarPodIndicator
            self.selectedPodId = decoded.selectedPodId
            self.statusHeadline = decoded.statusHeadline ?? ""
            self.mailbox = decoded.mailbox
            self.lastTapByUser = decoded.lastTapByUser
            self.lastEyesBackByUser = decoded.lastEyesBackByUser
            self.lastOvertakeByUser = decoded.lastOvertakeByUser
            self.lastLeadByUser = decoded.lastLeadByUser

            // Strip preview-only pods when a live production server is baked in; otherwise refresh preview timestamps so clocks never look stale.
            if hasLiveServer || !decoded.serverURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.pods = decoded.pods.filter { !$0.isLocalPreview }.map { pod in
                    var copy = pod
                    copy.myPrivacyTier = .story
                    copy.myPactOptIn = false
                    return copy
                }
            } else {
                self.pods = decoded.pods.map { pod in
                    var copy = pod.isLocalPreview ? Self.refreshedPreviewPod(pod, myUserId: decoded.userId, myName: decoded.displayName) : pod
                    copy.myPrivacyTier = .story
                    copy.myPactOptIn = false
                    return copy
                }
            }
        } else {
            let uid = "u_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
            let firstName = NSFullUserName().split(separator: " ").first.map(String.init) ?? "You"
            self.userId = uid
            self.displayName = firstName
            self.hasCustomDisplayName = false
            self.serverURL = ""
            self.authToken = ""
            self.ghostUntil = nil
            self.menuBarPodIndicator = true
            if hasLiveServer {
                // Clean empty state on real shipped friend builds: no fake preview pod.
                self.pods = []
                self.selectedPodId = nil
            } else {
                let previewPod = Self.makeStarterPreviewPod(myUserId: uid, myName: firstName)
                self.pods = [previewPod]
                self.selectedPodId = previewPod.id
            }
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
                self?.refreshMyRibbonAndPresence(forceEdge: false)
                self?.sendLeaseHeartbeatsAndSyncState()
            }
        }

        // 5s monitor for Co-Op shared-flame drift hysteresis (10s private warning -> 20s breach).
        tickTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkCoopDriftAndCompletion()
            }
        }

        refreshMyRibbonAndPresence(forceEdge: true)
        if !normalizedServerBaseURL.isEmpty && settings.hasCompletedOnboarding {
            activateOnlineSession()
        }
    }

    /// Transitions freshly onboarded installs out of `.localPreview` without waiting for a relaunch.
    func onOnboardingCompleted() {
        guard !normalizedServerBaseURL.isEmpty else { return }
        pods.removeAll { $0.isLocalPreview }
        if selectedPodId != nil && !pods.contains(where: { $0.id == selectedPodId }) {
            selectedPodId = pods.first?.id
        }
        refreshMyRibbonAndPresence(forceEdge: true)
        activateOnlineSession()
    }

    private func activateOnlineSession() {
        guard !normalizedServerBaseURL.isEmpty else { return }
        if pods.filter({ !$0.isLocalPreview }).isEmpty && connectionState == .localPreview {
            connectionState = .connected
        }
        Task { [weak self] in
            await self?.ensureRegisteredIfNeeded()
            self?.connectAllSockets()
            await self?.backfillRecentRibbonsIfNeeded()
            self?.sendLeaseHeartbeatsAndSyncState()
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

    var liveFocusingFriendsCount: Int {
        var seen: Set<String> = []
        for pod in pods {
            for m in pod.members where m.userId != userId && m.isLiveFocusing {
                seen.insert(m.userId)
            }
        }
        return seen.count
    }

    var primaryLiveFriend: SocialPresence? {
        for pod in pods {
            if let m = pod.members.first(where: { $0.userId != userId && $0.isLiveFocusing }) {
                return m
            }
        }
        return nil
    }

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
        .story
    }

    var anyPactOptIn: Bool {
        false
    }

    static var bundledServerURL: String {
        (Bundle.main.infoDictionary?["FocusSocialServerURL"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    static var bundledDownloadURL: String {
        let raw = (Bundle.main.infoDictionary?["FocusDownloadURL"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? "https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg" : raw
    }

    var normalizedServerBaseURL: String {
        let custom = serverURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return custom.isEmpty ? Self.bundledServerURL : custom
    }

    func shareInviteURL(for pod: SocialPod) -> String {
        let base = normalizedServerBaseURL
        if !base.isEmpty { return "\(base)/join/\(pod.inviteCode)" }
        return Self.bundledDownloadURL
    }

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
        hasCustomDisplayName = true
        refreshMyRibbonAndPresence(forceEdge: true)
        save()
        if !normalizedServerBaseURL.isEmpty {
            Task { [weak self] in await self?.registerProfile() }
        }
    }

    func updateDisplayNameAndSync(_ name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        displayName = trimmed
        hasCustomDisplayName = true
        refreshMyRibbonAndPresence(forceEdge: true)
        save()
        if !normalizedServerBaseURL.isEmpty {
            await registerProfile()
            if !pods.filter({ !$0.isLocalPreview }).isEmpty {
                connectAllSockets()
            }
        }
    }

    func setGhostMode(hours: Double?) {
        ghostUntil = (hours ?? 0) > 0 ? Date().addingTimeInterval((hours ?? 2) * 3600) : nil
        evaluateLocalEdge(force: true)
        save()
    }

    func configureServer(url: String, token: String) {
        serverURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
        authToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        disconnectAllSockets()
        if !normalizedServerBaseURL.isEmpty {
            pods.removeAll { $0.isLocalPreview }
            if selectedPodId != nil && !pods.contains(where: { $0.id == selectedPodId }) {
                selectedPodId = pods.first?.id
            }
            Task { [weak self] in
                await self?.ensureRegisteredIfNeeded()
                self?.connectAllSockets()
            }
        } else {
            connectionState = .localPreview
        }
        save()
    }

    func setPodPrivacy(_ tier: SocialPrivacyTier, for podId: String) {
        guard let idx = pods.firstIndex(where: { $0.id == podId }) else { return }
        pods[idx].myPrivacyTier = tier
        if tier < .pact { pods[idx].myPactOptIn = false }
        let optIn = pods[idx].myPactOptIn
        pushPrivacyUpdate(podId: podId, tier: tier, pactOptIn: optIn)
        evaluateLocalEdge(force: true)
        save()
    }

    func setPodPactOptIn(_ optIn: Bool, for podId: String) {
        guard let idx = pods.firstIndex(where: { $0.id == podId }) else { return }
        pods[idx].myPactOptIn = optIn
        if optIn && pods[idx].myPrivacyTier < .pact {
            pods[idx].myPrivacyTier = .pact
        }
        let tier = pods[idx].myPrivacyTier
        pushPrivacyUpdate(podId: podId, tier: tier, pactOptIn: optIn)
        evaluateLocalEdge(force: true)
        save()
    }

    private func pushPrivacyUpdate(podId: String, tier: SocialPrivacyTier, pactOptIn: Bool) {
        guard !normalizedServerBaseURL.isEmpty else { return }
        sendEnvelope(
            SocialWireEnvelope(type: "PRIVACY_UPDATE", podId: podId, privacyTier: tier.rawValue, pactOptIn: pactOptIn),
            toPod: podId
        )
        Task { [weak self] in
            await self?.patchMemberPrivacy(podId: podId, tier: tier.rawValue, pactOptIn: pactOptIn)
        }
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
            myPrivacyTier: .story,
            myPactOptIn: false,
            members: [myMember],
            todayRibbons: myTodayRibbon.map { [$0] } ?? [],
            weeklyGoal: SocialWeeklyPodGoal(
                weekLabel: Self.currentWeekLabel(),
                targetMinutes: max(300, (settings?.dailyGoal ?? 4) * 60 * 5),
                completedMinutes: myMember.todayVerifiedMinutes,
                minutesByUser: [userId: myMember.todayVerifiedMinutes]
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

        if !pod.isLocalPreview {
            pods.removeAll { $0.isLocalPreview }
        }
        pods.insert(pod, at: 0)
        selectedPodId = pod.id
        statusMessage = "Created pod \"\(pod.name)\" · tap Share invite to text your link"
        save()
        if !normalizedServerBaseURL.isEmpty {
            await patchMemberPrivacy(podId: pod.id, tier: SocialPrivacyTier.story.rawValue, pactOptIn: false)
            connectSocket(for: pod.id)
            if let ribbon = myTodayRibbon {
                await postRibbon(ribbon, podId: pod.id)
            }
            lastBackfilledDayKey = ""
            await backfillRecentRibbonsIfNeeded()
            await fetchPodState(podId: pod.id)
        }
    }

    @discardableResult
    func joinPod(inviteCode: String) async -> SocialPod? {
        let code = inviteCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty else { return nil }
        if let existing = pods.first(where: { $0.inviteCode.caseInsensitiveCompare(code) == .orderedSame }) {
            selectedPodId = existing.id
            statusMessage = "Already in \(existing.name)"
            return existing
        }

        if !normalizedServerBaseURL.isEmpty {
            await ensureRegisteredIfNeeded()
            if let joined = await postJoinPod(inviteCode: code) {
                var pod = joined
                pod.isLocalPreview = false
                pod.myPrivacyTier = .story
                pod.myPactOptIn = false
                pods.removeAll { $0.isLocalPreview }
                pods.insert(pod, at: 0)
                selectedPodId = pod.id
                pendingInviteCode = nil
                statusMessage = "Joined \(pod.name)"
                save()
                await patchMemberPrivacy(podId: pod.id, tier: SocialPrivacyTier.story.rawValue, pactOptIn: false)
                connectSocket(for: pod.id)
                if let ribbon = myTodayRibbon {
                    await postRibbon(ribbon, podId: pod.id)
                }
                lastBackfilledDayKey = ""
                await backfillRecentRibbonsIfNeeded()
                await fetchPodState(podId: pod.id)
                return pods.first(where: { $0.id == pod.id }) ?? pod
            }
            statusMessage = "No pod found for code \(code) — check the code and try again."
            return nil
        }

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
        pendingInviteCode = nil
        statusMessage = "Joined \(pod.name)"
        save()
        return pod
    }

    func removePod(_ podId: String) {
        disconnectSocket(for: podId)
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

        // Align local countdown directly to `coop.endsAt` so both Macs finish together.
        if let timer = timerManager, !timer.isFocusRunning {
            timer.startFocus(until: coop.endsAt)
        }

        if !normalizedServerBaseURL.isEmpty {
            sendEnvelope(
                SocialWireEnvelope(
                    type: "COOP_JOIN",
                    podId: podId,
                    targetUserId: member.userId,
                    proposedEndsAtMs: Int64(coop.endsAt.timeIntervalSince1970 * 1000)
                ),
                toPod: podId
            )
        }
        evaluateLocalEdge(force: true)
        save()

        AutopilotToast.shared.showNotice(
            title: "Locked in with \(member.displayName)",
            detail: "Shared countdown aligned · \(max(1, Int(coop.endsAt.timeIntervalSince(now) / 60)))m together",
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
            sendEnvelope(SocialWireEnvelope(type: "COOP_LEAVE", podId: podId), toPod: podId)
        }
        save()
    }

    func sendCheer(emoji: String, to member: SocialPresence, in podId: String) {
        if !normalizedServerBaseURL.isEmpty {
            sendEnvelope(SocialWireEnvelope(type: "SEND_CHEER", podId: podId, targetUserId: member.userId, emoji: emoji), toPod: podId)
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
            sendEnvelope(SocialWireEnvelope(type: "DESK_TAP", podId: podId, targetUserId: member.userId), toPod: podId)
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
            sendEnvelope(SocialWireEnvelope(type: "EYES_BACK", podId: podId, targetUserId: member.userId), toPod: podId)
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
        if !normalizedServerBaseURL.isEmpty && !pods[idx].isLocalPreview {
            Task { [weak self] in
                await self?.postWager(wager, podId: podId)
                await self?.fetchPodState(podId: podId)
            }
        }
    }

    func setStatusHeadline(_ raw: String) {
        let cleaned = SocialProjector.sanitizeHeadline(raw) ?? ""
        guard cleaned != statusHeadline else { return }
        statusHeadline = cleaned
        save()
        refreshMyRibbonAndPresence(forceEdge: true)
        if !normalizedServerBaseURL.isEmpty {
            let livePods = pods.filter { !$0.isLocalPreview }
            if let ribbon = myTodayRibbon {
                Task { [weak self] in
                    guard let self else { return }
                    for pod in livePods {
                        await self.postRibbon(ribbon, podId: pod.id)
                    }
                }
            }
        }
    }

    func markMailboxRead() {
        mailbox.markAllRead()
        save()
    }

    // MARK: - Local Edge Projection & True Screen-Verified Overlap

    func refreshMyRibbonAndPresence(forceEdge: Bool) {
        guard sessionStore != nil, settings != nil else { return }
        let now = Date()
        let rollover = currentRolloverStart(for: now)
        let headline = SocialProjector.sanitizeHeadline(statusHeadline)
        let ribbon = buildRibbon(forRollover: rollover, through: now, includeLive: true, headline: headline)
        myTodayRibbon = ribbon

        let cal = Calendar.current
        let yesterdayRollover = cal.date(byAdding: .day, value: -1, to: rollover) ?? rollover.addingTimeInterval(-86_400)
        let yesterdayRibbon = buildRibbon(forRollover: yesterdayRollover, through: rollover, includeLive: false, headline: nil)
        myYesterdayRibbon = yesterdayRibbon

        let localHistory = buildLocalWeeklyHistory(endingRollover: rollover, todayRibbon: ribbon)
        myWeeklyHistory = localHistory

        syncMyRibbonIntoPods(ribbon, yesterday: yesterdayRibbon, history: localHistory)
        evaluateLocalEdge(force: forceEdge)
    }

    private func buildRibbon(
        forRollover rollover: Date,
        through cutoff: Date,
        includeLive: Bool,
        headline: String?
    ) -> SocialDayRibbon {
        guard let store = sessionStore, let settings else {
            let dayKey = ISO8601DateFormatter.dayOnly.string(from: rollover)
            return SocialDayRibbon(
                userId: userId, displayName: displayName, localDayKey: dayKey,
                verifiedFocusMinutes: 0, totalFocusMinutes: 0, dailyGoalMinutes: 240, longestUnbrokenMinutes: 0
            )
        }
        let end = rollover.addingTimeInterval(24 * 3600)
        let effectiveCutoff = min(end, cutoff)
        let lifeSet = Set(settings.lifeTags)
        let focusSet = Set(settings.tags).subtracting(lifeSet)

        // True screen-verified intervals: active ScreenWatcher spans labeled as focus work or AI chats, minus PresenceMonitor away spans.
        let daySpans = settings.screenWatch ? ScreenWatcher.shared.spans(from: rollover, to: effectiveCutoff) : []
        let screenFocusIntervals: [DateInterval] = daySpans.compactMap { span in
            guard span.active ?? true, span.end > span.start else { return nil }
            if let cat = span.category, focusSet.contains(cat) {
                return DateInterval(start: span.start, end: span.end)
            }
            if ScreenClassificationPolicy.isAssistantApp(span.app),
               span.category.map({ !lifeSet.contains($0) }) ?? true {
                return DateInterval(start: span.start, end: span.end)
            }
            return nil
        }
        let awayIntervals: [DateInterval] = PresenceMonitor.shared
            .spans(from: rollover, to: effectiveCutoff)
            .filter { $0.end > $0.start }
            .map { DateInterval(start: $0.start, end: $0.end) }

        var blocks: [SocialProjector.RibbonBlockInput] = []
        for s in store.sessions where s.startTime < end && TimeIntegrity.end(of: s) > rollover {
            let isBreak = s.type != .work
            let isFocus = !isBreak && !lifeSet.contains(s.label ?? "")
            let bStart = max(s.startTime, rollover)
            let bEnd = min(TimeIntegrity.end(of: s), effectiveCutoff)
            guard bEnd > bStart else { continue }
            let hasWatcherCoverage = settings.screenWatch && daySpans.contains { $0.end > bStart && $0.start < bEnd }
            let overlap: Int? = (isFocus && hasWatcherCoverage)
                ? SocialProjector.verifiedOverlapMinutes(blockStart: bStart, blockEnd: bEnd, screenFocusIntervals: screenFocusIntervals, awayIntervals: awayIntervals)
                : nil
            blocks.append(.init(
                start: s.startTime,
                end: min(TimeIntegrity.end(of: s), effectiveCutoff),
                label: s.label,
                isBreak: isBreak,
                isFocus: isFocus,
                verified: settings.screenWatch && (overlap.map { $0 > 0 } ?? true),
                verifiedMinutesOverride: overlap,
                edited: false
            ))
        }
        if includeLive, let live = timerManager?.currentInProgressSession, live.startTime < end {
            let isFocus = !lifeSet.contains(live.label ?? "")
            let bStart = max(live.startTime, rollover)
            let rawMins = max(0, Int(effectiveCutoff.timeIntervalSince(bStart) / 60.0))
            let overlap: Int? = {
                guard isFocus, settings.screenWatch, !screenFocusIntervals.isEmpty else { return nil }
                let ov = SocialProjector.verifiedOverlapMinutes(blockStart: bStart, blockEnd: effectiveCutoff, screenFocusIntervals: screenFocusIntervals, awayIntervals: awayIntervals)
                return rawMins <= 2 ? max(ov, rawMins) : ov
            }()
            blocks.append(.init(
                start: live.startTime,
                end: effectiveCutoff,
                label: live.label,
                isBreak: false,
                isFocus: isFocus,
                verified: settings.screenWatch && !PresenceMonitor.shared.isAway,
                verifiedMinutesOverride: overlap,
                edited: false
            ))
        }

        let liveStretchMin = includeLive ? (FocusStreakStore.shared.since.map { Int(effectiveCutoff.timeIntervalSince($0) / 60.0) } ?? 0) : 0
        let longestStretch = max(liveStretchMin, Self.estimateLongestTodayBlockMinutes(blocks))
        let goalMins = max(60, settings.dailyGoal * 60)
        let deepTarget = WorkspaceProfileStore.shared.profile.deepStretchTargetMinutes
        let dayKey = ISO8601DateFormatter.dayOnly.string(from: rollover)
        let isRest = includeLive && (StrategistStore.shared.lifeContext.mode == .recovery || StrategistStore.shared.lifeContext.mode == .travel)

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
            headline: headline,
            tier: maxActivePrivacyTier,
            now: effectiveCutoff
        )
        if includeLive {
            let calTotals = FocusStats.focusCategoryMinutes(
                store.sessions,
                live: timerManager?.currentInProgressSession,
                on: effectiveCutoff,
                through: effectiveCutoff,
                lifeTags: lifeSet
            )
            let calendarTodayFocusMins = Int(calTotals.values.reduce(0, +).rounded())
            if calendarTodayFocusMins > ribbon.totalFocusMinutes {
                ribbon.totalFocusMinutes = calendarTodayFocusMins
                if settings.screenWatch && screenFocusIntervals.isEmpty {
                    ribbon.verifiedFocusMinutes = max(ribbon.verifiedFocusMinutes, calendarTodayFocusMins)
                }
            }
        }
        return ribbon
    }

    private func buildLocalWeeklyHistory(endingRollover: Date, todayRibbon: SocialDayRibbon) -> [SocialDailyConsistency] {
        guard let store = sessionStore, let settings else { return [] }
        let cal = Calendar.current
        let goalMins = max(60, settings.dailyGoal * 60)
        let lifeSet = Set(settings.lifeTags)
        var out: [SocialDailyConsistency] = []
        for offset in (0...6).reversed() {
            let start = cal.date(byAdding: .day, value: -offset, to: endingRollover) ?? endingRollover.addingTimeInterval(Double(-offset) * 86_400)
            let dayKey = ISO8601DateFormatter.dayOnly.string(from: start)
            if offset == 0 {
                out.append(SocialDailyConsistency(
                    dayKey: dayKey,
                    verifiedMinutes: todayRibbon.verifiedFocusMinutes,
                    goalMinutes: goalMins,
                    restDay: todayRibbon.restDay
                ))
            } else {
                let end = start.addingTimeInterval(24 * 3600)
                var mins = 0.0
                for s in store.sessions where s.type == .work && !lifeSet.contains(s.label ?? "") && s.startTime < end && TimeIntegrity.end(of: s) > start {
                    let s0 = max(s.startTime, start)
                    let s1 = min(TimeIntegrity.end(of: s), end)
                    if s1 > s0 { mins += s1.timeIntervalSince(s0) / 60.0 }
                }
                out.append(SocialDailyConsistency(
                    dayKey: dayKey,
                    verifiedMinutes: Int(mins.rounded()),
                    goalMinutes: goalMins,
                    restDay: false
                ))
            }
        }
        return out
    }

    private func backfillRecentRibbonsIfNeeded() async {
        guard !normalizedServerBaseURL.isEmpty, sessionStore != nil, settings != nil else { return }
        let livePods = pods.filter { !$0.isLocalPreview }
        guard !livePods.isEmpty else { return }
        let now = Date()
        let rollover = currentRolloverStart(for: now)
        let todayKey = ISO8601DateFormatter.dayOnly.string(from: rollover)
        guard lastBackfilledDayKey != todayKey else { return }
        lastBackfilledDayKey = todayKey

        let cal = Calendar.current
        for offset in 1...6 {
            let start = cal.date(byAdding: .day, value: -offset, to: rollover) ?? rollover.addingTimeInterval(Double(-offset) * 86_400)
            let end = start.addingTimeInterval(24 * 3600)
            let pastRibbon = buildRibbon(forRollover: start, through: end, includeLive: false, headline: nil)
            guard pastRibbon.totalFocusMinutes > 0 || offset == 1 else { continue }
            for pod in livePods {
                await postRibbon(pastRibbon, podId: pod.id)
            }
        }
    }

    private func evaluateLocalEdge(force: Bool) {
        guard let timer = timerManager, let settings else { return }
        let now = Date()
        let currentlyFocusing = timer.isFocusRunning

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
            sanitizedHeadline: SocialProjector.sanitizeHeadline(statusHeadline),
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
        let signature = "\(projected.status.rawValue)|\(projected.verification.rawValue)|\(projected.categoryLabel ?? "")|\(projected.headline ?? "")|\(projected.todayVerifiedMinutes / 5)|\(projected.activeCoopID?.uuidString ?? "")|\(isGhostMode)"

        myLivePresence = projected
        syncMyPresenceIntoPods(projected)

        if force || signature != lastEdgeSignature {
            seq += 1
            lastEdgeSignature = signature
            if !normalizedServerBaseURL.isEmpty {
                for pod in pods where !pod.isLocalPreview {
                    let perPod = SocialProjector.projectPresence(
                        input,
                        tier: pod.myPrivacyTier,
                        ghostMode: isGhostMode
                    )
                    sendEnvelope(SocialWireEnvelope(type: "PRESENCE_EDGE", podId: pod.id, presence: perPod), toPod: pod.id)
                }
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
                        sendEnvelope(SocialWireEnvelope(type: "COOP_DRIFT_BREACH", podId: pods[idx].id), toPod: pods[idx].id)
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

    private func syncMyRibbonIntoPods(_ ribbon: SocialDayRibbon, yesterday: SocialDayRibbon?, history: [SocialDailyConsistency]) {
        for i in pods.indices {
            if let rIdx = pods[i].todayRibbons.firstIndex(where: { $0.userId == userId }) {
                pods[i].todayRibbons[rIdx] = ribbon
            } else {
                pods[i].todayRibbons.insert(ribbon, at: 0)
            }
            if let yesterday {
                if let yIdx = pods[i].yesterdayRibbons.firstIndex(where: { $0.userId == userId }) {
                    pods[i].yesterdayRibbons[yIdx] = yesterday
                } else {
                    pods[i].yesterdayRibbons.insert(yesterday, at: 0)
                }
            }
            if !history.isEmpty {
                pods[i].weeklyHistoryByUser[userId] = history
            }
            if pods[i].isLocalPreview, var goal = pods[i].weeklyGoal {
                goal.minutesByUser[userId] = max(goal.minutesByUser[userId] ?? 0, ribbon.verifiedFocusMinutes)
                goal.completedMinutes = goal.minutesByUser.values.reduce(0, +)
                pods[i].weeklyGoal = goal
            }
        }
    }

    // MARK: - Multi-Pod WebSocket & REST Transport

    private struct RegisterResponse: Codable {
        let userId: String
        let displayName: String
        let token: String
    }

    func ensureRegisteredIfNeeded() async {
        guard !normalizedServerBaseURL.isEmpty, authToken.isEmpty else { return }
        await registerProfile()
    }

    func registerProfile() async {
        let base = normalizedServerBaseURL
        guard !base.isEmpty, let url = URL(string: "\(base)/v1/auth/register") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["userId": userId, "displayName": displayName])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let decoded = Self.decoder.decodeOrNil(RegisterResponse.self, from: data) else { return }
        if !decoded.token.isEmpty {
            authToken = decoded.token
            save()
        }
    }

    private func connectAllSockets() {
        let livePods = pods.filter { !$0.isLocalPreview }.prefix(6)
        guard !normalizedServerBaseURL.isEmpty else {
            connectionState = .localPreview
            return
        }
        guard !livePods.isEmpty else {
            connectionState = .connected
            return
        }
        for pod in livePods {
            connectSocket(for: pod.id)
        }
    }

    private func connectSocket(for podId: String) {
        let base = normalizedServerBaseURL
        guard !base.isEmpty else { return }
        let wsBase = base
            .replacingOccurrences(of: "https://", with: "wss://")
            .replacingOccurrences(of: "http://", with: "ws://")
        guard let url = URL(string: "\(wsBase)/v1/pods/\(podId)/ws") else { return }

        disconnectSocket(for: podId)
        if connectedPods.isEmpty {
            connectionState = (reconnectAttemptsByPod[podId] ?? 0) == 0 ? .connecting : .reconnecting
        }

        var req = URLRequest(url: url)
        if !authToken.isEmpty { req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization") }
        req.setValue(userId, forHTTPHeaderField: "X-Focus-User-Id")
        req.setValue(displayName, forHTTPHeaderField: "X-Focus-Display-Name")

        let task = URLSession.shared.webSocketTask(with: req)
        sockets[podId] = task
        task.resume()

        let hello = SocialWireEnvelope(
            type: "HELLO",
            podId: podId,
            clientNowMs: Int64(Date().timeIntervalSince1970 * 1000),
            presence: myLivePresence
        )
        sendEnvelope(hello, toPod: podId)

        receiveTasks[podId] = Task { [weak self] in
            await self?.receiveLoop(task: task, podId: podId)
        }
    }

    private func disconnectSocket(for podId: String) {
        reconnectTasks[podId]?.cancel()
        reconnectTasks.removeValue(forKey: podId)
        receiveTasks[podId]?.cancel()
        receiveTasks.removeValue(forKey: podId)
        sockets[podId]?.cancel(with: .goingAway, reason: nil)
        sockets.removeValue(forKey: podId)
        connectedPods.remove(podId)
    }

    private func disconnectAllSockets() {
        for podId in Array(sockets.keys) { disconnectSocket(for: podId) }
        for podId in Array(reconnectTasks.keys) {
            reconnectTasks[podId]?.cancel()
            reconnectTasks.removeValue(forKey: podId)
        }
        connectedPods.removeAll()
    }

    private func receiveLoop(task: URLSessionWebSocketTask, podId: String) async {
        while !Task.isCancelled {
            do {
                let message = try await task.receive()
                reconnectAttemptsByPod[podId] = 0
                connectedPods.insert(podId)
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
                connectedPods.remove(podId)
                scheduleReconnect(for: podId)
                return
            }
        }
    }

    private func scheduleReconnect(for podId: String) {
        guard !normalizedServerBaseURL.isEmpty, pods.contains(where: { $0.id == podId && !$0.isLocalPreview }) else { return }
        if connectedPods.isEmpty { connectionState = .reconnecting }
        let attempts = (reconnectAttemptsByPod[podId] ?? 0) + 1
        reconnectAttemptsByPod[podId] = attempts
        let baseDelay = min(60.0, pow(2.0, Double(min(attempts, 6))))
        let jitter = Double.random(in: 0.2...1.5)
        reconnectTasks[podId]?.cancel()
        reconnectTasks[podId] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(baseDelay + jitter))
            guard !Task.isCancelled else { return }
            self?.connectSocket(for: podId)
        }
    }

    private func sendLeaseHeartbeatsAndSyncState() {
        guard !normalizedServerBaseURL.isEmpty else { return }
        for pod in pods where !pod.isLocalPreview {
            if connectedPods.contains(pod.id) {
                sendEnvelope(SocialWireEnvelope(type: "HEARTBEAT", podId: pod.id, presence: myLivePresence), toPod: pod.id)
            }
            Task { [weak self] in
                guard let self else { return }
                if let ribbon = self.myTodayRibbon {
                    await self.postRibbon(ribbon, podId: pod.id)
                }
                await self.fetchPodState(podId: pod.id)
            }
        }
    }

    private func sendEnvelope(_ env: SocialWireEnvelope, toPod podId: String) {
        guard let task = sockets[podId],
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
                clockOffsetMs = serverMs - Int64(now.timeIntervalSince1970 * 1000)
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
            Task { [weak self] in
                guard let self else { return }
                if let ribbon = self.myTodayRibbon {
                    await self.postRibbon(ribbon, podId: podId)
                }
                await self.fetchPodState(podId: podId)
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
                let hadActive = pods[idx].activeCoop?.status == .active
                pods[idx].activeCoop = env.coop
                if env.type == "COOP_STARTED", !hadActive, let coop = env.coop, coop.status == .active {
                    let otherName = coop.participantIds
                        .first(where: { $0 != userId })
                        .flatMap { uid in pods[idx].members.first(where: { $0.userId == uid })?.displayName }
                        ?? "Your partner"
                    let mins = max(1, Int(coop.endsAt.timeIntervalSinceNow / 60))
                    AutopilotToast.shared.showNotice(
                        title: "\(otherName) locked in with you",
                        detail: "Shared \(mins)m Focus Together block active.",
                        accent: CategoryGroup.school.color
                    )
                }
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

    private struct PodStateResponse: Codable {
        let members: [SocialPresence]?
        let ribbons: [SocialDayRibbon]
        let yesterdayRibbons: [SocialDayRibbon]?
        let weeklyHistoryByUser: [String: [SocialDailyConsistency]]?
        let wagers: [SocialWager]
        let weeklyGoal: SocialWeeklyPodGoal?
    }

    private func authorizedRequest(url: URL, method: String) -> URLRequest {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !authToken.isEmpty { req.setValue("Bearer \(authToken)", forHTTPHeaderField: "Authorization") }
        req.setValue(userId, forHTTPHeaderField: "X-Focus-User-Id")
        req.setValue(displayName, forHTTPHeaderField: "X-Focus-Display-Name")
        return req
    }

    private func postCreatePod(name: String, style: SocialPodStyle) async -> CreatePodResponse? {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods") else { return nil }
        var req = authorizedRequest(url: url, method: "POST")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": name, "style": style.rawValue])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let code = (resp as? HTTPURLResponse)?.statusCode, code == 200 || code == 201 else { return nil }
        return Self.decoder.decodeOrNil(CreatePodResponse.self, from: data)
    }

    private func postJoinPod(inviteCode: String) async -> SocialPod? {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods/join") else { return nil }
        var req = authorizedRequest(url: url, method: "POST")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["inviteCode": inviteCode])
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return Self.decoder.decodeOrNil(SocialPod.self, from: data)
    }

    private func patchMemberPrivacy(podId: String, tier: Int, pactOptIn: Bool) async {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods/\(podId)/member") else { return }
        var req = authorizedRequest(url: url, method: "PATCH")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["privacyTier": tier, "pactOptIn": pactOptIn])
        _ = try? await URLSession.shared.data(for: req)
    }

    private func postRibbon(_ ribbon: SocialDayRibbon, podId: String) async {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods/\(podId)/ribbons/\(ribbon.localDayKey)") else { return }
        var req = authorizedRequest(url: url, method: "PUT")
        req.httpBody = try? Self.encoder.encode(ribbon)
        _ = try? await URLSession.shared.data(for: req)
    }

    private func postWager(_ wager: SocialWager, podId: String) async {
        guard let url = URL(string: "\(normalizedServerBaseURL)/v1/pods/\(podId)/wagers") else { return }
        var req = authorizedRequest(url: url, method: "POST")
        req.httpBody = try? Self.encoder.encode(wager)
        _ = try? await URLSession.shared.data(for: req)
    }

    func fetchPodState(podId: String) async {
        let base = normalizedServerBaseURL
        guard !base.isEmpty else { return }
        let dayKey = myTodayRibbon?.localDayKey ?? ISO8601DateFormatter.dayOnly.string(from: currentRolloverStart(for: Date()))
        guard let url = URL(string: "\(base)/v1/pods/\(podId)/state?day=\(dayKey)") else { return }
        let req = authorizedRequest(url: url, method: "GET")
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else { return }
        if http.statusCode == 404 {
            disconnectSocket(for: podId)
            statusMessage = "This Pod is no longer active — open ••• → Leave Pod to remove it."
            return
        }
        guard http.statusCode == 200,
              let state = Self.decoder.decodeOrNil(PodStateResponse.self, from: data),
              let idx = pods.firstIndex(where: { $0.id == podId }) else { return }

        var mergedRibbons = state.ribbons
        if let mine = myTodayRibbon, !mergedRibbons.contains(where: { $0.userId == userId }) {
            mergedRibbons.insert(mine, at: 0)
        }
        mergedRibbons.sort { ($0.userId == userId ? 0 : 1) < ($1.userId == userId ? 0 : 1) }
        pods[idx].todayRibbons = mergedRibbons

        if var mergedYesterday = state.yesterdayRibbons {
            if let myYest = myYesterdayRibbon, !mergedYesterday.contains(where: { $0.userId == userId }) {
                mergedYesterday.insert(myYest, at: 0)
            }
            mergedYesterday.sort { ($0.userId == userId ? 0 : 1) < ($1.userId == userId ? 0 : 1) }
            pods[idx].yesterdayRibbons = mergedYesterday
        }
        if var hist = state.weeklyHistoryByUser {
            if !myWeeklyHistory.isEmpty {
                hist[userId] = myWeeklyHistory
            }
            pods[idx].weeklyHistoryByUser = hist
        }
        if !state.wagers.isEmpty { pods[idx].wagers = state.wagers }
        if let goal = state.weeklyGoal { pods[idx].weeklyGoal = goal }
        if let serverMembers = state.members {
            let serverIds = Set(serverMembers.map(\.userId))
            pods[idx].members.removeAll { $0.userId != userId && !serverIds.contains($0.userId) }
            for sm in serverMembers where sm.userId != userId {
                if let mIdx = pods[idx].members.firstIndex(where: { $0.userId == sm.userId }) {
                    // Only refresh offline baselines; live WebSocket presences carry real-time status & elapsed time.
                    if pods[idx].members[mIdx].status == .offline {
                        var updated = sm
                        updated.friendStreakDays = max(updated.friendStreakDays, pods[idx].members[mIdx].friendStreakDays)
                        pods[idx].members[mIdx] = updated
                    } else {
                        pods[idx].members[mIdx].displayName = sm.displayName
                        pods[idx].members[mIdx].monogram = sm.monogram
                    }
                } else {
                    pods[idx].members.append(sm)
                }
            }
        }
        save()
    }

    // MARK: - Persistence & Dev Preview Helpers

    private func save() {
        let state = PersistedState(
            userId: userId,
            displayName: displayName,
            serverURL: serverURL,
            authToken: authToken,
            ghostUntil: ghostUntil,
            menuBarPodIndicator: menuBarPodIndicator,
            selectedPodId: selectedPodId,
            statusHeadline: statusHeadline,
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

    private static func refreshedPreviewPod(_ pod: SocialPod, myUserId: String, myName: String) -> SocialPod {
        let fresh = makeStarterPreviewPod(myUserId: myUserId, myName: myName)
        var copy = pod
        if let freshBro = fresh.members.first(where: { $0.userId == "preview_brother" }),
           let bIdx = copy.members.firstIndex(where: { $0.userId == "preview_brother" }) {
            copy.members[bIdx] = freshBro
        }
        if copy.weeklyGoal == nil {
            copy.weeklyGoal = fresh.weeklyGoal
        }
        return copy
    }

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
            firstVerifiedFocusMin: 270,
            coopVerifiedMinutes: 45,
            cleanDuoCount: 1,
            headline: "Deep morning stretch + afternoon block",
            segments: [
                .init(startMin: 270, endMin: 345, kind: "deepWork", category: "Deep Work", colorToken: "blue", verified: true),
                .init(startMin: 345, endMin: 365, kind: "break", category: "Break", colorToken: "soft", verified: true),
                .init(startMin: 365, endMin: 430, kind: "deepWork", category: "Writing", colorToken: "orange", verified: true),
                .init(startMin: 560, endMin: 615, kind: "deepWork", category: "Deep Work", colorToken: "blue", verified: true),
            ]
        )
        let cal = Calendar.current
        let yestDate = cal.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
        let yestKey = ISO8601DateFormatter.dayOnly.string(from: yestDate)
        let brotherYesterday = SocialDayRibbon(
            userId: brotherId,
            displayName: "Brother (Preview)",
            localDayKey: yestKey,
            verifiedFocusMinutes: 255,
            totalFocusMinutes: 265,
            dailyGoalMinutes: 240,
            longestUnbrokenMinutes: 72,
            deepTargetMinutes: 45,
            firstVerifiedFocusMin: 285,
            headline: "Closed both rings",
            segments: [
                .init(startMin: 285, endMin: 360, kind: "deepWork", category: "Deep Work", colorToken: "blue", verified: true),
                .init(startMin: 410, endMin: 500, kind: "deepWork", category: "Study", colorToken: "purple", verified: true),
                .init(startMin: 620, endMin: 710, kind: "deepWork", category: "Writing", colorToken: "orange", verified: true),
            ]
        )
        let previewHistory: [SocialDailyConsistency] = (0...6).reversed().map { offset in
            let d = cal.date(byAdding: .day, value: -offset, to: now) ?? now
            let k = ISO8601DateFormatter.dayOnly.string(from: d)
            let mins = [245, 190, 260, 0, 250, 255, 195][6 - offset]
            return SocialDailyConsistency(dayKey: k, verifiedMinutes: mins, goalMinutes: 240, restDay: mins == 0)
        }
        let weekStart = cal.startOfDay(for: now)
        let weekEnd = cal.date(byAdding: .day, value: 7, to: weekStart) ?? now.addingTimeInterval(7 * 86400)
        return SocialPod(
            id: "preview-brothers",
            name: "Brothers (Preview)",
            inviteCode: "BROS-PREVIEW",
            style: .brotherPact,
            myPrivacyTier: .story,
            myPactOptIn: false,
            members: [me, brother],
            todayRibbons: [brotherRibbon],
            yesterdayRibbons: [brotherYesterday],
            weeklyHistoryByUser: [brotherId: previewHistory],
            weeklyGoal: SocialWeeklyPodGoal(
                weekLabel: currentWeekLabel(now: now),
                targetMinutes: 2400,
                completedMinutes: 1410,
                minutesByUser: [brotherId: 840, myUserId: 570]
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
