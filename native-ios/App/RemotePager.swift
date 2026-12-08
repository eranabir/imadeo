import AVKit
import SwiftUI
import UIKit

@MainActor final class RemotePages: ObservableObject {
    @Published var values: [Int: Item]
    @Published var total: Int
    @Published var selected: Int
    @Published var errors: [Int: String] = [:]
    private var loading: [Int: Task<Void, Never>] = [:]
    let path: String
    let api: API
    let itemsKey: String
    init(items: [Item], start: Int, total: Int, path: String, itemsKey: String, api: API = .shared) {
        values = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.offset, $0.element) }); self.total = max(items.count, total); selected = start; self.path = path; self.itemsKey = itemsKey; self.api = api
    }
    func load(_ index: Int, refresh: Bool = false) async {
        guard index >= 0 && index < total, !path.isEmpty, refresh || values[index] == nil else { return }
        let page = index / 60 + 1
        if let pending = loading[page] { await pending.value; return }
        let task = Task { @MainActor in
            do {
                let result = try await api.json(path + (path.contains("?") ? "&" : "?") + "size=60&page=\(page)")
                for (offset, value) in result[itemsKey].items.enumerated() { values[(page - 1) * 60 + offset] = Item(value) }
                if result["pagination"]["total"].count > 0 { total = result["pagination"]["total"].count }
                errors[index] = nil
            } catch { errors[index] = error.localizedDescription }
        }
        loading[page] = task
        await task.value; loading[page] = nil
    }
}
struct ServerViewer: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    @StateObject private var data: RemotePages
    @State private var at: Int
    init(items: [Item], start: Int, total: Int = 0, path: String = "", itemsKey: String = "items") {
        _at = State(initialValue: start); _data = StateObject(wrappedValue: RemotePages(items: items, start: start, total: total, path: path, itemsKey: itemsKey))
    }
    @State private var sharing: ActivityFiles?
    @State private var details = false
    @State private var trash = false
    @State private var chromeHidden = false
    private var current: Item? { data.values[at] }
    private var date: Date? { current.flatMap(ViewerMediaDate.date) }
    var body: some View {
        NativeServerViewer(data: data, selection: $at, chromeHidden: $chromeHidden, date: date,
            onClose: { dismiss() },
            onShare: { if let item = current { store.run { sharing = ActivityFiles(files: [try await MediaExport.original(item)]) } } },
            onFavorite: { if let item = current { store.run { _ = try await store.api.json("/assets/bulk", method: "PUT", fields: ["ids": .strings([item.id]), "isFavorite": .bool(!item["isFavorite"].flag)]); store.libraryChanged() } } },
            onDetails: { details = true },
            onRotate: { if let item = current { store.run { _ = try await store.api.json("/assets/\(item.id)", method: "PUT", fields: ["rotation": .number(Double((item["rotation"].count + 90) % 360))]); store.libraryChanged() } } },
            onDelete: { trash = true })
            .frame(maxWidth: .infinity, maxHeight: .infinity).ignoresSafeArea().preferredColorScheme(.dark)
        .sheet(item: $sharing, onDismiss: { if let sharing { MediaExport.clean(sharing.files) }; sharing = nil }) { ShareActivity(files: $0.files) }
            .sheet(isPresented: $details) { if let item = current { NavigationStack { AssetDetails(item: item).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { details = false } } } } } }
            .confirmationDialog("Move to Trash?", isPresented: $trash) { Button("Move to Trash", role: .destructive) { if let item = current { store.run { _ = try await store.api.json("/assets", method: "DELETE", fields: ["ids": .strings([item.id])]); store.libraryChanged(); dismiss() } } } } message: { Text("It can be recovered for 30 days.") }
            .onChange(of: at) { _, value in data.selected = value; if data.values[value]?["type"].text == "VIDEO" { chromeHidden = false } }
            .onChange(of: current?["type"].text) { _, type in if type == "VIDEO" { chromeHidden = false } }
            .onChange(of: store.revision) { _, _ in Task { await data.load(at, refresh: true) } }
            .onChange(of: data.total) { _, total in at = min(at, max(0, total - 1)) }
    }
}

enum ViewerMediaDate {
    static func date(_ item: Item) -> Date? {
        for key in ["localDateTime", "fileCreatedAt", "createdAt"] {
            let raw = item[key].text
            if let date = ISO8601DateFormatter.fractional.date(from: raw) ?? ISO8601DateFormatter().date(from: raw) { return date }
            for format in ["yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss"] {
                let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = format
                if let date = formatter.date(from: raw) { return date }
            }
        }
        return nil
    }
}

