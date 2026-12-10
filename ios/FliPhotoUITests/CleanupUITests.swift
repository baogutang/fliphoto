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

    // MARK: - A month of the book: its cleanup page, a kind within it, the one-by-one progress

    func testBookMonthCleanupPageGroupsAndProgress() {
        launchDemo(extraArguments: chinese)
        // This month: the demo's newest photos start with a burst.
        openBookOnFullMonth(false)
        let clean = waitForElement("book.clean")
        XCTAssertTrue(clean.label.hasPrefix("清理") && clean.label.hasSuffix("月"), "Got '\(clean.label)'")
        let month = String(clean.label.dropFirst(2))
        clean.tap()

        // 清理十二月 · 2026 年 12 月 · 共 N 项 · 已看 0 / N; five kinds, no 全部, then 逐张翻看本月.
        let title = waitForElement("cleanup.title")
        XCTAssertEqual(title.label, "清理\(month)")
        let subtitle = waitForElement("cleanup.subtitle")
        waitForCondition(description: "the month is counted") { subtitle.label.contains(" 月 · 共 ") }
        for kind in ["similar", "bursts", "screenshots", "longvideos", "largefiles"] {
            _ = waitForElement("cleanup.row.\(kind)")
        }
        XCTAssertFalse(element("cleanup.row.all").exists, "A month lists its five kinds, not 全部")
        let progress = waitForElement("cleanup.progress")
        XCTAssertTrue(progress.label.hasPrefix("已看 0 / "), "Got '\(progress.label)'")
        XCTAssertFalse(element("cleanup.restart").exists)
        attachScreenshot(named: "month_page")

        // A kind within the month: its own title, groups of this month only.
        let bursts = element("cleanup.row.bursts")
        waitForCondition(timeout: 20, description: "this month's bursts are counted") { bursts.isEnabled }
        bursts.tap()
        let groupsTitle = waitForElement("groups.title")
        XCTAssertEqual(groupsTitle.label, "\(month) · 连拍")
        let firstGroupPhoto = picks(in: "groups.grid").firstMatch
        XCTAssertTrue(firstGroupPhoto.waitForExistence(timeout: Self.defaultTimeout))
        _ = waitForElement("groups.adopt")
        attachScreenshot(named: "month_groups")
        waitForElement("groups.back").tap()

        // 逐张翻看本月: the cleaning wheel; a 留着 counts as looked at.
        waitForElement("cleanup.onebyone").tap()
        let card = waitForElement("wheel.card", timeout: 12)
        waitForCondition(description: "the month's wheel starts on its newest photo") {
            self.parseWheelStatus(card)?.index == 1
        }
        waitForElement("wheel.keep").tap()
        waitForCondition(description: "留着 moves on") { self.parseWheelStatus(card)?.index == 2 }
        waitForElement("wheel.back").tap()
        waitForCondition(description: "one looked at") { progress.label.hasPrefix("已看 1 / ") }
        let restart = waitForElement("cleanup.restart")
        attachScreenshot(named: "month_page_progress")

        // Again: on the first photo not looked at; 从头再看一遍: from the top, the record kept.
        waitForElement("cleanup.onebyone").tap()
        waitForCondition(description: "resumes after the one looked at") { self.parseWheelStatus(card)?.index == 2 }
        waitForElement("wheel.back").tap()
        restart.tap()
        waitForCondition(description: "starts over from the top") { self.parseWheelStatus(card)?.index == 1 }
        waitForElement("wheel.back").tap()
        waitForCondition(description: "starting over keeps the record") { progress.label.hasPrefix("已看 1 / ") }
        assertRunningForeground()
    }

    // MARK: - A day of the calendar opens the wheel for looking only

    func testCalendarDayOpensTheWheelForViewing() {
        launchDemo(extraArguments: chinese)
        openBookOnFullMonth()
        let photoDay = elements(identifierPrefix: "book.day.photo.").firstMatch
        XCTAssertTrue(photoDay.waitForExistence(timeout: Self.defaultTimeout), "Expected a day cell with photos")
        photoDay.tap()

        let card = waitForElement("wheel.card", timeout: 12)
        waitForCondition(description: "the wheel is filled") { (self.parseWheelStatus(card)?.total ?? 0) >= 1 }
        XCTAssertFalse(element("wheel.keep").exists, "No 留着 when only looking")
        XCTAssertFalse(element("wheel.mark").exists, "No 待删 when only looking")

        // By date or by size; no 推荐.
        waitForElement("wheel.sort").tap()
        _ = waitForElement("wheel.sort.newestfirst")
        XCTAssertTrue(element("wheel.sort.largestfirst").exists)
        XCTAssertFalse(element("wheel.sort.recommended").exists, "No 推荐 when only looking")
        attachScreenshot(named: "view_wheel_sort")
        waitForElement("wheel.sort.newestfirst").tap()
        waitForDisappearance(element("wheel.sort.largestfirst"), description: "the menu closes")

        // A sideways drag into the trash corner picks nothing.
        dragSelectedPhotoToTrash(card: card)
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: 1.2)
        XCTAssertEqual(parseWheelStatus(card)?.pending, 0, "A swipe must not pick when only looking")
        XCTAssertFalse(element("cleanup.review").exists)
        attachScreenshot(named: "view_wheel")

        // The photo opened from here: 收藏, 分享, 删除, no 留着.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        _ = waitForElement("detail.media")
        _ = waitForElement("detail.delete")
        XCTAssertFalse(element("detail.keep").exists, "No 留着 on a photo opened only to look at")
        waitForElement("detail.back").tap()
        waitForElement("wheel.back").tap()
        _ = waitForElement("book.page")
        XCTAssertFalse(element("leave.title").exists)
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
