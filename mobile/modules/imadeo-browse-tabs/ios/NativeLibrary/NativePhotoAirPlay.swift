#if canImport(UIKit)
import UIKit
import AVKit
import ImageIO
import UniformTypeIdentifiers

/** A public share action routes photos and movies through AVKit. */
@MainActor final class NativeMediaAirPlayActivity: UIActivity {
    static let willStop = Notification.Name("ImadeoMediaAirPlayWillStop")
    static let willBegin = Notification.Name("ImadeoMediaAirPlayWillBegin")
    private var images: [UIImage] = []
    private var movies: SharedAirPlayMovies?
    private var preparationError: Error?
    override var activityType: UIActivity.ActivityType? { UIActivity.ActivityType("app.imadeo.photo-airplay") }
    override var activityTitle: String? { "AirPlay" }
    override var activityImage: UIImage? { UIImage(systemName: "airplay.video") }
    override class var activityCategory: UIActivity.Category { .action }
    override func canPerform(withActivityItems items: [Any]) -> Bool {
        let photos = items.contains { $0 is UIImage || ($0 as? URL).map(Self.isImage) == true }
        let videos = items.contains { ($0 as? URL).map(Self.isMovie) == true }
        return photos != videos
    }
    private static func isImage(_ url: URL) -> Bool {
        url.isFileURL && UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
    private static func isMovie(_ url: URL) -> Bool {
        url.isFileURL && UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true
    }
    override func prepare(withActivityItems items: [Any]) {
        NotificationCenter.default.post(name: Self.willBegin, object: nil)
        movies = nil; preparationError = nil
        let urls = items.compactMap { $0 as? URL }.filter(Self.isMovie)
        if !urls.isEmpty {
            do { movies = try SharedAirPlayMovies(urls: urls) }
            catch { preparationError = error }
        }
        images = items.compactMap { item in
            if let image = item as? UIImage { return image }
            guard let url = item as? URL, Self.isImage(url), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1920] as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }
    }
    override var activityViewController: UIViewController? {
        let viewer = MediaAirPlayController(images: images, movies: movies, preparationError: preparationError)
        viewer.onFinish = { [weak self] in self?.activityDidFinish(true) }
        let navigation = UINavigationController(rootViewController: viewer)
        navigation.overrideUserInterfaceStyle = .dark; navigation.view.tintColor = LibraryTheme.text
        navigation.view.backgroundColor = LibraryTheme.viewer; navigation.navigationBar.prefersLargeTitles = false
        return navigation
    }
}

@MainActor final class MediaAirPlayController: UIViewController {
    private let images: [UIImage]
    private let sourceItem: AVPlayerItem?
    private let movies: SharedAirPlayMovies?
    private let preparationError: Error?
    private var preparedMovies: [NativeAirPlayVideo] = []
    private let playerController = AVPlayerViewController()
    private var player: AVQueuePlayer?
#if DEBUG
    private var diagnostics: AirPlayDiagnostics?
#endif
    private var looper: AVPlayerLooper?
    private var file: URL?
    private var photoServer: NativeAirPlayFileServer?
    private var sourceCleanup: (() -> Void)?
    private var preparation: Task<Void, Never>?
    var onFinish: (() -> Void)?
    init(images: [UIImage], movies: SharedAirPlayMovies?, preparationError: Error?, sourceItem: AVPlayerItem? = nil) {
        self.images = images; self.movies = movies; self.preparationError = preparationError; self.sourceItem = sourceItem
        super.init(nibName: nil, bundle: nil)
    }
    static func present(sourceItem: AVPlayerItem, from presenter: UIViewController, cleanup: @escaping () -> Void = {}) {
        NotificationCenter.default.post(name: NativeMediaAirPlayActivity.willBegin, object: nil)
        let viewer = MediaAirPlayController(images: [], movies: nil, preparationError: nil, sourceItem: sourceItem)
        viewer.sourceCleanup = cleanup
        let navigation = UINavigationController(rootViewController: viewer)
        navigation.overrideUserInterfaceStyle = .dark; navigation.view.tintColor = LibraryTheme.text
        navigation.view.backgroundColor = LibraryTheme.viewer; navigation.navigationBar.prefersLargeTitles = false
        viewer.onFinish = { [weak navigation] in navigation?.dismiss(animated: true) }
        presenter.present(navigation, animated: true)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { preparation?.cancel(); sourceCleanup?(); if let file { try? FileManager.default.removeItem(at: file) } }
    override func viewDidLoad() {
        super.viewDidLoad(); overrideUserInterfaceStyle = .dark; view.backgroundColor = LibraryTheme.viewer
        title = "AirPlay"; navigationItem.largeTitleDisplayMode = .never
        let heading = UILabel(); heading.text = "AirPlay"; heading.font = .preferredFont(forTextStyle: .headline); heading.textColor = LibraryTheme.text; navigationItem.titleView = heading
        let route = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44)); route.prioritizesVideoDevices = true
        route.tintColor = NativeMediaViewerStyle.mediaBadgeTint; route.activeTintColor = NativeMediaViewerStyle.mediaBadgeTint
        let done = UIBarButtonItem(title: "Stop AirPlay", primaryAction: UIAction { [weak self] _ in self?.finish() })
        navigationItem.leftBarButtonItem = done
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: route)
        NativeMediaViewerStyle.installCanvas(playerController, in: self)
        playerController.allowsPictureInPicturePlayback = false; playerController.showsPlaybackControls = movies != nil || sourceItem != nil
        let spinner = UIActivityIndicatorView(style: .large); spinner.center = view.center; spinner.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]; view.addSubview(spinner); spinner.startAnimating()
        preparation = Task { [weak self] in
            guard let self else { return }
            do {
                if let preparationError { throw preparationError }
                NativeInlineVideoController.configureAudioSession()
                let player = AVQueuePlayer(); player.allowsExternalPlayback = true; player.usesExternalPlaybackWhileExternalScreenIsActive = true
                self.player = player
#if DEBUG
                diagnostics = AirPlayDiagnostics(player: player, scope: movies == nil && sourceItem == nil ? "shared-photo" : "shared-video")
#endif
                if let sourceItem {
                    let prepared = try await NativeAirPlayVideo.render(sourceItem)
                    try Task.checkCancellation(); preparedMovies.append(prepared)
#if DEBUG
                    if ProcessInfo.processInfo.environment["IMADEO_AIRPLAY_TEST_URL"] != nil { looper = AVPlayerLooper(player: player, templateItem: prepared.item) }
                    else { player.insert(prepared.item, after: nil) }
#else
                    player.insert(prepared.item, after: nil)
#endif
                } else if let movies {
                    for url in movies.urls {
                        let prepared = try await NativeAirPlayVideo.render(AVPlayerItem(url: url))
                        try Task.checkCancellation()
                        preparedMovies.append(prepared); player.insert(prepared.item, after: nil)
                    }
                } else {
                    let file = try await PhotoAirPlayMovie.create(images: images)
                    guard !Task.isCancelled else { try? FileManager.default.removeItem(at: file); return }
                    self.file = file
                    photoServer = try await NativeAirPlayFileServer.start(file: file)
                    looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: photoServer?.url ?? file))
                }
                playerController.player = player; player.play(); spinner.removeFromSuperview()
                playerController.view.accessibilityIdentifier = movies == nil && sourceItem == nil ? "photo-airplay-playing" : "video-airplay-playing"
            } catch {
                spinner.removeFromSuperview()
                guard !Task.isCancelled else { return }
                let alert = UIAlertController(title: "Unable to AirPlay media", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.onFinish?() }); present(alert, animated: true)
            }
        }
    }
    private func finish() { stopPlayback(); onFinish?() }
    private func stopPlayback() {
        preparation?.cancel(); player?.pause(); player?.allowsExternalPlayback = false
        looper?.disableLooping(); looper = nil; playerController.player = nil; player?.removeAllItems(); player = nil
        preparedMovies.removeAll(); photoServer = nil
        sourceCleanup?(); sourceCleanup = nil
#if DEBUG
        diagnostics = nil
#endif
        if let file { try? FileManager.default.removeItem(at: file); self.file = nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true { stopPlayback() }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true { stopPlayback() }
    }

}

