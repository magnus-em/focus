import Foundation
import SafariServices

/// Receives active foreground + playing-media tab spans from the Safari Web Extension's
/// `background.js` and appends them atomically to the shared App Group queue so `FocusPad`
/// uploads them to CloudKit (`DeviceActivity.Kind.web`) without Screen Time ghost-tab inflation.
final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    private static let appGroupID = "group.com.magnus.focus"

    private struct SafariWebEntry: Codable {
        let id: String
        let url: String
        let title: String
        let host: String
        let startMs: Double
        let endMs: Double
        let audio: Bool
    }

    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let message = item?.userInfo?[SFExtensionMessageKey] as? [String: Any]
        var saved = 0

        if let rawEntries = message?["entries"] as? [[String: Any]], !rawEntries.isEmpty,
           let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) {
            let fileURL = container.appendingPathComponent("safariWebQueue.json")
            var existing: [SafariWebEntry] = (try? Data(contentsOf: fileURL))
                .flatMap { try? JSONDecoder().decode([SafariWebEntry].self, from: $0) } ?? []
            var seenIDs = Set(existing.map(\.id))

            for raw in rawEntries {
                guard let id = raw["id"] as? String, !id.isEmpty,
                      let url = raw["url"] as? String, !url.isEmpty,
                      let startMs = raw["startMs"] as? Double,
                      let endMs = raw["endMs"] as? Double,
                      endMs - startMs >= 30_000,
                      seenIDs.insert(id).inserted else { continue }
                let title = (raw["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let host = raw["host"] as? String ?? (URL(string: url)?.host ?? "")
                let audio = raw["audio"] as? Bool ?? false
                existing.append(SafariWebEntry(
                    id: id, url: url, title: title.isEmpty ? host : title,
                    host: host, startMs: startMs, endMs: endMs, audio: audio
                ))
                saved += 1
            }

            if existing.count > 250 { existing = Array(existing.suffix(250)) }
            if saved > 0, let data = try? JSONEncoder().encode(existing) {
                try? data.write(to: fileURL, options: .atomic)
            }
        }

        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: ["ok": true, "saved": saved]]
        context.completeRequest(returningItems: [response], completionHandler: nil)
    }
}
