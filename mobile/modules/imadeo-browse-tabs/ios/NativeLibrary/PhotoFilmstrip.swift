#if canImport(UIKit)
import UIKit

/** Fixed slots keep selection, image loading and parent layout from moving the scroll surface. */
@MainActor final class PhotoFilmstrip: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    typealias ImageRequest = (Int, @escaping (UIImage?) -> Void) -> (() -> Void)?
    var requestImage: ImageRequest?
    var onSelect: ((Int) -> Void)?
    private(set) var count = 0
    private(set) var selectedIndex = 0
    let collection: UICollectionView
    private var lastSize = CGSize.zero
    private var pendingPreview: DispatchWorkItem?
    private var programmaticScroll = false
    override init(frame: CGRect) {
        let layout = UICollectionViewFlowLayout(); layout.scrollDirection = .horizontal
        layout.itemSize = CGSize(width: 36, height: 32); layout.minimumLineSpacing = 2
        collection = UICollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(frame: frame)
        collection.backgroundColor = .clear; collection.showsHorizontalScrollIndicator = false
        collection.contentInsetAdjustmentBehavior = .never; collection.alwaysBounceHorizontal = true
        collection.dataSource = self; collection.delegate = self
        collection.register(FilmstripCell.self, forCellWithReuseIdentifier: "thumbnail")
        collection.accessibilityIdentifier = "photo-viewer-filmstrip"
        addSubview(collection)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        collection.frame = bounds
        guard bounds.size != lastSize else { return }
        lastSize = bounds.size
        let inset = max(8, (bounds.width - 36) / 2)
        collection.contentInset = UIEdgeInsets(top: 6, left: inset, bottom: 6, right: inset)
        collection.collectionViewLayout.invalidateLayout(); collection.layoutIfNeeded()
        centerSelection(animated: false)
    }
    func update(count: Int, selection: Int) {
        let changedCount = self.count != count
        if !changedCount && (collection.isTracking || collection.isDragging || collection.isDecelerating) { return }
        let changedSelection = selectedIndex != selection
        self.count = count; selectedIndex = min(max(0, selection), max(0, count - 1))
        if changedCount { collection.reloadData(); collection.layoutIfNeeded() }
        // Selection changes only decorate visible cells. They never reload images or change slot sizes.
        if changedCount || changedSelection {
            updateHighlight()
            centerSelection(animated: !changedCount)
        }
    }
    private func updateHighlight() {
        for case let cell as FilmstripCell in collection.visibleCells {
            cell.setCurrent(collection.indexPath(for: cell)?.item == selectedIndex)
        }
    }
    private func centerSelection(animated: Bool, force: Bool = false) {
        guard count > 0, bounds.width > 0, force || (!collection.isTracking && !collection.isDragging && !collection.isDecelerating) else { return }
        guard let frame = collection.layoutAttributesForItem(at: IndexPath(item: selectedIndex, section: 0))?.frame else { return }
        let x = frame.midX - collection.bounds.width / 2
        guard abs(collection.contentOffset.x - x) > 0.5 else { return }
        let animated = animated && !UIAccessibility.isReduceMotionEnabled
        programmaticScroll = true
        collection.setContentOffset(CGPoint(x: x, y: -collection.contentInset.top), animated: animated)
        if !animated { programmaticScroll = false }
    }
    private func nearestIndex(at offset: CGFloat) -> Int {
        min(max(0, Int(((offset + collection.bounds.width / 2 - 18) / 38).rounded())), max(0, count - 1))
    }
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { programmaticScroll = false; pendingPreview?.cancel(); pendingPreview = nil }
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard count > 0, !programmaticScroll, scrollView.isDragging || scrollView.isDecelerating else { return }
        let index = nearestIndex(at: scrollView.contentOffset.x)
        guard index != selectedIndex else { return }
        selectedIndex = index; updateHighlight()
        // Coalesce fast scrubbing to the latest photo, without queuing page transitions.
        if pendingPreview == nil {
            let work = DispatchWorkItem { [weak self] in guard let self else { return }; self.pendingPreview = nil; self.onSelect?(self.selectedIndex) }
            pendingPreview = work; DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 30, execute: work)
        }
    }
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let index = nearestIndex(at: targetContentOffset.pointee.x)
        targetContentOffset.pointee.x = CGFloat(index) * 38 + 18 - collection.bounds.width / 2
    }
    private func finishScrubbing() { guard !programmaticScroll else { return }; pendingPreview?.cancel(); pendingPreview = nil; onSelect?(selectedIndex) }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { programmaticScroll = false }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) { if !decelerate { finishScrubbing() } }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { finishScrubbing() }
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int { count }
    func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "thumbnail", for: path) as! FilmstripCell
        cell.load(index: path.item, current: path.item == selectedIndex, request: requestImage)
        return cell
    }
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        guard path.item != selectedIndex else { return }
        pendingPreview?.cancel(); pendingPreview = nil
        selectedIndex = path.item; updateHighlight(); onSelect?(path.item)
        centerSelection(animated: true, force: true)
    }
}
@MainActor private final class FilmstripCell: UICollectionViewCell {
    private let image = UIImageView()
    private var cancel: (() -> Void)?
    private var generation = UUID()
    private var current = false
    override init(frame: CGRect) {
        super.init(frame: frame); image.contentMode = .scaleAspectFill; image.clipsToBounds = true
        image.layer.cornerRadius = LibraryTheme.radiusSm; image.backgroundColor = LibraryTheme.surface
        contentView.addSubview(image); isAccessibilityElement = true; accessibilityTraits = .button
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func prepareForReuse() { super.prepareForReuse(); cancel?(); cancel = nil; generation = UUID(); image.image = nil }
    override func layoutSubviews() {
        super.layoutSubviews()
        let width: CGFloat = 32
        image.frame = CGRect(x: (bounds.width - width) / 2, y: 0, width: width, height: bounds.height)
    }
    func setCurrent(_ value: Bool) {
        guard current != value else { return }
        current = value; image.layer.borderWidth = value ? 2 : 0; image.layer.borderColor = LibraryTheme.text.cgColor
        accessibilityValue = value ? "Current photo" : nil; setNeedsLayout()
    }
    func load(index: Int, current: Bool, request: PhotoFilmstrip.ImageRequest?) {
        cancel?(); generation = UUID(); let token = generation
        accessibilityLabel = "Photo \(index + 1)"; setCurrent(current)
        cancel = request?(index) { [weak self] result in
            guard let self, self.generation == token else { return }; self.image.image = result
        }
    }
}
#endif
