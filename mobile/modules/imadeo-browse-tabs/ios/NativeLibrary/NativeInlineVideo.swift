#if canImport(UIKit)
import UIKit
import AVKit

/** AVKit owns video routing, playback controls and full-screen transitions. */
@MainActor final class NativeInlineVideoController: UIViewController, AVPlayerViewControllerDelegate {
    private(set) var player: AVPlayer?
    private(set) var isPresentingFullscreen = false
    private let playback = AVPlayerViewController()
    var onExternalPlaybackFailure: (() -> Void)?
    private var itemObservation: NSKeyValueObservation?
    private var shareObservation: NSObjectProtocol?
    init(player: AVPlayer) { self.player = player; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let shareObservation { NotificationCenter.default.removeObserver(shareObservation) } }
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
        configurePlayback()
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
        player?.allowsExternalPlayback = true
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
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            if context.isCancelled { self?.isPresentingFullscreen = false }
        }
    }
    func playerViewController(_ playerViewController: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
        coordinator.animate(alongsideTransition: nil) { [weak self] context in
            if !context.isCancelled { self?.isPresentingFullscreen = false }
        }
    }
}
#endif
