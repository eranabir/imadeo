import XCTest
final class NativeLibraryUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }
    private func launch(_ args: [String] = []) -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = ["--ui-testing"] + args
        app.terminate()
        app.resetAuthorizationStatus(for: .photos)
        addUIInterruptionMonitor(withDescription: "Photo access") { alert in
            if alert.buttons["Allow Full Access"].firstMatch.exists { alert.buttons["Allow Full Access"].firstMatch.tap(); return true }
            return false
        }
        app.launch()
        if app.buttons["Allow photo access"].waitForExistence(timeout: 2) {
            app.buttons["Allow photo access"].tap()
            let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
            let allow = system.buttons["Allow Full Access"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.tap() }
        }
        return app
    }
    func testNativeGridOpensPhotoAndShowsOfflineBackupFailure() throws {
        let app = launch(["--backup-offline"])
        let cell = app.collectionViews.cells.firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15))
        cell.tap()
        XCTAssertTrue(app.buttons["Photo actions"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Photo actions"].firstMatch.tap(); app.buttons["Back up now"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Could not reach your server. Your photos remain on this phone."].waitForExistence(timeout: 10))
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.lifetime = .keepAlways; add(attachment)
    }
    func testCellularHoldRemainsVisibleInsideViewer() throws {
        let app = launch(["--backup-held"])
        XCTAssertTrue(app.collectionViews.cells.firstMatch.waitForExistence(timeout: 15))
        app.collectionViews.cells.firstMatch.tap(); app.buttons["Photo actions"].firstMatch.tap(); app.buttons["Back up now"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "waiting for an allowed network")).firstMatch.waitForExistence(timeout: 10))
    }
}
