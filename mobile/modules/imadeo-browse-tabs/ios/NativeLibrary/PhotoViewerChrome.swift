#if canImport(UIKit)
import UIKit

/** Photos-style viewer chrome. Media has its own unobstructed canvas; glass floats above it. */
@MainActor final class PhotoViewerChrome: UIView {
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    let close = LibraryPageHeader.button("chevron.left", label: "Close")
    let more = LibraryPageHeader.button("ellipsis", label: "Photo actions")
    let toolbar = UIStackView()
    let stripGlass = UIVisualEffectView()
    let toolbarGlass = UIVisualEffectView()
    let heading = UIView()
    private var actionTargets: [UIButton] = []
    private var actionButtons: [UIButton] = []
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        [heading, stripGlass, toolbarGlass].forEach { addSubview($0); $0.translatesAutoresizingMaskIntoConstraints = false }
        let titleGlass = PhotoPillGlassView(); titleGlass.clipsToBounds = true
        let titles = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel]); titles.axis = .vertical; titles.alignment = .center; titles.spacing = 2
        titleLabel.font = .preferredFont(forTextStyle: .headline); subtitleLabel.font = .preferredFont(forTextStyle: .caption1)
        [titleLabel, subtitleLabel].forEach { $0.textColor = LibraryTheme.text; $0.lineBreakMode = .byTruncatingTail; $0.adjustsFontForContentSizeCategory = true }
        subtitleLabel.textColor = LibraryTheme.muted
        titleGlass.contentView.addSubview(titles); titles.translatesAutoresizingMaskIntoConstraints = false
        [close, titleGlass, more].forEach { heading.addSubview($0); $0.translatesAutoresizingMaskIntoConstraints = false }
        [close, more].forEach { $0.tintColor = LibraryTheme.text }
        more.showsMenuAsPrimaryAction = true
        toolbar.axis = .horizontal; toolbar.distribution = .fill; toolbar.spacing = 16; toolbar.alignment = .center
        toolbarGlass.contentView.addSubview(toolbar); toolbar.translatesAutoresizingMaskIntoConstraints = false
        if #available(iOS 26, *) {
            titleGlass.effect = UIGlassEffect(style: .regular)
        } else {
            titleGlass.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
        stripGlass.layer.cornerRadius = LibraryTheme.radiusLg; stripGlass.clipsToBounds = true
        toolbarGlass.clipsToBounds = false
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: safeAreaLayoutGuide.topAnchor, constant: 8), heading.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 16), heading.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16), heading.heightAnchor.constraint(equalToConstant: 52),
            close.leadingAnchor.constraint(equalTo: heading.leadingAnchor), close.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
            more.trailingAnchor.constraint(equalTo: heading.trailingAnchor), more.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
            titleGlass.centerXAnchor.constraint(equalTo: heading.centerXAnchor), titleGlass.centerYAnchor.constraint(equalTo: heading.centerYAnchor), titleGlass.leadingAnchor.constraint(greaterThanOrEqualTo: close.trailingAnchor, constant: 12), titleGlass.trailingAnchor.constraint(lessThanOrEqualTo: more.leadingAnchor, constant: -12),
            titles.leadingAnchor.constraint(equalTo: titleGlass.contentView.leadingAnchor, constant: 24), titles.trailingAnchor.constraint(equalTo: titleGlass.contentView.trailingAnchor, constant: -24), titles.topAnchor.constraint(equalTo: titleGlass.contentView.topAnchor, constant: 6), titles.bottomAnchor.constraint(equalTo: titleGlass.contentView.bottomAnchor, constant: -6),
            toolbarGlass.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -8), toolbarGlass.centerXAnchor.constraint(equalTo: safeAreaLayoutGuide.centerXAnchor), toolbarGlass.widthAnchor.constraint(lessThanOrEqualToConstant: 500), toolbarGlass.leadingAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.leadingAnchor, constant: 16), toolbarGlass.trailingAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.trailingAnchor, constant: -16), toolbarGlass.heightAnchor.constraint(equalToConstant: 52),
            toolbar.leadingAnchor.constraint(equalTo: toolbarGlass.contentView.leadingAnchor, constant: 8), toolbar.trailingAnchor.constraint(equalTo: toolbarGlass.contentView.trailingAnchor, constant: -8), toolbar.topAnchor.constraint(equalTo: toolbarGlass.contentView.topAnchor, constant: 4), toolbar.bottomAnchor.constraint(equalTo: toolbarGlass.contentView.bottomAnchor, constant: -4),
            stripGlass.bottomAnchor.constraint(equalTo: toolbarGlass.topAnchor, constant: -12), stripGlass.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 16), stripGlass.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -16), stripGlass.heightAnchor.constraint(equalToConstant: 44)
        ])
        let width = toolbarGlass.widthAnchor.constraint(equalTo: safeAreaLayoutGuide.widthAnchor, constant: -32); width.priority = .defaultHigh; width.isActive = true
        heading.accessibilityIdentifier = "photo-viewer-header"; stripGlass.accessibilityIdentifier = "photo-viewer-filmstrip"; toolbarGlass.accessibilityIdentifier = "photo-viewer-toolbar"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setActions(_ actions: [UIButton]) {
        actionTargets = actions
        if actionButtons.count == actions.count, !actions.isEmpty {
            for (button, action) in zip(actionButtons, actions) {
                button.configuration?.image = action.configuration?.image; button.accessibilityLabel = action.accessibilityLabel; button.isEnabled = action.isEnabled
            }
            return
        }
        let buttons = actions.enumerated().map { index, action in
            let button = UIButton(type: .system); button.configuration = .plain(); button.configuration?.image = action.configuration?.image; button.accessibilityLabel = action.accessibilityLabel
            button.addAction(UIAction { [weak self] _ in guard let self, self.actionTargets.indices.contains(index) else { return }; self.actionTargets[index].sendActions(for: .touchUpInside) }, for: .touchUpInside)
            return button
        }
        actionButtons = buttons
        toolbar.arrangedSubviews.forEach { toolbar.removeArrangedSubview($0); $0.removeFromSuperview() }
        guard let first = buttons.first, let last = buttons.last else { return }
        for button in [first, last] {
            let image = button.configuration?.image
            if #available(iOS 26, *) { button.configuration = .glass() } else { button.configuration = .tinted() }
            button.configuration?.image = image
            button.configuration?.cornerStyle = .capsule
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true; button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        let group = PhotoPillGlassView()
        if #available(iOS 26, *) { group.effect = UIGlassEffect(style: .regular) } else { group.effect = UIBlurEffect(style: .systemUltraThinMaterialDark) }
        group.clipsToBounds = true
        let tools = UIStackView(arrangedSubviews: Array(buttons.dropFirst().dropLast())); tools.distribution = .fillEqually
        tools.translatesAutoresizingMaskIntoConstraints = false; group.contentView.addSubview(tools)
        NSLayoutConstraint.activate([tools.leadingAnchor.constraint(equalTo: group.contentView.leadingAnchor, constant: 4), tools.trailingAnchor.constraint(equalTo: group.contentView.trailingAnchor, constant: -4), tools.topAnchor.constraint(equalTo: group.contentView.topAnchor), tools.bottomAnchor.constraint(equalTo: group.contentView.bottomAnchor), group.heightAnchor.constraint(equalToConstant: 44)])
        buttons.forEach { $0.tintColor = LibraryTheme.text }
        toolbar.addArrangedSubview(first); toolbar.addArrangedSubview(group); toolbar.addArrangedSubview(last)
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self || hit === heading ? nil : hit
    }
    static func action(_ symbol: String, label: String, handler: UIAction) -> UIButton {
        let button = UIButton(type: .system); button.configuration = .plain(); button.configuration?.image = UIImage(systemName: symbol); button.accessibilityLabel = label; button.addAction(handler, for: .touchUpInside); return button
    }
}
@MainActor private final class PhotoPillGlassView: UIVisualEffectView {
    override func layoutSubviews() { super.layoutSubviews(); layer.cornerRadius = min(bounds.height / 2, LibraryTheme.radiusPill) }
}
#endif
