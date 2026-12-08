import AppKit
import FocusCore
import SwiftUI

/// Calm 6-second Liquid-Glass pill for autonomous switches ("Autopilot") so Focus
/// tracks seamlessly in the background without throwing 45-second cards you have to dismiss.
/// Keeps a recent switch journal so you can always Undo even after the pill fades.
@MainActor
final class AutopilotToast: ObservableObject {
    static let shared = AutopilotToast()

    struct SwitchRecord: Identifiable {
        let id = UUID()
        let at: Date
        let from: String?
        let to: String
        let title: String?
        let accentCategory: String
        let reason: String
        let detail: String
        let undoAction: () -> Void
        var undone: Bool = false

        var headline: String { title ?? "Auto-switched to \(to)" }
    }

    @Published private(set) var recentSwitches: [SwitchRecord] = []
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?
    private var isHovering = false

    private init() {}

    /// Soft cue so a switch is noticed without looking; respects Settings → Sound effects.
    static func playChime() {
        let d = UserDefaults.standard
        guard d.object(forKey: "soundEnabled") == nil || d.bool(forKey: "soundEnabled") else { return }
        let s = NSSound(named: "Tink")
        s?.volume = 0.35
        s?.play()
    }

    var todaySwitchCount: Int {
        let start = Calendar.current.startOfDay(for: Date())
        return recentSwitches.filter { $0.at >= start && !$0.undone }.count
    }

    func record(from: String?, to: String, title: String? = nil, accentCategory: String? = nil,
                reason: String, detail: String, onUndo: @escaping () -> Void) {
        let rec = SwitchRecord(at: Date(), from: from, to: to, title: title,
                               accentCategory: accentCategory ?? to,
                               reason: reason, detail: detail, undoAction: onUndo)
        recentSwitches.insert(rec, at: 0)
        if recentSwitches.count > 20 { recentSwitches.removeLast(recentSwitches.count - 20) }
    }

    func show(from: String?, to: String, title: String? = nil, accentCategory: String? = nil,
              reason: String, detail: String,
              categories: [String] = [],
              chime: Bool = false,
              onCorrect: ((String) -> Void)? = nil,
              onUndo: @escaping () -> Void) {
        if chime { Self.playChime() }
        let accent = accentCategory ?? to
        let rec = SwitchRecord(at: Date(), from: from, to: to, title: title,
                               accentCategory: accent,
                               reason: reason, detail: detail, undoAction: onUndo)
        recentSwitches.insert(rec, at: 0)
        if recentSwitches.count > 20 { recentSwitches.removeLast(recentSwitches.count - 20) }

        dismissWork?.cancel()
        isHovering = false
        panel?.orderOut(nil)

        let id = rec.id
        let choices = categories.filter { $0 != to }
        let hasWrongMenu = onCorrect != nil && !choices.isEmpty
        let width: CGFloat = hasWrongMenu ? 382 : 310
        let view = AutopilotPillView(
            title: title ?? to,
            accentCategory: accent,
            reason: reason,
            detail: detail,
            width: width,
            correctionChoices: hasWrongMenu ? choices : [],
            onCorrect: { [weak self] picked in
                self?.dismiss()
                onCorrect?(picked)
            },
            onUndo: { [weak self] in self?.undo(id: id) },
            onDismiss: { [weak self] in self?.dismiss() },
            onHoverChange: { [weak self] hovering in
                self?.setHovering(hovering, timeout: 6.5)
            }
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
        let size = NSSize(width: width, height: 54)
        p.setContentSize(size)
        if let screen = NSScreen.underMouse ?? NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 18, y: vf.maxY - size.height - 18))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 1
        }
        panel = p

        scheduleDismiss(after: 6.5)
    }

    /// Calm informational Liquid-Glass notice with an optional single action button
    /// (e.g., Cold-Unassisted AI alert, Agent prompt copied, or fresh LeetCode solve prompt).
    func showNotice(title: String, detail: String, accent: Color = .orange,
                    actionTitle: String? = nil, onAction: (() -> Void)? = nil) {
        dismissWork?.cancel()
        isHovering = false
        panel?.orderOut(nil)

        let hasAction = actionTitle != nil && onAction != nil
        let width: CGFloat = hasAction ? 372 : 330
        let view = NoticePillView(
            title: title,
            detail: detail,
            accent: accent,
            width: width,
            actionTitle: hasAction ? actionTitle : nil,
            onAction: { [weak self] in
                self?.dismiss()
                onAction?()
            },
            onDismiss: { [weak self] in self?.dismiss() },
            onHoverChange: { [weak self] hovering in
                self?.setHovering(hovering, timeout: hasAction ? 8.0 : 5.5)
            }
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
        let size = NSSize(width: width, height: 54)
        p.setContentSize(size)
        if let screen = NSScreen.underMouse ?? NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 18, y: vf.maxY - size.height - 18))
        }
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            p.animator().alphaValue = 1
        }
        panel = p

        scheduleDismiss(after: hasAction ? 8.0 : 5.5)
    }

    private func setHovering(_ hovering: Bool, timeout: TimeInterval) {
        isHovering = hovering
        if hovering {
            dismissWork?.cancel()
            dismissWork = nil
        } else if panel != nil {
            scheduleDismiss(after: min(timeout, 3.0))
        }
    }

    private func scheduleDismiss(after seconds: TimeInterval) {
        dismissWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isHovering else { return }
            self.dismiss()
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func undo(id: UUID) {
        guard let idx = recentSwitches.firstIndex(where: { $0.id == id }), !recentSwitches[idx].undone else { return }
        recentSwitches[idx].undone = true
        recentSwitches[idx].undoAction()
        dismiss()
    }

    func dismiss() {
        dismissWork?.cancel()
        dismissWork = nil
        isHovering = false
        guard let p = panel else { return }
        panel = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.25
            p.animator().alphaValue = 0
        }, completionHandler: {
            p.orderOut(nil)
        })
    }
}

