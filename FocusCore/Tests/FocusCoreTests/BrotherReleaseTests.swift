import Foundation
import XCTest
@testable import FocusCore

final class BrotherReleaseTests: XCTestCase {
    private let researcherProfile = WorkspaceProfile.forPreset(.researcher)
    private var researcherCategories: [String] { researcherProfile.tagNames }

    override func tearDown() {
        WorkspaceTaxonomy.resetToLegacyDefault()
        CoachCourse.setRoster(CoachCourse.defaultRoster)
        super.tearDown()
    }

    // MARK: - Theoretical Chemistry & Grad Researcher Tier-0 Matrix

    func testResearcherTier0CoreAcademicToolsWithoutExtensionURL() {
        WorkspaceTaxonomy.apply(researcherProfile)

        let cases: [(app: String, title: String, url: String?, expected: String)] = [
            ("Google Chrome", "main.tex - Online LaTeX Editor Overleaf", nil, "Writing"),
            ("TeXShop", "perturbation_theory.tex", nil, "Writing"),
            ("Google Chrome", "ccsd_t_benchmark.ipynb - JupyterLab", nil, "Experiments"),
            ("Mathematica", "hydrogen_radial.nb", nil, "Experiments"),
            ("Visual Studio Code", "hf_scf.py — pyscf-bench", nil, "Experiments"),
            ("Terminal", "ssh savio2.brc.berkeley.edu — slurm", nil, "Experiments"),
            ("Preview", "Sakurai_Modern_Quantum_Mechanics.pdf", nil, "Literature"),
            ("Skim", "Szabo_Ostlund_Modern_Quantum_Chemistry.pdf", nil, "Literature"),
            ("Zotero", "Zotero — Theoretical Chemistry", nil, "Literature"),
            ("Google Chrome", "CHEM 220A Quantum Mechanics - bCourses", "https://bcourses.berkeley.edu/courses/123", "Literature"),
            ("Safari", "Coupled cluster paper", "https://pubs.aip.org/aip/jcp/article/160/1", "Literature"),
            ("Safari", "arXiv:2410.01234", "https://arxiv.org/abs/2410.01234", "Literature"),
            ("Safari", "Commutator identity - Physics Stack Exchange", "https://physics.stackexchange.com/questions/1", "Literature"),
            ("Google Chrome", "Inbox - student@berkeley.edu - Berkeley Mail", nil, "Admin"),
        ]

        for c in cases {
            let res = Tier0ScreenClassifier.classify(
                app: c.app, title: c.title, url: c.url,
                availableCategories: researcherCategories, profile: researcherProfile
            )
            XCTAssertEqual(res?.category, c.expected, "Failed for \(c.app) | \(c.title)")
        }
    }

    func testTier0DistinguishesAcademicYouTubeLecturesFromScrolling() {
        WorkspaceTaxonomy.apply(researcherProfile)

        let lectures = [
            "MIT 8.04 Quantum Physics I, Spring 2013 - Lecture 5 - YouTube",
            "Derivation of the Hartree-Fock Equations - YouTube",
            "Statistical Mechanics: Partition Function and Boltzmann Distribution - YouTube",
            "Density Functional Theory (DFT) Tutorial - YouTube",
        ]
        for title in lectures {
            let res = Tier0ScreenClassifier.classify(
                app: "Google Chrome", title: title, url: nil,
                availableCategories: researcherCategories, profile: researcherProfile
            )
            XCTAssertEqual(res?.category, "Literature", "Expected lecture to map to Literature: \(title)")
        }

        let distractions: [(title: String, url: String?)] = [
            ("YouTube", nil),
            ("(4) YouTube", nil),
            ("Home - YouTube", "https://www.youtube.com/"),
            ("Insane trick shot #shorts - YouTube", "https://www.youtube.com/shorts/abc123"),
            ("NBA Highlights Lakers vs Warriors - YouTube", nil),
            ("Orchestra Symphony Live - YouTube", nil),
        ]
        for d in distractions {
            let res = Tier0ScreenClassifier.classify(
                app: "Google Chrome", title: d.title, url: d.url,
                availableCategories: researcherCategories, profile: researcherProfile
            )
            XCTAssertEqual(res?.category, "Leisure", "Expected distraction to map to Leisure: \(d.title)")
        }
    }

