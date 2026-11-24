import FocusCore
import SwiftUI
#if canImport(FamilyControls) && canImport(ManagedSettings)
import FamilyControls
import ManagedSettings
#endif

/// Cross-device iOS/iPadOS Screen Time Shield controller.
/// Mirrors the Mac/iPad focus state: when a focus block is actively running and
/// shielding is enabled, chosen distracting apps/categories are shielded automatically
/// via Apple's ManagedSettings framework. Fails gracefully if the FamilyControls
/// entitlement has not yet been approved for the signing profile.
@MainActor
final class ScreenTimeShieldManager: ObservableObject {
    static let shared = ScreenTimeShieldManager()

    private static let enabledKey = "screenTimeShield.enabled"
    private static let selectionKey = "screenTimeShield.selection"

    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
            if !enabled { clearShields() }
        }
    }
    @Published private(set) var authorized = false
    @Published private(set) var shieldsActive = false
    @Published private(set) var statusNote = ""

    #if canImport(FamilyControls) && canImport(ManagedSettings)
    @Published var selection = FamilyActivitySelection() {
        didSet { saveSelection() }
    }
    private let managedStore = ManagedSettingsStore()
    #endif

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        #if canImport(FamilyControls) && canImport(ManagedSettings)
        if let data = UserDefaults.standard.data(forKey: Self.selectionKey),
           let decoded = try? PropertyListDecoder().decode(FamilyActivitySelection.self, from: data) {
            selection = decoded
        }
        authorized = AuthorizationCenter.shared.authorizationStatus == .approved
        #endif
    }

    func requestAuthorization() async {
        #if canImport(FamilyControls) && canImport(ManagedSettings)
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            authorized = AuthorizationCenter.shared.authorizationStatus == .approved
            statusNote = authorized ? "Screen Time access granted." : "Screen Time access not approved."
        } catch {
            authorized = false
            statusNote = "FamilyControls entitlement required: \(error.localizedDescription)"
        }
        #else
        statusNote = "Screen Time controls are unavailable on this platform."
        #endif
    }

    func update(isFocusRunning: Bool) {
        guard enabled, authorized else {
            if shieldsActive { clearShields() }
            return
        }
        if isFocusRunning {
            applyShields()
        } else {
            clearShields()
        }
    }

    private func applyShields() {
        #if canImport(FamilyControls) && canImport(ManagedSettings)
        let apps = selection.applicationTokens
        let cats = selection.categoryTokens
        guard !apps.isEmpty || !cats.isEmpty else { return }
        managedStore.shield.applications = apps.isEmpty ? nil : apps
        managedStore.shield.applicationCategories = cats.isEmpty ? nil : .specific(cats)
        shieldsActive = true
        #endif
    }

    func clearShields() {
        #if canImport(FamilyControls) && canImport(ManagedSettings)
        managedStore.clearAllSettings()
        #endif
        shieldsActive = false
    }

    private func saveSelection() {
        #if canImport(FamilyControls) && canImport(ManagedSettings)
        if let data = try? PropertyListEncoder().encode(selection) {
            UserDefaults.standard.set(data, forKey: Self.selectionKey)
        }
        #endif
    }
}

struct ScreenTimeShieldSettingsSection: View {
    @ObservedObject private var shield = ScreenTimeShieldManager.shared
    @State private var showPicker = false

    var body: some View {
        Section("Focus Shields (Screen Time)") {
            Toggle("Shield apps during focus blocks", isOn: $shield.enabled)
            if shield.enabled {
                if !shield.authorized {
                    Button("Authorize Screen Time") {
                        Task { await shield.requestAuthorization() }
                    }
                } else {
                    #if canImport(FamilyControls) && canImport(ManagedSettings)
                    Button("Choose apps to shield…") { showPicker = true }
                        .familyActivityPicker(isPresented: $showPicker, selection: $shield.selection)
                    Text("\(shield.selection.applicationTokens.count) apps · \(shield.selection.categoryTokens.count) categories selected")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    #endif
                }
                if !shield.statusNote.isEmpty {
                    Text(shield.statusNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Automatically shields selected distracting apps whenever a focus block is running on your Mac, iPad, or iPhone.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
