import SwiftUI
import FocusCore

/// Standalone Circle page: ambient co-presence Pods, Apple-Fitness-style Focus & Deep rings,
/// 1-click Focus Together co-op sprints with shared unbroken flames, 2-up 24-hour Day Ribbons,
/// Reward Mailbox, rotating daily crowns, Weekly Pod Goal, and 1v1 Weekly Wagers.
struct CircleView: View {
    @ObservedObject private var social = SocialStore.shared
    @ObservedObject var timer: TimerManager
    @ObservedObject var settings: AppSettings

    @State private var showCreatePod = false
    @State private var showJoinPod = false
    @State private var showServerSheet = false
    @State private var showWagerSheet = false
    @State private var revealWhileFocusing = false
    @State private var ribbonDay: RibbonDay = .today
    @State private var hoveredSegment: HoveredRibbonSegment? = nil
    @State private var editingHeadline = false
    @State private var draftHeadline = ""

    private enum RibbonDay: String, CaseIterable, Identifiable {
        case today = "Today"
        case yesterday = "Yesterday"
        var id: String { rawValue }
    }

    private struct HoveredRibbonSegment: Equatable {
        let userId: String
        let displayName: String
        let segment: SocialDayRibbon.Segment
    }

    @State private var draftPodName = ""
    @State private var draftPodStyle: SocialPodStyle = .brotherPact
    @State private var draftInviteCode = ""
    @State private var draftDisplayName = ""
    @State private var draftWagerOpponentId = ""
    @State private var draftWagerMetric: SocialWager.Metric = .points
    @State private var draftWagerStake = "Loser buys Chipotle"

    private let accent = CategoryGroup.school.color

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerRow
                podSwitcherBar

