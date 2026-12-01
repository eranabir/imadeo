#if canImport(UIKit)
import UIKit

/** Feedback is inside the native navigation stack, including preflight failures and Wi-Fi holds. */
@MainActor public final class NativeBackupViewController: UIViewController {
    private let host: NativeLibraryHost
    private let ids: [String]?
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var task: Task<Void, Never>?
    public init(host: NativeLibraryHost, ids: [String]?) { self.host = host; self.ids = ids; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(false, animated: false) }
    public override func viewDidLoad() {
        super.viewDidLoad(); title = "Backup"; view.backgroundColor = LibraryTheme.bg
        label.text = "Preparing backup…"; label.numberOfLines = 0; label.textColor = LibraryTheme.text
        label.font = .preferredFont(forTextStyle: .body); label.adjustsFontForContentSizeCategory = true; label.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [spinner, label]); stack.axis = .vertical; stack.spacing = 20
        stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        NSLayoutConstraint.activate([stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor), stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24), stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24)])
        spinner.startAnimating()
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Stop", primaryAction: UIAction { [weak self] _ in
            guard let self else { return }; self.label.text = "Stopping…"; self.navigationItem.rightBarButtonItem?.isEnabled = false
            Task { await self.host.cancelBackup() }
        })
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await host.backup(ids: ids) { [weak self] done, total in
                    self?.label.text = total == 0 ? "Checking photos and server…" : "\(done) of \(total) backed up"
                }
                label.text = result.summary
            } catch is CancellationError { label.text = "Backup stopped. Unsent photos stay on this phone." }
            catch { label.text = error.localizedDescription }
            spinner.stopAnimating(); navigationItem.rightBarButtonItem = nil
            UIAccessibility.post(notification: .announcement, argument: label.text)
        }
    }
}
#endif
