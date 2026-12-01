#if canImport(UIKit)
import UIKit
import Photos
import PhotosUI

/** PhotoKit metadata and UIKit own the entire local Library; no server startup gate. */
@MainActor public final class NativeLibraryViewController: UIViewController, UICollectionViewDelegate,
    UICollectionViewDelegateFlowLayout, PHPhotoLibraryChangeObserver {
    private let host: NativeLibraryHost
    private let images = PHCachingImageManager()
    private var assets: [PHAsset] = []
    private var byID: [String: PHAsset] = [:]
    private var selected: Set<String> = []
    private var selecting = false
    private var sort: LibrarySort = .date
    private var ascending = false
    private var list = false
    private var collection: UICollectionView!
    private var data: UICollectionViewDiffableDataSource<String, String>!
    private var observed = false
    private var lastWidth: CGFloat = 0
    private let header = LibraryPageHeader()
    private let permissionView = UIStackView()
    private let permissionLabel = UILabel()
    private let refresh = UIRefreshControl()
    private var reloadGeneration = 0
    public init(host: NativeLibraryHost) { self.host = host; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if observed { PHPhotoLibrary.shared().unregisterChangeObserver(self) } }

    public override func viewDidLoad() {
        super.viewDidLoad(); list = host.preferredListView ?? false; title = "Library"; view.backgroundColor = LibraryTheme.bg
        let layout = UICollectionViewFlowLayout(); layout.minimumInteritemSpacing = 2; layout.minimumLineSpacing = 2
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = LibraryTheme.bg; collection.delegate = self
        collection.contentInsetAdjustmentBehavior = .never
        layout.sectionInsetReference = .fromContentInset
        collection.register(NativePhotoCell.self, forCellWithReuseIdentifier: NativePhotoCell.reuseID)
        collection.register(NativeDayHeader.self, forSupplementaryViewOfKind: UICollectionView.elementKindSectionHeader, withReuseIdentifier: "day")
        collection.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(collection)
        header.accessibilityIdentifier = "library-page-header"; collection.accessibilityIdentifier = "device-library-grid"
        header.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(header)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([header.leadingAnchor.constraint(equalTo: safe.leadingAnchor), header.trailingAnchor.constraint(equalTo: safe.trailingAnchor), header.topAnchor.constraint(equalTo: safe.topAnchor), header.heightAnchor.constraint(greaterThanOrEqualToConstant: 64), collection.leadingAnchor.constraint(equalTo: safe.leadingAnchor), collection.trailingAnchor.constraint(equalTo: safe.trailingAnchor), collection.topAnchor.constraint(equalTo: header.bottomAnchor), collection.bottomAnchor.constraint(equalTo: safe.bottomAnchor)])
        data = UICollectionViewDiffableDataSource<String, String>(collectionView: collection) { [weak self] collection, indexPath, id in
            guard let self, let asset = self.byID[id], let cell = collection.dequeueReusableCell(withReuseIdentifier: NativePhotoCell.reuseID, for: indexPath) as? NativePhotoCell else { return nil }
            let size = self.cellSize(); let scale = collection.traitCollection.displayScale
            cell.configure(asset, manager: self.images, list: self.list, selected: self.selected.contains(id), backedUp: self.host.uploadedIDs.contains(id), pixelSize: CGSize(width: size.width * scale, height: size.height * scale))
            return cell
        }
        data.supplementaryViewProvider = { [weak self] collection, kind, path in
            guard let self, kind == UICollectionView.elementKindSectionHeader,
                  let header = collection.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: "day", for: path) as? NativeDayHeader else { return nil }
            let section = self.data.snapshot().sectionIdentifiers[path.section]
            let ids = self.data.snapshot().itemIdentifiers(inSection: section)
            header.configure(section, selecting: self.selecting, selected: ids.allSatisfy { self.selected.contains($0) }) { [weak self] in
                guard let self else { return }
                self.selecting = true
                if ids.allSatisfy({ self.selected.contains($0) }) { self.selected.subtract(ids) } else { self.selected.formUnion(ids) }
                self.updateActions(); self.refreshCells()
            }
            return header
        }
        refresh.addTarget(self, action: #selector(reload), for: .valueChanged); collection.refreshControl = refresh
        permissionLabel.numberOfLines = 0; permissionLabel.textAlignment = .center; permissionLabel.font = .preferredFont(forTextStyle: .body)
        permissionLabel.adjustsFontForContentSizeCategory = true; permissionLabel.textColor = LibraryTheme.text
        let allow = UIButton(type: .system); allow.setTitle("Allow photo access", for: .normal); allow.addTarget(self, action: #selector(requestAccess), for: .touchUpInside)
        let settings = UIButton(type: .system); settings.setTitle("Open Settings", for: .normal); settings.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        [permissionLabel, allow, settings].forEach { permissionView.addArrangedSubview($0) }
        permissionView.axis = .vertical; permissionView.spacing = 16; permissionView.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(permissionView)
        NSLayoutConstraint.activate([permissionView.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor), permissionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24), permissionView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24)])
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: Notification.Name("imadeo.native.libraryChanged"), object: nil)
        updateActions(); reload()
    }
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(true, animated: false); if let preferred = host.preferredListView, preferred != list { list = preferred; collection.collectionViewLayout.invalidateLayout(); updateActions() }; refreshCells() }
    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = collection.bounds.width - collection.adjustedContentInset.left - collection.adjustedContentInset.right
        if width != lastWidth { lastWidth = width; collection.collectionViewLayout.invalidateLayout() }
    }
    @objc private func openSettings() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
    @objc private func requestAccess() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in Task { @MainActor in self?.reload() } }
    }
    @objc private func reload() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let allowed = status == .authorized || status == .limited
        permissionView.isHidden = allowed; collection.isHidden = !allowed
        permissionLabel.text = status == .restricted ? "Photo access is restricted on this device." : "Allow Imadeo to show photos and videos stored on this phone. Your Library opens without waiting for the server."
        guard allowed else { refresh.endRefreshing(); return }
        host.photoAccessChanged()
        if !observed { observed = true; PHPhotoLibrary.shared().register(self) }
        reloadGeneration += 1
        let generation = reloadGeneration, sort = sort, ascending = ascending, excluded = host.excludedIDs
        Task { [weak self] in
            let index = await Task.detached(priority: .userInitiated) {
                NativeLibraryIndex.read(sort: sort, ascending: ascending, excluded: excluded)
            }.value
            guard let self, self.reloadGeneration == generation else { return }
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard status == .authorized || status == .limited else { self.reload(); return }
            self.assets = index.assets
            self.byID = Dictionary(uniqueKeysWithValues: index.assets.map { ($0.localIdentifier, $0) })
            self.selected = LibrarySelection.surviving(self.selected, available: Set(self.byID.keys))
            var snapshot = NSDiffableDataSourceSnapshot<String, String>()
            for (section, ids) in index.sections { snapshot.appendSections([section]); snapshot.appendItems(ids, toSection: section) }
            self.data.apply(snapshot, animatingDifferences: false, completion: nil); self.refresh.endRefreshing(); self.updateActions()
            let empty = UILabel(); empty.text = "No photos to show"; empty.textColor = LibraryTheme.muted; empty.textAlignment = .center
            self.collection.backgroundView = self.assets.isEmpty ? empty : nil
        }
    }
    nonisolated public func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in self?.reload() }
    }
    private func refreshCells() {
        guard data != nil else { return }
        var snapshot = data.snapshot(); snapshot.reconfigureItems(snapshot.itemIdentifiers); data.apply(snapshot, animatingDifferences: false)
    }
    private func updateActions() {
        header.titleLabel.text = selecting ? "\(selected.count) selected" : "Library"
        header.subtitleLabel.text = PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited ? "Selected photo access" : "\(assets.count.formatted()) on this phone"
        navigationItem.leftBarButtonItem = host.canDismiss ? UIBarButtonItem(title: "Close", primaryAction: UIAction { [weak self] _ in self?.host.dismissLibrary() }) : nil
        let sorts = LibrarySort.allCases.map { value in UIAction(title: value.title, state: sort == value ? .on : .off) { [weak self] _ in self?.sort = value; self?.reload() } }
        let order = UIAction(title: ascending ? "Descending" : "Ascending", image: UIImage(systemName: "arrow.up.arrow.down")) { [weak self] _ in guard let self else { return }; self.ascending.toggle(); self.reload() }
        let viewMode = UIAction(title: list ? "Show as grid" : "Show as list", image: UIImage(systemName: list ? "square.grid.2x2" : "list.bullet")) { [weak self] _ in guard let self else { return }; self.list.toggle(); self.host.setListView(self.list); self.collection.collectionViewLayout.invalidateLayout(); self.refreshCells(); self.updateActions() }
        let select = UIAction(title: selecting ? "Done selecting" : "Select photos", image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in guard let self else { return }; self.selecting.toggle(); self.selected.removeAll(); self.updateActions(); self.refreshCells() }
        var menu = sorts + [order, viewMode, select]
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited {
            menu.append(UIAction(title: "Choose accessible photos") { [weak self] _ in if let self { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) } })
        }
        let backup = UIBarButtonItem(image: UIImage(systemName: "icloud.and.arrow.up"), primaryAction: UIAction { [weak self] _ in guard let self else { return }; self.startBackup(ids: self.selecting ? Array(self.selected) : nil) })
        backup.accessibilityLabel = "Back up"; backup.isEnabled = !selecting || !selected.isEmpty
        let send = LibraryPageHeader.button("icloud.and.arrow.up", label: "Back up", action: UIAction { [weak self] _ in guard let self else { return }; self.startBackup(ids: self.selecting ? Array(self.selected) : nil) })
        send.isEnabled = !selecting || !selected.isEmpty
        let options = LibraryPageHeader.button("ellipsis", label: "Library options", menu: UIMenu(children: menu))
        var buttons = [send, options]
        if host.canDismiss { buttons.insert(LibraryPageHeader.button("xmark", label: "Close", action: UIAction { [weak self] _ in self?.host.dismissLibrary() }), at: 0) }
        header.setActions(buttons)
        if selecting && !selected.isEmpty {
            toolbarItems = [UIBarButtonItem(systemItem: .action, primaryAction: UIAction { [weak self] _ in self?.shareSelected() }), .flexibleSpace(), UIBarButtonItem(systemItem: .trash, primaryAction: UIAction { [weak self] _ in self?.deleteSelected() })]
        } else { toolbarItems = nil }
        navigationController?.setToolbarHidden(toolbarItems == nil, animated: true)
    }
    private func cellSize() -> CGSize {
        let width = max(1, collection.bounds.width - collection.adjustedContentInset.left - collection.adjustedContentInset.right)
        if list { return CGSize(width: width, height: max(80, UIFont.preferredFont(forTextStyle: .body).lineHeight * 3)) }
        let columns = max(2, min(8, floor(width / 120)))
        let side = floor((width - (columns - 1) * 2) / columns)
        return CGSize(width: side, height: side)
    }
    public func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt path: IndexPath) -> CGSize { cellSize() }
    public func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize { CGSize(width: collectionView.bounds.width, height: max(44, UIFont.preferredFont(forTextStyle: .headline).lineHeight + 20)) }
    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        guard let id = data.itemIdentifier(for: path) else { return }
        if selecting { selected = LibrarySelection.toggling(id, in: selected); updateActions(); refreshCells(); return }
        guard let start = assets.firstIndex(where: { $0.localIdentifier == id }) else { return }
        let viewer = NativePhotoViewer(assets: assets, start: start, host: host)
        let navigation = NativeLibraryNavigationController(rootViewController: viewer); navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }
    private func startBackup(ids: [String]?) { navigationController?.pushViewController(NativeBackupViewController(host: host, ids: ids), animated: true) }
    private func shareSelected() { NativePhotoSharing.share(assets.filter { selected.contains($0.localIdentifier) }, from: self, source: navigationController?.toolbar) }
    private func deleteSelected() { NativePhotoSharing.delete(assets.filter { selected.contains($0.localIdentifier) }, host: host, from: self) }
}

