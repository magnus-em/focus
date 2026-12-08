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
    @State private var useSimpleFocus = true
    @State private var draftCategories: [String] = []
    @State private var didManuallyEditCategories = false
    @State private var newCategoryInput: String = ""
    @State private var categoryInputError: String? = nil
    @State private var synthesizedPlan: TaxonomyEvolver.InitialPlan?
    @State private var suggestingWithAI = false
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
    private static let draftSimpleKey = "onboarding.draftSimpleFocus"
    private static let draftCatsKey = "onboarding.draftCategories"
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
            if draftCategories.isEmpty {
                if let plan = synthesizedPlan {
                    draftCategories = plan.categories.map(\.name)
                } else {
                    draftCategories = TaxonomyEvolver.synthesizeHeuristic(description: draftDescription).categories.map(\.name)
                }
            }
            if let pending = social.pendingInviteCode, !pending.isEmpty {
                draftInviteCode = pending
            }
            screenPermissionGranted = CGPreflightScreenCaptureAccess()
        }
        .onChange(of: draftDescription) { _, newValue in
            if !didManuallyEditCategories {
                draftCategories = TaxonomyEvolver.synthesizeHeuristic(description: newValue).categories.map(\.name)
            }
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
        d.set(useSimpleFocus, forKey: Self.draftSimpleKey)
        d.set(draftCategories, forKey: Self.draftCatsKey)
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
        if d.object(forKey: Self.draftSimpleKey) != nil {
            useSimpleFocus = d.bool(forKey: Self.draftSimpleKey)
        }
        if let savedCats = d.stringArray(forKey: Self.draftCatsKey), !savedCats.isEmpty {
            draftCategories = savedCats
            didManuallyEditCategories = true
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
        d.removeObject(forKey: Self.draftSimpleKey)
        d.removeObject(forKey: Self.draftCatsKey)
        d.removeObject(forKey: Self.draftPlanKey)
    }

    // MARK: - Actions

    private func addCustomCategory() {
        let clean = TaxonomyEvolver.sanitizeCategoryName(newCategoryInput)
        guard !clean.isEmpty else { return }
        if TaxonomyEvolver.reservedLifeNames.contains(clean.lowercased()) {
            categoryInputError = "\(clean) is already tracked automatically as an everyday life category."
            return
        }
        if draftCategories.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            categoryInputError = "\(clean) is already in your list."
            return
        }
        if draftCategories.count >= TaxonomyEvolver.maxFocusCategories {
            categoryInputError = "Keep it to \(TaxonomyEvolver.maxFocusCategories) core categories — Focus can refine them as you work."
            return
        }
        draftCategories.append(clean)
        didManuallyEditCategories = true
        newCategoryInput = ""
        categoryInputError = nil
    }

    private func removeCategory(_ name: String) {
        guard draftCategories.count > TaxonomyEvolver.minFocusCategories else {
            categoryInputError = "Keep at least \(TaxonomyEvolver.minFocusCategories) categories so Focus can separate your work."
            return
        }
        draftCategories.removeAll { $0 == name }
        didManuallyEditCategories = true
        categoryInputError = nil
    }

    private func suggestCategoriesWithAI() {
        guard !suggestingWithAI, let client = Coach.client else { return }
        let desc = trimmedDescription
        guard desc.count >= 10 else { return }
        suggestingWithAI = true
        categoryInputError = nil
        Task { @MainActor in
            let plan = await TaxonomyEvolver.synthesizeInitial(description: desc, grokClient: client)
            synthesizedPlan = plan
            draftCategories = plan.categories.map(\.name)
            didManuallyEditCategories = false
            suggestingWithAI = false
        }
    }

    /// Instant step transition — builds the plan immediately from the user's chosen categories
    /// and enriches classifier hints/appPriors silently in the background if Grok is enabled.
    private func advanceFromLifeStep() {
        let desc = trimmedDescription
        if useSimpleFocus {
            synthesizedPlan = nil
            saveDraft(nextStep: 2, plan: nil)
            withAnimation(.easeInOut(duration: 0.2)) { step = 2 }
            return
        }
        let plan = TaxonomyEvolver.makeCustomPlan(categoryNames: draftCategories, description: desc)
        synthesizedPlan = plan
        saveDraft(nextStep: 2, plan: plan)
        withAnimation(.easeInOut(duration: 0.2)) { step = 2 }

        if let client = Coach.client, !desc.isEmpty {
            Task { @MainActor in
                if let enriched = await TaxonomyEvolver.enrichCustomCategories(plan: plan, description: desc, grokClient: client) {
                    synthesizedPlan = enriched
                    if settings.hasCompletedOnboarding {
                        profileStore.applyEnrichedHints(from: enriched)
                    } else {
                        saveDraft(nextStep: step, plan: enriched)
                    }
                }
            }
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
            if useSimpleFocus {
                profileStore.finishOnboardingSimpleFocus(userDescription: trimmedDescription, settings: settings)
            } else {
                let plan = synthesizedPlan ?? TaxonomyEvolver.makeCustomPlan(categoryNames: draftCategories, description: trimmedDescription)
                profileStore.finishOnboardingFromPlan(plan, userDescription: trimmedDescription, settings: settings)
            }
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
            .disabled(!continueEnabled || finishing || joiningPod)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var continueEnabled: Bool {
        switch step {
        case 1: return !trimmedName.isEmpty && draftCategories.count >= TaxonomyEvolver.minFocusCategories
        default: return true
        }
    }

    // MARK: - Step 0: Teach What Focus Actually Does & Where It Lives

    private var howFocusWorksPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Focus tracks everything you do — automatically.")
                    .font(.system(size: 25, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("No timers to remember and no manual logging. Just work on your Mac normally while Focus builds an honest record of your day from your menu bar.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            menuBarPreviewCard

            VStack(alignment: .leading, spacing: 10) {
                pillarCard(
                    icon: "menubar.rectangle",
                    color: accent,
                    title: "Runs quietly from your menu bar",
                    body: "Focus reads what's on your screen locally, starts and switches blocks automatically, and pauses when you step away. Click the menu bar anytime to switch activity in 1 click."
                )
                pillarCard(
                    icon: "flame.fill",
                    color: CategoryGroup.career.color,
                    title: "Sees how long you can actually stay focused",
                    body: "Measures your longest unbroken stretches without distractions, catches you gently when YouTube, Reddit, or X pull you off task, and shows your real deep work vs. scrolling."
                )
                pillarCard(
                    icon: "wand.and.stars",
                    color: CategoryGroup.learning.color,
                    title: "Learns your workflow & adapts categories",
                    body: "At the end of each day, review your timeline and see whether you need new categories — Focus also refines them automatically as it watches your real apps, papers, and code."
                )
                pillarCard(
                    icon: "person.2.fill",
                    color: Color.good,
                    title: "Private accountability in Circle",
                    body: "Share only verified focus rings and your category timeline with friends. Raw screenshots, window titles, and URLs never leave your Mac."
                )
            }
        }
    }

    private var menuBarPreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Circle().fill(Color.primary.opacity(0.18)).frame(width: 7, height: 7)
                    Circle().fill(Color.primary.opacity(0.18)).frame(width: 7, height: 7)
                    Circle().fill(Color.primary.opacity(0.18)).frame(width: 7, height: 7)
                }
                Spacer()
                HStack(spacing: 7) {
                    Circle().fill(accent).frame(width: 7, height: 7)
                    Text("Research")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("34:12")
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("·")
                        .foregroundStyle(Color.secondaryText)
                    Label("34m", systemImage: "flame.fill")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color.orange)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(accent.opacity(0.14))
                        .overlay(Capsule().strokeBorder(accent.opacity(0.45), lineWidth: 1))
                )
                Image(systemName: "wifi")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                Text("2:15 PM")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))

            Text("Look at the top of your screen once you start — Focus lives in your menu bar so you don't even have to keep this window open.")
                .font(.system(size: 11.5))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent.opacity(0.06)))
    }

    private func pillarCard(icon: String, color: Color, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(color.opacity(0.14))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                Text(body)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    // MARK: - Step 1: Natural-Language Life & Custom Categories Setup

    private var tellFocusAboutYourLifePage: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tell Focus about your work")
                    .font(.system(size: 24, weight: .bold))
                Text("Describe your days in plain English, or type the exact categories you want to track. Focus adapts as it watches you work.")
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
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(trimmedName.isEmpty ? accent.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("What do your days look like, and what are you trying to track or avoid?")
                    .font(.system(size: 13, weight: .semibold))

                ZStack(alignment: .topLeading) {
                    TextEditor(text: $draftDescription)
                        .font(.system(size: 13))
                        .scrollContentBackground(.hidden)
                        .padding(9)
                        .frame(minHeight: 84, maxHeight: 112)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.05)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                        )
                    if trimmedDescription.isEmpty {
                        Text("e.g. \"1st-year theoretical chemistry PhD student taking quantum mechanics classes, running Python simulations, reading papers, and trying to stop scrolling YouTube and Reddit.\"")
                            .font(.system(size: 12.5))
                            .foregroundStyle(Color.secondaryText.opacity(0.65))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }

                HStack(spacing: 6) {
                    Text("Examples:")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                    ForEach(Self.examplePrompts, id: \.label) { ex in
                        Button(ex.label) {
                            didManuallyEditCategories = false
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

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("How should Focus organize your timeline?")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                }

                HStack(spacing: 8) {
                    modeChoiceButton(
                        selected: useSimpleFocus,
                        title: "Simple: Focus vs. Distractions",
                        subtitle: "Recommended · no categories to maintain; Focus pieces together what you worked on automatically."
                    ) {
                        useSimpleFocus = true
                    }
                    modeChoiceButton(
                        selected: !useSimpleFocus,
                        title: "Custom categories",
                        subtitle: "Track separate colored buckets on your timeline & Circle."
                    ) {
                        useSimpleFocus = false
                    }
                }

                if !useSimpleFocus {
                    HStack {
                        Text("Categories Focus will track")
                            .font(.system(size: 12.5, weight: .semibold))
                        Spacer()
                        if Coach.client != nil && trimmedDescription.count >= 10 {
                            Button {
                                suggestCategoriesWithAI()
                            } label: {
                                HStack(spacing: 5) {
                                    if suggestingWithAI {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Image(systemName: "sparkles").font(.system(size: 10.5, weight: .semibold))
                                    }
                                    Text(suggestingWithAI ? "Suggesting…" : "Suggest from description")
                                        .font(.system(size: 11, weight: .medium))
                                }
                                .foregroundStyle(accent)
                            }
                            .buttonStyle(.plainHit)
                            .disabled(suggestingWithAI)
                        }
                    }

                    FlowLayout(spacing: 7) {
                        ForEach(draftCategories, id: \.self) { cat in
                            HStack(spacing: 5) {
                                Text(cat)
                                    .font(.system(size: 12.5, weight: .semibold))
                                if draftCategories.count > TaxonomyEvolver.minFocusCategories {
                                    Button {
                                        removeCategory(cat)
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(accent.opacity(0.75))
                                    }
                                    .buttonStyle(.plainHit)
                                    .help("Remove \(cat)")
                                }
                            }
                            .foregroundStyle(accent)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(accent.opacity(0.12)))
                        }
                    }

                    if draftCategories.count < TaxonomyEvolver.maxFocusCategories {
                        HStack(spacing: 8) {
                        TextField("Add your own category (e.g. Lab, Psets, Writing)…", text: $newCategoryInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
                            .onSubmit { addCustomCategory() }

                        Button("Add") {
                            addCustomCategory()
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(newCategoryInput.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondaryText : accent)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.07)))
                        .buttonStyle(.plainHit)
                        .disabled(newCategoryInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    }
                }

                if !useSimpleFocus, let err = categoryInputError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.attention)
                }

                Text(useSimpleFocus
                     ? "Focus tracks your focused work vs. distractions (news, aimless email, social feeds, unrelated YouTube) and automatically lists the papers, repos, and apps you actually worked on. You can add custom categories or rules anytime after setup."
                     : "These categories are what appear on your daily timeline — and what gets shared with friends in Circle. You can add, rename, merge, or switch to Simple Focus anytime after setup.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    private func modeChoiceButton(selected: Bool, title: String, subtitle: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(selected ? accent : Color.secondaryText)
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                }
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(selected ? accent.opacity(0.10) : Color.primary.opacity(0.04))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(selected ? accent.opacity(0.5) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plainHit)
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
                    Text(useSimpleFocus ? "Simple Focus tracking ready" : "Focus will start watching for")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("Change anytime")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                }

                if useSimpleFocus {
                    HStack(spacing: 8) {
                        Text("Focus")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(accent)
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(Capsule().fill(accent.opacity(0.12)))
                        Text("vs. News, Email, Social & Unrelated YouTube")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                    }
                } else {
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
                }

                Text(useSimpleFocus
                     ? "Focus will automatically piece together the papers, repos, and apps you actually worked on — and nudge you honestly if you drift into news, aimless email, or unrelated YouTube."
                     : (plan.enableCourses
                        ? "Calendar classes & exams enabled too. Focus will refine these categories and learn your tools automatically as you work."
                        : "Focus will refine these categories and learn your apps, papers, and repos automatically as you work."))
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
