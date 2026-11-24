import CloudKit
import FocusCore
import PDFKit
import SwiftUI
import WebKit

/// Synced iOS/iPadOS Reading List backed by `ReadingListCloud` (`FocusReadingList` private CloudKit zone).
@MainActor
final class PadReaderStore: ObservableObject {
    static let shared = PadReaderStore()

    @Published private(set) var items: [ReadingItem] = []
    @Published private(set) var syncing = false
    @Published private(set) var lastError: String?

    private static let tokenKey = "padReaderCloudToken"

    private let dir: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FocusReader", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }()

    private var indexURL: URL { dir.appendingPathComponent("items.json") }
    private var assetsDir: URL {
        let u = dir.appendingPathComponent("assets", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private init() {
        loadLocal()
    }

    func assetURL(for item: ReadingItem) -> URL {
        let ext = item.isPDF == true ? "pdf" : "html"
        return assetsDir.appendingPathComponent("\(item.id.uuidString).\(ext)")
    }

    func loadLocal() {
        guard let data = try? Data(contentsOf: indexURL) else { return }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        if let decoded = try? dec.decode([ReadingItem].self, from: data) {
            items = decoded.sorted { $0.savedAt > $1.savedAt }
        }
    }

    private func saveLocal() {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func sync(fullReset: Bool = false) async {
        guard !syncing else { return }
        syncing = true
        lastError = nil
        defer { syncing = false }
        let token: CKServerChangeToken? = fullReset ? nil : UserDefaults.standard.data(forKey: Self.tokenKey).flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        do {
            let (upserts, deletedIDs, newToken) = try await ReadingListCloud.changes(since: token)
            if let newToken, let data = try? NSKeyedArchiver.archivedData(withRootObject: newToken, requiringSecureCoding: true) {
                UserDefaults.standard.set(data, forKey: Self.tokenKey)
            }
            var byID = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
            for id in deletedIDs { byID.removeValue(forKey: id) }
            for payload in upserts {
                let remote = payload.item
                let local = byID[remote.id]
                let remoteDate = remote.updatedAt ?? remote.savedAt
                let localDate = local?.updatedAt ?? local?.savedAt ?? .distantPast
                if local == nil || remoteDate >= localDate {
                    byID[remote.id] = remote
                }
                if let contentData = payload.contentData {
                    let target = assetURL(for: remote)
                    try? contentData.write(to: target, options: .atomic)
                }
            }
            items = byID.values.sorted { $0.savedAt > $1.savedAt }
            saveLocal()
        } catch {
            lastError = error.localizedDescription
        }
    }

    func move(_ item: ReadingItem, to location: ReadingItem.Location) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].location = location
        items[idx].updatedAt = Date()
        let updated = items[idx]
        saveLocal()
        Task {
            let file = assetURL(for: updated)
            try? await ReadingListCloud.save(updated, contentFileURL: FileManager.default.fileExists(atPath: file.path) ? file : nil)
        }
    }

    func setProgress(_ item: ReadingItem, _ progress: Double) {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].progress = max(0, min(1, progress))
        items[idx].updatedAt = Date()
        let updated = items[idx]
        saveLocal()
        Task {
            try? await ReadingListCloud.save(updated, contentFileURL: nil)
        }
    }
}

struct PadReaderScreen: View {
    @ObservedObject private var store = PadReaderStore.shared
    @State private var location: ReadingItem.Location = .inbox
    @State private var query = ""

