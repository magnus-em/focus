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
        w.setContentSize(NSSize(width: 660, height: 620))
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
    var initialStep: Int? = nil
    let onFinish: (DashboardDestination) -> Void

    @State private var step = 0
    @State private var draftDisplayName: String = ""
    @State private var draftDescription: String = ""
    @State private var synthesizedPlan: TaxonomyEvolver.InitialPlan?
    @State private var synthesizing = false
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

    private static let draftStepKey = "onboarding.draftStep"
    private static let draftNameKey = "onboarding.draftName"
    private static let draftDescKey = "onboarding.draftDescription"
    private static let draftPlanKey = "onboarding.draftPlan"

    private static let examplePrompts: [(label: String, text: String)] = [
        (
            "PhD researcher + classes",
            "I'm a first-year grad student doing theoretical chemistry research, taking catch-up Quantum Mechanics classes, reading papers, writing derivations in LaTeX, running Python simulations, and trying to stop scrolling YouTube and Reddit."
        ),
        (
            "CS student + prep",
            "I'm a CS student juggling systems and math problem sets, coding projects, and some interview prep, trying to stay off X and YouTube during the day."
        ),
        (
            "Software engineer",
            "I'm a software engineer building backend features, writing design docs, reviewing PRs, and working on side projects, trying to protect 4-5 hours of uninterrupted deep work."
        ),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)

            ScrollView {
                Group {
                    switch step {
                    case 0: howFocusWorksPage
                    case 1: tellFocusAboutYourLifePage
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
            restoreDraftIfPresent()
            if let initialStep {
                step = max(0, min(totalSteps - 1, initialStep))
                if synthesizedPlan == nil && step >= 2 {
                    synthesizedPlan = TaxonomyEvolver.synthesizeHeuristic(
                        description: draftDescription.isEmpty ? Self.examplePrompts[0].text : draftDescription
                    )
                }
            }
            if draftDisplayName.isEmpty && social.hasCustomDisplayName {
                draftDisplayName = social.displayName
            }
            if draftDescription.isEmpty && !profileStore.profile.userLifeDescription.isEmpty {
                draftDescription = profileStore.profile.userLifeDescription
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

    private var trimmedName: String {
        draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedDescription: String {
        draftDescription.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedInviteCode: String {
        draftInviteCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // MARK: - Persistence across Screen Recording relaunch

    private func saveDraft(nextStep: Int, plan: TaxonomyEvolver.InitialPlan?) {
        let d = UserDefaults.standard
        d.set(nextStep, forKey: Self.draftStepKey)
        d.set(draftDisplayName, forKey: Self.draftNameKey)
        d.set(draftDescription, forKey: Self.draftDescKey)
        if let plan, let data = try? JSONEncoder().encode(plan) {
            d.set(data, forKey: Self.draftPlanKey)
        }
    }

    private func restoreDraftIfPresent() {
        let d = UserDefaults.standard
        if let name = d.string(forKey: Self.draftNameKey), !name.isEmpty {
            draftDisplayName = name
        }
        if let desc = d.string(forKey: Self.draftDescKey), !desc.isEmpty {
            draftDescription = desc
        }
        if let data = d.data(forKey: Self.draftPlanKey),
           let plan = try? JSONDecoder().decode(TaxonomyEvolver.InitialPlan.self, from: data) {
            synthesizedPlan = plan
        }
        let savedStep = d.integer(forKey: Self.draftStepKey)
        if savedStep > 0 && savedStep < totalSteps && !settings.hasCompletedOnboarding {
            step = savedStep
        }
    }

    private func clearDraft() {
        let d = UserDefaults.standard
        d.removeObject(forKey: Self.draftStepKey)
        d.removeObject(forKey: Self.draftNameKey)
        d.removeObject(forKey: Self.draftDescKey)
        d.removeObject(forKey: Self.draftPlanKey)
    }

    // MARK: - Actions

    private func advanceFromLifeStep() {
        guard !synthesizing else { return }
        synthesizing = true
        let desc = trimmedDescription
        Task { @MainActor in
            let plan = await TaxonomyEvolver.synthesizeInitial(description: desc, grokClient: Coach.client)
            synthesizedPlan = plan
            saveDraft(nextStep: 2, plan: plan)
            synthesizing = false
            withAnimation(.easeInOut(duration: 0.2)) { step = 2 }
        }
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
            let plan = synthesizedPlan ?? TaxonomyEvolver.synthesizeHeuristic(description: trimmedDescription)
            profileStore.finishOnboardingFromPlan(plan, userDescription: trimmedDescription, settings: settings)
            clearDraft()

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

    // MARK: - Chrome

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
                    saveDraft(nextStep: 3, plan: synthesizedPlan)
                    withAnimation(.easeInOut(duration: 0.2)) { step = 3 }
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
                if step == 1 {
                    advanceFromLifeStep()
                } else if step >= totalSteps - 1 {
                    completeOnboarding()
                } else {
                    if step == 2 { saveDraft(nextStep: 3, plan: synthesizedPlan) }
                    withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                }
            } label: {
                let ctaLabel: String = {
                    if synthesizing { return "Personalizing…" }
                    if finishing { return "Opening…" }
                    if step == 0 { return "Get Started" }
                    if step < totalSteps - 1 { return "Continue" }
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
            .disabled(!continueEnabled || synthesizing || finishing || joiningPod)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var continueEnabled: Bool {
        switch step {
        case 1: return !trimmedName.isEmpty
        default: return true
        }
    }

    // MARK: - Step 0: Teach What Focus Actually Does

    private var howFocusWorksPage: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Focus tracks your real work automatically.")
                    .font(.system(size: 26, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("No timers to remember, no manual spreadsheets — just use your Mac normally and Focus builds an honest record of your day.")
                    .font(.system(size: 13.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 14) {
                pillarCard(
                    icon: "sparkles",
                    color: accent,
                    title: "Hands-free tracking from your menu bar",
                    body: "Focus reads what's on your screen locally on your Mac, starts and switches blocks on its own, and stops automatically when you close your lid."
                )
                pillarCard(
                    icon: "flame.fill",
                    color: CategoryGroup.career.color,
                    title: "Honest focus vs. scrolling truth",
                    body: "Measures real unbroken deep stretches, catches you gently when YouTube, Reddit, or X pull you off task, and shows how much work you actually got done."
                )
                pillarCard(
                    icon: "person.2.fill",
                    color: Color.good,
                    title: "Private accountability in Circle",
                    body: "See verified Focus & Deep rings and daily category timelines side by side with brothers or close friends. Screenshots, window titles, and URLs never leave your Mac."
                )
            }

            HStack(spacing: 10) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                Text("Next, tell Focus briefly what your days look like — it will figure out your categories and keep refining them automatically as it watches you work.")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.08)))
        }
    }

    private func pillarCard(icon: String, color: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(color.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14.5, weight: .semibold))
                Text(body)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    // MARK: - Step 1: Natural-Language Life & Work Setup

    private var tellFocusAboutYourLifePage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tell Focus about your work")
                    .font(.system(size: 24, weight: .bold))
                Text("Describe your days, projects, classes, or distractions in plain English. You don't have to design categories — Focus uses this as guidance and adapts as it observes you.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("What should your friends call you?")
                    .font(.system(size: 13, weight: .semibold))
                TextField("e.g. Nils", text: $draftDisplayName)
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
                Text("What do your days look like, and what are you trying to track or avoid?")
                    .font(.system(size: 13, weight: .semibold))

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $draftDescription)
                        .font(.system(size: 13.5))
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(minHeight: 118, maxHeight: 150)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        )
                    if trimmedDescription.isEmpty {
                        Text("e.g. \"I'm a 1st-year grad student doing theoretical chemistry research, taking Quantum Mechanics classes, reading papers, running Python sims, and trying to stop scrolling YouTube and Reddit.\"")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondaryText.opacity(0.65))
                            .padding(.horizontal, 15)
                            .padding(.vertical, 18)
                            .allowsHitTesting(false)
                    }
                }

                HStack(spacing: 6) {
                    Text("Examples:")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                    ForEach(Self.examplePrompts, id: \.label) { ex in
                        Button(ex.label) {
                            draftDescription = ex.text
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(accent.opacity(0.10)))
                        .buttonStyle(.plainHit)
                    }
                }
            }

            Text("Everyday life (Meals, Break, Sleep, Admin, Leisure/scrolling) is tracked automatically — just mention the work that matters to you.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Step 2: Screen Verification & Starter Categories Preview

    private var screenVerificationPage: some View {
        let plan = synthesizedPlan ?? TaxonomyEvolver.synthesizeHeuristic(description: trimmedDescription)
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Turn on on-device verification")
                    .font(.system(size: 24, weight: .bold))
                Text("Focus needs Screen Recording permission once so it can automatically tell deep work from scrolling locally on your Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Focus will start watching for")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("Adapts automatically")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                }

                FlowLayout(spacing: 8) {
                    ForEach(plan.categories) { cat in
                        Text(cat.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(accent.opacity(0.12)))
                    }
                }

                Text(plan.enableCourses
                     ? "Calendar classes & exams enabled too. Focus will refine these categories and learn your tools automatically as you work."
                     : "Focus will refine these categories and learn your apps, papers, and repos automatically as you work.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))

            HStack(spacing: 12) {
                Circle()
                    .fill(screenPermissionGranted ? Color.good : Color.attention)
                    .frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text(screenPermissionGranted ? "Screen Recording granted" : "Screen Recording needed")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text(screenPermissionGranted
                         ? "Automatic on-device tracking is ready."
                         : "macOS asks once in Privacy & Security → Screen Recording.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                if !screenPermissionGranted {
                    HStack(spacing: 8) {
                        if requestedScreenAccess {
                            Button {
                                saveDraft(nextStep: 2, plan: plan)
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
                        }
                        Button {
                            settings.screenWatch = true
                            requestedScreenAccess = true
                            saveDraft(nextStep: 2, plan: plan)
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
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.good)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill((screenPermissionGranted ? Color.good : Color.attention).opacity(0.09))
            )

            if requestedScreenAccess && !screenPermissionGranted {
                Text("Toggle Focus on in Privacy & Security → Screen Recording. If macOS asks to Quit & Reopen (or the dot stays amber), click Relaunch Focus — we'll pick right back up here.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                Text("Private by default: Passwords, Messages, Mail, and private/incognito windows are never captured.")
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
                Text("See verified Focus & Deep rings and daily category timelines side by side with brothers or close friends.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("Have an invite code?")
                    .font(.system(size: 13, weight: .semibold))

                HStack(spacing: 8) {
                    TextField("e.g. BROS-42K", text: $draftInviteCode)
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
                            .foregroundStyle(trimmedInviteCode.isEmpty ? Color.secondaryText : .white)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(trimmedInviteCode.isEmpty ? Color.primary.opacity(0.08) : accent))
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
                    Text("No code yet? Click Start Focusing below — you can create a Pod and share a 1-click link anytime from Circle.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))

            Text("Only your verified focus totals and high-level category blocks are shared — raw screenshots, window titles, and URLs never leave your Mac. You can pause sharing anytime in one click.")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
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
