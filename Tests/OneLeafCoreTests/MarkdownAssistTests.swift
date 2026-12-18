import XCTest
@testable import OneLeafCore

final class MarkdownAssistTests: XCTestCase {
    func testTitleAndSummaryDerivation() {
        let text = "## Weekly Sync\n- [ ] Review PRs\n- Discuss Q3 roadmap"
        let derived = MarkdownAssist.deriveNoteTitleAndSummary(from: text)
        XCTAssertEqual(derived.title, "Weekly Sync")
        XCTAssertTrue(derived.summary.contains("Review PRs"))
    }

    func testBulletChecklistAndNumberedListContinuation() {
        // Bullet continuation
        let bulletText = "  - Buy milk"
        let r1 = MarkdownAssist.handleReturnKey(in: bulletText, cursorLocation: (bulletText as NSString).length)
        XCTAssertEqual(r1?.replacementText, "\n  - ")

        // Checklist continuation (checked item continues as unchecked)
        let checkText = "- [x] Done task"
        let r2 = MarkdownAssist.handleReturnKey(in: checkText, cursorLocation: (checkText as NSString).length)
        XCTAssertEqual(r2?.replacementText, "\n- [ ] ")

        // Ordered list auto-increment
        let numText = "3. Third item"
        let r3 = MarkdownAssist.handleReturnKey(in: numText, cursorLocation: (numText as NSString).length)
        XCTAssertEqual(r3?.replacementText, "\n4. ")

        // Empty list marker clears itself instead of looping
        let emptyMarker = "- [ ] "
        let r4 = MarkdownAssist.handleReturnKey(in: emptyMarker, cursorLocation: (emptyMarker as NSString).length)
        XCTAssertEqual(r4?.replacementText, "")
        XCTAssertEqual(r4?.newCursorLocation, 0)
    }

    func testToggleChecklistOnCurrentLine() {
        let plain = "Write unit tests"
        let step1 = MarkdownAssist.toggleChecklistOnCurrentLine(in: plain, cursorLocation: 5)
        XCTAssertEqual(step1.replacementText, "- [ ] Write unit tests")

        let step2 = MarkdownAssist.toggleChecklistOnCurrentLine(in: step1.replacementText, cursorLocation: 8)
        XCTAssertEqual(step2.replacementText, "- [x] Write unit tests")

        let step3 = MarkdownAssist.toggleChecklistOnCurrentLine(in: step2.replacementText, cursorLocation: 8)
        XCTAssertEqual(step3.replacementText, "- [ ] Write unit tests")
    }
}
