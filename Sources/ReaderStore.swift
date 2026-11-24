import CloudKit
import Foundation
import FocusCore
import PDFKit
import Security

struct ReaderPage {
    var url: String
    var title: String
    var author: String
    /// The page as the user's browser sees it (signed in past paywalls). Memory only until extracted.
    var html: String
    var source: String
    /// Text selected on the page when it was saved; kept as a highlight.
    var selection: String = ""
}

/// Focus's read-later library, a small Readwise Reader of its own (the Readwise trial
/// ended 11/6). Pages come from the block page's "Save for later", the extension's
/// Save page / context menu, a pasted link, or an import of the Readwise library.
/// `Focus/reading/library.json` holds the list; `Focus/reading/articles/<id>.html`
/// the cleaned article, made by `ArticleExtractor`.
@MainActor
final class ReaderStore: ObservableObject {
    static let shared = ReaderStore()

    @Published private(set) var items: [ReadingItem] = []
    @Published private(set) var hasToken = ReaderKey.load() != nil
    @Published private(set) var importStatus: String? {
        didSet {
            guard let importStatus else { return }
            try? Data("\(ISO8601DateFormatter().string(from: Date())) \(importStatus)\n".utf8)
                .write(to: dir.appendingPathComponent("import-status.txt"), options: .atomic)
        }
    }
    @Published private(set) var importing = false
    @Published private(set) var fetching: Set<UUID> = []
    @Published private(set) var cloudSyncing = false

    private let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Focus/reading", isDirectory: true)
    private var libraryURL: URL { dir.appendingPathComponent("library.json") }
    private var articlesDir: URL { dir.appendingPathComponent("articles", isDirectory: true) }
    private var pdfsDir: URL { dir.appendingPathComponent("pdfs", isDirectory: true) }
    private static let cloudTokenKey = "readerCloudChangeToken"
    private var fetchQueue: [UUID] = []
    private var fetchRunning = false
    private var refreshingImports = false
    private var forcedFetch: Set<UUID> = []
    private var persistWork: DispatchWorkItem?