    func testTier0CatchesSocialScrollingFromWindowTitleAlone() {
        WorkspaceTaxonomy.apply(researcherProfile)

        let scrollTitles = [
            "Home / X",
            "r/all : front page of the internet",
            "Quantum meme - Reddit",
            "Instagram",
            "Hacker News",
            "Show HN: something | Hacker News",
            "Feed | LinkedIn",
            "Live Stream - Twitch",
            "Watch Movies - Netflix",
            "Home — Bluesky",
        ]
        for title in scrollTitles {
            XCTAssertTrue(ScreenClassificationPolicy.isSocialFeed(title: title), "isSocialFeed missed: \(title)")
            let res = Tier0ScreenClassifier.classify(
                app: "Safari", title: title, url: nil,
                availableCategories: researcherCategories, profile: researcherProfile
            )
            XCTAssertEqual(res?.category, "Leisure", "Tier-0 missed scroll title: \(title)")
        }
    }

    // MARK: - Candidate-Aware Policy (No Dropped Research Work)

    func testPolicyDoesNotOverwriteResearcherMLWorkWithMissingAICategory() {
        WorkspaceTaxonomy.apply(researcherProfile)

        let mlPaper = ScreenClassificationPolicy.evaluate(
            category: "Literature",
            app: "Preview",
            title: "Neural Network Quantum States and Transformer Wavefunctions.pdf",
            text: "We train a transformer architecture with self-attention and gradient descent on the molecular Hamiltonian.",
            source: .model
        )
        XCTAssertEqual(mlPaper.category, "Literature")
        XCTAssertFalse(mlPaper.uncertain)

        let mlCode = ScreenClassificationPolicy.evaluate(
            category: "Experiments",
            app: "Visual Studio Code",
            title: "train_potential.py — nnp-chem",
            text: "import torch\nloss.backward()\nparam.grad\nclass MLP(nn.Module):",
            source: .model
        )
        XCTAssertEqual(mlCode.category, "Experiments")
        XCTAssertFalse(mlCode.uncertain)

        let jobMail = ScreenClassificationPolicy.evaluate(
            category: "Admin",
            app: "Google Chrome",
            title: "Postdoc Fellowship Application - Careers",
            text: "Submit application, upload resume, cover letter, job application portal.",
            source: .model
        )
        XCTAssertEqual(jobMail.category, "Admin")
        XCTAssertFalse(jobMail.uncertain)
    }

    func testLegacyInstallKeepsVisibleMLStudyRuleIntact() {
        WorkspaceTaxonomy.resetToLegacyDefault()

        let mlPaper = ScreenClassificationPolicy.evaluate(
            category: "Math",
            app: "Preview",
            title: "Attention Is All You Need",
            text: "Transformer architecture with self-attention and gradient descent.",
            source: .model
        )
        XCTAssertEqual(mlPaper.category, "AI")
        XCTAssertFalse(mlPaper.uncertain)
    }

    // MARK: - Cloud AI (Grok) Generalization & Study Depth

    func testResearcherGrokPromptsContainNoYaleOrLegacyLeakage() {
        WorkspaceTaxonomy.apply(researcherProfile)
        CoachCourse.setRoster([], allowEmpty: true)

        XCTAssertTrue(CoachCourse.studyCategories.contains("Writing"))
        XCTAssertTrue(CoachCourse.studyCategories.contains("Experiments"))
        XCTAssertTrue(CoachCourse.studyCategories.contains("Literature"))

        let prompts = [
            CoachEpisode.system,
            CoachDay.system,
            CoachChat.system,
            InsightsReport.system,
            SessionContinuity.visionDisambiguationSystem,
            LiveBriefing.checkInSystem,
            YouTubeFeed.cloudSystem,
            YouTubeFilterTrainer.compilerSystem,
        ]
        for p in prompts {
            XCTAssertFalse(p.contains("Yale"), "Found Yale leakage in prompt")
            XCTAssertFalse(p.contains("LeetCode"), "Found LeetCode leakage in prompt")
            XCTAssertFalse(p.contains("CPSC"), "Found CPSC leakage in prompt")
            XCTAssertFalse(p.contains("homework and recruiting"), "Found homework/recruiting leakage in prompt")
            XCTAssertFalse(p.contains("Focus app itself"), "Found Focus-app-admin leakage in prompt")
        }

        XCTAssertTrue(CoachChat.suggestions.contains { $0.lowercased().contains("scrolling") })
        XCTAssertFalse(CoachChat.suggestions.contains { $0.lowercased().contains("recruiting") })
    }

