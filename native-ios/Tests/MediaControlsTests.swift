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
    func testVideoShareOwnsSourceUntilAirPlayFinishes() throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video", withExtension: "mp4"))
        let original = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        try FileManager.default.copyItem(at: input, to: original)
        var sources: SharedAirPlayMovies? = try SharedAirPlayMovies(urls: [original])
        let copy = try XCTUnwrap(sources?.urls.first)
        try FileManager.default.removeItem(at: original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copy.path))
        sources = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: input.path))
    }
    func testOriginalMovieIsMaterializedBeforeAirPlay() async throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video", withExtension: "mp4"))
        let prepared = try await NativeAirPlayVideo.prepare(AVPlayerItem(url: input))
        let movie = try XCTUnwrap(prepared.item.asset as? AVURLAsset)
        XCTAssertNotEqual(movie.url, input)
        XCTAssertTrue(prepared.isRendered)
        let duration = try await movie.load(.duration)
        XCTAssertGreaterThan(duration.seconds, 0)
        let tracks = try await movie.loadTracks(withMediaType: .video)
        let descriptions = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first)), kCMVideoCodecType_H264)
    }
    func testPhotoAirPlayProducesPlayableH264Movie() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 80))
        let image = renderer.image { context in UIColor.red.setFill(); context.fill(CGRect(x: 0, y: 0, width: 40, height: 80)) }
        let action = NativeMediaAirPlayActivity()
        XCTAssertTrue(action.canPerform(withActivityItems: [image]))
        XCTAssertTrue(action.canPerform(withActivityItems: [URL(fileURLWithPath: "/tmp/video.mp4")]))
        XCTAssertTrue(action.canPerform(withActivityItems: [URL(fileURLWithPath: "/tmp/video.MOV")]))
        XCTAssertFalse(action.canPerform(withActivityItems: [URL(string: "https://example.com/movie.mp4")!]))
        let file = try await PhotoAirPlayMovie.create(images: [image])
        defer { try? FileManager.default.removeItem(at: file) }
        let movie = AVURLAsset(url: file)
        let duration = try await movie.load(.duration)
        XCTAssertEqual(duration.seconds, 10, accuracy: 0.1)
        let tracks = try await movie.loadTracks(withMediaType: .video)
        let descriptions = try await XCTUnwrap(tracks.first).load(.formatDescriptions)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(try XCTUnwrap(descriptions.first)), kCMVideoCodecType_H264)
        let generator = AVAssetImageGenerator(asset: movie)
        let frame = try await generator.image(at: .zero).image
        XCTAssertEqual(frame.width, 1920); XCTAssertEqual(frame.height, 1080)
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
