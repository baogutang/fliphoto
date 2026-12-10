import XCTest

/// The cleanup pages (spec: groups, grid, review, leaving with picks), in Simplified Chinese so
/// the button wording can be checked. Demo data: nothing is really deleted.
@MainActor
final class CleanupUITests: FliPhotoUITestCase {
    private let chinese = ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]

    // MARK: - Group page: select suggested -> review count -> take one out -> undo keeps hand picks

    func testGroupsSelectSuggestedReviewAndUndo() {
        launchDemo(screen: "cleanup", extraArguments: chinese)
        let similarRow = waitForElement("cleanup.row.similar")
        waitForCondition(description: "similar photos are counted") { similarRow.isEnabled }
        similarRow.tap()

        let adopt = waitForElement("groups.adopt")
        waitForCondition(timeout: 20, description: "select suggested offers a count") {
            adopt.label.hasPrefix("按建议勾选（") && adopt.isEnabled
        }
        guard let suggested = number(after: "（", in: adopt.label), suggested > 0 else {
            XCTFail("Could not read the suggested count from '\(adopt.label)'")
            return
        }
        attachScreenshot(named: "groups_before_adopt")

        adopt.tap()
        waitForCondition(description: "button turns into undo") { adopt.label == "撤销按建议勾选" }
        let review = waitForElement("cleanup.review")
        XCTAssertTrue(review.label.contains("待删 \(suggested) 项"), "Review bar should count \(suggested), got '\(review.label)'")
        attachScreenshot(named: "groups_after_adopt")

        // The review page lists exactly the picks; taking one out lowers the count.
        review.tap()
        let move = waitForElement("review.move")
        XCTAssertTrue(move.label.contains("（\(suggested) 项"), "Review button should count \(suggested), got '\(move.label)'")
        let firstPick = picks(in: "review.grid").firstMatch
        XCTAssertTrue(firstPick.waitForExistence(timeout: Self.defaultTimeout))
        let takenOutID = firstPick.identifier
        firstPick.tap()
        waitForCondition(description: "review count drops to \(suggested - 1)") {
            move.label.contains("（\(suggested - 1) 项")
        }
        XCTAssertTrue(element(takenOutID).label.contains("已移出"), "Taken-out photo should say so")
        attachScreenshot(named: "review_one_taken_out")

        // Back on the group page, pick a kept photo by hand; undo takes back only the button's picks.
        waitForElement("review.back").tap()
        waitForCondition(description: "group page is back") { adopt.exists && adopt.isHittable }
        guard let kept = firstVisibleUnpicked(in: "groups.grid", excluding: takenOutID) else {
            XCTFail("No unpicked photo on screen to pick by hand")
            return
        }
        let keptID = kept.identifier
        kept.tap()
        waitForCondition(description: "hand pick adds one") { review.label.contains("待删 \(suggested) 项") }
        adopt.tap()
        waitForCondition(description: "undo leaves only the hand pick") { review.label.contains("待删 1 项") }
        XCTAssertTrue(element(keptID).isSelected, "The photo picked by hand stays picked after undo")
        attachScreenshot(named: "groups_after_undo")
        assertRunningForeground()
    }

    // MARK: - Screenshots: select those older than 30 days, then unselect

    func testScreenshotsSelectOlderThanThirtyDays() {
        launchDemo(screen: "grid", extraArguments: chinese + ["-category", "screenshots"])
        let old = waitForElement("grid.old")
        waitForCondition(description: "old screenshots are counted") { old.label.hasPrefix("选中 30 天前的截图（") }
        guard let count = number(after: "（", in: old.label), count > 0 else {
            XCTFail("Could not read the old screenshot count from '\(old.label)'")
            return
        }
        attachScreenshot(named: "grid_screenshots")

        old.tap()
        waitForCondition(description: "button offers to unselect") { old.label == "取消选中 30 天前的截图" }
        let review = waitForElement("cleanup.review")
        XCTAssertTrue(review.label.contains("待删 \(count) 项"), "Review bar should count \(count), got '\(review.label)'")
        attachScreenshot(named: "grid_screenshots_selected")

        old.tap()
        waitForDisappearance(review, description: "unselecting clears the picks")
        XCTAssertTrue(old.label.hasPrefix("选中 30 天前的截图（"))
        assertRunningForeground()
    }

    // MARK: - Leaving the cleanup pages with picks asks first

    func testLeavingWithPicksAsksToReviewOrDiscard() {
        launchDemo(screen: "cleanup", extraArguments: chinese)
        let screenshots = waitForElement("cleanup.row.screenshots")
        waitForCondition(description: "screenshots are counted") { screenshots.isEnabled }
        screenshots.tap()
        let pick = picks(in: "grid.grid").firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: Self.defaultTimeout))
        pick.tap()
        let review = waitForElement("cleanup.review")
        XCTAssertTrue(review.label.contains("待删 1 项"))

        // Between cleanup pages: no question.
        waitForElement("grid.back").tap()
        _ = waitForElement("cleanup.row.all")
        XCTAssertFalse(element("leave.title").exists)

        // Leaving cleanup: the question; a tap beside it stays.
        waitForElement("cleanup.back").tap()
        let title = waitForElement("leave.title")
        XCTAssertEqual(title.label, "还有 1 项待删")
        attachScreenshot(named: "leave_question")
        windowCoordinate(dx: 0.5, dy: 0.1).tap()
        waitForDisappearance(title, description: "a tap beside the question stays on the page")
        XCTAssertTrue(element("cleanup.row.all").exists)

        // Review: the review page opens with the pick.
        waitForElement("cleanup.back").tap()
        waitForElement("leave.primary").tap()
        let move = waitForElement("review.move")
        XCTAssertTrue(move.label.contains("（1 项"))
        waitForElement("review.back").tap()
        _ = waitForElement("cleanup.row.all")

        // Discard: the picks are cleared (nothing deleted) and the page closes.
        waitForElement("cleanup.back").tap()
        waitForElement("leave.secondary").tap()
        _ = waitForElement("home.cleanup")
        XCTAssertFalse(element("leave.title").exists)
        waitForElement("home.cleanup").tap()
        _ = waitForElement("cleanup.row.all")
        XCTAssertFalse(element("cleanup.review").exists, "Discarded picks should be gone")
        assertRunningForeground()
    }

    // MARK: - Helpers

    private func picks(in grid: String) -> XCUIElementQuery {
        element(grid).descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'pick.'"))
    }

    /// An unpicked photo fully on screen in the upper part of the window (clear of the bottom bar).
    private func firstVisibleUnpicked(in grid: String, excluding id: String) -> XCUIElement? {
        let window = app.windows.firstMatch.frame
        let query = picks(in: grid)
        for index in 0..<min(query.count, 40) {
            let candidate = query.element(boundBy: index)
            let frame = candidate.frame
            guard candidate.identifier != id, !candidate.isSelected, candidate.isHittable,
                  frame.minY > window.minY + 60, frame.maxY < window.minY + window.height * 0.65 else { continue }
            return candidate
        }
        return nil
    }

    private func number(after marker: String, in text: String) -> Int? {
        guard let range = text.range(of: marker) else { return nil }
        let digits = text[range.upperBound...].prefix { $0.isNumber }
        return Int(digits)
    }
}
