#if canImport(UIKit)
import UIKit

@MainActor protocol NativeAirPlayViewerHost: AnyObject { func setAirPlayActive(_ active: Bool); func stopAirPlay() }

/** Photos keep the same contrast in both appearances. Cache both badges for UIKit and SwiftUI. */
@MainActor enum PhotoSelectionBadge {
    private static let appearance = UITraitCollection(userInterfaceStyle: .dark)
    static let accent = LibraryTheme.primary.resolvedColor(with: appearance)
    static let borderWidth: CGFloat = 3
    private static let checked = makeImage(selected: true)
    private static let empty = makeImage(selected: false)

    static func image(selected: Bool) -> UIImage { selected ? checked : empty }

    private static func makeImage(selected: Bool) -> UIImage {
        let size = CGSize(width: 26, height: 26)
        let bounds = CGRect(origin: .zero, size: size)
        return UIGraphicsImageRenderer(size: size).image { _ in
            // Leave one point of contrast outside the white ring on bright photos.
            LibraryTheme.overlay.setFill()
            UIBezierPath(ovalIn: bounds).fill()
            let circle = UIBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
            if selected { accent.setFill(); circle.fill() }
            NativeMediaViewerStyle.mediaBadgeTint.setStroke()
            circle.lineWidth = 2
            circle.stroke()
            guard selected else { return }
            let configuration = UIImage.SymbolConfiguration(pointSize: 13, weight: .heavy)
            guard let mark = UIImage(systemName: "checkmark", withConfiguration: configuration)?
                .withTintColor(LibraryTheme.onPrimary.resolvedColor(with: appearance)) else { return }
            mark.draw(at: CGPoint(x: (size.width - mark.size.width) / 2, y: (size.height - mark.size.height) / 2))
        }.withRenderingMode(.alwaysOriginal)
    }
}

/** One native shell for device and server media, independent of its data source. */
@MainActor enum NativeMediaViewerStyle {
    static let videoSymbol = "play.circle.fill"
    static let mediaBadgePointSize: CGFloat = 18
    static var mediaBadgeTint: UIColor { LibraryTheme.onPrimary.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)) }
    static let filmstripHeight: CGFloat = 44
    static let filmstripBottomSpacing: CGFloat = 24
    static func installCanvas(_ child: UIViewController, in parent: UIViewController) {
        parent.addChild(child); parent.view.addSubview(child.view); child.didMove(toParent: parent)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        child.view.accessibilityIdentifier = "photo-viewer-canvas"
        NSLayoutConstraint.activate([
            child.view.topAnchor.constraint(equalTo: parent.view.topAnchor), child.view.bottomAnchor.constraint(equalTo: parent.view.bottomAnchor),
            child.view.leadingAnchor.constraint(equalTo: parent.view.leadingAnchor), child.view.trailingAnchor.constraint(equalTo: parent.view.trailingAnchor)
        ])
    }
    static func installFilmstrip(_ strip: PhotoFilmstrip, in parent: UIViewController) -> NSLayoutConstraint {
        strip.translatesAutoresizingMaskIntoConstraints = false; parent.view.addSubview(strip)
        let bottom = strip.bottomAnchor.constraint(equalTo: parent.view.safeAreaLayoutGuide.bottomAnchor, constant: -filmstripBottomSpacing)
        NSLayoutConstraint.activate([strip.leadingAnchor.constraint(equalTo: parent.view.safeAreaLayoutGuide.leadingAnchor, constant: 16), strip.trailingAnchor.constraint(equalTo: parent.view.safeAreaLayoutGuide.trailingAnchor, constant: -16), bottom, strip.heightAnchor.constraint(equalToConstant: filmstripHeight)])
        return bottom
    }
    static func layoutFilmstrip(_ bottom: NSLayoutConstraint?, in parent: UIViewController) {
        // Keep the entire gesture surface inside UIKit’s safe area, including side-toolbar layouts.
        let constant = -filmstripBottomSpacing
        if bottom?.constant != constant { bottom?.constant = constant }
    }
    static func item(_ symbol: String, _ label: String, _ action: UIAction) -> UIBarButtonItem {
        let item = UIBarButtonItem(image: UIImage(systemName: symbol), primaryAction: action)
        item.accessibilityLabel = label
        if symbol == "trash" { item.tintColor = LibraryTheme.danger }
        return item
    }
    static func installStopControl(on controller: UIViewController, active: Bool, stop: @escaping () -> Void) {
        var items = controller.navigationItem.rightBarButtonItems ?? []
        items.removeAll { $0.accessibilityIdentifier == "stop-airplay" }
        if active {
            let button = UIBarButtonItem(title: "Stop AirPlay", primaryAction: UIAction { _ in stop() })
            button.accessibilityIdentifier = "stop-airplay"; button.accessibilityLabel = "Stop AirPlay"
            items.append(button)
        }
        controller.navigationItem.rightBarButtonItems = items
    }
    static func toolbar(favorite: UIAction, isFavorite: Bool, details: UIAction, utility: UIBarButtonItem, remove: UIAction, removeLabel: String) -> [UIBarButtonItem] {
        [.flexibleSpace(), item(isFavorite ? "heart.fill" : "heart", isFavorite ? "Remove from Favorites" : "Add to Favorites", favorite), item("info.circle", "Details", details), utility, .flexibleSpace(), item("trash", removeLabel, remove)]
    }
}

