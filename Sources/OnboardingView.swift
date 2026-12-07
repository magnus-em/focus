import SwiftUI
import AppKit
import CoreGraphics
import FocusCore

// MARK: - Window controller

class OnboardingWindowController: ObservableObject {
    private var window: NSWindow?

    func open(settings: AppSettings, onFinish: ((DashboardDestination) -> Void)? = nil) {
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = OnboardingView(settings: settings) { [weak self] destination in
            self?.window?.close()
            self?.window = nil
            onFinish?(destination)
        }
        let vc = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: vc)
        w.title = "Welcome to Focus"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.setContentSize(NSSize(width: 660, height: 610))
        w.minSize = NSSize(width: 580, height: 540)
        w.styleMask = [.titled, .closable, .fullSizeContentView]
        w.isReleasedWhenClosed = false
        w.center()
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = w
    }
}

// MARK: - View

struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared
    @ObservedObject private var social = SocialStore.shared
    let onFinish: (DashboardDestination) -> Void

    @State private var step = 0
    @State private var selectedPreset: WorkflowPreset = .general
    @State private var enableCoursesForStudent = false
    @State private var draftCategories: [String] = []
    @State private var newCategory = ""
    @State private var draftGoal: Int = 4
    @State private var draftDeepTarget: Int = 45
    @State private var draftDisplayName: String = ""
    @State private var draftInviteCode: String = ""
    @State private var screenPermissionGranted = CGPreflightScreenCaptureAccess()
    @State private var requestedScreenAccess = false
    @State private var joiningPod = false
    @State private var joinedPodName: String?
    @State private var joinError: String?
    @State private var finishing = false

    private let accent = CategoryGroup.school.color
    private let totalSteps = 4
    private let permissionTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)

            ScrollView {
                Group {
                    switch step {
                    case 0: welcomeAndRolePage
                    case 1: categoriesAndRingsPage
                    case 2: screenVerificationPage
                    default: circleJoinPage
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(28)
            }

            Divider().opacity(0.5)
            footer
        }
        .background(.background)
        .onAppear {
            let currentPreset = profileStore.profile.preset
            selectedPreset = WorkflowPreset.onboardingChoices.contains(currentPreset) ? currentPreset : .general
            loadPresetDraft(selectedPreset)
            if settings.hasCompletedOnboarding && settings.dailyGoal > 0 {
                draftGoal = settings.dailyGoal
            }
            draftDeepTarget = profileStore.profile.deepStretchTargetMinutes
            enableCoursesForStudent = profileStore.isEnabled(.courses)
            if social.hasCustomDisplayName {
                draftDisplayName = social.displayName
            }
            if let pending = social.pendingInviteCode, !pending.isEmpty {
                draftInviteCode = pending
            }
            screenPermissionGranted = CGPreflightScreenCaptureAccess()
        }
        .onReceive(permissionTimer) { _ in
            if step == 2 {
                screenPermissionGranted = CGPreflightScreenCaptureAccess()
            }
        }
        .onChange(of: social.pendingInviteCode) { _, code in
            if let code, !code.isEmpty {
                draftInviteCode = code
            }
        }
    }

    private func loadPresetDraft(_ preset: WorkflowPreset) {
        let p = WorkspaceProfile.forPreset(preset)
        draftCategories = p.focusTagNames
        draftGoal = p.defaultDailyGoalHours
        draftDeepTarget = p.deepStretchTargetMinutes
        if preset != .student && preset != .researcher { enableCoursesForStudent = false }
    }

    private var trimmedName: String {
        draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedInviteCode: String {
        draftInviteCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    private func joinPodNow() async {
        guard !trimmedInviteCode.isEmpty, !joiningPod else { return }
        joiningPod = true
        joinError = nil
        defer { joiningPod = false }

        if !trimmedName.isEmpty {
            await social.updateDisplayNameAndSync(trimmedName)
        }
        if let pod = await social.joinPod(inviteCode: trimmedInviteCode) {
            joinedPodName = pod.name
            joinError = nil
        } else {
            joinedPodName = nil
            joinError = social.statusMessage ?? "Couldn't find a pod with that code."
        }
    }

    private func completeOnboarding() {
        guard !finishing else { return }
        finishing = true
        Task { @MainActor in
            profileStore.finishOnboarding(
                preset: selectedPreset,
                customFocusCategories: draftCategories,
                dailyGoalHours: draftGoal,
                enableCourses: (selectedPreset == .student || selectedPreset == .researcher) && enableCoursesForStudent,
                settings: settings
            )
            profileStore.setDeepStretchTarget(draftDeepTarget)

            if !trimmedName.isEmpty {
                await social.updateDisplayNameAndSync(trimmedName)
            }

            var landedOnCircle = joinedPodName != nil || !social.pods.filter({ !$0.isLocalPreview }).isEmpty
            if joinedPodName == nil && !trimmedInviteCode.isEmpty {
                if let pod = await social.joinPod(inviteCode: trimmedInviteCode) {
                    joinedPodName = pod.name
                    landedOnCircle = true
                }
            }

            finishing = false
            onFinish(landedOnCircle ? .circle : .day)
        }
    }

    private var header: some View {
        HStack {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 22, height: 22)
            Text("Focus")
                .font(.system(size: 14, weight: .semibold))
            Spacer()
            HStack(spacing: 6) {
                ForEach(0..<totalSteps, id: \.self) { i in
                    Capsule()
                        .fill(i == step ? accent : Color.secondary.opacity(0.25))
                        .frame(width: i == step ? 18 : 7, height: 7)
                        .animation(.spring(response: 0.3), value: step)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        HStack {
            if step > 0 {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { step -= 1 }
                } label: {
                    Text("Back")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)
            }
            Spacer()
            if step == 2 && !screenPermissionGranted {
                Button {
                    settings.screenWatch = false
                    withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                } label: {
                    Text("Skip for now")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                }
                .buttonStyle(.plainHit)
            }
            Button {
                if step >= totalSteps - 1 {
                    completeOnboarding()
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                }
            } label: {
                let isLast = step >= totalSteps - 1
                let ctaLabel: String = {
                    if finishing { return "Opening…" }
                    if !isLast { return "Continue" }
                    return (joinedPodName != nil || !trimmedInviteCode.isEmpty) ? "Open Circle" : "Start Focusing"
                }()
                Text(ctaLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(continueEnabled ? accent : Color.secondary.opacity(0.3)))
            }
            .buttonStyle(.plainHit)
            .disabled(!continueEnabled || finishing || joiningPod)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var continueEnabled: Bool {
        switch step {
        case 0: return !trimmedName.isEmpty
        case 1: return !draftCategories.isEmpty
        default: return true
        }
    }

    // MARK: - Step 0: Name & Workflow

    private var welcomeAndRolePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to Focus")
                    .font(.system(size: 26, weight: .bold))
                Text("Automatic focus tracking, unbroken deep stretches, and live accountability with friends. Optional packs stay hidden until you turn them on.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("What should your friends call you?")
                    .font(.system(size: 13, weight: .semibold))
                TextField("e.g. Alex", text: $draftDisplayName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(trimmedName.isEmpty ? accent.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Pick a starting workflow")
                    .font(.system(size: 13, weight: .semibold))

                presetCard(.general, fullWidth: true)

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(WorkflowPreset.onboardingChoices.filter { $0 != .general }) { preset in
                        presetCard(preset, fullWidth: false)
                    }
                }
            }

            if selectedPreset == .student || selectedPreset == .researcher {
                HStack(spacing: 10) {
                    Toggle("Track my classes & exams from Calendar", isOn: $enableCoursesForStudent)
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
            }
        }
    }

    private func presetCard(_ preset: WorkflowPreset, fullWidth: Bool) -> some View {
        let isSelected = selectedPreset == preset
        return Button {
            selectedPreset = preset
            loadPresetDraft(preset)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: preset.symbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isSelected ? accent : Color.secondaryText)
                    Text(preset.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Spacer(minLength: 0)
                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(accent)
                    }
                }
                Text(preset.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: fullWidth ? 60 : 74, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isSelected ? accent.opacity(0.10) : Color.primary.opacity(0.04))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isSelected ? accent.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plainHit)
    }

    // MARK: - Step 1: Categories & Twin Rings

    private var categoriesAndRingsPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your work & daily rings")
                    .font(.system(size: 24, weight: .bold))
                Text("Pick 3 to 5 focus categories. Everyday life categories like Break, Meals, Admin, and Leisure are handled automatically.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                TextField("Add a focus category…", text: $newCategory)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .onSubmit(addCategory)
                Button(action: addCategory) {
                    Text("Add")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(canAdd ? .white : Color.secondaryText)
                        .padding(.horizontal, 16)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(canAdd ? accent : Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plainHit)
                .disabled(!canAdd)
            }

            FlowLayout(spacing: 8) {
                ForEach(draftCategories, id: \.self) { tag in
                    HStack(spacing: 6) {
                        Text(tag).font(.system(size: 13, weight: .medium))
                        Button {
                            draftCategories.removeAll { $0 == tag }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(accent.opacity(0.7))
                        }
                        .buttonStyle(.plainHit)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(accent.opacity(0.12)))
                    .foregroundStyle(accent)
                }
            }

            if selectedPreset == .researcher && !draftCategories.contains(where: { $0.caseInsensitiveCompare("Coursework") == .orderedSame }) {
                HStack(spacing: 8) {
                    Text("Taking classes too?")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                    Button("+ Add Coursework") {
                        draftCategories.append("Coursework")
                    }
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .buttonStyle(.plainHit)
                }
            }

            HStack(spacing: 20) {
                twinRingPreview
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Outer ring · Daily focus")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("Verified focus hours each day")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                        }
                        Spacer()
                        Stepper(value: $draftGoal, in: 1...12) {
                            Text("\(draftGoal)h / day")
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                .frame(minWidth: 68, alignment: .trailing)
                        }
                    }

                    Divider().opacity(0.4)

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Inner ring · Deep stretch")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("Unbroken focus without drifting")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                        }
                        Spacer()
                        Stepper(value: $draftDeepTarget, in: 20...120, step: 5) {
                            Text("\(draftDeepTarget)m")
                                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                                .frame(minWidth: 48, alignment: .trailing)
                        }
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    private var twinRingPreview: some View {
        let initials = String(trimmedName.prefix(2)).uppercased()
        return ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 7)
            Circle()
                .trim(from: 0, to: 0.72)
                .stroke(accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().inset(by: 10).stroke(Color.primary.opacity(0.08), lineWidth: 5.5)
            Circle()
                .inset(by: 10)
                .trim(from: 0, to: 0.85)
                .stroke(CategoryGroup.career.color, style: StrokeStyle(lineWidth: 5.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(initials.isEmpty ? "YO" : initials)
                .font(.system(size: 14, weight: .bold))
        }
        .frame(width: 72, height: 72)
    }

    // MARK: - Step 2: Guided On-Device Screen Verification

    private var screenVerificationPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Honest focus, private on your Mac")
                    .font(.system(size: 24, weight: .bold))
                Text("Screen verification keeps your focus rings honest and catches distractions locally. Raw screenshots, window titles, and URLs never leave your Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 14) {
                featureRow(
                    icon: "checkmark.shield.fill",
                    color: Color.good,
                    title: "100% on-device verification",
                    body: "Your Circle only sees high-level progress (like Deep Work · 38m Verified) — never what tabs, chats, or docs you have open."
                )
                featureRow(
                    icon: "flame.fill",
                    color: CategoryGroup.career.color,
                    title: "Measures real unbroken stretches",
                    body: "Spots when Messages, YouTube, or social feeds pull you out and helps you build longer deep stretches."
                )
                featureRow(
                    icon: "moon.zzz.fill",
                    color: CategoryGroup.learning.color,
                    title: "Auto-stops when you step away",
                    body: "Close your lid or lock your Mac and Focus stops your timer automatically so nobody racks up fake overnight hours."
                )
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))

            HStack(spacing: 12) {
                Circle()
                    .fill(screenPermissionGranted ? Color.good : Color.attention)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(screenPermissionGranted ? "Screen Recording granted" : "Screen Recording needed for verification")
                        .font(.system(size: 13, weight: .semibold))
                    Text(screenPermissionGranted
                         ? "Automatic screen verification is ready to go."
                         : "macOS asks once in Privacy & Security → Screen Recording.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                if !screenPermissionGranted {
                    HStack(spacing: 8) {
                        if requestedScreenAccess {
                            Button {
                                relaunchApp()
                            } label: {
                                Text("Relaunch Focus")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 12)
                                    .frame(height: 32)
                                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent.opacity(0.14)))
                            }
                            .buttonStyle(.plainHit)
                            .help("macOS requires quitting and reopening Focus after toggling Screen Recording.")
                        }
                        Button {
                            settings.screenWatch = true
                            requestedScreenAccess = true
                            _ = CGRequestScreenCaptureAccess()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Text(requestedScreenAccess ? "Open Settings" : "Enable verification")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(accent))
                        }
                        .buttonStyle(.plainHit)
                    }
                } else {
                    Toggle("", isOn: $settings.screenWatch)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill((screenPermissionGranted ? Color.good : Color.attention).opacity(0.09))
            )

            if requestedScreenAccess && !screenPermissionGranted {
                Text("Toggle Focus on in Privacy & Security → Screen Recording. If macOS asks to Quit & Reopen (or the dot stays amber), click Relaunch Focus.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - Step 3: Circle Setup

    private var circleJoinPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Join your Circle")
                    .font(.system(size: 24, weight: .bold))
                Text("See live Focus & Deep rings side by side with brothers or close friends, lock in together with shared flames, and run friendly weekly wagers.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Have an invite code?")
                    .font(.system(size: 13, weight: .semibold))

                HStack(spacing: 8) {
                    TextField("e.g. S6MN-BR7", text: $draftInviteCode)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .semibold, design: .monospaced))
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                        .onSubmit { Task { await joinPodNow() } }

                    Button {
                        Task { await joinPodNow() }
                    } label: {
                        Text(joiningPod ? "Joining…" : "Join Pod")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(trimmedInviteCode.isEmpty ? Color.secondary.opacity(0.3) : accent))
                    }
                    .buttonStyle(.plainHit)
                    .disabled(trimmedInviteCode.isEmpty || joiningPod)
                }

                if let name = joinedPodName {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.good)
                        Text("Joined \(name) as \(trimmedName.isEmpty ? social.displayName : trimmedName)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.good)
                    }
                } else if let err = joinError {
                    Text(err)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.attention)
                } else {
                    Text("No code yet? Click Start Focusing below — you can create a Pod and share an invite link anytime from Circle.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))

            Text("Zero interruptions during deep work: cheers and overtakes queue silently in your Reward Mailbox and open only when your block ends.")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func featureRow(icon: String, color: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 24)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(body).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var canAdd: Bool {
        let t = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !draftCategories.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame })
    }

    private func addCategory() {
        let t = newCategory.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !draftCategories.contains(where: { $0.caseInsensitiveCompare(t) == .orderedSame }) else { return }
        draftCategories.append(t)
        newCategory = ""
    }

    private func relaunchApp() {
        let url = Bundle.main.bundleURL
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}

// MARK: - Flow layout for wrapping chips

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 400
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        for subview in subviews {
            let size = Self.size(of: subview, within: maxWidth)
            if rowWidth + size.width > maxWidth, rowWidth > 0 {
                totalHeight += rowHeight + spacing
                rowWidth = 0; rowHeight = 0
            }
            rowWidth += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        totalHeight += rowHeight
        return CGSize(width: maxWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = Self.size(of: subview, within: bounds.width)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    /// An item's own width, but never wider than the row: a long topic chip
    /// ran past its card on the Day page.
    private static func size(of subview: LayoutSubview, within width: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        return ideal.width <= width ? ideal : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
    }
}
