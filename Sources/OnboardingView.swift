import SwiftUI
import AppKit
import FocusCore

// MARK: - Window controller

class OnboardingWindowController: ObservableObject {
    private var window: NSWindow?

    func open(settings: AppSettings, onFinish: (() -> Void)? = nil) {
        if let w = window {
            w.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = OnboardingView(settings: settings) { [weak self] in
            self?.window?.close()
            self?.window = nil
            onFinish?()
        }
        let vc = NSHostingController(rootView: view)
        let w = NSWindow(contentViewController: vc)
        w.title = "Welcome to Focus"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.setContentSize(NSSize(width: 640, height: 580))
        w.minSize = NSSize(width: 560, height: 520)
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
    let onFinish: () -> Void

    @State private var step = 0
    @State private var selectedPreset: WorkflowPreset = .general
    @State private var draftCategories: [String] = []
    @State private var newCategory = ""
    @State private var draftGoal: Int = 4
    @State private var draftDeepTarget: Int = 45
    @State private var draftDisplayName: String = ""
    @State private var draftInviteCode: String = ""
    @State private var finishedExplicitly = false

    private let accent = CategoryGroup.school.color
    private let totalSteps = 4

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)

            ScrollView {
                Group {
                    switch step {
                    case 0: presetPage
                    case 1: categoriesAndGoalPage
                    case 2: trackingPrivacyPage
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
            selectedPreset = profileStore.profile.preset == .custom ? .general : profileStore.profile.preset
            loadPresetDraft(selectedPreset)
            if settings.dailyGoal > 0 { draftGoal = settings.dailyGoal }
            draftDeepTarget = profileStore.profile.deepStretchTargetMinutes
            draftDisplayName = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        }
        .onDisappear {
            if !finishedExplicitly && !settings.hasCompletedOnboarding {
                applyAndFinish()
            }
        }
    }

    private func loadPresetDraft(_ preset: WorkflowPreset) {
        let p = WorkspaceProfile.forPreset(preset)
        draftCategories = p.focusTagNames
        draftGoal = p.defaultDailyGoalHours
        draftDeepTarget = p.deepStretchTargetMinutes
    }

    private func applyAndFinish() {
        finishedExplicitly = true
        profileStore.finishOnboarding(
            preset: selectedPreset,
            customFocusCategories: draftCategories,
            dailyGoalHours: draftGoal,
            settings: settings
        )
        profileStore.setDeepStretchTarget(draftDeepTarget)
        let name = draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty {
            SocialStore.shared.updateDisplayName(name)
        }
        let code = draftInviteCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !code.isEmpty {
            Task { await SocialStore.shared.joinPod(inviteCode: code) }
        }
        onFinish()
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
            Button {
                if step >= totalSteps - 1 {
                    applyAndFinish()
                } else {
                    withAnimation(.easeInOut(duration: 0.2)) { step += 1 }
                }
            } label: {
                Text(step >= totalSteps - 1 ? "Open Focus" : "Continue")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(continueEnabled ? accent : Color.secondary.opacity(0.3)))
            }
            .buttonStyle(.plainHit)
            .disabled(!continueEnabled)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
    }

    private var continueEnabled: Bool {
        step == 1 ? !draftCategories.isEmpty : true
    }

    // MARK: - Step 0: Workflow Preset

    private var presetPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Choose how you work")
                    .font(.system(size: 26, weight: .bold))
                Text("Focus tailors your categories, sidebar tools, and screen tracking to your workflow. You can change any of this later.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(WorkflowPreset.onboardingChoices) { preset in
                    let isSelected = selectedPreset == preset
                    Button {
                        selectedPreset = preset
                        loadPresetDraft(preset)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: preset.symbol)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(isSelected ? accent : Color.secondaryText)
                                Text(preset.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color.primary)
                                Spacer(minLength: 0)
                                if isSelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(accent)
                                }
                            }
                            Text(preset.subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondaryText)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(isSelected ? accent.opacity(0.10) : Color.primary.opacity(0.04))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(isSelected ? accent.opacity(0.55) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(.plainHit)
                }
            }
        }
    }

    // MARK: - Step 1: Categories & Goal

    private var categoriesAndGoalPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your focus categories & daily target")
                    .font(.system(size: 24, weight: .bold))
                Text("Keep 3 to 6 core work categories. Life categories like Break, Meals, Admin, and Leisure are included automatically.")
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

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Daily focus goal")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Fills your Focus ring in Today and Circle")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    Stepper(value: $draftGoal, in: 1...12) {
                        Text("\(draftGoal)h / day")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .frame(minWidth: 72, alignment: .trailing)
                    }
                }

                Divider().opacity(0.4)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Unbroken deep-stretch target")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Continuous focus without switching to Messages or feeds")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    Stepper(value: $draftDeepTarget, in: 20...120, step: 5) {
                        Text("\(draftDeepTarget)m")
                            .font(.system(size: 15, weight: .semibold).monospacedDigit())
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    // MARK: - Step 2: Standalone App & Privacy

    private var trackingPrivacyPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Verified focus, private on your Mac")
                    .font(.system(size: 24, weight: .bold))
                Text("Focus is a standalone macOS app with a lightweight menu-bar remote for quick starts and live stretches.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 14) {
                featureRow(
                    icon: "macwindow",
                    color: accent,
                    title: "Standalone workspace + menu-bar remote",
                    body: "Plan your day, inspect your 24-hour calendar, and lock in with your Circle in the main window. The menu bar stays out of your way until you glance up."
                )
                featureRow(
                    icon: "checkmark.shield.fill",
                    color: Color.good,
                    title: "On-device verification",
                    body: "Automatic screen tracking verifies real focus and detects distractions locally. Raw screenshots, titles, and notes never leave your Mac."
                )
                featureRow(
                    icon: "moon.zzz.fill",
                    color: CategoryGroup.learning.color,
                    title: "Auto-stops when you walk away",
                    body: "Close your lid or lock your screen and Focus stops automatically so nobody's timer runs overnight."
                )
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))

            HStack {
                Toggle("Enable automatic screen verification", isOn: $settings.screenWatch)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: - Step 3: Circle Setup

    private var circleJoinPage: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Focus together in Circle")
                    .font(.system(size: 24, weight: .bold))
                Text("Share verified Focus and Deep rings with brothers or close friends—never raw screen content. You can skip this and set up a Pod anytime.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your display name in Circle")
                        .font(.system(size: 13, weight: .semibold))
                    TextField("e.g. Alex", text: $draftDisplayName)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Have a Pod invite code? (Optional)")
                        .font(.system(size: 13, weight: .semibold))
                    TextField("e.g. BROS-42K", text: $draftInviteCode)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, design: .monospaced))
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.04)))

            Text("While you are focusing, cheers and overtakes queue silently in your Reward Mailbox and open only when your block ends.")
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
