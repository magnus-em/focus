import SwiftUI
import FocusCore

// MARK: - Corner Prompts (Liquid Glass, non-activating)

enum PomodoroPrompts {
    static func makeCard(
        event: PomodoroEvent,
        session: PomodoroSession,
        timer: TimerManager,
        tags: [String]
    ) -> AwayPromptModel {
        let cat = session.category
        let catColor = categoryColor(cat)
        let breakColor = TimerView.breakBlue

        switch event {
        case .roundCompleted(let round, let totalRounds, let breakMinutes):
            let remainingMins = max(1, Int((session.remainingTotalFocusSeconds / 60).rounded()))
            let totalText = PomodoroPlan.formatMinutes(session.totalTargetMinutes)
            let card = AwayPromptModel(
                icon: "cup.and.saucer.fill",
                title: "\(PomodoroPlan.formatMinutes(session.completedFocusMinutes)) of \(cat) done",
                subtitle: "Round \(round) of \(totalRounds) · \(PomodoroPlan.formatMinutes(remainingMins)) left of \(totalText)",
                question: "Take a \(breakMinutes)m break, or keep going. Focus keeps counting your real time either way.",
                keep: "Not now",
                options: [nil],
                tags: tags
            )
            card.hideMoreButton = true
            card.customActions = [
                AwayPromptModel.CustomAction(title: "Take \(breakMinutes)m break", color: breakColor, primary: false) {
                    timer.startPomodoroBreak()
                },
                AwayPromptModel.CustomAction(title: "+10m focus", color: catColor, primary: false) {
                    timer.extendPomodoroInterval(minutes: 10)
                },
                AwayPromptModel.CustomAction(title: "Skip break", color: .secondary, primary: true) {
                    timer.skipPomodoroBreak()
                },
            ]
            card.onKeep = { card.onClose?() }
            return card

        case .breakCompleted(let nextRound, let totalRounds):
            let remainingMins = max(1, Int((session.remainingTotalFocusSeconds / 60).rounded()))
            let shortCat = MenuBarDisplay.shortGroupName(cat)
            let card = AwayPromptModel(
                icon: "timer",
                title: "\(session.plan.breakMinutes)m break is up",
                subtitle: "Round \(min(nextRound, totalRounds)) of \(totalRounds) · \(PomodoroPlan.formatMinutes(remainingMins)) left of \(cat)",
                question: "Jump back in whenever you're ready. Your break keeps tracking until you switch.",
                keep: "Not now",
                options: [cat],
                tags: tags
            )
            card.hideMoreButton = true
            card.customActions = [
                AwayPromptModel.CustomAction(title: "Back to \(shortCat)", color: catColor, primary: false) {
                    timer.resumePomodoroWork()
                },
                AwayPromptModel.CustomAction(title: "+2m break", color: breakColor, primary: false) {
                    timer.extendPomodoroBreak(minutes: 2)
                },
                AwayPromptModel.CustomAction(title: "End Pomodoro", color: .secondary, primary: true) {
                    timer.endPomodoro()
                },
            ]
            card.onKeep = { card.onClose?() }
            return card

        case .commitmentCompleted(let totalMinutes, let roundsCompleted):
            let totalText = PomodoroPlan.formatMinutes(totalMinutes)
            let roundText = roundsCompleted > 1 ? "\(roundsCompleted) rounds finished" : "\(totalText) straight"
            let card = AwayPromptModel(
                icon: "checkmark.circle.fill",
                title: "\(totalText) of \(cat) complete",
                subtitle: "Commitment hit · \(roundText)",
                question: "Keep working as a normal count-up timer, take a break, or wrap up.",
                keep: nil,
                options: [cat],
                tags: tags
            )
            card.hideMoreButton = true
            card.customActions = [
                AwayPromptModel.CustomAction(title: "Keep counting up", color: Color.good, primary: false) {
                    timer.finishPomodoroAndKeepCountingUp()
                },
                AwayPromptModel.CustomAction(title: "Take a break", color: breakColor, primary: false) {
                    timer.finishPomodoroAndTakeBreak()
                },
                AwayPromptModel.CustomAction(title: "Stop & save", color: .secondary, primary: true) {
                    timer.finishPomodoroAndStop()
                },
            ]
            return card
        }
    }
}