@MainActor final class ViewerDateTitle: UIVisualEffectView {
    private let dateLabel = UILabel(), timeLabel = UILabel()
    init() {
        super.init(effect: nil)
        overrideUserInterfaceStyle = .dark
        accessibilityIdentifier = "viewer-date-title"
        if #available(iOS 26, *) { effect = UIGlassEffect(style: .regular) }
        else { effect = UIBlurEffect(style: .systemUltraThinMaterialDark) }
        layer.cornerRadius = LibraryTheme.radiusPill; clipsToBounds = true
        dateLabel.font = .preferredFont(forTextStyle: .headline); dateLabel.textColor = LibraryTheme.text
        timeLabel.font = .preferredFont(forTextStyle: .caption1); timeLabel.textColor = LibraryTheme.muted
        [dateLabel, timeLabel].forEach { $0.textAlignment = .center; $0.adjustsFontForContentSizeCategory = true }
        let labels = UIStackView(arrangedSubviews: [dateLabel, timeLabel]); labels.axis = .vertical; labels.alignment = .center; labels.spacing = 2
        contentView.addSubview(labels); labels.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([labels.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 24), labels.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -24), labels.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6), labels.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6)])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() { super.layoutSubviews(); layer.cornerRadius = min(bounds.height / 2, LibraryTheme.radiusPill) }
    override var intrinsicContentSize: CGSize { CGSize(width: max(dateLabel.intrinsicContentSize.width, timeLabel.intrinsicContentSize.width) + 48, height: dateLabel.intrinsicContentSize.height + timeLabel.intrinsicContentSize.height + 14) }
    override func sizeThatFits(_ size: CGSize) -> CGSize { intrinsicContentSize }
    func set(date: String, time: String) {
        guard dateLabel.text != date || timeLabel.text != time else { return }
        dateLabel.text = date; timeLabel.text = time; invalidateIntrinsicContentSize()
    }
}

@MainActor final class PhotoZoomScrollView: UIScrollView {
    let photo = UIImageView()
    override init(frame: CGRect) { super.init(frame: frame); photo.contentMode = .scaleAspectFit; addSubview(photo); photo.isAccessibilityElement = true; photo.accessibilityLabel = "Photo"; photo.accessibilityIdentifier = "viewer-image" }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale == 1 {
            let canvas = bounds
            if let size = photo.image?.size, size.width > 0, size.height > 0 {
                let scale = min(canvas.width / size.width, canvas.height / size.height)
                let fitted = CGSize(width: size.width * scale, height: size.height * scale)
                photo.frame = CGRect(x: canvas.midX - fitted.width / 2, y: canvas.midY - fitted.height / 2, width: fitted.width, height: fitted.height)
            } else { photo.frame = canvas }
            contentSize = bounds.size
        }
    }
}
#endif
