#if canImport(UIKit)
import AVFoundation

/** Photos can supply an edited composition rather than a transferable movie URL. */
final class NativeAirPlayVideo {
    let item: AVPlayerItem
    var localURL: URL? { directory?.appendingPathComponent("video.mp4") }
    private let directory: URL?
    private let server: NativeAirPlayFileServer?
    var isRendered: Bool { directory != nil }
    static func isExternalPlaybackFailure(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        return error.domain == AVFoundationErrorDomain && error.code == AVError.externalPlaybackNotSupportedForAsset.rawValue
    }
    private init(item: AVPlayerItem, directory: URL? = nil, server: NativeAirPlayFileServer? = nil) { self.item = item; self.directory = directory; self.server = server }
    deinit { if let directory { try? FileManager.default.removeItem(at: directory) } }

    @MainActor static func prepare(_ item: AVPlayerItem) async throws -> NativeAirPlayVideo {
        // Keep Photos' original item, resolution, HDR and edits for viewing on the phone.
#if DEBUG
        for track in try await item.asset.loadTracks(withMediaType: .video) {
            let size = try await track.load(.naturalSize), rate = try await track.load(.nominalFrameRate)
            print("IMADEO_SOURCE original=\(size.width)x\(size.height) fps=\(rate)")
        }
#endif
        return NativeAirPlayVideo(item: item)
    }
    @MainActor static func render(_ item: AVPlayerItem) async throws -> NativeAirPlayVideo {
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("imadeo-playback-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            guard let export = AVAssetExportSession(asset: item.asset, presetName: AVAssetExportPreset1920x1080) else {
                throw NSError(domain: AVFoundationErrorDomain, code: AVError.exportFailed.rawValue)
            }
            // The size preset alone preserves 120/240 fps camera sources. AirPlay
            // receivers may reject those streams even when they use H.264/AAC.
            let videoComposition = (item.videoComposition?.mutableCopy() as? AVMutableVideoComposition) ?? AVMutableVideoComposition(propertiesOf: item.asset)
            videoComposition.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
            let minimumFrameDuration = CMTime(value: 1, timescale: 30)
            if !videoComposition.frameDuration.isNumeric || CMTimeCompare(videoComposition.frameDuration, minimumFrameDuration) < 0 {
                videoComposition.frameDuration = minimumFrameDuration
            }
            export.videoComposition = videoComposition
            export.audioMix = item.audioMix
            export.shouldOptimizeForNetworkUse = true
            let url = directory.appendingPathComponent("video.mp4")
            if #available(iOS 18, *) {
                try await export.export(to: url, as: .mp4)
            } else {
                export.outputURL = url; export.outputFileType = .mp4
                try await withTaskCancellationHandler {
                    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                        export.exportAsynchronously {
                            if export.status == .completed { continuation.resume() }
                            else { continuation.resume(throwing: export.error ?? CancellationError()) }
                        }
                    }
                } onCancel: { export.cancelExport() }
            }
            try Task.checkCancellation()
            let server = try await NativeAirPlayFileServer.start(file: url)
#if DEBUG
            let playbackURL = ProcessInfo.processInfo.environment["IMADEO_AIRPLAY_TEST_URL"].flatMap { $0 == "local" ? nil : URL(string: $0) } ?? server?.url ?? url
#else
            let playbackURL = server?.url ?? url
#endif
            let asset = AVURLAsset(url: playbackURL)
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard duration.isNumeric, duration.seconds > 0, !tracks.isEmpty else {
                throw NSError(domain: AVFoundationErrorDomain, code: AVError.fileFailedToParse.rawValue)
            }
            return NativeAirPlayVideo(item: AVPlayerItem(asset: asset), directory: directory, server: server)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
#endif