// MARK: - Segmented Progress Bar

struct PomodoroSegmentedBar: View {
    let session: PomodoroSession
    let accent: Color
    var height: CGFloat = 6

    var body: some View {
        let segments = session.roundSegments
        HStack(spacing: 4) {
            ForEach(segments) { seg in
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.09))
                        Capsule()
                            .fill(session.phase == .completed ? Color.good : accent)
                            .frame(width: seg.progress > 0 ? max(height, geo.size.width * CGFloat(min(1, seg.progress))) : 0)
                    }
                }
                .frame(height: height)

                if session.plan.hasBreaks && seg.index < segments.count {
                    let isActiveBreak = session.isBreakPhase && session.activeBreakIndex == seg.index
                    let isPastBreak = seg.index < session.roundIndex
                    Circle()
                        .fill(
                            isActiveBreak
                                ? TimerView.breakBlue
                                : (isPastBreak ? TimerView.breakBlue.opacity(0.6) : Color.primary.opacity(0.18))
                        )
                        .frame(width: isActiveBreak ? height + 1 : height - 1,
                               height: isActiveBreak ? height + 1 : height - 1)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.completedFocusMinutes) of \(session.totalTargetMinutes) minutes complete")
    }
}

// MARK: - Active Pomodoro Card (Menu Bar Popover)

struct PomodoroStatusCard: View {
    @ObservedObject var timer: TimerManager
    /// Optional preview override for Design Gallery snapshots without mutating live timer state.
    var previewSession: PomodoroSession? = nil

    private var activeSession: PomodoroSession? {
        previewSession ?? timer.pomodoro
    }

    var body: some View {
        if let base = activeSession {
            TimerTicking(clock: timer.clock) {
                let s = previewSession ?? timer.pomodoro ?? base
                cardBody(s)
            }
        }
    }

    private func cardBody(_ s: PomodoroSession) -> some View {
        let catColor = categoryColor(s.category)
        let cardAccent: Color = switch s.phase {
        case .completed: Color.good
        case .breakPhase, .awaitingResume: TimerView.breakBlue
        case .awaitingBreak: TimerView.breakBlue
        case .work: catColor
        }

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 7) {
                Image(systemName: iconName(for: s))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(cardAccent)
                Text(headline(for: s))
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge = phaseBadge(for: s) {
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(cardAccent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(cardAccent.opacity(0.14)))
                }
                if s.phase != .completed {
                    Button("End") { timer.endPomodoro() }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .buttonStyle(.plainHit)
                        .help("End this Pomodoro commitment — your timer keeps counting up without stopping")
                }
            }

