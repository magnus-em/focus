import SwiftUI
import FocusCore

/// Extensible post-onboarding customization sheet:
/// 1. Categories — switch between Simple Focus ("Focus vs. Distractions") and custom categories,
///    add, rename, merge, delete, and edit plain-English AI guidance anytime.
/// 2. Rules — add/remove Personal Rules ("Always Focus" / "Always Distraction" / "Ignore")
///    and view/sync OTA remote update rules pushed from Focus's backend.
/// 3. Report issue — 1-click privacy-safe diagnostic report upload so bugs/mislabels can be fixed remotely.
struct CategoryRulesSheet: View {
    enum Tab: String, CaseIterable, Identifiable {
        case categories = "Categories"
        case rules = "Tracking Rules"
        case diagnostics = "Report Issue"
        var id: String { rawValue }
    }

    @ObservedObject var settings: AppSettings
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared
    @ObservedObject private var rulesStore = TrackingRulesStore.shared
    @ObservedObject private var evolution = TaxonomyEvolutionStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Tab
    @State private var newCatName = ""
    @State private var newCatHint = ""
    @State private var editingCategory: String?
    @State private var draftRename = ""
    @State private var draftHint = ""
    @State private var confirmSimpleMode = false

    // New rule form
    @State private var ruleKind: TrackingRule.MatchKind = .domain
    @State private var rulePattern = ""
    @State private var ruleActionChoice = "focus"
    @State private var ruleFocusCategory = ""
    @State private var ruleDistractionLabel = ""

    // Diagnostics form
    @State private var diagNote = ""
    @State private var diagIncludeTitles = true

    init(settings: AppSettings, initialTab: Tab = .categories) {
        self.settings = settings
        _selectedTab = State(initialValue: initialTab)
    }

    private var focusCategories: [String] {
        settings.tags.filter { !FocusCategories.isLife($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Categories, Classes & Rules")
                        .font(.system(size: 16, weight: .bold))
                    Text("Add classes, rename or merge categories, or teach Focus in plain English — changes take effect right away.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 10)

            Picker("", selection: $selectedTab) {
                ForEach(Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .categories: categoriesTab
                    case .rules: rulesTab
                    case .diagnostics: diagnosticsTab
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 580, height: 560)
        .onAppear {
            if ruleFocusCategory.isEmpty {
                ruleFocusCategory = focusCategories.first ?? "Focus"
            }
        }
    }

    // MARK: - Categories Tab

    private var categoriesTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Focus categories & classes")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)

                ForEach(focusCategories, id: \.self) { cat in
                    categoryRow(cat)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Add a class or focus category")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                HStack(spacing: 8) {
                    TextField("Name (e.g. Quantum Mechanics, Stat Mech, Research)", text: $newCatName)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12.5))
                        .onSubmit { addCategory() }
                    Button("Add") { addCategory() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(newCatName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                TextField("Optional AI hint (e.g. Sakurai textbook, bCourses, Overleaf derivations)", text: $newCatHint)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .onSubmit { addCategory() }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))

            VStack(alignment: .leading, spacing: 6) {
                Text("Built-in everyday categories (automatic)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                Text("Admin = email & errands · Leisure = news, Facebook, YouTube & scrolling · Reading = books & long-form articles · Exercise, Meals, Class, Social, Chores, Commute (1-sentence away prompt) · Sleep = logged automatically overnight.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.03)))

            if !profileStore.isLegacyPersonalInstall && !profileStore.profile.isSimpleFocusMode {
                HStack(alignment: .center, spacing: 12) {
                    Text("Prefer just one single Focus bucket instead of separate categories?")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Color.secondaryText)
                    Spacer(minLength: 8)
                    Button("Simple Focus only") { confirmSimpleMode = true }
                        .controlSize(.small)
                }
                .padding(.top, 2)
                .confirmationDialog("Switch to Simple Focus only?", isPresented: $confirmSimpleMode) {
                    Button("Use single Focus category") {
                        profileStore.switchToSimpleFocus(settings: settings)
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("Past sessions keep their labels. Focus will track Focus vs. Distractions and group what you worked on automatically.")
                }
            }
        }
    }

