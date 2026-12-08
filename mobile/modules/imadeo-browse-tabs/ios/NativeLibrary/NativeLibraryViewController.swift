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
    private var backingUp = false
    private var backupMonitor: Task<Void, Never>?
    private var sort: LibrarySort = .date
    private var ascending = false
    private var list = false
    private var collection: UICollectionView!
    private var data: UICollectionViewDiffableDataSource<String, String>!
    private var observed = false
    private var lastWidth: CGFloat = 0
    private let header = LibraryPageHeader()
    private let dateBadge = UIButton(type: .system)
    private var badgeDay: String?
    private var dayGroups: [String: [String]] = [:]
    private var dayByID: [String: String] = [:]
    private let permissionView = UIStackView()
    private let permissionLabel = UILabel()
    private let refresh = UIRefreshControl()
    private var reloadGeneration = 0
    public init(host: NativeLibraryHost) { self.host = host; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { if observed { PHPhotoLibrary.shared().unregisterChangeObserver(self) } }

    public override func viewDidLoad() {
        super.viewDidLoad(); list = false; title = ""; view.backgroundColor = LibraryTheme.bg
        let layout = UICollectionViewFlowLayout(); layout.minimumInteritemSpacing = 2; layout.minimumLineSpacing = 2
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collection.backgroundColor = LibraryTheme.bg; collection.delegate = self
        collection.addGestureRecognizer(UILongPressGestureRecognizer(target: self, action: #selector(beginSelection(_:))))
        collection.contentInsetAdjustmentBehavior = .never
        layout.sectionInsetReference = .fromContentInset
        collection.register(NativePhotoCell.self, forCellWithReuseIdentifier: NativePhotoCell.reuseID)
        collection.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(collection)
        header.accessibilityIdentifier = "library-page-header"; collection.accessibilityIdentifier = "device-library-grid"
        header.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(header)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([header.leadingAnchor.constraint(equalTo: safe.leadingAnchor), header.trailingAnchor.constraint(equalTo: safe.trailingAnchor), header.topAnchor.constraint(equalTo: safe.topAnchor), header.heightAnchor.constraint(greaterThanOrEqualToConstant: 64), collection.leadingAnchor.constraint(equalTo: safe.leadingAnchor), collection.trailingAnchor.constraint(equalTo: safe.trailingAnchor), collection.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4), collection.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        data = UICollectionViewDiffableDataSource<String, String>(collectionView: collection) { [weak self] collection, indexPath, id in
            guard let self, let asset = self.byID[id], let cell = collection.dequeueReusableCell(withReuseIdentifier: NativePhotoCell.reuseID, for: indexPath) as? NativePhotoCell else { return nil }
            let size = self.cellSize(); let scale = collection.traitCollection.displayScale
            cell.configure(asset, manager: self.images, list: self.list, selected: self.selected.contains(id), backedUp: self.host.uploadedIDs.contains(id), pixelSize: CGSize(width: size.width * scale, height: size.height * scale), selecting: self.selecting)
            if !self.selecting { cell.showBackupState(self.host.backupStates[id]) }
            return cell
        }
        if #available(iOS 26, *) { dateBadge.configuration = .glass() } else { dateBadge.configuration = .tinted() }
        dateBadge.configuration?.cornerStyle = .capsule
        dateBadge.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 13, bottom: 6, trailing: 13)
        dateBadge.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in var result = attributes; result.font = UIFontMetrics(forTextStyle: .caption1).scaledFont(for: .systemFont(ofSize: 13, weight: .bold)); return result }
        dateBadge.tintColor = LibraryTheme.text; dateBadge.isHidden = true; dateBadge.accessibilityIdentifier = "timeline-date-badge"
        view.addSubview(dateBadge); dateBadge.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([dateBadge.leadingAnchor.constraint(equalTo: collection.leadingAnchor, constant: 16), dateBadge.topAnchor.constraint(equalTo: collection.topAnchor, constant: 6), dateBadge.trailingAnchor.constraint(lessThanOrEqualTo: collection.trailingAnchor, constant: -16)])
        dateBadge.addAction(UIAction { [weak self] _ in
            guard let self, self.selecting, let day = self.badgeDay else { return }
            let ids = self.dayGroups[day] ?? []
            if ids.allSatisfy({ self.selected.contains($0) }) { self.selected.subtract(ids) } else { self.selected.formUnion(ids) }
            self.updateActions(); self.refreshCells()
        }, for: .touchUpInside)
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
    public override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); navigationController?.setNavigationBarHidden(false, animated: false); refreshCells() }
    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Draw to the screen edge while allowing the last row to clear system chrome.
        let bottom = view.safeAreaInsets.bottom
        if collection.contentInset.bottom != bottom {
            collection.contentInset.bottom = bottom
            collection.verticalScrollIndicatorInsets.bottom = bottom
        }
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
            self.dayGroups = Dictionary(uniqueKeysWithValues: index.sections)
            self.dayByID = Dictionary(uniqueKeysWithValues: index.sections.flatMap { day, ids in ids.map { ($0, day) } })
            self.byID = Dictionary(uniqueKeysWithValues: index.assets.map { ($0.localIdentifier, $0) })
            self.selected = LibrarySelection.surviving(self.selected, available: Set(self.byID.keys))
            var snapshot = NSDiffableDataSourceSnapshot<String, String>()
            snapshot.appendSections(["all"]); snapshot.appendItems(index.assets.map(\.localIdentifier), toSection: "all")
            self.data.apply(snapshot, animatingDifferences: false) { [weak self] in self?.updateDateBadge() }; self.refresh.endRefreshing(); self.updateActions()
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
        let sorts = LibrarySort.allCases.map { value in UIAction(title: value.title, image: UIImage(systemName: value == .date ? "calendar" : value == .name ? "textformat.abc" : "square.stack.3d.up"), state: sort == value ? .on : .off) { [weak self] _ in self?.sort = value; self?.reload() } }
        let order = UIAction(title: ascending ? "Descending" : "Ascending", image: UIImage(systemName: "arrow.up.arrow.down")) { [weak self] _ in guard let self else { return }; self.ascending.toggle(); self.reload() }
        let select = UIAction(title: selecting ? "Done selecting" : "Select photos", image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in guard let self else { return }; self.selecting.toggle(); self.selected.removeAll(); self.updateActions(); self.refreshCells() }
        var menu = sorts + [order]
        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited {
            menu.append(UIAction(title: "Choose accessible photos") { [weak self] _ in if let self { PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: self) } })
        }
        let backup = UIBarButtonItem(image: UIImage(systemName: "icloud.and.arrow.up"), primaryAction: UIAction { [weak self] _ in guard let self else { return }; self.startBackup(ids: self.selecting ? Array(self.selected) : nil) })
        backup.accessibilityLabel = "Back up"; backup.isEnabled = !backingUp && (!selecting || !selected.isEmpty)
        let options = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: UIMenu(children: menu))
        options.accessibilityLabel = "Library options"
        let stop = UIBarButtonItem(title: "Stop backup", primaryAction: UIAction { [weak self] _ in
            Task { await self?.host.cancelBackup() }
        })
        var actions = [options, backingUp ? stop : backup]
        if selecting { actions.append(UIBarButtonItem(title: "Done", primaryAction: select)); actions.last?.accessibilityLabel = "Done selecting" }
        navigationItem.rightBarButtonItems = actions
        header.setActions([])
        if selecting && !selected.isEmpty {
            let remove = UIBarButtonItem(systemItem: .trash, primaryAction: UIAction(attributes: .destructive) { [weak self] _ in self?.deleteSelected() })
            remove.tintColor = LibraryTheme.danger
            toolbarItems = [UIBarButtonItem(systemItem: .action, primaryAction: UIAction { [weak self] _ in self?.shareSelected() }), .flexibleSpace(), remove]
        } else { toolbarItems = nil }
        navigationController?.setToolbarHidden(toolbarItems == nil, animated: true)
        updateDateBadge()
    }
    public func scrollViewDidScroll(_ scrollView: UIScrollView) { updateDateBadge() }
    private func updateDateBadge() {
        guard data != nil, sort == .date, !assets.isEmpty else { dateBadge.isHidden = true; return }
        // The top row under the floating header owns the badge, including a partly visible row.
        let top = collection.contentOffset.y
        let visible = collection.indexPathsForVisibleItems.sorted {
            let a = collection.layoutAttributesForItem(at: $0)?.frame.minY ?? 0
            let b = collection.layoutAttributesForItem(at: $1)?.frame.minY ?? 0
            return a == b ? $0.item < $1.item : a < b
        }
        let path = visible.first(where: { (collection.layoutAttributesForItem(at: $0)?.frame.maxY ?? 0) > top })
        guard let path, let id = data.itemIdentifier(for: path), let day = dayByID[id] else { dateBadge.isHidden = true; return }
        let ids = dayGroups[day] ?? []; badgeDay = day
        if dateBadge.configuration?.title != day { dateBadge.configuration?.title = day }
        dateBadge.configuration?.image = selecting ? UIImage(systemName: ids.allSatisfy { selected.contains($0) } ? "checkmark.circle.fill" : "circle")?.withTintColor(NativeMediaViewerStyle.mediaBadgeTint, renderingMode: .alwaysOriginal) : nil
        dateBadge.configuration?.imagePadding = 6
        dateBadge.accessibilityLabel = selecting ? "Select all photos from \(day)" : day
        dateBadge.isUserInteractionEnabled = selecting
        dateBadge.isHidden = !selecting && collection.contentOffset.y <= 12
    }
    private func cellSize() -> CGSize {
        let width = max(1, collection.bounds.width - collection.adjustedContentInset.left - collection.adjustedContentInset.right)
        if list { return CGSize(width: width, height: max(80, UIFont.preferredFont(forTextStyle: .body).lineHeight * 3)) }
        let columns = max(2, min(8, floor(width / 120)))
        let side = floor((width - (columns - 1) * 2) / columns)
        return CGSize(width: side, height: side)
    }
    public func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt path: IndexPath) -> CGSize { cellSize() }
    public func collectionView(_ collectionView: UICollectionView, layout: UICollectionViewLayout, referenceSizeForHeaderInSection section: Int) -> CGSize {  .zero }
    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        guard let id = data.itemIdentifier(for: path) else { return }
        if selecting { selected = LibrarySelection.toggling(id, in: selected); updateActions(); refreshCells(); return }
        guard let start = assets.firstIndex(where: { $0.localIdentifier == id }) else { return }
        let viewer = NativePhotoViewer(assets: assets, start: start, host: host)
        let navigation = UINavigationController(rootViewController: viewer); navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }
    @objc private func beginSelection(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let path = collection.indexPathForItem(at: gesture.location(in: collection)),
              let id = data.itemIdentifier(for: path) else { return }
        selecting = true; selected.insert(id)
        UISelectionFeedbackGenerator().selectionChanged()
        updateActions(); refreshCells()
    }
    private func updateBackupCells() {
        let states = host.backupStates
        for path in collection.indexPathsForVisibleItems {
            guard let id = data.itemIdentifier(for: path), let cell = collection.cellForItem(at: path) as? NativePhotoCell else { continue }
            cell.showBackupState(states[id])
        }
    }
    private func startBackup(ids: [String]?) {
        guard !backingUp else { return }
        backingUp = true; selecting = false; selected.removeAll(); updateActions(); refreshCells()
        backupMonitor = Task { [weak self] in
            while !Task.isCancelled {
                self?.updateBackupCells()
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        Task { [self] in
            defer { backingUp = false; backupMonitor?.cancel(); backupMonitor = nil; refreshCells(); updateActions() }
            do {
                let result = try await host.backup(ids: ids) { [weak self] _, _ in self?.updateBackupCells() }
                if result.failed > 0 || result.held > 0 { showLibraryMessage(result.summary, on: self) }
            } catch { showLibraryMessage(error.localizedDescription, on: self) }
        }
    }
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

#endif
