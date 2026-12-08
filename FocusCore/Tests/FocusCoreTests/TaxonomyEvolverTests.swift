import XCTest
@testable import FocusCore

final class TaxonomyEvolverTests: XCTestCase {

    // MARK: - Initial Plan Synthesis

    func testSynthesizesTheoreticalChemistryGradStudentWithClasses() {
        let desc = """
        First-year theoretical chemistry PhD student at UC Berkeley. Taking quantum mechanics \
        and stat mech classes to catch up, running PySCF simulations, reading chemistry papers, \
        and writing LaTeX notes. I want to cut down on YouTube and Reddit scrolling and hit 5h/day.
        """
        let plan = TaxonomyEvolver.synthesizeHeuristic(description: desc)
        let names = Set(plan.categories.map(\.name))

        XCTAssertTrue(names.contains("Research"))
        XCTAssertTrue(names.contains("Coursework"))
        XCTAssertTrue(names.contains("Papers"))
        XCTAssertEqual(plan.dailyGoalHours, 5)
        XCTAssertTrue(plan.enableCourses)
        XCTAssertTrue(plan.watchOutFor.contains("YouTube"))
        XCTAssertTrue(plan.watchOutFor.contains("Reddit"))
        XCTAssertGreaterThanOrEqual(plan.categories.count, TaxonomyEvolver.minFocusCategories)
        XCTAssertLessThanOrEqual(plan.categories.count, 4)

        let profile = TaxonomyEvolver.makeProfile(from: plan, userDescription: desc)
        XCTAssertTrue(profile.adaptiveCategoriesEnabled)
        XCTAssertFalse(profile.isLegacyPersonalInstall)
        XCTAssertFalse(profile.enableFocusProjectAdminRule)
        XCTAssertTrue(profile.enabledModules.contains(.courses))
        XCTAssertTrue(profile.enabledModules.contains(.notes))
        XCTAssertTrue(profile.enabledModules.contains(.reader))
        XCTAssertTrue(profile.enabledModules.contains(.siteBlocker))
        XCTAssertTrue(profile.enabledModules.contains(.aiUsage))
        XCTAssertFalse(profile.enabledModules.contains(.interviewPrep))
        XCTAssertFalse(profile.enabledModules.contains(.recruiting))
        XCTAssertEqual(profile.userLifeDescription, desc.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func testSynthesizesCSUndergradWithInterviewPrepAndML() {
        let desc = "CS undergrad taking systems classes, coding in C++ and Python, doing LeetCode interview prep and ML research. Aiming for 6 hours of deep work."
        let plan = TaxonomyEvolver.synthesizeHeuristic(description: desc)
        let names = Set(plan.categories.map(\.name))

        XCTAssertTrue(names.contains("Coursework"))
        XCTAssertTrue(names.contains("Coding"))
        XCTAssertEqual(plan.dailyGoalHours, 6)
        XCTAssertTrue(plan.enableCourses)
        XCTAssertLessThanOrEqual(plan.categories.count, 4)
    }

    func testSynthesizesFinanceUserWithoutCourses() {
        let desc = "Working in investment banking building Excel models, client decks, and industry diligence research."
        let plan = TaxonomyEvolver.synthesizeHeuristic(description: desc)
        let names = Set(plan.categories.map(\.name))

        XCTAssertTrue(names.contains("Analysis"))
        XCTAssertTrue(names.contains("Decks"))
        XCTAssertTrue(names.contains("Research"))
        XCTAssertFalse(plan.enableCourses)
    }

    func testEmptyDescriptionProducesCleanAdaptiveBaseline() {
        let plan = TaxonomyEvolver.synthesizeHeuristic(description: "   ")
        XCTAssertEqual(plan.categories.map(\.name), ["Deep Work", "Projects", "Learning"])
        XCTAssertEqual(plan.dailyGoalHours, 4)
        XCTAssertFalse(plan.enableCourses)

        let profile = TaxonomyEvolver.makeProfile(from: plan, userDescription: "")
        XCTAssertTrue(profile.adaptiveCategoriesEnabled)
        XCTAssertEqual(profile.focusTagNames, ["Deep Work", "Projects", "Learning"])
    }

    // MARK: - Backwards-Compatible WorkspaceProfile Decoding

    func testLegacyWorkspaceProfileJSONDecodesWithoutNewAdaptiveFields() throws {
        let oldJSON = """
        {
          "preset": "general",
          "enabledModules": ["courses"],
          "bucketNames": ["Deep Work", "Projects", "Learning"],
          "categories": [
            {"name": "Deep Work", "role": {"deepWork": {"bucket": 0}}, "classifierHint": "focused work", "appPriors": []},
            {"name": "Leisure", "role": {"life": {}}, "classifierHint": "scrolling", "appPriors": []}
          ],
          "personaSummary": "Grad student",
          "defaultDailyGoalHours": 4,
          "deepStretchTargetMinutes": 45,
          "openWindowOnLaunch": true,
          "enableFocusProjectAdminRule": false,
          "isLegacyPersonalInstall": false,
          "updatedAt": "2026-12-01T12:00:00Z"
        }
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decoded = try dec.decode(WorkspaceProfile.self, from: Data(oldJSON.utf8))
        XCTAssertEqual(decoded.userLifeDescription, "")
        XCTAssertTrue(decoded.adaptiveCategoriesEnabled)

        let legacyPersonalJSON = oldJSON.replacingOccurrences(of: "\"isLegacyPersonalInstall\": false", with: "\"isLegacyPersonalInstall\": true")
        let legacyDecoded = try dec.decode(WorkspaceProfile.self, from: Data(legacyPersonalJSON.utf8))
        XCTAssertFalse(legacyDecoded.adaptiveCategoriesEnabled)
    }

    // MARK: - Heuristic Evolution & Guardrails

    func testProposeHeuristicLearnsAppAndHostPriorsAndIgnoresDistractions() {
        let plan = TaxonomyEvolver.synthesizeHeuristic(description: "First-year chemistry grad student doing research and writing.")
        let profile = TaxonomyEvolver.makeProfile(from: plan, userDescription: "Chemistry grad student")

        let digest = TaxonomyEvolver.EvidenceDigest(
            userLifeDescription: profile.userLifeDescription,
            currentFocusCategories: [
                .init(name: "Research", hint: "simulations", minutes: 55, appPriorsCount: 5),
                .init(name: "Writing", hint: "latex", minutes: 30, appPriorsCount: 3),
            ],
            observedWindows: [
                .init(app: "ORCA Viewer", bundle: "edu.orca.viewer", title: "dft_energy.out", host: nil, category: "Research", uncertain: false, minutes: 35),
                .init(app: "Google Chrome", bundle: "com.google.Chrome", title: "NIST WebBook", host: "webbook.nist.gov", category: "Research", uncertain: false, minutes: 20),
                .init(app: "Google Chrome", bundle: "com.google.Chrome", title: "YouTube", host: "youtube.com", category: "Research", uncertain: false, minutes: 25),
                .init(app: "Photos", bundle: "com.apple.Photos", title: "Library", host: nil, category: "Research", uncertain: false, minutes: 15),
            ],
            uncertainWindows: [],
            totalObservedMinutes: 95
        )

        let proposal = TaxonomyEvolver.proposeHeuristic(digest: digest, profile: profile)
        let ref = proposal.refinements.first(where: { $0.category == "Research" })
        XCTAssertNotNil(ref)
        XCTAssertTrue(ref?.addedAppPriors.contains("orca viewer") == true)
        XCTAssertTrue(ref?.addedAppPriors.contains("webbook.nist.gov") == true)
        XCTAssertFalse(ref?.addedAppPriors.contains("google chrome") == true)
        XCTAssertFalse(ref?.addedAppPriors.contains("youtube.com") == true)
        XCTAssertFalse(ref?.addedAppPriors.contains("photos") == true)
    }

    func testProposeHeuristicAddsUncategorizedCodingAndInterviewPrep() {
        let profile = WorkspaceProfile.forPreset(.financeConsulting)
        let digest = TaxonomyEvolver.EvidenceDigest(
            userLifeDescription: "Finance analyst learning Python and doing LeetCode",
            currentFocusCategories: profile.categories.filter { $0.role.isFocus }.map {
                TaxonomyEvolver.CategorySummary(name: $0.name, hint: $0.classifierHint, minutes: 20, appPriorsCount: $0.appPriors.count)
            },
            observedWindows: [],
            uncertainWindows: [
                .init(app: "Cursor", bundle: "com.todesktop.230313mzl4w4u92", title: "backtest.py", category: nil, uncertain: true, minutes: 28),
                .init(app: "Google Chrome", bundle: "com.google.Chrome", title: "Two Sum - LeetCode", host: "leetcode.com", category: nil, uncertain: true, minutes: 22),
            ],
            totalObservedMinutes: 70
        )

        let proposal = TaxonomyEvolver.proposeHeuristic(digest: digest, profile: profile)
        let addedNames = Set(proposal.categoryChanges.filter { $0.kind == .add }.map(\.name))
        XCTAssertTrue(addedNames.contains("Coding"))
        XCTAssertTrue(addedNames.contains("Interview Prep"))
    }

    func testApplyProposalEnforcesBoundsReservedLifeAndConfidence() {
        let basePlan = TaxonomyEvolver.synthesizeHeuristic(description: "")
        let profile = TaxonomyEvolver.makeProfile(from: basePlan, userDescription: "General")

        let proposal = TaxonomyEvolver.Proposal(
            rationale: "Refine baseline",
            refinements: [
                .init(category: "Deep Work", addedHintTerms: ["Quantum Chem", "CHEM 221"], addedAppPriors: ["pyscf", "google chrome", "reddit.com"], reason: "Observed"),
                .init(category: "Leisure", addedHintTerms: ["hacked"], addedAppPriors: ["evil.app"], reason: "Should be ignored"),
            ],
            categoryChanges: [
                .init(kind: .rename, name: "Quantum Chem", previousName: "Deep Work", hint: "PySCF and QM derivations", appPriors: ["orca"], reason: "Clear chemistry focus", confidence: "high"),
                .init(kind: .add, name: "Leisure", hint: "Should be rejected", appPriors: [], reason: "Reserved life name", confidence: "high"),
                .init(kind: .add, name: "Low Confidence Cat", hint: "Skip", appPriors: [], reason: "Not sure", confidence: "medium"),
                .init(kind: .add, name: "Coursework", hint: "Classes and psets", appPriors: ["bcourses.berkeley.edu"], reason: "Sustained classwork", confidence: "high"),
                .init(kind: .add, name: "Writing", hint: "Papers", appPriors: ["overleaf"], reason: "LaTeX papers", confidence: "high"),
                .init(kind: .add, name: "Sixth Overflow", hint: "Should exceed max 5", appPriors: [], reason: "Too many", confidence: "high"),
            ]
        )

        let (updated, summaries, structural) = TaxonomyEvolver.applyProposal(proposal, to: profile)
        let focusNames = updated.focusTagNames

        XCTAssertEqual(focusNames.count, TaxonomyEvolver.maxFocusCategories)
        XCTAssertTrue(focusNames.contains("Quantum Chem"))
        XCTAssertFalse(focusNames.contains("Deep Work"))
        XCTAssertTrue(focusNames.contains("Coursework"))
        XCTAssertTrue(focusNames.contains("Writing"))
        XCTAssertFalse(focusNames.contains("Low Confidence Cat"))
        XCTAssertFalse(focusNames.contains("Sixth Overflow"))
        XCTAssertEqual(structural.count, 3)
        XCTAssertFalse(summaries.isEmpty)

        // Forbidden priors stripped; life category untouched.
        let qm = updated.definition(for: "Quantum Chem")
        XCTAssertNotNil(qm)
        XCTAssertTrue(qm?.appPriors.contains("pyscf") == true)
        XCTAssertTrue(qm?.appPriors.contains("orca") == true)
        XCTAssertFalse(qm?.appPriors.contains("google chrome") == true)
        XCTAssertFalse(qm?.appPriors.contains("reddit.com") == true)

        let leisure = updated.definition(for: "Leisure")
        XCTAssertFalse(leisure?.classifierHint.contains("hacked") == true)
        XCTAssertFalse(leisure?.appPriors.contains("evil.app") == true)
    }

    func testApplyProposalMergeRespectsMinimumFocusCount() {
        let twoCatPlan = TaxonomyEvolver.InitialPlan(
            personaSummary: "Minimal",
            categories: [
                .init(name: "Research", hint: "lab", appPriors: ["pyscf"], bucket: 0),
                .init(name: "Writing", hint: "papers", appPriors: ["overleaf"], bucket: 1),
            ],
            bucketNames: ["Research", "Writing", "Projects"]
        )
        let profile = TaxonomyEvolver.makeProfile(from: twoCatPlan, userDescription: "Minimal")
        let mergeProposal = TaxonomyEvolver.Proposal(
            rationale: "Try to merge down to 1",
            categoryChanges: [
                .init(kind: .merge, name: "Research", previousName: "Writing", reason: "Redundant", confidence: "high")
            ]
        )
        let (updated, _, structural) = TaxonomyEvolver.applyProposal(mergeProposal, to: profile)
        XCTAssertEqual(updated.focusTagNames.count, 2)
        XCTAssertTrue(structural.isEmpty)
    }

    func testMakeCustomPlanPreservesUserCategoriesAndFiltersReservedLifeNames() {
        let desc = "Working on quantum chemistry simulations, taking QM classes, and writing a paper."
        let plan = TaxonomyEvolver.makeCustomPlan(
            categoryNames: ["Quantum Lab", "QM Psets", "Leisure", "Thesis Writing", "Quantum Lab"],
            description: desc
        )
        XCTAssertEqual(plan.categories.map(\.name), ["Quantum Lab", "QM Psets", "Thesis Writing"])
        XCTAssertEqual(plan.engine, "custom")
        XCTAssertTrue(plan.enableCourses)
        XCTAssertFalse(plan.categories[0].appPriors.isEmpty)
        XCTAssertFalse(plan.categories[2].appPriors.isEmpty)
    }
}