    private func categoryRow(_ cat: String) -> some View {
        let def = profileStore.profile.definition(for: cat)
        let isEditing = editingCategory == cat
        let otherFocus = focusCategories.filter { $0 != cat }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(categoryColor(cat)).frame(width: 9, height: 9)
                Text(cat).font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button(isEditing ? "Cancel" : "Edit") {
                    if isEditing {
                        editingCategory = nil
                    } else {
                        editingCategory = cat
                        draftRename = cat
                        draftHint = def?.classifierHint ?? ""
                    }
                }
                .controlSize(.small)
                if !otherFocus.isEmpty && !profileStore.isLegacyPersonalInstall {
                    Menu("Merge") {
                        ForEach(otherFocus, id: \.self) { target in
                            Button("Merge into \(target)") {
                                profileStore.mergeCategory(cat, into: target, settings: settings)
                            }
                        }
                    }
                    .controlSize(.small)
                    .fixedSize()
                }
                if focusCategories.count > 1 {
                    Button(role: .destructive) {
                        profileStore.removeCategory(cat, settings: settings)
                    } label: {
                        Image(systemName: "trash").font(.system(size: 11))
                    }
                    .buttonStyle(.borderless)
                    .help("Remove \(cat)")
                }
            }
            if isEditing {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Category name", text: $draftRename)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                    TextField("Plain-English guidance for AI & screen tracking", text: $draftHint, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11.5))
                        .lineLimit(2...4)
                    HStack {
                        Spacer()
                        Button("Save changes") {
                            let renamed = draftRename.trimmingCharacters(in: .whitespacesAndNewlines)
                            var finalName = cat
                            if !renamed.isEmpty && renamed != cat {
                                if profileStore.renameCategory(from: cat, to: renamed, settings: settings) {
                                    finalName = renamed
                                }
                            }
                            profileStore.updateCategoryHint(for: finalName, hint: draftHint)
                            editingCategory = nil
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                }
            } else if let hint = def?.classifierHint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func addCategory() {
        let name = newCatName.trimmingCharacters(in: .whitespacesAndNewlines)
        let hint = newCatHint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        newCatName = ""
        newCatHint = ""
        if profileStore.addCategory(name, isLife: false, settings: settings) {
            if !hint.isEmpty {
                profileStore.updateCategoryHint(for: name, hint: hint)
            } else if let client = Coach.client {
                let desc = profileStore.profile.userLifeDescription
                let plan = TaxonomyEvolver.makeCustomPlan(categoryNames: profileStore.profile.focusTagNames, description: desc)
                Task { @MainActor in
                    if let enriched = await TaxonomyEvolver.enrichCustomCategories(plan: plan, description: desc, grokClient: client) {
                        profileStore.applyEnrichedHints(from: enriched)
                    }
                }
            }
        }
    }

    // MARK: - Teach & Rules Tab

    private var rulesTab: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tracking rules")
                    .font(.system(size: 13, weight: .semibold))
                Text("Tell Focus in plain English what any app, website, or workflow should count as. Focus saves matching rules and uses them automatically.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                TeachFocusBar(settings: settings, compact: false)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.accentColor.opacity(0.06)))

            if !rulesStore.teachings.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your rules (\(rulesStore.teachings.count))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                    ForEach(rulesStore.teachings) { t in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t.promptInstruction)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .fixedSize(horizontal: false, vertical: true)
                                HStack(spacing: 6) {
                                    if let cat = t.targetCategory {
                                        Text(cat)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(categoryColor(cat))
                                    }
                                    if !t.generatedRuleIDs.isEmpty {
                                        Text("· \(t.generatedRuleIDs.count) instant rule\(t.generatedRuleIDs.count == 1 ? "" : "s")")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.secondaryText)
                                    }
                                    if let ctx = t.contextSummary, !ctx.isEmpty {
                                        Text("· from \(ctx)")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(Color.secondaryText)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 4)
                            Button {
                                rulesStore.removeTeaching(id: t.id)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.secondaryText)
                            }
                            .buttonStyle(.plainHit)
                            .help("Forget this instruction and its generated rules")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Add a specific app or website rule")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("Override how Focus classifies any website, Mac app, or window title keyword. Your rules always beat AI guesses.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Picker("", selection: $ruleKind) {
                        ForEach(TrackingRule.MatchKind.allCases, id: \.self) { k in
                            Text(k.label).tag(k)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)

                    TextField(placeholderForKind(ruleKind), text: $rulePattern)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit { addRule() }
                }

                HStack(spacing: 8) {
                    Picker("", selection: $ruleActionChoice) {
                        Text("Always Focus").tag("focus")
                        Text("Always Distraction").tag("distraction")
                        Text("Ignore").tag("ignore")
                    }
                    .labelsHidden()
                    .frame(width: 150)

                    if ruleActionChoice == "focus", focusCategories.count > 1 {
                        Picker("", selection: $ruleFocusCategory) {
                            ForEach(focusCategories, id: \.self) { c in Text(c).tag(c) }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    } else if ruleActionChoice == "distraction" {
                        TextField("Label (e.g. News, Sports)", text: $ruleDistractionLabel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12))
                    }

                    Spacer()
                    Button("Add rule") { addRule() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(rulePattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))

            VStack(alignment: .leading, spacing: 8) {
                Text("Your rules (\(rulesStore.userRules.count))")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                if rulesStore.userRules.isEmpty {
                    Text("No custom rules yet. You can add one above or click \"This is Focus\" on any drift nudge card.")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                } else {
                    ForEach(rulesStore.userRules) { rule in
                        ruleRow(rule, removable: true)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Live update rules (\(rulesStore.remoteRules.count))")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Color.secondaryText)
                        Text(rulesStore.remoteStatus.isEmpty
                             ? "Pushed over the air by Focus — no app reinstall needed."
                             : rulesStore.remoteStatus)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                    }
                    Spacer()
                    Button(rulesStore.syncingRemote ? "Syncing…" : "Sync now") {
                        Task { await rulesStore.refreshRemoteConfig(userInitiated: true) }
                    }
                    .controlSize(.small)
                    .disabled(rulesStore.syncingRemote)
                }
                ForEach(rulesStore.remoteRules) { rule in
                    ruleRow(rule, removable: false)
                }
            }
        }
    }

