#if canImport(UIKit)
import UIKit

/** Shared native page heading; actions stay inside the page, outside the system rail. */
@MainActor public final class LibraryPageHeader: UIView {
    let titleLabel = UILabel()
    let subtitleLabel = UILabel()
    let actions = UIStackView()
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = LibraryTheme.bg
        titleLabel.font = UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: .systemFont(ofSize: 30, weight: .bold))
        titleLabel.adjustsFontForContentSizeCategory = true; titleLabel.textColor = LibraryTheme.text
        titleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.font = .preferredFont(forTextStyle: .caption1); subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.textColor = LibraryTheme.muted
        let titles = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel]); titles.axis = .vertical; titles.spacing = 3
        titles.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        actions.axis = .horizontal; actions.spacing = 12
        let row = UIStackView(arrangedSubviews: [titles, actions]); row.alignment = .center; row.spacing = 12
        addSubview(row); row.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16), row.topAnchor.constraint(equalTo: topAnchor, constant: 12), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func setActions(_ buttons: [UIButton]) { actions.arrangedSubviews.forEach { actions.removeArrangedSubview($0); $0.removeFromSuperview() }; buttons.forEach { actions.addArrangedSubview($0) } }
    static func textButton(_ title: String, label: String, action: UIAction) -> UIButton {
        let button = UIButton(type: .system)
        if #available(iOS 26, *) { button.configuration = .glass() } else { button.configuration = .tinted() }
        button.configuration?.title = title; button.configuration?.cornerStyle = .capsule
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)
        button.tintColor = LibraryTheme.text; button.accessibilityLabel = label
        button.addAction(action, for: .touchUpInside)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        return button
    }
    static func button(_ symbol: String, label: String, action: UIAction? = nil, menu: UIMenu? = nil) -> UIButton {
        let button = UIButton(type: .system)
        if #available(iOS 26, *) { button.configuration = .glass() } else { button.configuration = .tinted() }
        button.configuration?.image = UIImage(systemName: symbol); button.configuration?.cornerStyle = .capsule
        button.tintColor = LibraryTheme.primary; button.accessibilityLabel = label
        if let action { button.addAction(action, for: .touchUpInside) }
        button.menu = menu; button.showsMenuAsPrimaryAction = menu != nil
        button.widthAnchor.constraint(equalToConstant: 44).isActive = true; button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        return button
    }
}
@MainActor public final class NativeLibraryNavigationController: UINavigationController {
    public override func viewDidLoad() {
        super.viewDidLoad(); view.backgroundColor = LibraryTheme.bg
        let appearance = UINavigationBarAppearance(); appearance.configureWithOpaqueBackground(); appearance.backgroundColor = LibraryTheme.bg; appearance.shadowColor = .clear
        appearance.titleTextAttributes = [.foregroundColor: LibraryTheme.text, .font: UIFont.preferredFont(forTextStyle: .headline)]
        navigationBar.standardAppearance = appearance; navigationBar.scrollEdgeAppearance = appearance; navigationBar.compactAppearance = appearance
    }
}
#endif