    func testSessionContinuityBridgesCustomFocusCategoryHelperTools() {
        WorkspaceTaxonomy.apply(researcherProfile)
        var continuity = SessionContinuity()
        let t0 = Date()
        continuity.observeConfirmed(
            category: "Experiments", course: nil, app: "Cursor",
            title: "dft_hamiltonian.py", text: "PySCF CCSD(T) benchmark", at: t0
        )
        let inherited = continuity.infer(
            app: "Terminal", title: "zsh — savio", text: "sbatch run_dft.sh",
            runningCategory: "Experiments", at: t0.addingTimeInterval(30)
        )
        XCTAssertEqual(inherited?.category, "Experiments")
    }

    func testLegacyPromptsPreservePersonalDefaults() {
        WorkspaceTaxonomy.resetToLegacyDefault()
        XCTAssertTrue(InsightsReport.system.contains("Yale CS"))
        XCTAssertTrue(SessionContinuity.visionDisambiguationSystem.contains("Yale CS"))
        XCTAssertTrue(LiveBriefing.checkInSystem.contains("Yale CS"))
    }

    func testEnforceDepthPreservesResearcherConcepts() {
        WorkspaceTaxonomy.apply(researcherProfile)
        let now = Date()
        let row = ScreenJournal.Row(
            id: UUID(), at: now, end: now.addingTimeInterval(120),
            app: "Preview", bundle: "com.apple.Preview", windowID: "1",
            title: "Sakurai_Quantum_Mechanics.pdf", url: nil,
            category: "Literature", trackedCategory: "Literature",
            active: true, idleSeconds: 0, privacy: .notBrowser, evidenceImageID: nil,
            text: "Time-independent perturbation theory Hamiltonian"
        )
        let understanding = CoachEpisode.Understanding(
            topic: "Time-independent perturbation theory",
            course: "CHEM 220A",
            activity: "reading",
            concepts: ["first-order energy shift", "degenerate perturbation"],
            summary: "Reading Sakurai Ch. 5 on perturbation theory.",
            notes: [], askedByUser: [], onScreenPrompts: [],
            transcription: nil, diagram: false, unreadable: false,
            struggle: nil, confidence: .high, category: "Literature"
        )
        let enforced = CoachEpisode.enforceDepth(understanding, row: row)
        XCTAssertEqual(enforced.concepts, ["first-order energy shift", "degenerate perturbation"])
        XCTAssertEqual(enforced.course, "CHEM 220A")
    }

    // MARK: - Group Display Names & Scrolling Culprit Naming

    func testResearcherDisplayNamesAndFocusStreakNaming() {
        WorkspaceTaxonomy.apply(researcherProfile)

        XCTAssertEqual(CategoryGroup.of("Writing", isLife: false).displayName, "Writing")
        XCTAssertEqual(CategoryGroup.of("Experiments", isLife: false).displayName, "Experiments")
        XCTAssertEqual(CategoryGroup.of("Literature", isLife: false).displayName, "Literature")

        XCTAssertEqual(FocusStreak.name(app: "Safari", title: "Home / X", url: nil, category: "Leisure", labelSource: nil), "X")
        XCTAssertEqual(FocusStreak.name(app: "Safari", title: "r/chemistry : thread", url: nil, category: "Leisure", labelSource: nil), "Reddit")
        XCTAssertEqual(FocusStreak.name(app: "Google Chrome", title: "Shorts #shorts - YouTube", url: nil, category: "Leisure", labelSource: nil), "YouTube")
        XCTAssertEqual(FocusStreak.name(app: "Safari", title: "Hacker News", url: nil, category: "Leisure", labelSource: nil), "Hacker News")
        XCTAssertEqual(FocusStreak.name(app: "Safari", title: "Home — Bluesky", url: nil, category: "Leisure", labelSource: nil), "Bluesky")
        XCTAssertEqual(FocusStreak.name(app: "Google Chrome", title: "Inbox - Berkeley Mail", url: nil, category: "Admin", labelSource: nil), "Email")

        // Non-legacy installs must never label rule-based distractions "Working on Focus".
        XCTAssertNotEqual(
            FocusStreak.name(app: "Cursor", title: "Focus App Concept", url: nil, category: "Admin", labelSource: "rule"),
            "Working on Focus"
        )
    }
}
