#if canImport(UIKit)
import UIKit
import Photos
import AVKit

/** Native paging and zoom do not cross a JavaScript bridge or share gesture ownership. */
@MainActor public final class NativePhotoViewer: UIViewController, UIPageViewControllerDataSource,
    UIPageViewControllerDelegate, NativeAirPlayViewerHost {
    private let dateTitle = ViewerDateTitle()
    private var assets: [PHAsset]
    private var index: Int
    private let host: NativeLibraryHost
    private let pages = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
    private let images = PHCachingImageManager()
    private let strip = PhotoFilmstrip()
    private var stripBottom: NSLayoutConstraint?
    private var airPlayActive = false
    private var chromeHidden = false
    private var pageTransitioning = false
    private var queuedIndex: Int?
    public init(assets: [PHAsset], start: Int, host: NativeLibraryHost) {
        self.assets = assets; self.index = min(max(0, start), max(0, assets.count - 1)); self.host = host
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func viewDidLoad() {
        super.viewDidLoad(); overrideUserInterfaceStyle = .dark; view.backgroundColor = LibraryTheme.viewer
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.titleView = dateTitle
        pages.dataSource = self; pages.delegate = self
        NativeMediaViewerStyle.installCanvas(pages, in: self)
        strip.requestImage = { [weak self] at, completion in
            guard let self, self.assets.indices.contains(at) else { return nil }
            let options = PHImageRequestOptions(); options.deliveryMode = .opportunistic; options.resizeMode = .fast; options.isNetworkAccessAllowed = true
            let request = self.images.requestImage(for: self.assets[at], targetSize: CGSize(width: 108, height: 96), contentMode: .aspectFill, options: options) { result, _ in completion(result) }
            return { [weak self] in self?.images.cancelImageRequest(request) }
        }
        strip.onSelect = { [weak self] at in self?.show(at, animated: false) }
        stripBottom = NativeMediaViewerStyle.installFilmstrip(strip, in: self)
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        navigationItem.leftBarButtonItem?.accessibilityLabel = "Close"
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "media-viewer-close"
        show(index, animated: false)
    }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.overrideUserInterfaceStyle = .dark; navigationController?.navigationBar.prefersLargeTitles = false; navigationController?.view.tintColor = LibraryTheme.text; navigationController?.setNavigationBarHidden(false, animated: false); updateActions() }
    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        NativeMediaViewerStyle.layoutFilmstrip(stripBottom, in: self)
    }
    func setAirPlayActive(_ active: Bool) { airPlayActive = active; updateActions() }
    func stopAirPlay() {
        NotificationCenter.default.post(name: NativeMediaAirPlayActivity.willStop, object: nil)
        (pages.viewControllers?.first as? NativeMediaPage)?.stopPlayback()
        dismiss(animated: true)
    }
    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true { (pages.viewControllers?.first as? NativeMediaPage)?.stopPlayback() }
    }
    private func page(_ at: Int) -> NativeMediaPage? {
        guard assets.indices.contains(at) else { return nil }
        let page = NativeMediaPage(asset: assets[at], index: at, autoplay: host.autoplayVideos)
        page.onZoomChanged = { [weak self] zoomed in
            self?.pages.view.subviews.compactMap { $0 as? UIScrollView }.forEach { $0.isScrollEnabled = !zoomed }
        }
        page.onVideoActive = { [weak self] in self?.setChromeHidden(false) }
        page.onVideoChromeHiddenChange = { [weak self] hidden in self?.setChromeHidden(hidden) }
        page.onTap = { [weak self] in
            guard let self else { return }; self.setChromeHidden(!self.chromeHidden)
        }
        return page
    }
    private func setChromeHidden(_ hidden: Bool) {
        chromeHidden = hidden
        strip.isHidden = hidden
        navigationController?.setNavigationBarHidden(hidden, animated: !UIAccessibility.isReduceMotionEnabled)
        navigationController?.setToolbarHidden(hidden, animated: !UIAccessibility.isReduceMotionEnabled)
    }
    private func show(_ at: Int, animated: Bool) {
        if pageTransitioning { queuedIndex = at; return }
        guard let next = page(at) else { return }
        let direction: UIPageViewController.NavigationDirection = at >= index ? .forward : .reverse
        pages.view.subviews.compactMap { $0 as? UIScrollView }.forEach { $0.isScrollEnabled = true }
        index = at; if assets[at].mediaType == .video { setChromeHidden(false) }; pages.setViewControllers([next], direction: direction, animated: animated)
        updateActions(); strip.update(count: assets.count, selection: index)
    }
    private func updateActions() {
        guard assets.indices.contains(index) else { return }
        let asset = assets[index]
        let share = UIAction(title: "Share original", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            guard let self else { return }; NativePhotoSharing.share([asset], from: self, source: self.navigationController?.toolbar ?? self.view)
        }
        let backedUp = host.uploadedIDs.contains(asset.localIdentifier)
        let backup = UIAction(title: backedUp ? "Already on \(host.serverName)" : "Back up now", image: UIImage(systemName: backedUp ? "checkmark.icloud" : "icloud.and.arrow.up")) { [weak self] _ in
            guard let self else { return }
            if backedUp { showLibraryMessage("This photo is already on \(self.host.serverName).", on: self); return }
            self.navigationController?.pushViewController(NativeBackupViewController(host: self.host, ids: [asset.localIdentifier]), animated: true)
        }
        let details = UIAction(title: "Details", image: UIImage(systemName: "info.circle")) { [weak self] _ in
            guard let self else { return }
            let text = [PHAssetResource.assetResources(for: asset).first?.originalFilename, asset.creationDate?.formatted(date: .long, time: .shortened), "\(asset.pixelWidth) × \(asset.pixelHeight)", asset.mediaType == .video ? "\(Int(asset.duration)) seconds" : "Photo", backedUp ? "Backed up to \(self.host.serverName)" : "Not backed up"].compactMap { $0 }.joined(separator: "\n")
            showLibraryMessage(text, title: "Details", on: self)
        }
        let remove = UIAction(title: "Remove from this phone", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
            guard let self else { return }
            NativePhotoSharing.delete([asset], host: self.host, from: self) { [weak self] in
                guard let self else { return }; self.assets.removeAll { $0.localIdentifier == asset.localIdentifier }
                if self.assets.isEmpty { self.dismiss(animated: true) } else { self.show(min(self.index, self.assets.count - 1), animated: false) }
            }
        }
        title = nil
        dateTitle.set(date: asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "Photo", time: asset.creationDate?.formatted(date: .omitted, time: .shortened) ?? "\(index + 1) of \(assets.count)")
        navigationItem.prompt = nil
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .action, primaryAction: share)
        navigationItem.rightBarButtonItem?.accessibilityLabel = "Share original"
        if asset.mediaType == .video {
            let airPlay = UIBarButtonItem(image: UIImage(systemName: "airplay.video"), primaryAction: UIAction { [weak self] _ in
                guard let self else { return }
                (self.pages.viewControllers?.first as? NativeMediaPage)?.presentAirPlay()
            })
            airPlay.accessibilityLabel = "AirPlay"; navigationItem.rightBarButtonItems = [navigationItem.rightBarButtonItem!, airPlay]
        }
        NativeMediaViewerStyle.installStopControl(on: self, active: airPlayActive) { [weak self] in self?.stopAirPlay() }
        let favorite = UIAction { [weak self] _ in
            PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest(for: asset).isFavorite = !asset.isFavorite } completionHandler: { _, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let error { showLibraryMessage(error.localizedDescription, on: self) }
                    if let fresh = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject, let at = self.assets.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) { self.assets[at] = fresh; self.updateActions() }
                }
            }
        }
        toolbarItems = NativeMediaViewerStyle.toolbar(favorite: favorite, isFavorite: asset.isFavorite, details: details,
            utility: NativeMediaViewerStyle.item(backedUp ? "checkmark.icloud" : "icloud.and.arrow.up", "Back up now", backup), remove: remove, removeLabel: "Remove from this phone")
        navigationController?.setToolbarHidden(chromeHidden, animated: false)
    }
    public func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? { guard let page = controller as? NativeMediaPage else { return nil }; return self.page(page.index - 1) }
    public func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? { guard let page = controller as? NativeMediaPage else { return nil }; return self.page(page.index + 1) }
    public func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
        pageTransitioning = true
        if (pendingViewControllers.first as? NativeMediaPage)?.asset.mediaType == .video { setChromeHidden(false) }
    }
    public func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        pageTransitioning = false
        if let queuedIndex { self.queuedIndex = nil; show(queuedIndex, animated: false); return }
        guard completed, let current = pages.viewControllers?.first as? NativeMediaPage else { return }
        index = current.index; if assets[index].mediaType == .video { setChromeHidden(false) }; updateActions(); strip.update(count: assets.count, selection: index)
    }

}

