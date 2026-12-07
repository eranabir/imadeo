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
    func testPortraitVideoKeepsFullCanvasWhenFilmstripReservesControlSpace() async throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video", withExtension: "mp4"))
        let asset = AVURLAsset(url: input)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first)
        // Rotation metadata creates a real portrait source without requiring a
        // live video compositor, which the Simulator cannot always decode.
        let size = try await track.load(.naturalSize)
        let composition = AVMutableComposition()
        let portraitTrack = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try portraitTrack.insertTimeRange(CMTimeRange(start: .zero, duration: try await asset.load(.duration)), of: track, at: .zero)
        portraitTrack.preferredTransform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.height, ty: 0)
        let item = AVPlayerItem(asset: composition)
        let player = AVPlayer(playerItem: item)
        let controller = NativeInlineVideoController(player: player)
        let host = UIViewController()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 461, height: 678)
        window.rootViewController = host
        NativeMediaViewerStyle.installCanvas(controller, in: host)
        let strip = PhotoFilmstrip(frame: .zero); strip.isHidden = true
        _ = NativeMediaViewerStyle.installFilmstrip(strip, in: host)
        window.makeKeyAndVisible(); host.view.layoutIfNeeded()
        defer {
            player.pause(); window.isHidden = true; window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        let system = try XCTUnwrap(controller.children.first as? AVPlayerViewController)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in system.isReadyForDisplay || item.status == .failed }, object: nil)
        player.play()
        await fulfillment(of: [ready], timeout: 10)
        XCTAssertEqual(item.status, .readyToPlay, item.error?.localizedDescription ?? "Portrait source should decode")
        XCTAssertTrue(system.isReadyForDisplay)
        player.pause(); controller.view.layoutIfNeeded()
        let fullVideo = system.videoBounds
        let scale = min(host.view.bounds.width / size.height, host.view.bounds.height / size.width)
        XCTAssertEqual(controller.view.frame, host.view.bounds)
        XCTAssertEqual(fullVideo.width, size.height * scale, accuracy: 1)
        XCTAssertEqual(fullVideo.height, size.width * scale, accuracy: 1)
        XCTAssertEqual(fullVideo.midX, host.view.bounds.midX, accuracy: 1)
        XCTAssertEqual(fullVideo.midY, host.view.bounds.midY, accuracy: 1)

        strip.isHidden = false
        host.view.setNeedsLayout(); controller.view.setNeedsLayout()
        host.view.layoutIfNeeded(); controller.view.layoutIfNeeded()
        await Task.yield()
        system.view.layoutIfNeeded()
        XCTAssertEqual(system.view.frame, controller.view.bounds, "Control space must not shrink the video canvas")
        XCTAssertEqual(system.videoBounds.minY, fullVideo.minY, accuracy: 1)
        XCTAssertEqual(system.videoBounds.height, fullVideo.height, accuracy: 1)
        XCTAssertEqual(system.videoBounds.width, fullVideo.width, accuracy: 1)
        let filmstripTop = strip.convert(strip.bounds, to: system.view).minY
        XCTAssertGreaterThan(system.additionalSafeAreaInsets.bottom, 0)
        XCTAssertLessThanOrEqual(system.view.safeAreaLayoutGuide.layoutFrame.maxY, filmstripTop - 7, "Only native playback controls reserve space above the filmstrip")
    }
    func testEditedPhotosCompositionIsRenderedToTransferableMovieAndCleanedUp() async throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video", withExtension: "mp4"))
        let movie = AVURLAsset(url: input)
        let sourceTracks = try await movie.loadTracks(withMediaType: .video)
        let sourceTrack = try XCTUnwrap(sourceTracks.first)
        let composition = AVMutableComposition()
        let track = try XCTUnwrap(composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid))
        try track.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: 2, preferredTimescale: 600)), of: sourceTrack, at: .zero)
        var prepared: NativeAirPlayVideo? = try await NativeAirPlayVideo.render(AVPlayerItem(asset: composition))
        let rendered = AVURLAsset(url: try XCTUnwrap(prepared?.localURL))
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
    func testPhonePlaybackKeepsTheOriginalItemAndFrameRate() async throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video120", withExtension: "mp4"))
        let original = AVPlayerItem(url: input)
        let prepared = try await NativeAirPlayVideo.prepare(original)
        XCTAssertTrue(prepared.item === original)
        XCTAssertFalse(prepared.isRendered)
        let tracks = try await prepared.item.asset.loadTracks(withMediaType: .video)
        let rate = try await XCTUnwrap(tracks.first).load(.nominalFrameRate)
        XCTAssertGreaterThan(rate, 100)
    }
    func testAirPlayByteRangesAndPrivateMovieEndpoint() async throws {
        XCTAssertEqual(NativeAirPlayFileServer.byteRange("bytes=0-1", size: 100), 0..<2)
        XCTAssertEqual(NativeAirPlayFileServer.byteRange("bytes=50-", size: 100), 50..<100)
        XCTAssertEqual(NativeAirPlayFileServer.byteRange("bytes=-5", size: 100), 95..<100)
        XCTAssertNil(NativeAirPlayFileServer.byteRange("bytes=100-", size: 100))
        XCTAssertNil(NativeAirPlayFileServer.byteRange("bytes=0-1,5-6", size: 100))
        let file = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video", withExtension: "mp4"))
        let value = try await NativeAirPlayFileServer.start(file: file, host: "127.0.0.1")
        let server = try XCTUnwrap(value)
        var request = URLRequest(url: server.url); request.setValue("bytes=0-15", forHTTPHeaderField: "Range")
        let (data, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 206)
        XCTAssertEqual(data, try Data(contentsOf: file).prefix(16))
        let (_, missing) = try await URLSession.shared.data(from: server.url.deletingLastPathComponent().appendingPathComponent("missing.mp4"))
        XCTAssertEqual((missing as? HTTPURLResponse)?.statusCode, 404)
    }
    func testHighFrameRateVideoIsCappedForAirPlay() async throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video120", withExtension: "mp4"))
        let source = AVURLAsset(url: input)
        let originalTracks = try await source.loadTracks(withMediaType: .video)
        let originalRate = try await XCTUnwrap(originalTracks.first).load(.nominalFrameRate)
        XCTAssertGreaterThan(originalRate, 100)
        let prepared = try await NativeAirPlayVideo.render(AVPlayerItem(asset: source))
        let tracks = try await prepared.item.asset.loadTracks(withMediaType: .video)
        let rate = try await XCTUnwrap(tracks.first).load(.nominalFrameRate)
        XCTAssertLessThanOrEqual(rate, 30.1)
        let duration = try await prepared.item.asset.load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.1)
    }
    func testOriginalMovieIsMaterializedBeforeAirPlay() async throws {
        let input = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "video", withExtension: "mp4"))
        let prepared = try await NativeAirPlayVideo.render(AVPlayerItem(url: input))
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