/** Own source copies while the share sheet cleans up its exported originals. */
final class SharedAirPlayMovies {
    let urls: [URL]
    private let directory: URL
    init(urls: [URL]) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("imadeo-airplay-source-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            self.urls = try urls.enumerated().map { index, source in
                let destination = directory.appendingPathComponent("\(index).\(source.pathExtension)")
                try FileManager.default.copyItem(at: source, to: destination); return destination
            }
            self.directory = directory
        } catch { try? FileManager.default.removeItem(at: directory); throw error }
    }
    deinit { try? FileManager.default.removeItem(at: directory) }
}

/** Fit every image, including portrait photos, in a standard AirPlay-compatible H.264 canvas. */
enum PhotoAirPlayMovie {
    static func create(images: [UIImage]) async throws -> URL {
        let work = Task.detached(priority: .userInitiated) {
            guard !images.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("imadeo-photo-airplay-\(UUID().uuidString).mp4")
            do {
                let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080, AVVideoCompressionPropertiesKey: [AVVideoExpectedSourceFrameRateKey: 30, AVVideoMaxKeyFrameIntervalKey: 60, AVVideoProfileLevelKey: AVVideoProfileLevelH264MainAutoLevel]])
                let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 1920, kCVPixelBufferHeightKey as String: 1080, kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true])
                writer.add(input)
                guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                writer.startSession(atSourceTime: .zero)
                for (index, image) in images.enumerated() {
                    try Task.checkCancellation()
                    var optional: CVPixelBuffer?
                    guard let pool = adaptor.pixelBufferPool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &optional) == kCVReturnSuccess, let buffer = optional else { throw CocoaError(.fileWriteUnknown) }
                    CVPixelBufferLockBaseAddress(buffer, [])
                    guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 1920, height: 1080, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { CVPixelBufferUnlockBaseAddress(buffer, []); throw CocoaError(.fileWriteUnknown) }
                    context.setFillColor(LibraryTheme.viewer.cgColor); context.fill(CGRect(x: 0, y: 0, width: 1920, height: 1080))
                    let scale = min(1920 / image.size.width, 1080 / image.size.height)
                    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    context.translateBy(x: 0, y: 1080); context.scaleBy(x: 1, y: -1)
                    UIGraphicsPushContext(context); image.draw(in: CGRect(x: (1920 - size.width) / 2, y: (1080 - size.height) / 2, width: size.width, height: size.height)); UIGraphicsPopContext()
                    CVPixelBufferUnlockBaseAddress(buffer, [])
                    // Each photo remains visible for ten seconds at a standard 30 fps.
                    for frame in 0..<300 {
                        while !input.isReadyForMoreMediaData {
                            try Task.checkCancellation()
                            guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                            try await Task.sleep(nanoseconds: 10_000_000)
                        }
                        guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index * 300 + frame), timescale: 30)) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                    }
                }
                writer.endSession(atSourceTime: CMTime(value: Int64(images.count * 10), timescale: 1)); input.markAsFinished()
                await writer.finishWriting()
                guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                return file
            } catch { try? FileManager.default.removeItem(at: file); throw error }
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }
}
#endif
