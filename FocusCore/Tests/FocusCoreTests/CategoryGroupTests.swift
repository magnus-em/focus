import XCTest
@testable import FocusCore

final class CategoryGroupTests: XCTestCase {
    /// Every label in the log since 5/11.
    let logged = ["Sleep", "Leisure", "AI", "Quant", "Break", "SWE", "Exercise", "HW", "Math", "Class", "Reading",
                  "Admin", "Commute", "Meals", "Chores", "LeetCode", "Recruiting", "Journaling", "Social"]

    func testEveryLoggedCategoryHasAGroup() {
        for label in logged { XCTAssertNotNil(CategoryGroup.table[label], label) }
        XCTAssertEqual(Set(CategoryGroup.table.values), Set(CategoryGroup.allCases))
    }

    func testFocusTotalsDoNotMove() {
        let life = Set(FocusCategories.defaultLifeTags).union(["Break"])
        let focusGroups: Set<CategoryGroup> = [.school, .career, .learning]
        for (label, group) in CategoryGroup.table where label != "Class" {
            XCTAssertEqual(focusGroups.contains(group), !life.contains(label), label)
        }
        XCTAssertEqual(CategoryGroup.of("Class"), .school)
        XCTAssertTrue(life.contains("Class"))
    }

    func testDecidedHomes() {
        XCTAssertEqual(CategoryGroup.of("SWE"), .school)
        XCTAssertEqual(CategoryGroup.of("Quant"), .career)
        XCTAssertEqual(CategoryGroup.of("AI"), .learning)
        XCTAssertEqual(CategoryGroup.of("Admin"), .life)
        XCTAssertEqual(CategoryGroup.of("Reading"), .wellbeing)
    }

    func testBreaksAndBlanksAreFreeTime() {
        XCTAssertEqual(CategoryGroup.of("Math", isBreak: true), .freeTime)
        XCTAssertEqual(CategoryGroup.of(nil), .freeTime)
        XCTAssertEqual(CategoryGroup.of("  "), .freeTime)
    }

    func testCaseAndUnknownLabels() {
        XCTAssertEqual(CategoryGroup.of("hw"), .school)
        XCTAssertEqual(CategoryGroup.of("Stat 110", isLife: false), .learning)
        XCTAssertEqual(CategoryGroup.of("Laundry", isLife: true), .life)
    }

    func testCategoriesDrawInTheirGroupsColor() {
        XCTAssertEqual(categoryColor("Math"), CategoryGroup.school.color)
        XCTAssertEqual(categoryColor("hw"), CategoryGroup.school.color)
        XCTAssertEqual(categoryColor("LeetCode"), CategoryGroup.career.color)
        XCTAssertEqual(categoryColor("Leisure"), CategoryGroup.freeTime.color)
        XCTAssertEqual(categoryColor("Free time"), CategoryGroup.freeTime.color)
        XCTAssertEqual(categoryColor("Learning & projects"), CategoryGroup.learning.color)
        XCTAssertEqual(categoryColor("Break"), CategoryGroup.freeTime.color)
        XCTAssertEqual(FocusColors.breakBlue, CategoryGroup.freeTime.color)
    }

    /// Every focus category gets its own shade in the focus chart; each group's
    /// main one keeps the group colour, a new category falls back on it.
    func testFocusCategoriesHaveShades() {
        let focus = CategoryGroup.table.filter { $0.value.holdsFocus && $0.key != "Class" }.keys.map { $0.lowercased() }
        XCTAssertEqual(Set(focus), CategoryGroup.shadeLabels)
        XCTAssertEqual(CategoryGroup.shade(of: "Math"), CategoryGroup.school.color)
        XCTAssertEqual(CategoryGroup.shade(of: "LeetCode"), CategoryGroup.career.color)
        XCTAssertEqual(CategoryGroup.shade(of: "ai"), CategoryGroup.learning.color)
        XCTAssertNotEqual(CategoryGroup.shade(of: "SWE"), CategoryGroup.school.color)
        XCTAssertEqual(CategoryGroup.shade(of: "Stat 110"), CategoryGroup.learning.color)
    }
}
