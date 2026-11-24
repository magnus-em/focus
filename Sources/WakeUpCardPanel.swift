import AppKit
import FocusCore
import SwiftUI

/// Calm, non-stealing floating Liquid-Glass Wake-Up Card shown after returning to the Mac.
/// Asks "How long do you have?" (auto-defaulted from Calendar), displays the precomputed
/// optimal sequence for that exact window, and launches Step 1 in a single click.
@MainActor
final class WakeUpCardController {
    static let shared = WakeUpCardController()
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?

    var isVisible: Bool { panel?.isVisible == true }

    func show(awayMinutes: Int? = nil) {
        dismissWork?.cancel()
        panel?.orderOut(nil)

        let store = StrategistStore.shared
        store.refreshDeterministic(selectRecommendedBucket: true)

        let view = WakeUpCardView(
            store: store,
            awayMinutes: awayMinutes,
            onDismiss: { [weak self] in self?.dismiss() }
        )
        let hc = NSHostingController(rootView: view)
        let p = NSPanel(contentViewController: hc)
        p.styleMask = [.borderless, .nonactivatingPanel]
        p.isFloatingPanel = true
        p.level = .floating
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let size = NSSize(width: 400, height: 390)
        p.setContentSize(size)
        if let screen = NSScreen.underMouse ?? NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 20, y: vf.maxY - size.height - 22))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.22
            p.animator().alphaValue = 1
        }
        panel = p

        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 90, execute: work)
    }

    func dismiss() {
        dismissWork?.cancel()
        dismissWork = nil
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 0
        }, completionHandler: {
            p.orderOut(nil)
        })
    }
}

struct WakeUpCardView: View {
    @ObservedObject var store: StrategistStore
    var awayMinutes: Int? = nil
    var onDismiss: () -> Void

    @State private var editingLife = false
    @State private var draftNote = ""

    var body: some View {
        let bucket = store.currentBucket
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "sun.horizon.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.orange)
                        Text("Welcome back")
                            .font(.system(size: 15, weight: .semibold))
                        if let away = awayMinutes, away >= 25 {
                            Text("· away \(away >= 60 ? "\(away / 60)h \(away % 60)m" : "\(away)m")")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Color.secondaryText)
                        }
                    }
                    Text(store.calendarWindow.summaryLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
                Button { onDismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plainHit)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
            }

            if editingLife {
                HStack(spacing: 6) {
                    TextField("Where you're at (e.g. Mexico break, 2h before dinner)", text: $draftNote)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
                        .onSubmit { saveLife() }
                    Button("Save") { saveLife() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            } else {
                Button {
                    draftNote = store.lifeContext.note
                    editingLife = true
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "location.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondaryText)
                        Text(store.lifeContext.isNoteActive() ? store.lifeContext.note : "Add life context (travel, break, energy…)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Color.secondaryText)
                            .lineLimit(1)
                        Spacer()
                        Text("Edit")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plainHit)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("How long do you have?")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.secondaryText)
                HStack(spacing: 6) {
                    ForEach(Strategist.standardBuckets, id: \.self) { mins in
                        let sel = store.selectedBudgetMinutes == mins
                        let label = mins >= 60 && mins % 60 == 0 ? "\(mins / 60)h" : "\(mins)m"
                        Button {
                            store.selectedBudgetMinutes = mins
                        } label: {
                            Text(label)
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(sel ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background(Capsule().fill(sel ? Color.accentColor : Color.primary.opacity(0.07)))
                        }
                        .buttonStyle(.plainHit)
                    }
                }
            }

            if let bucket {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(bucket.steps.prefix(4).enumerated()), id: \.element.id) { idx, step in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.system(size: 10.5, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .frame(width: 18, height: 18)
                                .background(Circle().fill(categoryColor(step.category)))
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(step.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(step.minutes)m")
                                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                                        .foregroundStyle(Color.secondaryText)
                                }
                                Text(step.detail)
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.secondaryText)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.primary.opacity(0.05)))
                    }
                }
            }

            HStack(spacing: 8) {
                if let first = bucket?.steps.first {
                    Button {
                        store.launchStep(first)
                        onDismiss()
                    } label: {
                        Label("Start step 1 (\(first.minutes)m)", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(categoryColor(first.category)))
                    }
                    .buttonStyle(.plainHit)
                }

                Button {
                    store.copyNeonBriefingPrompt()
                    onDismiss()
                } label: {
                    Label("Ask Neon", systemImage: "sparkles")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plainHit)
                .help("Copy a live briefing prompt for Antigravity (Neon)")
            }
        }
        .padding(16)
        .frame(width: 400)
        .modifier(WakeUpCardGlass())
    }

    private func saveLife() {
        editingLife = false
        store.updateLifeContext(note: draftNote, triggerAI: true)
    }
}

private struct WakeUpCardGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(shape.fill(.regularMaterial))
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }
}