    private var filtered: [ReadingItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.items.filter { item in
            let site = item.siteName ?? item.host
            return item.location == location && (q.isEmpty || item.title.lowercased().contains(q) || site.lowercased().contains(q))
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Shelf", selection: $location) {
                Text("Inbox").tag(ReadingItem.Location.inbox)
                Text("Later").tag(ReadingItem.Location.later)
                Text("Archive").tag(ReadingItem.Location.archive)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)

            if let err = store.lastError {
                Text("iCloud sync note: \(err)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal)
                    .padding(.bottom, 4)
            }

            if filtered.isEmpty {
                ContentUnavailableView(
                    store.syncing ? "Syncing reading list…" : "No articles here",
                    systemImage: "book.closed",
                    description: Text("Articles, arXiv papers, and PDFs saved on your Mac sync here automatically over iCloud.")
                )
            } else {
                List {
                    ForEach(filtered) { item in
                        let site = item.siteName ?? item.host
                        let readMins = item.wordCount.map { max(1, $0 / 220) }
                        NavigationLink {
                            PadArticleDetailView(item: item)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    if item.isPDF == true {
                                        Text("PDF")
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                                            .foregroundStyle(Color.accentColor)
                                    }
                                    Text(site)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if let mins = readMins {
                                        Text("\(mins) min")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(item.title)
                                    .font(.headline)
                                    .lineLimit(2)
                                if let summary = item.summary, !summary.isEmpty {
                                    Text(summary)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                if item.progress > 0.02 {
                                    ProgressView(value: item.progress)
                                        .tint(.accentColor)
                                        .padding(.top, 2)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .swipeActions(edge: .trailing) {
                            if item.location != .archive {
                                Button("Archive") { store.move(item, to: .archive) }
                                    .tint(.green)
                            }
                            if item.location != .later {
                                Button("Later") { store.move(item, to: .later) }
                                    .tint(.orange)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .searchable(text: $query, prompt: "Search reading list")
        .refreshable { await store.sync() }
        .task { await store.sync() }
    }
}

private struct PadArticleDetailView: View {
    let item: ReadingItem
    @ObservedObject private var store = PadReaderStore.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let localFile = store.assetURL(for: item)
        let site = item.siteName ?? item.host
        VStack(spacing: 0) {
            if item.isPDF == true, FileManager.default.fileExists(atPath: localFile.path) {
                PadPDFKitView(url: localFile)
            } else if FileManager.default.fileExists(atPath: localFile.path),
                      let html = try? String(contentsOf: localFile, encoding: .utf8) {
                PadArticleWebView(html: html, title: item.title, site: site, dark: colorScheme == .dark)
            } else if let remote = URL(string: item.url), remote.scheme?.hasPrefix("http") == true {
                PadRemoteWebView(url: remote)
            } else {
                ContentUnavailableView("Article not cached offline", systemImage: "icloud.and.arrow.down")
            }
        }
        .navigationTitle(site)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if item.location != .archive {
                    Button {
                        store.move(item, to: .archive)
                    } label: {
                        Image(systemName: "archivebox")
                    }
                }
                if let u = URL(string: item.url), u.scheme?.hasPrefix("http") == true {
                    Link(destination: u) {
                        Image(systemName: "safari")
                    }
                }
            }
        }
    }
}

private struct PadPDFKitView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.document = PDFDocument(url: url)
        return v
    }
    func updateUIView(_ uiView: PDFView, context: Context) {}
}

private struct PadArticleWebView: UIViewRepresentable {
    let html: String
    let title: String
    let site: String
    let dark: Bool

    func makeUIView(context: Context) -> WKWebView {
        let w = WKWebView()
        w.isOpaque = false
        w.backgroundColor = .clear
        return w
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        let bg = dark ? "#141416" : "#FFFFFF"
        let fg = dark ? "#ECECEF" : "#1D1D1F"
        let muted = dark ? "#A1A1AA" : "#6E6E73"
        let wrapped = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width, initial-scale=1.0">
        <style>
        body { font-family: -apple-system, Georgia, serif; background: \(bg); color: \(fg); max-width: 680px; margin: 0 auto; padding: 20px 18px 60px; line-height: 1.65; font-size: 18px; }
        h1 { font-size: 26px; line-height: 1.25; margin-bottom: 6px; }
        .meta { color: \(muted); font-size: 13px; margin-bottom: 22px; font-family: -apple-system, sans-serif; }
        img { max-width: 100%; height: auto; border-radius: 8px; }
        pre, code { font-family: ui-monospace, Menlo, monospace; font-size: 14px; overflow-x: auto; }
        a { color: #3B82F6; }
        </style></head><body>
        <h1>\(title)</h1>
        <div class="meta">\(site)</div>
        \(html)
        </body></html>
        """
        uiView.loadHTMLString(wrapped, baseURL: nil)
    }
}

private struct PadRemoteWebView: UIViewRepresentable {
    let url: URL
    func makeUIView(context: Context) -> WKWebView { WKWebView() }
    func updateUIView(_ uiView: WKWebView, context: Context) {
        uiView.load(URLRequest(url: url))
    }
}
