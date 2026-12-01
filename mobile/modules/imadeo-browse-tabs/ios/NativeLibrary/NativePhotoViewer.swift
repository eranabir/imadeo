#if canImport(UIKit)
import UIKit
import Photos
import AVKit

/** Native paging and zoom do not cross a JavaScript bridge or share gesture ownership. */
@MainActor public final class NativePhotoViewer: UIViewController, UIPageViewControllerDataSource,
    UIPageViewControllerDelegate, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private let chrome = PhotoViewerChrome()
    private var assets: [PHAsset]
    private var index: Int
    private let host: NativeLibraryHost
    private let pages = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
    private let images = PHCachingImageManager()
    private var strip: UICollectionView!
    private var pendingIndex: Int?
    private var chromeHidden = false
    private var visibleCanvas: [NSLayoutConstraint] = []
    private var fullCanvas: [NSLayoutConstraint] = []
    public init(assets: [PHAsset], start: Int, host: NativeLibraryHost) {
        self.assets = assets; self.index = min(max(0, start), max(0, assets.count - 1)); self.host = host
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func viewDidLoad() {
        super.viewDidLoad(); overrideUserInterfaceStyle = .dark; view.backgroundColor = LibraryTheme.viewer
        pages.dataSource = self; pages.delegate = self
        addChild(pages); view.addSubview(pages.view); pages.didMove(toParent: self); pages.view.translatesAutoresizingMaskIntoConstraints = false
        chrome.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(chrome)
        visibleCanvas = [pages.view.topAnchor.constraint(equalTo: chrome.heading.bottomAnchor, constant: 8), pages.view.bottomAnchor.constraint(equalTo: chrome.stripGlass.topAnchor, constant: -12)]
        fullCanvas = [pages.view.topAnchor.constraint(equalTo: view.topAnchor), pages.view.bottomAnchor.constraint(equalTo: view.bottomAnchor)]
        NSLayoutConstraint.activate(visibleCanvas)
        NSLayoutConstraint.activate([chrome.leadingAnchor.constraint(equalTo: view.leadingAnchor), chrome.trailingAnchor.constraint(equalTo: view.trailingAnchor), chrome.topAnchor.constraint(equalTo: view.topAnchor), chrome.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pages.view.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor), pages.view.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)])
        pages.view.accessibilityIdentifier = "photo-viewer-canvas"
        let layout = UICollectionViewFlowLayout(); layout.scrollDirection = .horizontal; layout.minimumLineSpacing = 2; layout.sectionInset = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        strip = UICollectionView(frame: .zero, collectionViewLayout: layout); strip.backgroundColor = .clear
        strip.dataSource = self; strip.delegate = self; strip.showsHorizontalScrollIndicator = false
        strip.register(NativePhotoCell.self, forCellWithReuseIdentifier: NativePhotoCell.reuseID)
        strip.translatesAutoresizingMaskIntoConstraints = false; chrome.stripGlass.contentView.addSubview(strip)
        NSLayoutConstraint.activate([strip.leadingAnchor.constraint(equalTo: chrome.stripGlass.contentView.leadingAnchor), strip.trailingAnchor.constraint(equalTo: chrome.stripGlass.contentView.trailingAnchor), strip.topAnchor.constraint(equalTo: chrome.stripGlass.contentView.topAnchor), strip.bottomAnchor.constraint(equalTo: chrome.stripGlass.contentView.bottomAnchor)])
        chrome.close.addAction(UIAction { [weak self] _ in self?.dismiss(animated: true) }, for: .touchUpInside)
        show(index, animated: false)
    }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(true, animated: false); updateActions() }
    public override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); centerStrip() }
    private func page(_ at: Int) -> NativeMediaPage? {
        guard assets.indices.contains(at) else { return nil }
        let page = NativeMediaPage(asset: assets[at], index: at, autoplay: host.autoplayVideos)
        page.onZoomChanged = { [weak self] zoomed in
            self?.pages.view.subviews.compactMap { $0 as? UIScrollView }.forEach { $0.isScrollEnabled = !zoomed }
        }
        page.onTap = { [weak self] in
            guard let self else { return }; self.chromeHidden.toggle()
            NSLayoutConstraint.deactivate(self.chromeHidden ? self.visibleCanvas : self.fullCanvas)
            NSLayoutConstraint.activate(self.chromeHidden ? self.fullCanvas : self.visibleCanvas)
            UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2) { self.chrome.alpha = self.chromeHidden ? 0 : 1; self.view.layoutIfNeeded() }
        }
        return page
    }
    private func show(_ at: Int, animated: Bool) {
        guard let next = page(at) else { return }
        let direction: UIPageViewController.NavigationDirection = at >= index ? .forward : .reverse
        pages.view.subviews.compactMap { $0 as? UIScrollView }.forEach { $0.isScrollEnabled = true }
        index = at; pages.setViewControllers([next], direction: direction, animated: animated)
        updateActions(); strip.reloadData(); centerStrip()
    }
    private func centerStrip() {
        guard assets.indices.contains(index), strip.bounds.width > 0 else { return }
        strip.scrollToItem(at: IndexPath(item: index, section: 0), at: .centeredHorizontally, animated: false)
    }
    private func updateActions() {
        guard assets.indices.contains(index) else { return }
        let asset = assets[index]
        title = "\(index + 1) of \(assets.count)"
        navigationItem.prompt = PHAssetResource.assetResources(for: asset).first?.originalFilename
        let share = UIAction(title: "Share original", image: UIImage(systemName: "square.and.arrow.up")) { [weak self] _ in
            guard let self else { return }; NativePhotoSharing.share([asset], from: self, source: self.chrome.toolbarGlass)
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
        chrome.titleLabel.text = asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? "Photo"
        chrome.subtitleLabel.text = asset.creationDate?.formatted(date: .omitted, time: .shortened) ?? "\(index + 1) of \(assets.count)"
        chrome.more.menu = UIMenu(children: [share, backup, details, remove])
        let favorite = UIAction { [weak self] _ in
            PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest(for: asset).isFavorite = !asset.isFavorite } completionHandler: { _, error in
                Task { @MainActor in
                    guard let self else { return }
                    if let error { showLibraryMessage(error.localizedDescription, on: self) }
                    if let fresh = PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).firstObject, let at = self.assets.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) { self.assets[at] = fresh; self.updateActions() }
                }
            }
        }
        chrome.setActions([
            PhotoViewerChrome.action("square.and.arrow.up", label: "Share original", handler: share),
            PhotoViewerChrome.action(asset.isFavorite ? "heart.fill" : "heart", label: asset.isFavorite ? "Remove from Favorites" : "Add to Favorites", handler: favorite),
            PhotoViewerChrome.action("info.circle", label: "Details", handler: details),
            PhotoViewerChrome.action(backedUp ? "checkmark.icloud" : "icloud.and.arrow.up", label: "Back up now", handler: backup),
            PhotoViewerChrome.action("trash", label: "Remove from this phone", handler: remove)
        ])
    }
    public func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? { guard let page = controller as? NativeMediaPage else { return nil }; return self.page(page.index - 1) }
    public func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? { guard let page = controller as? NativeMediaPage else { return nil }; return self.page(page.index + 1) }
    public func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
        guard completed, let current = pages.viewControllers?.first as? NativeMediaPage else { return }
        index = current.index; updateActions(); strip.reloadData(); centerStrip()
    }
    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { assets.count }
    public func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: NativePhotoCell.reuseID, for: path) as! NativePhotoCell
        let scale = collectionView.traitCollection.displayScale
        cell.configure(assets[path.item], manager: images, list: false, selected: false, backedUp: false, pixelSize: CGSize(width: 36 * scale, height: 32 * scale))
        cell.contentView.layer.cornerRadius = LibraryTheme.radiusSm; cell.contentView.clipsToBounds = true
        cell.contentView.layer.borderColor = LibraryTheme.text.cgColor; cell.contentView.layer.borderWidth = path.item == index ? 2 : 0
        cell.accessibilityValue = path.item == index ? "Current photo" : nil
        return cell
    }
    public func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout, sizeForItemAt path: IndexPath) -> CGSize { CGSize(width: path.item == index ? 36 : 20, height: 32) }
    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) { show(path.item, animated: abs(path.item - index) == 1) }
}

