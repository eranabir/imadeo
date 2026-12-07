#if DEBUG && canImport(UIKit)
import AVFoundation

/** Device-only evidence for route and playback failures; contains no media URLs or tokens. */
@MainActor final class AirPlayDiagnostics {
    private let player: AVPlayer
    private let scope: String
    private var observations: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []
    private var timer: Timer?
    init(player: AVPlayer, scope: String) {
        self.player = player; self.scope = scope
        observations = [
            player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] _, _ in Task { @MainActor in self?.snapshot("external-playback") } },
            player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in Task { @MainActor in self?.snapshot("time-control") } },
            player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in Task { @MainActor in self?.snapshot("current-item") } }
        ]
        for name in [AVAudioSession.routeChangeNotification, .AVPlayerItemNewErrorLogEntry, .AVPlayerItemFailedToPlayToEndTime, .AVPlayerItemPlaybackStalled] {
            notifications.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                Task { @MainActor in self?.snapshot(note.name.rawValue) }
            })
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in Task { @MainActor in self?.snapshot("tick") } }
        snapshot("attach")
    }
    deinit { timer?.invalidate(); notifications.forEach(NotificationCenter.default.removeObserver) }
    func snapshot(_ event: String) {
        let item = player.currentItem
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs.map { "\($0.portType.rawValue):\($0.portName)" }.joined(separator: ",")
        let errors = item?.errorLog()?.events.map { "\($0.errorDomain):\($0.errorStatusCode)" }.joined(separator: " | ") ?? ""
        let failure = (item?.error as NSError?).map { "\($0.domain):\($0.code)" } ?? "none"
        let message = "\(Date().ISO8601Format()) [\(scope)] \(event) external=\(player.isExternalPlaybackActive) rate=\(player.rate) control=\(player.timeControlStatus.rawValue) reason=\(player.reasonForWaitingToPlay?.rawValue ?? "none") item=\(item?.status.rawValue ?? -1) time=\(player.currentTime().seconds) duration=\(item?.duration.seconds ?? -1) empty=\(item?.isPlaybackBufferEmpty ?? false) keepUp=\(item?.isPlaybackLikelyToKeepUp ?? false) route=\(outputs) error=\(failure) errorLog=\(errors)\n"
        print("IMADEO_AIRPLAY " + message, terminator: "")
        if let directory = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first, let data = message.data(using: .utf8) {
            let file = directory.appendingPathComponent("AirPlay-Diagnostics.log")
            if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
            if let handle = try? FileHandle(forWritingTo: file) { defer { try? handle.close() }; _ = try? handle.seekToEnd(); try? handle.write(contentsOf: data) }
        }
    }
}
#endif
