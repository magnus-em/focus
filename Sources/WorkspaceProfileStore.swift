import Foundation
import Combine
import FocusCore

/// Owns the active `WorkspaceProfile` (`Focus/profile.json`), controlling which
/// optional workflow modules appear in the standalone Focus app, which category
/// presets & classifier priors are active, and whether legacy personal seeds
/// apply (auto-detected strictly for existing pre-2.0 installs).
@MainActor
final class WorkspaceProfileStore: ObservableObject {
    static let shared = WorkspaceProfileStore()

    @Published private(set) var profile: WorkspaceProfile

    nonisolated private static var appSupportDir: URL {
        FocusModelContainer.appSupportFocusDir
    }

    nonisolated private static var fileURL: URL {
        appSupportDir.appendingPathComponent("profile.json")
    }

    /// True if this Mac already had pre-generalization Focus data before `profile.json` existed.
    /// Public release installs (`com.seismos.focus`) never auto-migrate into Magnus's legacy personal setup.
    nonisolated static func detectExistingLegacyInstall() -> Bool {
        if Bundle.main.bundleIdentifier == "com.seismos.focus" {
            return false
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let existing = WorkspaceProfile.decode(data) {
            return existing.isLegacyPersonalInstall
        }
        let prepTargets = appSupportDir.appendingPathComponent("prep/targets.json").path
        if fm.fileExists(atPath: prepTargets) {
            return true
        }
        let d = UserDefaults.standard
        if let tags = d.stringArray(forKey: "tags"),
           tags.contains("LeetCode") && tags.contains("Quant") && tags.contains("HW") {
            return true
        }
        return false
    }

    private init() {
        let loaded: WorkspaceProfile
        if let data = try? Data(contentsOf: Self.fileURL),
           let decoded = WorkspaceProfile.decode(data) {
            loaded = decoded
        } else if Self.detectExistingLegacyInstall() {
            loaded = WorkspaceProfile.legacyPersonalDefault(isLegacy: true)
            Self.saveToDisk(loaded)
        } else {
            loaded = WorkspaceProfile.forPreset(.general)
            Self.saveToDisk(loaded)
        }
        self.profile = loaded
        WorkspaceTaxonomy.apply(loaded)
        if !loaded.isLegacyPersonalInstall {
            CoachCourse.setRoster([], allowEmpty: true)
        }
    }

    var isLegacyPersonalInstall: Bool { profile.isLegacyPersonalInstall }

    func isEnabled(_ module: FocusModule) -> Bool {
        profile.isEnabled(module)
    }

    func setModule(_ module: FocusModule, enabled: Bool) {
        var next = profile
        if enabled {
            next.enabledModules.insert(module)
        } else {
            next.enabledModules.remove(module)
        }
        next.updatedAt = Date()
        commit(next)
    }

    func setOpenWindowOnLaunch(_ open: Bool) {
        var next = profile
        next.openWindowOnLaunch = open
        next.updatedAt = Date()
        commit(next)
    }

    func setDeepStretchTarget(_ minutes: Int) {
        var next = profile
        next.deepStretchTargetMinutes = max(15, min(180, minutes))
        next.updatedAt = Date()
        commit(next)
    }

    func setPersonaSummary(_ text: String) {
        var next = profile
        next.personaSummary = text.trimmingCharacters(in: .whitespacesAndNewlines)
        next.updatedAt = Date()
        commit(next)
    }

    func setUserLifeDescription(_ text: String) {
        var next = profile
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        next.userLifeDescription = cleaned
        if !cleaned.isEmpty {
            next.personaSummary = String(cleaned.prefix(260))
        }
        next.updatedAt = Date()
        commit(next)
    }

    func setAdaptiveCategories(_ enabled: Bool) {
        var next = profile
        next.adaptiveCategoriesEnabled = enabled
        next.updatedAt = Date()
        commit(next)
    }

    func applyEvolvedProfile(_ next: WorkspaceProfile, settings: AppSettings?) {
        commit(next)
        if let settings {
            settings.tags = next.tagNames
            settings.lifeTags = next.lifeTagNames
            if !next.focusTagNames.contains(settings.quickStartTag), let first = next.focusTagNames.first {
                settings.quickStartTag = first
            }
        }
        GoalsStore.shared.syncStarterGoalIfUnedited(for: next)
    }

    func finishOnboardingFromPlan(
        _ plan: TaxonomyEvolver.InitialPlan,
        userDescription: String,
        settings: AppSettings
    ) {
        let next = TaxonomyEvolver.makeProfile(from: plan, userDescription: userDescription)
        commit(next)
        settings.tags = next.tagNames
        settings.lifeTags = next.lifeTagNames
        settings.dailyGoal = next.defaultDailyGoalHours
        if let first = next.focusTagNames.first {
            settings.quickStartTag = first
        }
        settings.hasCompletedOnboarding = true
        GoalsStore.shared.syncStarterGoalIfUnedited(for: next)
        TaxonomyEvolutionStore.shared.logOnboardingSynthesis(description: userDescription, plan: plan)
    }

    func applyPreset(_ preset: WorkflowPreset, syncCategoriesTo settings: AppSettings? = nil, updateGoal: Bool = false) {
        var next = WorkspaceProfile.forPreset(preset)
        next.openWindowOnLaunch = profile.openWindowOnLaunch
        next.isLegacyPersonalInstall = profile.isLegacyPersonalInstall
        next.enableFocusProjectAdminRule = profile.enableFocusProjectAdminRule
        commit(next)
        if let settings {
            settings.tags = next.tagNames
            settings.lifeTags = next.lifeTagNames
            if let firstFocus = next.focusTagNames.first {
                settings.quickStartTag = firstFocus
            }
            if updateGoal {
                settings.dailyGoal = next.defaultDailyGoalHours
            }
        }
        GoalsStore.shared.syncStarterGoalIfUnedited(for: next)
    }

    func finishOnboarding(
        preset: WorkflowPreset,
        customFocusCategories: [String],
        dailyGoalHours: Int,
        enableCourses: Bool = false,
        settings: AppSettings
    ) {
        var next = WorkspaceProfile.forPreset(preset)
        if enableCourses {
            next.enabledModules.insert(.courses)
        }
        let cleaned = customFocusCategories
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !cleaned.isEmpty {
            let existingByLower = Dictionary(uniqueKeysWithValues: next.categories.map { ($0.name.lowercased(), $0) })
            let life = next.categories.filter { !$0.role.isFocus }
            let focusDefs: [CategoryDefinition] = cleaned.enumerated().map { idx, name in
                if let existing = existingByLower[name.lowercased()], existing.role.isFocus {
                    return existing
                }
                if name.caseInsensitiveCompare("Coursework") == .orderedSame {
                    return CategoryDefinition(
                        name: name,
                        role: .deepWork(bucket: idx % 3),
                        icon: "book.closed.fill",
                        classifierHint: "classes, problem sets, homework, lectures, quantum mechanics or course readings",
                        appPriors: ["bcourses.berkeley.edu", "canvas", "gradescope", "piazza", "edstem", "pset", "homework", "syllabus"]
                    )
                }
                return CategoryDefinition(
                    name: name,
                    role: .deepWork(bucket: idx % 3),
                    icon: nil,
                    classifierHint: "focused work on \(name)",
                    appPriors: []
                )
            }
            next.categories = focusDefs + life
        }
        next.defaultDailyGoalHours = max(1, min(14, dailyGoalHours))
        next.openWindowOnLaunch = true
        next.updatedAt = Date()
        commit(next)

        settings.tags = next.tagNames
        settings.lifeTags = next.lifeTagNames
        settings.dailyGoal = next.defaultDailyGoalHours
        if let first = next.focusTagNames.first {
            settings.quickStartTag = first
        }
        settings.hasCompletedOnboarding = true
        GoalsStore.shared.syncStarterGoalIfUnedited(for: next)
    }

    private func commit(_ next: WorkspaceProfile) {
        profile = next
        WorkspaceTaxonomy.apply(next)
        Self.saveToDisk(next)
    }

    private static func saveToDisk(_ profile: WorkspaceProfile) {
        guard let data = profile.encoded() else { return }
        try? FileManager.default.createDirectory(at: appSupportDir, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
    }
}