    private func ruleRow(_ rule: TrackingRule, removable: Bool) -> some View {
        HStack(spacing: 8) {
            Text(rule.matchKind.label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(Color.secondaryText)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
            Text(rule.pattern)
                .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                .lineLimit(1)
            Spacer()
            Text(rule.action.shortLabel)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(rule.action.isFocus ? Color.good : (rule.action.isDistraction ? Color.attention : Color.secondaryText))
            if removable {
                Button {
                    rulesStore.removeUserRule(id: rule.id)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                }
                .buttonStyle(.plainHit)
                .help("Remove rule")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    private func placeholderForKind(_ kind: TrackingRule.MatchKind) -> String {
        switch kind {
        case .domain: return "e.g. overleaf.com, nature.com, espn.com"
        case .app: return "e.g. Mathematica, Skim, com.apple.Preview"
        case .keyword: return "e.g. Quantum Mechanics, MIT OCW"
        }
    }

    private func addRule() {
        let p = rulePattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return }
        let action: TrackingRule.Action
        switch ruleActionChoice {
        case "distraction":
            let lbl = ruleDistractionLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            action = .distraction(label: lbl.isEmpty ? nil : lbl)
        case "ignore":
            action = .ignore
        default:
            let cat = focusCategories.count > 1 ? ruleFocusCategory : (focusCategories.first ?? "Focus")
            action = .focus(category: cat)
        }
        rulesStore.addUserRule(TrackingRule(matchKind: ruleKind, pattern: p, action: action, source: .user))
        rulePattern = ""
        ruleDistractionLabel = ""
    }

    // MARK: - Diagnostics Tab

    private var diagnosticsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Send a quick debug report")
                .font(.system(size: 14, weight: .semibold))
            Text("If Focus mislabeled an app, flagged a real study video as a distraction, or behaved weirdly, send a privacy-safe diagnostic snapshot so rules or updates can be pushed directly to your Mac.")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            TextEditor(text: $diagNote)
                .font(.system(size: 12.5))
                .frame(height: 86)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))

            Toggle("Include recent non-private window titles (helps fix mislabels faster)", isOn: $diagIncludeTitles)
                .font(.system(size: 12))
            Text("Messages, Mail, Passwords, WhatsApp, Telegram, FaceTime, and Incognito tabs are always stripped.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)

            HStack {
                Button(rulesStore.sendingDiagnostics ? "Sending…" : "Send debug report") {
                    Task {
                        _ = await rulesStore.sendDiagnostics(note: diagNote, includeTitles: diagIncludeTitles)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(rulesStore.sendingDiagnostics)

                if !rulesStore.diagnosticsStatus.isEmpty {
                    Text(rulesStore.diagnosticsStatus)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(rulesStore.diagnosticsStatus.hasPrefix("Sent!") ? Color.good : Color.secondaryText)
                        .textSelection(.enabled)
                }
                Spacer()
            }
        }
    }
}

/// Compact natural-language teaching composer usable in both the Menu Bar popover and the main Focus app.
/// Snapshots the last non-Focus screen window so phrases like "when I'm doing stuff like this that's Research"
/// resolve against what the user was just looking at.
struct TeachFocusBar: View {
    @ObservedObject var settings: AppSettings
    var runningBlock: String? = nil
    var compact: Bool = true
    var autoFocus: Bool = false
    var showHeader: Bool = false
    var onClose: (() -> Void)? = nil
    var capturedContext: TeachingCompiler.ScreenContext? = nil
    @ObservedObject private var rulesStore = TrackingRulesStore.shared

    @State private var draft = ""
    @State private var context: TeachingCompiler.ScreenContext?
    @State private var lastOutcome: TrackingRulesStore.TeachingOutcome?
    @FocusState private var fieldFocused: Bool

    private var primaryFocusCategory: String {
        settings.tags.first(where: { !FocusCategories.isLife($0) }) ?? "Focus"
    }

    private var quickRuleCategories: [String] {
        let focus = settings.tags.filter { !settings.lifeTags.contains($0) }
        var out = Array(focus.prefix(4))
        for extra in ["Admin", "Leisure"] where settings.tags.contains(extra) && !out.contains(extra) {
            out.append(extra)
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 9) {
            if showHeader {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Add a tracking rule")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Tell Focus what an app, site, or habit should count as.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    if let onClose {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color.secondaryText)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(Color.primary.opacity(0.06)))
                        }
                        .buttonStyle(.plainHit)
                        .help("Close")
                        .accessibilityLabel("Close")
                    }
                }
            }

            if let ctx = context, !ctx.shortDescription.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Circle().fill(Color.accentColor.opacity(0.85)).frame(width: 5, height: 5)
                        Text("On screen: \(ctx.shortDescription)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        if let cur = ctx.currentCategory {
                            Text("(\(cur))")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(1)
                        }
                    }

