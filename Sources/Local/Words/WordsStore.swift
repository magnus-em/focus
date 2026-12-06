#if FOCUS_LOCAL
import Foundation
import SwiftUI
#if canImport(WidgetKit)
import WidgetKit
#endif

@MainActor
final class WordsStore: ObservableObject {
    static let shared = WordsStore()

    enum Mode: String, CaseIterable, Identifiable {
        case library = "Library"
        case practice = "Practice"
        case talk = "Talk 60s"
        var id: String { rawValue }
    }

    @Published var mode: Mode = .library
    @Published var words: [VocabWord] = []
    @Published var selectedID: UUID?
    @Published var query: String = ""
    @Published var loading: Bool = false
    @Published var error: String?
    @Published var importText: String = ""
    @Published var importing: Bool = false
    @Published var importProgress: String?
    @Published var practiceFocusWordID: UUID? = nil

    private let folderName = "Words"
    private let fileName = "words.json"

    /// Shares `~/Library/Application Support/Words/words.json` directly with the standalone
    /// Words app & desktop widget so all saved words and practice history stay live in sync.
    var storageURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent(folderName, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    init() {
        reload()
    }

    func reload() {
        guard let url = storageURL,
              let data = try? Data(contentsOf: url),
              let loaded = try? JSONDecoder().decode([VocabWord].self, from: data)
        else { return }
        words = loaded
        if selectedID == nil || !words.contains(where: { $0.id == selectedID }) {
            selectedID = wordOfTheDay()?.id ?? words.first?.id
        }
    }

    private func persist() {
        guard let url = storageURL else { return }
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(words) else { return }
        try? data.write(to: url, options: .atomic)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    func open(mode: Mode, focusWordID: UUID? = nil) {
        self.practiceFocusWordID = focusWordID
        self.mode = mode
    }

    var filtered: [VocabWord] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let base = words.sorted { $0.term.localizedCaseInsensitiveCompare($1.term) == .orderedAscending }
        guard !q.isEmpty else { return base }
        return base.filter {
            $0.term.lowercased().contains(q) || $0.primaryDefinition.lowercased().contains(q)
        }
    }

    var selected: VocabWord? {
        words.first { $0.id == selectedID } ?? filtered.first
    }

    func wordOfTheDay(for date: Date = Date()) -> VocabWord? {
        guard !words.isEmpty else { return nil }
        let dayIndex = Int(date.timeIntervalSinceReferenceDate / 86_400)
        return words[abs(dayIndex) % words.count]
    }

    var dueWords: [VocabWord] {
        words.filter { $0.practice.isDue() }
    }

    var focusCount: Int {
        words.filter(\.practice.focus).count
    }

    var masteredCount: Int {
        words.filter { $0.practice.mastery >= .easy }.count
    }

    func practiceQueue(limit: Int = 8, focusOnly: Bool = false) -> [VocabWord] {
        let now = Date()
        let pool = focusOnly ? words.filter(\.practice.focus) : words
        let ranked = pool.sorted { a, b in
            if a.practice.focus != b.practice.focus { return a.practice.focus }
            let aDue = a.practice.isDue(at: now), bDue = b.practice.isDue(at: now)
            if aDue != bDue { return aDue }
            if a.practice.isNew != b.practice.isNew { return !a.practice.isNew }
            if a.practice.mastery != b.practice.mastery { return a.practice.mastery < b.practice.mastery }
            return (a.practice.due ?? .distantPast) < (b.practice.due ?? .distantPast)
        }
        return Array(ranked.prefix(limit))
    }

    func updatePractice(id: UUID, _ mutate: (inout VocabPractice) -> Void) {
        guard let i = words.firstIndex(where: { $0.id == id }) else { return }
        mutate(&words[i].practice)
        persist()
    }

    func toggleFocus(id: UUID) {
        updatePractice(id: id) { $0.focus.toggle() }
    }

    func addCurrentQuery() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        await lookupAndAdd(term, clearQueryOnSuccess: true)
    }

    func lookupAndAdd(_ rawTerm: String, clearQueryOnSuccess: Bool = false) async {
        let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        if let existing = words.first(where: { $0.term.caseInsensitiveCompare(term) == .orderedSame }) {
            selectedID = existing.id
            if clearQueryOnSuccess { query = "" }
            error = nil
            return
        }
        loading = true
        error = nil
        defer { loading = false }
        do {
            let word = try await VocabDictionaryAPI.lookup(term)
            words.insert(word, at: 0)
            persist()
            selectedID = word.id
            if clearQueryOnSuccess { query = "" }
        } catch {
            self.error = error.localizedDescription
        }
    }

    func importPastedList() async {
        let raw = importText
            .components(separatedBy: CharacterSet.newlines.union(CharacterSet(charactersIn: ",")))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !raw.isEmpty else { return }
        importing = true
        defer { importing = false }

        var added = 0
        var failed: [String] = []
        for (idx, term) in raw.enumerated() {
            importProgress = "Looking up \(idx + 1) of \(raw.count): \(term)…"
            if words.contains(where: { $0.term.caseInsensitiveCompare(term) == .orderedSame }) {
                continue
            }
            do {
                let w = try await VocabDictionaryAPI.lookup(term)
                words.append(w)
                added += 1
            } catch {
                failed.append(term)
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        persist()
        if selectedID == nil { selectedID = words.first?.id }
        importProgress = "Added \(added)." + (failed.isEmpty ? "" : " Not found: \(failed.joined(separator: ", "))")
        if failed.isEmpty { importText = "" }
    }

    func delete(_ word: VocabWord) {
        words.removeAll { $0.id == word.id }
        persist()
        if selectedID == word.id { selectedID = words.first?.id }
    }
}
#endif
