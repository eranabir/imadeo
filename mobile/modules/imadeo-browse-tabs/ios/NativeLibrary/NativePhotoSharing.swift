#if canImport(UIKit)
import UIKit
import Photos

@MainActor enum NativePhotoSharing {
    static func share(_ assets: [PHAsset], from controller: UIViewController, source: UIView?) {
        guard !assets.isEmpty else { return }
        let preparing = UIAlertController(title: "Preparing originals…", message: "Downloading from iCloud if needed.", preferredStyle: .alert)
        let task = Task {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                var files: [URL] = []
                for (index, asset) in assets.enumerated() {
                    try Task.checkCancellation()
                    let type: PHAssetResourceType = asset.mediaType == .video ? .video : .photo
                    guard let resource = PHAssetResource.assetResources(for: asset).first(where: { $0.type == type }) else { throw CocoaError(.fileReadUnknown) }
                    let folder = directory.appendingPathComponent(String(index)); try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appendingPathComponent((resource.originalFilename as NSString).lastPathComponent)
                    let options = PHAssetResourceRequestOptions(); options.isNetworkAccessAllowed = true
                    try await PHAssetResourceManager.default().writeData(for: resource, toFile: file, options: options)
                    files.append(file)
                }
                try Task.checkCancellation()
                preparing.dismiss(animated: true) {
                    let sheet = UIActivityViewController(activityItems: files, applicationActivities: [NativePhotoAirPlayActivity()])
                    sheet.popoverPresentationController?.sourceView = source ?? controller.view
                    sheet.popoverPresentationController?.sourceRect = (source ?? controller.view).bounds
                    sheet.completionWithItemsHandler = { _, _, _, _ in try? FileManager.default.removeItem(at: directory) }
                    controller.present(sheet, animated: true)
                }
            } catch {
                try? FileManager.default.removeItem(at: directory)
                preparing.dismiss(animated: true) {
                    if !(error is CancellationError) { showLibraryMessage(error.localizedDescription, on: controller) }
                }
            }
        }
        preparing.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in task.cancel() })
        controller.present(preparing, animated: true)
    }
    static func delete(_ assets: [PHAsset], host: NativeLibraryHost, from controller: UIViewController, completion: (() -> Void)? = nil) {
        guard !assets.isEmpty else { return }
        let unsent = assets.filter { !host.uploadedIDs.contains($0.localIdentifier) }.count
        let message = unsent > 0 ? "\(unsent) selected items have no known backup on \(host.serverName). This removes the phone copies." : "The copies on \(host.serverName) are kept. Only the phone copies are removed."
        let alert = UIAlertController(title: "Remove from this phone?", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Remove", style: .destructive) { _ in
            PHPhotoLibrary.shared().performChanges({ PHAssetChangeRequest.deleteAssets(assets as NSArray) }) { success, error in
                Task { @MainActor in
                    if success { completion?() }
                    else if let error { showLibraryMessage(error.localizedDescription, on: controller) }
                }
            }
        })
        controller.present(alert, animated: true)
    }
}
#endif
