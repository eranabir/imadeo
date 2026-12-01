#if canImport(UIKit)
import UIKit
import AVKit

/** Inline playback never installs AVKit's full-screen control overlay over the viewer's exit. */
@MainActor final class NativeInlineVideoController: UIViewController {
    private(set) var player: AVPlayer?
    var onToggleChrome: (() -> Void)?
    private let surface = VideoLayerView()
    private let controls = UIVisualEffectView()
    private let play = UIButton(type: .system)
    private let mute = UIButton(type: .system)
    private let progress = UISlider()
    private let time = UILabel()
    private var observer: Any?
    private var rate: NSKeyValueObservation?
    init(player: AVPlayer) { self.player = player; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if let observer { player?.removeTimeObserver(observer) } }
    override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = LibraryTheme.viewer; view.tintColor = LibraryTheme.primary
        surface.isAccessibilityElement = true; surface.accessibilityIdentifier = "inline-video-surface"; surface.accessibilityLabel = "Video"; surface.accessibilityTraits = .image
        view.addSubview(surface); surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]; surface.frame = view.bounds
        if #available(iOS 26, *) { controls.effect = UIGlassEffect(style: .regular) } else { controls.effect = UIBlurEffect(style: .systemUltraThinMaterialDark) }
        controls.layer.cornerRadius = LibraryTheme.radiusXl; controls.clipsToBounds = true
        let route = AVRoutePickerView(); route.tintColor = LibraryTheme.text; route.activeTintColor = LibraryTheme.primary; route.accessibilityLabel = "AirPlay"
        let expand = UIButton(type: .system); expand.setImage(UIImage(systemName: "arrow.up.left.and.arrow.down.right"), for: .normal); expand.accessibilityLabel = "Full-screen video"
        expand.addAction(UIAction { [weak self] _ in self?.expand() }, for: .touchUpInside)
        play.addAction(UIAction { [weak self] _ in guard let self, let player = self.player else { return }; if player.rate > 0 { player.pause() } else {
            if let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0, player.currentTime().seconds >= duration - 0.05 { player.seek(to: .zero) }
            player.play()
        }; self.refresh() }, for: .touchUpInside)
        mute.addAction(UIAction { [weak self] _ in guard let self, let player = self.player else { return }; player.isMuted.toggle(); self.refresh() }, for: .touchUpInside)
        progress.accessibilityLabel = "Video position"; progress.minimumValue = 0; progress.maximumValue = 1
        progress.addAction(UIAction { [weak self] _ in guard let self, let duration = self.player?.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }; self.player?.seek(to: CMTime(seconds: Double(self.progress.value) * duration, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) }, for: .valueChanged)
        time.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular); time.textColor = LibraryTheme.text; time.textAlignment = .center
        let row = UIStackView(arrangedSubviews: [play, progress, time, mute, route, expand]); row.alignment = .center; row.spacing = 4
        [play, mute, expand].forEach { $0.tintColor = LibraryTheme.text }
        [play, mute, route, expand].forEach { $0.widthAnchor.constraint(equalToConstant: 44).isActive = true; $0.heightAnchor.constraint(equalToConstant: 44).isActive = true }
        controls.contentView.addSubview(row); view.addSubview(controls)
        controls.translatesAutoresizingMaskIntoConstraints = false; row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8), controls.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8), controls.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            row.leadingAnchor.constraint(equalTo: controls.contentView.leadingAnchor, constant: 4), row.trailingAnchor.constraint(equalTo: controls.contentView.trailingAnchor, constant: -4), row.topAnchor.constraint(equalTo: controls.contentView.topAnchor, constant: 4), row.bottomAnchor.constraint(equalTo: controls.contentView.bottomAnchor, constant: -4), time.widthAnchor.constraint(equalToConstant: 40)
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(toggleControls)); surface.addGestureRecognizer(tap)
        observePlayer()
    }
    func replacePlayer(_ next: AVPlayer) {
        guard player !== next else { return }
        if let observer { player?.removeTimeObserver(observer); self.observer = nil }
        rate = nil; player = next
        if isViewLoaded { observePlayer() }
    }
    private func observePlayer() {
        surface.videoLayer.player = player; surface.videoLayer.videoGravity = .resizeAspect
        observer = player?.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] _ in Task { @MainActor in self?.refresh() } }
        rate = player?.observe(\.rate, options: [.initial, .new]) { [weak self] _, _ in Task { @MainActor in self?.refresh() } }
        refresh()
    }
    private func refresh() {
        guard let player else { return }
        play.setImage(UIImage(systemName: player.rate > 0 ? "pause.fill" : "play.fill"), for: .normal); play.accessibilityLabel = player.rate > 0 ? "Pause video" : "Play video"
        mute.setImage(UIImage(systemName: player.isMuted ? "speaker.slash" : "speaker.wave.2"), for: .normal); mute.accessibilityLabel = player.isMuted ? "Unmute video" : "Mute video"
        let current = max(0, player.currentTime().seconds), duration = player.currentItem?.duration.seconds ?? 0
        progress.isEnabled = duration.isFinite && duration > 0
        if !progress.isTracking, progress.isEnabled { progress.value = Float(current / duration) }
        if current.isFinite { time.text = String(format: "%d:%02d", Int(current) / 60, Int(current) % 60) }
    }
    @objc private func toggleControls() { UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.2) { self.controls.alpha = self.controls.alpha == 0 ? 1 : 0 }; onToggleChrome?() }
    private func expand() {
        guard let player else { return }
        let full = ExpandedVideoPlayer(); full.player = player; full.resumePlayback = player.rate > 0; full.modalPresentationStyle = .fullScreen
        full.allowsPictureInPicturePlayback = true
        present(full, animated: true)
    }
}
private final class VideoLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var videoLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
private final class ExpandedVideoPlayer: AVPlayerViewController {
    var resumePlayback = false
    override func viewDidAppear(_ animated: Bool) { super.viewDidAppear(animated); if resumePlayback { player?.play() } }
}
#endif
