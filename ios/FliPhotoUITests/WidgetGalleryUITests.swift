import Foundation
import XCTest

/// Drives the Home Screen to put FliPhoto's widgets on it and capture what they really look like.
///
/// Skipped unless the test runner sees `FP_WIDGET_GALLERY=1`, so the regular suite never touches the Home Screen:
///
///     TEST_RUNNER_FP_WIDGET_GALLERY=1 xcodebuild … -only-testing:FliPhotoUITests/WidgetGalleryUITests/testCaptureGallery test
///
/// Optional runner variables (also prefixed with `TEST_RUNNER_` on the xcodebuild command line):
/// - `FP_WIDGET_ADD`    comma-separated gallery page indexes to add, in order (testAddWidgets)
/// - `FP_WIDGET_PAGES`  how many Home Screen pages to capture (testCaptureHome, default 3)
/// - `FP_WIDGET_TAG`    prefix for the attachment names
/// - `FP_WIDGET_LOOK`   Home Screen look to switch to (testHomeLook)
/// Attachments are exported by `ios/scripts/sim.sh uitest` into `ios/.shots/uitest/`.
@MainActor
final class WidgetGalleryUITests: XCTestCase {
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var tag: String { env["FP_WIDGET_TAG"].map { $0 + "_" } ?? "" }

    override func setUp() async throws {
        try XCTSkipUnless(env["FP_WIDGET_GALLERY"] == "1", "Home Screen widget capture runs only on request")
        continueAfterFailure = true
    }

    /// Every FliPhoto page of the widget gallery (one per widget and size).
    func testCaptureGallery() throws {
        goHome()
        try openFliPhotoGallery()
        // iPhone: 10 pages (no extra-large family); iPad: 12.
        let count = Int(env["FP_WIDGET_PAGES"] ?? "") ?? (UIDevice.current.userInterfaceIdiom == .pad ? 12 : 10)
        for page in 0..<count {
            snap(String(format: "gallery_%02d", page))
            springboard.swipeLeft()
            sleep(2)
        }
        closeGallery()
    }

    /// Adds the gallery pages listed in `FP_WIDGET_ADD` to the current Home Screen page, then captures it.
    func testAddWidgets() throws {
        let pages = (env["FP_WIDGET_ADD"] ?? "0").split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        goHome()
        for page in pages {
            try openFliPhotoGallery()
            for _ in 0..<page {
                springboard.swipeLeft()
                sleep(1)
            }
            sleep(1)
            snap(String(format: "add_page_%02d", page))
            // The label carries a leading symbol glyph: " 添加小组件".
            let add = springboard.buttons.matching(NSPredicate(format: "label CONTAINS '添加小组件' OR label CONTAINS 'Add Widget'"))
                .firstMatch
            XCTAssertTrue(add.waitForExistence(timeout: 5), "No Add Widget button on gallery page \(page)")
            add.tap()
            sleep(3)
        }
        tapFirst(["完成", "Done"])
        sleep(3)
        snap("home_after_add")
    }

    /// Captures the first Home Screen pages without editing anything.
    func testCaptureHome() throws {
        goHome()
        let count = Int(env["FP_WIDGET_PAGES"] ?? "3") ?? 3
        sleep(3)
        for page in 0..<count {
            snap("home_p\(page + 1)")
            if page + 1 < count {
                springboard.swipeLeft()
                sleep(2)
            }
        }
    }

    /// Switches the Home Screen look (edit mode → Edit → Customize) to `FP_WIDGET_LOOK`, the label of one of
    /// the sheet's looks (e.g. 色调 / Tinted, 透明 / Clear, 默认 / Default), capturing the sheet before and after.
    func testHomeLook() throws {
        goHome()
        enterEditMode()
        XCTAssertTrue(tapFirst(["编辑", "Edit"]), "No Edit button in Home Screen edit mode")
        XCTAssertTrue(tapFirst(["自定", "自定义", "Customize"]), "No Customize menu item")
        sleep(2)
        snap("look_sheet", dump: true)
        let look = env["FP_WIDGET_LOOK"] ?? "默认"
        let option = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == %@", look)).firstMatch
        if option.waitForExistence(timeout: 5) {
            option.tap()
            sleep(3)
            snap("look_chosen")
        } else {
            XCTFail("No Home Screen look labelled '\(look)'")
        }
        // Close the sheet by tapping the wallpaper above it, then leave edit mode.
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        sleep(1)
        tapFirst(["完成", "Done"])
    }

