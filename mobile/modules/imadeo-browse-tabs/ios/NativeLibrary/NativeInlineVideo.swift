#if canImport(UIKit)
import UIKit
import AVKit

/** AVKit owns video routing, playback controls and full-screen transitions. */
@MainActor final class NativeInlineVideoController: UIViewController, AVPlayerViewControllerDelegate {
    private(set) var player: AVPlayer?
    private(set) var isPresentingFullscreen = false
    private let playback = AVPlayerViewController()
    private let allowsRouting: Bool
    var onExternalPlaybackFailure: (() -> Void)?
    var onExternalPlaybackRequested: (() -> Void)?
    private var itemObservation: NSKeyValueObservation?
    private var shareObservation: NSObjectProtocol?
    private var stopObservation: NSObjectProtocol?
    private var routeObservation: NSKeyValueObservation?
#if DEBUG
    private var diagnostics: AirPlayDiagnostics?
#endif
    init(player: AVPlayer, allowsRouting: Bool = true) { self.player = player; self.allowsRouting = allowsRouting; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let shareObservation { NotificationCenter.default.removeObserver(shareObservation) }; if let stopObservation { NotificationCenter.default.removeObserver(stopObservation) } }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.accessibilityIdentifier = "compact-video-player"
        view.backgroundColor = LibraryTheme.viewer
        view.tintColor = LibraryTheme.primary
        playback.delegate = self
        playback.player = player
        playback.videoGravity = .resizeAspect
        playback.allowsPictureInPicturePlayback = true
        playback.view.accessibilityIdentifier = "native-system-video-player"
        addChild(playback)
        view.addSubview(playback.view)
        playback.view.frame = view.bounds
        playback.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        playback.didMove(toParent: self)
        shareObservation = NotificationCenter.default.addObserver(forName: NativeMediaAirPlayActivity.willBegin, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.player?.pause() }
        }
        stopObservation = NotificationCenter.default.addObserver(forName: NativeMediaAirPlayActivity.willStop, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stop() }
        }
        configurePlayback()
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard !isPresentingFullscreen else { return }
        if playback.view.frame != view.bounds { playback.view.frame = view.bounds }
        var bottomInset: CGFloat = 0
        var ancestor = view.superview
        while let container = ancestor {
            if let strip = container.subviews.first(where: { $0 is PhotoFilmstrip && !$0.isHidden }) {
                let top = strip.convert(strip.bounds, to: view).minY
                // Reserve space for controls without reducing the video image.
                bottomInset = max(0, view.bounds.maxY - top + 8 - view.safeAreaInsets.bottom)
                break
            }
            ancestor = container.superview
        }
        let insets = UIEdgeInsets(top: 0, left: 0, bottom: bottomInset, right: 0)
        if playback.additionalSafeAreaInsets != insets { playback.additionalSafeAreaInsets = insets }
    }
    func recordState(_ event: String) {
#if DEBUG
        diagnostics?.snapshot(event)
#endif
    }
    func stop() {
        player?.pause(); player?.allowsExternalPlayback = false
        player?.replaceCurrentItem(with: nil); playback.player = nil; player = nil
#if DEBUG
        diagnostics = nil
#endif
    }
    private func notifyAirPlayHost() {
        guard viewIfLoaded?.window != nil else { return }
        var owner = parent
        while let controller = owner {
            if let host = controller as? NativeAirPlayViewerHost { host.setAirPlayActive(player?.isExternalPlaybackActive == true); return }
            owner = controller.parent
        }
    }
    func replacePlayer(_ next: AVPlayer) {
        guard player !== next else { return }
        player?.pause()
        player = next
        if isViewLoaded { playback.player = next; configurePlayback() }
    }
    static func configureAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            if session.category != .playback || session.mode != .moviePlayback {
                try session.setCategory(.playback, mode: .moviePlayback)
            }
            try session.setActive(true)
        } catch { NSLog("Could not configure video audio session: %@", error.localizedDescription) }
    }
    private func configurePlayback() {
        Self.configureAudioSession()
#if DEBUG
        diagnostics = player.map { AirPlayDiagnostics(player: $0, scope: "inline-video") }
#endif
        routeObservation = player?.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }; self.notifyAirPlayHost()
                if self.player?.isExternalPlaybackActive == true { self.onExternalPlaybackRequested?() }
            }
        }
        player?.allowsExternalPlayback = allowsRouting
        player?.usesExternalPlaybackWhileExternalScreenIsActive = true
        itemObservation = player?.currentItem?.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed, NativeAirPlayVideo.isExternalPlaybackFailure(item.error) else { return }
            Task { @MainActor [weak self] in
                guard let self, self.player?.currentItem === item else { return }
                self.onExternalPlaybackFailure?()
            }
        }
    }
    func playerViewController(_ playerViewController: AVPlayerViewController, willBeginFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        isPresentingFullscreen = true
        playback.additionalSafeAreaInsets = .zero
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            if context.isCancelled { self?.isPresentingFullscreen = false; self?.view.setNeedsLayout() }
        }
    }
    func playerViewController(_ playerViewController: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            if !context.isCancelled { self?.isPresentingFullscreen = false; self?.view.setNeedsLayout() }
        }
    }
}
#endif
