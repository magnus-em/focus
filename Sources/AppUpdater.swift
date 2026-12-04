import AppKit
import Foundation

/// Lightweight, codesign-verified in-app updater backed by GitHub Releases (`Focus.dmg`).
/// Checks quietly in the background, verifies strict Apple Developer ID signature and
/// TeamIdentifier (`MUR9TJXP6S`) before replacing `/Applications/Focus.app`, and never
/// interrupts an active focus session.
@MainActor
final class AppUpdater: ObservableObject {
    static let shared = AppUpdater()

    struct AvailableUpdate: Equatable {
        let version: String
        let downloadURL: URL
        let releaseNotes: String
    }

    @Published private(set) var availableUpdate: AvailableUpdate?
    @Published private(set) var checking = false
    @Published private(set) var installing = false
    @Published private(set) var statusText: String?

    private static let latestAPI = URL(string: "https://api.github.com/repos/magnus-em/focus/releases/latest")!
    nonisolated private static let expectedTeamID = "MUR9TJXP6S"
    private var periodicTimer: Timer?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "2.0.0"
    }

    func startBackgroundChecks() {
        guard periodicTimer == nil else { return }
        Task {
            try? await Task.sleep(for: .seconds(12))
            await checkForUpdates(userInitiated: false)
        }
        periodicTimer = Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.checkForUpdates(userInitiated: false)
            }
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !checking else { return }
        checking = true
        if userInitiated { statusText = "Checking for updates…" }
        defer { checking = false }

        var req = URLRequest(url: Self.latestAPI)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Focus/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 15

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTag = json["tag_name"] as? String else {
            if userInitiated { statusText = "Up to date (\(currentVersion))" }
            return
        }

        let remoteVersion = rawTag.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
        guard Self.isVersion(remoteVersion, newerThan: currentVersion) else {
            availableUpdate = nil
            if userInitiated { statusText = "Focus \(currentVersion) is up to date" }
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
        availableUpdate = AvailableUpdate(version: remoteVersion, downloadURL: dmgURL, releaseNotes: notes)
        statusText = "Focus \(remoteVersion) is ready to install"
    }

    func installAvailableUpdate() async {
        guard let update = availableUpdate, !installing else { return }
        installing = true
        statusText = "Downloading Focus \(update.version)…"

        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                let (tempURL, resp) = try await URLSession.shared.download(from: update.downloadURL)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                    throw NSError(domain: "AppUpdater", code: 1, userInfo: [NSLocalizedDescriptionKey: "Download failed"])
                }
                let dmgPath = "/tmp/Focus-Update-\(UUID().uuidString).dmg"
                let mountPoint = "/tmp/FocusUpdateMount-\(UUID().uuidString)"
                let stagingApp = "/Applications/Focus.app.updating"
                let targetApp = "/Applications/Focus.app"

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

                // Verify strict signature AND exact Developer Team ID before touching /Applications.
                let verify = Self.run("/usr/bin/codesign", ["--verify", "--deep", "--strict", mountedApp])
                let info = Self.run("/usr/bin/codesign", ["-dvv", mountedApp])
                guard verify.status == 0, info.output.contains("TeamIdentifier=\(Self.expectedTeamID)") else {
                    throw NSError(domain: "AppUpdater", code: 4, userInfo: [NSLocalizedDescriptionKey: "Signature verification failed"])
                }

                try? fm.removeItem(atPath: stagingApp)
                let copy = Self.run("/usr/bin/ditto", [mountedApp, stagingApp])
                guard copy.status == 0 else {
                    throw NSError(domain: "AppUpdater", code: 5, userInfo: [NSLocalizedDescriptionKey: "Could not stage update in /Applications"])
                }

                let pid = ProcessInfo.processInfo.processIdentifier
                let swapScript = """
                while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
                rm -rf "\(targetApp)" && mv "\(stagingApp)" "\(targetApp)" && open "\(targetApp)"
                """
                let handoff = Process()
                handoff.executableURL = URL(fileURLWithPath: "/bin/sh")
                handoff.arguments = ["-c", swapScript]
                try handoff.run()
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success:
            statusText = "Installing Focus \(update.version) and relaunching…"
            NSApplication.shared.terminate(nil)
        case .failure(let err):
            installing = false
            statusText = "Update failed: \(err.localizedDescription)"
        }
    }

    nonisolated static func isVersion(_ a: String, newerThan b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va != vb { return va > vb }
        }
        return false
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
