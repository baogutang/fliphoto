import XCTest

/// iPad trackpad / mouse and hardware keyboard, through the real navigation (RouteHost).
///
/// XCUITest's `scroll(byDeltaX:deltaY:)` sends a continuous (trackpad-style) scroll with the
/// pointer at the coordinate and no momentum; its deltas are the opposite sign of the content
/// translation the app sees (deltaX +300 moves content left, as a finger dragging left would).
/// Pointer events are unsupported on iPhone simulators, so these run on iPad only.
@MainActor
final class PointerKeyboardUITests: FliPhotoUITestCase {
    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "Pointer and hardware keyboard tests need an iPad")
    }

    func testTrackpadAndKeysDriveHomeWheelBookAndPhotoWheel() {
        launchDemo()
        let wheel = waitForElement("home.wheel")
        let first = wheel.value as? String
        pause(0.6)

        // Arrow keys turn the home wheel one book each way.
        app.typeKey(XCUIKeyboardKey.downArrow, modifierFlags: [])
        waitForCondition(description: "down arrow turns the home wheel") { (wheel.value as? String) != first }
        app.typeKey(XCUIKeyboardKey.upArrow, modifierFlags: [])
        waitForCondition(description: "up arrow turns it back") { (wheel.value as? String) == first }
        pause(1.0)

        // A two-finger trackpad swipe turns it like a finger drag (try both ways: the wheel may sit at an end).
        let wheelCenter = wheel.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5))
        wheelCenter.scroll(byDeltaX: 0, deltaY: 260)
        if !changes(wheel, from: first, within: 3) {
            wheelCenter.scroll(byDeltaX: 0, deltaY: -260)
            waitForCondition(description: "trackpad swipe turns the home wheel") { (wheel.value as? String) != first }
        }
        attachScreenshot(named: "pointer_home_scrolled")

        // Start over on the default book (the one the other tests open), then Space opens it.
        launchDemo()
        _ = waitForElement("home.wheel")
        pause(1.0)
        app.typeKey(" ", modifierFlags: [])
        let bookPage = waitForElement("book.page", timeout: 12)
        waitForCondition(description: "book auto-opens to a month spread") {
            (self.parseBookPage(bookPage)?.page ?? 0) >= 1
        }
        pause(1.5)
        guard let start = parseBookPage(bookPage)?.page else {
            XCTFail("Could not read the book page")
            return
        }

        // The book opens on its newest month (the last page): arrows go one page back, then forward.
        app.typeKey(XCUIKeyboardKey.leftArrow, modifierFlags: [])
        waitForCondition(description: "left arrow turns one page back") { self.parseBookPage(bookPage)?.page == start - 1 }
        pause(1.2)
        app.typeKey(XCUIKeyboardKey.rightArrow, modifierFlags: [])
        waitForCondition(description: "right arrow turns forward again") { self.parseBookPage(bookPage)?.page == start }
        pause(1.2)

        // A two-finger swipe right turns exactly one page back (it follows, then lands with the
        // book's own physics); a swipe left turns it forward again.
        windowCoordinate(dx: 0.38, dy: 0.5).scroll(byDeltaX: -300, deltaY: 0)
        waitForCondition(description: "trackpad swipe right turns one page back") { self.parseBookPage(bookPage)?.page == start - 1 }
        pause(1.5)
        XCTAssertEqual(parseBookPage(bookPage)?.page, start - 1, "One swipe must not turn more than one page")
        attachScreenshot(named: "pointer_book_scrolled")
        windowCoordinate(dx: 0.62, dy: 0.5).scroll(byDeltaX: 300, deltaY: 0)
        waitForCondition(description: "trackpad swipe left turns forward") { self.parseBookPage(bookPage)?.page == start }
        pause(1.5)
        if start > 1 {
            // Like testBookToWheelDeleteUndoAndStats: a full month has plenty of photo days.
            app.typeKey(XCUIKeyboardKey.leftArrow, modifierFlags: [])
            waitForCondition(description: "back to a full month") { self.parseBookPage(bookPage)?.page == start - 1 }
            pause(1.2)
        }

        // Into the photo wheel: arrows step it, a vertical trackpad swipe spins it.
        let photoDay = elements(identifierPrefix: "book.day.photo.").firstMatch
        XCTAssertTrue(photoDay.waitForExistence(timeout: Self.defaultTimeout), "Expected a day cell with photos")
        photoDay.tap()
        let card = waitForElement("wheel.card", timeout: 12)
        var initial: WheelStatus?
        waitForCondition(description: "photo wheel to populate") {
            guard let status = self.parseWheelStatus(card), status.total >= 3 else { return false }
            initial = status
            return true
        }
        guard let before = initial else { return }
        pause(1.0)
        let forward = before.index < before.total
        app.typeKey(forward ? XCUIKeyboardKey.downArrow : XCUIKeyboardKey.upArrow, modifierFlags: [])
        let stepped = before.index + (forward ? 1 : -1)
        waitForCondition(description: "arrow steps the photo wheel by one") { self.parseWheelStatus(card)?.index == stepped }
        pause(1.0)
        windowCoordinate(dx: 0.55, dy: 0.5).scroll(byDeltaX: 0, deltaY: forward ? 260 : -260)
        if !changesIndex(card, from: stepped, within: 3) {
            windowCoordinate(dx: 0.55, dy: 0.5).scroll(byDeltaX: 0, deltaY: forward ? -260 : 260)
            waitForCondition(description: "trackpad swipe spins the photo wheel") { self.parseWheelStatus(card)?.index != stepped }
        }
        attachScreenshot(named: "pointer_wheel_scrolled")

        // A day of the calendar is for looking: a sideways trackpad swipe picks nothing.
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 320, deltaY: 0)
        pause(1.2)
        XCTAssertEqual(parseWheelStatus(card)?.pending, 0, "A sideways swipe must not pick in view mode")
        XCTAssertFalse(element("cleanup.review").exists)
        assertRunningForeground()
    }

    /// In the grid a trackpad swipe still scrolls, and ⌘= steps the zoom one level per press.
    func testTrackpadScrollsTheGridAndCommandEqualsStepsItsZoom() {
        launchDemo(screen: "burst", extraArguments: ["-month", "6"])
        let expand = waitForElement("book.allphotos", timeout: 12)
        waitForCondition(description: "expand button is hittable") { expand.isHittable }
        expand.tap()
        let collapse = waitForElement("timeline.collapse")
        waitForCondition(description: "grid is up after the burst") { collapse.isHittable && !expand.isHittable }
        let grid = waitForElement("timeline.grid")
        pause(0.8)
        guard let start = columns(of: grid) else {
            XCTFail("The grid should say how many photos a row holds")
            return
        }

        // A vertical trackpad swipe scrolls the grid (the month handle moves on).
        let handle = element("timeline.handle")
        let before = handle.value as? String
        grid.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).scroll(byDeltaX: 0, deltaY: -900)
        waitForCondition(description: "trackpad swipe scrolls the grid") { (handle.value as? String) != before }
        XCTAssertEqual(columns(of: grid), start, "Scrolling must not change the zoom")
        pause(0.8)

        // ⌘= one level bigger (fewer photos in a row) per press. (⌘− never reaches the app on the
        // simulator, like Escape, so it is left to the shared code path.)
        app.typeKey("=", modifierFlags: .command)
        waitForCondition(description: "⌘= puts fewer photos in a row") { (self.columns(of: grid) ?? Int.max) < start }
        let bigger = columns(of: grid) ?? 0
        pause(0.8)
        XCTAssertEqual(columns(of: grid), bigger, "One press steps one level")
        app.typeKey("=", modifierFlags: .command)
        waitForCondition(description: "⌘= again goes one more level") { (self.columns(of: grid) ?? Int.max) < bigger }
        attachScreenshot(named: "keys_grid_zoomed")
        assertRunningForeground()
    }

    // MARK: Helpers

    private func columns(of grid: XCUIElement) -> Int? {
        guard let value = grid.value as? String else { return nil }
        return Int(value.filter(\.isNumber))
    }

    private func pause(_ seconds: TimeInterval) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "pause")], timeout: seconds)
    }

    private func changes(_ element: XCUIElement, from value: String?, within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if (element.value as? String) != value { return true }
            pause(0.2)
        }
        return false
    }

    private func changesIndex(_ card: XCUIElement, from index: Int, within seconds: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if let status = parseWheelStatus(card), status.index != index { return true }
            pause(0.2)
        }
        return false
    }
}
