import XCTest
import AVKit
@testable import Imadeo

@MainActor final class MediaControlsTests: XCTestCase {
    func testFoldersIncludeAlbumsEvenWithNoDirectPhotos() {
        let folder = Item(.object(["id": .string("folder"), "assetCount": .number(0), "albumCount": .number(3)]))
        XCTAssertEqual(ContainerNode(item: folder, kind: "folder").contentsSummary, "0 photos · 3 albums")
        XCTAssertEqual(ContainerNode(item: folder, kind: "album").contentsSummary, "0 photos")
    }
    func testSystemVideoPlayerOwnsControlsAndRebindsWithoutReplacingItsView() throws {
        let first = AVPlayer(), second = AVPlayer()
        let controller = NativeInlineVideoController(player: first)
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(x: 0, y: 0, width: 320, height: 640)
        controller.view.layoutIfNeeded()
        let system = try XCTUnwrap(controller.children.first as? AVPlayerViewController)
        XCTAssertTrue(system.player === first)
        XCTAssertTrue(system.showsPlaybackControls)
        XCTAssertEqual(system.view.frame, controller.view.bounds)
        XCTAssertTrue(first.allowsExternalPlayback)
        XCTAssertTrue(first.usesExternalPlaybackWhileExternalScreenIsActive)
        controller.replacePlayer(second)
        XCTAssertEqual(controller.children.count, 1)
        XCTAssertTrue(system === controller.children.first)
        XCTAssertTrue(system.player === second)
        XCTAssertTrue(second.allowsExternalPlayback)
        XCTAssertTrue(second.usesExternalPlaybackWhileExternalScreenIsActive)
    }
    func testEditedPhotosCompositionIsRenderedToTransferableMovieAndCleanedUp() async throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video", withExtension: "mp4"))
        let movie = AVURLAsset(url: input)
        let sourceTracks = try await movie.loadTracks(withMediaType: .video)
        let sourceTrack = try XCTUnwrap(sourceTracks.first)
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)), of: sourceTrack, at: .zero)
        var prepared: NativeAirPlayVideo? = try await NativeAirPlayVideo.prepare(AVPlayerItem(asset: composition))
        let rendered = try XCTUnwrap(prepared?.item.asset as? AVURLAsset)
        XCTAssertTrue(FileManager.default.fileExists(atPath: rendered.url.path))
        let compatible = try await rendered.load(.isCompatibleWithAirPlayVideo)
        let duration = try await rendered.load(.duration)
        XCTAssertTrue(compatible)
        XCTAssertEqual(duration.seconds, 2, accuracy: 0.1)
        XCTAssertNil(prepared?.item.videoComposition)
        prepared = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: rendered.url.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.path))
    }
    func testServerCaptureDatesAcceptFractionalAndLegacyFormats() throws {
        let expected = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z")!
        for raw in ["2026-12-01T10:00:00.000Z", "2026-12-01T10:00:00Z"] {
            let item = Item(.object(["localDateTime": .string(raw), "createdAt": .string("2026-12-07T00:00:00Z")]))
            XCTAssertEqual(ViewerMediaDate.date(item), expected)
        }
        XCTAssertNotNil(ViewerMediaDate.date(Item(.object(["localDateTime": .string("2026-12-01T10:00:00")]))))
        XCTAssertEqual(ViewerMediaDate.date(Item(.object(["fileCreatedAt": .string("2026-12-01T10:00:00.000Z")]))), expected)
    }
    func testAirPlayBackgroundCapabilityIsIncludedInTheApp() {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String]
        XCTAssertTrue(modes?.contains("audio") == true)
        XCTAssertTrue(modes?.contains("processing") == true)
    }
}
