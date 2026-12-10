import Foundation
import XCTest

/// End-to-end interactive UI tests for FliPhoto running against the deterministic demo library (`-demo 1`).
@MainActor
final class FliPhotoUITests: FliPhotoUITestCase {

    // MARK: - 1. Home Wheel

    func testHomeWheelAndOpenBook() {
        launchDemo()
        let wheel = waitForElement("home.wheel")
        let initialYear = wheel.value as? String ?? ""
        XCTAssertFalse(initialYear.isEmpty, "Home wheel should expose the current year in accessibilityValue")
        attachScreenshot(named: "home_initial")

        // Drag upward to spin the wheel to an earlier year book.
        let start = windowCoordinate(dx: 0.55, dy: 0.68)
        let end = windowCoordinate(dx: 0.55, dy: 0.24)
        drag(from: start, to: end, pressDuration: 0.02, velocity: .default)

        waitForCondition(description: "home wheel year value to change from '\(initialYear)'") {
            let current = wheel.value as? String ?? ""
            return !current.isEmpty && current != initialYear
        }
        attachScreenshot(named: "home_wheel_scrolled")

        // Tap the centered focused book to open it.
        homeFocusedBookCoordinate().tap()

        let bookPage = waitForElement("book.page")
        XCTAssertNotNil(parseBookPage(bookPage), "Opened book should expose page/month status")
        attachScreenshot(named: "home_opened_book")
        assertRunningForeground()
    }

    // MARK: - 2. Book Gestures & Boundaries

    func testBookGesturesAndBoundaries() {
        // Start deterministically at page 2 (February) of the newest year book (pages 0...12).
        launchDemo(screen: "book", extraArguments: ["-page", "2"])
        let pageElement = waitForElement("book.page")
        waitForCondition(description: "book initial page 2") {
            self.parseBookPage(pageElement)?.page == 2
        }
        attachScreenshot(named: "book_initial_page2")

        // Left swipe turns one page forward (2 -> 3).
        drag(
            from: windowCoordinate(dx: 0.76, dy: 0.50),
            to: windowCoordinate(dx: 0.24, dy: 0.50),
            pressDuration: 0.02,
            velocity: .default
        )
        waitForCondition(description: "book turns forward to page 3") {
            self.parseBookPage(pageElement)?.page == 3
        }
        attachScreenshot(named: "book_after_left_swipe")

        // Right swipe turns one page back (3 -> 2). Starts at dx=0.24 to stay clear of left-edge back gesture.
        drag(
            from: windowCoordinate(dx: 0.24, dy: 0.50),
            to: windowCoordinate(dx: 0.76, dy: 0.50),
            pressDuration: 0.02,
            velocity: .default
        )
        waitForCondition(description: "book turns back to page 2") {
            self.parseBookPage(pageElement)?.page == 2
        }
        attachScreenshot(named: "book_after_right_swipe")

        // Slow drag partway across the right half and hold before release so velocity settles to 0;
        // the leaf should spring back to page 2.
        drag(
            from: windowCoordinate(dx: 0.74, dy: 0.50),
            to: windowCoordinate(dx: 0.58, dy: 0.50),
            pressDuration: 0.05,
            velocity: .slow,
            holdDuration: 0.25
        )
        waitForCondition(description: "book stays on page 2 after cancelled slow drag") {
            self.element("book.play").isHittable && self.parseBookPage(pageElement)?.page == 2
        }
        XCTAssertEqual(parseBookPage(pageElement)?.page, 2, "Slow partial drag should spring back to original page")
        attachScreenshot(named: "book_after_slow_drag_cancel")

        // 5 consecutive fast flicks advance the page by exactly +5 (2 -> 7).
        for _ in 0..<5 {
            drag(
                from: windowCoordinate(dx: 0.76, dy: 0.50),
                to: windowCoordinate(dx: 0.24, dy: 0.50),
                pressDuration: 0.01,
                velocity: .fast,
                holdDuration: 0.0
            )
        }
        waitForCondition(timeout: 12, description: "book advances +5 pages to page 7 after 5 fast flicks") {
            self.parseBookPage(pageElement)?.page == 7
        }
        attachScreenshot(named: "book_after_5_flicks")

        // Boundary 1: cover (page 0) does not cross below 0 on right swipe.
        launchDemo(screen: "book", extraArguments: ["-page", "0"])
        let coverPage = waitForElement("book.page")
        waitForCondition(description: "book starts on cover page 0") {
            self.parseBookPage(coverPage) == BookPageStatus(page: 0, suffix: "cover")
        }
        drag(
            from: windowCoordinate(dx: 0.25, dy: 0.50),
            to: windowCoordinate(dx: 0.78, dy: 0.50),
            pressDuration: 0.02,
            velocity: .default
        )
        waitForCondition(description: "book stays on cover boundary") {
            self.element("book.clean").isHittable && self.parseBookPage(coverPage)?.page == 0
        }
        XCTAssertEqual(parseBookPage(coverPage), BookPageStatus(page: 0, suffix: "cover"))
        attachScreenshot(named: "book_cover_boundary")

        // Boundary 2: back cover (page 12, December) does not exceed 12 on left swipe.
        launchDemo(screen: "book", extraArguments: ["-page", "12"])
        let backPage = waitForElement("book.page")
        waitForCondition(description: "book starts on last page 12") {
            self.parseBookPage(backPage)?.page == 12
        }
        drag(
            from: windowCoordinate(dx: 0.78, dy: 0.50),
            to: windowCoordinate(dx: 0.25, dy: 0.50),
            pressDuration: 0.02,
            velocity: .default
        )
        waitForCondition(description: "book stays on last page boundary 12") {
            self.element("book.clean").isHittable && self.parseBookPage(backPage)?.page == 12
        }
        XCTAssertEqual(parseBookPage(backPage)?.page, 12)
        attachScreenshot(named: "book_back_boundary")
        assertRunningForeground()
    }

