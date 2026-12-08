import AppKit
import Foundation

/// Codesign-verified silent beta updater backed by GitHub Releases (`Focus.dmg`).
/// Polls every 30 minutes (using ETag `304` to stay off GitHub rate limits) and on wake,
/// pre-downloads and verifies strict Developer ID signature + TeamIdentifier (`MUR9TJXP6S`)
/// + bundle ID (`com.seismos.focus`) into Application Support, and atomically swaps +
/// quietly relaunches (`--args --quiet`) when idle/away or on quit without user clicks.
/// Never auto-overwrites local development builds (`com.magnus.focus`).
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    enum ReleaseChannel: String, CaseIterable, Identifiable {
        case stable = "Stable"
        case beta = "Beta"
        var id: String { rawValue }
    }

    struct AvailableUpdate: Equatable {
        let version: String
        let downloadURL: URL
        let releaseNotes: String
        let isPrerelease: Bool
    }

    @Published private(set) var availableUpdate: AvailableUpdate?
    @Published private(set) var stagedVersion: String?
    @Published private(set) var checking = false
    @Published private(set) var staging = false
    @Published private(set) var installing = false
    @Published private(set) var statusText: String?
    @Published var autoInstallEnabled: Bool {
        didSet { UserDefaults.standard.set(autoInstallEnabled, forKey: Self.autoInstallKey) }
    }
    @Published var releaseChannel: ReleaseChannel {
        didSet {
            UserDefaults.standard.set(releaseChannel.rawValue, forKey: Self.channelKey)
            lastETag = nil
            Task { await checkForUpdates(userInitiated: false) }
        }
    }

    private static let latestAPI = URL(string: "https://api.github.com/repos/magnus-em/focus/releases/latest")!
    private static let allReleasesAPI = URL(string: "https://api.github.com/repos/magnus-em/focus/releases?per_page=10")!
    private static let autoInstallKey = "focus.autoInstallUpdates.v1"
    private static let channelKey = "focus.releaseChannel.v1"
    nonisolated private static let expectedTeamID = "MUR9TJXP6S"
    nonisolated private static let releaseBundleID = "com.seismos.focus"

    private var checkTimer: Timer?
    private var idleTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var lastETag: String?
    private var stagedAppPath: String?
    private var stagedAt: Date?
    private var swapLaunched = false
    private var isBusyProvider: () -> Bool = { false }

    private init() {
        UserDefaults.standard.register(defaults: [
            Self.autoInstallKey: true,
            Self.channelKey: ReleaseChannel.stable.rawValue
        ])
        autoInstallEnabled = UserDefaults.standard.bool(forKey: Self.autoInstallKey)
        releaseChannel = ReleaseChannel(rawValue: UserDefaults.standard.string(forKey: Self.channelKey) ?? "") ?? .stable
    }

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0"
    }

    /// True only for distributed release builds (so local dev builds on `com.magnus.focus` are never overwritten).
    var isReleaseInstall: Bool {
        Bundle.main.bundleIdentifier == Self.releaseBundleID
    }

    var isSandboxRun: Bool {
        ProcessInfo.processInfo.environment["FOCUS_SANDBOX"] == "1"
    }

    /// Only distributed release builds outside the fresh-user sandbox may poll or install GitHub releases.
    var isUpdaterAllowed: Bool {
        isReleaseInstall && !isSandboxRun
    }

    /// Returns the running `.app` path if it's in a real writable location (not a read-only DMG or App Translocation).
    var writableBundlePath: String? {
        let path = Bundle.main.bundlePath
        guard path.hasSuffix(".app"),
              !path.hasPrefix("/Volumes/"),
              !path.contains("/AppTranslocation/"),
              !path.hasPrefix("/private/var/folders/") else {
            return nil
        }
        let parent = (path as NSString).deletingLastPathComponent
        return FileManager.default.isWritableFile(atPath: parent) ? path : nil
    }

    var canAutoInstall: Bool {
        isUpdaterAllowed && autoInstallEnabled && writableBundlePath != nil
    }

    var isInstalledInApplications: Bool {
        let currentPath = URL(fileURLWithPath: Bundle.main.bundlePath).standardizedFileURL.path
        let userApps = (NSHomeDirectory() as NSString).appendingPathComponent("Applications") + "/"
        return currentPath.hasPrefix("/Applications/") || currentPath.hasPrefix(userApps)
    }

    /// Offers a 1-click move to Applications when a release build is launched directly from
    /// a mounted DMG, Downloads, or macOS App Translocation so silent auto-updates work reliably.
    /// Returns `true` when the app is terminating to relaunch from Applications.
    @discardableResult
    func promptMoveToApplicationsIfNeeded() -> Bool {
        guard isReleaseInstall,
              ProcessInfo.processInfo.environment["FOCUS_SANDBOX"] != "1",
              !CommandLine.arguments.contains("--quiet"),
              !isInstalledInApplications else {
            return false
        }

        NSApplication.shared.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Move Focus to Applications?"
        alert.informativeText = "Focus updates itself automatically in the background when it runs from your Applications folder."
        alert.alertStyle = .informational
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return false }

        let fm = FileManager.default
        let systemFocusPath = "/Applications/Focus.app"
        let existingSystemBundleID = Bundle(path: systemFocusPath)?.bundleIdentifier
        let systemHasOtherBuild = existingSystemBundleID != nil && existingSystemBundleID != Self.releaseBundleID
        let destDir: String
        if fm.isWritableFile(atPath: "/Applications") && !systemHasOtherBuild {
            destDir = "/Applications"
        } else {
            let userApps = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
            try? fm.createDirectory(atPath: userApps, withIntermediateDirectories: true)
            guard fm.isWritableFile(atPath: userApps) else {
                let err = NSAlert()
                err.messageText = "Couldn't move Focus automatically"
                err.informativeText = "Drag Focus.app into your Applications folder manually to enable automatic updates."
                err.runModal()
                return false
            }
            destDir = userApps
        }

        let sourcePath = URL(fileURLWithPath: Bundle.main.bundlePath).standardizedFileURL.path
        let targetApp = (destDir as NSString).appendingPathComponent("Focus.app")
        let stagingApp = "\(targetApp).installing"

        let verify = Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", sourcePath])
        let info = Self.run("/usr/bin/codesign", ["-dvv", sourcePath])
        guard verify.status == 0,
              info.output.contains("TeamIdentifier=\(Self.expectedTeamID)"),
              info.output.contains("Identifier=\(Self.releaseBundleID)") else {
            return false
        }

        try? fm.removeItem(atPath: stagingApp)
        let copy = Self.run("/usr/bin/ditto", [sourcePath, stagingApp])
        guard copy.status == 0 else {
            try? fm.removeItem(atPath: stagingApp)
            let err = NSAlert()
            err.messageText = "Couldn't copy Focus to Applications"
            err.informativeText = "Drag Focus.app into your Applications folder manually to enable automatic updates."
            err.runModal()
            return false
        }

        _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", stagingApp])

        let downloadsPrefix = (NSHomeDirectory() as NSString).appendingPathComponent("Downloads") + "/"
        let desktopPrefix = (NSHomeDirectory() as NSString).appendingPathComponent("Desktop") + "/"
        let shouldCleanSource = sourcePath.hasPrefix(downloadsPrefix) || sourcePath.hasPrefix(desktopPrefix)

        let pid = ProcessInfo.processInfo.processIdentifier
        let backupApp = "\(targetApp).previous"
        let q = { (s: String) -> String in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let cleanupCmd = shouldCleanSource ? "rm -rf \(q(sourcePath)) 2>/dev/null || true" : "true"

        let script = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf \(q(backupApp))
        if [ -e \(q(targetApp)) ]; then
            mv \(q(targetApp)) \(q(backupApp)) || exit 1
        fi
        if mv \(q(stagingApp)) \(q(targetApp)); then
            rm -rf \(q(backupApp))
            \(cleanupCmd)
            open \(q(targetApp))
        else
            if [ -e \(q(backupApp)) ]; then mv \(q(backupApp)) \(q(targetApp)) 2>/dev/null || true; fi
        fi
        """

        let handoff = Process()
        handoff.executableURL = URL(fileURLWithPath: "/bin/sh")
        handoff.arguments = ["-c", script]
        do {
            try handoff.run()
            swapLaunched = true
            NSApplication.shared.terminate(nil)
            return true
        } catch {
            try? fm.removeItem(atPath: stagingApp)
            return false
        }
    }

    func startBackgroundChecks(isBusy: @escaping () -> Bool = { false }) {
        self.isBusyProvider = isBusy
        guard isUpdaterAllowed, checkTimer == nil else { return }
        cleanupStaleStagingFolders()

        Task {
            try? await Task.sleep(for: .seconds(12))
            await checkForUpdates(userInitiated: false)
        }

        // Poll every 15 minutes (ETag 304 makes unchanged polls free against GitHub's rate limit).
        checkTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkForUpdates(userInitiated: false)
            }
        }

        // Check every 60s whether a verified staged update can silently swap while idle.
        idleTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tryAutoInstallIfIdle()
            }
        }

        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                await self?.checkForUpdates(userInitiated: false)
            }
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.applyStagedOnQuitIfNeeded()
            }
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard isUpdaterAllowed else {
            availableUpdate = nil
            return
        }
        guard !checking else { return }
        checking = true
        if userInitiated { statusText = "Checking for updates…" }
        defer { checking = false }

        let endpoint = releaseChannel == .beta ? Self.allReleasesAPI : Self.latestAPI
        var req = URLRequest(url: endpoint)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Focus/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if !userInitiated, let etag = lastETag {
            req.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }
        req.timeoutInterval = 15

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            if userInitiated { statusText = "Couldn't reach GitHub Releases" }
            return
        }

        if http.statusCode == 304 {
            if userInitiated { statusText = "Focus \(currentVersion) is up to date" }
            if stagedAppPath != nil { tryAutoInstallIfIdle() }
            return
        }

        guard http.statusCode == 200 else {
            if userInitiated { statusText = "Up to date (\(currentVersion))" }
            return
        }

        let releaseJSON: [String: Any]?
        if releaseChannel == .beta {
            let list = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []
            releaseJSON = list.first { ($0["draft"] as? Bool) != true }
        } else {
            releaseJSON = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }

        guard let json = releaseJSON,
              let rawTag = json["tag_name"] as? String else {
            if userInitiated { statusText = "Up to date (\(currentVersion))" }
            return
        }

        if let etag = http.value(forHTTPHeaderField: "ETag") {
            lastETag = etag
        }

        let remoteVersion = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        let isPrerelease = (json["prerelease"] as? Bool) ?? remoteVersion.contains("-")
        guard Self.isVersion(remoteVersion, newerThan: currentVersion) else {
            availableUpdate = nil
            stagedVersion = nil
            stagedAppPath = nil
            stagedAt = nil
            if userInitiated { statusText = "Focus \(currentVersion) is up to date (\(releaseChannel.rawValue))" }
            return
        }

        let assets = json["assets"] as? [[String: Any]] ?? []
        let dmgAsset = assets.first { ($0["name"] as? String)?.lowercased() == "focus.dmg" }
            ?? assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true }
        guard let urlStr = dmgAsset?["browser_download_url"] as? String,
              let dmgURL = URL(string: urlStr) else {
            if userInitiated { statusText = "Update \(remoteVersion) found (no DMG asset yet)" }
            return
        }

        let notes = (json["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let update = AvailableUpdate(version: remoteVersion, downloadURL: dmgURL, releaseNotes: notes, isPrerelease: isPrerelease)
        availableUpdate = update

        // Silently download + verify in the background so installation is instant & zero-click when idle.
        if canAutoInstall, stagedVersion != update.version {
            await stageUpdateInBackground(update)
        } else if stagedVersion == update.version {
            statusText = canAutoInstall
                ? "Focus \(update.version) ready — installs automatically when idle"
                : "Focus \(update.version) is ready to install"
            tryAutoInstallIfIdle()
        } else {
            statusText = "Focus \(update.version) is ready to install"
        }
    }

    private func stageUpdateInBackground(_ update: AvailableUpdate) async {
        guard !staging, !installing else { return }
        staging = true
        statusText = "Downloading Focus \(update.version) in background…"
        defer { staging = false }

        let result = await Self.downloadVerifyAndStage(update: update)
        switch result {
        case .success(let appPath):
            stagedAppPath = appPath
            stagedVersion = update.version
            stagedAt = Date()
            statusText = canAutoInstall
                ? "Focus \(update.version) ready — installs automatically when idle"
                : "Focus \(update.version) is ready to install"
            tryAutoInstallIfIdle()
        case .failure(let err):
            statusText = "Update check ready (\(err.localizedDescription))"
        }
    }

    /// Manual 1-click install (instant if already staged in the background).
    func installAvailableUpdate() async {
        guard isUpdaterAllowed, let update = availableUpdate, !installing else { return }
        guard let targetApp = writableBundlePath ?? (FileManager.default.fileExists(atPath: "/Applications/Focus.app") ? "/Applications/Focus.app" : nil) else {
            statusText = "Move Focus.app to Applications to install updates"
            return
        }
        installing = true

        let appPath: String
        if let existing = stagedAppPath, stagedVersion == update.version, FileManager.default.fileExists(atPath: existing) {
            appPath = existing
        } else {
            statusText = "Downloading Focus \(update.version)…"
            switch await Self.downloadVerifyAndStage(update: update) {
            case .success(let path):
                stagedAppPath = path
                stagedVersion = update.version
                stagedAt = Date()
                appPath = path
            case .failure(let err):
                installing = false
                statusText = "Update failed: \(err.localizedDescription)"
                return
            }
        }

        statusText = "Installing Focus \(update.version) and relaunching…"
        if launchAtomicSwap(stagedApp: appPath, targetApp: targetApp, relaunch: true, quietRelaunch: false) {
            NSApplication.shared.terminate(nil)
        } else {
            installing = false
            statusText = "Could not launch update installer"
        }
    }

    private func tryAutoInstallIfIdle() {
        guard canAutoInstall,
              !installing,
              !staging,
              !swapLaunched,
              let stagedApp = stagedAppPath,
              let version = stagedVersion,
              let targetApp = writableBundlePath,
              FileManager.default.fileExists(atPath: stagedApp) else { return }

        // Never interrupt an active focus/break timer or timed prep session.
        if isBusyProvider() { return }

        let idleLongEnough = PresenceMonitor.shared.isAway || PresenceMonitor.idleSeconds >= 60
        let backgroundReady = !NSApplication.shared.isActive
            && stagedAt.map({ Date().timeIntervalSince($0) >= 5 * 60 }) == true
        guard idleLongEnough || backgroundReady else { return }

        installing = true
        statusText = "Auto-updating to Focus \(version)…"
        if launchAtomicSwap(stagedApp: stagedApp, targetApp: targetApp, relaunch: true, quietRelaunch: true) {
            NSApplication.shared.terminate(nil)
        } else {
            installing = false
        }
    }

    private func applyStagedOnQuitIfNeeded() {
        guard canAutoInstall,
              !swapLaunched,
              let stagedApp = stagedAppPath,
              let targetApp = writableBundlePath,
              FileManager.default.fileExists(atPath: stagedApp) else { return }
        _ = launchAtomicSwap(stagedApp: stagedApp, targetApp: targetApp, relaunch: false, quietRelaunch: true)
    }

    /// Spawns a detached POSIX shell script that waits for our PID to exit, swaps `targetApp`
    /// atomically (with automatic rollback if move fails), and optionally relaunches quietly.
    private func launchAtomicSwap(stagedApp: String, targetApp: String, relaunch: Bool, quietRelaunch: Bool) -> Bool {
        guard !swapLaunched else { return false }
        let pid = ProcessInfo.processInfo.processIdentifier
        let backupApp = "\(targetApp).previous"
        let stageParent = (stagedApp as NSString).deletingLastPathComponent

        let q = { (s: String) -> String in "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let relaunchCmd: String
        if relaunch {
            relaunchCmd = quietRelaunch
                ? "open -g \(q(targetApp)) --args --quiet"
                : "open \(q(targetApp))"
        } else {
            relaunchCmd = "true"
        }

        let swapScript = """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        rm -rf \(q(backupApp))
        if mv \(q(targetApp)) \(q(backupApp)); then
            if mv \(q(stagedApp)) \(q(targetApp)); then
                rm -rf \(q(backupApp)) \(q(stageParent))
                \(relaunchCmd)
            else
                mv \(q(backupApp)) \(q(targetApp)) 2>/dev/null || true
            fi
        fi
        """

        let handoff = Process()
        handoff.executableURL = URL(fileURLWithPath: "/bin/sh")
        handoff.arguments = ["-c", swapScript]
        do {
            try handoff.run()
            swapLaunched = true
            return true
        } catch {
            return false
        }
    }

    nonisolated private static var pendingRootDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Focus/pending-update", isDirectory: true)
    }

    private func cleanupStaleStagingFolders() {
        let fm = FileManager.default
        let root = Self.pendingRootDir
        guard let entries = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for url in entries {
            let name = url.lastPathComponent
            if !Self.isVersion(name, newerThan: currentVersion) {
                try? fm.removeItem(at: url)
            } else {
                let candidate = url.appendingPathComponent("Focus.app").path
                if fm.fileExists(atPath: candidate) {
                    stagedAppPath = candidate
                    stagedVersion = name
                    stagedAt = Date()
                }
            }
        }
    }

    nonisolated private static func downloadVerifyAndStage(update: AvailableUpdate) async -> Result<String, Error> {
        await Task.detached(priority: .utility) {
            do {
                let (tempURL, resp) = try await URLSession.shared.download(from: update.downloadURL)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    throw NSError(domain: "AppUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Download failed"])
                }
                let dmgPath = "/tmp/Focus-Update-\(UUID().uuidString).dmg"
                let mountPoint = "/tmp/FocusUpdateMount-\(UUID().uuidString)"
                let fm = FileManager.default
                try? fm.removeItem(atPath: dmgPath)
                try fm.moveItem(at: tempURL, to: URL(fileURLWithPath: dmgPath))
                defer {
                    _ = Self.run("/usr/bin/hdiutil", ["detach", mountPoint, "-quiet", "-force"])
                    try? fm.removeItem(atPath: mountPoint)
                    try? fm.removeItem(atPath: dmgPath)
                }

                try fm.createDirectory(atPath: mountPoint, withIntermediateDirectories: true)
                let attach = Self.run("/usr/bin/hdiutil", ["attach", dmgPath, "-nobrowse", "-readonly", "-mountpoint", mountPoint, "-quiet"])
                guard attach.status == 0 else {
                    throw NSError(domain: "AppUpdater", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not mount Focus.dmg"])
                }

                let mountedApp = "\(mountPoint)/Focus.app"
                guard fm.fileExists(atPath: mountedApp) else {
                    throw NSError(domain: "AppUpdater", code: 3, userInfo: [NSLocalizedDescriptionKey: "Focus.app missing in DMG"])
                }

                // Verify strict signature, Developer Team ID, and release bundle ID before staging.
                let verify = Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", mountedApp])
                let info = Self.run("/usr/bin/codesign", ["-dvv", mountedApp])
                guard verify.status == 0,
                      info.output.contains("TeamIdentifier=\(Self.expectedTeamID)"),
                      info.output.contains("Identifier=\(Self.releaseBundleID)") else {
                    throw NSError(domain: "AppUpdater", code: 4, userInfo: [NSLocalizedDescriptionKey: "Signature verification failed"])
                }

                let versionDir = Self.pendingRootDir.appendingPathComponent(update.version, isDirectory: true)
                let tmpDir = Self.pendingRootDir.appendingPathComponent(".tmp-\(UUID().uuidString)", isDirectory: true)
                try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                let tmpApp = tmpDir.appendingPathComponent("Focus.app").path
                let copy = Self.run("/usr/bin/ditto", [mountedApp, tmpApp])
                guard copy.status == 0 else {
                    try? fm.removeItem(at: tmpDir)
                    throw NSError(domain: "AppUpdater", code: 5, userInfo: [NSLocalizedDescriptionKey: "Could not stage update"])
                }

                // Strip quarantine from the already-verified copy so silent relaunch never prompts.
                _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", tmpApp])

                try? fm.removeItem(at: versionDir)
                try fm.moveItem(at: tmpDir, to: versionDir)
                return .success(versionDir.appendingPathComponent("Focus.app").path)
            } catch {
                return .failure(error)
            }
        }.value
    }

    nonisolated static func isVersion(_ a: String, newerThan b: String) -> Bool {
        func splitSemver(_ raw: String) -> (core: [Int], pre: String?) {
            let parts = raw.split(separator: "-", maxSplits: 1).map(String.init)
            let core = parts[0].split(separator: ".").map { Int($0) ?? 0 }
            return (core, parts.count > 1 ? parts[1] : nil)
        }
        let va = splitSemver(a), vb = splitSemver(b)
        let n = max(va.core.count, vb.core.count)
        for i in 0..<n {
            let ca = i < va.core.count ? va.core[i] : 0
            let cb = i < vb.core.count ? vb.core[i] : 0
            if ca != cb { return ca > cb }
        }
        // Same major.minor.patch: stable (nil prerelease) > prerelease; beta.2 > beta.1.
        switch (va.pre, vb.pre) {
        case (nil, nil): return false
        case (nil, .some): return true
        case (.some, nil): return false
        case (.some(let pa), .some(let pb)):
            return pa.localizedStandardCompare(pb) == .orderedDescending
        }
    }

    nonisolated private static func run(_ launchPath: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do {
            try p.run()
            p.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return (p.terminationStatus, String(decoding: data, as: UTF8.self))
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
