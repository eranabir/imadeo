#if canImport(UIKit)
import AVFoundation

/** Photos can supply an edited composition rather than a transferable movie URL. */
final class NativeAirPlayVideo {
    let item: AVPlayerItem
    private let directory: URL?
    var isRendered: Bool { directory != nil }
    static func isExternalPlaybackFailure(_ error: Error?) -> Bool {
        guard let error = error as NSError? else { return false }
        return error.domain == AVFoundationErrorDomain && error.code == AVError.externalPlaybackNotSupportedForAsset.rawValue
    }
    private init(item: AVPlayerItem, directory: URL? = nil) { self.item = item; self.directory = directory }
    deinit { if let directory { try? FileManager.default.removeItem(at: directory) } }

    @MainActor static func prepare(_ item: AVPlayerItem) async throws -> NativeAirPlayVideo {
        // AirPlay compatibility does not guarantee the receiver can decode a Photos
        // original (HEVC/HDR, edited compositions, or an iCloud-backed resource).
        // Materialize a self-contained H.264/AAC file before exposing the player.
        return try await render(item)
    }
    @MainActor static func render(_ item: AVPlayerItem) async throws -> NativeAirPlayVideo {
        try Task.checkCancellation()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("imadeo-playback-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            guard let export = AVAssetExportSession(asset: item.asset, presetName: AVAssetExportPreset1920x1080) else {
                throw NSError(domain: AVFoundationErrorDomain, code: AVError.exportFailed.rawValue)
            }
            export.videoComposition = item.videoComposition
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
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            guard duration.isNumeric, duration.seconds > 0, !tracks.isEmpty else {
                throw NSError(domain: AVFoundationErrorDomain, code: AVError.fileFailedToParse.rawValue)
            }
            return NativeAirPlayVideo(item: AVPlayerItem(asset: asset), directory: directory)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }
}
#endif