                if let msg = social.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle.fill").foregroundStyle(accent)
                        Text(msg).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
                }

                if let pod = social.selectedPod {
                    if let coop = pod.activeCoop, coop.status == .active {
                        activeCoopBanner(coop: coop, pod: pod)
                    }

                    mailboxBanner

                    liveDesksSection(pod: pod)

                    twoUpRibbonsSection(pod: pod)

                    if social.isUserFocusing && !revealWhileFocusing {
                        focusSafeVeil
                    } else {
                        crownsAndRivalryGrid(pod: pod)
                    }
                } else {
                    emptyPodState
                }
            }
            .padding(24)
        }
        .sheet(isPresented: $showCreatePod) { createPodSheet }
        .sheet(isPresented: $showJoinPod) { joinPodSheet }
        .sheet(isPresented: $showServerSheet) { serverConfigSheet }
        .sheet(isPresented: $showWagerSheet) { createWagerSheet }
    }

    // MARK: - Header & Pod Switcher

    private var headerRow: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text("Circle")
                        .font(.system(size: 26, weight: .bold))
                    connectionPill
                }
                Text("Verified Focus and Deep rings with brothers and close friends — raw screen content never leaves your Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                ghostToggleButton
                if let pod = social.selectedPod {
                    privacyMenu(for: pod)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(social.shareInviteMessage(for: pod), forType: .string)
                        AutopilotToast.shared.showNotice(
                            title: "Copied invite link for \(pod.name)",
                            detail: "Text it to your brother or friends — one click downloads Focus and joins.",
                            accent: accent
                        )
                    } label: {
                        Label("Share invite", systemImage: "square.and.arrow.up")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent))
                    }
                    .buttonStyle(.plainHit)
                    .help("Copy a 1-click download and Pod invite link to share")
                }
                Button {
                    draftDisplayName = social.displayName
                    showServerSheet = true
                } label: {
                    Image(systemName: "person.circle")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 36, height: 36)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)
                .help("Edit your Circle display name")
                .accessibilityLabel("Edit display name")
            }
        }
    }

    private var connectionPill: some View {
        let dotColor: Color = {
            switch social.connectionState {
            case .connected: return Color.good
            case .localPreview: return accent
            case .connecting, .reconnecting: return Color.attention
            case .offline: return Color.secondaryText
            }
        }()
        return HStack(spacing: 6) {
            Circle().fill(dotColor).frame(width: 7, height: 7)
            Text(social.connectionState.label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.secondaryText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Color.primary.opacity(0.05)))
    }

    private var ghostToggleButton: some View {
        Button {
            social.setGhostMode(hours: social.isGhostMode ? nil : 2)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: social.isGhostMode ? "eye.slash.fill" : "eye.slash")
                    .font(.system(size: 12, weight: .semibold))
                Text(social.isGhostMode ? "Ghost on" : "Ghost")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(social.isGhostMode ? Color.attention : Color.primary)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(social.isGhostMode ? Color.attention.opacity(0.14) : Color.primary.opacity(0.06))
            )
        }
        .buttonStyle(.plainHit)
        .help("Temporarily hide your live desk presence for 2 hours")
    }

    private func privacyMenu(for pod: SocialPod) -> some View {
        Menu {
            Text("What \(pod.name) can see from your Mac")
            Divider()
            ForEach(SocialPrivacyTier.allCases) { tier in
                Button {
                    social.setPodPrivacy(tier, for: pod.id)
                } label: {
                    HStack {
                        Text(tier.title)
                        if pod.myPrivacyTier == tier { Image(systemName: "checkmark") }
                    }
                }
            }
            Divider()
            Toggle("Accountability Pact (drift flicker & 👀 nudges)", isOn: Binding(
                get: { pod.myPactOptIn },
                set: { social.setPodPactOptIn($0, for: pod.id) }
            ))
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 12, weight: .semibold))
                Text(pod.myPrivacyTier.title)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.06)))
        }
        .menuStyle(.button)
        .buttonStyle(.plainHit)
        .menuIndicator(.hidden)
        .help("Choose your privacy ceiling for this Pod")
    }

    private var podSwitcherBar: some View {
        HStack(spacing: 8) {
            ForEach(social.pods) { pod in
                let selected = pod.id == social.selectedPod?.id
                Button {
                    social.selectedPodId = pod.id
                } label: {
                    HStack(spacing: 6) {
                        Text(pod.name)
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        Text("\(pod.members.count)")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                            .foregroundStyle(selected ? accent : Color.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(selected ? accent.opacity(0.16) : Color.primary.opacity(0.06)))
                    }
                    .foregroundStyle(selected ? Color.primary : Color.secondaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .background(
                        Capsule().fill(selected ? accent.opacity(0.14) : Color.primary.opacity(0.04))
                    )
                }
                .buttonStyle(.plainHit)
            }

            Spacer(minLength: 8)

            if let pod = social.selectedPod {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(pod.inviteCode, forType: .string)
                    AutopilotToast.shared.showNotice(
                        title: "Copied invite code \(pod.inviteCode)",
                        detail: "Send this code to your brother or friend to join \(pod.name).",
                        accent: accent
                    )
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                        Text(pod.inviteCode)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(Color.secondaryText)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
                }
                .buttonStyle(.plainHit)
                .help("Copy invite code for \(pod.name)")
            }

            Button {
                draftInviteCode = ""
                showJoinPod = true
            } label: {
                Text("Join code")
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plainHit)

            Button {
                draftPodName = ""
                draftPodStyle = .brotherPact
                showCreatePod = true
            } label: {
                Label("New Pod", systemImage: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(Capsule().fill(accent))
            }
            .buttonStyle(.plainHit)
        }
    }

    // MARK: - Active Co-Op Synced Sprint Banner

    private func activeCoopBanner(coop: SocialCoopSession, pod: SocialPod) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let rem = coop.remainingSeconds(at: ctx.date)
            let flame = coop.sharedFlameSeconds(at: ctx.date)
            let participants = pod.members.filter { coop.participantIds.contains($0.userId) }

            HStack(spacing: 16) {
                ZStack {
                    Circle()
                        .fill((coop.isFlameIntact ? Color.orange : Color.secondaryText).opacity(0.15))
                        .frame(width: 44, height: 44)
                    Image(systemName: coop.isFlameIntact ? "flame.fill" : "flame.slash")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(coop.isFlameIntact ? Color.orange : Color.secondaryText)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("Focus Together · \(participants.count) locked in")
                            .font(.system(size: 15, weight: .semibold))
                        Text(coop.isFlameIntact ? "Shared flame \(formatClock(flame))" : "Duo flame broke")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .foregroundStyle(coop.isFlameIntact ? Color.orange : Color.secondaryText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill((coop.isFlameIntact ? Color.orange : Color.secondaryText).opacity(0.12)))
                    }
                    Text("Verified minutes in this shared block earn 1.5× competition points. Staying distraction-free earns a Clean Duo.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text(formatClock(rem))
                        .font(.system(size: 22, weight: .bold).monospacedDigit())
                    Text("left together")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                }

                Button("Leave") {
                    social.leaveActiveCoop(in: pod.id)
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                .buttonStyle(.plainHit)
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(accent.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(accent.opacity(0.28), lineWidth: 1))
            )
        }
    }

    // MARK: - Reward Mailbox

    @ViewBuilder
    private var mailboxBanner: some View {
        let queued = social.mailbox.queuedDuringFocus.count
        let unread = social.mailbox.delivered.filter { !$0.read }

        if social.isUserFocusing && queued > 0 {
            HStack(spacing: 10) {
                Image(systemName: "tray.full.fill").foregroundStyle(accent)
                Text("\(queued) social update\(queued == 1 ? "" : "s") held quietly in your Reward Mailbox until this focus block ends.")
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))
        } else if !unread.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Reward Mailbox", systemImage: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.good)
                    Spacer()
                    Button("Mark read") { social.markMailboxRead() }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .buttonStyle(.plainHit)
                }
                ForEach(unread.prefix(4)) { ev in
                    HStack(spacing: 8) {
                        Text(ev.emoji ?? "🔥")
                        Text(ev.message).font(.system(size: 13))
                        Spacer()
                        Text(ev.createdAt, style: .relative)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                    }
                }
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.good.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.good.opacity(0.25), lineWidth: 1))
            )
        }
    }

    // MARK: - Live Desks Grid

    private func liveDesksSection(pod: SocialPod) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Live desks")
                    .font(.system(size: 15, weight: .semibold))
                Text("Outer ring is today's verified Focus goal; inner ring is longest unbroken distraction-free stretch.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
            }

            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14)], spacing: 14) {
                    ForEach(pod.members) { member in
                        deskCard(member: member, pod: pod, now: ctx.date)
                    }
                }
            }
        }
    }

    private func deskCard(member: SocialPresence, pod: SocialPod, now: Date) -> some View {
        let isMe = member.userId == social.userId
        let ringColor = colorForToken(member.colorToken)
        let elapsed = member.elapsedSeconds(at: now)
        let streak = member.liveStreakSeconds(at: now)
        let memberRibbon = pod.todayRibbons.first(where: { $0.userId == member.userId })
        let memberHistory = pod.weeklyHistoryByUser[member.userId] ?? (isMe ? social.myWeeklyHistory : [])
        let canJoin = !isMe && member.isLiveFocusing && !(pod.activeCoop?.participantIds.contains(social.userId) ?? false)
        let canTap = !isMe && social.myLivePresence.map {
            SocialScoring.canSendDeskTap(sender: $0, recipient: member, lastTapToRecipientAt: nil, now: now)
        } ?? false
        let canEyes = !isMe && pod.myPactOptIn && member.pactEnabled && member.status == .drifting

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                twinRings(
                    focusProgress: member.focusRingProgress,
                    deepProgress: member.deepRingProgress,
                    focusColor: member.focusRingProgress >= 1.0 ? Color.good : ringColor,
                    monogram: member.monogram,
                    isDrifting: member.status == .drifting
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(isMe ? "\(member.displayName) (You)" : member.displayName)
                            .font(.system(size: 15, weight: .semibold))
                        if member.friendStreakDays > 0 && !isMe {
                            Text("🔥 \(member.friendStreakDays)d")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.12)))
                        }
                        Spacer(minLength: 4)
                        statusPill(member: member)
                    }

                    HStack(spacing: 8) {
                        Text("\(durationText(minutes: Double(member.todayVerifiedMinutes))) / \(durationText(minutes: Double(member.dailyGoalMinutes)))")
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        Text("·")
                            .foregroundStyle(Color.secondaryText)
                        Text("Deep \(member.longestStretchMinutes)m / \(member.deepTargetMinutes)m")
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                    }

                    if member.isLiveFocusing {
                        HStack(spacing: 7) {
                            if let cat = member.categoryLabel {
                                Text(cat)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(ringColor)
                            }
                            Text(formatClock(elapsed))
                                .font(.system(size: 12, weight: .medium).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                            if let targetEnd = member.blockTargetEndAt, targetEnd > now {
                                let remMins = max(1, Int(ceil(targetEnd.timeIntervalSince(now) / 60.0)))
                                Text("· \(remMins)m left (\(shortClock(targetEnd)))")
                                    .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Color.secondaryText)
                            }
                            if streak >= 60 {
                                Label(formatClock(streak), systemImage: "flame.fill")
                                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Color.orange)
                            }
                            Text(member.verification.badgeLabel)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(member.verification == .verifiedDesk ? Color.good : Color.secondaryText)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill((member.verification == .verifiedDesk ? Color.good : Color.secondaryText).opacity(0.12)))
                        }
                        if !isMe, let line = member.headline ?? memberRibbon?.headline, !line.isEmpty {
                            Text("“\(line)”")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(1)
                        }
                    } else {
                        let contextLine = idleContextLine(for: member, ribbon: memberRibbon, now: now)
                        Text(contextLine)
                            .font(.system(size: 12).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                    }
                }
            }

            if isMe {
                myHeadlineControl(pod: pod)
            }

            if !memberHistory.isEmpty {
                weeklyConsistencyStrip(history: memberHistory)
            }

            Spacer(minLength: 0)

            if isMe {
                HStack(spacing: 8) {
                    Label(social.isGhostMode ? "Hidden in Ghost Mode" : "Sharing: \(pod.myPrivacyTier.title)", systemImage: social.isGhostMode ? "eye.slash" : "lock.shield")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                    Spacer()
                    if pod.myPactOptIn {
                        Text("Pact active")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.good)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.good.opacity(0.12)))
                    }
                }
                .frame(height: 28)
            } else {
                HStack(spacing: 8) {
                    if canJoin {
                        Button {
                            social.joinMemberBlock(member, in: pod.id)
                        } label: {
                            Label("Join block", systemImage: "person.2.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ringColor))
                        }
                        .buttonStyle(.plainHit)
                    }

                    if canEyes {
                        Button {
                            social.sendEyesBack(to: member, in: pod.id)
                        } label: {
                            Text("Eyes back 👀")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.attention)
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.attention.opacity(0.14)))
                        }
                        .buttonStyle(.plainHit)
                    } else if canTap {
                        Button {
                            social.sendDeskTap(to: member, in: pod.id)
                        } label: {
                            Label("Tap desk", systemImage: "hand.tap")
                                .font(.system(size: 12, weight: .medium))
                                .padding(.horizontal, 12)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plainHit)
                    }

                    Spacer()

                    HStack(spacing: 4) {
                        ForEach(["🔥", "👏", "🫡"], id: \.self) { emoji in
                            Button {
                                social.sendCheer(emoji: emoji, to: member, in: pod.id)
                            } label: {
                                Text(emoji)
                                    .font(.system(size: 13))
                                    .frame(width: 30, height: 30)
                                    .background(Circle().fill(Color.primary.opacity(0.05)))
                            }
                            .buttonStyle(.plainHit)
                            .help("Send \(emoji) to \(member.displayName)'s Reward Mailbox")
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.background.secondary)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(member.status == .drifting ? Color.attention.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: 1)
                )
        )
    }

    private func twinRings(focusProgress: Double, deepProgress: Double, focusColor: Color, monogram: String, isDrifting: Bool) -> some View {
        ZStack {
            Circle().stroke(focusColor.opacity(0.16), lineWidth: 6)
            Circle()
                .trim(from: 0, to: min(1.0, max(0.02, focusProgress)))
                .stroke(isDrifting ? Color.attention : focusColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(-90))

            Circle().stroke(Color.orange.opacity(0.16), lineWidth: 5).padding(9)
            Circle()
                .trim(from: 0, to: min(1.0, max(0.02, deepProgress)))
                .stroke(Color.orange, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(9)

            Text(monogram)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.primary)
        }
        .frame(width: 60, height: 60)
    }

    private func statusPill(member: SocialPresence) -> some View {
        let (text, color): (String, Color) = {
            switch member.status {
            case .focusing: return ("Focusing", Color.good)
            case .drifting: return ("Drifting", Color.attention)
            case .onBreak: return ("Break", CategoryGroup.freeTime.color)
            case .scheduled: return ("In session", CategoryGroup.school.color)
            case .wellbeing: return ("Wellbeing", CategoryGroup.wellbeing.color)
            case .restDay: return ("Rest day", Color.secondaryText)
            case .ghost: return ("Ghost", Color.secondaryText)
            case .idle: return ("Idle", Color.secondaryText)
            case .offline: return ("Offline", Color.secondaryText)
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.12)))
    }

    // MARK: - Focus-Safe Veil

    private var focusSafeVeil: some View {
        HStack(spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Crowns and weekly wagers pause while you focus")
                    .font(.system(size: 14, weight: .semibold))
                Text("Live desks and your side-by-side timeline stay visible for co-working. Competition standings open when your block ends.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer()
            Button("Peek anyway") {
                revealWhileFocusing = true
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .buttonStyle(.plainHit)
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func myHeadlineControl(pod: SocialPod) -> some View {
        Group {
            if editingHeadline {
                HStack(spacing: 6) {
                    TextField("Working on… (e.g. Lab 4, Pitch deck)", text: $draftHeadline)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(accent.opacity(0.45), lineWidth: 1))
                        .onSubmit {
                            social.setStatusHeadline(draftHeadline)
                            editingHeadline = false
                        }
                    Button("Save") {
                        social.setStatusHeadline(draftHeadline)
                        editingHeadline = false
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(accent))
                    .buttonStyle(.plainHit)
                    Button {
                        editingHeadline = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.secondaryText)
                            .frame(width: 26, height: 30)
                    }
                    .buttonStyle(.plainHit)
                    .help("Cancel note edit")
                    .accessibilityLabel("Cancel note edit")
                }
            } else {
                HStack(spacing: 6) {
                    Button {
                        draftHeadline = social.statusHeadline
                        editingHeadline = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: social.statusHeadline.isEmpty ? "plus.bubble" : "text.quote")
                                .font(.system(size: 11))
                                .foregroundStyle(social.statusHeadline.isEmpty ? Color.secondaryText : accent)
                            Text(social.statusHeadline.isEmpty
                                 ? "Add a short “Working on…” note"
                                 : "Working on: \(social.statusHeadline)")
                                .font(.system(size: 11.5, weight: social.statusHeadline.isEmpty ? .regular : .medium))
                                .foregroundStyle(social.statusHeadline.isEmpty ? Color.secondaryText : Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if pod.myPrivacyTier < .story && !social.statusHeadline.isEmpty {
                                Text("Story tier")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.secondaryText)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.045)))
                    }
                    .buttonStyle(.plainHit)
                    .help(pod.myPrivacyTier >= .story
                          ? "Optional 1-line intention visible to your Pod (max 60 chars, URLs stripped)"
                          : "Switch privacy to Day Ribbon & Story to share this note")

                    if !social.statusHeadline.isEmpty {
                        Button {
                            social.setStatusHeadline("")
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                                .frame(width: 24, height: 28)
                        }
                        .buttonStyle(.plainHit)
                        .help("Clear note")
                        .accessibilityLabel("Clear working on note")
                    }
                }
            }
        }
    }

    private func idleContextLine(for member: SocialPresence, ribbon: SocialDayRibbon?, now: Date) -> String {
        if member.status == .onBreak {
            let mins = max(1, member.elapsedSeconds(at: now) / 60)
            return "On break · \(mins)m"
        }
        if member.status == .restDay {
            return "Rest day"
        }
        if member.status == .ghost {
            return "Presence paused"
        }
        if let line = member.headline ?? ribbon?.headline, !line.isEmpty {
            return line
        }
        if let last = ribbon?.lastFocusSegment {
            let cat = last.category ?? SocialDayRibbon.fallbackCategoryName(for: last.colorToken)
            let nowMin = currentRolloverMinute(at: now)
            let delta = nowMin - last.endMin
            if delta >= 1 && delta < 180 {
                let ago = delta >= 60 ? "\(delta / 60)h \(delta % 60)m ago" : "\(delta)m ago"
                return "Finished \(cat) \(ago)"
            }
            return "Last: \(cat) at \(SocialDayRibbon.formatRolloverMinute(last.endMin))"
        }
        return member.todayVerifiedMinutes > 0
            ? "Paused · \(durationText(minutes: Double(member.todayVerifiedMinutes))) logged today"
            : "No focus blocks yet today"
    }

    private func weeklyConsistencyStrip(history: [SocialDailyConsistency]) -> some View {
        let days = Array(history.suffix(7))
        let goalsMet = days.filter(\.metGoal).count
        return HStack(spacing: 8) {
            Text("7d")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.secondaryText)
            HStack(spacing: 6) {
                ForEach(days) { day in
                    let letter = weekdayInitial(for: day.dayKey)
                    VStack(spacing: 3) {
                        ZStack {
                            if day.metGoal {
                                Circle().fill(Color.good).frame(width: 11, height: 11)
                            } else if day.restDay {
                                Circle().strokeBorder(Color.secondaryText.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [2, 2]))
                                    .frame(width: 11, height: 11)
                            } else if day.verifiedMinutes > 0 {
                                Circle().stroke(accent.opacity(0.22), lineWidth: 2)
                                    .frame(width: 10, height: 10)
                                Circle()
                                    .trim(from: 0, to: min(1.0, max(0.18, day.progress)))
                                    .stroke(accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .frame(width: 10, height: 10)
                            } else {
                                Circle().fill(Color.primary.opacity(0.10)).frame(width: 11, height: 11)
                            }
                        }
                        Text(letter)
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(Color.secondaryText)
                    }
                    .help(consistencyTooltip(for: day))
                }
            }
            Spacer(minLength: 4)
            Text("\(goalsMet)/\(days.count) goals")
                .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                .foregroundStyle(goalsMet >= 5 ? Color.good : Color.secondaryText)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.035)))
    }

    // MARK: - 2-Up 24h Day Ribbons

    private func twoUpRibbonsSection(pod: SocialPod) -> some View {
        let ribbons = ribbonDay == .today ? pod.todayRibbons : pod.yesterdayRibbons
        let myRibbon = ribbons.first(where: { $0.userId == social.userId })
        let overlap = myRibbon.map { SocialProjector.overlapWithPeers(myRibbon: $0, peerRibbons: ribbons) } ?? (spans: [], totalMinutes: 0)
        let axisTicks = ["4a", "8a", "12p", "4p", "8p", "12a", "4a"]

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("\(ribbonDay.rawValue) side by side")
                            .font(.system(size: 15, weight: .semibold))
                        if overlap.totalMinutes >= 5 {
                            Label("Locked in together \(durationText(minutes: Double(overlap.totalMinutes)))", systemImage: "person.2.fill")
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .foregroundStyle(Color.good)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.good.opacity(0.12)))
                        }
                    }
                    Text("4 AM to 4 AM timeline by category — hover any block for details. Raw titles and URLs never leave your Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    ForEach(RibbonDay.allCases) { day in
                        let selected = ribbonDay == day
                        Button {
                            hoveredSegment = nil
                            ribbonDay = day
                        } label: {
                            Text(day.rawValue)
                                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Color.primary : Color.secondaryText)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(Color(nsColor: .controlBackgroundColor))
                                            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
                                    }
                                }
                        }
                        .buttonStyle(.plainHit)
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            }

            VStack(alignment: .leading, spacing: 14) {
                if ribbons.isEmpty {
                    Text(ribbonDay == .yesterday
                         ? "No yesterday ribbons synced yet — they appear automatically as podmates finish a day."
                         : "Start a focus block to see your side-by-side timeline.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.vertical, 8)
                } else {
                    TimelineView(.periodic(from: .now, by: 60)) { ctx in
                        let nowMin = ribbonDay == .today ? currentRolloverMinute(at: ctx.date) : nil
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(ribbons) { ribbon in
                                ribbonRow(ribbon: ribbon, overlapSpans: overlap.spans, nowMinute: nowMin)
                            }
                        }
                    }

                    // Properly aligned 4a → 4a axis ticks
                    HStack(spacing: 0) {
                        ForEach(Array(axisTicks.enumerated()), id: \.offset) { idx, label in
                            Text(label)
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                            if idx < axisTicks.count - 1 { Spacer(minLength: 0) }
                        }
                    }
                    .padding(.top, 2)

                    Divider().opacity(0.45)

                    // Hover detail strip OR quiet visual key
                    if let hover = hoveredSegment {
                        let seg = hover.segment
                        let cat = seg.kind == "break" ? "Break" : (seg.category ?? SocialDayRibbon.fallbackCategoryName(for: seg.colorToken))
                        let rangeText = "\(SocialDayRibbon.formatRolloverMinute(seg.startMin)) – \(SocialDayRibbon.formatRolloverMinute(seg.endMin))"
                        HStack(spacing: 8) {
                            Circle()
                                .fill(seg.kind == "break" ? Color.secondaryText.opacity(0.45) : colorForToken(seg.colorToken))
                                .frame(width: 8, height: 8)
                            Text(hover.displayName)
                                .font(.system(size: 12, weight: .semibold))
                            Text("· \(cat)")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(seg.kind == "break" ? Color.secondaryText : colorForToken(seg.colorToken))
                            Text("· \(rangeText) (\(durationText(minutes: Double(seg.durationMinutes))))")
                                .font(.system(size: 12).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                            if seg.kind == "deepWork" {
                                Text(seg.verified ? "Verified" : "Timer")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(seg.verified ? Color.good : Color.secondaryText)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill((seg.verified ? Color.good : Color.secondaryText).opacity(0.12)))
                            }
                            Spacer()
                        }
                        .frame(height: 20)
                    } else {
                        HStack(spacing: 14) {
                            legendDot(color: accent.opacity(0.92), label: "Verified focus")
                            legendDot(color: accent.opacity(0.40), label: "Manual timer")
                            legendDot(color: Color.secondaryText.opacity(0.32), label: "Break")
                            if !overlap.spans.isEmpty {
                                legendDot(color: Color.orange, label: "Overlapped together")
                            }
                            Spacer()
                            Text("Hover any block for exact time & category")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondaryText)
                        }
                        .frame(height: 20)
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
        }
    }

    private func ribbonRow(ribbon: SocialDayRibbon, overlapSpans: [SocialProjector.OverlapSpan], nowMinute: Int?) -> some View {
        let isMe = ribbon.userId == social.userId
        let displayLabel = isMe ? "\(ribbon.displayName) (You)" : ribbon.displayName
        let stats = ribbon.focusBlockStats
        let categories = ribbon.categoryTotals

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(displayLabel)
                    .font(.system(size: 13, weight: .semibold))
                if let line = ribbon.headline, !line.isEmpty {
                    Text("· “\(line)”")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    if let startMin = ribbon.startMinutesAfter4AM {
                        Text("Started \(SocialDayRibbon.formatRolloverMinute(startMin))")
                    }
                    if stats.count > 0 {
                        Text("· \(stats.count) block\(stats.count == 1 ? "" : "s") (avg \(stats.averageMinutes)m)")
                    }
                    Text("· \(durationText(minutes: Double(ribbon.verifiedFocusMinutes))) verified · 🔥 \(ribbon.longestUnbrokenMinutes)m")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.primary)
                }
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(Color.secondaryText)
                .lineLimit(1)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.06))

                    ForEach(Array(ribbon.segments.enumerated()), id: \.offset) { _, seg in
                        let x = geo.size.width * CGFloat(seg.startMin) / 1440.0
                        let w = max(4, geo.size.width * CGFloat(seg.durationMinutes) / 1440.0)
                        let isBreak = seg.kind == "break"
                        let fill = isBreak
                            ? Color.secondaryText.opacity(0.28)
                            : colorForToken(seg.colorToken).opacity(seg.verified ? 0.90 : 0.42)
                        let isHovered = hoveredSegment?.userId == ribbon.userId && hoveredSegment?.segment == seg
                        let segLabel = seg.category ?? SocialDayRibbon.fallbackCategoryName(for: seg.colorToken)

                        ZStack {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(fill)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(isHovered ? Color.primary.opacity(0.65) : .clear, lineWidth: 1.5)
                                )
                            if !isBreak && w >= 46 {
                                Text(segLabel)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .padding(.horizontal, 4)
                            }
                        }
                        .frame(width: w, height: 24)
                        .offset(x: x)
                        .onHover { hovering in
                            if hovering {
                                hoveredSegment = HoveredRibbonSegment(userId: ribbon.userId, displayName: ribbon.displayName, segment: seg)
                            } else if hoveredSegment?.userId == ribbon.userId && hoveredSegment?.segment == seg {
                                hoveredSegment = nil
                            }
                        }
                    }

                    // Co-working overlap underline indicators
                    ForEach(overlapSpans, id: \.self) { span in
                        let x = geo.size.width * CGFloat(span.startMin) / 1440.0
                        let w = max(3, geo.size.width * CGFloat(span.minutes) / 1440.0)
                        Capsule()
                            .fill(Color.orange)
                            .frame(width: w, height: 2.5)
                            .offset(x: x, y: 12.5)
                            .allowsHitTesting(false)
                    }

                    // Live "Now" vertical indicator
                    if let nowMinute {
                        let nx = geo.size.width * CGFloat(nowMinute) / 1440.0
                        VStack(spacing: 0) {
                            Circle().fill(Color.primary).frame(width: 5, height: 5)
                            Rectangle().fill(Color.primary.opacity(0.65)).frame(width: 1.5, height: 24)
                        }
                        .offset(x: max(0, min(geo.size.width - 5, nx - 2.5)), y: -2.5)
                        .allowsHitTesting(false)
                    }
                }
            }
            .frame(height: 26)

            // Per-person category mix strip (explains every color on their timeline)
            if !categories.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(categories.prefix(5)) { item in
                        let c = colorForToken(item.colorToken)
                        HStack(spacing: 5) {
                            Circle().fill(c).frame(width: 7, height: 7)
                            Text(item.category)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.primary)
                            Text(durationText(minutes: Double(item.minutes)))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Color.secondaryText)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(c.opacity(0.10)))
                    }
                }
            } else if ribbon.segments.isEmpty && ribbon.verifiedFocusMinutes > 0 {
                Text("Timeline details hidden by privacy tier")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
            }
        }
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
        }
    }

    // MARK: - Crowns, Boss Fight & Weekly Wagers

    private func crownsAndRivalryGrid(pod: SocialPod) -> some View {
        let crowns = SocialScoring.evaluateDailyCrowns(ribbons: pod.todayRibbons)
        return VStack(alignment: .leading, spacing: 14) {
            if !crowns.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Today's crowns")
                        .font(.system(size: 15, weight: .semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                        ForEach(crowns) { crown in
                            HStack(spacing: 10) {
                                Image(systemName: crown.kind.symbol)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(CategoryGroup.career.color)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(crown.kind.rawValue)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(Color.secondaryText)
                                    Text(crown.winnerName)
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(crown.metricText)
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(Color.secondaryText)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.background.secondary))
                        }
                    }
                }
            }

            HStack(alignment: .top, spacing: 14) {
                if let goal = pod.weeklyGoal {
                    weeklyPodGoalCard(goal: goal, pod: pod)
                }
                wagersCard(pod: pod)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func weeklyPodGoalCard(goal: SocialWeeklyPodGoal, pod: SocialPod) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Weekly pod goal")
                        .font(.system(size: 14, weight: .semibold))
                    Text("\(goal.weekLabel) · Combined verified focus across everyone in \(pod.name)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Text(goal.isMet ? "Goal met" : "\(durationText(minutes: Double(goal.remainingMinutes))) to go")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(goal.isMet ? Color.good : accent)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(goal.isMet ? Color.good : accent)
                        .frame(width: max(8, geo.size.width * goal.progress))
                }
            }
            .frame(height: 10)

            HStack {
                Text("\(durationText(minutes: Double(goal.completedMinutes))) of \(durationText(minutes: Double(goal.targetMinutes)))")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Color.primary)
                Spacer()
                Text("\(Int((goal.progress * 100).rounded()))%")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(goal.isMet ? Color.good : Color.secondaryText)
            }

            FlowLayout(spacing: 10) {
                ForEach(pod.members) { m in
                    let mins = goal.minutesByUser[m.userId] ?? 0
                    Text("\(m.displayName): \(durationText(minutes: Double(mins)))")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(Color.secondaryText)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private func wagersCard(pod: SocialPod) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Weekly competitions")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Locked goals at start (max 300 pts/day, 1.5× Focus Together)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                if pod.members.contains(where: { $0.userId != social.userId }) {
                    Button {
                        draftWagerOpponentId = pod.members.first(where: { $0.userId != social.userId })?.userId ?? ""
                        showWagerSheet = true
                    } label: {
                        Label("New", systemImage: "plus")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plainHit)
                }
            }

            if pod.wagers.isEmpty {
                Text("Start a 7-day 1-on-1 wager with a friendly stake like coffee or Chipotle.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
            } else {
                ForEach(pod.wagers.prefix(3)) { wager in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(wager.title).font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Text(wager.stakeText)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(accent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(accent.opacity(0.12)))
                        }
                        HStack(spacing: 14) {
                            ForEach(wager.participantIds, id: \.self) { uid in
                                let name = pod.members.first(where: { $0.userId == uid })?.displayName ?? (uid == social.userId ? social.displayName : "Friend")
                                let pts = wager.scoresByUser[uid] ?? 0
                                Text("\(name): \(pts) pts")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(Color.secondaryText)
                            }
                            Spacer()
                            Text(wager.metric.rawValue)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    private var emptyPodState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Start a small Pod with your brother or friends")
                .font(.system(size: 18, weight: .semibold))
            Text("Create a Pod to get a 6-character invite code, or join one with a code.")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondaryText)
            HStack(spacing: 10) {
                Button("Create Pod") { showCreatePod = true }
                    .buttonStyle(.borderedProminent)
                Button("Join with code") { showJoinPod = true }
                    .buttonStyle(.bordered)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.background.secondary))
    }

    // MARK: - Sheets

    private var createPodSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Create a Pod").font(.system(size: 18, weight: .bold))
            Text("Small invite-only rooms (2–12 people) for ambient accountability.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            TextField("Pod name (e.g. Brothers, Roommates)", text: $draftPodName)
                .textFieldStyle(.roundedBorder)
            Picker("Style", selection: $draftPodStyle) {
                ForEach(SocialPodStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack {
                Spacer()
                Button("Cancel") { showCreatePod = false }
                Button("Create") {
                    let name = draftPodName
                    let style = draftPodStyle
                    showCreatePod = false
                    Task { await social.createPod(name: name, style: style) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(draftPodName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 400)
    }

    private var joinPodSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Join a Pod").font(.system(size: 18, weight: .bold))
            Text("Enter the invite code shared by your brother or friend.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            TextField("Invite code (e.g. BROS-42K)", text: $draftInviteCode)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 14, design: .monospaced))
            HStack {
                Spacer()
                Button("Cancel") { showJoinPod = false }
                Button("Join") {
                    let code = draftInviteCode
                    showJoinPod = false
                    Task { await social.joinPod(inviteCode: code) }
                }
                .buttonStyle(.borderedProminent)
                .disabled(draftInviteCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 380)
    }

    private var serverConfigSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your Circle profile").font(.system(size: 18, weight: .bold))
            Text("Choose the name your brother and friends see next to your Focus and Deep rings.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 6) {
                Text("Display name").font(.system(size: 12, weight: .semibold))
                TextField("Your name", text: $draftDisplayName).textFieldStyle(.roundedBorder)
            }
            HStack {
                Spacer()
                Button("Cancel") { showServerSheet = false }
                Button("Save") {
                    social.updateDisplayName(draftDisplayName)
                    showServerSheet = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 380)
    }

    private var createWagerSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Start a 7-day wager").font(.system(size: 18, weight: .bold))
            Text("Daily goals lock at the start (60m minimum floor) so competition stays fair across different schedules.")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let pod = social.selectedPod {
                let peers = pod.members.filter { $0.userId != social.userId }
                Picker("Opponent", selection: $draftWagerOpponentId) {
                    ForEach(peers) { Text($0.displayName).tag($0.userId) }
                }
                Picker("Metric", selection: $draftWagerMetric) {
                    ForEach(SocialWager.Metric.allCases) { Text($0.rawValue).tag($0) }
                }
                TextField("Friendly stake (e.g. Loser buys Chipotle)", text: $draftWagerStake)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Spacer()
                    Button("Cancel") { showWagerSheet = false }
                    Button("Start wager") {
                        if let opp = peers.first(where: { $0.userId == draftWagerOpponentId }) ?? peers.first {
                            social.createWager(in: pod.id, opponent: opp, metric: draftWagerMetric, stakeText: draftWagerStake)
                        }
                        showWagerSheet = false
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(22)
        .frame(width: 420)
    }

    // MARK: - Helpers

    private func colorForToken(_ token: String) -> Color {
        switch token {
        case "blue": CategoryGroup.school.color
        case "orange": CategoryGroup.career.color
        case "purple": CategoryGroup.learning.color
        case "cyan": CategoryGroup.wellbeing.color
        default: CategoryGroup.freeTime.color
        }
    }

    private func formatClock(_ totalSeconds: Int) -> String {
        let s = max(0, totalSeconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%d:%02d", m, sec)
    }

    private func shortClock(_ date: Date) -> String {
        let cal = Calendar.current
        let h24 = cal.component(.hour, from: date)
        let m = cal.component(.minute, from: date)
        let suffix = h24 < 12 ? "a" : "p"
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        return m == 0 ? "\(h12)\(suffix)" : String(format: "%d:%02d%@", h12, m, suffix)
    }

    private func currentRolloverMinute(at date: Date) -> Int {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: date)
        let minute = cal.component(.minute, from: date)
        let shiftedHour = hour < 4 ? hour + 20 : hour - 4
        return max(0, min(1440, shiftedHour * 60 + minute))
    }

    private func weekdayInitial(for dayKey: String) -> String {
        guard let date = ISO8601DateFormatter.dayOnly.date(from: dayKey) else { return "·" }
        let idx = Calendar.current.component(.weekday, from: date) // 1 = Sun
        let letters = ["", "S", "M", "T", "W", "T", "F", "S"]
        return (1...7).contains(idx) ? letters[idx] : "·"
    }

    private func consistencyTooltip(for day: SocialDailyConsistency) -> String {
        let dateLabel: String = {
            guard let d = ISO8601DateFormatter.dayOnly.date(from: day.dayKey) else { return day.dayKey }
            return d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }()
        if day.restDay { return "\(dateLabel): Rest day" }
        return "\(dateLabel): \(durationText(minutes: Double(day.verifiedMinutes))) / \(durationText(minutes: Double(day.goalMinutes)))"
    }
}