struct NativeServerViewer: UIViewControllerRepresentable {
    @ObservedObject var data: RemotePages
    @Binding var selection: Int
    @Binding var chromeHidden: Bool
    let date: Date?
    var onClose: () -> Void
    var onShare: () -> Void
    var onFavorite: () -> Void
    var onDetails: () -> Void
    var onRotate: () -> Void
    var onDelete: () -> Void
    func makeUIViewController(context: Context) -> UINavigationController {
        let root = ServerMediaViewerController(data: data)
        let navigation = UINavigationController(rootViewController: root)
        navigation.overrideUserInterfaceStyle = .dark
        navigation.view.tintColor = LibraryTheme.text
        return navigation
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UINavigationController, context: Context) -> CGSize? {
        guard let width = proposal.width, let height = proposal.height else { return nil }
        return CGSize(width: width, height: height)
    }
    func updateUIViewController(_ navigation: UINavigationController, context: Context) {
        guard let root = navigation.viewControllers.first as? ServerMediaViewerController else { return }
        root.loadViewIfNeeded()
        root.onStopAirPlay = onClose
        if root.contentSelection != selection {
            root.contentSelection = selection
            root.canvas.rootView = AnyView(NativeRemotePager(data: data, selection: $selection, onTap: { chromeHidden.toggle() }, onVideo: { chromeHidden = false }, onVideoChromeHiddenChange: { chromeHidden = $0 }))
        }
        let key = "\(selection)-\(data.total)-\(data.values[selection]?.id ?? "")-\(data.values[selection]?["isFavorite"].flag == true)-\(date?.timeIntervalSince1970 ?? 0)-\(chromeHidden)"
        guard root.chromeKey != key else { return }
        root.chromeKey = key
        root.dateTitle.set(date: date?.formatted(date: .abbreviated, time: .omitted) ?? "Photo", time: date?.formatted(date: .omitted, time: .shortened) ?? "\(selection + 1) of \(data.total)")
        root.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { _ in onClose() })
        root.navigationItem.leftBarButtonItem?.accessibilityLabel = "Close"
        root.navigationItem.leftBarButtonItem?.accessibilityIdentifier = "media-viewer-close"
        root.navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .action, primaryAction: UIAction { _ in onShare() })
        root.navigationItem.rightBarButtonItem?.accessibilityLabel = "Share original"
        if data.values[selection]?["type"].text == "VIDEO" {
            let airPlay = UIBarButtonItem(image: UIImage(systemName: "airplay.video"), primaryAction: UIAction { [weak root] _ in root?.presentAirPlay() })
            airPlay.accessibilityLabel = "AirPlay"; root.navigationItem.rightBarButtonItems = [root.navigationItem.rightBarButtonItem!, airPlay]
        }
        root.refreshAirPlayStopControl()
        root.toolbarItems = NativeMediaViewerStyle.toolbar(favorite: UIAction { _ in onFavorite() }, isFavorite: data.values[selection]?["isFavorite"].flag == true,
            details: UIAction { _ in onDetails() }, utility: NativeMediaViewerStyle.item("rotate.right", "Rotate", UIAction { _ in onRotate() }),
            remove: UIAction(attributes: .destructive) { _ in onDelete() }, removeLabel: "Move to Trash")
        root.strip.onSelect = { selection = $0 }
        root.strip.update(count: data.total, selection: selection)
        root.strip.isHidden = chromeHidden
        navigation.setNavigationBarHidden(chromeHidden, animated: false)
        navigation.setToolbarHidden(chromeHidden, animated: false)
    }
}

@MainActor final class ServerMediaViewerController: UIViewController, NativeAirPlayViewerHost {
    var onStopAirPlay: (() -> Void)?
    private var airPlayActive = false
    func setAirPlayActive(_ active: Bool) { airPlayActive = active; refreshAirPlayStopControl() }
    func refreshAirPlayStopControl() { NativeMediaViewerStyle.installStopControl(on: self, active: airPlayActive) { [weak self] in self?.stopAirPlay() } }
    func stopAirPlay() { NotificationCenter.default.post(name: NativeMediaAirPlayActivity.willStop, object: nil); onStopAirPlay?() }
    func presentAirPlay() {
        guard let item = data.values[data.selected] else { return }
        let loading = UIAlertController(title: "Preparing AirPlay…", message: nil, preferredStyle: .alert)
        let work = Task { @MainActor [weak self] in
            do {
                let file = try await MediaExport.original(item)
                guard !Task.isCancelled else { MediaExport.clean([file]); return }
                guard let self else { MediaExport.clean([file]); return }
                loading.dismiss(animated: true) {
                    MediaAirPlayController.present(sourceItem: AVPlayerItem(url: file), from: self, cleanup: { MediaExport.clean([file]) })
                }
            } catch {
                loading.dismiss(animated: true) { [weak self] in
                    guard let self, !(error is CancellationError) else { return }
                    showLibraryMessage(error.localizedDescription, on: self)
                }
            }
        }
        loading.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in work.cancel() })
        present(loading, animated: true)
    }
    let canvas = UIHostingController(rootView: AnyView(EmptyView()))
    let strip = PhotoFilmstrip()
    let dateTitle = ViewerDateTitle()
    private let data: RemotePages
    var chromeKey: String?
    var contentSelection: Int?
    private var stripBottom: NSLayoutConstraint?
    init(data: RemotePages) { self.data = data; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func viewDidLoad() {
        super.viewDidLoad(); overrideUserInterfaceStyle = .dark; view.backgroundColor = LibraryTheme.viewer
        navigationItem.largeTitleDisplayMode = .never; navigationItem.titleView = dateTitle
        canvas.safeAreaRegions = []; canvas.view.backgroundColor = LibraryTheme.viewer
        NativeMediaViewerStyle.installCanvas(canvas, in: self)
        stripBottom = NativeMediaViewerStyle.installFilmstrip(strip, in: self)
        strip.requestImage = { [weak self] index, completion in
            guard let self else { return nil }
            let task = Task { @MainActor in
                await self.data.load(index)
                guard !Task.isCancelled, let item = self.data.values[index] else { return }
                let image = try? await NativeImages.shared.image("/assets/\(item.id)/thumbnail", maxSize: 108)
                if !Task.isCancelled { completion(image) }
            }
            return { task.cancel() }
        }
    }
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.navigationBar.prefersLargeTitles = false
        navigationController?.view.tintColor = LibraryTheme.text
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); NativeMediaViewerStyle.layoutFilmstrip(stripBottom, in: self) }
}

