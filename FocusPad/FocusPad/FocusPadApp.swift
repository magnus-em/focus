import SwiftUI
import SwiftData
import FocusCore

@main
struct FocusPadApp: App {
    /// Shared with App Intents, including background launches with no UI.
    static let sharedContainer: ModelContainer = {
        #if targetEnvironment(simulator)
        let useCloud = false
        #else
        let useCloud = UserDefaults.standard.object(forKey: "cloudKitSyncEnabled") as? Bool ?? true
        #endif
        do {
            return try FocusModelContainer.make(cloudKitSync: useCloud)
        } catch {
            print("[FocusPad] CloudKit init failed, falling back to local: \(error)")
            return try! FocusModelContainer.make(cloudKitSync: false)
        }
    }()
    @MainActor static weak var liveEngine: FocusTimerEngine?

    let container: ModelContainer
    @StateObject private var settings: PadSettings
    @StateObject private var engine: FocusTimerEngine
    @Environment(\.scenePhase) private var scenePhase

    init() {
        CloudSyncMonitor.shared.start()
        let c = Self.sharedContainer
        self.container = c
        FocusShortcuts.updateAppShortcutParameters()

        // Strict dedup at startup — key is whole-second startTime + type +
        // label + duration rounded to 0.01 min, so legitimately identical
        // back-to-back sessions don't collapse (their start seconds differ).
        // Catches the actual failure mode: Mac and iPad both inserting a row
        // for the same broadcast event with different UUIDs.
        let removed = FocusMigration.dedupeWorkSessions(container: c)
        if removed > 0 { print("[FocusPad] startup dedup removed \(removed) duplicate session(s)") }

        // Recover orphan rows that lack CloudKit metadata (NSPersistentCloudKit
        // didn't track them, so they won't sync). Re-inserts through SwiftData
        // so the export pipeline picks them up.
        let recovered = FocusMigration.recoverOrphanSessions(container: c)
        if recovered > 0 { print("[FocusPad] startup recovered \(recovered) orphan session(s) for CK sync") }

        let s = PadSettings()
        SharedStore.defaults.set(s.tags, forKey: "tags")
        _settings = StateObject(wrappedValue: s)
        let e = FocusTimerEngine(container: c, settings: s.engineSettings)
        _engine = StateObject(wrappedValue: e)
        Self.liveEngine = e
        // Set up here, not in onAppear, so a background CloudKit wake (Mac
        // switched) updates the Lock Screen too.
        FocusLiveActivity.follow(e)
        DoseMirror.followRemoteChanges()
        Self.clampFutureRowsOnImport()
    }

    /// Rows from another device (or an older build here) can end in the
    /// future; cut them like the Mac does, so the Today list, its overlap
    /// fixes and paints never build on time that hasn't happened (10/18).
    @MainActor static func clampFutureRows() {
        let engine = liveEngine
        for s in LogEdit.clampFuture(runningSince: engine?.isActive == true ? engine?.sessionStartTime : nil,
                                     in: sharedContainer.mainContext) {
            SyncLog.event("futureEndClamped", ["id": s.id.uuidString, "minutes": s.durationMinutes])
        }
    }

    private static var importObserver: NSObjectProtocol?

    private static func clampFutureRowsOnImport() {
        guard importObserver == nil else { return }
        importObserver = NotificationCenter.default.addObserver(
            forName: .NSPersistentStoreRemoteChange, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                clampFutureRows()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(engine)
                .onAppear {
                    Self.liveEngine = engine
                    #if DEBUG && targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("-seedDemo") { DemoSeed.run(container: container, engine: engine) }
                    #endif
                }
                .onChange(of: settings.tags) { _, tags in SharedStore.defaults.set(tags, forKey: "tags") }
                .onChange(of: scenePhase, initial: true) { _, phase in
                    guard phase == .active else { return }
                    DoseMirror.update(from: container)
                    DayBriefStore.shared.reload()
                    Self.clampFutureRows()
                    #if DEBUG && targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("-seedDemo") { return }
                    #endif
                    Task {
                        await HealthImport.run(container: container, tags: settings.tags, runningSince: engine.isActive ? engine.sessionStartTime : nil)
                        MobileSensorSync.shared.startIfEnabled()
                    }
                }
        }
        .modelContainer(container)
    }
}
