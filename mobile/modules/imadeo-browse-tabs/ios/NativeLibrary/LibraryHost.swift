#if canImport(UIKit)
import UIKit
import Photos

@MainActor public protocol NativeLibraryHost: AnyObject {
    var backupStates: [String: String] { get }
    var uploadedIDs: Set<String> { get }
    var excludedIDs: Set<String> { get }
    var autoplayVideos: Bool { get }
    var serverName: String { get }
    var canDismiss: Bool { get }
    var preferredListView: Bool? { get }
    func setListView(_ value: Bool)
    func photoAccessChanged()
    func backup(ids: [String]?, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> LibraryBackupResult
    func cancelBackup() async
    func dismissLibrary()
}

public extension NativeLibraryHost { var backupStates: [String: String] { [:] }; var canDismiss: Bool { true }; var preferredListView: Bool? { nil }; func setListView(_ value: Bool) {}; func photoAccessChanged() {} }

@MainActor func showLibraryMessage(_ message: String, title: String = "Imadeo", on controller: UIViewController) {
    let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: "OK", style: .default))
    controller.present(alert, animated: true)
}

@MainActor final class NativePhotoCell: UICollectionViewCell {
    static let reuseID = "NativePhotoCell"
    let image = UIImageView()
    private let caption = UILabel()
    private let indicator = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var request: PHImageRequestID = PHInvalidImageRequestID
    private weak var manager: PHImageManager?
    private var representedID: String?
    private var layout: [NSLayoutConstraint] = []
    override init(frame: CGRect) {
        super.init(frame: frame)
        image.contentMode = .scaleAspectFill; image.clipsToBounds = true
        image.backgroundColor = LibraryTheme.surface
        image.layer.borderColor = PhotoSelectionBadge.accent.cgColor
        caption.font = .preferredFont(forTextStyle: .body); caption.adjustsFontForContentSizeCategory = true
        caption.textColor = LibraryTheme.text; caption.numberOfLines = 2
        indicator.tintColor = NativeMediaViewerStyle.mediaBadgeTint
        spinner.color = NativeMediaViewerStyle.mediaBadgeTint
        [image, caption, indicator, spinner].forEach { contentView.addSubview($0); $0.translatesAutoresizingMaskIntoConstraints = false }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func prepareForReuse() {
        super.prepareForReuse()
        if request != PHInvalidImageRequestID { manager?.cancelImageRequest(request) }
        request = PHInvalidImageRequestID; image.image = nil; representedID = nil
    }
    func configure(_ asset: PHAsset, manager: PHImageManager, list: Bool, selected: Bool, backedUp: Bool, pixelSize: CGSize, selecting: Bool = false) {
        prepareForReuse(); self.manager = manager; representedID = asset.localIdentifier
        NSLayoutConstraint.deactivate(layout)
        if list {
            layout = [
                image.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), image.topAnchor.constraint(equalTo: contentView.topAnchor),
                image.bottomAnchor.constraint(equalTo: contentView.bottomAnchor), image.widthAnchor.constraint(equalTo: image.heightAnchor),
                caption.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 12), caption.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
                caption.trailingAnchor.constraint(equalTo: indicator.leadingAnchor, constant: -12),
                indicator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -12), indicator.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
            ]
        } else {
            layout = [
                image.leadingAnchor.constraint(equalTo: contentView.leadingAnchor), image.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
                image.topAnchor.constraint(equalTo: contentView.topAnchor), image.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
                indicator.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8), indicator.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -8)
            ]
        }
        layout += [spinner.centerXAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -18), spinner.centerYAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18)]
        NSLayoutConstraint.activate(layout)
        caption.isHidden = !list
        let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? "Photo"
        caption.text = name
        spinner.stopAnimating()
        indicator.isHidden = false
        accessibilityLabel = name; accessibilityTraits = [.button]
        image.layer.borderWidth = selecting && selected ? PhotoSelectionBadge.borderWidth : 0
        if selecting {
            indicator.preferredSymbolConfiguration = nil
            indicator.image = PhotoSelectionBadge.image(selected: selected)
            accessibilityValue = selected ? "Selected" : "Not selected"
        } else {
            indicator.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: backedUp ? 14 : NativeMediaViewerStyle.mediaBadgePointSize)
            indicator.image = backedUp ? UIImage(systemName: "checkmark.icloud.fill") : asset.mediaType == .video ? UIImage(systemName: NativeMediaViewerStyle.videoSymbol) : nil
            accessibilityValue = backedUp ? "Backed up" : "Not backed up"
        }
        let options = PHImageRequestOptions(); options.deliveryMode = .opportunistic; options.resizeMode = .fast; options.isNetworkAccessAllowed = true
        request = manager.requestImage(for: asset, targetSize: pixelSize, contentMode: .aspectFill, options: options) { [weak self] image, _ in
            guard self?.representedID == asset.localIdentifier else { return }
            self?.image.image = image
        }
    }
    func showBackupState(_ state: String?) {
        guard let state else { spinner.stopAnimating(); indicator.isHidden = false; return }
        accessibilityValue = state
        if state == "Reading original" || state == "Sending" { indicator.isHidden = true; spinner.startAnimating() }
        else {
            spinner.stopAnimating(); indicator.isHidden = false
            indicator.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 14)
            indicator.tintColor = NativeMediaViewerStyle.mediaBadgeTint
            indicator.image = UIImage(systemName: state == "Backed up" ? "checkmark.icloud.fill" : state.hasPrefix("Waiting") ? "clock" : "exclamationmark.icloud")
        }
    }
}
#endif
