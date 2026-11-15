import SwiftUI
import UniformTypeIdentifiers
import CloudKit
import FocusCore

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var timer: TimerManager
    @ObservedObject var store: SessionStore
    @ObservedObject var leetCode: LeetCodeStore
    @ObservedObject private var bridge = BrowserBridge.shared
    @ObservedObject private var reader = ReaderStore.shared
    @State private var readerToken = ""
    var openOnboarding: (() -> Void)? = nil
    @Environment(\.modelContext) private var modelContext
    @State private var showResetConfirm = false
    @State private var newSourceText = ""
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
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SettingsCard("Focus") {
                    IntervalRow(label: "Focus block length", value: $settings.workMinutes, range: 5...90, step: 5, unit: "min")
                    IntRow(label: "Daily goal", value: $settings.dailyGoal, range: 0...12, suffix: "h", zeroLabel: "Off")
                }

                SettingsCard("Categories") {
                    CategoriesEditor(settings: settings, store: store)
                }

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

                SettingsCard("AI") {
                    CoachSettings()
                }

                SettingsCard("Commitment") {
                    ToggleRow(label: "Daily commitment prompt", isOn: $settings.commitmentEnabled)
                    if settings.commitmentEnabled {
                        Text("You'll be prompted each morning to write your commitment for the day.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        ToggleRow(label: "Evening check-in", isOn: $settings.commitmentReviewReminder)
                        if settings.commitmentReviewReminder {
                            HStack {
                                Text("Remind me at")
                                    .font(.system(size: 12, weight: .medium))
                                Spacer()
                                DatePicker("", selection: timeBinding(\.commitmentReviewMinutes), displayedComponents: .hourAndMinute)
                                    .labelsHidden()
                                    .datePickerStyle(.field)
                                    .fixedSize()
                            }
                            Text("A notification asks whether you kept today's commitment. Answer Yes/No right from the banner.")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                SettingsCard("Screen") {
                    ScreenSettings(settings: settings)
                }

                SettingsCard("Focus modes") {
                    FocusModeSettings(tags: settings.tags)
                }

                SettingsCard("Away & gaps") {
                    ToggleRow(label: "Ask when I come back", isOn: $settings.awayPrompts)
                    if settings.awayPrompts {
                        IntRow(label: "After being away", value: $settings.awayPromptMinutes, range: 5...120, suffix: "min")
                    }
                    ToggleRow(label: "Nudge when nothing's running", isOn: $settings.idleNudge)
                    ToggleRow(label: "Overnight blocks become Sleep", isOn: $settings.autoSleepOvernight)
                    Text("Away = screen locked, display off, Mac asleep, or no keyboard/mouse for 10 min. A card asks what that time was; nothing changes unless you pick something. One exception: a block left running through the night becomes Sleep for the hours no Mac, iPhone or iPad was used (3h+ over 1–6 AM), with Undo.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard("Recall") {
                    ToggleRow(label: "Recall prompt after focus", isOn: $settings.recallAfterSession)
                    if settings.recallAfterSession {
                        IntRow(label: "For blocks of at least", value: $settings.recallMinMinutes, range: 5...120, suffix: "min")
                    }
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
                    IntRow(label: "Max reviews per day", value: $settings.recallDailyCap, range: 3...60)
                    Text("After a focus block, write what you learned from memory. Cards come back after 1, 3, 7, 14, 30 days. ⌃⌥⌘; opens Recall.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        SecureField(claudeKeySet ? "Claude API key saved" : "Claude API key (optional)", text: $claudeKey)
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
                    Text("With a key, Claude checks your recall, drafts cards, grades answers and gives hints. Stored in the Keychain.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SettingsCard("LeetCode") {
                    Stepper("Problems per day: \(settings.leetCodeDailyGoal)", value: $settings.leetCodeDailyGoal, in: 1...30)
                    Stepper(settings.leetCodeMinutesGoal > 0 ? "Focused minutes per day: \(settings.leetCodeMinutesGoal)" : "Focused time goal: none",
                            value: $settings.leetCodeMinutesGoal, in: 0...360, step: 15)
                    HStack {
                        Text("LeetCode username")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        TextField("username", text: $settings.leetCodeUsername)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 130)
                            .onSubmit { Task { await leetCode.syncNow() } }
                        Button(leetCode.syncing ? "Syncing…" : "Sync now") { Task { await leetCode.syncNow() } }
                            .controlSize(.small)
                            .disabled(leetCode.syncing || settings.leetCodeUsername.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Text(leetCodeSyncText)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Interview prep starting target: 2 focused hours, 3 new problems and 1 redo from memory. Prioritize Mediums and review mistakes.")
                        .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    ToggleRow(label: "Evening nudge if under goal", isOn: $settings.leetCodeNudge)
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
                        Text("Only fires if you're below today's LeetCode problem goal — and warns when your streak is on the line.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                SettingsCard("Behavior") {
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

                    Text("⌃⌥⌘J switcher · ⌃⌥⌘U I O P M , . / switch category · ⌃⌥⌘L break · ⌃⌥⌘0 stop · ⌃⌥⌘; recall")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)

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
                }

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

                SettingsCard("Read later") {
                    HStack {
                        Text("\(reader.items.count) saved · \(reader.inboxCount) in the Inbox")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                        Spacer()
                        Button("Open reading list") { ReaderWindowController.shared.open() }
                            .controlSize(.small)
                    }
                    Text("The block page's \u{201C}Save for later\u{201D}, the extension's toolbar button, right-click \u{2192} Save to reading list and \u{2325}R save the page into Focus's own reading list, with the article text taken from your signed-in browser.")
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
                    Text(reader.importStatus ?? "Imports everything in Reader (not the RSS feed) with its text and highlights. If the API no longer answers, export a CSV in Reader (Preferences \u{2192} Export) or your highlights at readwise.io/export and import that. Running it twice doesn't duplicate anything.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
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

                SettingsCard("Interview") {
                    if let date = settings.interviewDate {
                        HStack {
                            Text("Target date")
                                .font(.system(size: 12, weight: .medium))
                            Spacer()
                            DatePicker(
                                "",
                                selection: Binding(get: { date }, set: { settings.interviewDate = $0 }),
                                in: Date()...,
                                displayedComponents: .date
                            )
                            .labelsHidden()
                            .controlSize(.small)

                            Button {
                                settings.interviewDate = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundStyle(.tertiary)
                                    .iconTarget()
                            }
                            .buttonStyle(.plainHit)
                            .padding(-11)
                        }
                    } else {
                        Button {
                            // Default to 4 months from now
                            settings.interviewDate = Calendar.current.date(byAdding: .month, value: 4, to: Date())
                        } label: {
                            HStack {
                                Image(systemName: "calendar.badge.plus")
                                Text("Set interview date")
                            }
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plainHit)
                    }
                }

                SettingsCard("Practice mode") {
                    PracticeNewCapRow()
                }

                SettingsCard("Problem goals") {
                    HStack {
                        Spacer()
                        Text("Daily").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary).frame(width: 72, alignment: .trailing)
                        Text("Weekly").font(.system(size: 10, weight: .medium)).foregroundStyle(.tertiary).frame(width: 72, alignment: .trailing)
                    }
                    ProblemGoalRow(label: "Quant", daily: $settings.quantGoal, weekly: $settings.quantWeeklyGoal)
                    ProblemGoalRow(label: "SWE", daily: $settings.sweGoal, weekly: $settings.sweWeeklyGoal)
                    HStack {
                        Text("Homework").font(.system(size: 12, weight: .medium))
                        Spacer()
                        InlineIntField(value: $settings.homeworkDailyGoal).frame(width: 72)
                        Text("—").font(.system(size: 11)).foregroundStyle(.tertiary).frame(width: 72, alignment: .trailing)
                    }
                }

                SettingsCard("Problem sources") {
                    VStack(spacing: 5) {
                        ForEach(settings.problemSources, id: \.self) { source in
                            HStack {
                                Text(source)
                                    .font(.system(size: 12, weight: .medium))
                                Spacer()
                                Button {
                                    settings.problemSources.removeAll { $0 == source }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(.tertiary)
                                        .iconTarget(28, height: 18)
                                }
                                .buttonStyle(.plainHit)
                                .padding(.horizontal, -9).padding(.vertical, -4)
                            }
                        }

                        HStack(spacing: 6) {
                            TextField("New source…", text: $newSourceText)
                                .font(.system(size: 12))
                                .textFieldStyle(.plain)
                                .onSubmit { addSource() }
                            if !newSourceText.isEmpty {
                                Button("Add") { addSource() }
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .buttonStyle(.plainHit)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.06))
                        .cornerRadius(7)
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
                    Text("Removes only rows matching another row on time-to-the-second, type, label, AND duration. Use if Mac/iPad show a doubled session.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 10)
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
            .padding(.vertical, 14)
            .padding(.horizontal, 20)
        }
        .onChange(of: settings.workMinutes)       { _, _ in timer.applySettings() }
        .onChange(of: settings.shortBreakMinutes) { _, _ in timer.applySettings() }
    }

    private func addSource() {
        let t = newSourceText.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !settings.problemSources.contains(t) else { newSourceText = ""; return }
        settings.problemSources.append(t)
        newSourceText = ""
    }

    // MARK: - iCloud probe

    private func probeSync() {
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

private struct SectionLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 15, weight: .semibold))
            .padding(.top, 4)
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

private struct ProblemGoalRow: View {
    let label: String
    @Binding var daily: Int
    @Binding var weekly: Int

    var body: some View {
        HStack {
            Text(label).font(.system(size: 13))
            Spacer()
            InlineIntField(value: $daily).frame(width: 72)
            InlineIntField(value: $weekly).frame(width: 72)
        }
    }
}

private struct InlineIntField: View {
    @Binding var value: Int
    @State private var text: String = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 3) {
            TextField("0", text: $text)
                .font(.system(size: 13).monospacedDigit())
                .multilineTextAlignment(.trailing)
                .frame(width: 36)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onSubmit { commit() }
                .onChange(of: isFocused) { _, focused in if !focused { commit() } }
            Text("probs").font(.system(size: 9)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.secondary.opacity(0.08))
        .cornerRadius(6)
        .onAppear { text = "\(value)" }
        .onChange(of: value) { _, _ in text = "\(value)" }
    }

    private func commit() {
        if let v = Int(text.trimmingCharacters(in: .whitespaces)) {
            value = max(0, v)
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

/// Daily-new-problem cap stepper for Practice Mode. Persisted via the
/// same @AppStorage key the idle screen reads (`practice.dailyNewCap`).
private struct PracticeNewCapRow: View {
    @AppStorage("practice.dailyNewCap") private var cap: Int = 5

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("New problems per day").font(.system(size: 12, weight: .medium))
                Text("Cap on fresh familiarizations. Reviews don't count toward this.")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
            }
            Spacer()
            Stepper(value: $cap, in: 1...20) {
                Text("\(cap)")
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .frame(width: 24, alignment: .trailing)
            }
            .controlSize(.small)
            .labelsHidden()
        }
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
                            if life { if !isLife { settings.lifeTags.append(tag) } }
                            else { settings.lifeTags.removeAll { $0 == tag } }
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
                    Button("Move up") { settings.tags.swapAt(i, i - 1) }.disabled(i == 0)
                    Button("Move down") { settings.tags.swapAt(i, i + 1) }.disabled(i == settings.tags.count - 1)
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
            Text("Right-click a category to reorder or remove it.")
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .confirmationDialog("Remove \(removing ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) {
                if let tag = removing {
                    settings.tags.removeAll { $0 == tag }
                    settings.lifeTags.removeAll { $0 == tag }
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
        guard !t.isEmpty, !settings.tags.contains(t) else { return }
        settings.tags.append(t)
    }

    private func hours(_ m: Double) -> String {
        m >= 60 ? "\(Int(m / 60))h" : m > 0 ? "\(Int(m))m" : ""
    }
}

private struct CoachSettings: View {
    @AppStorage(Coach.enabledKey) private var enabled = false
    @AppStorage(Coach.capKey) private var cap = 5.0
    @State private var spent: Double?
    @State private var hasKey = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ToggleRow(label: "Cloud AI (xAI Grok)", isOn: $enabled)
            Text(Coach.consent)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Stepper(value: $cap, in: 1...20, step: 1) {
                Text("Daily limit $\(Int(cap))").font(.system(size: 12, weight: .medium))
            }
            Text(!hasKey ? "No xAI key in the Keychain (service \(XAIKey.service))."
                 : spent.map { String(format: "Spent today: $%.2f", $0) } ?? "")
                .font(.system(size: 10.5))
                .foregroundStyle(Color.secondaryText)
        }
        .task {
            hasKey = XAIKey.load() != nil
            spent = await Coach.budget.spent()
        }
        .onChange(of: cap) { Task { await Coach.budget.setCap(cap) } }
    }
}

private struct ScreenSettings: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var watcher = ScreenWatcher.shared
    @ObservedObject private var calendar = ClassCalendar.shared
    @ObservedObject private var evidence = ScreenEvidenceStore.shared

    var body: some View {
        ToggleRow(label: "Watch what's on screen", isOn: $settings.screenWatch)
        DisclosureGroup("Review learned labels (\(ScreenWatcher.suspiciousLabels.count))") {
            LearnedLabelReviewView().padding(.vertical, 8)
        }
        .font(.system(size: 13))
        ToggleRow(label: "Keep screenshots for review on this Mac", isOn: $evidence.enabled)
        HStack {
            Text("14 days · up to 1 GB · \(ByteCountFormatter.string(fromByteCount: Int64(evidence.storedBytes), countStyle: .file)) stored")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
            Spacer()
            Button("Delete screenshots", role: .destructive) { evidence.deleteAll() }
                .controlSize(.small).disabled(evidence.count == 0)
        }
        Text(evidence.enabled ? "New screenshots continue while watching is on. Private and ignored apps are excluded."
             : "Screenshot saving is off. Existing review images stay until they expire or you delete them.")
            .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
        if let error = evidence.lastError {
            Text(error).font(.system(size: 11)).foregroundStyle(.orange)
        }
        if settings.screenWatch {
            ToggleRow(label: "Suggest switching categories", isOn: $settings.screenSuggest)
            if settings.screenSuggest {
                IntRow(label: "After the screen shows it for", value: $settings.screenSuggestMinutes, range: 1...20, suffix: "min")
                ToggleRow(label: "Switch focus categories on its own for windows I've labeled", isOn: $settings.screenAutoSwitch)
                ToggleRow(label: "Ask on every switch it sees (testing, ~30s)", isOn: $settings.screenEverySwitch)
                ToggleRow(label: "Switch without asking, with Undo", isOn: $settings.screenAutoAlways)
                if !settings.screenAutoAlways {
                    ToggleRow(label: "Switch without asking until 4 AM, with Undo", isOn: Binding(
                        get: { settings.screenAutoAll },
                        set: { settings.screenAutoAllUntil = $0 ? AppSettings.nextFourAM().timeIntervalSince1970 : 0 }))
                }
                Text("Leaving focus for something else switches after 8 min of it, backdated; shorter side trips stay in the block and count as distractions on the Insights page.")
                    .font(.system(size: 11)).foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                ToggleRow(label: "Offer to go back when Messages or a feed interrupts study", isOn: $settings.distractionNudge)
                ToggleRow(label: "Count time without a distraction in the menu bar", isOn: $settings.menuBarStreak)
                if settings.menuBarStreak {
                    ToggleRow(label: "Show what Focus thinks you're doing next to it", isOn: $settings.menuBarReading)
                }
            }
            AIChatSettingsRows()
            HStack {
                Text("Insights: goals, where effort went, distractions to the second (⌃⌥⌘G)")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                Spacer()
                Button("Open Insights") { InsightsWindowController.shared.open() }.controlSize(.small)
            }
            HStack(spacing: 6) {
                Text(watcher.status).font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                Spacer()
                if watcher.status.hasPrefix("Needs") {
                    Button("Grant…") { watcher.requestPermission() }.controlSize(.small)
                }
            }
            Text("Classes: \(calendar.status)")
                .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            let accepted = UserDefaults.standard.integer(forKey: ScreenCoach.acceptedKey)
            let declined = UserDefaults.standard.integer(forKey: ScreenCoach.declinedKey)
            if accepted + declined > 0 {
                Text("Suggestions accepted: \(accepted) of \(accepted + declined)")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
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
            HStack {
                Text("Prompt log: each card, what it was based on, your answer")
                    .font(.system(size: 12)).foregroundStyle(Color.secondaryText)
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
        Text("Every 15s and on each app switch, the front window is read on-device with Apple Vision and labeled by Apple Intelligence. Review screenshots stay on this Mac for up to seven days when enabled; titles and summaries stay for 30 days. The prompt log keeps the page text behind switch cards for 14 days. Passwords, Messages, Mail, WhatsApp, Telegram and FaceTime are never captured. Picking \"Still X\" teaches it.")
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
        let note = "Problems LeetCode accepted that aren't logged here are added, dated when you submitted: every hour from your public profile (last 20 accepts), and daily from the Focus Chrome extension using your LeetCode login (all of them)."
        var lines: [String] = []
        if let status = leetCode.syncStatus {
            let time = status.at.formatted(date: .omitted, time: .shortened)
            if let error = status.error { lines.append("\(error) (\(time)).") }
            else if let p = status.profile {
                let logged = status.logged > 0 ? ", logged \(status.logged)" : ""
                lines.append("LeetCode: \(p.solved) solved (\(p.easy) Easy, \(p.medium) Medium, \(p.hard) Hard). Here: \(leetCode.uniqueSolved). Synced \(time)\(logged).")
            }
        }
        if let h = leetCode.historyStatus {
            let time = h.at.formatted(date: .omitted, time: .shortened)
            if let history = h.history, history.signedIn {
                var line = "Full history via Chrome at \(time): \(history.solved.count) solved, logged \(h.logged)."
                if !history.undated.isEmpty { line += " \(history.undated.count) solved with no accepted submission to date them." }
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
