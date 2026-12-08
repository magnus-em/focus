import XCTest
@testable import FocusCore

final class AwayDescriptionClassifierTests: XCTestCase {
    private let categories = [
        "Quantum Mechanics", "Statistical Mechanics", "Research", "Coding",
        "Class", "Reading", "Journaling", "Exercise", "Sleep", "Meals",
        "Chores", "Commute", "Admin", "Leisure", "Social", "Break"
    ]
    private let lifeTags: Set<String> = [
        "Class", "Reading", "Journaling", "Exercise", "Sleep", "Meals",
        "Chores", "Commute", "Admin", "Leisure", "Social"
    ]

    func testWorkoutsClassifyAsExercise() {
        for text in ["went to the gym", "Worked out for an hour", "lifted weights", "went for a run", "climbing session"] {
            XCTAssertEqual(
                AwayDescriptionClassifier.classify(text, categories: categories, lifeTags: lifeTags),
                "Exercise",
                text
            )
        }
    }

    func testMealsAndSocialMeals() {
        XCTAssertEqual(AwayDescriptionClassifier.classify("had lunch", categories: categories, lifeTags: lifeTags), "Meals")
        XCTAssertEqual(AwayDescriptionClassifier.classify("cooked dinner", categories: categories, lifeTags: lifeTags), "Meals")
        XCTAssertEqual(AwayDescriptionClassifier.classify("grabbed coffee", categories: categories, lifeTags: lifeTags), "Meals")
        XCTAssertEqual(AwayDescriptionClassifier.classify("dinner with friends", categories: categories, lifeTags: lifeTags), "Social")
    }

    func testLecturesVsOfflineClassStudy() {
        XCTAssertEqual(
            AwayDescriptionClassifier.classify("went to quantum mechanics lecture", categories: categories, lifeTags: lifeTags),
            "Class"
        )
        XCTAssertEqual(
            AwayDescriptionClassifier.classify("lab group meeting", categories: categories, lifeTags: lifeTags),
            "Class"
        )
        XCTAssertEqual(
            AwayDescriptionClassifier.classify("worked on quantum mechanics pset on paper", categories: categories, lifeTags: lifeTags),
            "Quantum Mechanics"
        )
        XCTAssertEqual(
            AwayDescriptionClassifier.classify("did qm derivations on whiteboard", categories: categories, lifeTags: lifeTags),
            "Quantum Mechanics"
        )
        XCTAssertEqual(
            AwayDescriptionClassifier.classify("studied stat mech partition functions on paper", categories: categories, lifeTags: lifeTags),
            "Statistical Mechanics"
        )
    }

    func testNewsFacebookEmailSleepCommuteChores() {
        XCTAssertEqual(AwayDescriptionClassifier.classify("reading the news and scrolling facebook", categories: categories, lifeTags: lifeTags), "Leisure")
        XCTAssertEqual(AwayDescriptionClassifier.classify("answered emails", categories: categories, lifeTags: lifeTags), "Admin")
        XCTAssertEqual(AwayDescriptionClassifier.classify("took a nap", categories: categories, lifeTags: lifeTags), "Sleep")
        XCTAssertEqual(AwayDescriptionClassifier.classify("walked home from campus", categories: categories, lifeTags: lifeTags), "Commute")
        XCTAssertEqual(AwayDescriptionClassifier.classify("did laundry and grocery shopping", categories: categories, lifeTags: lifeTags), "Chores")
    }

    func testClassAwarePlanBuildsDynamicClassesAndLifeCategories() {
        let plan = TaxonomyEvolver.makeClassAwarePlan(
            classes: ["Quantum Mechanics", "Statistical Mechanics"],
            extraFocus: ["Research", "Coding"],
            description: "Theoretical chemistry PhD"
        )
        XCTAssertEqual(plan.categories.map(\.name), ["Quantum Mechanics", "Statistical Mechanics", "Research", "Coding"])
        XCTAssertTrue(plan.categories[0].hint.lowercased().contains("sakurai"))
        XCTAssertTrue(plan.categories[1].hint.lowercased().contains("partition"))
        XCTAssertFalse(plan.enableCourses)

        let profile = TaxonomyEvolver.makeProfile(from: plan, userDescription: "Theoretical chemistry PhD")
        XCTAssertTrue(profile.tagNames.contains("Class"))
        XCTAssertTrue(profile.tagNames.contains("Exercise"))
        XCTAssertTrue(profile.tagNames.contains("Leisure"))
        XCTAssertTrue(profile.tagNames.contains("Admin"))
        XCTAssertTrue(profile.tagNames.contains("Sleep"))
        XCTAssertFalse(profile.tagNames.contains("LeetCode"))

        // Arbitrary non-physics class works cleanly too (zero hardwiring).
        let bioPlan = TaxonomyEvolver.makeClassAwarePlan(
            classes: ["Organic Chemistry", "Linear Algebra"],
            extraFocus: ["Research"]
        )
        XCTAssertEqual(bioPlan.categories.map(\.name), ["Organic Chemistry", "Linear Algebra", "Research"])
    }

    func testNewsVideosFacebookAndEmailHeuristics() {
        XCTAssertTrue(ScreenClassificationPolicy.isNewsVideo(title: "Breaking: Markets react to Fed rate decision | CNN - YouTube"))
        XCTAssertTrue(ScreenClassificationPolicy.isNewsVideo(title: "Live News: Evening broadcast - BBC News - YouTube"))
        XCTAssertFalse(ScreenClassificationPolicy.isTechnicalVideo(title: "Markets react to Fed decision | CNN - YouTube"))
        XCTAssertEqual(
            ScreenClassificationPolicy.evaluate(
                category: "Research",
                app: "Google Chrome",
                title: "Breaking news update | MSNBC - YouTube",
                text: ""
            ).category,
            "Leisure"
        )
        XCTAssertEqual(
            FocusStreak.name(app: "Google Chrome", title: "Live coverage | CNN - YouTube", url: nil, category: "Leisure", labelSource: nil),
            "News"
        )
        XCTAssertTrue(ScreenClassificationPolicy.isSocialFeed(title: "(4) Facebook"))
        XCTAssertTrue(Tier0ScreenClassifier.isDistractionURL("https://www.facebook.com/"))
        XCTAssertTrue(Tier0ScreenClassifier.isDistractionURL("https://fb.com/watch"))

        let profile = TaxonomyEvolver.makeProfile(
            from: TaxonomyEvolver.makeClassAwarePlan(classes: ["Quantum Mechanics"], extraFocus: ["Research", "Coding"]),
            userDescription: ""
        )
        let cats = profile.tagNames
        XCTAssertEqual(
            Tier0ScreenClassifier.classify(app: "Google Chrome", title: "Home - The New York Times", url: "https://www.nytimes.com/", availableCategories: cats, profile: profile)?.category,
            "Leisure"
        )
        XCTAssertEqual(
            Tier0ScreenClassifier.classify(app: "Google Chrome", title: "(2) Facebook", url: "https://www.facebook.com/", availableCategories: cats, profile: profile)?.category,
            "Leisure"
        )
        XCTAssertEqual(
            Tier0ScreenClassifier.classify(app: "Google Chrome", title: "Inbox - user@berkeley.edu - Berkeley Mail", url: "https://mail.google.com/mail/u/0/#inbox", availableCategories: cats, profile: profile)?.category,
            "Admin"
        )
        // Generalized Coding guard matches SWE behavior.
        XCTAssertNil(
            ScreenClassificationPolicy.evaluate(category: "Coding", app: "Keynote", title: "Group meeting.key", text: "", source: .model).category
        )
    }
}
