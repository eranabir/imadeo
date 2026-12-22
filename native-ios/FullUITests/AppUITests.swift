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
    private func openServerPhotoLibrary(_ app: XCUIApplication) {
        app.buttons["Browse"].firstMatch.tap()
        let devices = app.buttons["browse-Devices"]
        XCTAssertTrue(devices.waitForExistence(timeout: 5)); devices.tap()
        let device = app.staticTexts["Native device"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 5)); device.tap()
    }
    func testUnifiedSearchHasNoModeTabsAndOpensMatchingItems() {
        let app = login()
        let libraryTitle = app.staticTexts["Library"].firstMatch.frame
        app.buttons["Search"].firstMatch.press()
        let title = app.otherElements["search-page-header"].staticTexts["Search"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.frame.minX, libraryTitle.minX, accuracy: 2)
        XCTAssertEqual(title.frame.minY, libraryTitle.minY, accuracy: 2)
        XCTAssertEqual(title.frame.height, libraryTitle.height, accuracy: 2)
        XCTAssertFalse(app.buttons["browse-Smart"].exists); XCTAssertFalse(app.buttons["browse-Files"].exists)
        let field = app.searchFields["Search everything"].firstMatch
        XCTAssertTrue(field.exists); field.tap(); field.typeText("Native")
        if app.keyboards.buttons["Search"].exists { app.keyboards.buttons["Search"].press() }
        let folder = app.buttons["search-folder:folder-a"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["search-album:album-a"].exists)
        folder.press()
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10))
        let back = app.buttons["BackButton"].firstMatch
        if back.exists { back.press() } else { app.navigationBars.buttons.firstMatch.press() }
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        app.buttons["Clear text"].firstMatch.press()
        field.tap(); field.typeText("Tel Aviv")
        if app.keyboards.buttons["Search"].exists { app.keyboards.buttons["Search"].press() }
        XCTAssertTrue(app.buttons["search-place:Israel||Tel Aviv"].firstMatch.waitForExistence(timeout: 10))
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "One search across the app"; proof.lifetime = .keepAlways; add(proof)
    }
    func testSearchKeyboardHasNativeCancelAndDragDismissal() {
        let app = login()
        app.buttons["Search"].firstMatch.press()
        let field = app.searchFields["Search everything"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.tap(); field.typeText("Native")
        let folder = app.buttons["search-folder:folder-a"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        XCTAssertTrue(app.keyboards.firstMatch.exists)
        XCTAssertFalse(app.buttons["Done"].exists)
        let cancel = app.buttons["Close"].firstMatch
        XCTAssertTrue(cancel.exists, app.debugDescription)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Native search Cancel beside the field"; proof.lifetime = .keepAlways; add(proof)
        cancel.press()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Native")
        XCTAssertTrue(folder.exists)
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        let start = app.scrollViews["search-results"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Native")
        XCTAssertTrue(folder.exists)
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
        openServerPhotoLibrary(app)
        XCTAssertTrue(app.buttons["Native photo 0.png"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Native photo 0.png"].firstMatch.press()
        XCTAssertTrue(app.buttons["Add to Favorites"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Add to Favorites"].firstMatch.press()
        XCTAssertTrue(app.buttons["Close"].firstMatch.exists)
        let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.lifetime = .keepAlways; add(attachment)
    }
    func testNativeSinglePhotoBackupStreamsToServerAndReportsSuccess() {
        let app = login()
        app.buttons["Library"].firstMatch.press()
        let cell = app.collectionViews["device-library-grid"].cells.matching(NSPredicate(format: "label != %@ AND value == %@", "video.mp4", "Not backed up")).firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15)); cell.press()
        let backup = app.buttons["Back up now"].firstMatch
        XCTAssertTrue(backup.waitForExistence(timeout: 5)); backup.press()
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
        app.buttons["Back up now"].firstMatch.press()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Test server is out of storage")).firstMatch.waitForExistence(timeout: 30))
        XCTAssertFalse(app.staticTexts["1 items backed up."].exists)
    }

    func testPageAppearanceSnapshots() {
        XCUIDevice.shared.orientation = .portrait
        let app = login()
        for title in ["Library", "Browse", "People & Pets", "Search", "Settings"] {
            app.buttons[title].firstMatch.press()
            if title == "Browse" { XCTAssertTrue(app.buttons["browse-Folders"].waitForExistence(timeout: 5)) }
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
        let selectionProof = XCTAttachment(screenshot: app.screenshot()); selectionProof.name = "Selected and unselected Library media badges"; selectionProof.lifetime = .keepAlways; add(selectionProof)
        app.buttons["Back up"].firstMatch.press()
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Backup"].exists)
        let completed = grid.cells.matching(NSPredicate(format: "value == %@", "Backed up"))
        let finished = expectation(for: NSPredicate(format: "count >= 2"), evaluatedWith: completed)
        wait(for: [finished], timeout: 30)
        let backupProof = XCTAttachment(screenshot: app.screenshot()); backupProof.name = "White per-photo backup badges"; backupProof.lifetime = .keepAlways; add(backupProof)
        let uploaded = expectation(description: "Exactly the two selected assets were sent")
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8894/__uploaded")!) { data, _, _ in
            let ids = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String] }
            XCTAssertEqual(ids?.count, 2); uploaded.fulfill()
        }.resume()
        wait(for: [uploaded], timeout: 5)
    }
    func testSelectedPhotoMenuExecutesFavoritesAndDestinationActions() {
        let app = login()
        openServerPhotoLibrary(app)
        let baseline = fixtureEvents().count
        func openActions() {
            let photo = app.buttons["media-native-0"]
            XCTAssertTrue(photo.waitForExistence(timeout: 10))
            photo.press(forDuration: 0.7)
            XCTAssertTrue(app.buttons["Photo actions"].waitForExistence(timeout: 5))
            app.buttons["Photo actions"].press()
        }
        openActions()
        XCTAssertEqual(app.buttons.matching(identifier: "Move").count, 1)
        XCTAssertTrue(app.buttons["Download"].exists)
        for title in ["Move to folder", "Move to album", "Copy to album", "Save originals to Photos"] { XCTAssertFalse(app.buttons[title].exists) }
        for title in ["Archive", "Share originals", "Rotate", "Move to Trash"] { XCTAssertFalse(app.buttons[title].exists) }
        for title in ["Share with people", "Rename", "Delete"] { XCTAssertTrue(app.buttons[title].exists) }
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Clean selected photo actions"; proof.lifetime = .keepAlways; add(proof)
        app.buttons["Add to Favorites"].press()
        XCTAssertTrue(app.buttons["Photo actions"].waitForNonExistence(timeout: 10))
        openActions()
        XCTAssertTrue(app.buttons["Remove from Favorites"].exists)
        app.buttons["Move"].press()
        XCTAssertTrue(app.buttons["Native folder"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Native album"].exists)
        XCTAssertFalse(app.buttons["Nested folder"].exists)
        let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = "One Move picker for folders and albums"; sheet.lifetime = .keepAlways; add(sheet)
        app.buttons["Native folder"].press(); app.buttons["confirm-media-move"].press()
        XCTAssertTrue(app.buttons["Photo actions"].waitForNonExistence(timeout: 10))
        for destination in ["Nested folder", "Native album"] {
            openActions(); app.buttons["Move"].press()
            XCTAssertTrue(app.buttons["Native folder"].waitForExistence(timeout: 5))
            if destination == "Nested folder" { app.buttons["Native folder"].firstMatch.tap() }
            if destination == "Native album" { app.buttons["Albums"].firstMatch.tap() }
            XCTAssertTrue(app.buttons[destination].waitForExistence(timeout: 5), app.debugDescription)
            app.buttons[destination].press(); app.buttons["confirm-media-move"].press()
            XCTAssertTrue(app.buttons["Photo actions"].waitForNonExistence(timeout: 10))
        }
        let writes = Array(fixtureEvents().dropFirst(baseline)).filter { $0["method"] as? String == "PUT" }
        let favorite = writes.first { $0["path"] as? String == "/api/assets/bulk" }
        XCTAssertEqual((favorite?["body"] as? [String: Any])?["isFavorite"] as? Bool, true)
        XCTAssertEqual((favorite?["body"] as? [String: Any])?["ids"] as? [String], ["native-0"])
        let folder = writes.first { $0["path"] as? String == "/api/folders/folder-a/assets" }
        XCTAssertEqual((folder?["body"] as? [String: Any])?["assetIds"] as? [String], ["native-0"])
        let albums = writes.filter { $0["path"] as? String == "/api/albums/album-a/assets" }
        XCTAssertEqual(albums.count, 1)
        XCTAssertEqual(albums.compactMap { ($0["body"] as? [String: Any])?["removeFromFolder"] as? Bool }, [true])
        XCTAssertTrue(albums.allSatisfy { ($0["body"] as? [String: Any])?["assetIds"] as? [String] == ["native-0"] })
        let nested = writes.first { $0["path"] as? String == "/api/folders/folder-nested/assets" }
        XCTAssertEqual((nested?["body"] as? [String: Any])?["assetIds"] as? [String], ["native-0"])
        XCTAssertFalse(writes.contains { $0["path"] as? String == "/api/assets/bulk" && ($0["body"] as? [String: Any])?["folderId"] is NSNull })

    }
    func testMovePickerUsesCollapsibleTree() {
        let app = login(); openServerPhotoLibrary(app)
        let photo = app.buttons["media-native-0"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.press(forDuration: 0.7)
        app.buttons["Photo actions"].tap(); app.buttons["Move"].tap()
        XCTAssertTrue(app.buttons["Native folder"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Root"].exists)
        XCTAssertFalse(app.buttons["Nested folder"].exists)
        XCTAssertFalse(app.buttons["Nested album"].exists)
        XCTAssertFalse(app.buttons["Native album"].exists)
        let closed = XCTAttachment(screenshot: app.screenshot()); closed.name = "Move starts with collapsed folders"; closed.lifetime = .keepAlways; add(closed)
        app.buttons["Native folder"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Nested folder"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertFalse(app.buttons["Nested album"].exists)
        app.buttons["Nested folder"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Nested album"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "Nested album").count, 1)
        let opened = XCTAttachment(screenshot: app.screenshot()); opened.name = "Expanded folder tree with nested album"; opened.lifetime = .keepAlways; add(opened)
        app.buttons["Nested folder"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Nested album"].waitForNonExistence(timeout: 5))
        app.buttons["Native folder"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Nested folder"].waitForNonExistence(timeout: 5))
        app.buttons["Albums"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Native album"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Nested album"].exists)
        app.buttons["Albums"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Native album"].waitForNonExistence(timeout: 5))
        app.buttons["Native folder"].firstMatch.tap()
        app.buttons["Nested folder"].firstMatch.tap()
        app.buttons["Nested album"].tap()
        app.buttons["confirm-media-move"].tap()
        XCTAssertTrue(app.buttons["Photo actions"].waitForNonExistence(timeout: 10))
        let write = fixtureEvents().last { $0["method"] as? String == "PUT" && $0["path"] as? String == "/api/albums/album-nested/assets" }
        XCTAssertEqual((write?["body"] as? [String: Any])?["assetIds"] as? [String], ["native-0"])
        XCTAssertEqual((write?["body"] as? [String: Any])?["removeFromFolder"] as? Bool, true)
    }
    private func fixtureEvents() -> [[String: Any]] {
        let finished = expectation(description: "Read fixture requests")
        var events: [[String: Any]] = []
        URLSession.shared.dataTask(with: URL(string: "http://127.0.0.1:8894/__events")!) { data, _, _ in
            events = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] }) ?? []
            finished.fulfill()
        }.resume()
        wait(for: [finished], timeout: 5)
        return events
    }
    func testVideoKeepsExitControlAfterHiddenPhoto() {
        let app = login()
        setVideoAutoplay(app, enabled: false)
        let grid = app.collectionViews["device-library-grid"]
        for _ in 0..<8 {
            if grid.cells["imadeo-native-video150.mp4"].exists { break }
            grid.swipeUp()
        }
        XCTAssertTrue(grid.cells["imadeo-native-video150.mp4"].waitForExistence(timeout: 10))
        grid.cells["imadeo-native-video150.mp4"].firstMatch.press()
        verifyNativeViewer(app, checkFullscreen: true)
        app.buttons["Close"].firstMatch.press()
        XCTAssertTrue(grid.waitForExistence(timeout: 5))
        fixture("__video")
        openServerPhotoLibrary(app)
        XCTAssertTrue(app.buttons["Native video.mp4"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Native video.mp4"].firstMatch.press()
        verifyNativeViewer(app)
        app.buttons["Close"].firstMatch.press()
        XCTAssertTrue(app.buttons["Browse"].firstMatch.waitForExistence(timeout: 5))
        setVideoAutoplay(app, enabled: true)
    }
    private func setVideoAutoplay(_ app: XCUIApplication, enabled: Bool) {
        app.buttons["Settings"].firstMatch.press()
        let toggle = app.switches["Play videos automatically"].firstMatch
        for _ in 0..<5 {
            if toggle.exists && toggle.isHittable { break }
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5)); XCTAssertTrue(toggle.isHittable)
        let expected = enabled ? "1" : "0"
        // SwiftUI exposes the full label row as the Switch; activate its trailing thumb.
        if toggle.value as? String != expected { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap() }
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", expected), object: toggle)
        XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 3), .completed)
        app.buttons["Library"].firstMatch.press()
        if !enabled {
            app.terminate(); app.launch()
            XCTAssertTrue(app.collectionViews["device-library-grid"].waitForExistence(timeout: 10))
        }
    }
    private func verifyNativeViewer(_ app: XCUIApplication, checkFullscreen: Bool = false) {
        XCTAssertTrue(app.otherElements["compact-video-player"].firstMatch.waitForExistence(timeout: 10))
        let system = app.otherElements["native-system-video-player"].firstMatch
        XCTAssertTrue(system.waitForExistence(timeout: 5))
        let playPause = system.buttons["Play/Pause"]
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Video ready"), object: app.otherElements["compact-video-player"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        let share = app.buttons["Share original"].firstMatch
        if !playPause.exists || !playPause.isHittable { system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap() }
        XCTAssertTrue(playPause.isHittable)
        XCTAssertTrue(share.waitForExistence(timeout: 5)); XCTAssertTrue(share.isHittable)
        XCTAssertTrue(app.buttons["Share original"].firstMatch.exists)
        XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["Details"].firstMatch.isHittable)
        XCTAssertTrue(system.isHittable)
        let strip = app.collectionViews["photo-viewer-filmstrip"]
        XCTAssertTrue(strip.exists)
        XCTAssertEqual(system.frame.height, app.frame.height, accuracy: 2, "Video must fill the screen behind the controls")
        XCTAssertEqual(system.frame.width, app.frame.width, accuracy: 2)
        let elapsed = system.staticTexts["Elapsed Time"]
        XCTAssertTrue(elapsed.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertLessThanOrEqual(elapsed.frame.maxY, strip.frame.minY - 4, "The filmstrip must remain below native video controls")
        let pausedTime = elapsed.label
        // AVKit's Play/Pause button has no label in this layout. Start from the
        // explicit autoplay-off fixture state instead of inferring its action.
        playPause.press()
        let advanced = expectation(for: NSPredicate(format: "exists == true AND label != %@", pausedTime), evaluatedWith: elapsed)
        wait(for: [advanced], timeout: 5)
        playPause.press()
        XCTAssertTrue(app.buttons["Share original"].firstMatch.isHittable, "Transport controls must preserve the viewer chrome")
        XCTAssertFalse(app.staticTexts["This video could not be played. Check your connection and try again."].exists)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Native AVKit video with reachable viewer exit"; proof.lifetime = .keepAlways; add(proof)
        if !playPause.exists || !playPause.isHittable { system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).tap() }
        XCTAssertTrue(app.buttons["AirPlay"].firstMatch.waitForExistence(timeout: 5))
        if checkFullscreen {
            let fullscreen = system.buttons["Fullscreen Button"]
            if fullscreen.exists { fullscreen.press(); app.swipeDown() }
            XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Close"].firstMatch.isHittable)
        }
        app.buttons["AirPlay"].firstMatch.press()
        XCTAssertTrue(app.otherElements["video-airplay-playing"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Stop AirPlay"].firstMatch.isHittable)
        let cast = XCTAttachment(screenshot: app.screenshot()); cast.name = "Direct AirPlay prepared before TV selection"; cast.lifetime = .keepAlways; add(cast)
        app.buttons["Stop AirPlay"].firstMatch.press()
        XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5))
    }
    func testPortraitVideoUsesFullHeightWithOverlaidControls() {
        let app = login()
        setVideoAutoplay(app, enabled: false)
        let grid = app.collectionViews["device-library-grid"]
        let video = grid.cells["imadeo-portrait-video.mp4"].firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 10)); video.press()
        verifyNativeViewer(app)
        app.buttons["Close"].firstMatch.press()
        setVideoAutoplay(app, enabled: true)
    }
    func testVideoViewerChromeChangesOnlyOnCanvasTap() {
        let app = login()
        setVideoAutoplay(app, enabled: true)
        for local in [true, false] {
            if local {
                let video = app.collectionViews["device-library-grid"].cells["imadeo-portrait-video.mp4"].firstMatch
                XCTAssertTrue(video.waitForExistence(timeout: 10)); video.press()
            } else {
                fixture("__video"); openServerPhotoLibrary(app)
                app.buttons["Native video.mp4"].firstMatch.press()
            }
            let system = app.otherElements["native-system-video-player"].firstMatch
            XCTAssertTrue(system.waitForExistence(timeout: 10))
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Video ready"), object: app.otherElements["compact-video-player"].firstMatch)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
            let close = app.buttons["media-viewer-close"].firstMatch
            let point = system.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3))
            XCTAssertTrue(close.isHittable, "Entering a video must show the viewer buttons")
            let idle = expectation(description: "Video playback without a canvas tap")
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { idle.fulfill() }
            wait(for: [idle], timeout: 6)
            XCTAssertTrue(close.isHittable, "AVKit fading its controls must not hide the viewer buttons")
            XCTAssertTrue(app.collectionViews["photo-viewer-filmstrip"].isHittable)
            let before = system.frame
            point.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: close)], timeout: 4), .completed)
            for label in ["Share original", "Details", "AirPlay"] { let button = app.buttons[label].firstMatch; XCTAssertFalse(button.exists && button.isHittable) }
            let strip = app.collectionViews["photo-viewer-filmstrip"]
            XCTAssertFalse(strip.exists && strip.isHittable)
            XCTAssertFalse(app.otherElements["viewer-date-title"].exists)
            XCTAssertEqual(system.frame, before)
            let hidden = XCTAttachment(screenshot: app.screenshot()); hidden.name = local ? "Library video chrome hidden" : "Server video chrome hidden"; hidden.lifetime = .keepAlways; add(hidden)
            point.tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: close)], timeout: 4), .completed)
            XCTAssertTrue(app.buttons["Share original"].firstMatch.isHittable)
            XCTAssertTrue(app.collectionViews["photo-viewer-filmstrip"].isHittable)
            let restoredPlayer = app.otherElements["native-system-video-player"].firstMatch
            let restored = XCTAttachment(screenshot: app.screenshot()); restored.name = local ? "Library video chrome restored" : "Server video chrome restored"; restored.lifetime = .keepAlways; add(restored)
            if restoredPlayer.buttons["Play/Pause"].isHittable {
                restoredPlayer.buttons["Play/Pause"].press()
                XCTAssertTrue(close.isHittable, "Playback buttons must not toggle viewer chrome")
            }
            let restoredIdle = expectation(description: "Restored video buttons stay visible")
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { restoredIdle.fulfill() }
            wait(for: [restoredIdle], timeout: 6)
            XCTAssertTrue(close.isHittable)
            XCTAssertEqual(system.frame, before)
            close.press()
        }
    }
    func testMovingFromPhotoToVideoKeepsViewerButtonsVisible() {
        let app = login()
        setVideoAutoplay(app, enabled: true)
        fixture("__video"); openServerPhotoLibrary(app)
        app.buttons["Native photo 0.png"].firstMatch.press()
        let photo = app.images["viewer-image"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        photo.swipeLeft()
        let system = app.otherElements["native-system-video-player"].firstMatch
        XCTAssertTrue(system.waitForExistence(timeout: 10))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "Video ready"), object: app.otherElements["compact-video-player"].firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        let idle = expectation(description: "No tap after moving to the video")
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { idle.fulfill() }
        wait(for: [idle], timeout: 6)
        XCTAssertTrue(app.buttons["media-viewer-close"].firstMatch.isHittable)
        XCTAssertTrue(app.buttons["Share original"].firstMatch.isHittable)
        XCTAssertTrue(app.collectionViews["photo-viewer-filmstrip"].isHittable)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Video transition keeps viewer buttons visible"; proof.lifetime = .keepAlways; add(proof)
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
        let app = login(); openServerPhotoLibrary(app)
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
        let app = login()
        let libraryTitle = app.staticTexts["Library"].firstMatch.frame
        app.buttons["Browse"].firstMatch.press()
        let heading = app.otherElements["browse-page-header"].staticTexts["Folders"].firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 5))
        XCTAssertEqual(heading.frame.minX, libraryTitle.minX, accuracy: 2)
        XCTAssertEqual(heading.frame.minY, libraryTitle.minY, accuracy: 2)
        let photo = app.buttons["media-native-0"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        let options = app.buttons["Options"].firstMatch
        XCTAssertGreaterThan(options.frame.minX, app.frame.maxX * 0.8, "Options belong in the right-side action bar")
        let before = options.frame
        photo.press(forDuration: 0.7)
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(options.frame.minX, before.minX, accuracy: 1)
        XCTAssertEqual(options.frame.minY, before.minY, accuracy: 1)
        app.buttons["Done"].firstMatch.press()
        let tabs = ["Folders", "Favorites", "Devices", "Places", "Sharing"].map { app.buttons["browse-" + $0] }
        for i in 1..<tabs.count { XCTAssertGreaterThanOrEqual(tabs[i].frame.midX - tabs[i-1].frame.midX, 60) }
        app.buttons["browse-Folders"].press()
        let folderOptions = app.buttons["Options"].firstMatch
        XCTAssertTrue(folderOptions.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(folderOptions.frame.minX, app.frame.maxX * 0.8)
        XCTAssertFalse(app.buttons["Folder and album options"].exists)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Right-side menu and spacious section tabs"; proof.lifetime = .keepAlways; add(proof)
        folderOptions.press(); XCTAssertTrue(app.buttons["Select items"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Folders and albums"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Name").count, 1)
    }
    func testBrowseSectionsAndSharedMenu() {
        let app = login()
        app.buttons["Browse"].firstMatch.press()
        let names = ["Folders", "Favorites", "Devices", "Places", "Sharing"]
        let tabs = names.map { app.buttons["browse-" + $0] }
        for tab in tabs { XCTAssertTrue(tab.waitForExistence(timeout: 5)) }
        for index in 1..<tabs.count { XCTAssertGreaterThan(tabs[index].frame.minX, tabs[index - 1].frame.minX) }
        XCTAssertFalse(app.buttons["browse-Photos"].exists); XCTAssertFalse(app.buttons["browse-Albums"].exists)
        let options = app.buttons["Options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 5)); options.press()
        XCTAssertFalse(app.buttons["Folders and albums"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Name").count, 1)
        app.buttons["Name"].firstMatch.press()
        options.press(); app.buttons["Ascending"].firstMatch.press()
        options.press()
        if app.buttons["Show as list"].firstMatch.exists { app.buttons["Show as list"].firstMatch.press() }
        else { app.buttons["Show as grid"].firstMatch.press(); options.press(); app.buttons["Show as list"].firstMatch.press() }
        let folder = app.buttons["container-folder:folder-a"].firstMatch
        let album = app.buttons["container-album:album-a"].firstMatch
        let photo = app.buttons["media-native-0"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertLessThan(app.buttons["container-folder:folder-b"].frame.minY, folder.frame.minY)
        options.press(); app.buttons["Select items"].firstMatch.press()
        options.press(); app.buttons["Select all items"].firstMatch.press()
        XCTAssertTrue(app.staticTexts["5 selected"].firstMatch.waitForExistence(timeout: 5))
        for row in [folder, album, photo] { XCTAssertEqual(row.value as? String, "Selected") }
        options.press(); app.buttons["Clear selection"].firstMatch.press()
        for row in [folder, album, photo] { XCTAssertEqual(row.value as? String, "Not selected") }
        app.buttons["Done"].firstMatch.press()
        tabs[1].press(); XCTAssertTrue(app.staticTexts["No photos"].firstMatch.waitForExistence(timeout: 5))
        tabs[2].press(); XCTAssertTrue(app.staticTexts["Native device"].firstMatch.waitForExistence(timeout: 5))
        tabs[3].press(); XCTAssertTrue(app.otherElements["browse-page-header"].staticTexts["Places"].firstMatch.waitForExistence(timeout: 5))
        tabs[4].press(); XCTAssertTrue(app.buttons["container-album:album-a"].firstMatch.waitForExistence(timeout: 5))
        tabs[0].press(); XCTAssertTrue(folder.waitForExistence(timeout: 5))
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Requested Browse sections and shared native menu"; proof.lifetime = .keepAlways; add(proof)
    }
    func testDevicesUseGalleryCardsAndTheSharedListSetting() {
        let app = login()
        app.buttons["Browse"].firstMatch.press()
        let options = app.buttons["Options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 5)); options.press()
        if app.buttons["Show as grid"].firstMatch.exists { app.buttons["Show as grid"].firstMatch.press() }
        else { app.buttons["Show as list"].firstMatch.press(); options.press(); app.buttons["Show as grid"].firstMatch.press() }
        let folder = app.buttons["container-folder:folder-a"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 5))
        let cardHeight = folder.frame.height
        app.buttons["browse-Devices"].press()
        let device = app.buttons["device-device-a"].firstMatch
        let empty = app.buttons["device-device-empty"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 10))
        XCTAssertEqual(device.frame.height, cardHeight, accuracy: 1)
        XCTAssertEqual(empty.frame.height, cardHeight, accuracy: 1)
        XCTAssertEqual(device.frame.minY, empty.frame.minY, accuracy: 1)
        XCTAssertTrue(app.staticTexts["142 items"].exists)
        XCTAssertTrue(app.staticTexts["1 item"].exists)
        XCTAssertFalse(app.tables.firstMatch.exists, "Device libraries share the gallery rather than a grouped settings list")
        let grid = XCTAttachment(screenshot: app.screenshot()); grid.name = "Devices gallery cards"; grid.lifetime = .keepAlways; add(grid)
        options.press(); app.buttons["Show as list"].firstMatch.press()
        XCTAssertEqual(device.frame.height, 58, accuracy: 1)
        XCTAssertEqual(empty.frame.height, 58, accuracy: 1)
        XCTAssertEqual(device.frame.minX, empty.frame.minX, accuracy: 1)
        let rowHeight = device.frame.height
        let list = XCTAttachment(screenshot: app.screenshot()); list.name = "Devices compact thumbnail rows"; list.lifetime = .keepAlways; add(list)
        app.buttons["browse-Folders"].press()
        XCTAssertTrue(folder.waitForExistence(timeout: 5)); XCTAssertEqual(folder.frame.height, rowHeight, accuracy: 1)
        app.buttons["browse-Devices"].press()
        empty.press()
        XCTAssertTrue(app.staticTexts["No photos"].firstMatch.waitForExistence(timeout: 10))
        let back = app.buttons["BackButton"].firstMatch
        if back.exists { back.press() } else { app.navigationBars.buttons.firstMatch.press() }
        XCTAssertTrue(device.waitForExistence(timeout: 5)); device.press()
        XCTAssertTrue(app.buttons["media-native-0"].firstMatch.waitForExistence(timeout: 10))
    }
    func testSharingUsesGalleryCardsAndTheSharedListSetting() {
        let app = login()
        app.buttons["Browse"].firstMatch.press(); app.buttons["browse-Sharing"].press()
        let album = app.buttons["container-album:album-a"].firstMatch
        XCTAssertTrue(album.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Shared photos"].exists)
        let options = app.buttons["Options"].firstMatch
        options.press()
        if app.buttons["Show as grid"].firstMatch.exists { app.buttons["Show as grid"].firstMatch.press() }
        else { app.buttons["Show as list"].firstMatch.press(); options.press(); app.buttons["Show as grid"].firstMatch.press() }
        XCTAssertEqual(album.frame.height, 184, accuracy: 2)
        XCTAssertEqual(album.frame.height, app.buttons["container-album:album-b"].frame.height, accuracy: 1)
        let photo = app.buttons["media-native-0"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        XCTAssertEqual(photo.frame.width, photo.frame.height, accuracy: 1)
        XCTAssertTrue(app.staticTexts["gallery-section-albums"].exists)
        XCTAssertTrue(app.staticTexts["gallery-section-photos"].exists)
        XCTAssertFalse(app.buttons["timeline-date-badge"].exists)
        options.press(); app.buttons["Show as list"].firstMatch.press()
        for row in [album, photo] { XCTAssertLessThanOrEqual(row.frame.height, 60) }
        options.press(); app.buttons["Show as grid"].firstMatch.press()
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Sharing thumbnail cards and direct shared photo grid"; proof.lifetime = .keepAlways; add(proof)
        album.press()
        XCTAssertTrue(app.buttons["media-native-0"].firstMatch.waitForExistence(timeout: 10))
    }
    func testDateBadgeOnlyAppearsOverPhotos() {
        let app = login()
        app.buttons["Browse"].firstMatch.press()
        let folder = app.buttons["container-folder:folder-a"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 10))
        let options = app.buttons["Options"].firstMatch
        options.press()
        if app.buttons["Show as grid"].firstMatch.exists { app.buttons["Show as grid"].firstMatch.press() }
        else { app.buttons["Show as list"].firstMatch.press(); options.press(); app.buttons["Show as grid"].firstMatch.press() }
        let badge = app.buttons["timeline-date-badge"].firstMatch
        XCTAssertFalse(badge.exists, "A date must not cover folder shortcuts or cards")
        app.buttons["browse-Sharing"].press()
        XCTAssertTrue(app.buttons["container-album:album-a"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(badge.exists, "A date must not cover shared albums")
        app.buttons["browse-Devices"].press()
        let device = app.staticTexts["Native device"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 5)); device.press()
        XCTAssertTrue(app.buttons["media-native-0"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(badge.exists)
        app.scrollViews["server-photo-grid"].swipeUp()
        XCTAssertTrue(badge.waitForExistence(timeout: 5), "The photo timeline must retain its floating date")
    }
    func testPlacesUsesGalleryDesignSearchAndNativePins() {
        let app = login()
        app.buttons["Browse"].firstMatch.press()
        let options = app.buttons["Options"].firstMatch
        options.press()
        if app.buttons["Show as grid"].firstMatch.exists { app.buttons["Show as grid"].firstMatch.press() }
        else { app.buttons["Show as list"].firstMatch.press(); options.press(); app.buttons["Show as grid"].firstMatch.press() }
        let cardHeight = app.buttons["container-folder:folder-a"].frame.height
        let header = app.otherElements["browse-page-header"]
        let folderTitle = header.staticTexts["Folders"].firstMatch.frame
        app.buttons["browse-Places"].press()
        let title = header.staticTexts["Places"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.frame.minX, folderTitle.minX, accuracy: 1)
        XCTAssertEqual(title.frame.minY, folderTitle.minY, accuracy: 1)
        let field = app.searchFields["Search places"].firstMatch
        XCTAssertTrue(field.exists)
        let search = app.otherElements["page-search-field"].firstMatch
        XCTAssertEqual(search.frame.minX, title.frame.minX, accuracy: 1)
        let tabs = app.otherElements["browse-section-bar"].firstMatch
        XCTAssertTrue(tabs.exists)
        let place = app.buttons["place-Israel||Tel Aviv"].firstMatch
        let other = app.buttons["place-Israel||Jerusalem"].firstMatch
        XCTAssertTrue(place.waitForExistence(timeout: 5)); XCTAssertTrue(other.exists)
        XCTAssertEqual(place.frame.height, cardHeight, accuracy: 1)
        XCTAssertFalse(app.tables.firstMatch.exists)
        let map = app.maps.firstMatch
        XCTAssertTrue(map.exists)
        XCTAssertGreaterThanOrEqual(search.frame.minY, tabs.frame.maxY)
        XCTAssertGreaterThanOrEqual(map.frame.minY, search.frame.maxY)
        XCTAssertLessThanOrEqual(map.frame.minY - search.frame.maxY, 12)
        XCTAssertEqual(map.frame.minX, title.frame.minX, accuracy: 1)
        options.press(); app.buttons["Show as list"].firstMatch.press()
        XCTAssertEqual(place.frame.height, 58, accuracy: 1)
        options.press(); app.buttons["Show as grid"].firstMatch.press()
        field.tap(); field.typeText("Tel Aviv")
        if app.keyboards.buttons["Search"].exists { app.keyboards.buttons["Search"].press() }
        XCTAssertTrue(place.exists); XCTAssertFalse(other.exists)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Places native pins, themed search and gallery cards"; proof.lifetime = .keepAlways; add(proof)
        let pin = map.otherElements.matching(NSPredicate(format: "label BEGINSWITH %@", "Tel Aviv")).firstMatch
        XCTAssertTrue(pin.exists, map.debugDescription); pin.press()
        XCTAssertTrue(app.buttons["media-native-0"].firstMatch.waitForExistence(timeout: 10))
    }
    func testFolderListModeAppliesToEverySection() {
        let app = login()
        app.buttons["Browse"].firstMatch.press()
        app.buttons["browse-Folders"].press()
        let options = app.buttons["Options"].firstMatch
        XCTAssertTrue(options.waitForExistence(timeout: 5))
        options.press()
        if app.buttons["Show as list"].firstMatch.exists {
            app.buttons["Show as list"].firstMatch.press()
        } else {
            app.buttons["Show as grid"].firstMatch.press()
            options.press(); app.buttons["Show as list"].firstMatch.press()
        }
        let folder = app.buttons["container-folder:folder-a"].firstMatch
        let album = app.buttons["container-album:album-a"].firstMatch
        let photo = app.buttons["media-native-0"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        for row in [folder, album, photo] {
            XCTAssertTrue(row.exists)
            XCTAssertGreaterThanOrEqual(row.frame.height, 44, row.identifier)
            XCTAssertLessThanOrEqual(row.frame.height, 60, row.identifier)
            XCTAssertGreaterThan(row.frame.width, 300)
        }
        let folders = app.staticTexts["gallery-section-folders"].firstMatch
        let albums = app.staticTexts["gallery-section-albums"].firstMatch
        let photos = app.staticTexts["gallery-section-photos"].firstMatch
        XCTAssertLessThan(folders.frame.maxY, folder.frame.minY)
        XCTAssertLessThan(folder.frame.maxY, albums.frame.minY)
        XCTAssertLessThan(albums.frame.maxY, album.frame.minY)
        XCTAssertLessThan(album.frame.maxY, photos.frame.minY)
        XCTAssertLessThan(photos.frame.maxY, photo.frame.minY)
        XCTAssertEqual(folders.frame.minX, photos.frame.minX, accuracy: 1)
        options.press(); XCTAssertFalse(app.buttons["Folders and albums"].exists)
        app.buttons["Show as grid"].firstMatch.press()
        XCTAssertEqual(folder.frame.height, 184, accuracy: 2)
        options.press(); app.buttons["Show as list"].firstMatch.press()
        XCTAssertLessThanOrEqual(album.frame.height, 60)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Folders albums and photos in one list"; proof.lifetime = .keepAlways; add(proof)
    }
    func testMixedAspectPhotosRemainSelectableAcrossTheirTiles() {
        let app = login(); openServerPhotoLibrary(app)
        let wide = app.buttons["media-native-0"], tall = app.buttons["media-native-1"]
        XCTAssertTrue(wide.waitForExistence(timeout: 10)); XCTAssertTrue(tall.exists)
        let options = app.buttons["Photo options"].firstMatch
        let menuFrame = options.frame
        XCTAssertTrue(menuFrame.maxY <= wide.frame.minY || menuFrame.minX >= app.frame.maxX * 0.8,
                      "The native menu should be above the grid or in the side rail")
        wide.press(forDuration: 0.7)
        wide.tap()
        XCTAssertEqual(options.frame.maxX, menuFrame.maxX, accuracy: 1)
        XCTAssertEqual(options.frame.minY, menuFrame.minY, accuracy: 1)
        for photo in [wide, tall] {
            XCTAssertEqual(photo.value as? String, "Not selected")
            photo.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.9)).tap()
            XCTAssertEqual(photo.value as? String, "Selected")
        }
        let actions = app.buttons["Photo actions"]
        XCTAssertTrue(actions.waitForExistence(timeout: 5))
        XCTAssertFalse(options.exists, "Selection actions must replace the options menu")
        XCTAssertEqual(actions.frame.midX, menuFrame.midX, accuracy: 1)
        XCTAssertEqual(actions.frame.midY, menuFrame.midY, accuracy: 1)
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Landscape and portrait tiles selected within their square bounds"; proof.lifetime = .keepAlways; add(proof)
        wide.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertEqual(wide.value as? String, "Not selected"); XCTAssertEqual(tall.value as? String, "Selected")
        tall.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        XCTAssertEqual(tall.value as? String, "Not selected")
        XCTAssertFalse(app.buttons["Close"].exists, "Selection must not open the viewer")
        wide.tap(); actions.press()
        XCTAssertTrue(app.buttons["Move"].waitForExistence(timeout: 5))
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
    func testSubjectsAlignTitleSearchAndIconFilters() {
        let app = login()
        let libraryTitle = app.staticTexts["Library"].firstMatch.frame
        app.buttons["People & Pets"].firstMatch.press()
        let title = app.otherElements["subjects-page-header"].staticTexts["People & Pets"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.frame.minX, libraryTitle.minX, accuracy: 2)
        XCTAssertEqual(title.frame.minY, libraryTitle.minY, accuracy: 2)
        let search = app.searchFields["Search"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        let searchBox = app.otherElements["page-search-field"].firstMatch
        XCTAssertTrue(searchBox.exists)
        XCTAssertFalse(app.buttons["Create"].exists)
        let allButton = app.buttons["browse-All"].exists ? app.buttons["browse-All"] : app.buttons["All"].firstMatch
        let all = allButton.frame
        XCTAssertLessThanOrEqual(abs(all.minX - title.frame.minX), 12)
        XCTAssertGreaterThanOrEqual(all.minY, searchBox.frame.maxY)
        XCTAssertLessThanOrEqual(all.minY - searchBox.frame.maxY, 20)
        XCTAssertEqual(searchBox.frame.minX, title.frame.minX, accuracy: 2)
        let filters = app.otherElements["subjects-section-bar"].firstMatch
        XCTAssertEqual(filters.frame.minX, searchBox.frame.minX, accuracy: 2)
        XCTAssertEqual(filters.frame.width, searchBox.frame.width, accuracy: 2)
        XCTAssertTrue(app.staticTexts["Native person"].firstMatch.waitForExistence(timeout: 5))
        let pets = app.buttons["browse-PET"].exists ? app.buttons["browse-PET"] : app.buttons["Pets"].firstMatch
        let people = app.buttons["browse-PERSON"].exists ? app.buttons["browse-PERSON"] : app.buttons["People"].firstMatch
        pets.press(); XCTAssertFalse(app.staticTexts["Native person"].exists)
        people.press(); XCTAssertTrue(app.staticTexts["Native person"].firstMatch.waitForExistence(timeout: 5))
        allButton.press()
        search.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        app.keyboards.buttons["Search"].firstMatch.press()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = "Aligned People and Pets header filters and search"; proof.lifetime = .keepAlways; add(proof)
    }
    func testSelectionKeepsGalleryAndBrowseHeaderInPlace() {
        let app = login()
        for embedded in [true, false] {
            if embedded {
                fixture("__favorite")
                app.buttons["Browse"].firstMatch.press(); app.buttons["browse-Favorites"].press()
            } else { openServerPhotoLibrary(app) }
            let photo = app.buttons["Native photo 0.png"].firstMatch
            XCTAssertTrue(photo.waitForExistence(timeout: 10))
            let before = photo.frame
            let grid = app.scrollViews["server-photo-grid"].frame
            let heading = embedded ? app.otherElements["browse-page-header"].frame : .zero
            photo.press(forDuration: 0.7)
            XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
            XCTAssertEqual(photo.frame.minY, before.minY, accuracy: 1)
            XCTAssertEqual(app.scrollViews["server-photo-grid"].frame.minY, grid.minY, accuracy: 1)
            if embedded { XCTAssertEqual(app.otherElements["browse-page-header"].frame.height, heading.height, accuracy: 1) }
            let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = embedded ? "Browse selection without grid shift" : "Gallery selection without grid shift"; proof.lifetime = .keepAlways; add(proof)
            app.buttons["Done"].firstMatch.press()
            XCTAssertEqual(photo.frame.minY, before.minY, accuracy: 1)
        }
    }
    func testLockedFolderShortcutOpensVaultOutsideSettings() {
        let app = login()
        app.buttons["Settings"].firstMatch.press()
        XCTAssertFalse(app.buttons["Locked"].exists)
        app.buttons["Browse"].firstMatch.press()
        app.buttons["browse-Folders"].press()
        let locked = app.buttons["Locked Folder"]
        XCTAssertTrue(locked.waitForExistence(timeout: 5))
        XCTAssertEqual(locked.frame.minY, app.buttons["Archived"].frame.minY, accuracy: 1)
        let proof = XCTAttachment(screenshot: app.screenshot())
        proof.name = "Locked Folder beside Archived"; proof.lifetime = .keepAlways; add(proof)
        locked.press()
        XCTAssertTrue(app.secureTextFields.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.otherElements["settings-card-Unlock Locked Folder"].exists)
        let unlock = XCTAttachment(screenshot: app.screenshot()); unlock.name = "Themed Locked Folder unlock"; unlock.lifetime = .keepAlways; add(unlock)
    }
    func testFoldersAndAlbumsShowMediaWithUniformCards() {
        let app = login(); app.buttons["Browse"].firstMatch.press(); app.buttons["browse-Folders"].press()
        XCTAssertFalse(app.buttons["Folder and album options"].exists, "Folder page must have one combined options button")
        app.buttons["Options"].firstMatch.press()
        XCTAssertFalse(app.buttons["Folders and albums"].exists)
        XCTAssertTrue(app.buttons["Select items"].waitForExistence(timeout: 5))
        let menu = XCTAttachment(screenshot: app.screenshot()); menu.name = "Single options menu for every item"; menu.lifetime = .keepAlways; add(menu)
        if app.buttons["Show as list"].firstMatch.exists {
            app.buttons["Show as list"].firstMatch.press()
            app.buttons["Options"].firstMatch.press()
        }
        app.buttons["Show as grid"].firstMatch.press()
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
        let album = app.buttons["container-album:album-a"]
        XCTAssertTrue(album.waitForExistence(timeout: 10))
        XCTAssertEqual(album.frame.height, first.frame.height, accuracy: 1)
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
        let app = login()
        for local in [true, false] {
            if local {
                let grid = app.collectionViews["device-library-grid"]
                XCTAssertTrue(grid.cells.element(boundBy: 5).waitForExistence(timeout: 10))
                grid.cells.element(boundBy: 0).press()
            } else {
                openServerPhotoLibrary(app)
                app.buttons["Native photo 0.png"].firstMatch.press()
            }
            let strip = app.collectionViews["photo-viewer-filmstrip"]
            XCTAssertTrue(strip.waitForExistence(timeout: 5))
            let original = strip.cells.allElementsBoundByIndex.first(where: { $0.value as? String == "Current photo" })?.label
            XCTAssertNotNil(original)
            strip.swipeLeft()
            let changed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                strip.cells.allElementsBoundByIndex.contains { $0.value as? String == "Current photo" && $0.label != original }
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [changed], timeout: 5), .completed, "Dragging the filmstrip must change the selected photo")
            XCTAssertLessThanOrEqual(strip.frame.maxY, app.frame.maxY - 24)
            let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = local ? "Local filmstrip after swipe" : "Server filmstrip after swipe"; proof.lifetime = .keepAlways; add(proof)
            app.buttons["Close"].firstMatch.press()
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
        grid.cells.firstMatch.press(forDuration: 0.7)
        badge.press()
        XCTAssertTrue(app.buttons["Back up"].firstMatch.isEnabled)
        app.buttons["Done selecting"].firstMatch.press()
        app.buttons["Browse"].firstMatch.press()
        app.buttons["browse-Devices"].press()
        let device = app.staticTexts["Native device"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 5)); device.press()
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
        let first = grid.cells.firstMatch, second = grid.cells.element(boundBy: 1)
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        let gridTop = grid.frame.minY, photoTop = first.frame.minY
        let done = app.buttons["Done selecting"]
        XCTAssertFalse(done.exists)
        XCTAssertFalse(app.buttons["Select photos"].exists)
        first.press(forDuration: 0.7)
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let proof = XCTAttachment(screenshot: app.screenshot())
        proof.name = "Library selection"; proof.lifetime = .keepAlways; add(proof)
        XCTAssertEqual(grid.frame.minY, gridTop, accuracy: 1)
        XCTAssertEqual(first.frame.minY, photoTop, accuracy: 1)
        XCTAssertEqual(first.value as? String, "Selected")
        XCTAssertEqual(second.value as? String, "Not selected")
        second.press()
        XCTAssertTrue(app.staticTexts["2 selected"].exists)
        XCTAssertEqual(second.value as? String, "Selected")
        first.press()
        XCTAssertEqual(first.value as? String, "Not selected")
        XCTAssertEqual(second.value as? String, "Selected")
        done.press()
        XCTAssertTrue(done.waitForNonExistence(timeout: 5))
        XCTAssertEqual(grid.frame.minY, gridTop, accuracy: 1)
        XCTAssertEqual(first.frame.minY, photoTop, accuracy: 1)
        app.buttons["Library options"].press()
        XCTAssertFalse(app.buttons["Show as list"].exists)
        XCTAssertFalse(app.buttons["Select photos"].exists)
    }
    func testVideoShareOffersAirPlayAndLoadsNativePlayer() {
        let app = login()
        for local in [true, false] {
            if local {
                let grid = app.collectionViews["device-library-grid"]
                let video = grid.cells["imadeo-native-video150.mp4"].firstMatch
                for _ in 0..<8 { if video.exists { break }; grid.swipeUp() }
                XCTAssertTrue(video.waitForExistence(timeout: 10)); video.press()
            } else {
                fixture("__video"); openServerPhotoLibrary(app)
                let video = app.buttons["Native video.mp4"].firstMatch
                XCTAssertTrue(video.waitForExistence(timeout: 10)); video.press()
            }
            let share = app.buttons["Share original"].firstMatch
            XCTAssertTrue(share.waitForExistence(timeout: 10)); share.press()
            let action = app.cells.matching(NSPredicate(format: "label == %@", "AirPlay")).firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 10))
            let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = local ? "Local video share with AirPlay" : "Server video share with AirPlay"; sheet.lifetime = .keepAlways; add(sheet)
            action.press()
            let player = app.otherElements["video-airplay-playing"]
            XCTAssertTrue(player.waitForExistence(timeout: 15))
            let elapsed = player.staticTexts["Elapsed Time"]
            if !elapsed.exists { player.tap() }
            XCTAssertTrue(elapsed.waitForExistence(timeout: 5))
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", "0:00 elapsed"), object: elapsed)], timeout: 5), .completed)
            XCTAssertTrue(app.buttons["AirPlay"].firstMatch.isHittable)
            XCTAssertFalse(app.alerts["Unable to AirPlay media"].exists)
            let playing = XCTAttachment(screenshot: app.screenshot()); playing.name = local ? "Local shared video AirPlay player" : "Server shared video AirPlay player"; playing.lifetime = .keepAlways; add(playing)
            app.buttons["Stop AirPlay"].firstMatch.press()
            XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5)); app.buttons["Close"].firstMatch.press()
        }
    }
    func testPhotoShareOffersAirPlayAndLoadsNativePlayer() {
        let app = login()
        for local in [true, false] {
            if local {
                let grid = app.collectionViews["device-library-grid"]
                let photo = grid.cells.matching(NSPredicate(format: "label == %@", "landscape.png")).firstMatch
                for _ in 0..<8 { if photo.exists { break }; grid.swipeUp() }
                XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.press()
            } else { openServerPhotoLibrary(app); app.buttons["Native photo 0.png"].firstMatch.press() }
            app.buttons["Share original"].firstMatch.press()
            let airplay = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "AirPlay")).firstMatch
            _ = airplay.waitForExistence(timeout: 5)
            let sheet = XCTAttachment(screenshot: app.screenshot()); sheet.name = "Photo share sheet"; sheet.lifetime = .keepAlways; add(sheet)
            XCTAssertTrue(airplay.waitForExistence(timeout: 10)); airplay.press()
            XCTAssertTrue(app.buttons["Stop AirPlay"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["AirPlay"].firstMatch.waitForExistence(timeout: 10))
            XCTAssertTrue(app.otherElements["photo-airplay-playing"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.alerts["Unable to AirPlay media"].exists)
            let proof = XCTAttachment(screenshot: app.screenshot()); proof.name = local ? "Local photo AirPlay player" : "Server photo AirPlay player"; proof.lifetime = .keepAlways; add(proof)
            app.buttons["Stop AirPlay"].firstMatch.press()
            XCTAssertTrue(app.buttons["Close"].firstMatch.waitForExistence(timeout: 5)); app.buttons["Close"].firstMatch.press()
        }
    }
    func testPhotosStyleLocalAndServerViewer() {
        XCUIDevice.shared.orientation = .portrait
        let app = login()
        var localDateFrame: CGRect?
        var localCanvasFrame: CGRect?
        var localShareFrame: CGRect?
        for local in [true, false] {
            if local {
                let grid = app.collectionViews["device-library-grid"]
                let photo = grid.cells.matching(NSPredicate(format: "label == %@", "landscape.png")).firstMatch
                for _ in 0..<8 { if photo.exists { break }; grid.swipeUp() }
                XCTAssertTrue(photo.waitForExistence(timeout: 10)); photo.press()
            } else { openServerPhotoLibrary(app); app.buttons["Native photo 0.png"].firstMatch.press() }
            let close = app.buttons["Close"].firstMatch
            XCTAssertTrue(close.waitForExistence(timeout: 10))
            let share = app.buttons["Share original"].firstMatch
            let details = app.buttons["Details"].firstMatch
            let remove = app.buttons[local ? "Remove from this phone" : "Move to Trash"].firstMatch
            XCTAssertFalse(app.buttons["Photo actions"].firstMatch.isHittable)
            for control in [close, share, details, remove] { XCTAssertTrue(control.isHittable); XCTAssertTrue(app.frame.contains(control.frame)) }
            XCTAssertFalse(close.frame.intersects(share.frame))
            XCTAssertFalse(details.frame.intersects(remove.frame))
            let image = app.images["viewer-image"]
            XCTAssertTrue(image.waitForExistence(timeout: 10)); XCTAssertGreaterThan(image.frame.height, 50); XCTAssertGreaterThan(image.frame.width, 150)
            let canvas = app.otherElements["photo-viewer-canvas"]
            XCTAssertTrue(canvas.exists)
            let dateTitle = app.otherElements["viewer-date-title"].firstMatch
            XCTAssertTrue(dateTitle.waitForExistence(timeout: 5))
            if local { localDateFrame = dateTitle.frame; localCanvasFrame = canvas.frame; localShareFrame = share.frame }
            else {
                XCTAssertEqual(dateTitle.frame.midX, localDateFrame!.midX, accuracy: 2)
                XCTAssertEqual(dateTitle.frame.midY, localDateFrame!.midY, accuracy: 2)
                XCTAssertEqual(dateTitle.frame.height, localDateFrame!.height, accuracy: 2)
                XCTAssertEqual(canvas.frame.width, localCanvasFrame!.width, accuracy: 2)
                XCTAssertEqual(canvas.frame.height, localCanvasFrame!.height, accuracy: 2)
                XCTAssertEqual(share.frame, localShareFrame!)
            }
            let originalImage = app.images["viewer-image"].frame
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: close)], timeout: 3), .completed)
            // Native bars own safe-area changes; hiding them must not resize the photo.
            XCTAssertEqual(app.images["viewer-image"].frame.width, originalImage.width, accuracy: 1)
            XCTAssertEqual(app.images["viewer-image"].frame.height, originalImage.height, accuracy: 1)
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: close)], timeout: 3), .completed)
            if local {
                details.press()
                XCTAssertTrue(app.alerts.firstMatch.buttons["OK"].waitForExistence(timeout: 5))
                app.alerts.firstMatch.buttons["OK"].press()
            } else {
                details.press()
                XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
                app.buttons["Done"].press()
                XCTAssertTrue(share.waitForExistence(timeout: 5))
            }
            let attachment = XCTAttachment(screenshot: app.screenshot()); attachment.name = local ? "Local Photos-style viewer" : "Server Photos-style viewer"; attachment.lifetime = .keepAlways; add(attachment)
            XCTAssertTrue(app.buttons[local ? "Back up now" : "Add to Favorites"].firstMatch.waitForExistence(timeout: 5))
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
        for name in ["Folders", "Favorites", "Devices", "Places", "Sharing"] { XCTAssertTrue(app.buttons["browse-" + name].waitForExistence(timeout: 5), name) }
        app.buttons["browse-Folders"].press()
        XCTAssertTrue(app.staticTexts["Native folder"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Native album"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["container-album:album-a"].press()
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
