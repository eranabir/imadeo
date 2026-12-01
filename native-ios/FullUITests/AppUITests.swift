import XCTest
final class AppUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    private func login() -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = ["--fixture-server", "http://127.0.0.1:8894"]; app.launch()
        let email = app.textFields["Email"]; XCTAssertTrue(email.waitForExistence(timeout: 15)); email.tap(); email.typeText("native@test.imadeo")
        let password = app.secureTextFields["Password"]; password.tap(); password.typeText("test-only-password")
        app.buttons["Sign in"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 15))
        if app.buttons["Allow photo access"].firstMatch.waitForExistence(timeout: 2) {
            app.buttons["Allow photo access"].firstMatch.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        return app
    }
    func testAllFiveTabsUseNativeNavigationAndReachTheirScreens() {
        let app = login()
        for label in ["Library", "Browse", "Search", "People & Pets", "Settings"] {
            let tab = app.buttons[label].firstMatch; XCTAssertTrue(tab.exists, label); tab.tap()
        }
        XCTAssertTrue(app.buttons["Account"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Account"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Email, native@test.imadeo"].waitForExistence(timeout: 5))
        app.buttons["Library"].firstMatch.tap()
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Account"].exists, "Settings navigation survives a tab switch")
        app.buttons["Browse"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Native photo 0.png"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Photo actions"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Photo actions"].firstMatch.tap(); app.buttons["Add to Favorites"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Close"].firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.lifetime = .keepAlways; add(attachment)
    }
    func testNativeSinglePhotoBackupStreamsToServerAndReportsSuccess() {
        let app = login()
        app.buttons["Library"].firstMatch.tap()
        let cell = app.collectionViews.cells.firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15)); cell.tap()
        let actions = app.buttons["Photo actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5)); actions.tap()
        app.buttons["Back up now"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 items backed up."].waitForExistence(timeout: 30))
    }
    func testSavedSessionOpensLocalLibraryWhileServerIsOffline() {
        let app = login(); app.terminate()
        app.launchArguments = ["--fixture-server", "http://127.0.0.1:8895", "--keep-fixture-session"]
        app.launch()
        XCTAssertTrue(app.buttons["Library"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.collectionViews.cells.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Opening Imadeo…"].exists)
    }

    func testUploadFailureIsVisibleAboveTheLocalViewer() {
        let app = login()
        let ready = expectation(description: "Configure test upload rejection")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8894/__fail-upload")!) { _, _, _ in ready.fulfill() }.resume()
        wait(for: [ready], timeout: 5)
        app.buttons["Library"].firstMatch.tap()
        let photo = app.collectionViews.cells.firstMatch; XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.tap()
        app.buttons["Photo actions"].firstMatch.tap(); app.buttons["Back up now"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Test server is out of storage")).firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["1 items backed up."].exists)
    }

}
