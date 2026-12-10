import Foundation
import XCTest

/// Shared helpers for FliPhoto XCUITest suites.
@MainActor
class FliPhotoUITestCase: XCTestCase {
    static let defaultTimeout: TimeInterval = 10

    var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        if let app, app.state != .notRunning {
            app.terminate()
        }
        app = nil
    }

    @discardableResult
    func launchDemo(
        screen: String? = nil,
        extraArguments: [String] = []
    ) -> XCUIApplication {
        if let existing = app, existing.state != .notRunning {
            existing.terminate()
        }
        let instance = XCUIApplication()
        var args = ["-demo", "1"]
        if let screen {
            args.append(contentsOf: ["-screen", screen])
        }
        args.append(contentsOf: extraArguments)
        instance.launchArguments = args
        instance.launch()
        app = instance
        XCTAssertTrue(
            instance.wait(for: .runningForeground, timeout: Self.defaultTimeout),
            "App did not reach foreground after launch with args: \(args)"
        )
        return instance
    }

    func assertRunningForeground(
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            app.state,
            .runningForeground,
            "App is no longer in the foreground (possible crash or exit)",
            file: file,
            line: line
        )
    }

    func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    func elements(identifierPrefix prefix: String) -> XCUIElementQuery {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
    }

    @discardableResult
    func waitForElement(
        _ identifier: String,
        timeout: TimeInterval = FliPhotoUITestCase.defaultTimeout,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let target = element(identifier)
        XCTAssertTrue(
            target.waitForExistence(timeout: timeout),
            "Expected element '\(identifier)' to appear within \(timeout)s",
            file: file,
            line: line
        )
        return target
    }

    func waitForDisappearance(
        _ element: XCUIElement,
        timeout: TimeInterval = FliPhotoUITestCase.defaultTimeout,
        description: String? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(
            result,
            .completed,
            description ?? "Expected element \(element) to disappear within \(timeout)s",
            file: file,
            line: line
        )
    }

    func waitForCondition(
        timeout: TimeInterval = FliPhotoUITestCase.defaultTimeout,
        description: String,
        file: StaticString = #filePath,
        line: UInt = #line,
        condition: @escaping () -> Bool
    ) {
        let predicate = NSPredicate { _, _ in condition() }
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: NSObject())
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        XCTAssertEqual(
            result,
            .completed,
            "Timed out waiting for condition: \(description)",
            file: file,
            line: line
        )
    }

    func attachScreenshot(named name: String) {
        let screenshot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: - Coordinate & Gesture Helpers

    func windowCoordinate(dx: CGFloat, dy: CGFloat) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy))
    }

    func swipeBackFromWindowEdge() {
        let start = windowCoordinate(dx: 0, dy: 0.5).withOffset(CGVector(dx: 2, dy: 0))
        drag(from: start, to: windowCoordinate(dx: 0.7, dy: 0.5), pressDuration: 0.1, velocity: .slow)
        attachScreenshot(named: "after_edge_swipe")
    }

    func drag(
        from start: XCUICoordinate,
        to end: XCUICoordinate,
        pressDuration: TimeInterval = 0.02,
        velocity: XCUIGestureVelocity = .default,
        holdDuration: TimeInterval = 0.0
    ) {
        start.press(
            forDuration: pressDuration,
            thenDragTo: end,
            withVelocity: velocity,
            thenHoldForDuration: holdDuration
        )
    }

    /// Computes the focused book's center in normalized window coordinates, matching
    /// `HomeWheelLayout.wheelUnit(for:)` and `WheelGeometry.standard.itemFocusX` (0.683)
    /// across both iPhone and iPad window geometries.
    func homeFocusedBookCoordinate() -> XCUICoordinate {
        let frame = app.frame
        let shortSide = min(frame.width, frame.height)
        let unit: CGFloat = shortSide >= 600
            ? min(frame.width * 0.92, frame.height / 1.55)
            : min(frame.width, frame.height / 1.75)
        let focusX = frame.width * 0.5 + 0.183 * unit
        let dx = min(max(focusX / max(frame.width, 1), 0.15), 0.90)
        return windowCoordinate(dx: dx, dy: 0.5)
    }

    /// From home, opens the focused book and waits for its first-open flip to a month spread (this
    /// month); with [fullMonth], past January it flips one page back so the month is a full one
    /// with plenty of photo days.
    @discardableResult
    func openBookOnFullMonth(_ fullMonth: Bool = true) -> XCUIElement {
        _ = waitForElement("home.wheel")
        homeFocusedBookCoordinate().tap()
        let bookPage = waitForElement("book.page")
        waitForCondition(description: "book to auto-open to a month spread") {
            guard let status = self.parseBookPage(bookPage) else { return false }
            return status.page >= 1
        }
        if fullMonth, let status = parseBookPage(bookPage), status.page > 1 {
            let targetPage = status.page - 1
            drag(
                from: windowCoordinate(dx: 0.24, dy: 0.50),
                to: windowCoordinate(dx: 0.76, dy: 0.50),
                pressDuration: 0.02,
                velocity: .default
            )
            waitForCondition(description: "book flips back to full month page \(targetPage)") {
                self.parseBookPage(bookPage)?.page == targetPage
            }
        }
        return bookPage
    }

    /// Swipes the photo wheel card into the right-edge trash zone.
    /// Starts near the leading quarter of `wheel.card` so horizontal travel reliably exceeds
    /// the 0.22 * unit armed threshold on both iPhone and iPad.
    func dragSelectedPhotoToTrash(card: XCUIElement) {
        let start = card.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
        let cardMidY = card.frame.midY / max(app.frame.height, 1)
        let end = windowCoordinate(dx: 0.97, dy: min(max(cardMidY, 0.2), 0.8))
        drag(from: start, to: end, pressDuration: 0.02, velocity: .default, holdDuration: 0.0)
    }

    /// Toggles a SwiftUI `Toggle` reliably across iOS versions and widths (iPhone & iPad)
    /// by tapping the inner switch when exposed, or the trailing UISwitch center (~25pt from maxX).
    func toggleSwitch(_ control: XCUIElement) {
        let initial = switchIsOn(control)
        if control.switches.count > 0, control.switches.firstMatch.isHittable {
            control.switches.firstMatch.tap()
        } else {
            let frame = control.frame
            let targetX = max(frame.minX + 1, frame.maxX - 25)
            let dx = min(max((targetX - frame.minX) / max(frame.width, 1), 0.5), 0.98)
            control.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: 0.5)).tap()
        }
        waitForCondition(description: "switch '\(control.identifier)' to flip from \(initial)") {
            self.switchIsOn(control) != initial
        }
    }

    func switchIsOn(_ control: XCUIElement) -> Bool {
        let target = control.switches.count > 0 ? control.switches.firstMatch : control
        guard let raw = target.value else { return false }
        if let text = raw as? String {
            return text == "1" || text.lowercased() == "true" || text.lowercased() == "on"
        }
        if let number = raw as? NSNumber {
            return number.boolValue
        }
        return false
    }

    // MARK: - Accessibility Value Parsers

    struct BookPageStatus: Equatable {
        let page: Int
        let suffix: String // "cover" or "YYYY-MM"
    }

    func parseBookPage(_ element: XCUIElement) -> BookPageStatus? {
        guard let raw = element.value as? String else { return nil }
        let parts = raw.split(separator: "/", maxSplits: 1)
        guard parts.count == 2, let page = Int(parts[0]) else { return nil }
        return BookPageStatus(page: page, suffix: String(parts[1]))
    }

    struct WheelStatus: Equatable {
        let index: Int
        let total: Int
        let pending: Int
    }

    func parseWheelStatus(_ element: XCUIElement) -> WheelStatus? {
        guard let raw = element.value as? String else { return nil }
        let segments = raw.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard segments.count >= 2 else { return nil }
        let ratio = segments[0].split(separator: "/")
        guard ratio.count == 2,
              let index = Int(ratio[0]),
              let total = Int(ratio[1]) else { return nil }
        let pendingDigits = segments[1].compactMap { $0.isNumber ? $0 : nil }
        guard let pending = Int(String(pendingDigits)) else { return nil }
        return WheelStatus(index: index, total: total, pending: pending)
    }

    func parseZoomScale(_ element: XCUIElement) -> Double? {
        guard let raw = element.value as? String else { return nil }
        let cleaned = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "x", with: "")
            .replacingOccurrences(of: "×", with: "")
        return Double(cleaned)
    }

    func parseFirstInteger(in text: String) -> Int? {
        var digits = ""
        for ch in text {
            if ch.isNumber {
                digits.append(ch)
            } else if !digits.isEmpty {
                break
            }
        }
        return Int(digits)
    }

    func assertFramesDoNotOverlap(
        _ elements: [(String, XCUIElement)],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        for i in 0..<elements.count {
            let (nameA, elemA) = elements[i]
            let frameA = elemA.frame
            XCTAssertFalse(
                frameA.isEmpty,
                "Element '\(nameA)' has an empty frame: \(frameA)",
                file: file,
                line: line
            )
            for j in (i + 1)..<elements.count {
                let (nameB, elemB) = elements[j]
                let frameB = elemB.frame
                // Allow tiny 1pt border tolerance for hairline anti-aliasing.
                let intersection = frameA.intersection(frameB)
                let overlaps = !intersection.isNull && intersection.width > 1 && intersection.height > 1
                XCTAssertFalse(
                    overlaps,
                    "Elements '\(nameA)' (\(frameA)) and '\(nameB)' (\(frameB)) overlap by \(intersection)",
                    file: file,
                    line: line
                )
            }
        }
    }
}