            PomodoroSegmentedBar(session: s, accent: catColor, height: 6)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(progressCaption(for: s))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            actionRow(for: s, catColor: catColor)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(cardAccent.opacity(0.085))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(cardAccent.opacity(0.18), lineWidth: 1)
                )
        )
    }

    private static let breakButtonBlue = Color(red: 0.20, green: 0.52, blue: 0.78)

    @ViewBuilder
    private func actionRow(for s: PomodoroSession, catColor: Color) -> some View {
        let shortCat = MenuBarDisplay.shortGroupName(s.category)
        HStack(spacing: 6) {
            if let hold = s.holdReason, hold != .paused, s.phase != .completed {
                pill("Back to \(shortCat)", tint: catColor, prominent: true) {
                    timer.resumePomodoroWork()
                }
                Spacer(minLength: 0)
            } else {
                switch s.phase {
                case .work:
                    pill("+5m", tint: .primary, prominent: false) {
                        timer.extendPomodoroInterval(minutes: 5)
                    }
                    if s.plan.hasBreaks {
                        pill("Break now", tint: TimerView.breakBlue, prominent: false, showDot: true) {
                            timer.startPomodoroBreak()
                        }
                    }
                    Spacer(minLength: 0)

                case .awaitingBreak:
                    pill("Take \(s.plan.breakMinutes)m break", tint: Self.breakButtonBlue, prominent: true) {
                        timer.startPomodoroBreak()
                    }
                    pill("+10m", tint: catColor, prominent: false, showDot: true) {
                        timer.extendPomodoroInterval(minutes: 10)
                    }
                    pill("Skip", tint: .primary, prominent: false) {
                        timer.skipPomodoroBreak()
                    }
                    Spacer(minLength: 0)

                case .breakPhase:
                    pill("Back to \(shortCat)", tint: catColor, prominent: false, showDot: true) {
                        timer.resumePomodoroWork()
                    }
                    pill("+2m break", tint: TimerView.breakBlue, prominent: false, showDot: true) {
                        timer.extendPomodoroBreak(minutes: 2)
                    }
                    Spacer(minLength: 0)

                case .awaitingResume:
                    pill("Back to \(shortCat)", tint: catColor, prominent: true) {
                        timer.resumePomodoroWork()
                    }
                    pill("+2m", tint: TimerView.breakBlue, prominent: false, showDot: true) {
                        timer.extendPomodoroBreak(minutes: 2)
                    }
                    Spacer(minLength: 0)

                case .completed:
                    pill("Keep counting up", tint: Color.good, prominent: true) {
                        timer.finishPomodoroAndKeepCountingUp()
                    }
                    pill("Break", tint: TimerView.breakBlue, prominent: false, showDot: true) {
                        timer.finishPomodoroAndTakeBreak()
                    }
                    pill("Stop", tint: .primary, prominent: false) {
                        timer.finishPomodoroAndStop()
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func pill(_ title: String, tint: Color, prominent: Bool, showDot: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if showDot && !prominent {
                    Circle().fill(tint).frame(width: 6, height: 6)
                }
                Text(title)
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(
                Capsule().fill(prominent ? tint : (tint == .primary ? Color.primary.opacity(0.08) : tint.opacity(0.18)))
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plainHit)
    }

    private func iconName(for s: PomodoroSession) -> String {
        if let hold = s.holdReason, hold != .paused, s.phase != .completed { return "pause.circle.fill" }
        switch s.phase {
        case .work: return "timer"
        case .awaitingBreak, .breakPhase: return "cup.and.saucer.fill"
        case .awaitingResume: return "arrow.uturn.backward.circle.fill"
        case .completed: return "checkmark.circle.fill"
        }
    }

    private func headline(for s: PomodoroSession) -> String {
        if case .switchedCategory(let other) = s.holdReason, s.phase != .completed {
            return "Paused (in \(other.isEmpty ? "another block" : other))"
        }
        if s.holdReason == .away, s.phase != .completed {
            return "Paused while away · \(s.category)"
        }
        if s.holdReason == .unscheduledBreak, s.phase != .completed {
            return "Paused on break · \(s.category)"
        }
        let total = PomodoroPlan.formatMinutes(s.totalTargetMinutes)
        switch s.phase {
        case .work:
            return "\(total) \(s.category)"
        case .awaitingBreak:
            return "Round \(s.roundIndex) done · break ready"
        case .breakPhase:
            return "\(s.plan.breakMinutes)m break · \(s.category)"
        case .awaitingResume:
            return "Break up · back to \(s.category)"
        case .completed:
            return "\(total) of \(s.category) complete"
        }
    }

    private func phaseBadge(for s: PomodoroSession) -> String? {
        switch s.phase {
        case .completed:
            return "Done"
        case .breakPhase, .awaitingResume:
            return "Break"
        case .work, .awaitingBreak:
            return s.totalRoundsEstimate > 1 ? "Round \(s.roundIndex)/\(s.totalRoundsEstimate)" : nil
        }
    }

    private func progressCaption(for s: PomodoroSession) -> String {
        let done = PomodoroPlan.formatMinutes(s.completedFocusMinutes)
        let total = PomodoroPlan.formatMinutes(s.totalTargetMinutes)
        switch s.phase {
        case .work:
            if s.holdReason == .paused {
                return "\(done) of \(total) done · paused"
            }
            return "\(done) of \(total) done · \(s.plan.cadenceLabel)"
        case .awaitingBreak:
            let extra = max(0, Int(s.overtimeSeconds / 60))
            let extraText = extra > 0 ? " · +\(extra)m extra" : ""
            return "\(done) of \(total) done\(extraText)"
        case .breakPhase:
            let nextRound = min(s.roundIndex + 1, s.totalRoundsEstimate)
            return "\(done) of \(total) done · Round \(nextRound) next"
        case .awaitingResume:
            let extra = max(0, Int(s.overtimeSeconds / 60))
            let extraText = extra > 0 ? " (+\(extra)m past \(s.plan.breakMinutes)m)" : ""
            return "\(done) of \(total) done\(extraText)"
        case .completed:
            let extra = max(0, Int(s.overtimeSeconds / 60))
            return extra > 0 ? "Target hit · +\(extra)m counting up" : "Target hit · day total keeps counting up"
        }
    }
}

// MARK: - Pomodoro Composer (Inline in Popover & Sheet/Popover in Sidebar)

struct PomodoroComposerView: View {
    @ObservedObject var timer: TimerManager
    @ObservedObject var settings: AppSettings
    var onClose: () -> Void
    var compact: Bool = true

    @State private var selectedCategory: String = ""
    @State private var totalMinutes: Int = 60
    @State private var intervalMinutes: Int = 30
    @State private var breakMinutes: Int = 5
    @State private var includeElapsed: Bool = false
    @State private var initialized = false

    private let totalChoices = [25, 30, 45, 60, 90, 120]
    private let intervalChoices = [0, 25, 30, 45, 50]
    private let breakChoices = [5, 10, 15]

    private var focusTags: [String] {
        let life = Set(settings.lifeTags)
        return settings.tags.filter { !life.contains($0) }
    }

    private var effectiveCategory: String {
        if !selectedCategory.isEmpty { return selectedCategory }
        if timer.isActive, !timer.isOnBreak, !timer.currentLabel.isEmpty, !FocusCategories.isLife(timer.currentLabel) {
            return timer.currentLabel
        }
        return focusTags.first ?? timer.autoLabel()
    }

    private var currentPlan: PomodoroPlan {
        PomodoroPlan(
            totalFocusMinutes: totalMinutes,
            intervalMinutes: intervalMinutes,
            breakMinutes: breakMinutes
        )
    }

    private var accent: Color {
        categoryColor(effectiveCategory)
    }

    private var runningMatchingMinutes: Int {
        guard timer.isActive, !timer.isOnBreak,
              timer.currentLabel.caseInsensitiveCompare(effectiveCategory) == .orderedSame else { return 0 }
        let mins = Int(timer.currentElapsedSeconds / 60)
        return mins >= 1 && mins < totalMinutes ? mins : 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Commit to a focus block")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Timed rounds & breaks — day total still counts up.")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 6)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.secondaryText)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)
                .help("Close Pomodoro setup")
                .accessibilityLabel("Close")
            }

            // 1-tap presets
            HStack(spacing: 5) {
                ForEach(PomodoroPreset.defaults) { preset in
                    let isSelected = currentPlan == preset.plan
                    Button {
                        totalMinutes = preset.plan.totalFocusMinutes
                        intervalMinutes = preset.plan.intervalMinutes
                        breakMinutes = preset.plan.breakMinutes > 0 ? preset.plan.breakMinutes : 5
                    } label: {
                        VStack(spacing: 1) {
                            Text(preset.title)
                                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                                .lineLimit(1)
                            Text(preset.subtitle)
                                .font(.system(size: 9.5))
                                .foregroundStyle(isSelected ? accent.opacity(0.9) : Color.secondaryText)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSelected ? accent.opacity(0.16) : Color.primary.opacity(0.055))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(isSelected ? accent.opacity(0.45) : .clear, lineWidth: 1)
                                )
                        )
                        .foregroundStyle(isSelected ? accent : Color.primary)
                    }
                    .buttonStyle(.plainHit)
                }
            }

            // Category picker (when multiple focus categories exist)
            if focusTags.count > 1 {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Category")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                    FlowLayout(spacing: 5) {
                        ForEach(focusTags, id: \.self) { tag in
                            let selected = effectiveCategory == tag
                            let c = categoryColor(tag)
                            Button {
                                selectedCategory = tag
                                includeElapsed = false
                            } label: {
                                HStack(spacing: 4) {
                                    Circle().fill(c).frame(width: 6, height: 6)
                                    Text(tag)
                                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(selected ? c : Color.primary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule()
                                        .fill(selected ? c.opacity(0.16) : Color.primary.opacity(0.05))
                                        .overlay(Capsule().strokeBorder(selected ? c.opacity(0.45) : .clear, lineWidth: 1))
                                )
                            }
                            .buttonStyle(.plainHit)
                        }
                    }
                }
            }

            // Total duration strip
            pickerRow(label: "Total") {
                ForEach(totalChoices, id: \.self) { mins in
                    optionChip(
                        PomodoroPlan.formatMinutes(mins),
                        selected: totalMinutes == mins
                    ) {
                        totalMinutes = mins
                        if intervalMinutes >= mins { intervalMinutes = 0 }
                    }
                }
            }

            // Break cadence strip
            pickerRow(label: "Break every") {
                ForEach(intervalChoices, id: \.self) { mins in
                    let disabled = mins > 0 && mins >= totalMinutes
                    let selected = (mins == 0 && !currentPlan.hasBreaks) || (mins > 0 && currentPlan.hasBreaks && intervalMinutes == mins)
                    optionChip(
                        mins == 0 ? "None" : "\(mins)m",
                        selected: selected,
                        disabled: disabled
                    ) {
                        intervalMinutes = mins
                        if mins > 0 && breakMinutes <= 0 { breakMinutes = 5 }
                    }
                }
            }

            // Break length strip (only when breaks are enabled)
            if currentPlan.hasBreaks {
                pickerRow(label: "Break") {
                    ForEach(breakChoices, id: \.self) { mins in
                        optionChip("\(mins)m", selected: breakMinutes == mins) {
                            breakMinutes = mins
                        }
                    }
                }
            }

            if runningMatchingMinutes > 0 {
                Toggle(isOn: $includeElapsed) {
                    Text("Include \(runningMatchingMinutes)m already worked on \(effectiveCategory)")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondaryText)
                }
                .toggleStyle(.checkbox)
                .controlSize(.small)
            }

            // Plain-English preview + Primary start CTA
            Text(currentPlan.plainEnglishDescription)
                .font(.system(size: 11))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                timer.startPomodoro(
                    category: effectiveCategory,
                    plan: currentPlan,
                    includeCurrentElapsed: includeElapsed
                )
                onClose()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "timer")
                        .font(.system(size: 12, weight: .semibold))
                    Text(startButtonTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Capsule().fill(accent))
                .contentShape(Capsule())
            }
            .buttonStyle(.plainHit)
        }
        .padding(compact ? 11 : 14)
        .background(
            Group {
                if compact {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.045))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        )
                }
            }
        )
        .onAppear {
            guard !initialized else { return }
            initialized = true
            let plan = settings.defaultPomodoroPlan
            totalMinutes = plan.totalFocusMinutes
            intervalMinutes = plan.intervalMinutes
            breakMinutes = plan.breakMinutes > 0 ? plan.breakMinutes : 5
            if timer.isActive, !timer.isOnBreak, !timer.currentLabel.isEmpty, !FocusCategories.isLife(timer.currentLabel) {
                selectedCategory = timer.currentLabel
            } else if timer.labelPickedByHand, !timer.currentLabel.isEmpty, !FocusCategories.isLife(timer.currentLabel) {
                selectedCategory = timer.currentLabel
            } else {
                selectedCategory = focusTags.first ?? timer.autoLabel()
            }
        }
    }

    private var startButtonTitle: String {
        let total = PomodoroPlan.formatMinutes(currentPlan.totalFocusMinutes)
        let shortCat = MenuBarDisplay.shortGroupName(effectiveCategory)
        if currentPlan.hasBreaks {
            return "Start \(total) \(shortCat) · \(currentPlan.intervalMinutes)/\(currentPlan.breakMinutes)"
        }
        return "Start \(total) of \(shortCat)"
    }

    private func pickerRow<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.secondaryText)
                .frame(width: 64, alignment: .leading)
                .lineLimit(1)
            HStack(spacing: 4) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func optionChip(_ title: String, selected: Bool, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium).monospacedDigit())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .foregroundStyle(disabled ? Color.secondaryText.opacity(0.35) : (selected ? accent : Color.primary))
                .padding(.horizontal, 6.5)
                .frame(height: 24)
                .background(
                    Capsule()
                        .fill(selected ? accent.opacity(0.16) : Color.primary.opacity(0.055))
                        .overlay(Capsule().strokeBorder(selected ? accent.opacity(0.42) : .clear, lineWidth: 1))
                )
        }
        .buttonStyle(.plainHit)
        .disabled(disabled)
    }
}

