import XCTest
final class AppUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        addUIInterruptionMonitor(withDescription: "System credential prompt") { alert in
            let later = alert.buttons["Not Now"]
            if later.exists { later.tap(); return true }
            return false
        }
    }
    private func login() -> XCUIApplication {
        let reset = expectation(description: "Reset disposable fixture state")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8894/__reset")!) { _, _, _ in reset.fulfill() }.resume()
        wait(for: [reset], timeout: 5)
        let app = XCUIApplication(); app.launchArguments = ["--fixture-server", "http://127.0.0.1:8894", "--fixture-session"]; app.launch()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 15))
        let notNow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Not Now"].firstMatch
        if notNow.waitForExistence(timeout: 3) { notNow.press() }
        if app.buttons["Allow photo access"].firstMatch.waitForExistence(timeout: 2) {
            app.buttons["Allow photo access"].firstMatch.press()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"].firstMatch
            if allow.waitForExistence(timeout: 5) { allow.press() }
        }
        return app
    }
    func testAllFiveTabsUseNativeNavigationAndReachTheirScreens() {
        let app = login()
        for label in ["Library", "Browse", "Search", "People & Pets", "Settings"] {
            let tab = app.buttons[label].firstMatch; XCTAssertTrue(tab.exists, label); tab.press()
        }
        XCTAssertTrue(app.buttons["Account"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Account"].firstMatch.press()
        XCTAssertTrue(app.staticTexts["Email, native@test.imadeo"].waitForExistence(timeout: 5))
        app.buttons["Library"].firstMatch.press()
        app.buttons["Settings"].firstMatch.press()
        XCTAssertTrue(app.navigationBars["Account"].exists, "Settings navigation survives a tab switch")
        app.buttons["Browse"].firstMatch.press()
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Native photo 0.png"].firstMatch.press()
        XCTAssertTrue(app.buttons["Photo actions"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Photo actions"].firstMatch.press(); app.buttons["Add to Favorites"].firstMatch.press()
        XCTAssertTrue(app.buttons["Close"].firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.lifetime = .keepAlways; add(attachment)
    }
    func testNativeSinglePhotoBackupStreamsToServerAndReportsSuccess() {
        let app = login()
        app.buttons["Library"].firstMatch.press()
        let cell = app.collectionViews.cells.firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15)); cell.press()
        let actions = app.buttons["Photo actions"].firstMatch
        XCTAssertTrue(actions.waitForExistence(timeout: 5)); actions.press()
        app.buttons["Back up now"].firstMatch.press()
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
        app.buttons["Library"].firstMatch.press()
        let photo = app.collectionViews.cells.firstMatch; XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.press()
        app.buttons["Photo actions"].firstMatch.press(); app.buttons["Back up now"].firstMatch.press()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Test server is out of storage")).firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["1 items backed up."].exists)
    }

    func testPageAppearanceSnapshots() {
        XCUIDevice.shared.orientation = .portrait
        let app = login()
        for title in ["Library", "Browse", "People & Pets", "Search", "Settings"] {
            app.buttons[title].firstMatch.press()
            if title == "Browse" { XCTAssertTrue(app.buttons["browse-Photos"].waitForExistence(timeout: 5)) }
            if title == "People & Pets" { XCTAssertTrue(app.staticTexts["Native person"].waitForExistence(timeout: 10)) }
            if title == "Settings" { XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5)) }
            let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = title + " light"; attachment.lifetime = .keepAlways; add(attachment)
        }
    }
    func testTimelineUsesFloatingDateBadge() {
        let app = login()
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.cells.firstMatch.waitForExistence(timeout: 10))
        let badge = app.buttons["timeline-date-badge"].firstMatch
        XCTAssertFalse(badge.exists, "The initial grid must not have date headings or an overlaid badge")
        grid.swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Floating Library date badge"; proof.lifetime = .keepAlways; add(proof)
        app.buttons["Select photos"].firstMatch.press()
        badge.press()
        XCTAssertTrue(app.buttons["Back up"].firstMatch.isEnabled)
        app.buttons["Done selecting"].firstMatch.press()
        app.buttons["Browse"].firstMatch.press()
        let serverGrid = app.scrollViews["server-photo-grid"]
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(badge.exists)
        serverGrid.swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        app.buttons["Select photos"].firstMatch.press()
        XCTAssertTrue(badge.exists)
        let serverProof = XCTAttachment(screenshot: app.screenshot()); serverProof.name = "Floating server date badge with selection"; serverProof.lifetime = .keepAlways; add(serverProof)
    }
    func testLibraryHasVisiblePhotoSelection() {
        let app = login()
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.cells.firstMatch.waitForExistence(timeout: 10))
        let select = app.buttons["Select photos"].firstMatch
        XCTAssertTrue(select.isHittable, "Selection must be visible without opening the options menu")
        select.press()
        let done = app.buttons["Done selecting"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Back up"].firstMatch.isEnabled)
        grid.cells.element(boundBy: 0).press()
        XCTAssertEqual(grid.cells.element(boundBy: 0).value as? String, "Selected")
        XCTAssertTrue(app.buttons["Back up"].firstMatch.isEnabled)
        grid.cells.element(boundBy: 1).press()
        XCTAssertTrue(app.staticTexts["2 selected"].exists)
        XCTAssertFalse(app.buttons["Photo actions"].exists, "Selecting must not open the viewer")
        grid.cells.element(boundBy: 0).press()
        XCTAssertNotEqual(grid.cells.element(boundBy: 0).value as? String, "Selected")
        done.press()
        XCTAssertTrue(select.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["1 selected"].exists)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Visible Library Select control"; proof.lifetime = .keepAlways; add(proof)
    }
    func testPhotosStyleLocalAndServerViewer() {
        XCUIDevice.shared.orientation = .portrait
        let app = login()
        for local in [true, false] {
            if local { app.collectionViews["device-library-grid"].cells.firstMatch.press() }
            else { app.buttons["Browse"].firstMatch.press(); app.buttons["Native photo 0.png"].firstMatch.press() }
            let close = app.buttons["Close"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            let more = app.buttons["Photo actions"].firstMatch
            let share = app.buttons["Share original"].firstMatch
            let details = app.buttons["Details"].firstMatch
            let remove = app.buttons[local ? "Remove from this phone" : "Move to Trash"].firstMatch
            XCTAssertTrue(more.exists); XCTAssertTrue(share.exists); XCTAssertTrue(details.exists); XCTAssertTrue(remove.exists)
            XCTAssertLessThan(close.frame.maxX, more.frame.minX)
            XCTAssertEqual(close.frame.midY, more.frame.midY, accuracy: 4)
            XCTAssertGreaterThan(share.frame.minY, close.frame.maxY + 150)
            XCTAssertEqual(share.frame.midY, details.frame.midY, accuracy: 4)
            XCTAssertEqual(share.frame.midY, remove.frame.midY, accuracy: 4)
            XCTAssertLessThan(share.frame.maxX, details.frame.minX)
            XCTAssertLessThan(details.frame.maxX, remove.frame.minX)
            if !local { let image = app.images["viewer-image"]; XCTAssertTrue(image.waitForExistence(timeout: 10)); XCTAssertGreaterThan(image.frame.height, 150); XCTAssertGreaterThan(image.frame.width, 150); print("SERVER_IMAGE_BOUNDS", image.frame); let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Server before chrome animation"; proof.lifetime = .keepAlways; add(proof) }
            let canvas = app.otherElements["photo-viewer-canvas"]
            XCTAssertTrue(canvas.exists)
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: close)], timeout: 3), .completed)
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: close)], timeout: 3), .completed)
            if !local {
                details.press()
                XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
                app.buttons["Done"].press()
                XCTAssertTrue(more.waitForExistence(timeout: 5))
            }
            let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = local ? "Local Photos-style viewer" : "Server Photos-style viewer"; attachment.lifetime = .keepAlways; add(attachment)
            more.press()
            XCTAssertTrue(app.buttons[local ? "Back up now" : "Add to Favorites"].firstMatch.waitForExistence(timeout: 5))
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            close.press()
        }
    }
    func testRestoredSectionControlsAndViewerGeometry() {
        let app = login()
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.waitForExistence(timeout: 10))
        let header = app.otherElements["library-page-header"]
        XCTAssertTrue(header.exists)
        XCTAssertEqual(grid.frame.minX, header.frame.minX, accuracy: 2)
        XCTAssertEqual(grid.frame.maxX, header.frame.maxX, accuracy: 2)
        XCTAssertGreaterThanOrEqual(grid.frame.minY, header.frame.maxY - 1)
        let libraryTab = app.buttons["Library"].firstMatch.frame
        if libraryTab.minX > app.frame.width * 0.75 { XCTAssertGreaterThan(header.frame.maxX, libraryTab.minX - 40, "UIKit owns one safe-area inset; the page must reach the system rail") }
        app.buttons["Browse"].firstMatch.press()
        for name in ["Photos", "Folders", "Albums", "Places", "Sharing"] { XCTAssertTrue(app.buttons["browse-" + name].waitForExistence(timeout: 5), name) }
        app.buttons["browse-Folders"].press()
        XCTAssertTrue(app.staticTexts["Native folder"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["browse-Albums"].press()
        XCTAssertTrue(app.staticTexts["Native album"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["browse-Photos"].press()
        app.buttons["Native photo 0.png"].firstMatch.press()
        let strip = app.scrollViews["photo-viewer-filmstrip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 10))
        // UIKit includes the home-indicator inset in the scroll view accessibility frame.
        let canvas = app.otherElements["photo-viewer-canvas"]
        XCTAssertTrue(canvas.exists)
        XCTAssertLessThan(strip.frame.height, canvas.frame.height * 0.3)
        XCTAssertLessThanOrEqual(strip.frame.maxY, canvas.frame.maxY + 1)
        XCTAssertGreaterThan(strip.frame.minY, canvas.frame.midY)
        XCTAssertTrue(app.buttons["Share original"].exists)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.lifetime = .keepAlways; add(attachment)
    }

}

private extension XCUIElement {
    func press() {
        // Hit the visible control center consistently on both the Duo rail and phone tabs.
        coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }
}
