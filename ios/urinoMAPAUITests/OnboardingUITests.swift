import XCTest

final class OnboardingUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    private func firstLaunch(arguments: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.wayLoo()
        app.resetAuthorizationStatus(for: .location)
        app.launchEnvironment["WAYLOO_UI_TEST_ONBOARDING"] = "1"
        app.launchArguments += arguments
        app.launch()
        XCTAssertTrue(app.buttons["onboarding.continue"].waitForExistence(timeout: 10))
        return app
    }

    @MainActor
    private func verifyVisiblePage(_ app: XCUIApplication, name: String) {
        if name.hasPrefix("location") {
            XCTAssertTrue(app.buttons["onboarding.need.free"].waitForNonExistence(timeout: 3))
        }
        XCTAssertTrue(waitUntilHittable(app.buttons["onboarding.continue"]))
        // The page scrolls at a large text size, but at the default size everything on it must
        // already be on screen.
        let bounds = app.windows.firstMatch.frame
        for element in app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex {
            let frame = element.frame
            XCTAssertTrue(bounds.contains(frame), element.label)
        }
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Onboarding-\(name)"
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// Answers the system location alert. Buttons are matched by position, not by label, so the
    /// test does not depend on the simulator's language: Allow Once, Allow While Using App,
    /// Don't Allow.
    @MainActor
    private func answerLocationAlert(allow: Bool) {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        let buttons = alert.buttons
        XCTAssertGreaterThanOrEqual(buttons.count, 3)
        buttons.element(boundBy: allow ? buttons.count - 2 : buttons.count - 1).tap()
    }

    @MainActor
    func testPagesFitWithoutScrolling() {
        let app = firstLaunch(arguments: ["-AppleLanguages", "(cs)", "-AppleLocale", "cs_CZ"])
        verifyVisiblePage(app, name: "welcome")
        app.buttons["onboarding.continue"].tap()
        for need in ["free", "wheelchair", "baby", "sympathetic", "changing_places", "ostomy"] {
            XCTAssertTrue(waitUntilHittable(app.buttons["onboarding.need.\(need)"]), need)
        }
        app.buttons["onboarding.need.free"].tap()
        verifyVisiblePage(app, name: "needs")
        app.buttons["onboarding.continue"].tap()
        agreeToNeedsConsent(app)
        verifyVisiblePage(app, name: "location")
    }

    /// The largest accessibility text size: nothing may be cut off or pushed below the buttons,
    /// and the primary button stays on screen while the page scrolls under it (design review K6).
    @MainActor
    func testPagesScrollAtLargestTextSize() {
        let app = firstLaunch(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        let bounds = app.windows.firstMatch.frame
        let primary = app.buttons["onboarding.continue"]
        XCTAssertTrue(primary.isHittable)
        XCTAssertTrue(bounds.contains(primary.frame))
                // "Straight to the map" ends the page, as wide as the primary button, and scrolls into view.
        let shortcut = app.buttons["onboarding.skip"]
        scrollUntilReachable(shortcut, above: primary, in: app)
        XCTAssertEqual(shortcut.frame.width, primary.frame.width, accuracy: 2)
        XCTAssertGreaterThanOrEqual(shortcut.frame.height, 44)
        attachScreenshot(app, name: "AX-welcome-bottom")
        primary.tap()

        // One column: the tiles share a left edge, and the last one scrolls into view.
        let first = app.buttons["onboarding.need.free"]
        let last = app.buttons["onboarding.need.ostomy"]
        XCTAssertTrue(first.waitForExistence(timeout: 3))
        attachScreenshot(app, name: "AX-needs-top")
        scrollUntilReachable(last, above: primary, in: app)
        XCTAssertEqual(last.frame.minX, app.buttons["onboarding.need.wheelchair"].frame.minX, accuracy: 1)
        XCTAssertTrue(primary.isHittable)
        attachScreenshot(app, name: "AX-needs-bottom")
        last.tap()
        XCTAssertTrue(last.isSelected)
        primary.tap()
        agreeToNeedsConsent(app)

        // The explanation before the system prompt: the one button is on screen.
        XCTAssertTrue(waitUntilHittable(primary))
        XCTAssertTrue(bounds.contains(primary.frame))
        attachScreenshot(app, name: "AX-location")
    }

    /// Waits until `element` can be tapped. The next page slides in after a tap, and asked at
    /// once, the query can catch it halfway, with its buttons still past the right edge.
    @MainActor
    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: element)
        return XCTWaiter().wait(for: [hittable], timeout: timeout) == .completed
    }

    @MainActor
    private func attachScreenshot(_ app: XCUIApplication, name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    /// Swipes the page up until `element` is on screen and clear of the pinned buttons.
    @MainActor
    private func scrollUntilReachable(_ element: XCUIElement, above pinned: XCUIElement, in app: XCUIApplication) {
        let page = app.scrollViews.firstMatch
        for _ in 0..<8 where !(element.exists && element.isHittable && element.frame.maxY <= pinned.frame.minY) {
            page.swipeUp()
        }
        XCTAssertTrue(element.isHittable, element.identifier)
    }

    @MainActor
    func testSkipNeedsAndLocationOpensMap() {
        let app = firstLaunch()
        verifyVisiblePage(app, name: "welcome")
        app.buttons["onboarding.continue"].tap()
        XCTAssertTrue(app.buttons["onboarding.back"].waitForExistence(timeout: 3))
        for need in ["free", "wheelchair", "baby", "sympathetic", "changing_places", "ostomy"] {
            let button = app.buttons["onboarding.need.\(need)"]
            XCTAssertTrue(waitUntilHittable(button), need)
            XCTAssertLessThanOrEqual(button.frame.maxY, app.buttons["onboarding.continue"].frame.minY, need)
        }
        verifyVisiblePage(app, name: "needs")
        // Going back to the welcome page and forward again preserves the draft.
        app.buttons["onboarding.need.free"].tap()
        app.buttons["onboarding.back"].tap()
        app.buttons["onboarding.continue"].tap()
        XCTAssertTrue(app.buttons["onboarding.need.free"].isSelected)
        app.buttons["onboarding.skip"].tap()
        verifyVisiblePage(app, name: "location")
        // The screen before the system prompt has one button, and it opens the prompt: no
        // skip, and no way back to the page that offers to go straight to the map.
        XCTAssertFalse(app.buttons["onboarding.skip"].exists)
        XCTAssertFalse(app.buttons["onboarding.back"].exists)
        app.buttons["onboarding.continue"].tap()
        answerLocationAlert(allow: false)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
        // A completed first launch must stay completed after the app is relaunched.
        app.terminate()
        app.launchEnvironment = [:]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
    }

    /// The steps go back with a swipe from the leading edge, as a pushed screen does (design review P17).
    @MainActor
    func testSwipeFromTheEdgeGoesBack() {
        let app = firstLaunch()
        app.buttons["onboarding.continue"].tap()
        XCTAssertTrue(app.buttons["onboarding.back"].waitForExistence(timeout: 3))
        let window = app.windows.firstMatch
        let edge = window.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        let middle = window.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        edge.press(forDuration: 0.05, thenDragTo: middle)
        // Back on the first page: its shortcut is there and the back button is not.
        XCTAssertTrue(app.buttons["onboarding.back"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["onboarding.skip"].exists)
        XCTAssertFalse(app.buttons["onboarding.need.free"].exists)
    }

    @MainActor
    func testShortcutOpensMapWithoutPermissionPrompt() {
        let app = firstLaunch()
        app.buttons["onboarding.skip"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.alerts.firstMatch.exists, app.alerts.firstMatch.debugDescription)
    }

    @MainActor
    func testDecliningLocationStillOpensMap() {
        let app = firstLaunch()
        app.buttons["onboarding.continue"].tap()
        app.buttons["onboarding.skip"].tap()
        app.buttons["onboarding.continue"].tap()
        answerLocationAlert(allow: false)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
    }

    @MainActor
    func testAllowingLocationOpensMap() {
        let app = firstLaunch()
        app.buttons["onboarding.continue"].tap()
        app.buttons["onboarding.skip"].tap()
        app.buttons["onboarding.continue"].tap()
        answerLocationAlert(allow: true)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
    }

    // MARK: - Returning users (design review V17)

    /// Someone updating from LooCation 2.x skips the first-launch onboarding and sees the
    /// rename notice once. The launch override puts the phone in the state a 2.x install is in.
    @MainActor
    func testReturningUserSeesRenameNoticeInsteadOfOnboarding() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.wayLoo()
        app.launchEnvironment["WAYLOO_UI_TEST_RETURNING_USER"] = "1"
        app.launch()
        let notice = app.buttons["rebrand.continue"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
        notice.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        // Seen once, never again.
        app.terminate()
        app.launchEnvironment = [:]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["rebrand.continue"].exists)
        XCTAssertFalse(app.buttons["onboarding.continue"].exists)
    }

    /// At the largest text size the rename notice scrolls and its button stays on screen, and
    /// the notice can be swiped away like any sheet (design review K6).
    @MainActor
    func testRenameNoticeAtLargestTextSizeKeepsButtonReachableAndDismissible() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication.wayLoo()
        app.launchEnvironment["WAYLOO_UI_TEST_RETURNING_USER"] = "1"
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launch()
        let notice = app.buttons["rebrand.continue"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30))
        XCTAssertTrue(notice.isHittable)
        XCTAssertTrue(app.windows.firstMatch.frame.contains(notice.frame))
        attachScreenshot(app, name: "AX-rename")
        // Swiping the sheet down counts as seen, and it does not come back. The pull starts on
        // the title, near the sheet's top edge, and goes down the screen as a person's thumb
        // would; `swipeDown` starts mid-screen and flicks too short a way to close a sheet.
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
            .press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5))
        app.terminate()
        app.launchEnvironment = [:]
        app.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.buttons["rebrand.continue"].exists)
    }

    /// A picked need asks for the My Needs consent before the next page.
    @MainActor
    private func agreeToNeedsConsent(_ app: XCUIApplication) {
        let agree = app.alerts.buttons["onboarding.consent.agree"].firstMatch
        XCTAssertTrue(agree.waitForExistence(timeout: 3))
        agree.tap()
    }
}
