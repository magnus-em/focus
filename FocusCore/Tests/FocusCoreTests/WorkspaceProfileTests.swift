import Foundation
import XCTest
@testable import FocusCore

final class WorkspaceProfileTests: XCTestCase {
    override func tearDown() {
        WorkspaceTaxonomy.resetToLegacyDefault()
        super.tearDown()
    }

    func testFinancePresetHidesCSInterviewModulesAndMapsCategories() {
        let profile = WorkspaceProfile.forPreset(.financeConsulting)
        XCTAssertFalse(profile.isEnabled(.interviewPrep))
        XCTAssertFalse(profile.isEnabled(.courses))
        XCTAssertFalse(profile.isEnabled(.recruiting))
        XCTAssertFalse(profile.enableFocusProjectAdminRule)
        XCTAssertTrue(profile.openWindowOnLaunch)

        WorkspaceTaxonomy.apply(profile)
        XCTAssertEqual(CategoryGroup.of("Models"), .school)
        XCTAssertEqual(CategoryGroup.of("Decks"), .career)
        XCTAssertEqual(CategoryGroup.of("Research"), .learning)
        XCTAssertEqual(WorkspaceTaxonomy.displayGroupName(.school), "Analysis")
        XCTAssertEqual(WorkspaceTaxonomy.displayGroupName(.career), "Deliverables")
    }

    func testTier0ClassifierWorksWithoutLLM() {
        let finance = WorkspaceProfile.forPreset(.financeConsulting)
        let cats = finance.tagNames

        let excel = Tier0ScreenClassifier.classify(
            app: "Microsoft Excel", title: "LBO_Model_v3.xlsx", url: nil,
            availableCategories: cats, profile: finance
        )
        XCTAssertEqual(excel?.category, "Models")

        let deck = Tier0ScreenClassifier.classify(
            app: "Keynote", title: "Q4 Board Deck.key", url: nil,
            availableCategories: cats, profile: finance
        )
        XCTAssertEqual(deck?.category, "Decks")

        let reddit = Tier0ScreenClassifier.classify(
            app: "Google Chrome", title: "r/investing", url: "https://www.reddit.com/r/investing",
            availableCategories: cats, profile: finance
        )
        XCTAssertEqual(reddit?.category, "Leisure")

        let msg = Tier0ScreenClassifier.classify(
            app: "Messages", title: "Alex", url: nil,
            availableCategories: cats, profile: finance
        )
        XCTAssertEqual(msg?.category, "Social")
    }

    func testPersonalFocusProjectRuleOnlyFiresWhenEnabled() {
        let general = WorkspaceProfile.forPreset(.general)
        WorkspaceTaxonomy.apply(general)
        let generalDecision = ScreenClassificationPolicy.evaluate(
            category: "Projects", app: "Cursor", title: "FocusCore — WorkspaceProfile.swift", text: "deploy.sh Focus.store"
        )
        XCTAssertNotEqual(generalDecision.category, "Admin")

        WorkspaceTaxonomy.resetToLegacyDefault()
        let legacyDecision = ScreenClassificationPolicy.evaluate(
            category: "SWE", app: "Cursor", title: "FocusCore — WorkspaceProfile.swift", text: "deploy.sh Focus.store"
        )
        XCTAssertEqual(legacyDecision.category, "Admin")
    }

    func testProfileRoundTripSerialization() {
        let profile = WorkspaceProfile.forPreset(.softwareEngineer)
        let data = profile.encoded()
        XCTAssertNotNil(data)
        let decoded = WorkspaceProfile.decode(data!)
        XCTAssertEqual(decoded?.preset, .softwareEngineer)
        XCTAssertEqual(decoded?.enabledModules, profile.enabledModules)
        XCTAssertEqual(decoded?.bucketNames, profile.bucketNames)
    }

    func testAllOnboardingPresetsStartCleanWithZeroSpecializedModulesOrPersonalTags() {
        XCTAssertFalse(WorkflowPreset.onboardingChoices.contains(.techInterviewPrep))
        for preset in WorkflowPreset.onboardingChoices {
            let p = WorkspaceProfile.forPreset(preset)
            XCTAssertTrue(p.enabledModules.isEmpty, "\(preset) should start with clean Core sidebar")
            XCTAssertFalse(p.isLegacyPersonalInstall)
            XCTAssertFalse(p.enableFocusProjectAdminRule)
            let tags = Set(p.tagNames)
            XCTAssertFalse(tags.contains("LeetCode"))
            XCTAssertFalse(tags.contains("Quant"))
            XCTAssertFalse(tags.contains("Recruiting"))
            XCTAssertFalse(tags.contains("HW"))
        }

        CoachCourse.setRoster([], allowEmpty: true)
        XCTAssertTrue(CoachCourse.roster.isEmpty)
        CoachCourse.resetRosterToDefault()
    }
}