private struct AutopilotPillView: View {
    let title: String
    let accentCategory: String
    let reason: String
    let detail: String
    let width: CGFloat
    let correctionChoices: [String]
    let onCorrect: (String) -> Void
    let onUndo: () -> Void
    let onDismiss: () -> Void
    let onHoverChange: (Bool) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(categoryColor(accentCategory))
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(detail.isEmpty ? reason : detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if !correctionChoices.isEmpty {
                Menu {
                    let focus = correctionChoices.filter { !FocusCategories.isLife($0) }
                    let life = correctionChoices.filter { FocusCategories.isLife($0) }
                    ForEach(focus, id: \.self) { cat in
                        Button(cat) { onCorrect(cat) }
                    }
                    if !focus.isEmpty && !life.isEmpty { Divider() }
                    ForEach(life, id: \.self) { cat in
                        Button(cat) { onCorrect(cat) }
                    }
                } label: {
                    Text("Wrong?")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Color.secondaryText)
                        .padding(.horizontal, 9)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Correct this reading and teach Focus")
            }
            Button { onUndo() } label: {
                Text("Undo")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.primary.opacity(0.10)))
            }
            .buttonStyle(.plainHit)
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: 54)
        .modifier(AutopilotPillGlass())
        .onHover { onHoverChange($0) }
        .onTapGesture { onDismiss() }
    }
}

private struct NoticePillView: View {
    let title: String
    let detail: String
    let accent: Color
    let width: CGFloat
    let actionTitle: String?
    let onAction: () -> Void
    let onDismiss: () -> Void
    let onHoverChange: (Bool) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(accent)
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let actionTitle {
                Button { onAction() } label: {
                    Text(actionTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .frame(height: 26)
                        .background(Capsule().fill(accent))
                }
                .buttonStyle(.plainHit)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: width, height: 54)
        .modifier(AutopilotPillGlass())
        .onHover { onHoverChange($0) }
        .onTapGesture { onDismiss() }
    }
}

private struct AutopilotPillGlass: ViewModifier {
    func body(content: Content) -> some View {
        let shape = Capsule()
        if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: shape)
        } else {
            content
                .background(shape.fill(.regularMaterial))
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        }
    }
}

extension NSScreen {
    /// Where corner cards and toasts go: the screen you're working on.
    static var underMouse: NSScreen? {
        let p = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(p, $0.frame, false) } ?? main
    }
}