@MainActor private final class NativeMediaPage: UIViewController, UIScrollViewDelegate {
    let index: Int
    let asset: PHAsset
    let autoplay: Bool
    var onTap: (() -> Void)?
    var onZoomChanged: ((Bool) -> Void)?
    private var isActive = false
    private let scroll = UIScrollView()
    private let image = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private var request: PHImageRequestID = PHInvalidImageRequestID
    private let manager = PHImageManager.default()
    private var video: AVPlayerViewController?
    private var requestedSize = CGSize.zero
    init(asset: PHAsset, index: Int, autoplay: Bool) { self.asset = asset; self.index = index; self.autoplay = autoplay; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if request != PHInvalidImageRequestID { manager.cancelImageRequest(request) } }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = LibraryTheme.viewer
        scroll.delegate = self; scroll.minimumZoomScale = 1; scroll.maximumZoomScale = 5; scroll.contentInsetAdjustmentBehavior = .never
        scroll.showsVerticalScrollIndicator = false; scroll.showsHorizontalScrollIndicator = false
        image.contentMode = .scaleAspectFit; scroll.addSubview(image); view.addSubview(scroll); view.addSubview(spinner)
        spinner.startAnimating()
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped)); scroll.addGestureRecognizer(tap)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:))); double.numberOfTapsRequired = 2; scroll.addGestureRecognizer(double); tap.require(toFail: double)
        if asset.mediaType == .video {
            let options = PHVideoRequestOptions(); options.isNetworkAccessAllowed = true
            request = manager.requestPlayerItem(forVideo: asset, options: options) { [weak self] item, info in
                Task { @MainActor in
                    guard let self else { return }; self.spinner.stopAnimating()
                    guard let item else { self.showFailure(info); return }
                    let player = AVPlayerViewController(); player.player = AVPlayer(playerItem: item)
                    self.addChild(player); self.view.insertSubview(player.view, belowSubview: self.spinner); player.didMove(toParent: self)
                    player.view.frame = self.view.bounds; player.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; self.video = player
                    if self.isActive && self.autoplay { player.player?.play() }
                }
            }
        }
    }
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); isActive = true; if autoplay { video?.player?.play() } }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); isActive = false; video?.player?.pause() }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews(); scroll.frame = view.bounds; spinner.center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if scroll.zoomScale == 1 { image.frame = scroll.bounds; scroll.contentSize = scroll.bounds.size }
        guard asset.mediaType != .video, view.bounds.width > 0, view.bounds.size != requestedSize else { return }
        requestedSize = view.bounds.size
        if request != PHInvalidImageRequestID { manager.cancelImageRequest(request) }
        let options = PHImageRequestOptions(); options.isNetworkAccessAllowed = true; options.deliveryMode = .opportunistic
        let scale = view.traitCollection.displayScale
        request = manager.requestImage(for: asset, targetSize: CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale), contentMode: .aspectFit, options: options) { [weak self] result, info in
            guard let self else { return }
            if let result { self.image.image = result; self.spinner.stopAnimating() }
            else if info?[PHImageCancelledKey] as? Bool != true { self.spinner.stopAnimating(); self.showFailure(info) }
        }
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