/** All-library metadata/name sorting happens off the animation and gesture thread. */
private struct NativeLibraryIndex {
    let assets: [PHAsset]
    let sections: [(String, [String])]
    static func read(sort: LibrarySort, ascending: Bool, excluded: Set<String>) -> NativeLibraryIndex {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.sortDescriptors = sort == .type
            ? [NSSortDescriptor(key: "mediaType", ascending: ascending), NSSortDescriptor(key: "creationDate", ascending: false)]
            : [NSSortDescriptor(key: "creationDate", ascending: ascending)]
        let fetched = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []; assets.reserveCapacity(fetched.count)
        fetched.enumerateObjects { asset, _, _ in if !excluded.contains(asset.localIdentifier) { assets.append(asset) } }
        if sort == .name {
            let names = Dictionary(uniqueKeysWithValues: assets.map { ($0.localIdentifier, PHAssetResource.assetResources(for: $0).first?.originalFilename ?? $0.localIdentifier) })
            assets.sort {
                let comparison = names[$0.localIdentifier]!.localizedStandardCompare(names[$1.localIdentifier]!)
                return comparison == .orderedSame ? $0.localIdentifier < $1.localIdentifier : ascending ? comparison == .orderedAscending : comparison == .orderedDescending
            }
        }
        let formatter = DateFormatter(); formatter.dateStyle = .long
        var keys: [String] = [], groups: [String: [String]] = [:]
        for asset in assets {
            let key = sort == .date ? asset.creationDate.map { formatter.string(from: $0) } ?? "Unknown date" : "All photos"
            if groups[key] == nil { keys.append(key); groups[key] = [] }
            groups[key]!.append(asset.localIdentifier)
        }
        return NativeLibraryIndex(assets: assets, sections: keys.map { ($0, groups[$0]!) })
    }
}

@MainActor private final class NativeDayHeader: UICollectionReusableView {
    let button = UIButton(type: .system)
    override init(frame: CGRect) {
        super.init(frame: frame); backgroundColor = LibraryTheme.bg
        button.contentHorizontalAlignment = .leading; button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        addSubview(button); button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12), button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12), button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor)])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(_ title: String, selecting: Bool, selected: Bool, action: @escaping () -> Void) {
        button.removeAction(identifiedBy: UIAction.Identifier("selectDay"), for: .touchUpInside)
        button.setTitleColor(LibraryTheme.text, for: .normal); button.setTitle(title, for: .normal); button.setImage(selecting ? UIImage(systemName: selected ? "checkmark.circle.fill" : "circle") : nil, for: .normal)
        button.addAction(UIAction(identifier: UIAction.Identifier("selectDay")) { _ in action() }, for: .touchUpInside)
        button.accessibilityLabel = "Select all photos from \(title)"
    }
}
#endif
