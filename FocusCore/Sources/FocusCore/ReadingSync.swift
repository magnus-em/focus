import CloudKit
import Foundation

/// Private-zone CloudKit sync for Focus's Reading List (`FocusReadingList` zone).
/// Mirrors `DeviceActivityCloud`: zero SwiftData migration risk, metadata fields + `CKAsset`
/// for cleaned HTML / PDF payloads so Mac, iPhone, and iPad share one library and highlights.
public enum ReadingListCloud {
    static let recordType = "ReadingArticle"
    static let zoneID = CKRecordZone.ID(zoneName: "FocusReadingList", ownerName: CKCurrentUserDefaultName)
    static var database: CKDatabase { CKContainer(identifier: "iCloud.com.magnus.focustracker").privateCloudDatabase }
    nonisolated(unsafe) private static var zoneReady = false

    public struct SyncedPayload: Sendable {
        public var item: ReadingItem
        public var contentData: Data?
        public var isPDF: Bool

        public init(item: ReadingItem, contentData: Data?, isPDF: Bool) {
            self.item = item; self.contentData = contentData; self.isPDF = isPDF
        }
    }

    private static func ensureZone() async throws {
        guard !zoneReady else { return }
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
        zoneReady = true
    }

    public static func save(_ item: ReadingItem, contentFileURL: URL?) async throws {
        #if targetEnvironment(simulator)
        return
        #else
        guard FocusModelContainer.hasCloudKitEntitlement else { return }
        try await ensureZone()
        let recordID = CKRecord.ID(recordName: item.id.uuidString, zoneID: zoneID)
        let record = CKRecord(recordType: recordType, recordID: recordID)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        record["metaJSON"] = String(decoding: try encoder.encode(item), as: UTF8.self)
        record["updatedAt"] = Date()
        record["isPDF"] = (item.isPDF ?? false) ? 1 : 0
        if let fileURL = contentFileURL, FileManager.default.fileExists(atPath: fileURL.path) {
            record["contentAsset"] = CKAsset(fileURL: fileURL)
        }
        _ = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
        #endif
    }

    public static func delete(id: UUID) async throws {
        #if targetEnvironment(simulator)
        return
        #else
        guard FocusModelContainer.hasCloudKitEntitlement else { return }
        try await ensureZone()
        let recordID = CKRecord.ID(recordName: id.uuidString, zoneID: zoneID)
        _ = try await database.modifyRecords(saving: [], deleting: [recordID])
        #endif
    }

    public static func changes(since token: CKServerChangeToken?) async throws -> (upserts: [SyncedPayload], deletedIDs: [UUID], token: CKServerChangeToken?) {
        #if targetEnvironment(simulator)
        return ([], [], token)
        #else
        guard FocusModelContainer.hasCloudKitEntitlement else { return ([], [], token) }
        var upserts: [SyncedPayload] = []
        var deleted: [UUID] = []
        var current = token
        var more = true
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        while more {
            let page: (modificationResultsByID: [CKRecord.ID: Result<CKDatabase.RecordZoneChange.Modification, Error>],
                       deletions: [CKDatabase.RecordZoneChange.Deletion], changeToken: CKServerChangeToken, moreComing: Bool)
            do {
                page = try await database.recordZoneChanges(inZoneWith: zoneID, since: current)
            } catch let e as CKError where e.code == .zoneNotFound {
                return ([], [], current)
            }
            for (_, result) in page.modificationResultsByID {
                guard case .success(let mod) = result,
                      let json = mod.record["metaJSON"] as? String,
                      let item = try? decoder.decode(ReadingItem.self, from: Data(json.utf8)) else { continue }
                let assetData = (mod.record["contentAsset"] as? CKAsset)?.fileURL.flatMap { try? Data(contentsOf: $0) }
                let isPDF = (mod.record["isPDF"] as? Int ?? 0) == 1 || (item.isPDF ?? false)
                upserts.append(SyncedPayload(item: item, contentData: assetData, isPDF: isPDF))
            }
            for del in page.deletions {
                if let uuid = UUID(uuidString: del.recordID.recordName) { deleted.append(uuid) }
            }
            current = page.changeToken
            more = page.moreComing
        }
        return (upserts, deleted, current)
        #endif
    }
}
