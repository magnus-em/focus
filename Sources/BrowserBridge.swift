import Foundation
import Network
import FocusCore
import Combine

/// Loopback HTTP endpoint for the Chrome extension in `ChromeExtension/`.
///
///   GET  /state   → what to block right now (`State`)
///   POST /events  → `{ "events": [...] }` block hits, reasons, bypasses, browsing spans
///   POST /tab     → `{ "url", "title" }` the focused tab, for the screen watcher
///   POST /dark    → `DarkPages` changed from the extension's popup
///   POST /reader  → `{ "url", "title", "author", "html", "source", "selection"? }` save a page to Focus's reading list
///     (selected text becomes a highlight); `/reader/status`, `/reader/open`, `/reader/remove` take `{ "url" }`
///   POST /youtube → `{ "videos": [{ "id", "title", "channel" }], "page"? }` → `{ "verdicts": { id: { "keep", "source", "why"? } } }`
///     (videos still being judged are left out; `page` is the extension's report, kept in Focus/youtube/page.json)
///   POST /youtube/channel → `{ "channel", "allow": true | false | null }` always show / always hide / forget
///   POST /youtube/video → `{ "id", "title", "channel", "keep": true | false | null }` show / hide this one video / forget
///   POST /youtube/log → `{ "events": [{ "event", "id"?, "title"?, "channel"?, "page"?, "watching"?, "mode"? }] }`
///     appended to Focus/youtube/feed-log.jsonl (`judge: "manual"` on /youtube = hide-by-hand, nothing judged)
///
/// Only browsers attach an `Origin`, and a web page can't forge one, so any
/// request whose Origin isn't the extension is refused. Local processes are
/// trusted (they could write the store directly anyway).
final class BrowserBridge: ObservableObject {
    static let shared = BrowserBridge()
    static let port: UInt16 = 47821
    /// Pinned by the `key` in ChromeExtension/manifest.json.
    static let extensionOrigin = "chrome-extension://dljnfclilnaccokglnomfjlbbanapflo"

    struct State: Encodable {
        let blocking: Bool
        let domains: [String]
        let label: String
        let isFocus: Bool
        let onBreak: Bool
        let paused: Bool
        let bypassAllowed: Bool
        let sessionStart: Double?
        let todayBlocked: Int
        let darkPages: DarkPages
        /// Set by Sync now: the extension fetches the signed-in LeetCode history when this is newer than its last run.
        let leetCodeAsk: Double
        let leetCodeSyncEnabled: Bool
        let mobileYouTubeSyncEnabled: Bool
    }

    /// The extension runs the schedule itself, so it keeps working while Focus is quit.
    struct DarkPages: Codable, Equatable {
        let mode: String
        let from: Int
        let to: Int
        let brightness: Int
        let contrast: Int