    // MARK: - 3. Book -> Photo Wheel -> Mark / Undo -> Review -> Move -> Cleanup Stats

    func testBookToWheelDeleteUndoAndStats() {
        launchDemo()
        openBookOnFullMonth()

        // A day of the calendar only shows photos: cleaning goes through the month's cleanup page
        // and its one-by-one wheel.
        let clean = waitForElement("book.clean")
        attachScreenshot(named: "book_month_ready")
        clean.tap()
        waitForElement("cleanup.onebyone").tap()

        let card = waitForElement("wheel.card", timeout: 12)
        var initialStatus: WheelStatus?
        waitForCondition(description: "photo wheel to populate items") {
            guard let status = self.parseWheelStatus(card), status.total >= 3 else { return false }
            initialStatus = status
            return true
        }
        guard let initial = initialStatus else {
            XCTFail("Could not read initial photo wheel status")
            return
        }
        XCTAssertEqual(initial.pending, 0)
        attachScreenshot(named: "wheel_entered")

        // Scroll the photo wheel so the active index changes.
        let scrollUp = initial.index < initial.total
        let wheelStart = windowCoordinate(dx: 0.55, dy: scrollUp ? 0.68 : 0.32)
        let wheelEnd = windowCoordinate(dx: 0.55, dy: scrollUp ? 0.24 : 0.76)
        drag(from: wheelStart, to: wheelEnd, pressDuration: 0.02, velocity: .default)
        waitForCondition(description: "photo wheel index to change from \(initial.index)") {
            guard let current = self.parseWheelStatus(card) else { return false }
            return current.index != initial.index
        }
        attachScreenshot(named: "wheel_scrolled")

        // Drag current card into the trash -> pending becomes 1.
        dragSelectedPhotoToTrash(card: card)
        waitForCondition(description: "pending delete count to become 1") {
            self.parseWheelStatus(card)?.pending == 1
        }
        _ = waitForElement("cleanup.review")
        attachScreenshot(named: "wheel_pending_1")

        // Undo beside the review bar -> pending returns to 0 and total restores.
        let undoButton = waitForElement("wheel.undo")
        undoButton.tap()
        waitForCondition(description: "undo restores pending count to 0 and original total \(initial.total)") {
            guard let status = self.parseWheelStatus(card) else { return false }
            return status.pending == 0 && status.total == initial.total
        }
        attachScreenshot(named: "wheel_after_undo")

        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let detail = waitForElement("detail.media")
        let detailBack = waitForElement("detail.back")
        detail.doubleTap()
        waitForCondition(description: "wheel detail zooms in") { (self.parseZoomScale(detail) ?? 1) > 1.5 }
        swipeBackFromWindowEdge()
        waitForCondition(description: "edge back resets zoom in the wheel detail") {
            self.parseZoomScale(detail) == 1
        }
        XCTAssertTrue(detail.exists)
        detailBack.tap()
        waitForDisappearance(detail)
        _ = waitForElement("wheel.card")

        // Drag two cards into the trash.
        dragSelectedPhotoToTrash(card: card)
        waitForCondition(description: "first of two deletions queued") {
            self.parseWheelStatus(card)?.pending == 1
        }
        dragSelectedPhotoToTrash(card: card)
        waitForCondition(description: "second of two deletions queued") {
            self.parseWheelStatus(card)?.pending == 2
        }
        attachScreenshot(named: "wheel_pending_2")

        // Marking deletes nothing: the review page is the only place that does (the demo source
        // deletes in memory without a system prompt).
        waitForElement("cleanup.review").tap()
        let move = waitForElement("review.move")
        XCTAssertTrue(move.label.contains("2"), "Review button should count the 2 picks, got '\(move.label)'")
        attachScreenshot(named: "review_before_move")
        move.tap()
        let report = waitForElement("review.report")
        XCTAssertTrue(report.label.contains("2"), "Report should say 2 items were moved, got '\(report.label)'")
        attachScreenshot(named: "review_after_move")
        waitForElement("review.back").tap()
        waitForCondition(description: "confirmed delete reduces wheel total by 2 and clears pending queue") {
            guard let status = self.parseWheelStatus(card) else { return false }
            return status.pending == 0 && status.total == initial.total - 2
        }
        attachScreenshot(named: "wheel_after_commit")

        // Navigate back to Home -> Settings -> Cleanup History and verify cumulative stats increased.
        waitForElement("wheel.back").tap()
        waitForElement("cleanup.back").tap()
        _ = waitForElement("book.page")
        waitForElement("book.back").tap()
        _ = waitForElement("home.wheel")
        waitForElement("home.settings").tap()

        let statsButton = waitForElement("settings.cleanupstats")
        if !statsButton.isHittable {
            drag(from: windowCoordinate(dx: 0.5, dy: 0.72), to: windowCoordinate(dx: 0.5, dy: 0.30))
        }
        statsButton.tap()

        let countText = waitForElement("stats.count")
        let bytesText = waitForElement("stats.bytes")
        let cleanedCount = parseFirstInteger(in: countText.label) ?? 0
        XCTAssertGreaterThanOrEqual(
            cleanedCount,
            2,
            "Cleanup history count should reflect at least 2 deleted photos, got '\(countText.label)'"
        )
        XCTAssertFalse(bytesText.label.isEmpty, "Cleanup bytes freed should be non-empty")
        attachScreenshot(named: "stats_after_commit")
        assertRunningForeground()
    }