/** The original compact date/time title, hosted in the native navigation bar. */
@MainActor private final class NativeMediaPage: UIViewController, UIScrollViewDelegate {
    let index: Int
    let asset: PHAsset
    let autoplay: Bool
    var onTap: (() -> Void)?
    var onVideoActive: (() -> Void)?
    var onVideoChromeHiddenChange: ((Bool) -> Void)?
    var onZoomChanged: ((Bool) -> Void)?
    private var isActive = false
    private let scroll = PhotoZoomScrollView()
    private var image: UIImageView { scroll.photo }
    private let spinner = UIActivityIndicatorView(style: .large)
    private var request: PHImageRequestID = PHInvalidImageRequestID
    private let manager = PHImageManager.default()
    private var video: NativeInlineVideoController?
    private var preparedVideo: NativeAirPlayVideo?
#if DEBUG
    private var diagnosticLooper: AVPlayerLooper?
#endif
    private var videoTask: Task<Void, Never>?
    private var attemptedAirPlayRecovery = false
    private var requestedSize = CGSize.zero
    init(asset: PHAsset, index: Int, autoplay: Bool) { self.asset = asset; self.index = index; self.autoplay = autoplay; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { videoTask?.cancel(); if request != PHInvalidImageRequestID { manager.cancelImageRequest(request) } }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = LibraryTheme.viewer
        scroll.delegate = self; scroll.minimumZoomScale = 1; scroll.maximumZoomScale = 5; scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false; scroll.showsHorizontalScrollIndicator = false
        image.isAccessibilityElement = true; image.accessibilityLabel = "Photo"; image.accessibilityIdentifier = "viewer-image"
        image.contentMode = .scaleAspectFit; view.addSubview(scroll); view.addSubview(spinner)
        spinner.startAnimating()
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped)); scroll.addGestureRecognizer(tap)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:))); double.numberOfTapsRequired = 2; scroll.addGestureRecognizer(double); tap.require(toFail: double)
        if asset.mediaType == .video {
            let options = PHVideoRequestOptions(); options.isNetworkAccessAllowed = true
            request = manager.requestPlayerItem(forVideo: asset, options: options) { [weak self] item, info in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    guard let item else { self.spinner.stopAnimating(); self.showFailure(info); return }
                    self.videoTask = Task { @MainActor [weak self] in
                        do {
                            let prepared = try await NativeAirPlayVideo.prepare(item)
                            guard let self, !Task.isCancelled else { return }
                            self.preparedVideo = prepared; self.spinner.stopAnimating()
                            let playback: AVPlayer
#if DEBUG
                            if ProcessInfo.processInfo.environment["IMADEO_AIRPLAY_TEST_URL"] != nil {
                                let queue = AVQueuePlayer(); self.diagnosticLooper = AVPlayerLooper(player: queue, templateItem: prepared.item); playback = queue
                            } else { playback = AVPlayer(playerItem: prepared.item) }
#else
                            playback = AVPlayer(playerItem: prepared.item)
#endif
                            let player = NativeInlineVideoController(player: playback, allowsRouting: false)
                            player.onExternalPlaybackRequested = { [weak self] in self?.recoverAirPlay(item) }
                            player.onChromeHiddenChange = { [weak self] hidden in self?.onVideoChromeHiddenChange?(hidden) }
                            player.onExternalPlaybackFailure = { [weak self] in self?.recoverAirPlay(item) }
                            self.addChild(player); self.view.insertSubview(player.view, belowSubview: self.spinner); player.didMove(toParent: self)
                            player.view.accessibilityViewIsModal = false; self.video = player; self.view.setNeedsLayout()
                            if self.isActive && self.autoplay { player.player?.play() }
#if DEBUG
                            if ProcessInfo.processInfo.environment["IMADEO_AIRPLAY_TEST_URL"] != nil { player.player?.play() }
#endif
                        } catch {
                            guard let self, !Task.isCancelled else { return }
                            self.spinner.stopAnimating(); self.showFailure([PHImageErrorKey: error])
                        }
                    }
                }
            }
        }
    }
    private func recoverAirPlay(_ original: AVPlayerItem) {
        guard !attemptedAirPlayRecovery, preparedVideo?.isRendered != true else { return }
        attemptedAirPlayRecovery = true
        let position = video?.player?.currentTime() ?? .zero
        spinner.startAnimating()
        videoTask = Task { @MainActor [weak self] in
            do {
                let prepared = try await NativeAirPlayVideo.render(original)
                guard let self, !Task.isCancelled, let controller = self.video else { return }
                let player: AVPlayer
#if DEBUG
                if ProcessInfo.processInfo.environment["IMADEO_AIRPLAY_TEST_URL"] != nil {
                    diagnosticLooper?.disableLooping()
                    let queue = AVQueuePlayer(); diagnosticLooper = AVPlayerLooper(player: queue, templateItem: prepared.item); player = queue
                } else { player = AVPlayer(playerItem: prepared.item) }
#else
                player = AVPlayer(playerItem: prepared.item)
#endif
                controller.replacePlayer(player)
                self.preparedVideo = prepared; self.spinner.stopAnimating()
                if position.isNumeric { await player.seek(to: position) }
                if self.isActive { player.play() }
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.spinner.stopAnimating(); self.showFailure([PHImageErrorKey: error])
            }
        }
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); isActive = true; if asset.mediaType == .video { onVideoActive?() }; if autoplay { video?.player?.play() } }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        video?.recordState("page-will-disappear fullscreen=\(video?.isPresentingFullscreen == true) dismissing=\(isBeingDismissed) parentDismissing=\(navigationController?.isBeingDismissed == true)")
        // Entering AVKit full screen removes the inline presenting view. The
        // same player must keep running throughout that system transition.
        guard video?.isPresentingFullscreen != true else { return }
        isActive = false; video?.player?.pause()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews(); scroll.frame = view.bounds
        video?.view.frame = view.bounds
        spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        scroll.setNeedsLayout(); scroll.layoutIfNeeded()
        guard asset.mediaType != .video, view.bounds.width > 0, view.bounds.size != requestedSize else { return }
        requestedSize = view.bounds.size
        if request != PHInvalidImageRequestID { manager.cancelImageRequest(request) }
        let options = PHImageRequestOptions(); options.isNetworkAccessAllowed = true; options.deliveryMode = .opportunistic
        let scale = view.traitCollection.displayScale
        request = manager.requestImage(for: asset, targetSize: CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale), contentMode: .aspectFit, options: options) { [weak self] result, info in
            guard let self else { return }
            if let result { self.image.image = result; self.view.setNeedsLayout(); self.spinner.stopAnimating() }
            else if info?[PHImageCancelledKey] as? Bool != true { self.spinner.stopAnimating(); self.showFailure(info) }
        }
    }
    func presentAirPlay() {
        guard let item = video?.player?.currentItem else { return }
        MediaAirPlayController.present(sourceItem: item, from: self)
    }
    func stopPlayback() {
        videoTask?.cancel(); video?.stop(); preparedVideo = nil; isActive = false
#if DEBUG
        diagnosticLooper?.disableLooping(); diagnosticLooper = nil
#endif
    }
    private func showFailure(_ info: [AnyHashable: Any]?) {
        let label = UILabel(); label.numberOfLines = 0; label.textAlignment = .center; label.textColor = LibraryTheme.text
        label.text = (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "Photos could not load this original. Check iCloud and your connection, then reopen the photo."
        label.frame = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 24, dy: 60); label.autoresizingMask = [.flexibleWidth, .flexibleHeight]; view.addSubview(label)
    }
    func viewForZooming(in scrollView: UIScrollView) -> UIView? { image }
    func scrollViewDidZoom(_ scrollView: UIScrollView) { onZoomChanged?(scrollView.zoomScale > 1.01) }
    @objc private func tapped() { onTap?() }
    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if scroll.zoomScale > 1 { scroll.setZoomScale(1, animated: !UIAccessibility.isReduceMotionEnabled) }
        else { let point = tap.location(in: image); let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5); scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: !UIAccessibility.isReduceMotionEnabled) }
    }
}
#endif
