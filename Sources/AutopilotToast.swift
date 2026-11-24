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
        let reason: String
        let detail: String
        let undoAction: () -> Void
        var undone: Bool = false
    }

    @Published private(set) var recentSwitches: [SwitchRecord] = []
    private var panel: NSPanel?
    private var dismissWork: DispatchWorkItem?

    private init() {}

    var todaySwitchCount: Int {
        let start = Calendar.current.startOfDay(for: Date())
        return recentSwitches.filter { $0.at >= start && !$0.undone }.count
    }

    func show(from: String?, to: String, reason: String, detail: String, onUndo: @escaping () -> Void) {
        let rec = SwitchRecord(at: Date(), from: from, to: to, reason: reason, detail: detail, undoAction: onUndo)
        recentSwitches.insert(rec, at: 0)
        if recentSwitches.count > 20 { recentSwitches.removeLast(recentSwitches.count - 20) }

        dismissWork?.cancel()
        panel?.orderOut(nil)

        let id = rec.id
        let view = AutopilotPillView(
            category: to,
            reason: reason,
            detail: detail,
            onUndo: { [weak self] in self?.undo(id: id) },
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
        let size = NSSize(width: 310, height: 54)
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

        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6.5, execute: work)
    }

    /// Calm informational Liquid-Glass notice without an Undo button (e.g., Cold-Unassisted AI alert).
    func showNotice(title: String, detail: String, accent: Color = .orange) {
        dismissWork?.cancel()
        panel?.orderOut(nil)

        let view = NoticePillView(title: title, detail: detail, accent: accent) { [weak self] in
            self?.dismiss()
        }
        let hc = NSHostingController(rootView: view)
        let p = NSPanel(contentViewController: hc)
        p.styleMask = [.borderless, .nonactivatingPanel]
        p.isFloatingPanel = true
        p.level = .floating
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let size = NSSize(width: 330, height: 54)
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

        let work = DispatchWorkItem { [weak self] in self?.dismiss() }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.5, execute: work)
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
    let category: String
    let reason: String
    let detail: String
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(categoryColor(category))
                .frame(width: 9, height: 9)
            VStack(alignment: .leading, spacing: 1) {
                Text(category)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Text(detail.isEmpty ? reason : detail)
                    .font(.system(size: 11))
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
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
        .frame(width: 310, height: 54)
        .modifier(AutopilotPillGlass())
        .onTapGesture { onDismiss() }
    }
}

private struct NoticePillView: View {
    let title: String
    let detail: String
    let accent: Color
    let onDismiss: () -> Void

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
        }
        .padding(.horizontal, 14)
        .frame(width: 330, height: 54)
        .modifier(AutopilotPillGlass())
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