    // MARK: - 4. Photo Detail Zoom & Pull-Down Dismiss

    func testDetailZoomAndPullDownDismiss() {
        launchDemo(screen: "wheel")
        let card = waitForElement("wheel.card")
        attachScreenshot(named: "detail_from_wheel")

        // Tap the focused card to open detail.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let media = waitForElement("detail.media")
        let back = waitForElement("detail.back")
        waitForCondition(description: "detail media initial zoom at 1x") {
            guard let scale = self.parseZoomScale(media) else { return false }
            return scale <= 1.05
        }
        attachScreenshot(named: "detail_opened")

        media.tap()
        waitForDisappearance(back, description: "Single tap hides detail chrome")
        XCTAssertFalse(back.isHittable)
        media.tap()
        waitForCondition(description: "second single tap restores detail chrome") { back.isHittable }

        // Double tap to zoom in (> 1x, target 2.5x).
        media.doubleTap()
        waitForCondition(description: "detail zoom scale > 1.5 after double tap") {
            guard let scale = self.parseZoomScale(media) else { return false }
            return scale > 1.5
        }
        XCTAssertTrue(back.isHittable, "Double tap should leave chrome visible")
        attachScreenshot(named: "detail_zoomed_in")

        back.tap()
        waitForCondition(description: "detail stays open at 100% after Back") {
            media.exists && back.isHittable && self.parseZoomScale(media) == 1
        }
        attachScreenshot(named: "detail_zoomed_reset")

        // Pull down to dismiss back to the photo wheel.
        drag(
            from: media.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30)),
            to: windowCoordinate(dx: 0.5, dy: 0.88),
            pressDuration: 0.02,
            velocity: .default
        )
        _ = waitForElement("wheel.card")
        waitForDisappearance(media, description: "detail view should close after pull-down dismiss")
        attachScreenshot(named: "detail_dismissed_to_wheel")
        assertRunningForeground()
    }

    // MARK: - 5. Similar Photo Comparison

    func testCompareSynchronizedZoomAndBack() {
        launchDemo(screen: "compare")
        let first = waitForElement("compare.first")
        let second = waitForElement("compare.second")
        let back = waitForElement("compare.back")
        waitForCondition(description: "both comparison panes start at 1x") {
            self.parseZoomScale(first) == 1 && self.parseZoomScale(second) == 1
        }
        attachScreenshot(named: "compare_initial")

        // Double-tap the first image; both panes should zoom in sync.
        first.doubleTap()
        waitForCondition(description: "both comparison panes zoom > 1.5 in sync") {
            guard let s1 = self.parseZoomScale(first), let s2 = self.parseZoomScale(second) else { return false }
            return s1 > 1.5 && s2 > 1.5 && abs(s1 - s2) < 0.1
        }
        attachScreenshot(named: "compare_zoomed_sync")

        back.tap()
        waitForCondition(description: "Back keeps both comparison panes open at 100%") {
            first.exists && second.exists && self.parseZoomScale(first) == 1 && self.parseZoomScale(second) == 1
        }

        let keepFirst = waitForElement("compare.keep.first")
        let keepSecond = waitForElement("compare.keep.second")
        let undo = element("compare.undo")
        XCTAssertFalse(undo.exists)
        XCTAssertFalse(undo.isHittable)
        let firstFrame = keepFirst.frame
        let secondFrame = keepSecond.frame
        keepFirst.tap()
        let pendingSecond = waitForElement("compare.pending.second")
        _ = waitForElement("compare.undo")
        XCTAssertEqual(keepFirst.frame, firstFrame)
        XCTAssertEqual(keepSecond.frame, secondFrame)
        keepFirst.tap()
        XCTAssertTrue(pendingSecond.exists)
        keepSecond.tap()
        let pendingFirst = waitForElement("compare.pending.first")
        waitForDisappearance(pendingSecond, description: "Keeping the second photo should restore it")
        undo.tap()
        waitForDisappearance(pendingFirst, description: "Undo should clear the pending badge")
        waitForDisappearance(undo)
        XCTAssertFalse(undo.isHittable)
        XCTAssertEqual(keepFirst.frame, firstFrame)
        XCTAssertEqual(keepSecond.frame, secondFrame)

        // Tap back to return to the wheel.
        back.tap()
        _ = waitForElement("wheel.card")
        attachScreenshot(named: "compare_returned")
        assertRunningForeground()
    }

    // MARK: - 6. Timeline

    func testTimelineScrollOpenDetailAndBack() {
        launchDemo(screen: "timeline")
        let grid = waitForElement("timeline.grid")
        let cells = elements(identifierPrefix: "timeline.cell.")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: Self.defaultTimeout), "Timeline should render photo cells")
        let beforeCellID = cells.firstMatch.identifier
        let beforeHandleValue = element("timeline.handle").exists ? (element("timeline.handle").value as? String) : nil
        attachScreenshot(named: "timeline_initial")

        // Scroll down the timeline grid.
        for _ in 0..<2 {
            drag(
                from: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78)),
                to: grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22)),
                pressDuration: 0.02,
                velocity: .fast
            )
        }
        waitForCondition(description: "timeline visible content or month indicator to advance after scroll") {
            let afterCellID = cells.firstMatch.exists ? cells.firstMatch.identifier : beforeCellID
            let afterHandleValue = self.element("timeline.handle").exists ? (self.element("timeline.handle").value as? String) : nil
            return afterCellID != beforeCellID || (beforeHandleValue != nil && afterHandleValue != beforeHandleValue)
        }
        attachScreenshot(named: "timeline_scrolled")

        // Tap a visible cell to open detail.
        let targetCell = cells.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? cells.firstMatch
        targetCell.tap()
        let media = waitForElement("detail.media")
        let back = waitForElement("detail.back")
        attachScreenshot(named: "timeline_detail")

        media.doubleTap()
        waitForCondition(description: "timeline detail zooms in") { (self.parseZoomScale(media) ?? 1) > 1.5 }
        swipeBackFromWindowEdge()
        waitForCondition(description: "edge back keeps the timeline detail open at 100%") {
            media.exists && self.parseZoomScale(media) == 1
        }
        back.tap()
        waitForDisappearance(media)
        _ = waitForElement("timeline.grid")
        attachScreenshot(named: "timeline_returned")
        assertRunningForeground()
    }

    // MARK: - 7. Cleanup Categories & Stats

    func testCleanupCategoriesAndStats() {
        // Part A: Cleanup category screen.
        launchDemo(screen: "cleanup")
        let categoryIDs = [
            "cleanup.row.all",
            "cleanup.row.similar",
            "cleanup.row.screenshots",
            "cleanup.row.longvideos",
            "cleanup.row.largefiles",
            "cleanup.row.bursts",
        ]
        for id in categoryIDs {
            let row = waitForElement(id)
            waitForCondition(description: "category '\(id)' finishes counting and becomes enabled") {
                row.isEnabled
            }
        }
        attachScreenshot(named: "cleanup_categories")

        // Screenshots open the multi-select grid, "one by one" the card wheel.
        waitForElement("cleanup.row.screenshots").tap()
        _ = waitForElement("grid.old")
        attachScreenshot(named: "cleanup_category_grid")
        waitForElement("grid.back").tap()
        waitForElement("cleanup.row.all").tap()
        _ = waitForElement("wheel.card")
        _ = waitForElement("wheel.keep")
        _ = waitForElement("wheel.mark")
        attachScreenshot(named: "cleanup_category_wheel")
        waitForElement("wheel.back").tap()
        _ = waitForElement("cleanup.row.all")

        // Part B: Cleanup records / stats screen (seeded demo history).
        launchDemo(screen: "stats")
        let bytes = waitForElement("stats.bytes")
        let count = waitForElement("stats.count")
        XCTAssertFalse(bytes.label.isEmpty, "Stats bytes label should be populated")
        XCTAssertGreaterThan(parseFirstInteger(in: count.label) ?? 0, 0, "Seeded demo stats should have cleaned items")

        let monthCell = elements(identifierPrefix: "stats.month.").firstMatch
        XCTAssertTrue(monthCell.waitForExistence(timeout: Self.defaultTimeout), "Heatmap month cell should exist")
        XCTAssertTrue(monthCell.isEnabled, "Heatmap month cell should be enabled")
        attachScreenshot(named: "cleanup_stats")

        // A month of the record opens that month's cleanup page.
        monthCell.tap()
        _ = waitForElement("cleanup.onebyone")
        XCTAssertFalse(element("cleanup.row.all").exists, "A month lists its five kinds, not 全部")
        attachScreenshot(named: "cleanup_stats_month_page")
        waitForElement("cleanup.back").tap()
        _ = waitForElement("stats.count")
        assertRunningForeground()
    }

    // MARK: - 8. Settings Persistence Across Relaunch

    func testSettingsTogglesPersistAcrossRelaunch() {
        let storeFile = "uitest-settings-\(UUID().uuidString).json"
        launchDemo(screen: "settings", extraArguments: ["-store-file", storeFile])

        let soundToggle = waitForElement("settings.sound")
        let hapticsToggle = waitForElement("settings.haptics")
        let soundBefore = switchIsOn(soundToggle)
        let hapticsBefore = switchIsOn(hapticsToggle)
        attachScreenshot(named: "settings_before_toggle")

        toggleSwitch(soundToggle)
        toggleSwitch(hapticsToggle)
        let soundAfter = switchIsOn(soundToggle)
        let hapticsAfter = switchIsOn(hapticsToggle)
        XCTAssertNotEqual(soundAfter, soundBefore)
        XCTAssertNotEqual(hapticsAfter, hapticsBefore)
        attachScreenshot(named: "settings_after_toggle")

        // Relaunch with the same store file and assert both settings survived restart.
        launchDemo(screen: "settings", extraArguments: ["-store-file", storeFile])
        let soundReloaded = waitForElement("settings.sound")
        let hapticsReloaded = waitForElement("settings.haptics")
        XCTAssertEqual(switchIsOn(soundReloaded), soundAfter, "Sound switch did not persist across relaunch")
        XCTAssertEqual(switchIsOn(hapticsReloaded), hapticsAfter, "Haptics switch did not persist across relaunch")
        attachScreenshot(named: "settings_after_relaunch")
        assertRunningForeground()
    }

    // MARK: - 9. Landscape Layout & Non-Overlapping Controls

    /// The book's expand button bursts the month into the grid; the grid's collapse button
    /// (the same path as Escape and the edge swipe) brings it back into the book.
    func testBookBurstsIntoGridAndCollapsesBack() {
        launchDemo(screen: "burst", extraArguments: ["-month", "6"])
        let expand = waitForElement("book.allphotos", timeout: 12)
        waitForCondition(description: "expand button is hittable") { expand.isHittable }

        for round in 1...2 {
            expand.tap()
            let collapse = waitForElement("timeline.collapse")
            waitForCondition(description: "grid is up after burst \(round)") { collapse.isHittable && !expand.isHittable }
            collapse.tap()
            waitForCondition(description: "collapse \(round) returns to the book") { expand.isHittable && !collapse.exists }
        }
        attachScreenshot(named: "burst_collapsed_back")
        assertRunningForeground()
    }

    /// Pinching the grid changes how many photos a row holds, and a photo still opens afterwards.
    /// For screen recordings, `TEST_RUNNER_FP_PINCH_PAUSE=<seconds>` holds each level longer and
    /// `TEST_RUNNER_FP_DEMO_COUNT=<n>` fills the demo album with more photos.
    func testGridPinchZoomsAcrossLevelsAndStillOpensPhotos() {
        let environment = ProcessInfo.processInfo.environment
        let pause = environment["FP_PINCH_PAUSE"].flatMap(Double.init) ?? 0
        var arguments = ["-month", "6"]
        if let count = environment["FP_DEMO_COUNT"], !count.isEmpty { arguments += ["-demo-count", count] }
        launchDemo(screen: "burst", extraArguments: arguments)
        let expand = waitForElement("book.allphotos", timeout: 12)
        waitForCondition(description: "expand button is hittable") { expand.isHittable }
        expand.tap()
        let collapse = waitForElement("timeline.collapse")
        waitForCondition(description: "grid is up after the burst") { collapse.isHittable && !expand.isHittable }
        let grid = waitForElement("timeline.grid")
        let start = columns(of: grid)
        XCTAssertNotNil(start, "The grid should say how many photos a row holds")
        let initial = start ?? 0
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }

        // Pinch in: smaller photos, more of them in a row.
        grid.pinch(withScale: 0.3, velocity: -1.2)
        waitForCondition(description: "pinching in puts more photos in a row") { (self.columns(of: grid) ?? 0) > initial }
        let small = columns(of: grid) ?? 0
        attachScreenshot(named: "pinch_small")
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }

        // Pinch out: bigger photos, fewer in a row than at the start.
        grid.pinch(withScale: 8, velocity: 3)
        waitForCondition(description: "pinching out puts fewer photos in a row") {
            let now = self.columns(of: grid) ?? Int.max
            return now < initial && now < small
        }
        let big = columns(of: grid) ?? 1
        attachScreenshot(named: "pinch_big")
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }

        // Back to about the size it started at (a photo's width goes with 1 / photos per row).
        grid.pinch(withScale: CGFloat(big) / CGFloat(max(initial, 1)), velocity: -0.5)
        waitForCondition(description: "pinching in again puts more photos in a row") { (self.columns(of: grid) ?? 0) > big }
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }

        // A photo still opens at the new size.
        let cells = elements(identifierPrefix: "timeline.cell.")
        let target = cells.allElementsBoundByIndex.first(where: { $0.isHittable }) ?? cells.firstMatch
        target.tap()
        let back = waitForElement("detail.back")
        _ = waitForElement("detail.media")
        attachScreenshot(named: "pinch_opened_photo")
        back.tap()
        waitForCondition(description: "back on the grid") { collapse.isHittable }
        if pause > 0 { Thread.sleep(forTimeInterval: pause) }

        collapse.tap()
        waitForCondition(description: "collapse returns to the book") { expand.isHittable && !collapse.exists }
        assertRunningForeground()
    }

    /// The number in the grid's value ("每行 11 张" / "11 photos per row").
    private func columns(of grid: XCUIElement) -> Int? {
        guard let value = grid.value as? String else { return nil }
        let digits = value.filter(\.isNumber)
        return Int(digits)
    }

    func testLandscapeBookAndPhotoWheelControls() {
        addTeardownBlock {
            XCUIDevice.shared.orientation = .portrait
        }

        // Part A: Book in landscapeLeft.
        launchDemo(screen: "book", extraArguments: ["-page", "6"])
        _ = waitForElement("book.page")
        XCUIDevice.shared.orientation = .landscapeLeft

        let bookBack = waitForElement("book.back")
        let bookAll = waitForElement("book.allphotos")
        let bookPlay = waitForElement("book.play")
        let bookClean = waitForElement("book.clean")
        waitForCondition(description: "book controls settle and become hittable in landscape") {
            bookBack.isHittable && bookAll.isHittable && bookPlay.isHittable && bookClean.isHittable
        }
        assertFramesDoNotOverlap([
            ("book.back", bookBack),
            ("book.allphotos", bookAll),
            ("book.play", bookPlay),
            ("book.clean", bookClean),
        ])
        // Verify play button actually responds to tap in landscape (toggle on, then off).
        let playLabelBefore = bookPlay.label
        bookPlay.tap()
        waitForCondition(description: "book play button toggles state in landscape") {
            bookPlay.label != playLabelBefore
        }
        bookPlay.tap()
        waitForCondition(description: "book play button restores state in landscape") {
            bookPlay.label == playLabelBefore
        }
        attachScreenshot(named: "landscape_book")

        // Part B: Photo wheel in landscapeLeft.
        launchDemo(screen: "wheel")
        let wheelCard = waitForElement("wheel.card")
        XCUIDevice.shared.orientation = .landscapeLeft

        let wheelBack = waitForElement("wheel.back")
        let wheelSort = waitForElement("wheel.sort")
        waitForCondition(description: "photo wheel controls settle and become hittable in landscape") {
            wheelBack.isHittable && wheelSort.isHittable && wheelCard.exists
        }
        assertFramesDoNotOverlap([
            ("wheel.back", wheelBack),
            ("wheel.sort", wheelSort),
            ("wheel.card", wheelCard),
        ])
        // Verify sort control is interactive in landscape.
        wheelSort.tap()
        let sortDate = waitForElement("wheel.sort.newestfirst")
        XCTAssertTrue(sortDate.isHittable)
        sortDate.tap()
        waitForDisappearance(sortDate, description: "sort popover should close after selection")
        attachScreenshot(named: "landscape_wheel")
        assertRunningForeground()
    }

    // MARK: - 10. Localization (English & Simplified Chinese)

    func testLocalizationEnglishAndSimplifiedChinese() {
        // English
        launchDemo(extraArguments: ["-AppleLanguages", "(en)"])
        let enWheel = waitForElement("home.wheel")
        let enCleanup = waitForElement("home.cleanup")
        let enSettings = waitForElement("home.settings")
        let enTimeline = waitForElement("home.timeline")
        XCTAssertEqual(enWheel.label, "Photo book wheel")
        XCTAssertEqual(enCleanup.label, "Clean Up")
        XCTAssertEqual(enSettings.label, "Settings")
        XCTAssertEqual(enTimeline.label, "All Photos")
        attachScreenshot(named: "locale_en_home")

        enSettings.tap()
        let enSettingsTitle = waitForElement("settings.title")
        let enSound = waitForElement("settings.sound")
        let enHaptics = waitForElement("settings.haptics")
        XCTAssertEqual(enSettingsTitle.label, "Settings")
        XCTAssertEqual(enSound.label, "Sound")
        XCTAssertEqual(enHaptics.label, "Haptics")
        attachScreenshot(named: "locale_en_settings")

        // Simplified Chinese
        launchDemo(extraArguments: ["-AppleLanguages", "(zh-Hans)"])
        let zhWheel = waitForElement("home.wheel")
        let zhCleanup = waitForElement("home.cleanup")
        let zhSettings = waitForElement("home.settings")
        let zhTimeline = waitForElement("home.timeline")
        XCTAssertEqual(zhWheel.label, "相册书转盘")
        XCTAssertEqual(zhCleanup.label, "清理")
        XCTAssertEqual(zhSettings.label, "设置")
        XCTAssertEqual(zhTimeline.label, "全部照片")
        attachScreenshot(named: "locale_zh_home")

        zhSettings.tap()
        let zhSettingsTitle = waitForElement("settings.title")
        let zhSound = waitForElement("settings.sound")
        let zhHaptics = waitForElement("settings.haptics")
        XCTAssertEqual(zhSettingsTitle.label, "设置")
        XCTAssertEqual(zhSound.label, "声音")
        XCTAssertEqual(zhHaptics.label, "触感")
        attachScreenshot(named: "locale_zh_settings")
        assertRunningForeground()
    }
}