// MARK: - Compact Sidebar Pomodoro Card (Dashboard Sidebar)

struct SidebarPomodoroMiniCard: View {
    @ObservedObject var timer: TimerManager

    var body: some View {
        if let base = timer.pomodoro {
            TimerTicking(clock: timer.clock) {
                let s = timer.pomodoro ?? base
                miniBody(s)
            }
        }
    }

    private func miniBody(_ s: PomodoroSession) -> some View {
        let catColor = categoryColor(s.category)
        let tint: Color = switch s.phase {
        case .completed: Color.good
        case .awaitingBreak, .breakPhase, .awaitingResume: TimerView.breakBlue
        case .work: catColor
        }

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: s.phase == .completed ? "checkmark.circle.fill" : (s.isBreakPhase ? "cup.and.saucer.fill" : "timer"))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(tint)
                Text(miniHeadline(s))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button { timer.endPomodoro() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(Color.secondaryText)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.plainHit)
                .help("End Pomodoro commitment — keeps counting up")
                .accessibilityLabel("End Pomodoro")
            }

            PomodoroSegmentedBar(session: s, accent: catColor, height: 5)

            HStack(spacing: 5) {
                Text("\(PomodoroPlan.formatMinutes(s.completedFocusMinutes)) / \(PomodoroPlan.formatMinutes(s.totalTargetMinutes))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(Color.secondaryText)
                Spacer(minLength: 2)
                if s.holdReason != nil && s.holdReason != .paused && s.phase != .completed {
                    miniAction("Resume", tint: catColor, prominent: true) { timer.resumePomodoroWork() }
                } else {
                    switch s.phase {
                    case .work:
                        miniAction("+5m", tint: .primary, prominent: false) { timer.extendPomodoroInterval(minutes: 5) }
                    case .awaitingBreak:
                        miniAction("\(s.plan.breakMinutes)m break", tint: TimerView.breakBlue, prominent: true) { timer.startPomodoroBreak() }
                    case .breakPhase, .awaitingResume:
                        miniAction("Back", tint: catColor, prominent: s.phase == .awaitingResume) { timer.resumePomodoroWork() }
                    case .completed:
                        miniAction("Keep up", tint: Color.good, prominent: true) { timer.finishPomodoroAndKeepCountingUp() }
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tint.opacity(0.085))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.18), lineWidth: 0.8)
                )
        )
    }

    private func miniHeadline(_ s: PomodoroSession) -> String {
        if let hold = s.holdReason, hold != .paused, s.phase != .completed {
            return "Pomodoro paused"
        }
        switch s.phase {
        case .work:
            return s.totalRoundsEstimate > 1 ? "Round \(s.roundIndex) of \(s.totalRoundsEstimate)" : "\(PomodoroPlan.formatMinutes(s.totalTargetMinutes)) sprint"
        case .awaitingBreak:
            return "Break ready"
        case .breakPhase:
            return "\(s.plan.breakMinutes)m break"
        case .awaitingResume:
            return "Break up"
        case .completed:
            return "Commitment met!"
        }
    }

    private func miniAction(_ title: String, tint: Color, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(prominent ? .white : Color.primary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Capsule().fill(prominent ? tint : (tint == .primary ? Color.primary.opacity(0.08) : tint.opacity(0.18))))
        }
        .buttonStyle(.plainHit)
    }
}