    init() {
        if let data = try? Data(contentsOf: libraryURL),
           let decoded = try? JSONDecoder.iso.decode([ReadingItem].self, from: data) {
            items = decoded
        }
        // 11/7: the Readwise import marked items as having text before writing it.
        for i in items.indices where items[i].hasContent {
            let fileExists = (items[i].isPDF == true)
                ? FileManager.default.fileExists(atPath: pdfURL(items[i].id).path)
                : FileManager.default.fileExists(atPath: articleURL(items[i].id).path)
            if !fileExists { items[i].hasContent = false }
        }
        migrateOldSaves()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            self?.refreshImportedArticles()
            await self?.syncCloud()
        }
    }

    var inboxCount: Int { items.filter { $0.location == .inbox }.count }

    func items(in location: ReadingItem.Location, matching query: String = "") -> [ReadingItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return items
            .filter { $0.location == location }
            .filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.host.contains(q)
                || ($0.author?.lowercased().contains(q) ?? false) || $0.tags.contains { $0.lowercased().contains(q) } }
            .sorted { $0.savedAt > $1.savedAt }
    }

    func item(_ id: UUID) -> ReadingItem? { items.first { $0.id == id } }

    func item(url: String) -> ReadingItem? {
        let key = ReadingURL.key(url)
        return items.first { ReadingURL.key($0.url) == key }
    }

    // MARK: Saving

    /// Returns "saved" or an error.
    func save(_ page: ReaderPage, label: String?, wasFocus: Bool?) async -> (status: String, error: String?) {
        guard let parsed = URL(string: page.url), ["http", "https"].contains(parsed.scheme?.lowercased() ?? "") else {
            return ("error", "Not a web page")
        }
        let key = ReadingURL.key(page.url)
        let id: UUID
        if let i = items.firstIndex(where: { ReadingURL.key($0.url) == key }) {
            if items[i].location == .archive { items[i].location = .inbox }
            items[i].savedAt = Date()
            id = items[i].id
        } else {
            let item = ReadingItem(url: page.url, title: page.title.isEmpty ? parsed.host ?? page.url : page.title,
                                   author: page.author.isEmpty ? nil : page.author, label: label, wasFocus: wasFocus,
                                   source: page.source)
            items.append(item)
            id = item.id
        }
        let quote = String(page.selection.trimmingCharacters(in: .whitespacesAndNewlines).prefix(4000))
        if !quote.isEmpty, item(id)?.highlights.contains(where: { $0.text == quote }) != true {
            _ = addHighlight(id, text: quote)
        }
        persist()
        if !page.html.isEmpty {
            await extract(id: id, html: page.html, baseURL: parsed)
        }
        if item(id)?.hasContent != true { enqueueFetch(id) }
        return ("saved", nil)
    }

    func addLink(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "https://" + s }
        guard URL(string: s)?.host != nil else { return }
        Task { _ = await save(ReaderPage(url: s, title: "", author: "", html: "", source: "app"), label: nil, wasFocus: nil) }
    }

    // MARK: Editing

    func move(_ id: UUID, to location: ReadingItem.Location) { update(id) { $0.location = location } }

    func delete(_ id: UUID) {
        items.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: articleURL(id))
        try? FileManager.default.removeItem(at: pdfURL(id))
        persist()
        Task { try? await ReadingListCloud.delete(id: id) }
    }

    func remove(url: String) {
        let key = ReadingURL.key(url)
        for item in items where ReadingURL.key(item.url) == key { delete(item.id) }
    }

    func setProgress(_ id: UUID, _ value: Double) {
        guard let i = items.firstIndex(where: { $0.id == id }), abs(items[i].progress - value) > 0.005 else { return }
        items[i].progress = min(1, max(0, value))
        persist(soon: true)
    }

    func markOpened(_ id: UUID) { update(id) { $0.openedAt = Date() } }

    func addHighlight(_ id: UUID, text: String) -> ReadingHighlight? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let h = ReadingHighlight(text: t)
        update(id) { $0.highlights.append(h) }
        return h
    }

    func removeHighlight(_ id: UUID, highlight: UUID) { update(id) { $0.highlights.removeAll { $0.id == highlight } } }

    func setNote(_ id: UUID, highlight: UUID, note: String) {
        update(id) { item in
            guard let i = item.highlights.firstIndex(where: { $0.id == highlight }) else { return }
            item.highlights[i].note = note.isEmpty ? nil : note
        }
    }

    private func update(_ id: UUID, _ change: (inout ReadingItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        items[i].updatedAt = Date()
        let updatedItem = items[i]
        persist()
        pushToCloud(updatedItem)
    }

    // MARK: Article & PDF content

    func articleURL(_ id: UUID) -> URL { articlesDir.appendingPathComponent("\(id.uuidString).html") }
    func pdfURL(_ id: UUID) -> URL { pdfsDir.appendingPathComponent("\(id.uuidString).pdf") }

    func articleHTML(_ id: UUID) -> String? { try? String(contentsOf: articleURL(id), encoding: .utf8) }
    func hasPDF(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: pdfURL(id).path) }

    /// Imports a local PDF file (e.g. a research paper or lecture notes) into the Reading List.
    @discardableResult
    func importPDF(from sourceURL: URL) -> UUID? {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: sourceURL), !data.isEmpty else { return nil }
        let doc = PDFDocument(data: data)
        let titleAttr = (doc?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let title = (titleAttr?.isEmpty == false ? titleAttr! : sourceURL.deletingPathExtension().lastPathComponent)
        let author = (doc?.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pages = doc?.pageCount ?? 0
        let id = UUID()
        try? FileManager.default.createDirectory(at: pdfsDir, withIntermediateDirectories: true)
        guard (try? data.write(to: pdfURL(id), options: .atomic)) != nil else { return nil }

        let item = ReadingItem(
            id: id,
            url: sourceURL.absoluteString,
            title: title,
            author: author?.isEmpty == false ? author : nil,
            siteName: "PDF" + (pages > 0 ? " · \(pages)p" : ""),
            savedAt: Date(),
            location: .inbox,
            tags: ["pdf"],
            wordCount: pages > 0 ? pages * 450 : nil,
            hasContent: true,
            source: "pdf",
            isPDF: true,
            updatedAt: Date()
        )
        items.insert(item, at: 0)
        persist()
        pushToCloud(item)
        return id
    }

    // MARK: iCloud Sync (ReadingListCloud)

    private func pushToCloud(_ item: ReadingItem) {
        let fileURL: URL? = item.hasContent ? ((item.isPDF == true) ? pdfURL(item.id) : articleURL(item.id)) : nil
        Task.detached(priority: .utility) {
            try? await ReadingListCloud.save(item, contentFileURL: fileURL)
        }
    }

    func syncCloud() async {
        guard !cloudSyncing else { return }
        cloudSyncing = true
        defer { cloudSyncing = false }
        let savedToken: CKServerChangeToken? = UserDefaults.standard.data(forKey: Self.cloudTokenKey).flatMap {
            try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: $0)
        }
        do {
            let (upserts, deletedIDs, newToken) = try await ReadingListCloud.changes(since: savedToken)
            var changed = false
            for id in deletedIDs {
                if items.contains(where: { $0.id == id }) {
                    items.removeAll { $0.id == id }
                    try? FileManager.default.removeItem(at: articleURL(id))
                    try? FileManager.default.removeItem(at: pdfURL(id))
                    changed = true
                }
            }
            for payload in upserts {
                let remote = payload.item
                if let data = payload.contentData {
                    if payload.isPDF {
                        try? FileManager.default.createDirectory(at: pdfsDir, withIntermediateDirectories: true)
                        try? data.write(to: pdfURL(remote.id), options: .atomic)
                    } else {
                        try? FileManager.default.createDirectory(at: articlesDir, withIntermediateDirectories: true)
                        try? data.write(to: articleURL(remote.id), options: .atomic)
                    }
                }
                if let idx = items.firstIndex(where: { $0.id == remote.id }) {
                    let localDate = items[idx].updatedAt ?? items[idx].savedAt
                    let remoteDate = remote.updatedAt ?? remote.savedAt
                    if remoteDate >= localDate {
                        // Merge highlights additively so highlights from Mac & iOS never clobber each other
                        let existingIDs = Set(remote.highlights.map(\.id))
                        var merged = remote
                        for h in items[idx].highlights where !existingIDs.contains(h.id) {
                            merged.highlights.append(h)
                        }
                        merged.progress = max(merged.progress, items[idx].progress)
                        items[idx] = merged
                        changed = true
                    }
                } else {
                    items.append(remote)
                    changed = true
                }
            }
            if let newToken, let data = try? NSKeyedArchiver.archivedData(withRootObject: newToken, requiringSecureCoding: true) {
                UserDefaults.standard.set(data, forKey: Self.cloudTokenKey)
            }
            if changed { persist() }
            // On first sync (no previous token), push local items up so iPhone/iPad gets the existing library
            if savedToken == nil {
                for item in items.prefix(60) { pushToCloud(item) }
            }
        } catch {
            // Silently ignore offline/CloudKit errors; retries on next activation
        }
    }

    /// Fetches the page again even when there's text already; the old text stays until the new one is in.
    func refetch(_ id: UUID) {
        update(id) { $0.contentError = nil }
        forcedFetch.insert(id)
        enqueueFetch(id, front: true)
    }

    func refetch(url: String) {
        let key = ReadingURL.key(url)
        for item in items where ReadingURL.key(item.url) == key { refetch(item.id) }
    }

    private func extract(id: UUID, html: String, baseURL: URL) async {
        guard let article = await ArticleExtractor.shared.extract(html: html, baseURL: baseURL) else { return }
        storeArticle(id, article: article)
    }

    private func storeArticle(_ id: UUID, article: ArticleExtractor.Article) {
        try? FileManager.default.createDirectory(at: articlesDir, withIntermediateDirectories: true)
        guard (try? Data(article.html.utf8).write(to: articleURL(id), options: .atomic)) != nil else { return }
        update(id) { item in
            item.hasContent = true
            item.contentError = nil
            item.wordCount = article.words
            if item.title.isEmpty || item.title == item.url || item.title == item.host, !article.title.isEmpty { item.title = article.title }
            if item.author == nil, !article.byline.isEmpty { item.author = article.byline }
            if item.siteName == nil, !article.siteName.isEmpty { item.siteName = article.siteName }
            if item.summary == nil, !article.excerpt.isEmpty { item.summary = article.excerpt }
            if item.imageURL == nil, !article.image.isEmpty { item.imageURL = article.image }
        }
    }

    private func enqueueFetch(_ id: UUID, front: Bool = false) {
        fetchQueue.removeAll { $0 == id }
        if front { fetchQueue.insert(id, at: 0) } else { fetchQueue.append(id) }
        runFetches()
    }

    /// Fills in articles that arrived without text (links, CSV imports, old saves), one at a time.
    func fetchMissing() {
        for item in items where !item.hasContent && item.contentError == nil && item.location != .archive {
            if !fetchQueue.contains(item.id) { fetchQueue.append(item.id) }
        }
        runFetches()
    }

    private func runFetches() {
        guard !fetchRunning else { return }
        fetchRunning = true
        Task {
            while !fetchQueue.isEmpty {
                let id = fetchQueue.removeFirst()
                let forced = forcedFetch.remove(id) != nil
                guard let item = item(id), !item.hasContent || forced, let url = URL(string: item.url) else { continue }
                fetching.insert(id)
                let error = await fetchArticle(id, url: url)
                fetching.remove(id)
                if let error { update(id) { $0.contentError = error } }
            }
            fetchRunning = false
        }
    }

    private func fetchArticle(_ id: UUID, url: URL) async -> String? {
        // Smart arXiv handling: try clean LaTeX HTML from ar5iv first, fall back to storing the real PDF.
        if let arxivID = ReadingURL.arxivID(url.absoluteString) {
            if let ar5iv = ReadingURL.ar5ivURL(arxivID: arxivID),
               case .success(let article) = await download(ar5iv) {
                storeArticle(id, article: article)
                update(id) { item in
                    item.siteName = "arXiv · \(arxivID)"
                    if !item.tags.contains("arxiv") { item.tags.append("arxiv") }
                }
                return nil
            }
            if let pdfURL = ReadingURL.arxivPDFURL(arxivID: arxivID),
               await downloadPDF(id, from: pdfURL, siteLabel: "arXiv PDF · \(arxivID)") {
                return nil
            }
        }
        if url.pathExtension.lowercased() == "pdf" {
            if await downloadPDF(id, from: url, siteLabel: url.host ?? "PDF") { return nil }
        }
        switch await download(url) {
        case .success(let article): storeArticle(id, article: article); return nil
        case .failure(let error): return error.message
        }
    }

    private func downloadPDF(_ id: UUID, from url: URL, siteLabel: String) async -> Bool {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code),
              data.starts(with: Data("%PDF".utf8)) else { return false }
        try? FileManager.default.createDirectory(at: pdfsDir, withIntermediateDirectories: true)
        guard (try? data.write(to: pdfURL(id), options: .atomic)) != nil else { return false }
        let doc = PDFDocument(data: data)
        let pages = doc?.pageCount ?? 0
        let pdfTitle = (doc?.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { item in
            item.isPDF = true
            item.hasContent = true
            item.contentError = nil
            item.siteName = siteLabel + (pages > 0 ? " · \(pages)p" : "")
            if pages > 0 { item.wordCount = pages * 450 }
            if let pdfTitle, !pdfTitle.isEmpty, (item.title.isEmpty || item.title == item.url || item.title == item.host) {
                item.title = pdfTitle
            }
        }
        return true
    }

    private struct FetchError: Error { var message: String }

    private func download(_ url: URL) async -> Result<ArticleExtractor.Article, FetchError> {
        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        req.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { return .failure(FetchError(message: "The site said \(code)")) }
            let type = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? ""
            guard type.isEmpty || type.contains("html") else { return .failure(FetchError(message: "Not an article page")) }
            let html = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
            guard let article = await ArticleExtractor.shared.extract(html: html, baseURL: resp.url ?? url),
                  article.words >= 80 else { return .failure(FetchError(message: "Couldn't find the article text")) }
            return .success(article)
        } catch {
            return .failure(FetchError(message: "Couldn't reach the site"))
        }
    }

    /// Readwise's cleaned copies drop image captions, some images and LaTeX (10/7:
    /// Karpathy's RNN post lost 5 of 12 images and every caption). When the site
    /// serves the article itself, our own extraction replaces Readwise's if it has
    /// 90–160% of the words, as many images and the same opening, so paywalled pieces keep theirs
    /// and a comment thread can't stand in for the post.
    func refreshImportedArticles() {
        guard !refreshingImports else { return }
        let key = "reader.refreshedFromSite"
        var done = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let todo = items.filter { $0.source == "readwise" && $0.hasContent && !done.contains($0.id.uuidString) }.map(\.id)
        guard !todo.isEmpty else { return }
        refreshingImports = true
        Task {
            for id in todo {
                if let item = item(id), let url = URL(string: item.url), let old = articleHTML(id),
                   case .success(let fresh) = await download(url) {
                    let images = { (h: String) in h.components(separatedBy: "<img").count - 1 }
                    let oldWords = ArticleExtractor.wordCount(old)
                    let ratio = Double(fresh.words) / Double(max(1, oldWords))
                    if ratio >= 0.9, ratio <= 1.6, images(fresh.html) >= images(old),
                       ArticleExtractor.sameOpening(old, fresh.html) {
                        storeArticle(id, article: fresh)
                    }
                }
                done.insert(id.uuidString)
                UserDefaults.standard.set(Array(done), forKey: key)
            }
            refreshingImports = false
        }
    }

    // MARK: Readwise import

    func setToken(_ token: String?) {
        ReaderKey.save(token)
        hasToken = ReaderKey.load() != nil
    }

    /// Pulls the whole Reader library (not the RSS feed) with its article HTML and
    /// highlights, through the token in the Keychain. Safe to run again: matched by
    /// Readwise id, then URL; local progress, location and highlights are kept.
    func importFromReadwise() {
        guard !importing, let token = ReaderKey.load() else { return }
        importing = true
        importStatus = "Connecting to Readwise…"
        Task {
            defer { importing = false }
            var cursor: String?
            var docs: [ReadwiseDocument] = []
            repeat {
                var c = URLComponents(string: "https://readwise.io/api/v3/list/")!
                c.queryItems = [URLQueryItem(name: "withHtmlContent", value: "true")]
                    + (cursor.map { [URLQueryItem(name: "pageCursor", value: $0)] } ?? [])
                var req = URLRequest(url: c.url!)
                req.timeoutInterval = 60
                req.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
                do {
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    let http = resp as? HTTPURLResponse
                    switch http?.statusCode ?? 0 {
                    case 200:
                        let page = try ReadwiseImport.parseListPage(data)
                        docs += page.documents
                        cursor = page.nextCursor
                        importStatus = "Downloaded \(docs.filter { $0.item != nil }.count) documents…"
                    case 429:
                        let wait = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 30
                        importStatus = "Readwise asked to slow down; waiting \(Int(wait))s…"
                        try await Task.sleep(nanoseconds: UInt64((wait + 1) * 1e9))
                    case 401, 403:
                        importStatus = "Readwise refused the token (the trial may have closed API access). Export a CSV from Reader instead and import that."
                        return
                    case let code:
                        importStatus = "Readwise said \(code). Try again later, or import a CSV export."
                        return
                    }
                } catch {
                    importStatus = "Couldn't reach Readwise: \(error.localizedDescription)"
                    return
                }
            } while cursor != nil
            let (added, updated, highlights) = merge(docs)
            importStatus = "Imported from Readwise: \(added) new, \(updated) already here, \(highlights) highlights."
            fetchMissing()
            refreshImportedArticles()
        }
    }

    private func merge(_ docs: [ReadwiseDocument]) -> (added: Int, updated: Int, highlights: Int) {
        var added = 0, updated = 0
        var localByRW: [String: UUID] = [:]
        for d in docs {
            guard var incoming = d.item else { continue }
            let key = ReadingURL.key(incoming.url)
            let id: UUID
            if let i = items.firstIndex(where: { ($0.readwiseID != nil && $0.readwiseID == d.id) || ReadingURL.key($0.url) == key }) {
                items[i].readwiseID = d.id
                if items[i].tags.isEmpty { items[i].tags = incoming.tags }
                if items[i].author == nil { items[i].author = incoming.author }
                if items[i].source == "csv" || items[i].source == "readwise" {
                    items[i].location = incoming.location
                    items[i].progress = max(items[i].progress, incoming.progress)
                }
                id = items[i].id
                updated += 1
            } else {
                incoming.id = UUID()
                items.append(incoming)
                id = incoming.id
                added += 1
            }
            localByRW[d.id] = id
            if let html = d.html, item(id)?.hasContent != true {
                try? FileManager.default.createDirectory(at: articlesDir, withIntermediateDirectories: true)
                let clean = ArticleExtractor.stripScripts(html)
                if (try? Data(clean.utf8).write(to: articleURL(id), options: .atomic)) != nil {
                    let words = ArticleExtractor.wordCount(clean)
                    update(id) { $0.hasContent = true; $0.wordCount = $0.wordCount ?? words }
                }
            }
        }
        var highlights = 0
        for d in docs {
            guard let (parent, h) = d.highlight, let id = localByRW[parent],
                  let i = items.firstIndex(where: { $0.id == id }),
                  !items[i].highlights.contains(where: { $0.text == h.text }) else { continue }
            items[i].highlights.append(h)
            highlights += 1
        }
        persist()
        return (added, updated, highlights)
    }

    /// Reader's library CSV (Preferences → Export) or Readwise's highlights CSV.
    func importCSV(_ file: URL) {
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            importStatus = "Couldn't read \(file.lastPathComponent)"
            return
        }
        let result = ReadwiseImport.parseCSV(text)
        var added = 0
        for incoming in result.items {
            let key = ReadingURL.key(incoming.url)
            if let i = items.firstIndex(where: { ReadingURL.key($0.url) == key }) {
                if items[i].readwiseID == nil { items[i].readwiseID = incoming.readwiseID }
                if items[i].tags.isEmpty { items[i].tags = incoming.tags }
                continue
            }
            items.append(incoming)
            added += 1
        }
        var highlights = 0
        for (urlKey, hs) in result.highlightsByURL {
            guard let i = items.firstIndex(where: { ReadingURL.key($0.url) == urlKey }) else { continue }
            for h in hs where !items[i].highlights.contains(where: { $0.text == h.text }) { items[i].highlights.append(h); highlights += 1 }
        }
        for (title, hs) in result.highlightsByTitle {
            guard let i = items.firstIndex(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) else { continue }
            for h in hs where !items[i].highlights.contains(where: { $0.text == h.text }) { items[i].highlights.append(h); highlights += 1 }
        }
        persist()
        if result.items.isEmpty && highlights == 0 {
            importStatus = "Nothing to import in \(file.lastPathComponent): it needs a URL or Highlight column."
        } else {
            importStatus = "Imported \(file.lastPathComponent): \(added) new articles, \(highlights) highlights. Fetching article text…"
        }
        fetchMissing()
    }

    // MARK: Persistence

    /// Saves made through Readwise before 11/6 were recorded in `reader-saves.json`.
    private func migrateOldSaves() {
        let old = dir.deletingLastPathComponent().appendingPathComponent("reader-saves.json")
        guard let data = try? Data(contentsOf: old),
              let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return }
        let iso = ISO8601DateFormatter()
        for r in rows {
            guard let url = r["url"] as? String, !items.contains(where: { ReadingURL.key($0.url) == ReadingURL.key(url) }) else { continue }
            items.append(ReadingItem(url: url, title: (r["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url,
                                     author: r["author"] as? String,
                                     savedAt: (r["savedAt"] as? String).flatMap(iso.date) ?? Date(),
                                     label: r["label"] as? String, wasFocus: r["wasFocus"] as? Bool,
                                     source: r["source"] as? String ?? "blocked"))
        }
        persist()
        try? FileManager.default.moveItem(at: old, to: old.appendingPathExtension("migrated"))
    }

    private func persist(soon: Bool = false) {
        persistWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.writeNow() }
        persistWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + (soon ? 2 : 0.05), execute: work)
    }

    private func writeNow() {
        guard let data = try? JSONEncoder.iso.encode(items) else { return }
        let url = libraryURL, folder = dir
        DispatchQueue.global(qos: .utility).async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    func flush() { persistWork?.cancel(); writeNow() }
}

/// The Readwise access token (readwise.io/access_token), in the login Keychain. Only
/// used to import the old Reader library now.
enum ReaderKey {
    static let service = "com.magnus.focus.readwise"

    static func load() -> String? {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }

    static func save(_ token: String?) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        SecItemDelete(base as CFDictionary)
        guard let token = token?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

private extension JSONEncoder {
    static let iso: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
}

private extension JSONDecoder {
    static let iso: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()
}
