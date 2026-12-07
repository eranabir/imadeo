import XCTest
import AVKit
@testable import Imadeo

@MainActor final class MediaControlsTests: XCTestCase {
    func testFoldersIncludeAlbumsEvenWithNoDirectPhotos() {
        let folder = Item(.object(["id": .string("folder"), "assetCount": .number(0), "albumCount": .number(3)]))
        XCTAssertEqual(ContainerNode(item: folder, kind: "folder").contentsSummary, "0 photos · 3 albums")
        XCTAssertEqual(ContainerNode(item: folder, kind: "album").contentsSummary, "0 photos")
    }
    func testCompactVideoControlsHaveTheirOwnTimelineAndStayInsideTheCanvas() {
        let first = AVPlayer(), second = AVPlayer()
        let controller = NativeInlineVideoController(player: first)
        controller.loadViewIfNeeded()
        XCTAssertTrue(first.allowsExternalPlayback)
        XCTAssertTrue(first.usesExternalPlaybackWhileExternalScreenIsActive)
        controller.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        controller.view.layoutIfNeeded()
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(controller.view)
        let controls = views.first { $0.accessibilityIdentifier == "video-playback-controls" }!
        XCTAssertEqual(controls.frame.maxY, 632, accuracy: 1)
        XCTAssertLessThan(controls.frame.height, 110)
        for label in ["Skip backward 10 seconds", "Skip forward 10 seconds", "AirPlay video", "Full-screen video"] {
            XCTAssertNotNil(views.first { $0.accessibilityLabel == label })
        }
        let slider = views.first { $0 is UISlider }!
        let play = views.first { $0.accessibilityLabel == "Play video" }!
        XCTAssertLessThanOrEqual(slider.convert(slider.bounds, to: controls).maxY, play.convert(play.bounds, to: controls).minY)
        controller.replacePlayer(second)
        XCTAssertTrue(controller.player === second)
        XCTAssertTrue(second.allowsExternalPlayback)
        XCTAssertTrue(second.usesExternalPlaybackWhileExternalScreenIsActive)
        XCTAssertEqual(controls.alpha, 1)
        XCTAssertTrue(controller.children.isEmpty)
    }
    func testTenSecondSeekingClampsToVideoBoundsAndIgnoresUnknownDuration() {
        XCTAssertEqual(NativeInlineVideoController.seekTarget(current: 3, duration: 25, offset: -10), 0)
        XCTAssertEqual(NativeInlineVideoController.seekTarget(current: 20, duration: 25, offset: 10), 25)
        XCTAssertEqual(NativeInlineVideoController.seekTarget(current: 12, duration: 25, offset: -10), 2)
        XCTAssertNil(NativeInlineVideoController.seekTarget(current: 12, duration: .infinity, offset: 10))
        XCTAssertNil(NativeInlineVideoController.seekTarget(current: .nan, duration: 25, offset: 10))
    }
}
