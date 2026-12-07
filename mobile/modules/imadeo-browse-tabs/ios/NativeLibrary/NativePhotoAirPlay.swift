#if canImport(UIKit)
import UIKit
import AVKit
import ImageIO
import UniformTypeIdentifiers

/** A public share action streams still photos using AVKit's video AirPlay route. */
@MainActor final class NativePhotoAirPlayActivity: UIActivity {
    private var images: [UIImage] = []
    override var activityType: UIActivity.ActivityType? { UIActivity.ActivityType("app.imadeo.photo-airplay") }
    override var activityTitle: String? { "AirPlay" }
    override var activityImage: UIImage? { UIImage(systemName: "airplay.video") }
    override class var activityCategory: UIActivity.Category { .action }
    override func canPerform(withActivityItems items: [Any]) -> Bool {
        items.contains { $0 is UIImage || ($0 as? URL).map(Self.isImage) == true }
    }
    private static func isImage(_ url: URL) -> Bool {
        url.isFileURL && UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }
    override func prepare(withActivityItems items: [Any]) {
        images = items.compactMap { item in
            if let image = item as? UIImage { return image }
            guard let url = item as? URL, Self.isImage(url), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 1920] as CFDictionary) else { return nil }
            return UIImage(cgImage: image)
        }
    }
    override var activityViewController: UIViewController? {
        let viewer = PhotoAirPlayController(images: images)
        viewer.onFinish = { [weak self] in self?.activityDidFinish(true) }
        let navigation = UINavigationController(rootViewController: viewer)
        navigation.overrideUserInterfaceStyle = .dark; navigation.view.tintColor = LibraryTheme.text
        navigation.view.backgroundColor = LibraryTheme.viewer; navigation.navigationBar.prefersLargeTitles = false
        return navigation
    }
}

@MainActor private final class PhotoAirPlayController: UIViewController {
    private let images: [UIImage]
    private let playerController = AVPlayerViewController()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var file: URL?
    private var preparation: Task<Void, Never>?
    var onFinish: (() -> Void)?
    init(images: [UIImage]) { self.images = images; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { preparation?.cancel(); if let file { try? FileManager.default.removeItem(at: file) } }
    override func viewDidLoad() {
        super.viewDidLoad(); overrideUserInterfaceStyle = .dark; view.backgroundColor = LibraryTheme.viewer
        title = "AirPlay"; navigationItem.largeTitleDisplayMode = .never
        let heading = UILabel(); heading.text = "AirPlay"; heading.font = .preferredFont(forTextStyle: .headline); heading.textColor = LibraryTheme.text; navigationItem.titleView = heading
        let route = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 44, height: 44)); route.prioritizesVideoDevices = true
        route.tintColor = LibraryTheme.text; route.activeTintColor = LibraryTheme.primary
        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.onFinish?() })
        navigationItem.leftBarButtonItem = done
        navigationItem.rightBarButtonItem = UIBarButtonItem(customView: route)
        NativeMediaViewerStyle.installCanvas(playerController, in: self)
        playerController.allowsPictureInPicturePlayback = false; playerController.showsPlaybackControls = false
        let spinner = UIActivityIndicatorView(style: .large); spinner.center = view.center; spinner.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]; view.addSubview(spinner); spinner.startAnimating()
        preparation = Task { [weak self] in
            guard let self else { return }
            do {
                let file = try await PhotoAirPlayMovie.create(images: images)
                guard !Task.isCancelled else { try? FileManager.default.removeItem(at: file); return }
                self.file = file
                NativeInlineVideoController.configureAudioSession()
                let player = AVQueuePlayer(); player.allowsExternalPlayback = true; player.usesExternalPlaybackWhileExternalScreenIsActive = true
                self.player = player; looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: file))
                playerController.player = player; player.play(); spinner.removeFromSuperview()
                playerController.view.accessibilityIdentifier = "photo-airplay-playing"
            } catch {
                spinner.removeFromSuperview()
                guard !Task.isCancelled else { return }
                let alert = UIAlertController(title: "Unable to AirPlay photo", message: error.localizedDescription, preferredStyle: .alert)
                alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.onFinish?() }); present(alert, animated: true)
            }
        }
    }
    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed || navigationController?.isBeingDismissed == true else { return }
        preparation?.cancel(); player?.pause(); looper?.disableLooping(); playerController.player = nil; player?.removeAllItems()
        if let file { try? FileManager.default.removeItem(at: file); self.file = nil }
    }
}

/** Fit every image, including portrait photos, in a standard AirPlay-compatible H.264 canvas. */
enum PhotoAirPlayMovie {
    static func create(images: [UIImage]) async throws -> URL {
        let work = Task.detached(priority: .userInitiated) {
            guard !images.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("imadeo-photo-airplay-\(UUID().uuidString).mp4")
            do {
                let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
                let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 1920, AVVideoHeightKey: 1080])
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
                    // Repeat at 1 fps: each photo remains visible for ten seconds, then the sequence loops.
                    for second in 0..<10 {
                        while !input.isReadyForMoreMediaData {
                            try Task.checkCancellation()
                            guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                            try await Task.sleep(nanoseconds: 10_000_000)
                        }
                        guard adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index * 10 + second), timescale: 1)) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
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
