import AppKit
import Carbon.HIToolbox
import FocusCore
import SwiftUI

/// Surgical native-app distraction friction ("Comms Gate").
/// Hooks into the 1 Hz front-window tick in `FocusStreakStore`: switching into a gated
/// native app (default: Messages) during an unpaused focus block shows a calm non-stealing
/// card offering "Back to <App>" or a bounded 2-min check window.
@MainActor
final class CommsGateManager: ObservableObject {
    static let shared = CommsGateManager()

    private static let configKey = "commsGate.config.v1"
    nonisolated static var logURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/insights/comms-gate.jsonl")
    }

    @Published var config: CommsGate.Config {
        didSet { saveConfig() }
    }
    @Published private(set) var activePeep: CommsGate.PeepWindow?
    @Published private(set) var weekSummary: CommsGate.Summary = CommsGate.Summary(deflected: 0, peeps: 0, snoozed: 0)

    private var engine = CommsGate.Engine()
    private var panel: NSPanel?
    private var currentBundle: String?
    private var currentAppName: String?
    private var currentFocusCategory: String?
    private var returnApp: NSRunningApplication?
    private var isExpiredMode = false

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.configKey),
           let decoded = try? JSONDecoder().decode(CommsGate.Config.self, from: data) {
            config = decoded
        } else {
            config = CommsGate.Config(enabled: true, gatedBundles: CommsGate.defaultGatedBundles, peepSeconds: 120)
        }
        reloadSummary()
    }

    func tick(front: WindowTimelineRecorder.Front?, isFocusing: Bool, focusCategory: String?,
              streakSeconds: TimeInterval, studyApp: NSRunningApplication?, now: Date = Date()) {
        if let studyApp { returnApp = studyApp }
        let action = engine.tick(
            frontBundle: front?.bundle,
            frontAppName: front?.app,
            isFocusing: isFocusing,
            focusCategory: focusCategory,
            streakSeconds: streakSeconds,
            config: config,
            now: now
        )
        if activePeep != engine.activePeep { activePeep = engine.activePeep }
        switch action {
        case .none:
            break
        case .showGate(let bundle, let appName, let cat):
            currentBundle = bundle
            currentAppName = appName
            currentFocusCategory = cat
            isExpiredMode = false
            showPanel(appName: appName, focusCategory: cat, expired: false)
        case .showPeepExpired(let bundle, let appName, let cat):
            currentBundle = bundle
            currentAppName = appName
            currentFocusCategory = cat
            isExpiredMode = true
            showPanel(appName: appName, focusCategory: cat, expired: true)
        case .dismiss:
            hidePanel()
        }
    }

    func returnToStudy() {
        if let b = currentBundle, let a = currentAppName, let c = currentFocusCategory {
            log(CommsGate.LogEvent(at: Date(), bundle: b, appName: a, focusCategory: c,
                                   outcome: isExpiredMode ? .peepExpiredReturned : .deflected))
        }
        engine.deflected()
        activePeep = nil
        hidePanel()
        returnApp?.activate()
    }

    func grantPeep(seconds: Int? = nil) {
        let secs = seconds ?? config.peepSeconds
        guard let b = currentBundle, let a = currentAppName, let c = currentFocusCategory else { return }
        engine.grantPeep(bundle: b, appName: a, seconds: secs, now: Date())
        activePeep = engine.activePeep
        log(CommsGate.LogEvent(at: Date(), bundle: b, appName: a, focusCategory: c,
                               outcome: isExpiredMode ? .peepExpiredContinued : .peepGranted,
                               peepSeconds: secs))
        hidePanel()
    }

    func snoozeApp(minutes: Int = 20) {
        guard let b = currentBundle, let a = currentAppName, let c = currentFocusCategory else { return }
        engine.snooze(bundle: b, minutes: minutes, now: Date())
        activePeep = nil
        log(CommsGate.LogEvent(at: Date(), bundle: b, appName: a, focusCategory: c, outcome: .snoozed))
        hidePanel()
    }

    func toggleGatedBundle(_ bundle: String) {
        var list = config.gatedBundles
        if let idx = list.firstIndex(of: bundle) {
            list.remove(at: idx)
        } else {
            list.append(bundle)
        }
        config.gatedBundles = list
    }

    func reloadSummary() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? .distantPast
        let events = Self.loadEvents(since: cutoff)
        weekSummary = CommsGate.summarize(events)
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: Self.configKey)
        }
    }

    private func log(_ event: CommsGate.LogEvent) {
        let url = Self.logURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        guard let line = try? enc.encode(event) else { return }
        if let h = try? FileHandle(forWritingTo: url) {
            _ = try? h.seekToEnd(); try? h.write(contentsOf: line + Data("\n".utf8)); try? h.close()
        } else {
            try? (line + Data("\n".utf8)).write(to: url, options: .atomic)
        }
        reloadSummary()
    }

    nonisolated static func loadEvents(since cutoff: Date) -> [CommsGate.LogEvent] {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return text.split(separator: "\n").compactMap {
            try? dec.decode(CommsGate.LogEvent.self, from: Data($0.utf8))
        }.filter { $0.at >= cutoff }
    }

    // MARK: - Calm Non-Activating Corner Card

    private func showPanel(appName: String, focusCategory: String, expired: Bool) {
        hidePanel()
        let studyName = returnApp?.localizedName ?? focusCategory
        let view = CommsGateCardView(
            appName: appName,
            focusCategory: focusCategory,
            studyAppName: studyName,
            peepSeconds: config.peepSeconds,
            expired: expired,
            onBack: { [weak self] in self?.returnToStudy() },
            onPeep: { [weak self] in self?.grantPeep() },
            onSnooze: { [weak self] in self?.snoozeApp(minutes: 20) }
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
        let size = NSSize(width: 340, height: expired ? 132 : 140)
        p.setContentSize(size)
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: vf.maxX - size.width - 18, y: vf.maxY - size.height - 18))
        }
        p.orderFrontRegardless()
        panel = p
    }

    private func hidePanel() {
        panel?.orderOut(nil)
        panel = nil
    }
}

private struct CommsGateCardView: View {
    let appName: String
    let focusCategory: String
    let studyAppName: String
    let peepSeconds: Int
    let expired: Bool
    let onBack: () -> Void
    let onPeep: () -> Void
    let onSnooze: () -> Void

    private var peepLabel: String {
        let mins = max(1, peepSeconds / 60)
        return expired ? "+\(mins)m more" : "\(mins)m check"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle()
                    .fill(categoryColor(focusCategory))
                    .frame(width: 9, height: 9)
                Text(expired ? "Check window ended" : "Focused on \(focusCategory)")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { onSnooze() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondaryText)
                        .iconTarget(26, height: 26)
                }
                .buttonStyle(.plainHit)
                .help("Quiet for 20 min")
            }

            Text(expired
                 ? "Your quick check in \(appName) is up. Head back to \(studyAppName)?"
                 : "You switched to \(appName). Keep your streak intact, or take a timed check?")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button { onBack() } label: {
                    Text("Back to \(studyAppName)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(categoryColor(focusCategory)))
                }
                .buttonStyle(.plainHit)

                Button { onPeep() } label: {
                    Text(peepLabel)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plainHit)

                Spacer()
            }
        }
        .padding(14)
        .frame(width: 340)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        )
    }
}
