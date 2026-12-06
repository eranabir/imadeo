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
        XCTAssertTrue(app.staticTexts["native@test.imadeo"].firstMatch.waitForExistence(timeout: 5))
        app.buttons["Library"].firstMatch.press()
        app.buttons["Settings"].firstMatch.press()
        XCTAssertTrue(app.staticTexts["Account"].firstMatch.exists, "Settings navigation survives a tab switch")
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
        let cell = app.collectionViews["device-library-grid"].cells.matching(NSPredicate(format: "label != %@ AND value == %@", "video.mp4", "Not backed up")).firstMatch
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
    private func fixture(_ path: String) {
        let ready = expectation(description: path)
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8894/" + path)!) { _, _, _ in ready.fulfill() }.resume()
        wait(for: [ready], timeout: 5)
    }
    func testSelectedPhotosBackUpOnlyTheSelection() {
        let app = login()
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.cells.element(boundBy: 1).waitForExistence(timeout: 10))
        grid.cells.element(boundBy: 0).press(forDuration: 0.7)
        grid.cells.element(boundBy: 1).press()
        XCTAssertTrue(app.staticTexts["2 selected"].exists)
        app.buttons["Back up"].firstMatch.press()
        XCTAssertTrue(app.staticTexts["2 items backed up."].waitForExistence(timeout: 30))
        let uploaded = expectation(description: "Exactly the two selected assets were sent")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8894/__uploaded")!) { data, _, _ in
            let ids = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String] }
            XCTAssertEqual(ids?.count, 2); uploaded.fulfill()
        }.resume()
        wait(for: [uploaded], timeout: 5)
    }
    func testVideoKeepsExitControlAfterHiddenPhoto() {
        let app = login()
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.cells["video.mp4"].waitForExistence(timeout: 10))
        grid.cells["video.mp4"].firstMatch.press()
        let canvas = app.otherElements["photo-viewer-canvas"]
        XCTAssertTrue(canvas.waitForExistence(timeout: 5))
        let close = app.buttons["Close"].firstMatch
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: close)], timeout: 3), .completed)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(close.isHittable)
        verifyVideoControls(app)
        let expand = app.buttons["Full-screen video"].firstMatch
        XCTAssertTrue(expand.waitForExistence(timeout: 5)); expand.press()
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 2) { done.press() } else { app.buttons["Close"].firstMatch.press() }
        XCTAssertTrue(app.buttons["Photo actions"].firstMatch.waitForExistence(timeout: 5))
        close.press()
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        fixture("__video")
        app.buttons["Browse"].firstMatch.press()
        XCTAssertTrue(app.buttons["Native video.mp4"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Native video.mp4"].firstMatch.press()
        let video = app.images["inline-video-surface"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        verifyVideoControls(app)
        video.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: close)], timeout: 3), .completed)
        video.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: close)], timeout: 3), .completed)
        close.press()
        XCTAssertTrue(app.buttons["Browse"].firstMatch.waitForExistence(timeout: 5))
    }
    private func verifyVideoControls(_ app: XCUIApplication) {
        let backward = app.buttons["Skip backward 10 seconds"].firstMatch
        let forward = app.buttons["Skip forward 10 seconds"].firstMatch
        XCTAssertTrue(backward.waitForExistence(timeout: 5)); XCTAssertTrue(forward.isHittable)
        let share = app.buttons["Share original"].firstMatch
        XCTAssertTrue(share.exists)
        XCTAssertLessThan(backward.frame.maxY, share.frame.minY)
        XCTAssertLessThan(forward.frame.maxY, share.frame.minY)
        forward.press(); backward.press()
        let route = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "AirPlay video")).firstMatch
        XCTAssertTrue(route.exists)
    }
    private func verifyFullHeightPortrait(_ app: XCUIApplication) {
        let photo = app.images["viewer-image"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertGreaterThan(photo.frame.height, app.frame.height * 0.94)
        XCTAssertEqual(photo.frame.midY, app.frame.midY, accuracy: 3)
        let before = photo.frame, close = app.buttons["Close"].firstMatch
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: close)], timeout: 3), .completed)
        XCTAssertEqual(photo.frame.minY, before.minY, accuracy: 1)
        XCTAssertEqual(photo.frame.height, before.height, accuracy: 1)
        photo.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: close)], timeout: 3), .completed)
        XCTAssertEqual(photo.frame.minY, before.minY, accuracy: 1)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Full-height portrait with overlaid controls"; proof.lifetime = .keepAlways; add(proof)
        close.press()
    }
    func testLocalPortraitViewerUsesFullHeight() {
        let app = login()
        let portrait = app.collectionViews["device-library-grid"].cells.matching(NSPredicate(format: "label == %@", "portrait.png")).firstMatch
        XCTAssertTrue(portrait.waitForExistence(timeout: 10)); portrait.press()
        verifyFullHeightPortrait(app)
    }
    func testPortraitViewerUsesFullHeightAndKeepsPhotoStill() {
        let app = login(); app.buttons["Browse"].firstMatch.press()
        let tall = app.buttons["media-native-1"]
        XCTAssertTrue(tall.waitForExistence(timeout: 10)); tall.press()
        verifyFullHeightPortrait(app)
    }
    func testLibraryBackupAndOptionsUseTheRightActionBar() {
        let app = login()
        let backup = app.buttons["Back up"].firstMatch, options = app.buttons["Library options"].firstMatch
        XCTAssertTrue(backup.waitForExistence(timeout: 10)); XCTAssertTrue(options.exists)
        XCTAssertGreaterThan(backup.frame.minX, app.frame.maxX * 0.8)
        XCTAssertGreaterThan(options.frame.minX, app.frame.maxX * 0.8)
        let before = options.frame
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.cells.firstMatch.waitForExistence(timeout: 10))
        grid.cells.firstMatch.press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["Done selecting"].waitForExistence(timeout: 5))
        XCTAssertEqual(options.frame.minX, before.minX, accuracy: 1)
        XCTAssertEqual(grid.cells.firstMatch.value as? String, "Selected")
        XCTAssertTrue(backup.isEnabled)
        app.buttons["Done selecting"].press()
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Library backup and options in the right-side action bar"; proof.lifetime = .keepAlways; add(proof)
        options.press(); XCTAssertTrue(app.buttons["Date"].waitForExistence(timeout: 5))
    }
    func testBrowseOptionsStayInRightRailWithRoomForSectionTabs() {
        let app = login(); app.buttons["Browse"].firstMatch.press()
        let photo = app.buttons["media-native-0"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        let options = app.buttons["Photo options"].firstMatch
        XCTAssertGreaterThan(options.frame.minX, app.frame.maxX * 0.8, "Options belong in the right-side action bar")
        let before = options.frame
        photo.press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(options.frame.minX, before.minX, accuracy: 1)
        XCTAssertEqual(options.frame.minY, before.minY, accuracy: 1)
        app.buttons["Done"].firstMatch.press()
        let tabs = ["Photos", "Folders", "Albums", "Places", "Sharing"].map { app.buttons["browse-" + $0] }
        for i in 1..<tabs.count { XCTAssertGreaterThanOrEqual(tabs[i].frame.midX - tabs[i-1].frame.midX, 60) }
        app.buttons["browse-Folders"].press()
        let folderOptions = app.buttons["Options"].firstMatch
        XCTAssertTrue(folderOptions.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(folderOptions.frame.minX, app.frame.maxX * 0.8)
        XCTAssertFalse(app.buttons["Folder and album options"].exists)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Right-side menu and spacious section tabs"; proof.lifetime = .keepAlways; add(proof)
        folderOptions.press(); XCTAssertTrue(app.buttons["Folders and albums"].waitForExistence(timeout: 5))
    }
    func testMixedAspectPhotosRemainSelectableAcrossTheirTiles() {
        let app = login(); app.buttons["Browse"].firstMatch.press()
        let wide = app.buttons["media-native-0"], tall = app.buttons["media-native-1"]
        XCTAssertTrue(wide.waitForExistence(timeout: 10)); XCTAssertTrue(tall.exists)
        let options = app.buttons["Photo options"].firstMatch
        XCTAssertLessThanOrEqual(options.frame.maxX, app.scrollViews["server-photo-grid"].frame.maxX + 1, "Options must stay in the page header, outside the system rail")
        XCTAssertLessThan(options.frame.maxY, wide.frame.minY)
        let menuFrame = options.frame
        wide.press(forDuration: 0.7)
        wide.tap()
        XCTAssertEqual(options.frame.maxX, menuFrame.maxX, accuracy: 1)
        XCTAssertEqual(options.frame.minY, menuFrame.minY, accuracy: 1)
        for photo in [wide, tall] {
            XCTAssertEqual(photo.value as? String, "Not selected")
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
            XCTAssertEqual(photo.value as? String, "Selected")
        }
        XCTAssertFalse(app.buttons["Photo actions"].exists, "Selection actions must not add a second ellipsis in the system rail")
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Landscape and portrait tiles selected within their square bounds"; proof.lifetime = .keepAlways; add(proof)
        wide.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertEqual(wide.value as? String, "Not selected"); XCTAssertEqual(tall.value as? String, "Selected")
        tall.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(tall.value as? String, "Not selected")
        XCTAssertFalse(app.buttons["Close"].exists, "Selection must not open the viewer")
        wide.tap(); options.press()
        XCTAssertTrue(app.buttons["Photo actions"].waitForExistence(timeout: 5))
    }
    func testServerHasVisibleEditActionAndCanBeSaved() {
        let app = login(); app.buttons["Settings"].firstMatch.press()
        let manage = app.buttons["Manage servers"].firstMatch
        for _ in 0..<5 { if manage.isHittable { break }; app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(manage.isHittable); manage.press()
        let edit = app.buttons["Edit Native test server"]
        XCTAssertTrue(edit.waitForExistence(timeout: 5)); edit.press()
        let name = app.textFields["Server name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["Public HTTPS address"].exists); XCTAssertTrue(app.textFields["Local address"].exists)
        name.tap(); name.typeText(" updated")
        let expectedName = name.value as? String ?? ""
        app.buttons["Check and save"].press()
        XCTAssertTrue(app.buttons["Edit " + expectedName].waitForExistence(timeout: 10))
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Visible server edit control"; proof.lifetime = .keepAlways; add(proof)
    }
    func testSubjectsPutSearchBelowFiltersWithoutCreation() {
        let app = login(); app.buttons["People & Pets"].firstMatch.press()
        XCTAssertTrue(app.textFields["Search"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Create"].exists)
        XCTAssertGreaterThan(app.textFields["Search"].frame.minY, app.buttons["browse-All"].frame.minY)
    }
    func testFoldersAndAlbumsShowMediaWithUniformCards() {
        let app = login(); app.buttons["Browse"].firstMatch.press(); app.buttons["browse-Folders"].press()
        XCTAssertFalse(app.buttons["Folder and album options"].exists, "Folder page must have one combined options button")
        app.buttons["Options"].firstMatch.press()
        XCTAssertTrue(app.buttons["Folders and albums"].waitForExistence(timeout: 5))
        app.buttons["Folders and albums"].press()
        XCTAssertTrue(app.buttons["Select folders and albums"].waitForExistence(timeout: 5))
        let menu = XCTAttachment(screenshot: app.screenshot()); menu.name = "Single options menu with original sorting groups"; menu.lifetime = .keepAlways; add(menu)
        app.buttons["Show as list"].firstMatch.press()
        XCTAssertEqual(app.buttons["container-folder:folder-a"].frame.height, 72, accuracy: 1)
        app.buttons["Options"].firstMatch.press(); app.buttons["Folders and albums"].press(); app.buttons["Show as grid"].firstMatch.press()
        let first = app.buttons["container-folder:folder-a"]
        let second = app.buttons["container-folder:folder-b"]
        XCTAssertTrue(first.waitForExistence(timeout: 10)); XCTAssertTrue(second.exists)
        XCTAssertEqual(first.frame.height, second.frame.height, accuracy: 1)
        XCTAssertEqual(first.frame.width, second.frame.width, accuracy: 1)
        XCTAssertGreaterThanOrEqual(app.buttons["Archived"].frame.height, 44)
        let cards = XCTAttachment(screenshot: app.screenshot()); cards.name = "Uniform folder covers and compact shortcuts"; cards.lifetime = .keepAlways; add(cards)
        first.press()
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10), "Folder photos must appear directly on opening the folder")
        XCTAssertFalse(app.buttons["Photos in this folder"].exists); XCTAssertFalse(app.buttons["Manage folder"].exists)
        let media = XCTAttachment(screenshot: app.screenshot()); media.name = "Photos directly inside folder"; media.lifetime = .keepAlways; add(media)
        let railBack = app.buttons["BackButton"].firstMatch
        if railBack.exists { railBack.press() } else { app.navigationBars.buttons.firstMatch.press() }
        app.buttons["browse-Albums"].press()
        let album = app.buttons["container-album:album-a"]
        XCTAssertTrue(album.waitForExistence(timeout: 10))
        XCTAssertEqual(album.frame.height, app.buttons["container-album:album-b"].frame.height, accuracy: 1)
        album.press()
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Photo options"].firstMatch.press()
        XCTAssertTrue(app.buttons["Show as list"].firstMatch.waitForExistence(timeout: 5)); app.buttons["Show as list"].firstMatch.press()
        let row = app.buttons["Native photo 0.png"].firstMatch
        XCTAssertLessThanOrEqual(row.frame.height, 60)
        let list = XCTAttachment(screenshot: app.screenshot()); list.name = "Compact photo rows with bounded thumbnails"; list.lifetime = .keepAlways; add(list)
        app.buttons["Photo options"].firstMatch.press(); app.buttons["Show as grid"].firstMatch.press()
    }
    func testSettingsAndAccountUseSharedSectionCards() {
        let app = login(); app.buttons["Settings"].firstMatch.press()
        let overview = app.otherElements["settings-card-Account & library"]
        let backup = app.otherElements["settings-card-Backup"]
        XCTAssertTrue(overview.waitForExistence(timeout: 5)); XCTAssertTrue(backup.exists)
        XCTAssertEqual(overview.frame.minX, backup.frame.minX, accuracy: 1)
        XCTAssertEqual(overview.frame.width, backup.frame.width, accuracy: 1)
        XCTAssertEqual(backup.frame.minY - overview.frame.maxY, 16, accuracy: 2)
        let settings = XCTAttachment(screenshot: app.screenshot()); settings.name = "Triplogy-style Imadeo Settings"; settings.lifetime = .keepAlways; add(settings)
        app.buttons["Account"].firstMatch.press()
        XCTAssertTrue(app.otherElements["settings-card-Profile"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Change password"].exists)
        XCTAssertTrue(app.buttons["Sign out"].exists); XCTAssertTrue(app.buttons["Delete account"].exists)
        let account = XCTAttachment(screenshot: app.screenshot()); account.name = "Triplogy-style Imadeo Account"; account.lifetime = .keepAlways; add(account)
        app.buttons["Change password"].press()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 5)); app.buttons["Cancel"].press()
    }
    func testLibraryRowsRemainPackedAcrossDates() {
        let app = login()
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.cells.element(boundBy: 5).waitForExistence(timeout: 10))
        let first = grid.cells.element(boundBy: 0).frame
        let columns = Int(round(grid.frame.width / first.width))
        for index in 1..<min(columns, 5) { XCTAssertEqual(grid.cells.element(boundBy: index).frame.minY, first.minY, accuracy: 1, "A new date must not start a short row") }
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Packed continuous Library grid"; proof.lifetime = .keepAlways; add(proof)
    }
    func testFilmstripScrollsWithoutSnappingBackOnSelection() {
        let app = login(); app.buttons["Browse"].firstMatch.press()
        app.buttons["Native photo 0.png"].firstMatch.press()
        let strip = app.collectionViews["photo-viewer-filmstrip"]
        XCTAssertTrue(strip.waitForExistence(timeout: 5))
        strip.swipeLeft()
        guard let target = strip.cells.allElementsBoundByIndex.first(where: { $0.isHittable && strip.frame.contains($0.frame) && $0.label != "Photo 1" }) else { XCTFail("Scrubbing should reveal later photos"); return }
        let label = target.label
        target.press()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Current photo"), object: strip.cells[label])], timeout: 5), .completed)
        XCTAssertTrue(app.images["viewer-image"].waitForExistence(timeout: 10))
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
        grid.cells.firstMatch.press(forDuration: 0.7)
        badge.press()
        XCTAssertTrue(app.buttons["Back up"].firstMatch.isEnabled)
        app.buttons["Done selecting"].firstMatch.press()
        app.buttons["Browse"].firstMatch.press()
        let serverGrid = app.scrollViews["server-photo-grid"]
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(badge.exists)
        serverGrid.swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "media-")).firstMatch.press(forDuration: 0.7)
        XCTAssertTrue(badge.exists)
        let serverProof = XCTAttachment(screenshot: app.screenshot()); serverProof.name = "Floating server date badge with selection"; serverProof.lifetime = .keepAlways; add(serverProof)
    }
    func testLibrarySelectsByHoldingWithoutExtraControls() {
        let app = login()
        let grid = app.collectionViews["device-library-grid"]
        XCTAssertTrue(grid.cells.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Select photos"].exists)
        grid.cells.firstMatch.press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["Done selecting"].waitForExistence(timeout: 5))
        XCTAssertEqual(grid.cells.firstMatch.value as? String, "Selected")
        grid.cells.element(boundBy: 1).press()
        XCTAssertTrue(app.staticTexts["2 selected"].exists)
        app.buttons["Done selecting"].press()
        app.buttons["Library options"].press()
        XCTAssertFalse(app.buttons["Show as list"].exists)
        XCTAssertFalse(app.buttons["Select photos"].exists)
    }
    func testPhotosStyleLocalAndServerViewer() {
        XCUIDevice.shared.orientation = .portrait
        let app = login()
        for local in [true, false] {
            if local { app.collectionViews["device-library-grid"].cells.matching(NSPredicate(format: "label != %@", "video.mp4")).firstMatch.press() }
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
            if !local { let image = app.images["viewer-image"]; XCTAssertTrue(image.waitForExistence(timeout: 10)); XCTAssertGreaterThan(image.frame.height, 50); XCTAssertGreaterThan(image.frame.width, 150); XCTAssertGreaterThan(image.frame.midY, app.frame.midY); XCTAssertLessThanOrEqual(image.frame.maxY, share.frame.minY); print("SERVER_IMAGE_BOUNDS", image.frame); let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Server before chrome animation"; proof.lifetime = .keepAlways; add(proof) }
            let canvas = app.otherElements["photo-viewer-canvas"]
            XCTAssertTrue(canvas.exists)
            let originalImage = app.images["viewer-image"].frame
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: close)], timeout: 3), .completed)
            XCTAssertEqual(app.images["viewer-image"].frame.minY, originalImage.minY, accuracy: 1)
            XCTAssertEqual(app.images["viewer-image"].frame.height, originalImage.height, accuracy: 1)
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
        let strip = app.collectionViews["photo-viewer-filmstrip"]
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
