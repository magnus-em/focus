import SwiftUI
import UniformTypeIdentifiers
import CloudKit
import FocusCore

struct SettingsView: View {
    private enum SettingsTab: String, CaseIterable, Identifiable {
        case general = "General"
        case tracking = "Tracking"
        case tools = "Tools"
        case sync = "Sync"
        var id: String { rawValue }
    }

    @ObservedObject var settings: AppSettings
    @ObservedObject var timer: TimerManager
    @ObservedObject var store: SessionStore
    @ObservedObject var prep: PrepStore
    @ObservedObject private var bridge = BrowserBridge.shared
    @ObservedObject private var reader = ReaderStore.shared
    @ObservedObject private var roster = CourseRosterStore.shared
    @ObservedObject private var profileStore = WorkspaceProfileStore.shared
    @ObservedObject private var evolution = TaxonomyEvolutionStore.shared
    @ObservedObject private var updater = AppUpdater.shared
    @ObservedObject private var social = SocialStore.shared
    @ObservedObject private var rulesStore = TrackingRulesStore.shared
    @State private var showSocialAdvanced = false
    @State private var showCategoryRulesSheet = false
    @State private var categoryRulesInitialTab: CategoryRulesSheet.Tab = .categories
    @State private var showSpecializedPacks = false
    @State private var showFocusModes = false
    @State private var draftDisplayName = ""
    @State private var customSocialURL = ""
    @State private var customSocialToken = ""
    @AppStorage("settingsTab") private var selectedTab: SettingsTab = .general

    private var visibleTabs: [SettingsTab] {
        let hasTools = profileStore.isLegacyPersonalInstall
            || profileStore.isEnabled(.interviewPrep)
            || profileStore.isEnabled(.siteBlocker)
            || profileStore.isEnabled(.reader)
        return hasTools ? SettingsTab.allCases : [.general, .tracking, .sync]
    }
    @State private var readerToken = ""
    @State private var showCourseRoster = false
    var openOnboarding: (() -> Void)? = nil
    @Environment(\.modelContext) private var modelContext
    @State private var showResetConfirm = false
    @State private var showOptionalModules = false
    @State private var cloudStatus: String = "checking…"
    @State private var cloudDetail: String = ""
    @State private var cloudStatusColor: Color = .secondary

    // Manual session logging
    @State private var manualMinutes: Int = 60
    @State private var manualDate: Date = Date()
    @State private var manualLabel: String = ""
    @State private var manualLogged = false
    @State private var dedupResult: String = ""
    @State private var claudeKey = ""
    @State private var claudeKeySet = RecallCoach.isConfigured

