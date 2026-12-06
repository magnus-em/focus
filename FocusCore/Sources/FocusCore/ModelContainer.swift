import Foundation
import SwiftData
#if os(macOS)
import Security
#endif

public enum FocusModelContainer {
    /// CloudKit container identifier — must match the iCloud entitlement
    /// configured in App Store Connect / the Xcode project settings.
    public static let cloudKitContainerID = "iCloud.com.magnus.focustracker"

    /// True when the running binary actually carries the CloudKit container entitlement.
    /// Direct Developer ID Mac builds without an embedded CloudKit provisioning profile
    /// lack this entitlement; initializing `NSPersistentCloudKitContainer` or
    /// `CKContainer(identifier:)` without it traps asynchronously (`SIGTRAP`).
    public static let hasCloudKitEntitlement: Bool = {
        #if os(macOS)
        if ProcessInfo.processInfo.environment["FOCUS_SANDBOX"] == "1" { return false }
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        let containers = SecTaskCopyValueForEntitlement(
            task,
            "com.apple.developer.icloud-container-identifiers" as CFString,
            nil
        ) as? [String] ?? []
        let services = SecTaskCopyValueForEntitlement(
            task,
            "com.apple.developer.icloud-services" as CFString,
            nil
        ) as? [String] ?? []
        return containers.contains(cloudKitContainerID) && services.contains("CloudKit")
        #else
        return true
        #endif
    }()

    /// The Mac app isn't sandboxed, so SwiftData's default store is
    /// ~/Library/Application Support/default.store, the same path every other
    /// unsandboxed process using SwiftData's defaults gets. On 11/11
    /// icloudmailagent opened it and migrated it to its own schema, which
    /// dropped every Focus table. iOS stores live in the app's own container.
    public static var storeURL: URL? {
        #if os(macOS)
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("Focus/Focus.store")
        #else
        return nil
        #endif
    }

    /// Build the SwiftData container. When `cloudKitSync` is true AND the host binary
    /// carries the CloudKit entitlement, data syncs to the user's iCloud private database.
    public static func make(cloudKitSync: Bool) throws -> ModelContainer {
        let schema = Schema(FocusSchema.allModels)
        let cloud: ModelConfiguration.CloudKitDatabase =
            (cloudKitSync && hasCloudKitEntitlement) ? .private(cloudKitContainerID) : .none

        let config: ModelConfiguration
        if let url = storeURL {
            try? FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: cloud)
        } else {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: cloud)
        }
        return try ModelContainer(for: schema, configurations: [config])
    }
}
