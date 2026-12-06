import XCTest
import AVKit
@testable import Imadeo

@MainActor final class MediaControlsTests: XCTestCase {
    func testFoldersIncludeAlbumsEvenWithNoDirectPhotos() {
        let folder = Item(.object(["id": .string("folder"), "assetCount": .number(0), "albumCount": .number(3)]))
        XCTAssertEqual(ContainerNode(item: folder, kind: "folder").contentsSummary, "0 photos · 3 albums")
        XCTAssertEqual(ContainerNode(item: folder, kind: "album").contentsSummary, "0 photos")
    }
    func testPlaybackControlsReserveViewerDockAndHaveSeparateTimeline() {
        let controller = NativeInlineVideoController(player: AVPlayer())
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        controller.view.layoutIfNeeded()
        let controls = controller.view.subviews.first { $0.accessibilityIdentifier == "video-playback-controls" }!
        XCTAssertLessThanOrEqual(controls.frame.maxY, controller.view.safeAreaLayoutGuide.layoutFrame.maxY - 132)
        func descendants(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(controls)
        for label in ["Skip backward 10 seconds", "Skip forward 10 seconds", "AirPlay video"] {
            XCTAssertNotNil(views.first { $0.accessibilityLabel == label })
        }
        let slider = views.first { $0 is UISlider }!
        let play = views.first { $0.accessibilityLabel == "Play video" }!
        XCTAssertLessThanOrEqual(slider.convert(slider.bounds, to: controls).maxY, play.convert(play.bounds, to: controls).minY)
    }
}