                    if showHeader {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Always count this as")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.secondaryText)
                            FlowLayout(spacing: 5) {
                                ForEach(quickRuleCategories, id: \.self) { cat in
                                    let c = categoryColor(cat)
                                    Button {
                                        if let outcome = rulesStore.quickRule(category: cat, context: ctx, settings: settings) {
                                            lastOutcome = outcome
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Circle().fill(c).frame(width: 6, height: 6)
                                            Text(cat)
                                                .font(.system(size: 11, weight: .medium))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(Color.primary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(c.opacity(0.14)))
                                    }
                                    .buttonStyle(.plainHit)
                                    .disabled(rulesStore.teachingInFlight)
                                }
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                if showHeader {
                    Text(context?.shortDescription.isEmpty == false ? "Or type any rule in plain English" : "Type a rule in plain English")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                }

                HStack(spacing: 6) {
                    TextField(
                        "e.g. \"Overleaf is \(primaryFocusCategory)\" or \"News is Leisure\"",
                        text: $draft
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: compact ? 11.5 : 12.5))
                    .padding(.horizontal, 9)
                    .frame(height: compact ? 28 : 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.06)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                    )
                    .focused($fieldFocused)
                    .disabled(rulesStore.teachingInFlight)
                    .onSubmit { submit() }

                    Button {
                        submit()
                    } label: {
                        if rulesStore.teachingInFlight {
                            ProgressView().controlSize(.mini).frame(width: 62, height: compact ? 28 : 32)
                        } else {
                            Text("Save rule")
                                .font(.system(size: compact ? 11.5 : 12, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .frame(height: compact ? 28 : 32)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(canSubmit ? Color.accentColor : Color.secondary.opacity(0.35))
                                )
                        }
                    }
                    .buttonStyle(.plainHit)
                    .disabled(!canSubmit || rulesStore.teachingInFlight)
                }
            }

            if !compact {
                FlowLayout(spacing: 6) {
                    ForEach(exampleChips, id: \.self) { ex in
                        Button(ex) {
                            draft = ex
                            fieldFocused = true
                        }
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8).padding(.vertical, 3.5)
                        .background(Capsule().fill(Color.accentColor.opacity(0.10)))
                        .buttonStyle(.plainHit)
                    }
                }
            }

            if let outcome = lastOutcome {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.good)
                    Text(outcome.summary)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.primary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Undo") {
                        rulesStore.removeTeaching(id: outcome.teachingID)
                        lastOutcome = nil
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                    .buttonStyle(.plainHit)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.good.opacity(0.10)))
            }
        }
        .onAppear {
            context = capturedContext ?? rulesStore.currentScreenContext(runningBlock: runningBlock)
            if autoFocus { fieldFocused = true }
        }
    }

    private var canSubmit: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var exampleChips: [String] {
        [
            "Stuff like this means \(primaryFocusCategory)",
            "Quantum & STEM YouTube lectures are \(primaryFocusCategory), not distraction",
            "News and sports sites are always distraction",
        ]
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !rulesStore.teachingInFlight else { return }
        let snap = context ?? rulesStore.currentScreenContext(runningBlock: runningBlock)
        Task { @MainActor in
            if let outcome = await rulesStore.teach(text, context: snap, settings: settings) {
                draft = ""
                lastOutcome = outcome
            }
        }
    }
}
