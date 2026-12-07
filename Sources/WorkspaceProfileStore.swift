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

    /// Adds a user-created category to both `WorkspaceProfile` (`WorkspaceTaxonomy.active`) and `AppSettings`.
    /// When `isLife` is false, inserts before life categories so focus pills stay grouped together.
    @discardableResult
    func addCategory(_ rawName: String, isLife: Bool = false, settings: AppSettings) -> Bool {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let existsInSettings = settings.tags.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
        let existsInProfile = profile.categories.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        guard !existsInSettings else { return false }

        if profile.isLegacyPersonalInstall {
            settings.tags.append(name)
            if isLife && !settings.lifeTags.contains(name) { settings.lifeTags.append(name) }
            return true
        }

        var next = profile
        if !existsInProfile {
            let focusCount = next.categories.filter { $0.role.isFocus }.count
            let def = CategoryDefinition(
                name: name,
                role: isLife ? .life : .deepWork(bucket: focusCount % 3),
                icon: nil,
                classifierHint: isLife ? "personal time: \(name)" : "focused work on \(name)",
                appPriors: []
            )
            if isLife {
                next.categories.append(def)
            } else {
                let insertIdx = next.categories.firstIndex(where: { !$0.role.isFocus }) ?? next.categories.endIndex
                next.categories.insert(def, at: insertIdx)
            }
            next.updatedAt = Date()
        }
        applyEvolvedProfile(next, settings: settings)
        return true
    }

    func removeCategory(_ name: String, settings: AppSettings) {
        if profile.isLegacyPersonalInstall {
            settings.tags.removeAll { $0 == name }
            settings.lifeTags.removeAll { $0 == name }
            return
        }
        var next = profile
        next.categories.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        next.updatedAt = Date()
        applyEvolvedProfile(next, settings: settings)
    }

    func setCategoryIsLife(_ name: String, isLife: Bool, settings: AppSettings) {
        if profile.isLegacyPersonalInstall {
            if isLife {
                if !settings.lifeTags.contains(name) { settings.lifeTags.append(name) }
            } else {
                settings.lifeTags.removeAll { $0 == name }
            }
            return
        }
        var next = profile
        if let idx = next.categories.firstIndex(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            let focusCount = next.categories.filter { $0.role.isFocus }.count
            next.categories[idx].role = isLife ? .life : .deepWork(bucket: focusCount % 3)
            next.updatedAt = Date()
            applyEvolvedProfile(next, settings: settings)
        } else {
            if isLife {
                if !settings.lifeTags.contains(name) { settings.lifeTags.append(name) }
            } else {
                settings.lifeTags.removeAll { $0 == name }
            }
        }
    }

    func swapCategories(at i: Int, with j: Int, settings: AppSettings) {
        guard settings.tags.indices.contains(i), settings.tags.indices.contains(j), i != j else { return }
        if profile.isLegacyPersonalInstall {
            settings.tags.swapAt(i, j)
            return
        }
        var ordered = settings.tags
        ordered.swapAt(i, j)
        var next = profile
        let byName = Dictionary(uniqueKeysWithValues: next.categories.map { ($0.name, $0) })
        var reordered = ordered.compactMap { byName[$0] }
        let kept = Set(reordered.map(\.name))
        reordered.append(contentsOf: next.categories.filter { !kept.contains($0.name) })
        next.categories = reordered
        next.updatedAt = Date()
        applyEvolvedProfile(next, settings: settings)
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

    /// Silently merges background AI-enriched hints and appPriors onto existing focus categories
    /// without altering the user's chosen category names.
    func applyEnrichedHints(from plan: TaxonomyEvolver.InitialPlan) {
        var next = profile
        var changed = false
        if !plan.personaSummary.isEmpty && next.personaSummary != plan.personaSummary {
            next.personaSummary = plan.personaSummary
            changed = true
        }
        for i in next.categories.indices where next.categories[i].role.isFocus {
            guard let enriched = plan.categories.first(where: { $0.name.caseInsensitiveCompare(next.categories[i].name) == .orderedSame }) else {
                continue
            }
            if !enriched.hint.isEmpty && enriched.hint != next.categories[i].classifierHint {
                next.categories[i].classifierHint = enriched.hint
                changed = true
            }
            let existing = Set(next.categories[i].appPriors.map { $0.lowercased() })
            let extra = enriched.appPriors.filter { !existing.contains($0.lowercased()) }
            if !extra.isEmpty {
                next.categories[i].appPriors.append(contentsOf: extra)
                changed = true
            }
        }
        if changed {
            next.updatedAt = Date()
            commit(next)
            TaxonomyEvolutionStore.shared.logOnboardingSynthesis(description: next.userLifeDescription, plan: plan)
        }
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
