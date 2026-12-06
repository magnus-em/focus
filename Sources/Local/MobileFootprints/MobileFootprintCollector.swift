#if FOCUS_LOCAL
import Foundation
import SQLite3
import FocusCore

/// Local-only Mac-side passive mobile footprint collectors (`#if FOCUS_LOCAL`).
///
/// Captures mobile intellectual footprints without screenshots or manual switching:
/// 1. Mobile YouTube watch history pushed from Focus's Chrome extension (`POST /mobile/youtube`).
/// 2. Synced mobile Chrome history (`visit_source.source = 0`, `SOURCE_SYNCED`) from Chrome's local DB copy.
/// 3. iPad Notability/GoodNotes/PDF edits synced through iCloud Drive (`~/Library/Mobile Documents/`).
/// 4. Apple Podcasts iCloud-synced played episodes (if readable without prompting).
@MainActor
final class MobileFootprintCollector {
    static let shared = MobileFootprintCollector()

    private var timer: Timer?
    private let scanQueue = DispatchQueue(label: "focus.local.mobile-footprints", qos: .utility)
    private var scanning = false

    private init() {}

    func start() {
        guard LocalFeatures.isEnabled else { return }
        BrowserBridge.shared.onMobileYouTube = { [weak self] data in
            self?.handleMobileYouTubePayload(data)
        }
        guard timer == nil else { return }
        scanPassiveSources()
        timer = Timer.scheduledTimer(withTimeInterval: 10 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scanPassiveSources() }
        }
    }

    // MARK: - 1. Mobile YouTube Watch History (via Chrome Extension)

    private struct MobileYouTubeBatch: Decodable {
        struct Item: Decodable {
            let id: String
            let title: String
            let channel: String?
            let url: String
            let watchedAt: Double // epoch ms
            let durationSeconds: Double?
        }
        let items: [Item]
    }

    func handleMobileYouTubePayload(_ data: Data) {
        guard LocalFeatures.isEnabled,
              let batch = try? JSONDecoder().decode(MobileYouTubeBatch.self, from: data),
              !batch.items.isEmpty else { return }
        let now = Date()
        let footprints: [CrossDeviceFusion.MobileFootprint] = batch.items.compactMap { item in
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, item.watchedAt > 0 else { return nil }
            let watchedAt = Date(timeIntervalSince1970: item.watchedAt / 1000.0)
            guard watchedAt <= now.addingTimeInterval(60),
                  now.timeIntervalSince(watchedAt) <= 7 * 86400 else { return nil }
            let bucket = Int(watchedAt.timeIntervalSince1970 / 300)
            let vid = CrossDeviceFusion.youtubeVideoID(item.url) ?? item.id
            return CrossDeviceFusion.MobileFootprint(
                id: "yt:\(vid):\(bucket)",
                start: watchedAt,
                estimatedDuration: item.durationSeconds,
                title: title,
                channel: item.channel,
                url: item.url,
                app: "YouTube",
                device: "iPhone/iPad",
                source: .youtubeMobile,
                audioActive: true
            )
        }
        CrossDeviceStore.shared.ingest(footprints: footprints)
    }

    // MARK: - 2, 3, 4. Passive Local Synced Sources

    func scanPassiveSources() {
        guard LocalFeatures.isEnabled, !scanning else { return }
        scanning = true
        let cutoff = Date().addingTimeInterval(-48 * 3600)
        scanQueue.async { [weak self] in
            var found: [CrossDeviceFusion.MobileFootprint] = []
            found += Self.readSyncedChromeMobileHistory(since: cutoff)
            found += Self.scanICloudDriveNoteEdits(since: cutoff)
            found += Self.readApplePodcastsPlayed(since: cutoff)
            Task { @MainActor [weak self] in
                self?.scanning = false
                if !found.isEmpty {
                    CrossDeviceStore.shared.ingest(footprints: found)
                }
            }
        }
    }

    /// Reads Chrome's `History` SQLite (via an atomic temp copy so Chrome's lock is untouched)
    /// filtering strictly to `visit_source.source = 0` (`SOURCE_SYNCED` — visits from iPhone/iPad).
    private nonisolated static func readSyncedChromeMobileHistory(since cutoff: Date) -> [CrossDeviceFusion.MobileFootprint] {
        let chromeBase = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Google/Chrome")
        let candidateProfiles = ["Default", "Profile 1", "Profile 2"]
        var results: [CrossDeviceFusion.MobileFootprint] = []

        // Chrome stores timestamps as microseconds since 1601-01-01 UTC.
        let chromeEpochOffset: Double = 11_644_473_600
        let cutoffMicros = Int64((cutoff.timeIntervalSince1970 + chromeEpochOffset) * 1_000_000)

        for profile in candidateProfiles {
            let dbURL = chromeBase.appendingPathComponent(profile).appendingPathComponent("History")
            guard FileManager.default.isReadableFile(atPath: dbURL.path) else { continue }
            let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("focus-chrome-sync-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: tmpDir) }
            do {
                try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
                let copyURL = tmpDir.appendingPathComponent("History")
                try FileManager.default.copyItem(at: dbURL, to: copyURL)
                for suffix in ["-wal", "-shm"] {
                    let src = URL(fileURLWithPath: dbURL.path + suffix)
                    if FileManager.default.fileExists(atPath: src.path) {
                        try? FileManager.default.copyItem(at: src, to: URL(fileURLWithPath: copyURL.path + suffix))
                    }
                }
                var db: OpaquePointer?
                guard sqlite3_open_v2(copyURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                    if let db { sqlite3_close(db) }
                    continue
                }
                defer { sqlite3_close(db) }

                let sql = """
                SELECT u.url, u.title, v.visit_time, v.visit_duration
                FROM visits v
                JOIN urls u ON v.url = u.id
                JOIN visit_source vs ON vs.id = v.id
                WHERE vs.source = 0 AND v.visit_time >= ?
                ORDER BY v.visit_time DESC
                LIMIT 120;
                """
                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { continue }
                defer { sqlite3_finalize(stmt) }
                sqlite3_bind_int64(stmt, 1, cutoffMicros)

                while sqlite3_step(stmt) == SQLITE_ROW {
                    guard let urlPtr = sqlite3_column_text(stmt, 0) else { continue }
                    let urlStr = String(cString: urlPtr)
                    guard urlStr.hasPrefix("http://") || urlStr.hasPrefix("https://") else { continue }
                    let title = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                    guard !title.isEmpty else { continue }
                    let micros = sqlite3_column_int64(stmt, 2)
                    let durMicros = sqlite3_column_int64(stmt, 3)
                    let ts = Double(micros) / 1_000_000.0 - chromeEpochOffset
                    let start = Date(timeIntervalSince1970: ts)
                    let dur = durMicros > 30_000_000 ? min(30 * 60.0, Double(durMicros) / 1_000_000.0) : 4 * 60.0
                    let host = URL(string: urlStr)?.host?.replacingOccurrences(of: "www.", with: "")
                    let isYT = host?.contains("youtube.com") == true || host?.contains("youtu.be") == true
                    results.append(CrossDeviceFusion.MobileFootprint(
                        id: "chrome-sync:\(Int(ts / 60)):\(abs(urlStr.hashValue))",
                        start: start,
                        estimatedDuration: dur,
                        title: title,
                        channel: host,
                        url: urlStr,
                        app: isYT ? "YouTube" : "Chrome",
                        device: "iPhone/iPad",
                        source: isYT ? .youtubeMobile : .chromeSynced,
                        audioActive: isYT
                    ))
                }
            } catch {
                continue
            }
        }
        return results
    }

    /// Scans iCloud Drive containers for recently modified iPad notebooks/PDFs
    /// (Notability, GoodNotes, Preview/Files PDFs) to detect passive iPad study stretches.
    private nonisolated static func scanICloudDriveNoteEdits(since cutoff: Date) -> [CrossDeviceFusion.MobileFootprint] {
        let mobileDocs = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents")
        guard FileManager.default.isReadableFile(atPath: mobileDocs.path) else { return [] }

        let targetDirs = [
            "iCloud~com~gingerlabs~Notability/Documents",
            "iCloud~com~goodnotesapp~x/Documents",
            "com~apple~CloudDocs/Notability",
            "com~apple~CloudDocs/GoodNotes",
            "com~apple~CloudDocs/School",
            "com~apple~CloudDocs/Courses",
            "com~apple~CloudDocs/Yale"
        ]
        let validExts: Set<String> = ["pdf", "note", "goodnotes", "nbn"]
        var out: [CrossDeviceFusion.MobileFootprint] = []
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]

        for rel in targetDirs {
            let dir = mobileDocs.appendingPathComponent(rel)
            guard FileManager.default.fileExists(atPath: dir.path),
                  let enumerator = FileManager.default.enumerator(
                      at: dir, includingPropertiesForKeys: keys,
                      options: [.skipsHiddenFiles, .skipsPackageDescendants]
                  ) else { continue }

            var inspected = 0
            while let fileURL = enumerator.nextObject() as? URL {
                inspected += 1
                if inspected > 500 { break }
                guard validExts.contains(fileURL.pathExtension.lowercased()),
                      let vals = try? fileURL.resourceValues(forKeys: Set(keys)),
                      vals.isRegularFile == true,
                      let mod = vals.contentModificationDate,
                      mod >= cutoff else { continue }

                let name = fileURL.deletingPathExtension().lastPathComponent
                let start = mod.addingTimeInterval(-12 * 60)
                let appName = rel.lowercased().contains("notability") ? "Notability"
                    : rel.lowercased().contains("goodnotes") ? "GoodNotes" : "iPad Notes"
                out.append(CrossDeviceFusion.MobileFootprint(
                    id: "ipad-note:\(abs(fileURL.path.hashValue)):\(Int(mod.timeIntervalSince1970 / 900))",
                    start: start,
                    end: mod,
                    estimatedDuration: 12 * 60,
                    title: name,
                    channel: appName,
                    url: nil,
                    app: appName,
                    device: "iPad",
                    source: .ipadNotes,
                    audioActive: false
                ))
            }
        }
        return out
    }

    /// Reads Apple Podcasts' local iCloud-synced library if readable without triggering TCC.
    private nonisolated static func readApplePodcastsPlayed(since cutoff: Date) -> [CrossDeviceFusion.MobileFootprint] {
        let dbURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers/243LU875E5.groups.com.apple.podcasts/Documents/MTLibrary.sqlite")
        guard FileManager.default.isReadableFile(atPath: dbURL.path) else { return [] }
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("focus-podcasts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        do {
            try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            let copyURL = tmpDir.appendingPathComponent("MTLibrary.sqlite")
            try FileManager.default.copyItem(at: dbURL, to: copyURL)
            var db: OpaquePointer?
            guard sqlite3_open_v2(copyURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
                if let db { sqlite3_close(db) }
                return []
            }
            defer { sqlite3_close(db) }

            let cutoffRef = cutoff.timeIntervalSinceReferenceDate
            let sql = """
            SELECT e.ZTITLE, p.ZTITLE, e.ZLASTDATEPLAYED, e.ZPLAYHEAD, e.ZDURATION
            FROM ZMTEPISODE e
            LEFT JOIN ZMTPODCAST p ON e.ZPODCAST = p.Z_PK
            WHERE e.ZLASTDATEPLAYED >= ?
            ORDER BY e.ZLASTDATEPLAYED DESC
            LIMIT 40;
            """
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return [] }
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_double(stmt, 1, cutoffRef)

            var out: [CrossDeviceFusion.MobileFootprint] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                let title = sqlite3_column_text(stmt, 0).map { String(cString: $0) } ?? ""
                guard !title.isEmpty else { continue }
                let show = sqlite3_column_text(stmt, 1).map { String(cString: $0) }
                let playedAtRef = sqlite3_column_double(stmt, 2)
                let playhead = sqlite3_column_double(stmt, 3)
                let duration = sqlite3_column_double(stmt, 4)
                let end = Date(timeIntervalSinceReferenceDate: playedAtRef)
                let listened = max(120, min(40 * 60, playhead > 60 ? playhead : min(duration, 15 * 60)))
                let start = end.addingTimeInterval(-listened)
                out.append(CrossDeviceFusion.MobileFootprint(
                    id: "podcast:\(abs(title.hashValue)):\(Int(playedAtRef / 900))",
                    start: start,
                    end: end,
                    estimatedDuration: listened,
                    title: title,
                    channel: show,
                    url: nil,
                    app: "Podcasts",
                    device: "iPhone",
                    source: .podcast,
                    audioActive: true
                ))
            }
            return out
        } catch {
            return []
        }
    }
}
#endif