struct NativeRemotePager: UIViewControllerRepresentable {
    @ObservedObject var data: RemotePages
    @Binding var selection: Int
    var onTap: () -> Void
    var onVideo: () -> Void
    var onVideoChromeHiddenChange: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        controller.dataSource = context.coordinator; controller.delegate = context.coordinator
        controller.setViewControllers([context.coordinator.page(selection)], direction: .forward, animated: false)
        return controller
    }
    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.transitioning {
            if context.coordinator.lastSelection != selection { context.coordinator.queued = selection; context.coordinator.lastSelection = selection }
            return
        }
        context.coordinator.lastSelection = selection
        guard (controller.viewControllers?.first as? IndexedPage)?.index != selection else { return }
        let previous = (controller.viewControllers?.first as? IndexedPage)?.index ?? 0
        controller.setViewControllers([context.coordinator.page(selection)], direction: selection >= previous ? .forward : .reverse, animated: false)
    }
    @MainActor final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: NativeRemotePager
        var transitioning = false
        var queued: Int?
        var lastSelection: Int
        init(_ parent: NativeRemotePager) { self.parent = parent; lastSelection = parent.selection }
        func page(_ index: Int) -> IndexedPage { IndexedPage(index: index, data: parent.data, onTap: parent.onTap, onVideoChromeHiddenChange: parent.onVideoChromeHiddenChange) }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? { guard let page = controller as? IndexedPage, page.index > 0 else { return nil }; return self.page(page.index - 1) }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? { guard let page = controller as? IndexedPage, page.index + 1 < parent.data.total else { return nil }; return self.page(page.index + 1) }
        func pageViewController(_ pageViewController: UIPageViewController, willTransitionTo pendingViewControllers: [UIViewController]) {
            transitioning = true; lastSelection = parent.selection
            if let page = pendingViewControllers.first as? IndexedPage, parent.data.values[page.index]?["type"].text == "VIDEO" { parent.onVideo() }
        }
        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            transitioning = false
            if let queued {
                self.queued = nil
                pageViewController.setViewControllers([page(queued)], direction: .forward, animated: false)
                parent.selection = queued; parent.data.selected = queued; return
            }
            guard completed, let page = pageViewController.viewControllers?.first as? IndexedPage else { return }
            parent.selection = page.index; parent.data.selected = page.index
        }
    }
}
@MainActor final class IndexedPage: UIHostingController<RemoteHostPage> {
    let index: Int
    init(index: Int, data: RemotePages, onTap: @escaping () -> Void, onVideoChromeHiddenChange: @escaping (Bool) -> Void) { self.index = index; super.init(rootView: RemoteHostPage(data: data, index: index, onTap: onTap, onVideoChromeHiddenChange: onVideoChromeHiddenChange)); safeAreaRegions = [] }
    @MainActor required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
struct RemoteHostPage: View {
    @ObservedObject var data: RemotePages
    let index: Int
    var onTap: () -> Void
    var onVideoChromeHiddenChange: (Bool) -> Void
    var body: some View { Group {
        if let item = data.values[index] { RemoteMediaPage(item: item, active: index == data.selected, onTap: onTap, onVideoChromeHiddenChange: onVideoChromeHiddenChange).environmentObject(AppState.shared) }
        else if let error = data.errors[index] { VStack { Text(error); Button("Retry") { Task { await data.load(index) } } } }
        else { ProgressView() }
    }.background(Color(uiColor: LibraryTheme.viewer)).task { await data.load(index) } }
}

private struct ViewerGlassStyle: ViewModifier {
    let corner: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner)) }
        else { content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: corner)) }
    }
}
extension View {
    func viewerGlass(corner: CGFloat) -> some View { modifier(ViewerGlassStyle(corner: corner)) }
}
