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
        w.titlebarAppearsTransparent = false
        w.setContentSize(NSSize(width: 680, height: 715))
        w.minSize = NSSize(width: 620, height: 600)
        w.styleMask = [.titled, .closable]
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
    @State private var draftClasses: [String] = ["", ""]
    @State private var selectedWorkPresets: [String] = ["Research", "Coding"]
    @State private var customExtraCategories: [String] = []
    @State private var newCategoryInput: String = ""
    @State private var categoryInputError: String? = nil
    @State private var draftDescription: String = ""
    @State private var synthesizedPlan: TaxonomyEvolver.InitialPlan?
    @State private var draftDailyGoalHours: Int = DeepFocusGuidance.cognitiveCeilingHours
    @State private var draftInviteCode: String = ""
    @State private var screenPermissionGranted = CGPreflightScreenCaptureAccess()
    @State private var requestedScreenAccess = false
    @State private var joiningPod = false
    @State private var joinedPodName: String?
    @State private var joinError: String?
    @State private var finishing = false

    private let accent = CategoryGroup.school.color
    private let totalSteps = 6
    private static let categoriesStep = 3
    private static let screenStep = 4
    private static let circleStep = 5
    private let permissionTimer = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    private static let draftStepKey = "onboarding.draftStep"
    private static let draftNameKey = "onboarding.draftName"
    private static let draftDescKey = "onboarding.draftDescription"
    private static let draftClassesKey = "onboarding.draftClasses"
    private static let draftWorkKey = "onboarding.draftWorkPresets"
    private static let draftCustomWorkKey = "onboarding.draftCustomWork"
    private static let draftPlanKey = "onboarding.draftPlan"
    private static let draftGoalKey = "onboarding.draftDailyGoalHours"

    private static let workPresetChoices: [(name: String, hint: String)] = [
        ("Research", "Papers, simulations, derivations, lab work"),
        ("Coding", "Python, scripts, notebooks, VS Code, terminal"),
        ("Writing", "LaTeX, Overleaf, manuscripts, notes"),
        ("Math", "Proofs, equations, problem sets"),
        ("AI / ML", "ML papers, PyTorch, model training"),
        ("Projects", "Independent projects & building"),
    ]

    private static let builtInLifePreview: [(name: String, clue: String)] = [
        ("Admin", "email & errands"),
        ("Leisure", "news, Facebook, YouTube, scrolling"),
        ("Reading", "books & articles"),
        ("Exercise", "workouts"),
        ("Meals", "food & coffee"),
        ("Sleep", "auto overnight"),
        ("Class", "lectures & seminars"),
        ("Social", "friends & calls"),
        ("Chores", "groceries & laundry"),
        ("Commute", "transit & walks"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)

            ScrollView {
                Group {
                    switch step {
                    case 0: howFocusWorksPage
                    case 1: howItDecidesPage
                    case 2: pomodoroAndToolsPage
                    case Self.categoriesStep: setupCategoriesPage
                    case Self.screenStep: screenVerificationPage
                    default: circleJoinPage
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
            }

            Divider().opacity(0.5)
            footer
        }
        .background(.background)
        .onAppear {
            restoreDraftIfPresent()
            if let initialStep {
                step = max(0, min(totalSteps - 1, initialStep))
                if synthesizedPlan == nil && step >= Self.screenStep {
                    synthesizedPlan = currentPlan
                }
            }
            if draftDisplayName.isEmpty && social.hasCustomDisplayName {
                draftDisplayName = social.displayName
            }
            if let pending = social.pendingInviteCode, !pending.isEmpty {
                draftInviteCode = pending
            }
            screenPermissionGranted = CGPreflightScreenCaptureAccess()
        }
        .onReceive(permissionTimer) { _ in
            if step == Self.screenStep {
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

    private var cleanedClasses: [String] {
        draftClasses
            .map { TaxonomyEvolver.sanitizeCategoryName($0) }
            .filter { !$0.isEmpty }
    }

    private var allExtraFocus: [String] {
        selectedWorkPresets + customExtraCategories
    }

    private var currentPlan: TaxonomyEvolver.InitialPlan {
        TaxonomyEvolver.makeClassAwarePlan(
            classes: cleanedClasses,
            extraFocus: allExtraFocus,
            description: trimmedDescription
        )
    }

    private var previewFocusNames: [String] {
        currentPlan.categories.map(\.name)
    }

    // MARK: - Persistence across Screen Recording relaunch

    private func saveDraft(nextStep: Int, plan: TaxonomyEvolver.InitialPlan?) {
        let d = UserDefaults.standard
        d.set(nextStep, forKey: Self.draftStepKey)
        d.set(draftDisplayName, forKey: Self.draftNameKey)
        d.set(draftDescription, forKey: Self.draftDescKey)
        d.set(draftClasses, forKey: Self.draftClassesKey)
        d.set(selectedWorkPresets, forKey: Self.draftWorkKey)
        d.set(customExtraCategories, forKey: Self.draftCustomWorkKey)
        d.set(draftDailyGoalHours, forKey: Self.draftGoalKey)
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
        if let savedClasses = d.stringArray(forKey: Self.draftClassesKey), !savedClasses.isEmpty {
            draftClasses = savedClasses
        }
        if let savedWork = d.stringArray(forKey: Self.draftWorkKey) {
            selectedWorkPresets = savedWork
        }
        if let savedCustom = d.stringArray(forKey: Self.draftCustomWorkKey) {
            customExtraCategories = savedCustom
        }
        let savedGoal = d.integer(forKey: Self.draftGoalKey)
        if savedGoal >= 1 && savedGoal <= 12 {
            draftDailyGoalHours = savedGoal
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
        d.removeObject(forKey: Self.draftClassesKey)
        d.removeObject(forKey: Self.draftWorkKey)
        d.removeObject(forKey: Self.draftCustomWorkKey)
        d.removeObject(forKey: Self.draftPlanKey)
        d.removeObject(forKey: Self.draftGoalKey)
    }

    // MARK: - Actions

    private func toggleWorkPreset(_ name: String) {
        categoryInputError = nil
        if let idx = selectedWorkPresets.firstIndex(of: name) {
            selectedWorkPresets.remove(at: idx)
        } else {
            if cleanedClasses.count + selectedWorkPresets.count + customExtraCategories.count >= TaxonomyEvolver.maxFocusCategories {
                categoryInputError = "Keep it to \(TaxonomyEvolver.maxFocusCategories) focus categories so your timeline stays clean."
                return
            }
            selectedWorkPresets.append(name)
        }
    }

    private func addCustomCategory() {
        let clean = TaxonomyEvolver.sanitizeCategoryName(newCategoryInput)
        guard !clean.isEmpty else { return }
        if TaxonomyEvolver.reservedLifeNames.contains(clean.lowercased()) {
            categoryInputError = "\(clean) is already built in as an automatic everyday category."
            return
        }
        let existing = cleanedClasses + selectedWorkPresets + customExtraCategories
        if existing.contains(where: { $0.caseInsensitiveCompare(clean) == .orderedSame }) {
            categoryInputError = "\(clean) is already in your list."
            return
        }
        if existing.count >= TaxonomyEvolver.maxFocusCategories {
            categoryInputError = "Keep it to \(TaxonomyEvolver.maxFocusCategories) focus categories — you can add more anytime later."
            return
        }
        customExtraCategories.append(clean)
        newCategoryInput = ""
        categoryInputError = nil
    }

    /// Instant transition — builds the class-aware plan immediately with battle-tested heuristics
    /// and enriches hints/priors silently in the background if Cloud AI is configured.
    private func advanceFromCategoriesStep() {
        let plan = currentPlan
        synthesizedPlan = plan
        saveDraft(nextStep: Self.screenStep, plan: plan)
        withAnimation(.easeInOut(duration: 0.2)) { step = Self.screenStep }

        if let client = Coach.client {
            let desc = plan.personaSummary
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
            var plan = synthesizedPlan ?? currentPlan
            plan.dailyGoalHours = draftDailyGoalHours
            profileStore.finishOnboardingFromPlan(plan, userDescription: trimmedDescription, settings: settings)
            clearDraft()
            social.onOnboardingCompleted()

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
            if step == Self.screenStep && !screenPermissionGranted {
                Button {
                    settings.screenWatch = false
                    saveDraft(nextStep: Self.circleStep, plan: synthesizedPlan)
                    withAnimation(.easeInOut(duration: 0.2)) { step = Self.circleStep }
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
                if step == Self.categoriesStep {
                    advanceFromCategoriesStep()
                } else if step >= totalSteps - 1 {
                    completeOnboarding()
                } else {
                    if step == Self.screenStep { saveDraft(nextStep: Self.circleStep, plan: synthesizedPlan) }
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
        case Self.categoriesStep: return !trimmedName.isEmpty
        default: return true
        }
    }

    // MARK: - Step 0: The Menu Bar & Always-On Tracking

    private var howFocusWorksPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Focus tracks your day from the menu bar.")
                    .font(.system(size: 23, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("You don't have to remember to press Start. Focus watches your Mac locally and tracks what you're working on automatically.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            menuBarPreviewCard

            VStack(alignment: .leading, spacing: 8) {
                pillarCard(
                    icon: "wand.and.stars",
                    color: accent,
                    title: "Always-on tracking — no need to click Start",
                    body: "Open a paper, editor, terminal, or email and Focus automatically starts and switches categories within ~45 seconds. News, Facebook, Reddit, and unrelated YouTube log as Leisure."
                )
                pillarCard(
                    icon: "hand.tap.fill",
                    color: CategoryGroup.career.color,
                    title: "When DO you click the menu bar?",
                    body: "Click the dot & clock at the top of your screen to start immediately for off-screen work (paper, whiteboard, iPad), take a Break, run a Pomodoro, or click + Add rule if a label is wrong."
                )
                pillarCard(
                    icon: "figure.walk.arrival",
                    color: CategoryGroup.wellbeing.color,
                    title: "Away from your Mac & overnight Sleep",
                    body: "Overnight Sleep logs automatically. When you come back from the gym, lunch, or a lecture, a corner card asks what you were doing — just type one sentence or tap a chip."
                )
            }
        }
    }

    // MARK: - Step 1: How Focus Decides

    private var howItDecidesPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("How Focus figures out what you're doing.")
                    .font(.system(size: 23, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("No timers to babysit: a small pipeline on your Mac reads the window in front, decides, and only switches when it's sure.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            pipelinePreview

            VStack(alignment: .leading, spacing: 8) {
                pillarCard(
                    icon: "text.viewfinder",
                    color: accent,
                    title: "It reads the screen, on your Mac",
                    body: "Every 15 seconds and on every app switch it grabs the front window and reads its text with on-device OCR. Your own past answers win first, then site/app rules, then Apple's on-device model; a cloud check (Grok) only weighs in on genuinely ambiguous windows. Messages, Mail and Passwords are never captured."
                )
                pillarCard(
                    icon: "arrow.triangle.swap",
                    color: CategoryGroup.career.color,
                    title: "Persistence: it doesn't flip on a glance",
                    body: "A switch needs ~45 s where 80% of readings agree, and leaving focus for Leisure waits 3 minutes, so checking a text doesn't split your block. When it does switch, it backdates to when you actually started, says so in a corner pill with a soft chime, and offers Undo or Wrong?."
                )
                pillarCard(
                    icon: "exclamationmark.bubble",
                    color: Color.attention,
                    title: "It tells you when you drift",
                    body: "During focus, if news, Facebook, YouTube or a feed stays in front for ~20 s, a card says how long you'd focused and how much news you've read today, with Back to it, Take a break, or This is focus."
                )
                pillarCard(
                    icon: "brain",
                    color: CategoryGroup.learning.color,
                    title: "It learns from every correction",
                    body: "Undo, Wrong?, or a typed rule (\"arXiv is Research\") teaches that exact window, so the same mistake doesn't happen twice. The menu bar always shows what it thinks you're doing right now."
                )
            }
        }
    }

    private var pipelinePreview: some View {
        let steps: [(String, String)] = [
            ("macwindow", "Window in front"),
            ("text.viewfinder", "Reads text"),
            ("brain", "Your labels + model"),
            ("checkmark.seal", "45 s agreement"),
            ("arrow.triangle.swap", "Switch + Undo"),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                    VStack(spacing: 4) {
                        Image(systemName: s.0)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(accent.opacity(0.13)))
                        Text(s.1)
                            .font(.system(size: 10.5, weight: .medium))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity)
                    if i < steps.count - 1 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.secondaryText.opacity(0.6))
                    }
                }
            }
            HStack(spacing: 8) {
                Circle().fill(accent).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Coding → Quantum Mechanics")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Since 2:14 PM · Griffiths ch. 4, hydrogen atom PDF")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                Text("Undo")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9).frame(height: 22)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
            }
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().fill(Color.primary.opacity(0.05)))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(accent.opacity(0.06)))
    }

    // MARK: - Step 2: Pomodoro & Built-In Tools

    private var pomodoroAndToolsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Pomodoro timers & built-in focus tools.")
                    .font(.system(size: 23, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("Everything runs on top of your automatic timeline — use Pomodoro whenever you want structured work blocks with scheduled breaks.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            pomodoroPreviewCard

            VStack(alignment: .leading, spacing: 8) {
                pillarCard(
                    icon: "timer",
                    color: accent,
                    title: "Commit to a focus block anytime",
                    body: "Click Pomodoro in the menu bar or sidebar to pick a category, Focus total (e.g. 1h), and Break every (e.g. 30m with 5m breaks). Calm corner cards nudge you for breaks and when it's time to jump back in."
                )
                pillarCard(
                    icon: "square.and.pencil",
                    color: CategoryGroup.learning.color,
                    title: "Notes & Reading List in the main window",
                    body: "Dump stray thoughts into Notes instead of opening distracting tabs, and save articles, arXiv papers, or PDFs into Reading List for distraction-free reading."
                )
                pillarCard(
                    icon: "hand.raised.fill",
                    color: CategoryGroup.career.color,
                    title: "Site Blocker, Insights & Review day",
                    body: "Block Facebook or news during focus in Settings → Tools, see unbroken focus stretches & AI usage in Insights, and tap Review day at night to fix gaps."
                )
            }
        }
    }

    private var pomodoroPreviewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: "timer")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(accent)
                Text("1h Research")
                    .font(.system(size: 13.5, weight: .semibold))
                Text("· 16:00 left until 5m break")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Text("Round 1/2")
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(accent.opacity(0.14)))
            }

            HStack(spacing: 5) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.09))
                        Capsule().fill(accent).frame(width: geo.size.width * 0.47)
                    }
                }
                .frame(height: 6)
                Circle().fill(Color.primary.opacity(0.22)).frame(width: 6, height: 6)
                Capsule().fill(Color.primary.opacity(0.09)).frame(height: 6)
            }

            HStack(spacing: 6) {
                Text("14m of 1h done · 30m work / 5m break")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Text("+5m")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                HStack(spacing: 4) {
                    Circle().fill(TimerView.breakBlue).frame(width: 6, height: 6)
                    Text("Break now")
                }
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 9).padding(.vertical, 3)
                .background(Capsule().fill(TimerView.breakBlue.opacity(0.18)))
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(accent.opacity(0.075))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(accent.opacity(0.18), lineWidth: 1))
        )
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

            Text("Look at the top of your Mac once you finish setup — Focus runs from your menu bar so you don't even have to keep this window open.")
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
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    // MARK: - Step 1: Classes & Categories Setup (Zero Mode Confusion)

    private var setupCategoriesPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Set up your categories")
                    .font(.system(size: 22, weight: .bold))
                Text("Tell Focus what classes you're taking and what counts as focus work. Everyday life categories are already built in.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Text("Your name")
                    .font(.system(size: 12.5, weight: .semibold))
                TextField("e.g. Nils", text: $draftDisplayName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(trimmedName.isEmpty ? accent.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 1)
                    )
            }

            // Classes section (dynamic, never hardwired)
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("What classes are you taking right now?")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Optional")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                    Spacer()
                    if draftClasses.count < 4 {
                        Button {
                            draftClasses.append("")
                        } label: {
                            Label("Add class", systemImage: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(accent)
                        }
                        .buttonStyle(.plainHit)
                    }
                }

                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 7) {
                    ForEach(draftClasses.indices, id: \.self) { idx in
                        HStack(spacing: 6) {
                            TextField(
                                idx == 0 ? "Class 1 (e.g. Quantum Mechanics)"
                                    : idx == 1 ? "Class 2 (e.g. Statistical Mechanics)"
                                    : "Class \(idx + 1)",
                                text: $draftClasses[idx]
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.06)))

                            if draftClasses.count > 2 {
                                Button {
                                    draftClasses.remove(at: idx)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.secondaryText)
                                }
                                .buttonStyle(.plainHit)
                                .help("Remove class row")
                            }
                        }
                    }
                }

                Text("Each class becomes its own focus category so Focus separates studying for each class.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))

            // Core focus work presets + custom add
            VStack(alignment: .leading, spacing: 8) {
                Text("What else counts as focus work?")
                    .font(.system(size: 12.5, weight: .semibold))

                FlowLayout(spacing: 6) {
                    ForEach(Self.workPresetChoices, id: \.name) { choice in
                        let on = selectedWorkPresets.contains(choice.name)
                        Button {
                            toggleWorkPreset(choice.name)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(choice.name)
                                    .font(.system(size: 12, weight: on ? .semibold : .medium))
                            }
                            .foregroundStyle(on ? accent : Color.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(on ? accent.opacity(0.14) : Color.primary.opacity(0.06))
                                    .overlay(Capsule().strokeBorder(on ? accent.opacity(0.45) : .clear, lineWidth: 1))
                            )
                        }
                        .buttonStyle(.plainHit)
                        .help(choice.hint)
                    }

                    ForEach(customExtraCategories, id: \.self) { cat in
                        HStack(spacing: 5) {
                            Text(cat)
                                .font(.system(size: 12, weight: .semibold))
                            Button {
                                customExtraCategories.removeAll { $0 == cat }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plainHit)
                            .help("Remove \(cat)")
                        }
                        .foregroundStyle(accent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(accent.opacity(0.14)))
                    }
                }

                HStack(spacing: 8) {
                    TextField("Add another category (e.g. Lab, Thesis)…", text: $newCategoryInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                        .onSubmit { addCustomCategory() }

                    Button("Add") { addCustomCategory() }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(newCategoryInput.trimmingCharacters(in: .whitespaces).isEmpty ? Color.secondaryText : accent)
                        .padding(.horizontal, 11)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                        .buttonStyle(.plainHit)
                        .disabled(newCategoryInput.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let err = categoryInputError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.attention)
                }
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))

            // Built-in everyday categories (transparent so no guide is needed)
            VStack(alignment: .leading, spacing: 5) {
                Text("Already built in — no setup needed")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                FlowLayout(spacing: 5) {
                    ForEach(Self.builtInLifePreview, id: \.name) { item in
                        HStack(spacing: 3) {
                            Text(item.name)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.primary.opacity(0.85))
                            Text("· \(item.clue)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.secondaryText)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.03)))
        }
    }

    // MARK: - Step 2: Screen Verification & Starter Categories Preview

    private var screenVerificationPage: some View {
        let plan = synthesizedPlan ?? currentPlan
        return VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Turn on automatic screen tracking")
                    .font(.system(size: 24, weight: .bold))
                Text("Focus needs Screen Recording permission once so it can recognize your classes, research, email, and news/scrolling locally on your Mac.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(accent)
                    Text("Your focus categories")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Text("Edit anytime")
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

                Text("Plus built-in Admin (email), Leisure (news, Facebook, YouTube, scrolling), Reading, Exercise, Meals, Class, and automatic overnight Sleep.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Divider().opacity(0.45)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Daily focus goal")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(DeepFocusGuidance.shortNote)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 10)
                    HStack(spacing: 6) {
                        Button {
                            if draftDailyGoalHours > 1 { draftDailyGoalHours -= 1 }
                        } label: {
                            Image(systemName: "minus")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plainHit)
                        .disabled(draftDailyGoalHours <= 1)

                        Text("\(draftDailyGoalHours)h")
                            .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(minWidth: 26, alignment: .center)

                        Button {
                            if draftDailyGoalHours < 12 { draftDailyGoalHours += 1 }
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plainHit)
                        .disabled(draftDailyGoalHours >= 12)
                    }
                }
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
                                saveDraft(nextStep: Self.screenStep, plan: plan)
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
                            saveDraft(nextStep: Self.screenStep, plan: plan)
                            _ = CGRequestScreenCaptureAccess()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                                NSWorkspace.shared.open(url)
                            }
                        } label: {
                            Text(requestedScreenAccess ? "Open Settings" : "Enable tracking")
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

            ChromeExtensionSetupView(compact: true)
                .padding(13)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.04)))

            HStack(spacing: 8) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondaryText)
                Text("Private by default: Passwords, Messages, Apple Mail contents, and Incognito windows are never captured.")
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