    private func timeBinding(_ key: ReferenceWritableKeyPath<AppSettings, Int>) -> Binding<Date> {
        Binding(
            get: {
                let m = settings[keyPath: key]
                return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
            },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                settings[keyPath: key] = (c.hour ?? 21) * 60 + (c.minute ?? 0)
            }
        )
    }

    private func pickReaderCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { reader.importCSV(url) }
    }

    private var chromeExtensionRow: some View {
        let connected = bridge.lastContact.map { Date().timeIntervalSince($0) < 120 } ?? false
        return HStack(spacing: 6) {
            Circle()
                .fill(connected ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(bridge.listenError.map { "Chrome bridge failed: \($0)" }
                 ?? (connected ? "Chrome extension connected" : "Chrome extension not connected"))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .help("Load the repo's ChromeExtension folder via chrome://extensions → Developer mode → Load unpacked.")
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $selectedTab) {
                ForEach(visibleTabs) { tab in
                    Text(tab == .sync && !FocusModelContainer.hasCloudKitEntitlement ? "Circle & Updates" : tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .general: generalTab
                    case .tracking: trackingTab
                    case .tools: toolsTab
                    case .sync: syncTab
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 18)
            }
        }
        .onAppear {
            draftDisplayName = social.displayName
            if !visibleTabs.contains(selectedTab) { selectedTab = .general }
        }
        .onChange(of: visibleTabs) { _, tabs in
            if !tabs.contains(selectedTab) { selectedTab = .general }
        }
        .onChange(of: settings.countUpTimer)      { _, _ in timer.applySettings() }
        .onChange(of: settings.workMinutes)       { _, _ in timer.applySettings() }
        .onChange(of: settings.shortBreakMinutes) { _, _ in timer.applySettings() }
        .sheet(isPresented: $showCourseRoster) {
            CourseRosterSheet()
        }
        .sheet(isPresented: $showCategoryRulesSheet) {
            CategoryRulesSheet(settings: settings, initialTab: categoryRulesInitialTab)
        }
    }

    @ViewBuilder
    private var generalTab: some View {
        SettingsCard("Your work, classes & rules") {
            HStack {
                Text("\(settings.tags.filter { !FocusCategories.isLife($0) }.count) focus categories · \(rulesStore.teachings.count + rulesStore.userRules.count) taught rules")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Button("Edit categories, classes & rules…") {
                    categoryRulesInitialTab = .categories
                    showCategoryRulesSheet = true
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            Divider().opacity(0.35)
            ToggleRow(
                label: "Let Focus refine categories from my real activity",
                isOn: Binding(
                    get: { profileStore.profile.adaptiveCategoriesEnabled },
                    set: { profileStore.setAdaptiveCategories($0) }
                )
            )
            if !evolution.lastStatus.isEmpty {
                Text(evolution.lastStatus)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Focus automatically tunes hints and rules as it learns what apps and sites belong to each category.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        SettingsCard("Workspace & add-ons") {
            HStack(spacing: 8) {
                Text("Display name")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                TextField("Your name", text: $draftDisplayName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                    .frame(width: 150)
                    .onSubmit { social.updateDisplayName(draftDisplayName) }
                Button("Save") { social.updateDisplayName(draftDisplayName) }
                    .controlSize(.small)
                    .disabled(draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || draftDisplayName.trimmingCharacters(in: .whitespacesAndNewlines) == social.displayName)
            }
            if profileStore.isLegacyPersonalInstall {
                HStack {
                    Text("Workflow preset")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { profileStore.profile.preset },
                        set: { profileStore.applyPreset($0, syncCategoriesTo: settings, updateGoal: false) }
                    )) {
                        ForEach(WorkflowPreset.onboardingChoices) { p in
                            Text(p.title).tag(p)
                        }
                        Text(WorkflowPreset.techInterviewPrep.title).tag(WorkflowPreset.techInterviewPrep)
                        if profileStore.profile.preset == .custom {
                            Text("Custom").tag(WorkflowPreset.custom)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    if let openOnboarding {
                        Button("Setup…") { openOnboarding() }
                            .controlSize(.small)
                    }
                }
            } else if let openOnboarding {
                HStack {
                    Text("Initial setup")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Button("Re-run setup…") { openOnboarding() }
                        .controlSize(.small)
                }
            }
            ToggleRow(
                label: "Open main Focus window on launch",
                isOn: Binding(
                    get: { profileStore.profile.openWindowOnLaunch },
                    set: { profileStore.setOpenWindowOnLaunch($0) }
                )
            )
            if profileStore.isLegacyPersonalInstall {
                IntRow(
                    label: "Deep-stretch ring target",
                    value: Binding(
                        get: { profileStore.profile.deepStretchTargetMinutes },
                        set: { profileStore.setDeepStretchTarget($0) }
                    ),
                    range: 15...120,
                    suffix: "m",
                    zeroLabel: "45m"
                )
            }
            Divider().opacity(0.4)
            if profileStore.isLegacyPersonalInstall {
                Text("Optional add-ons")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                ForEach(FocusModule.generalAddOns) { mod in
                    VStack(alignment: .leading, spacing: 2) {
                        ToggleRow(
                            label: mod.title,
                            isOn: Binding(
                                get: { profileStore.isEnabled(mod) },
                                set: { profileStore.setModule(mod, enabled: $0) }
                            )
                        )
                        Text(mod.subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                DisclosureGroup("Specialized packs (Interview Prep, Recruiting)", isExpanded: $showSpecializedPacks) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(FocusModule.specializedAddOns + [.strategist]) { mod in
                            VStack(alignment: .leading, spacing: 2) {
                                ToggleRow(
                                    label: mod.title,
                                    isOn: Binding(
                                        get: { profileStore.isEnabled(mod) },
                                        set: { profileStore.setModule(mod, enabled: $0) }
                                    )
                                )
                                Text(mod.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.secondaryText)
            } else {
                DisclosureGroup("Optional add-ons (Courses, Reading list, Site blocker…)", isExpanded: $showSpecializedPacks) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(FocusModule.generalAddOns + FocusModule.specializedAddOns) { mod in
                            VStack(alignment: .leading, spacing: 2) {
                                ToggleRow(
                                    label: mod.title,
                                    isOn: Binding(
                                        get: { profileStore.isEnabled(mod) },
                                        set: { profileStore.setModule(mod, enabled: $0) }
                                    )
                                )
                                Text(mod.subtitle)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(Color.secondaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.secondaryText)
            }
        }

        SettingsCard("Focus & Pomodoro") {
            HStack {
                Text("Default timer")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Picker("", selection: $settings.countUpTimer) {
                    Text("Count up").tag(true)
                    Text("Countdown").tag(false)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            if !settings.countUpTimer {
                IntervalRow(label: "Single block length", value: $settings.workMinutes, range: 5...90, step: 5, unit: "min")
            }
            IntRow(label: "Daily goal", value: $settings.dailyGoal, range: 0...12, suffix: "h", zeroLabel: "Off")
            Text(DeepFocusGuidance.settingsNote(forDailyGoalHours: settings.dailyGoal))
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Divider().opacity(0.45)
            IntRow(label: "Pomodoro total", value: $settings.pomodoroTotalMinutes, range: 15...180, suffix: "m")
            IntRow(label: "Break every", value: $settings.pomodoroIntervalMinutes, range: 0...90, suffix: "m", zeroLabel: "None")
            if settings.pomodoroIntervalMinutes > 0 && settings.pomodoroIntervalMinutes < settings.pomodoroTotalMinutes {
                IntRow(label: "Break length", value: $settings.pomodoroBreakMinutes, range: 1...30, suffix: "m")
            }
            Text("Focus always counts up your real time in the background. Start a Pomodoro from the menu bar or sidebar whenever you want to commit to a block with scheduled breaks.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        SettingsCard("Menu bar") {
            HStack {
                Text("Display")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Picker("", selection: $settings.menuBarStyle) {
                    ForEach(MenuBarStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            Text(settings.menuBarStyle.subtitle)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if settings.menuBarStyle != .iconOnly {
                ToggleRow(label: "Show distraction-free streak", isOn: $settings.menuBarStreak)
                if settings.menuBarStreak {
                    ToggleRow(label: "Show live screen reading", isOn: $settings.menuBarReading)
                }
            }
        }

        if profileStore.isEnabled(.courses) {
            SettingsCard("Courses & semester") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(roster.doc.currentSemester)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(roster.activeEntries.isEmpty ? "No courses added yet" : roster.activeEntries.map(\.code).joined(separator: " · "))
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(2)
                    }
                    Spacer()
                    Button("Manage courses…") { showCourseRoster = true }
                        .controlSize(.small)
                }
                Text("Drives course recognition on screen, calendar lecture/exam matching, and the Courses hub. Syncs over iCloud.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        SettingsCard("Categories & rules") {
            HStack {
                Text(profileStore.profile.isSimpleFocusMode
                     ? "Simple Focus mode (Focus vs. Distractions) · \(rulesStore.userRules.count + rulesStore.remoteRules.count) rules"
                     : "\(settings.tags.filter { !FocusCategories.isLife($0) }.count) focus categories · \(rulesStore.userRules.count + rulesStore.remoteRules.count) rules")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Button("Rename, merge & rules…") {
                    categoryRulesInitialTab = .categories
                    showCategoryRulesSheet = true
                }
                .controlSize(.small)
            }
            CategoriesEditor(settings: settings, store: store)
        }

        SettingsCard("Behavior & hotkeys") {
            ToggleRow(label: "Auto-break after session", isOn: $settings.autoBreakEnabled)
            ToggleRow(label: "Auto-start focus", isOn: $settings.autoStartWork)
            ToggleRow(label: "Sound effects", isOn: $settings.soundEnabled)
            IntRow(label: "Auto-end pause after", value: $settings.pauseGraceMinutes, range: 2...60, suffix: "min")

            HStack {
                Text("Quick start / stop")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Picker("", selection: $settings.quickStartTag) {
                    ForEach(settings.tags, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                Text("⌃⌥⌘K")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.1))
                    .cornerRadius(4)
            }

            HStack {
                Text("Pause / resume hotkey")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text("⌃⌥⌘Space")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.1))
                    .cornerRadius(4)
            }

            Text(profileStore.isEnabled(.interviewPrep)
                 ? "⌃⌥⌘J switcher · ⌃⌥⌘] prep stopwatch · ⌃⌥⌘' wrong? · ⌃⌥⌘G insights · ⌃⌥⌘L break · ⌃⌥⌘0 stop"
                 : "⌃⌥⌘J switcher · ⌃⌥⌘' wrong? · ⌃⌥⌘G insights · ⌃⌥⌘L break · ⌃⌥⌘0 stop")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        SettingsCard("Away & gaps") {
            ToggleRow(label: "Stop focus when screen is off", isOn: $settings.autoStopAwayFocus)
            ToggleRow(label: "Ask when I come back", isOn: $settings.awayPrompts)
            if settings.awayPrompts {
                IntRow(label: "After being away", value: $settings.awayPromptMinutes, range: 5...120, suffix: "min")
            }
            ToggleRow(label: "Nudge when nothing's running", isOn: $settings.idleNudge)
            ToggleRow(label: "Log overnight Sleep automatically", isOn: $settings.autoSleepOvernight)
            Text("Focus blocks stop automatically (backdated, with Undo) after 5 min with the screen off, locked, or asleep — or 30 min idle. Overnight stretches 3h+ across 1–6 AM log as Sleep automatically, even if no timer was running.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var trackingTab: some View {
        SettingsCard("Screen") {
            ScreenSettings(settings: settings)
        }

        SettingsCard("Chrome extension") {
            ChromeExtensionSetupView()
        }

        SettingsCard("Cloud AI") {
            CoachSettings()
        }

        SettingsCard("Autopilot switches") {
            AutopilotSettingsView()
        }

        if profileStore.isLegacyPersonalInstall {
            SettingsCard("Focus modes & scenes") {
                FocusModeSettings(tags: settings.tags)
            }
        } else {
            DisclosureGroup("Focus modes & Apple Shortcuts", isExpanded: $showFocusModes) {
                VStack(alignment: .leading, spacing: 10) {
                    FocusModeSettings(tags: settings.tags)
                }
                .padding(.top, 8)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var toolsTab: some View {
        if profileStore.isEnabled(.interviewPrep) {
            SettingsCard("Interview prep") {
            Stepper("Daily floor: \(prep.state.config.dailyMinMinutes) min", value: Binding(
                get: { prep.state.config.dailyMinMinutes },
                set: { v in prep.updateConfig { $0.dailyMinMinutes = v; $0.dailyTargetMinutes = max($0.dailyTargetMinutes, v) } }
            ), in: 30...150, step: 15)
            Stepper("Daily target: \(prep.state.config.dailyTargetMinutes) min", value: Binding(
                get: { prep.state.config.dailyTargetMinutes },
                set: { v in prep.updateConfig { $0.dailyTargetMinutes = max($0.dailyMinMinutes, v) } }
            ), in: 60...180, step: 15)
            HStack {
                Text("LeetCode username")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                TextField("username", text: $settings.leetCodeUsername)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 130)
                    .onSubmit { Task { await prep.syncNow() } }
                Button(prep.syncing ? "Syncing…" : "Sync now") { Task { await prep.syncNow() } }
                    .controlSize(.small)
                    .disabled(prep.syncing || settings.leetCodeUsername.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text(leetCodeSyncText)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ToggleRow(label: "Evening nudge if under daily floor", isOn: $settings.leetCodeNudge)
            if settings.leetCodeNudge {
                HStack {
                    Text("Nudge at")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    DatePicker("", selection: timeBinding(\.leetCodeNudgeMinutes), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .fixedSize()
                }
                Text("Only fires if today's SWE, Quant, and ML prep is under your daily floor.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            }
        }

        if profileStore.isEnabled(.siteBlocker) {
            SettingsCard("Site blocking") {
            ToggleRow(label: "Block distracting sites", isOn: $settings.siteBlockingEnabled)

            if settings.siteBlockingEnabled {
                HStack(spacing: 6) {
                    Circle()
                        .fill(SiteBlocker.isSetUp ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(SiteBlocker.isSetUp ? "Helper installed" : "Helper not installed — tap to set up")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !SiteBlocker.isSetUp {
                        Button("Set Up") {
                            DispatchQueue.global(qos: .userInitiated).async { SiteBlocker.setUp() }
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .buttonStyle(.plainHit)
                    } else {
                        Button("Re-install") {
                            DispatchQueue.global(qos: .userInitiated).async { SiteBlocker.setUp() }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .buttonStyle(.plainHit)
                    }
                }
                chromeExtensionRow
                ToggleRow(label: "Block during breaks too", isOn: $settings.blockDuringBreaks)
                BlockedSitesView(settings: settings)
                    .padding(.top, 2)
            }
            }
        }

        SettingsCard("Dark pages") {
            HStack {
                Text("Darken bright sites in Chrome")
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Picker("", selection: $settings.darkPagesMode) {
                    Text("Off").tag("off")
                    Text("At night").tag("night")
                    Text("When the Mac is dark").tag("system")
                    Text("Always").tag("always")
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
            }
            if settings.darkPagesMode == "night" {
                HStack {
                    Text("From")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    DatePicker("", selection: timeBinding(\.darkPagesFrom), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .fixedSize()
                    Text("to")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    DatePicker("", selection: timeBinding(\.darkPagesTo), displayedComponents: .hourAndMinute)
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .fixedSize()
                }
            }
            if settings.darkPagesMode != "off" {
                Text("Uses Dark Reader's engine. Sites that already have a dark theme are left alone; turn it off for one site from the extension's toolbar button.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                chromeExtensionRow
            }
        }

        if profileStore.isEnabled(.reader) {
            SettingsCard("Read later") {
            HStack {
                Text("\(reader.items.count) saved · \(reader.inboxCount) in the Inbox")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                Spacer()
                Button("Open reading list") {
                    if let openSection = QuickSwitch.shared?.openSection {
                        openSection(.reader)
                    } else {
                        ReaderWindowController.shared.open()
                    }
                }
                    .controlSize(.small)
            }
            Text("The block page's \u{201C}Save for later\u{201D}, the extension's toolbar button, right-click \u{2192} Save to reading list and \u{2325}R save the page into Focus's own reading list.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text("Bring over your Readwise library")
                .font(.system(size: 11, weight: .semibold))
            HStack(spacing: 6) {
                SecureField(reader.hasToken ? "Readwise token saved" : "Readwise access token", text: $readerToken)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11))
                Button(readerToken.isEmpty && reader.hasToken ? "Remove" : "Save") {
                    reader.setToken(readerToken.isEmpty ? nil : readerToken)
                    readerToken = ""
                }
                .controlSize(.small)
                .disabled(readerToken.isEmpty && !reader.hasToken)
            }
            HStack(spacing: 6) {
                Button("Import from Readwise") { reader.importFromReadwise() }
                    .controlSize(.small)
                    .disabled(!reader.hasToken || reader.importing)
                Button("Import CSV\u{2026}") { pickReaderCSV() }
                    .controlSize(.small)
                    .disabled(reader.importing)
                if reader.importing { ProgressView().controlSize(.small) }
            }
            Text(reader.importStatus ?? "Imports Reader items with text and highlights. Running it twice doesn't duplicate anything.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }
        }

        if profileStore.isLegacyPersonalInstall {
            SettingsCard("YouTube feed compiler") {
                YouTubeCompilerSettings()
            }
        }

        if !profileStore.isEnabled(.interviewPrep) || !profileStore.isEnabled(.siteBlocker) || !profileStore.isEnabled(.reader) {
            Text("Enable additional packs anytime under General → Workspace & add-ons.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        if profileStore.isLegacyPersonalInstall {
            DisclosureGroup("Optional modules (Commitment, Morning review, Claude key)", isExpanded: $showOptionalModules) {
            VStack(alignment: .leading, spacing: 14) {
                SettingsCard("Commitment") {
                    ToggleRow(label: "Daily commitment prompt", isOn: $settings.commitmentEnabled)
                    if settings.commitmentEnabled {
                        ToggleRow(label: "Evening check-in", isOn: $settings.commitmentReviewReminder)
                        if settings.commitmentReviewReminder {
                            HStack {
                                Text("Remind me at").font(.system(size: 12, weight: .medium))
                                Spacer()
                                DatePicker("", selection: timeBinding(\.commitmentReviewMinutes), displayedComponents: .hourAndMinute)
                                    .labelsHidden().datePickerStyle(.field).fixedSize()
                            }
                        }
                    }
                }

                SettingsCard("Morning review & Claude failover") {
                    ToggleRow(label: "Morning review of yesterday", isOn: $settings.morningRecall)
                    if settings.morningRecall {
                        HStack(spacing: 6) {
                            Text("Send to Journal via shortcut").font(.system(size: 12))
                            Spacer()
                            TextField("off", text: $settings.journalShortcut)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11))
                                .frame(width: 120)
                        }
                    }
                    HStack(spacing: 6) {
                        SecureField(claudeKeySet ? "Claude API key saved" : "Claude API key (optional failover)", text: $claudeKey)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11))
                        Button(claudeKey.isEmpty && claudeKeySet ? "Remove" : "Save") {
                            RecallCoach.setAPIKey(claudeKey.isEmpty ? nil : claudeKey)
                            claudeKey = ""
                            claudeKeySet = RecallCoach.isConfigured
                        }
                        .controlSize(.small)
                        .disabled(claudeKey.isEmpty && !claudeKeySet)
                    }
                    Text("Optional Anthropic failover for Strategist, Insights, and YouTube filter compilation. Stored in Keychain.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 8)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Color.secondaryText)
        }
    }

    @ViewBuilder
    private var syncTab: some View {
        SettingsCard("App updates") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Focus \(updater.currentVersion)")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(updater.isUpdaterAllowed
                         ? (updater.statusText ?? (updater.canAutoInstall
                                                   ? "Downloads and installs signed updates automatically when idle."
                                                   : "Checks automatically for signed updates."))
                         : (updater.isSandboxRun
                            ? "Isolated sandbox test run — self-updates disabled."
                            : "Local development build — updated via ./deploy.sh."))
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if updater.isUpdaterAllowed {
                    if let up = updater.availableUpdate {
                        Button(updater.installing ? "Installing…" : "Restart for \(up.version)") {
                            Task { await updater.installAvailableUpdate() }
                        }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                        .disabled(updater.installing)
                    } else {
                        Button(updater.checking ? "Checking…" : "Check now") {
                            Task { await updater.checkForUpdates(userInitiated: true) }
                        }
                        .controlSize(.small)
                        .disabled(updater.checking)
                    }
                }
            }
            if updater.isUpdaterAllowed {
                ToggleRow(label: "Install updates automatically when idle", isOn: $updater.autoInstallEnabled)
                HStack {
                    Text("Release channel")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Picker("", selection: $updater.releaseChannel) {
                        ForEach(AppUpdater.ReleaseChannel.allCases) { ch in
                            Text(ch.rawValue).tag(ch)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 140)
                }
                Text("Stable receives polished releases. Beta opts in to early experimental builds.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        SettingsCard("Live rules & diagnostics") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(rulesStore.remoteRules.count) over-the-air tracking rule\(rulesStore.remoteRules.count == 1 ? "" : "s") active")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(rulesStore.remoteStatus.isEmpty
                         ? "Focus syncs tracking fixes automatically in the background without requiring a reinstall."
                         : rulesStore.remoteStatus)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(rulesStore.syncingRemote ? "Syncing…" : "Sync now") {
                    Task { await rulesStore.refreshRemoteConfig(userInitiated: true) }
                }
                .controlSize(.small)
                .disabled(rulesStore.syncingRemote)
            }
            HStack(spacing: 8) {
                Button("Manage tracking rules…") {
                    categoryRulesInitialTab = .rules
                    showCategoryRulesSheet = true
                }
                .controlSize(.small)
                Button("Send debug report…") {
                    categoryRulesInitialTab = .diagnostics
                    showCategoryRulesSheet = true
                }
                .controlSize(.small)
                Spacer()
            }
        }

        SettingsCard("Circle & sharing") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(social.connectionState.label)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("Circle connects automatically — share an invite link from Circle so brothers or friends download Focus and join in one click.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            DisclosureGroup("Advanced (custom server override)", isExpanded: $showSocialAdvanced) {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("Worker URL (blank = baked-in default)", text: $customSocialURL)
                        .textFieldStyle(.roundedBorder)
                    SecureField("Optional bearer token", text: $customSocialToken)
                        .textFieldStyle(.roundedBorder)
                    HStack {
                        Spacer()
                        Button("Apply") {
                            social.configureServer(url: customSocialURL, token: customSocialToken)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.top, 6)
            }
            .font(.system(size: 11, weight: .medium))
            .onAppear {
                customSocialURL = social.serverURL
                customSocialToken = social.authToken
            }
        }

        if FocusModelContainer.hasCloudKitEntitlement {
            SettingsCard("iCloud sync") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Circle().fill(cloudStatusColor).frame(width: 8, height: 8)
                        Text(cloudStatus)
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Button { probeSync() } label: {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11))
                                .iconTarget()
                        }
                        .buttonStyle(.plainHit)
                        .padding(-12)
                        .foregroundStyle(.secondary)
                        .help("Check iCloud reachability")
                        .accessibilityLabel("Check iCloud reachability")
                    }
                    if !cloudDetail.isEmpty {
                        Text(cloudDetail)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    SyncHealthRows()
                    Text("Container: \(FocusModelContainer.cloudKitContainerID)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .background(Color.secondary.opacity(0.05))
                .cornerRadius(7)
                .onAppear { probeSync() }
            }
        }

        SettingsCard("Log manual session") {
            VStack(spacing: 10) {
                IntRow(label: "Duration", value: $manualMinutes, range: 1...480, suffix: "min")

                HStack {
                    Text("Date")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    DatePicker("", selection: $manualDate, in: ...Date(), displayedComponents: .date)
                        .labelsHidden()
                        .controlSize(.small)
                }

                if !settings.tags.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Label (optional)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                let noneSelected = manualLabel.isEmpty
                                Button("None") { manualLabel = "" }
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 5)
                                    .background(noneSelected ? Color.secondary.opacity(0.18) : Color.secondary.opacity(0.07))
                                    .foregroundStyle(noneSelected ? .primary : .secondary)
                                    .cornerRadius(6)
                                    .buttonStyle(.plainHit)
                                ForEach(settings.tags, id: \.self) { tag in
                                    let sel = manualLabel == tag
                                    Button(tag) { manualLabel = sel ? "" : tag }
                                        .font(.system(size: 10, weight: .medium))
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(sel ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.07))
                                        .foregroundStyle(sel ? Color.accentColor : Color.secondary)
                                        .cornerRadius(6)
                                        .buttonStyle(.plainHit)
                                }
                            }
                        }
                    }
                }

                Button {
                    let startTime = Calendar.current.startOfDay(for: manualDate)
                    let session = WorkSession(
                        startTime: startTime,
                        durationMinutes: Double(manualMinutes),
                        type: .work,
                        label: manualLabel.isEmpty ? nil : manualLabel
                    )
                    store.addSession(session)
                    manualLogged = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { manualLogged = false }
                } label: {
                    HStack(spacing: 6) {
                        if manualLogged {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                            Text("Logged!")
                                .font(.system(size: 12, weight: .semibold))
                        } else {
                            Text("Log \(manualMinutes) min session")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(manualLogged ? Color.green.opacity(0.15) : Color.accentColor.opacity(0.12))
                    .foregroundStyle(manualLogged ? Color.green : Color.accentColor)
                    .cornerRadius(8)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(manualLogged ? Color.green.opacity(0.3) : Color.accentColor.opacity(0.2), lineWidth: 1)
                    )
                }
                .buttonStyle(.plainHit)
                .animation(.easeInOut(duration: 0.2), value: manualLogged)
            }
        }

        SettingsCard("Data") {
            Button {
                DataExport.showSavePanel(container: modelContext.container)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Export Snapshot (JSON)").font(.system(size: 12, weight: .medium))
                    Spacer()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.secondary.opacity(0.06))
                .cornerRadius(7)
            }
            .buttonStyle(.plainHit)

            Button {
                let n = FocusMigration.dedupeWorkSessions(container: modelContext.container)
                dedupResult = n == 0
                    ? "No exact duplicates found."
                    : "Removed \(n) duplicate session\(n == 1 ? "" : "s")."
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.sparkles")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Clean Exact Duplicates").font(.system(size: 12, weight: .medium))
                    Spacer()
                    if !dedupResult.isEmpty {
                        Text(dedupResult)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.secondary.opacity(0.06))
                .cornerRadius(7)
            }
            .buttonStyle(.plainHit)
            Text("Removes only rows matching another row on time-to-the-second, type, label, AND duration.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let openOnboarding {
            Button { openOnboarding() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles").font(.system(size: 11))
                    Text("Show welcome tour").font(.system(size: 12, weight: .medium))
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 9)).foregroundStyle(.tertiary)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.secondary.opacity(0.06))
                .cornerRadius(7)
            }
            .buttonStyle(.plainHit)
        }

        if showResetConfirm {
            VStack(spacing: 8) {
                Text("Delete all session history?")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity)
                Text("This cannot be undone.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                HStack(spacing: 12) {
                    Button {
                        showResetConfirm = false
                    } label: {
                        Text("Cancel")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(.secondary.opacity(0.1))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plainHit)

                    Button {
                        store.clearAllData()
                        showResetConfirm = false
                    } label: {
                        Text("Reset")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.85))
                            .cornerRadius(6)
                    }
                    .buttonStyle(.plainHit)
                }
            }
            .padding(12)
            .background(.secondary.opacity(0.05))
            .cornerRadius(8)
        } else {
            HStack {
                Spacer()
                Button { showResetConfirm = true } label: {
                    Text("Reset All Data")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plainHit)
                .foregroundStyle(.red.opacity(0.8))
                Spacer()
            }
        }
    }

    // MARK: - iCloud probe

    private func probeSync() {
        guard FocusModelContainer.hasCloudKitEntitlement else {
            cloudStatus = "Local storage"
            cloudDetail = "Direct Mac release build (device iCloud sync is off; Circle Pods sync via Focus Cloud)."
            cloudStatusColor = .secondary
            return
        }
        cloudStatus = "checking…"
        cloudDetail = ""
        cloudStatusColor = .secondary
        let container = CKContainer(identifier: FocusModelContainer.cloudKitContainerID)
        container.accountStatus { status, error in
            DispatchQueue.main.async {
                if let error {
                    cloudStatus = "Error"
                    cloudStatusColor = .red
                    cloudDetail = error.localizedDescription
                    return
                }
                switch status {
                case .available:
                    probeZoneAccess(container: container)
                case .noAccount:
                    cloudStatus = "Not signed in to iCloud"
                    cloudStatusColor = .orange
                    cloudDetail = "Sign into iCloud in System Settings → Apple Account."
                case .restricted:
                    cloudStatus = "Restricted"
                    cloudStatusColor = .red
                    cloudDetail = "iCloud restricted by parental controls or MDM."
                case .couldNotDetermine:
                    cloudStatus = "Unknown"
                    cloudStatusColor = .orange
                    cloudDetail = "Couldn't reach iCloud servers."
                case .temporarilyUnavailable:
                    cloudStatus = "Temporarily unavailable"
                    cloudStatusColor = .orange
                default:
                    cloudStatus = "Unknown"
                    cloudStatusColor = .orange
                }
            }
        }
    }

    private func probeZoneAccess(container: CKContainer) {
        let db = container.privateCloudDatabase
        let op = CKFetchRecordZonesOperation.fetchAllRecordZonesOperation()
        op.fetchRecordZonesResultBlock = { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    cloudStatus = "iCloud account reachable"
                    cloudStatusColor = .green
                case .failure(let err):
                    if let ck = err as? CKError {
                        let serverMessage = ck.userInfo["ServerErrorDescription"] as? String ?? ""
                        let code = ck.code.rawValue
                        cloudStatusColor = .orange
                        if serverMessage.contains("Invalid bundle ID") {
                            cloudStatus = "Setup needed"
                            cloudDetail = "Server: \(serverMessage)\n\nThe CloudKit container isn't associated with this app's bundle ID at Apple Developer Portal. See SETUP_CLOUDKIT.md."
                        } else if !serverMessage.isEmpty {
                            cloudStatus = "Error"
                            cloudDetail = "Server: \(serverMessage) (code \(code))"
                        } else {
                            cloudStatus = "Error"
                            cloudDetail = "CKError \(code): \(err.localizedDescription)"
                        }
                    } else {
                        cloudStatus = "Error"
                        cloudStatusColor = .red
                        cloudDetail = err.localizedDescription
                    }
                }
            }
        }
        db.add(op)
    }
}

// MARK: - Subviews

/// Health of the actual CloudKit mirror (from its event stream) plus the
/// latest local backup. Separate from the account probe above, which can
/// pass while the mirror is failing.
struct SyncHealthRows: View {
    @ObservedObject private var monitor = CloudSyncMonitor.shared

    var body: some View {
        let s = monitor.snapshot
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(title).font(.system(size: 11, weight: .medium))
            }
            row("Last download", s.lastImport)
            row("Last upload", s.lastExport)
            if monitor.health == .failing, let msg = s.lastErrorMessage {
                Text(msg)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            row("Last backup", StoreBackup.latest?.date)
        }
        .padding(.top, 2)
    }

    private var title: String {
        switch monitor.health {
        case .healthy: return "Syncing"
        case .stale: return "No sync activity in 3+ days"
        case .failing: return "Sync failing"
        case .unknown: return "Waiting for first sync…"
        }
    }

    private var color: Color {
        switch monitor.health {
        case .healthy: return .green
        case .stale: return .orange
        case .failing: return .red
        case .unknown: return .secondary
        }
    }

    private func row(_ label: String, _ date: Date?) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(date.map { $0.formatted(.relative(presentation: .named)) } ?? "never")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
    }
}

private struct IntervalRow: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            Text(label).font(.system(size: 13))
            Spacer()
            HStack(spacing: 4) {
                TextField("", text: $text)
                    .font(.system(size: 13).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: 36)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { commit() }
                    .onChange(of: isFocused) { _, focused in if !focused { commit() } }
                Text(unit).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(6)
        }
        .onAppear { text = "\(Int(value))" }
        .onChange(of: value) { _, _ in text = "\(Int(value))" }
    }

    private func commit() {
        if let v = Double(text.trimmingCharacters(in: .whitespaces)) {
            value = min(max(v, range.lowerBound), range.upperBound)
        }
        text = "\(Int(value))"
    }
}

private struct IntRow: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var suffix: String = ""
    var zeroLabel: String? = nil

    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack {
            Text(label).font(.system(size: 13))
            Spacer()
            HStack(spacing: 4) {
                TextField("", text: $text)
                    .font(.system(size: 13).monospacedDigit())
                    .multilineTextAlignment(.trailing)
                    .frame(width: suffix.isEmpty ? 44 : 40)
                    .textFieldStyle(.plain)
                    .focused($isFocused)
                    .onSubmit { commit() }
                    .onChange(of: isFocused) { _, focused in if !focused { commit() } }
                if !suffix.isEmpty {
                    Text(suffix).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.08))
            .cornerRadius(6)
        }
        .onAppear { text = "\(value)" }
        .onChange(of: value) { _, _ in text = "\(value)" }
    }

    private func commit() {
        if let v = Int(text.trimmingCharacters(in: .whitespaces)) {
            value = min(max(v, range.lowerBound), range.upperBound)
        }
        text = "\(value)"
    }
}

private struct ToggleRow: View {
    let label: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(label).font(.system(size: 13))
        }
        .toggleStyle(.switch)
        .controlSize(.small)
    }
}

/// Order sets the ⌃⌥⌘ category hotkeys (U I O P M , . / …); Life categories are tracked but don't count toward the goal.
private struct CategoriesEditor: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: SessionStore
    @State private var newTag = ""
    @State private var removing: String?

    var body: some View {
        let lifetime = Dictionary(store.minutesByTag(includeLife: true).map { ($0.tag, $0.minutes) },
                                  uniquingKeysWith: +)
        VStack(spacing: 0) {
            ForEach(Array(settings.tags.enumerated()), id: \.element) { i, tag in
                let isLife = settings.lifeTags.contains(tag)
                HStack(spacing: 10) {
                    Circle().fill(categoryColor(tag)).frame(width: 9, height: 9)
                    Text(tag).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(hours(lifetime[tag] ?? 0))
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(Color.secondaryText)
                    Spacer(minLength: 4)
                    if i < QuickSwitch.categoryKeys.count {
                        Text("⌃⌥⌘\(String(QuickSwitch.categoryKeys[i].key).uppercased())")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                            .help("Hotkey; reorder to change it")
                    }
                    Toggle("Life", isOn: Binding(
                        get: { isLife },
                        set: { life in
                            WorkspaceProfileStore.shared.setCategoryIsLife(tag, isLife: life, settings: settings)
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 12))
                    .fixedSize()
                    .help("Life categories are tracked but don't count toward the daily goal")
                }
                .frame(minHeight: 32)
                .contentShape(Rectangle())
                .contextMenu {
                    Button("Move up") { WorkspaceProfileStore.shared.swapCategories(at: i, with: i - 1, settings: settings) }.disabled(i == 0)
                    Button("Move down") { WorkspaceProfileStore.shared.swapCategories(at: i, with: i + 1, settings: settings) }.disabled(i == settings.tags.count - 1)
                    Divider()
                    Button("Remove \(tag)…", role: .destructive) { removing = tag }
                }
                if i < settings.tags.count - 1 { Divider().padding(.leading, 19) }
            }
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill").foregroundStyle(Color.secondaryText)
                TextField("New category", text: $newTag)
                    .font(.system(size: 13))
                    .textFieldStyle(.plain)
                    .onSubmit(add)
                if !newTag.isEmpty {
                    Button("Add", action: add)
                        .font(.system(size: 13, weight: .semibold))
                        .buttonStyle(.plainHit)
                }
            }
            .frame(minHeight: 32)
            .padding(.top, 4)
            Text("Right-click a category to reorder or remove it. Focus categories appear on your daily timeline and are what gets shared in Circle.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Remove \(removing ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let tag = removing {
                    WorkspaceProfileStore.shared.removeCategory(tag, settings: settings)
                }
                removing = nil
            }
        } message: {
            Text("Past sessions keep their label.")
        }
    }

    private func add() {
        let t = newTag.trimmingCharacters(in: .whitespaces)
        newTag = ""
        guard !t.isEmpty else { return }
        WorkspaceProfileStore.shared.addCategory(t, isLife: false, settings: settings)
    }

    private func hours(_ m: Double) -> String {
        m >= 60 ? "\(Int(m / 60))h" : m > 0 ? "\(Int(m))m" : ""
    }
}

private struct CoachSettings: View {
    @AppStorage(Coach.enabledKey) private var enabled = Coach.defaultEnabled
    @AppStorage(Coach.capKey) private var cap = 5.0
    @State private var spent: Double?
    @State private var hasKeychainKey = false
    @State private var hasBundledKey = false
    @State private var draftKey = ""
    @State private var statusNote = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToggleRow(label: "Cloud AI (xAI Grok)", isOn: $enabled)
            Text(Coach.consent)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                SecureField(hasKeychainKey ? "xAI Grok API key saved in Keychain" : (hasBundledKey ? "Built-in xAI Grok key active (paste to override)" : "Paste xAI Grok API key (xai-…)"), text: $draftKey)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .onSubmit { saveKey() }
                if draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasKeychainKey {
                    Button("Remove", role: .destructive) {
                        _ = XAIKey.delete()
                        hasKeychainKey = false
                        hasBundledKey = XAIKey.hasBundledKey
                        if !hasBundledKey { enabled = false }
                        statusNote = hasBundledKey ? "Removed Keychain override; using built-in key." : "Removed key from Keychain."
                    }
                    .controlSize(.small)
                } else {
                    Button("Save") { saveKey() }
                        .controlSize(.small)
                        .disabled(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            Stepper(value: $cap, in: 1...20, step: 1) {
                Text("Daily limit $\(Int(cap))").font(.system(size: 12, weight: .medium))
            }
            Text(statusLine)
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .task {
            hasKeychainKey = XAIKey.hasKeychainKey
            hasBundledKey = XAIKey.hasBundledKey
            spent = await Coach.budget.spent()
        }
        .onChange(of: cap) { Task { await Coach.budget.setCap(cap) } }
    }

    private var statusLine: String {
        if !statusNote.isEmpty { return statusNote }
        if !hasKeychainKey && !hasBundledKey {
            return "Optional: paste an xAI key to enable rich daily summaries, Ask Focus, and AI YouTube filtering. Focus's on-device tracking works without it."
        }
        let prefix = hasKeychainKey ? "Key saved in Keychain" : "Built-in xAI Grok key ready"
        if let spent {
            return String(format: "%@ · Spent today: $%.2f", prefix, spent)
        }
        return prefix + "."
    }

    private func saveKey() {
        let trimmed = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if XAIKey.save(trimmed) {
            draftKey = ""
            hasKeychainKey = true
            enabled = true
            statusNote = "Key saved in Keychain and Cloud AI enabled."
        } else {
            statusNote = "Could not save key to macOS Keychain."
        }
    }
}

struct ChromeExtensionSetupView: View {
    var compact: Bool = false
    @ObservedObject private var bridge = BrowserBridge.shared
    @State private var note = ""

    private var connected: Bool {
        bridge.lastContact.map { Date().timeIntervalSince($0) < 120 } ?? false
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(connected ? Color.good : Color.attention)
                    .frame(width: 7, height: 7)
                Text(bridge.listenError.map { "Chrome bridge failed: \($0)" }
                     ?? (connected ? "Chrome extension connected" : (compact ? "Optional: connect Chrome extension (20s)" : "Chrome extension not connected yet")))
                    .font(.system(size: compact ? 13 : 12, weight: .semibold))
                Spacer()
                if connected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.good)
                }
            }
            Text("Adds exact Chrome/Arc/Brave tab URLs, YouTube main feed & Shorts hiding, site blocking, dark pages, and Save to Reading List.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if !connected || !compact {
                HStack(spacing: 8) {
                    Button("1. Open extension folder") {
                        if let folder = BrowserBridge.prepareChromeExtensionFolder() {
                            NSWorkspace.shared.activateFileViewerSelecting([folder])
                            note = "Finder selected ChromeExtension. Drag that folder onto chrome://extensions in Chrome (with Developer mode on)."
                        } else {
                            note = "Bundled ChromeExtension folder not found in this build."
                        }
                    }
                    .controlSize(.small)
                    Button("2. Copy chrome://extensions & open Chrome") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("chrome://extensions", forType: .string)
                        let bids = ["com.google.Chrome", "company.thebrowser.Browser", "com.brave.Browser"]
                        if let bid = bids.first(where: { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }),
                           let browserURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                            let cfg = NSWorkspace.OpenConfiguration()
                            cfg.activates = true
                            NSWorkspace.shared.openApplication(at: browserURL, configuration: cfg) { app, _ in
                                Task { @MainActor in
                                    (app ?? NSRunningApplication.runningApplications(withBundleIdentifier: bid).first)?.activate()
                                }
                            }
                            NSRunningApplication.runningApplications(withBundleIdentifier: bid).first?.activate()
                        }
                        note = "Copied chrome://extensions — press ⌘L then ⌘V in Chrome, turn on Developer mode (top right), and drop ChromeExtension onto the tab."
                    }
                    .controlSize(.small)
                }
                if !note.isEmpty {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !connected {
                    Text("Turn on Developer mode at chrome://extensions, then drag the ChromeExtension folder onto Chrome (or click Load unpacked). Updates sync automatically.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct ScreenSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var watcher = ScreenWatcher.shared
    @ObservedObject private var calendar = ClassCalendar.shared
    @ObservedObject private var evidence = ScreenEvidenceStore.shared
    @State private var showAdvanced = false

    var body: some View {
        ToggleRow(label: "Watch what's on screen", isOn: $settings.screenWatch)
        if settings.screenWatch {
            ToggleRow(label: "Suggest switching categories", isOn: $settings.screenSuggest)
            if settings.screenSuggest {
                IntRow(label: "After the screen shows it for", value: $settings.screenSuggestMinutes, range: 1...20, suffix: "min")
                ToggleRow(label: "Switch without asking, with Undo", isOn: $settings.screenAutoAlways)
                if !settings.screenAutoAlways {
                    ToggleRow(label: "Switch focus categories on its own for labeled windows", isOn: $settings.screenAutoSwitch)
                    ToggleRow(label: "Switch without asking until 4 AM, with Undo", isOn: Binding(
                        get: { settings.screenAutoAll },
                        set: { settings.screenAutoAllUntil = $0 ? AppSettings.nextFourAM().timeIntervalSince1970 : 0 }))
                }
                Text("Leaving focus for something else switches after 8 min, backdated; shorter side trips count as distractions on Insights.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ToggleRow(label: "Offer to go back when Messages or a feed interrupts study", isOn: $settings.distractionNudge)
            }
            Divider()
            AIChatSettingsRows()
            Divider()
            HStack(spacing: 6) {
                Text(watcher.status).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                Spacer()
                if watcher.status.hasPrefix("Needs") {
                    Button("Grant…") { watcher.requestPermission() }.controlSize(.small)
                }
            }
            if WorkspaceProfileStore.shared.isLegacyPersonalInstall || WorkspaceProfileStore.shared.isEnabled(.courses) {
                Text("Classes: \(calendar.status)")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            let ignored = ScreenWatcher.userIgnored.sorted { $0.value < $1.value }
            HStack {
                Text(ignored.isEmpty ? "Ignored apps: none" : "Ignored apps: " + ignored.map(\.value).joined(separator: ", "))
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Menu("Edit") {
                    ForEach(watcher.recentApps(), id: \.bundle) { a in
                        let on = ScreenWatcher.userIgnored[a.bundle] != nil
                        Button((on ? "✓ " : "") + a.name) { watcher.setIgnored(a.bundle, name: a.name, !on) }
                    }
                }
                .controlSize(.small)
                .fixedSize()
            }
        }
        DisclosureGroup("Advanced & diagnostics", isExpanded: $showAdvanced) {
            VStack(alignment: .leading, spacing: 10) {
                if settings.screenWatch && settings.screenSuggest {
                    ToggleRow(label: "Ask on every switch it sees (testing, ~30s)", isOn: $settings.screenEverySwitch)
                }
                DisclosureGroup("Review learned labels (\(ScreenWatcher.suspiciousLabels.count))") {
                    LearnedLabelReviewView().padding(.vertical, 8)
                }
                .font(.system(size: 12))
                ToggleRow(label: "Keep screenshots for review on this Mac", isOn: $evidence.enabled)
                HStack {
                    Text("14 days · up to 1 GB · \(ByteCountFormatter.string(fromByteCount: Int64(evidence.storedBytes), countStyle: .file)) stored")
                        .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    Spacer()
                    Button("Delete", role: .destructive) { evidence.deleteAll() }
                        .controlSize(.small).disabled(evidence.count == 0)
                }
                if let error = evidence.lastError {
                    Text(error).font(.system(size: 11)).foregroundStyle(.orange)
                }
                let accepted = UserDefaults.standard.integer(forKey: ScreenCoach.acceptedKey)
                let declined = UserDefaults.standard.integer(forKey: ScreenCoach.declinedKey)
                if accepted + declined > 0 {
                    Text("Suggestions accepted: \(accepted) of \(accepted + declined)")
                        .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                }
                HStack {
                    Text("Prompt log").font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    Spacer()
                    Button("Show in Finder") {
                        if FileManager.default.fileExists(atPath: PromptLog.url.path) {
                            NSWorkspace.shared.activateFileViewerSelecting([PromptLog.url])
                        } else {
                            NSWorkspace.shared.open(PromptLog.url.deletingLastPathComponent())
                        }
                    }.controlSize(.small)
                }
            }
            .padding(.top, 6)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Color.secondaryText)
        Text("Read on-device with Apple Vision & Apple Intelligence. Passwords, Messages, Mail, WhatsApp, Telegram and FaceTime are never captured.")
            .font(.system(size: 11))
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct FocusModeSettings: View {
    let tags: [String]
    @ObservedObject private var modes = FocusModes.shared
    @AppStorage(FocusModes.enabledKey) private var enabled = true

    var body: some View {
        ToggleRow(label: "Set my Focus mode when I switch", isOn: $enabled)
        if enabled {
            let missing = FocusModes.modes.map(FocusModes.shortcutName).filter { !modes.installed.contains($0) }
            HStack {
                Text(missing.isEmpty ? (modes.lastResult.isEmpty ? "All shortcuts found" : modes.lastResult)
                     : "Missing shortcuts: " + missing.joined(separator: ", "))
                    .font(.system(size: 11)).foregroundStyle(missing.isEmpty ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Recheck") { modes.refreshInstalled() }.controlSize(.small)
            }
            ForEach(tags + ["Break"], id: \.self) { tag in
                HStack {
                    Text(tag).font(.system(size: 12))
                    Spacer()
                    Picker("", selection: Binding(get: { modes.mode(for: tag) }, set: { modes.setMode($0, for: tag) })) {
                        ForEach(FocusModes.modes, id: \.self) { Text($0).tag($0) }
                        Text("Leave as is").tag("")
                    }
                    .labelsHidden()
                    .fixedSize()
                    .controlSize(.small)
                }
            }
        }
        let scenes = (tags + ["Break"]).map(FocusModes.sceneName).filter { modes.installed.contains($0) }
        Text(scenes.isEmpty ? "Scenes: none yet" : "Scenes: " + scenes.joined(separator: ", "))
            .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
        Text("Scenes: a shortcut named “Scene Math”, “Scene Break” and so on runs when you switch to that category, e.g. a Home scene for the HomePod and lights, or a playlist.")
            .font(.system(size: 11))
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        Text("Runs your shortcut “Focus School” (Set Focus: School on) when a focus category or Class starts and “Focus Off” for everything else, including when you stop. With Share across devices on, your iPhone and iPad follow. A mode you set yourself stays until a switch wants a different one.")
            .font(.system(size: 11))
            .foregroundStyle(Color.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One grouped card per topic, title above (DESIGN.md: content cards, sentence case).
extension SettingsView {
    var leetCodeSyncText: String {
        let note = "Recent LeetCode accepts arrive in your Interview Prep inbox to rate in one click (never auto-marked Got it). Older solves import as unrated coverage."
        var lines: [String] = []
        if let status = prep.syncStatus {
            let time = status.at.formatted(date: .omitted, time: .shortened)
            if let error = status.error { lines.append("\(error) (\(time)).") }
            else if let p = status.profile {
                let queued = status.queued > 0 ? ", \(status.queued) queued to rate" : ""
                lines.append("LeetCode: \(p.solved) solved (\(p.easy) Easy, \(p.medium) Medium, \(p.hard) Hard). Synced \(time)\(queued).")
            }
        }
        if let h = prep.historyStatus {
            let time = h.at.formatted(date: .omitted, time: .shortened)
            if let history = h.history, history.signedIn {
                var line = "Chrome history at \(time): \(history.solved.count) solved, \(h.queued) queued, \(h.importedUnrated) unrated."
                if let error = h.error { line += " Stopped early: \(error)." }
                lines.append(line)
            } else if let error = h.error { lines.append("\(error) (\(time)).") }
        }
        return (lines + [note]).joined(separator: " ")
    }
}

private struct SettingsCard<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold)).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 10) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .contentCard()
        }
    }
}


/// Settings → Screen: recording what you type to AI tools.
struct AIChatSettingsRows: View {
    @ObservedObject private var chats = AIChatStore.shared
    @State private var importStatus = ""

    var body: some View {
        ToggleRow(label: "Record what I ask AI tools (word for word)", isOn: $chats.enabled)
        if chats.enabled {
            HStack(spacing: 6) {
                Text(chats.trusted ? "\(chats.weekCount) messages this week from ChatGPT, Claude, Claude Code and Codex"
                     : "ChatGPT and Claude windows need Accessibility permission; Claude Code and Codex are read from disk")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if !chats.trusted { Button("Grant…") { chats.requestAccess() }.controlSize(.small) }
            }
            HStack {
                Text(importStatus.isEmpty ? "Exports add exact times and phone chats" : importStatus)
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                Spacer()
                Button("Import ChatGPT or Claude export…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.allowedContentTypes = [.zip, .json, .folder]
                    guard panel.runModal() == .OK, let url = panel.url else { return }
                    importStatus = "Importing…"
                    Task { importStatus = await chats.importExport(url) }
                }.controlSize(.small)
            }
            Text("Only your own messages are kept, on this Mac, in Focus/ai-chats. Temporary and incognito chats are skipped.")
                .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
        }
    }
}

/// Settings → Tracking: recent Autopilot switches with 1-click Undo.
struct AutopilotSettingsView: View {
    @ObservedObject private var autopilot = AutopilotToast.shared

    var body: some View {
        if autopilot.recentSwitches.isEmpty {
            Text("Autonomous screen switches show a calm pill with Undo and 1-click Wrong? correction, and appear here for rollback.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(autopilot.recentSwitches.prefix(6)) { sw in
                    HStack(spacing: 8) {
                        Circle().fill(categoryColor(sw.accentCategory)).frame(width: 7, height: 7)
                        Text("\(sw.from ?? "Idle") → \(sw.to)")
                            .font(.system(size: 12, weight: .medium))
                        Text(sw.at.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(Color.secondaryText)
                        Spacer()
                        if sw.undone {
                            Text("Undone").font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                        } else {
                            Button("Undo") { autopilot.undo(id: sw.id) }
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Color.accentColor)
                                .buttonStyle(.plainHit)
                        }
                    }
                }
            }
        }
    }
}

/// Settings → Tools: compile `Focus/youtube/feed-log.jsonl` into a backtested personal taste profile.
struct YouTubeCompilerSettings: View {
    @ObservedObject private var compiler = YouTubeFilterCompiler.shared

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(compiler.datasetCounts.hides) hides · \(compiler.datasetCounts.opens) opens · \(compiler.datasetCounts.channels) hidden channels")
                    .font(.system(size: 12, weight: .medium))
                if let active = compiler.activeProfile {
                    Text("Active profile (\(active.model)) · \(active.hideChannels.count) channels, \(active.hideMarks.count) marks")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.good)
                } else {
                    Text("No compiled personal filter yet (using built-in rules).")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                }
            }
            Spacer()
            Button {
                Task { await compiler.compile() }
            } label: {
                if compiler.compiling {
                    ProgressView().controlSize(.small)
                } else {
                    Text("Compile from hides")
                }
            }
            .controlSize(.small)
            .disabled(compiler.compiling)
        }
        .onAppear { compiler.refreshCounts() }

        if let candidate = compiler.candidateProfile {
            VStack(alignment: .leading, spacing: 6) {
                Text("Ready to apply: \(candidate.rubric)")
                    .font(.system(size: 11.5))
                    .fixedSize(horizontal: false, vertical: true)
                if let bt = candidate.backtest {
                    Text("Backtest: caught \(bt.caughtHides)/\(bt.heldOutHides) held-out hides · \(bt.falsePositives.count) false positives on \(bt.heldOutOpens) opens.")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(bt.falsePositives.isEmpty ? Color.good : Color.orange)
                }
                HStack(spacing: 8) {
                    Button("Apply compiled filter") { compiler.applyCandidate() }
                        .controlSize(.small)
                        .buttonStyle(.borderedProminent)
                    Button("Discard") { compiler.reload() }
                        .controlSize(.small)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
        } else if compiler.activeProfile != nil {
            HStack {
                if let rubric = compiler.activeProfile?.rubric, !rubric.isEmpty {
                    Text(rubric)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(2)
                }
                Spacer()
                Button("Revert to built-in") { compiler.clearProfile() }
                    .controlSize(.small)
            }
        }

        if !compiler.status.isEmpty {
            Text(compiler.status)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