    /// Taps controls inside widgets on Home Screen page `FP_WIDGET_PAGE` (1-based, default 1).
    /// `FP_WIDGET_TAP` is a `|`-separated list of accessibility labels, tapped in order (`label#2` = third match);
    /// a capture follows each tap (`tap_<n>`), so turning pages and opening the app can be checked.
    func testTapWidget() throws {
        goHome()
        let page = Int(env["FP_WIDGET_PAGE"] ?? "1") ?? 1
        for _ in 1..<max(1, page) {
            springboard.swipeLeft()
            sleep(1)
        }
        sleep(4) // widgets on a page that just appeared can drop the first tap while they reconnect
        snap("tap_0_before", dump: env["FP_WIDGET_DUMP"] == "1")
        let steps = (env["FP_WIDGET_TAP"] ?? "").split(separator: "|").map(String.init)
        for (index, step) in steps.enumerated() {
            // "@x,y": a tap at a point of the screen (fractions of its width and height), e.g. on a widget's body.
            if step.hasPrefix("@") {
                let xy = step.dropFirst().split(separator: ",").compactMap { Double($0) }
                guard xy.count == 2 else { XCTFail("Bad point '\(step)'"); continue }
                springboard.coordinate(withNormalizedOffset: CGVector(dx: xy[0], dy: xy[1])).tap()
                sleep(UInt32(env["FP_WIDGET_WAIT"] ?? "3") ?? 3)
                snap("tap_\(index + 1)")
                continue
            }
            // "~home": back to the Home Screen page (after a tap opened the app).
            if step == "~home" {
                goHome()
                for _ in 1..<max(1, page) {
                    springboard.swipeLeft()
                    sleep(1)
                }
                sleep(3)
                snap("tap_\(index + 1)")
                continue
            }
            let parts = step.split(separator: "#").map(String.init)
            let match = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
            let query = springboard.descendants(matching: .any).matching(NSPredicate(format: "label == %@", parts[0]))
            guard query.count > match else {
                XCTFail("No widget element labelled '\(parts[0])' (#\(match)) on page \(page)")
                snap("tap_\(index + 1)_missing", dump: true)
                continue
            }
            query.element(boundBy: match).tap()
            sleep(UInt32(env["FP_WIDGET_WAIT"] ?? "3") ?? 3)
            snap("tap_\(index + 1)")
        }
    }

    /// Removes every widget on the first Home Screen pages (used to reset the layout between rounds).
    func testRemoveWidgets() throws {
        goHome()
        let count = Int(env["FP_WIDGET_PAGES"] ?? "3") ?? 3
        enterEditMode()
        for _ in 0..<count {
            for _ in 0..<12 {
                let remove = springboard.buttons.matching(NSPredicate(format: "label IN %@", ["移除", "Remove"])).firstMatch
                guard remove.waitForExistence(timeout: 2) else { break }
                remove.tap()
                sleep(1)
                let confirm = springboard.alerts.buttons.matching(NSPredicate(format: "label IN %@", ["移除", "Remove"])).firstMatch
                if confirm.waitForExistence(timeout: 3) { confirm.tap() }
                sleep(1)
            }
            springboard.swipeLeft()
            sleep(1)
        }
        snap("removed", dump: true)
        tapFirst(["完成", "Done"])
    }

    // MARK: Helpers

    private func goHome() {
        // A leftover system alert (e.g. "Open in FliPhoto?" from `simctl openurl`) would swallow every tap.
        // Several can be queued, one per URL.
        for _ in 0..<8 {
            let alert = springboard.alerts.firstMatch
            guard alert.waitForExistence(timeout: 1),
                  let cancel = ["取消", "Cancel"].map({ alert.buttons[$0] }).first(where: \.exists) else { break }
            cancel.tap()
            sleep(1)
        }
        XCUIDevice.shared.press(.home)
        sleep(1)
        XCUIDevice.shared.press(.home)
        _ = springboard.wait(for: .runningForeground, timeout: 10)
        sleep(1)
    }

    private func enterEditMode() {
        if springboard.buttons["完成"].exists || springboard.buttons["Done"].exists { return }
        // Empty wallpaper: low on iPhone; on iPad the bottom holds the page dots, whose long press opens the
        // page overview instead.
        let dy = UIDevice.current.userInterfaceIdiom == .pad ? 0.62 : 0.86
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: dy)).press(forDuration: 1.6)
        sleep(1)
    }

    private func openFliPhotoGallery() throws {
        enterEditMode()
        XCTAssertTrue(tapFirst(["编辑", "Edit"]), "No Edit button in Home Screen edit mode")
        XCTAssertTrue(tapFirst(["添加小组件", "Add Widget"]), "No Add Widget menu item")
        let search = springboard.searchFields.firstMatch
        guard search.waitForExistence(timeout: 5) else {
            snap("no_search", dump: true)
            throw XCTSkip("Widget gallery search field not found")
        }
        search.tap()
        search.typeText("FliPhoto")
        let cell = springboard.cells["FliPhoto"].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 5), "FliPhoto is not listed in the widget gallery")
        cell.tap()
        sleep(3)
    }

    private func closeGallery() {
        tapFirst(["关闭", "Close"])
        sleep(1)
        tapFirst(["完成", "Done"])
    }

    @discardableResult
    private func tapFirst(_ labels: [String], timeout: TimeInterval = 4) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for label in labels {
                let button = springboard.buttons[label].firstMatch
                if button.exists && button.isHittable {
                    button.tap()
                    sleep(1)
                    return true
                }
            }
            usleep(250_000)
        } while Date() < deadline
        return false
    }

    private func snap(_ name: String, dump: Bool = false) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = tag + name
        shot.lifetime = .keepAlways
        add(shot)
        if dump {
            let tree = XCTAttachment(string: springboard.debugDescription)
            tree.name = tag + name + "_tree"
            tree.lifetime = .keepAlways
            add(tree)
        }
    }
}