        var revision: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return (try? encoder.encode(self))?.base64EncodedString() ?? ""
        }
    }

    private struct DarkUpdate: Encodable {
        let dark: DarkPages
        let revision: String
        init(_ dark: DarkPages) { self.dark = dark; revision = dark.revision }
    }

    @Published private(set) var lastContact: Date?

    struct Tab { let url: String; let title: String; let at: Date }
    /// Focused Chrome tab (non-incognito), kept in memory only.
    @MainActor private(set) var activeTab: Tab?
    @MainActor private(set) var focusReport: BrowserWindowPrivacy.Report?
    @Published private(set) var listenError: String?

    var stateProvider: (() -> State)?
    var onEvents: (([BrowserStore.Event]) -> Void)?
    var onDarkPages: ((DarkPages) -> Void)?
    var onReaderSave: (@MainActor (ReaderPage) async -> (status: String, error: String?))?
    var onLeetCodeHistory: (@MainActor (Data) -> Void)?
    var onMobileYouTube: (@MainActor (Data) -> Void)?

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.magnus.focus.browser-bridge")
    private var darkObservation: AnyCancellable?
    private var currentDark: DarkPages?
    private var darkWaiters: [UUID: NWConnection] = [:]

    func observeDarkPages(_ settings: AppSettings) {
        darkObservation = Publishers.CombineLatest4(settings.$darkPagesMode, settings.$darkPagesFrom,
                                                     settings.$darkPagesTo, settings.$darkPagesBrightness)
            .combineLatest(settings.$darkPagesContrast)
            .map { values, contrast in
                DarkPages(mode: values.0, from: values.1, to: values.2, brightness: values.3, contrast: contrast)
            }
            .removeDuplicates()
            .debounce(for: .milliseconds(10), scheduler: queue)
            .sink { [weak self] dark in self?.publishDark(dark) }
    }

    private func publishDark(_ dark: DarkPages) {
        guard currentDark != dark else { return }
        currentDark = dark
        for id in Array(darkWaiters.keys) { finishDarkWait(id) }
    }

    private func finishDarkWait(_ id: UUID) {
        guard let conn = darkWaiters.removeValue(forKey: id), let dark = currentDark else { return }
        respond(conn, status: "200 OK", json: try? JSONEncoder().encode(DarkUpdate(dark)))
    }

    /// Copies the bundled `ChromeExtension` folder into Application Support so Chrome can
    /// load it unpacked from a stable path that survives Focus.app updates.
    static func prepareChromeExtensionFolder() -> URL? {
        let fm = FileManager.default
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("ChromeExtension", isDirectory: true),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("ChromeExtension", isDirectory: true),
        ]
        guard let src = candidates.compactMap({ $0 }).first(where: {
            fm.fileExists(atPath: $0.appendingPathComponent("manifest.json").path)
        }) else { return nil }
        let dest = FocusModelContainer.appSupportFocusDir.appendingPathComponent("ChromeExtension", isDirectory: true)
        do {
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
            try fm.copyItem(at: src, to: dest)
            let testsDir = dest.appendingPathComponent("tests", isDirectory: true)
            if fm.fileExists(atPath: testsDir.path) { try? fm.removeItem(at: testsDir) }
            return dest
        } catch {
            return src
        }
    }

    /// Silently refreshes `~/Library/Application Support/Focus/ChromeExtension` whenever the user
    /// already has the unpacked extension folder installed and Focus updated to a newer build.
    static func syncChromeExtensionIfInstalledOnVersionBump() {
        let dest = FocusModelContainer.appSupportFocusDir.appendingPathComponent("ChromeExtension", isDirectory: true)
        guard FileManager.default.fileExists(atPath: dest.path) else { return }
        let build = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? ""
        let key = "focus.chromeExtensionSyncedBuild"
        guard !build.isEmpty, UserDefaults.standard.string(forKey: key) != build else { return }
        if prepareChromeExtensionFolder() != nil {
            UserDefaults.standard.set(build, forKey: key)
        }
    }

    func start() {
        guard listener == nil else { return }
        let params = NWParameters.tcp
        params.acceptLocalOnly = true
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
        do {
            let l = try NWListener(using: params)
            l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
            l.stateUpdateHandler = { [weak self] state in
                guard case .failed(let err) = state else { return }
                DispatchQueue.main.async { self?.listenError = err.localizedDescription }
                l.cancel()
                self?.listener = nil
                self?.queue.asyncAfter(deadline: .now() + 10) { self?.start() }
            }
            l.start(queue: queue)
            listener = l
        } catch {
            listenError = error.localizedDescription
        }
    }

    // MARK: - HTTP

    private struct Request {
        let method: String
        let path: String
        let since: String?
        let headers: [String: String]
        let body: Data

        /// nil until the full request (headers + Content-Length body) has arrived.
        init?(_ data: Data) {
            guard let sep = data.range(of: Data("\r\n\r\n".utf8)),
                  let head = String(data: data[..<sep.lowerBound], encoding: .utf8) else { return nil }
            var lines = head.components(separatedBy: "\r\n")
            let parts = lines.removeFirst().split(separator: " ")
            guard parts.count >= 2 else { return nil }
            var h: [String: String] = [:]
            for line in lines {
                guard let i = line.firstIndex(of: ":") else { continue }
                h[line[..<i].lowercased()] = line[line.index(after: i)...].trimmingCharacters(in: .whitespaces)
            }
            let length = Int(h["content-length"] ?? "0") ?? 0
            let body = data[sep.upperBound...]
            guard body.count >= length else { return nil }
            method = String(parts[0])
            path = String(parts[1].split(separator: "?").first ?? "")
            since = URLComponents(string: String(parts[1]))?.queryItems?.first { $0.name == "since" }?.value
            headers = h
            self.body = Data(body.prefix(length))
        }
    }

    private func accept(_ conn: NWConnection) {
        conn.start(queue: queue)
        receive(conn, buffer: Data())
    }

    private func receive(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, done, error in
            guard let self else { conn.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            if let req = Request(buf) {
                self.handle(req, conn)
            } else if done || error != nil || buf.count > 12 * 1024 * 1024 {
                conn.cancel()
            } else {
                self.receive(conn, buffer: buf)
            }
        }
    }

    private func handle(_ req: Request, _ conn: NWConnection) {
        if let origin = req.headers["origin"], origin != Self.extensionOrigin {
            return respond(conn, status: "403 Forbidden", json: Data(#"{"error":"origin"}"#.utf8))
        }
        switch (req.method, req.path) {
        case ("OPTIONS", _):
            respond(conn, status: "204 No Content", json: nil)
        case ("GET", "/state"):
            DispatchQueue.main.async {
                self.lastContact = Date()
                let body = self.stateProvider.flatMap { try? JSONEncoder().encode($0()) } ?? Data("{}".utf8)
                self.queue.async { self.respond(conn, status: "200 OK", json: body) }
            }
        case ("GET", "/dark"):
            DispatchQueue.main.async {
                self.lastContact = Date()
                guard let dark = self.stateProvider?().darkPages else {
                    self.queue.async { self.respond(conn, status: "503 Service Unavailable", json: nil) }
                    return
                }
                self.queue.async {
                    self.publishDark(dark)
                    guard req.since == dark.revision else {
                        self.respond(conn, status: "200 OK", json: try? JSONEncoder().encode(DarkUpdate(dark)))
                        return
                    }
                    if self.darkWaiters.count >= 4, let id = self.darkWaiters.keys.first { self.finishDarkWait(id) }
                    let id = UUID()
                    self.darkWaiters[id] = conn
                    conn.stateUpdateHandler = { [weak self] state in
                        if case .cancelled = state { self?.darkWaiters.removeValue(forKey: id) }
                    }
                    self.queue.asyncAfter(deadline: .now() + 20) { [weak self] in self?.finishDarkWait(id) }
                }
            }
        case ("POST", "/tab"):
            let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            DispatchQueue.main.async {
                self.lastContact = Date()
                MainActor.assumeIsolated {
                    if let ts = obj?["ts"] as? Double, let window = obj?["focusedWindowId"] as? Int,
                       let incognito = obj?["incognito"] as? Bool {
                        let at = Date(timeIntervalSince1970: ts / 1000)
                        if abs(at.timeIntervalSinceNow) <= 10, at > (self.focusReport?.at ?? .distantPast) {
                            self.focusReport = .init(windowID: window, incognito: incognito, title: obj?["title"] as? String ?? "", at: at)
                            if window >= 0, !incognito, let url = obj?["url"] as? String, !url.isEmpty {
                                self.activeTab = Tab(url: url, title: obj?["title"] as? String ?? "", at: at)
                            } else { self.activeTab = nil }
                        }
                    } else if let url = obj?["url"] as? String, !url.isEmpty {
                        self.activeTab = Tab(url: url, title: obj?["title"] as? String ?? "", at: Date())
                        self.focusReport = nil
                    }
                }
                self.queue.async { self.respond(conn, status: "200 OK", json: Data(#"{"ok":true}"#.utf8)) }
            }
        case ("POST", "/dark"):
            guard let dark = try? JSONDecoder().decode(DarkPages.self, from: req.body),
                  ["off", "night", "system", "always"].contains(dark.mode),
                  (0..<1440).contains(dark.from), (0..<1440).contains(dark.to),
                  (50...150).contains(dark.brightness), (50...150).contains(dark.contrast) else {
                return respond(conn, status: "400 Bad Request", json: Data(#"{"error":"dark"}"#.utf8))
            }
            DispatchQueue.main.async {
                self.lastContact = Date()
                let base = (try? JSONSerialization.jsonObject(with: req.body) as? [String: Any])?["baseRevision"] as? String
                let latest = self.stateProvider?().darkPages
                if let base, let latest, base != latest.revision {
                    self.queue.async { self.respond(conn, status: "409 Conflict", json: try? JSONEncoder().encode(DarkUpdate(latest))) }
                    return
                }
                self.onDarkPages?(dark)
                self.queue.async {
                    self.publishDark(dark)
                    self.respond(conn, status: "200 OK", json: try? JSONEncoder().encode(DarkUpdate(dark)))
                }
            }
        case ("POST", "/reader"):
            let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let url = obj?["url"] as? String, !url.isEmpty else {
                return respond(conn, status: "400 Bad Request", json: Data(#"{"error":"url"}"#.utf8))
            }
            Task { @MainActor in
                self.lastContact = Date()
                let page = ReaderPage(url: url, title: obj?["title"] as? String ?? "", author: obj?["author"] as? String ?? "",
                                      html: obj?["html"] as? String ?? "", source: obj?["source"] as? String ?? "extension",
                                      selection: obj?["selection"] as? String ?? "")
                let before = ReaderStore.shared.item(url: url)
                let result = await self.onReaderSave?(page)
                    ?? ("error", "Focus isn't ready")
                var out = Self.readerStatus(url)
                out["status"] = result.status
                out["already"] = before != nil && before?.location != .archive
                out["highlighted"] = (ReaderStore.shared.item(url: url)?.highlights.count ?? 0) > (before?.highlights.count ?? 0)
                if let e = result.error { out["error"] = e }
                let body = try? JSONSerialization.data(withJSONObject: out)
                self.queue.async { self.respond(conn, status: "200 OK", json: body) }
            }
        case ("POST", "/reader/status"), ("POST", "/reader/open"), ("POST", "/reader/remove"):
            let url = ((try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any])?["url"] as? String ?? ""
            let path = req.path
            Task { @MainActor in
                self.lastContact = Date()
                if path == "/reader/open" {
                    ReaderWindowController.shared.open(select: ReaderStore.shared.item(url: url)?.id)
                } else if path == "/reader/remove", !url.isEmpty {
                    ReaderStore.shared.remove(url: url)
                }
                let body = try? JSONSerialization.data(withJSONObject: Self.readerStatus(url))
                self.queue.async { self.respond(conn, status: "200 OK", json: body) }
            }
        case ("POST", "/leetcode"):
            let body = req.body
            Task { @MainActor in
                self.lastContact = Date()
                self.onLeetCodeHistory?(body)
                self.queue.async { self.respond(conn, status: "200 OK", json: Data(#"{"ok":true}"#.utf8)) }
            }
        case ("POST", "/mobile/youtube"):
            let body = req.body
            Task { @MainActor in
                self.lastContact = Date()
                self.onMobileYouTube?(body)
                self.queue.async { self.respond(conn, status: "200 OK", json: Data(#"{"ok":true}"#.utf8)) }
            }
        case ("POST", "/youtube"):
            let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            let videos = (obj?["videos"] as? [[String: Any]] ?? []).compactMap { v -> YouTubeFeed.Video? in
                guard let id = v["id"] as? String, !id.isEmpty, let title = v["title"] as? String, !title.isEmpty else { return nil }
                return YouTubeFeed.Video(id: String(id.prefix(64)), title: String(title.prefix(300)),
                                         channel: String((v["channel"] as? String ?? "").prefix(120)))
            }
            let page = (obj?["page"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            let byHand = obj?["judge"] as? String == "manual"
            Task {
                if let page { await YouTubeFeedFilter.shared.note(page: page) }
                let verdicts = await YouTubeFeedFilter.shared.classify(videos, byHand: byHand)
                let out = verdicts.mapValues { v -> [String: Any] in
                    var d: [String: Any] = ["keep": v.keep, "source": v.source.rawValue]
                    if let why = v.why { d["why"] = why }
                    return d
                }
                let body = try? JSONSerialization.data(withJSONObject: ["verdicts": out])
                self.queue.async { self.respond(conn, status: "200 OK", json: body) }
            }
        case ("POST", "/youtube/channel"):
            let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let channel = obj?["channel"] as? String, !channel.isEmpty else {
                return respond(conn, status: "400 Bad Request", json: Data(#"{"error":"channel"}"#.utf8))
            }
            let allow = obj?["allow"] as? Bool
            Task {
                await YouTubeFeedFilter.shared.setChannel(channel, allow: allow)
                self.queue.async { self.respond(conn, status: "200 OK", json: Data(#"{"ok":true}"#.utf8)) }
            }
        case ("POST", "/youtube/log"):
            let body = req.body
            Task {
                await YouTubeFeedFilter.shared.log(body)
                self.queue.async { self.respond(conn, status: "200 OK", json: Data(#"{"ok":true}"#.utf8)) }
            }
        case ("POST", "/youtube/video"):
            let obj = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any]
            guard let id = obj?["id"] as? String, !id.isEmpty else {
                return respond(conn, status: "400 Bad Request", json: Data(#"{"error":"id"}"#.utf8))
            }
            let video = YouTubeFeed.Video(id: String(id.prefix(64)), title: String((obj?["title"] as? String ?? "").prefix(300)),
                                          channel: String((obj?["channel"] as? String ?? "").prefix(120)))
            let keep = obj?["keep"] as? Bool
            Task {
                await YouTubeFeedFilter.shared.setVideo(video, keep: keep)
                self.queue.async { self.respond(conn, status: "200 OK", json: Data(#"{"ok":true}"#.utf8)) }
            }
        case ("POST", "/events"):
            let events = Self.decodeEvents(req.body)
            DispatchQueue.main.async {
                self.lastContact = Date()
                self.onEvents?(events)
                self.queue.async { self.respond(conn, status: "200 OK", json: Data(#"{"ok":true}"#.utf8)) }
            }
        default:
            respond(conn, status: "404 Not Found", json: Data(#"{"error":"not found"}"#.utf8))
        }
    }

    @MainActor private static func readerStatus(_ url: String) -> [String: Any] {
        let store = ReaderStore.shared
        var out: [String: Any] = ["inbox": store.inboxCount, "saved": false]
        if !url.isEmpty, let item = store.item(url: url) {
            out["saved"] = true
            out["location"] = item.location.rawValue
            out["progress"] = item.progress
            out["highlights"] = item.highlights.count
        }
        return out
    }

    private func respond(_ conn: NWConnection, status: String, json: Data?) {
        let body = json ?? Data()
        var head = "HTTP/1.1 \(status)\r\n"
        head += "Content-Type: application/json\r\n"
        head += "Content-Length: \(body.count)\r\n"
        head += "Access-Control-Allow-Origin: \(Self.extensionOrigin)\r\n"
        head += "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
        head += "Access-Control-Allow-Headers: Content-Type\r\n"
        head += "Access-Control-Allow-Private-Network: true\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        conn.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in conn.cancel() })
    }

    // MARK: - Decoding

    private static func decodeEvents(_ body: Data) -> [BrowserStore.Event] {
        guard let root = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let raw = root["events"] as? [[String: Any]] else { return [] }
        func date(_ v: Any?) -> Date? { (v as? Double).map { Date(timeIntervalSince1970: $0 / 1000) } }
        func uuid(_ v: Any?) -> UUID? { (v as? String).flatMap(UUID.init) }
        return raw.compactMap { e in
            switch e["kind"] as? String {
            case "block":
                guard let id = uuid(e["id"]), let d = date(e["date"]), let domain = e["domain"] as? String else { return nil }
                return .block(id: id, date: d, domain: domain,
                              label: e["label"] as? String ?? "", wasFocus: e["isFocus"] as? Bool ?? false)
            case "reason":
                guard let id = uuid(e["id"]) else { return nil }
                return .reason(id: id, reason: e["reason"] as? String ?? "")
            case "bypass":
                guard let id = uuid(e["id"]) else { return nil }
                return .bypass(id: id, reason: e["reason"] as? String ?? "")
            case "span":
                guard let a = date(e["start"]), let b = date(e["end"]), let domain = e["domain"] as? String else { return nil }
                return .span(start: a, end: b, domain: domain)
            default:
                return nil
            }
        }
    }
}
