import SwiftUI
import AVKit
import ImageIO
import Photos

extension API {
    func download(_ path: String, filename: String) async throws -> URL {
        let expected = snapshot().2; let token = try await freshToken()
        guard snapshot().2 == expected else { throw APIError(409, "The selected session changed.") }
        func get(_ token: String) async throws -> (URL, HTTPURLResponse) {
            var request = URLRequest(url: try url(path)); request.timeoutInterval = 3600
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization"); request.setValue("native", forHTTPHeaderField: "x-imadeo-client")
            let config = URLSessionConfiguration.ephemeral; config.httpShouldSetCookies = false
            let (file, response) = try await URLSession(configuration: config).download(for: request); return (file, response as! HTTPURLResponse)
        }
        var pair = try await get(token)
        if pair.1.statusCode == 401 { try? FileManager.default.removeItem(at: pair.0); pair = try await get(freshToken(force: true)) }
        guard (200..<300).contains(pair.1.statusCode) else { try? FileManager.default.removeItem(at: pair.0); throw APIError(pair.1.statusCode, "The original could not be downloaded.") }
        guard snapshot().2 == expected else { try? FileManager.default.removeItem(at: pair.0); throw APIError(409, "The selected session changed.") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString); try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let safe = filename.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "\\", with: "_")
        let target = directory.appendingPathComponent(safe.isEmpty ? "original" : safe); try FileManager.default.moveItem(at: pair.0, to: target); return target
    }
}
@MainActor final class NativeImages {
    static let shared = NativeImages()
    let cache = NSCache<NSString, UIImage>()
    private var epoch = 0
    init() { cache.totalCostLimit = 80 * 1024 * 1024 }
    func clear() { epoch += 1; cache.removeAllObjects() }
    func image(_ path: String, maxSize: Int = 640) async throws -> UIImage {
        let expected = epoch
        let snapshot = await API.shared.snapshot(); let key = "\(snapshot.0):\(snapshot.1):\(snapshot.2):\(path):\(maxSize)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let data = try await API.shared.request(path); try Task.checkCancellation()
        let image: UIImage? = await Task.detached {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxSize, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        guard let image else { throw APIError(0, "This photo could not be decoded.") }
        guard epoch == expected else { throw CancellationError() }
        cache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height * 4)); return image
    }
}
struct ServerThumbnail: View {
    let path: String
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View { GeometryReader { bounds in ZStack {
        Color(uiColor: LibraryTheme.surface)
        if let image { Image(uiImage: image).resizable().scaledToFill() }
        else if failed { Image(systemName: "photo.badge.exclamationmark").foregroundStyle(.secondary) }
        else { ProgressView() }
    }.frame(width: bounds.size.width, height: bounds.size.height).clipped() }.contentShape(Rectangle()).task(id: path) { image = nil; failed = false; do { image = try await NativeImages.shared.image(path) } catch { if !Task.isCancelled { failed = true } } } }
}
struct ActivityFiles: Identifiable { let id = UUID(); let files: [URL] }
struct ShareActivity: UIViewControllerRepresentable {
    let files: [URL]
    func makeCoordinator() -> Coordinator { Coordinator(files: files) }
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: files, applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in MediaExport.clean(files) }; return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
    static func dismantleUIViewController(_ controller: UIActivityViewController, coordinator: Coordinator) { MediaExport.clean(coordinator.files) }
    final class Coordinator { let files: [URL]; init(files: [URL]) { self.files = files } }
}
enum MediaExport {
    static func original(_ item: Item) async throws -> URL { try await API.shared.download("/assets/\(item.id)/download", filename: item["originalFileName"].text) }
    static func save(_ file: URL, video: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw APIError(0, "Allow Photos access to save this original.") }
        try await PHPhotoLibrary.shared().performChanges { if video { PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file) } else { PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: file) } }
    }
    static func clean(_ files: [URL]) { for file in files { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) } }
}
/** Layout follows the pager's final bounds, including rotation and hiding viewer chrome. */
final class PhotoZoomScrollView: UIScrollView {
    let photo = UIImageView()
    override init(frame: CGRect) { super.init(frame: frame); photo.contentMode = .scaleAspectFit; addSubview(photo); photo.isAccessibilityElement = true; photo.accessibilityLabel = "Photo"; photo.accessibilityIdentifier = "viewer-image" }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1 {
            let canvas = bounds.inset(by: UIEdgeInsets(top: safeAreaInsets.top + 68, left: 0, bottom: safeAreaInsets.bottom + 116, right: 0))
            if let size = photo.image?.size, size.width > 0, size.height > 0 {
                let scale = min(canvas.width / size.width, canvas.height / size.height)
                let fitted = CGSize(width: size.width * scale, height: size.height * scale)
                photo.frame = CGRect(x: canvas.midX - fitted.width / 2, y: canvas.maxY - fitted.height, width: fitted.width, height: fitted.height)
            } else { photo.frame = canvas }
            contentSize = bounds.size
        }
    }
}
struct ZoomImage: UIViewRepresentable {
    let image: UIImage
    var onTap: (() -> Void)?
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> PhotoZoomScrollView {
        let scroll = PhotoZoomScrollView(); scroll.delegate = context.coordinator; scroll.minimumZoomScale = 1; scroll.maximumZoomScale = 5
        scroll.contentInsetAdjustmentBehavior = .never; scroll.showsHorizontalScrollIndicator = false; scroll.showsVerticalScrollIndicator = false
        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:))); double.numberOfTapsRequired = 2; scroll.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap)); single.require(toFail: double); scroll.addGestureRecognizer(single)
        return scroll
    }
    func updateUIView(_ scroll: PhotoZoomScrollView, context: Context) { scroll.photo.image = image; context.coordinator.onTap = onTap; scroll.setNeedsLayout() }
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var onTap: (() -> Void)?
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? PhotoZoomScrollView)?.photo }
        @objc func singleTap() { onTap?() }
        @objc func doubleTap(_ gesture: UITapGestureRecognizer) { guard let scroll = gesture.view as? UIScrollView else { return }; scroll.setZoomScale(scroll.zoomScale > 1 ? 1 : 2.5, animated: !UIAccessibility.isReduceMotionEnabled) }
    }
}
@MainActor final class NativePlayback: ObservableObject {
    @Published var player: AVPlayer?
    @Published var error: String?
    private var observation: NSKeyValueObservation?
    private var epoch = 0
    func open(_ item: Item, autoplay: Bool) async {
        epoch += 1; let current = epoch; error = nil
        await prepare(item, original: false, autoplay: autoplay, epoch: current)
    }
    private func prepare(_ item: Item, original: Bool, autoplay: Bool, epoch: Int) async {
        do {
            let (url, token) = try await API.shared.authorizedMediaURL("/assets/\(item.id)/" + (original ? "original" : "video?quality=transcoded"))
            guard self.epoch == epoch, !Task.isCancelled else { return }
            let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": ["Authorization": "Bearer " + token, "x-imadeo-client": "native"]])
            let entry = AVPlayerItem(asset: asset)
            observation = entry.observe(\.status, options: [.new]) { [weak self] entry, _ in
                guard entry.status == .failed else { return }
                Task { @MainActor in
                    guard let self, self.epoch == epoch else { return }
                    if original { self.error = "This video could not be played. Check your connection and try again." }
                    else { await self.prepare(item, original: true, autoplay: autoplay, epoch: epoch) }
                }
            }
            player?.pause(); player = AVPlayer(playerItem: entry)
            if autoplay { player?.play() }
        } catch { if self.epoch == epoch, !Task.isCancelled { self.error = error.localizedDescription } }
    }
    func stop() { epoch += 1; player?.pause(); player = nil; observation = nil }
}
struct RemoteMediaPage: View {
    let item: Item
    let active: Bool
    var onTap: (() -> Void)?
    @EnvironmentObject var store: AppState
    @State private var image: UIImage?
    @StateObject private var playback = NativePlayback()
    @State private var error: String?
    @State private var retry = 0
    var body: some View { ZStack {
        Color(uiColor: LibraryTheme.viewer)
        if let player = playback.player { InlineVideo(player: player, onTap: onTap).padding(.top, 68).padding(.bottom, 116) }
        else if let image { ZoomImage(image: image, onTap: onTap) }
        else { ProgressView() }
        if let error = error ?? playback.error { VStack { Text(error).foregroundStyle(Color(uiColor: LibraryTheme.text)); Button("Retry") { retry += 1 } }.padding().background(.regularMaterial) }
    }.task(id: "\(item.id)-\(retry)") {
        error = nil
        do {
            if item["type"].text == "VIDEO" {
                await playback.open(item, autoplay: active && store.autoplayVideos)
            } else {
                image = try? await NativeImages.shared.image("/assets/\(item.id)/thumbnail?size=preview", maxSize: 1600)
                do { image = try await NativeImages.shared.image("/assets/\(item.id)/original", maxSize: 3200) }
                catch { if image == nil { throw error } }
            }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }.onChange(of: active) { _, value in if value && store.autoplayVideos { playback.player?.play() } else { playback.player?.pause() } }.onDisappear { playback.stop() }
    }
}
struct AssetDetails: View {
    @EnvironmentObject var store: AppState
    let item: Item
    @State private var value = JSON.null
    var body: some View { Form {
        ForEach([("originalFileName", "Filename"), ("type", "Type"), ("localDateTime", "Taken"), ("createdAt", "Uploaded"), ("duration", "Duration"), ("city", "City"), ("country", "Country"), ("visibility", "Visibility")], id: \.0) { key, title in if !value[key].text.isEmpty { LabeledContent(title, value: value[key].text) } }
        let exif = value["exifInfo"]
        ForEach([("make", "Camera make"), ("model", "Camera model"), ("lensModel", "Lens"), ("iso", "ISO"), ("fNumber", "Aperture"), ("exposureTime", "Exposure"), ("focalLength", "Focal length"), ("exifImageWidth", "Width"), ("exifImageHeight", "Height"), ("fileSizeInByte", "File size")], id: \.0) { key, title in if !exif[key].text.isEmpty { LabeledContent(title, value: exif[key].text) } }
    }.imadeoPage().imadeoTitle("Details").task { value = (try? await store.api.json("/assets/\(item.id)")) ?? item.value } }
}

struct InlineVideo: UIViewControllerRepresentable {
    let player: AVPlayer
    var onTap: (() -> Void)?
    func makeUIViewController(context: Context) -> NativeInlineVideoController { NativeInlineVideoController(player: player) }
    func updateUIViewController(_ view: NativeInlineVideoController, context: Context) { view.replacePlayer(player); view.onToggleChrome = onTap }
}
