import SwiftUI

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
    private var date: Date? { current.flatMap { ISO8601DateFormatter().date(from: $0["localDateTime"].text) ?? ISO8601DateFormatter().date(from: $0["createdAt"].text) } }
    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
            NativeRemotePager(data: data, selection: $at, onTap: { withAnimation { chromeHidden.toggle() } }, onVideo: { chromeHidden = false })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(uiColor: LibraryTheme.viewer))
                .accessibilityIdentifier("photo-viewer-canvas")
                .safeAreaInset(edge: .bottom) {
                    if !chromeHidden { ServerFilmstrip(data: data, selection: $at).frame(height: 44).padding(.horizontal, 16).padding(.vertical, 8) }
                }
                .navigationTitle(date?.formatted(date: .abbreviated, time: .shortened) ?? current?.title ?? "Photo")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Share original", systemImage: "square.and.arrow.up") { if let item = current { store.run { sharing = ActivityFiles(files: [try await MediaExport.original(item)]) } } }
                    }
                    ToolbarItemGroup(placement: .bottomBar) {
                        Spacer()
                        Button(current?["isFavorite"].flag == true ? "Remove from Favorites" : "Add to Favorites", systemImage: current?["isFavorite"].flag == true ? "heart.fill" : "heart") { if let item = current { store.run { _ = try await store.api.json("/assets/bulk", method: "PUT", fields: ["ids": .strings([item.id]), "isFavorite": .bool(!item["isFavorite"].flag)]); store.libraryChanged() } } }
                        Button("Details", systemImage: "info.circle") { details = true }
                        Button("Rotate", systemImage: "rotate.right") { if let item = current { store.run { _ = try await store.api.json("/assets/\(item.id)", method: "PUT", fields: ["rotation": .number(Double((item["rotation"].count + 90) % 360))]); store.libraryChanged() } } }
                        Spacer()
                        Button("Move to Trash", systemImage: "trash", role: .destructive) { trash = true }
                    }
                }
                .toolbar(chromeHidden ? .hidden : .visible, for: .navigationBar, .bottomBar)
                .ignoresSafeArea(.container, edges: geometry.size.width > geometry.size.height * 0.55 ? .bottom : [])
            }
        }.preferredColorScheme(.dark).tint(Color(uiColor: LibraryTheme.text))
        .sheet(item: $sharing, onDismiss: { if let sharing { MediaExport.clean(sharing.files) }; sharing = nil }) { ShareActivity(files: $0.files) }
            .sheet(isPresented: $details) { if let item = current { NavigationStack { AssetDetails(item: item).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { details = false } } } } } }
            .confirmationDialog("Move to Trash?", isPresented: $trash) { Button("Move to Trash", role: .destructive) { if let item = current { store.run { _ = try await store.api.json("/assets", method: "DELETE", fields: ["ids": .strings([item.id])]); store.libraryChanged(); dismiss() } } } } message: { Text("It can be recovered for 30 days.") }
            .onChange(of: at) { _, value in data.selected = value; if data.values[value]?["type"].text == "VIDEO" { chromeHidden = false } }
            .onChange(of: current?["type"].text) { _, type in if type == "VIDEO" { chromeHidden = false } }
            .onChange(of: store.revision) { _, _ in Task { await data.load(at, refresh: true) } }
            .onChange(of: data.total) { _, total in at = min(at, max(0, total - 1)) }
    }
}

struct NativeRemotePager: UIViewControllerRepresentable {
    @ObservedObject var data: RemotePages
    @Binding var selection: Int
    var onTap: () -> Void
    var onVideo: () -> Void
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
        func page(_ index: Int) -> IndexedPage { IndexedPage(index: index, data: parent.data, onTap: parent.onTap) }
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
    init(index: Int, data: RemotePages, onTap: @escaping () -> Void) { self.index = index; super.init(rootView: RemoteHostPage(data: data, index: index, onTap: onTap)); safeAreaRegions = [] }
    @MainActor required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
struct RemoteHostPage: View {
    @ObservedObject var data: RemotePages
    let index: Int
    var onTap: () -> Void
    var body: some View { Group {
        if let item = data.values[index] { RemoteMediaPage(item: item, active: index == data.selected, onTap: onTap).environmentObject(AppState.shared) }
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

/** All server indices share one virtualized, stable native scroll surface. */
struct ServerFilmstrip: UIViewRepresentable {
    @ObservedObject var data: RemotePages
    @Binding var selection: Int
    func makeUIView(context: Context) -> PhotoFilmstrip {
        let view = PhotoFilmstrip()
        view.requestImage = { index, completion in
            let task = Task { @MainActor in
                await data.load(index)
                guard !Task.isCancelled, let item = data.values[index] else { return }
                let image = try? await NativeImages.shared.image("/assets/\(item.id)/thumbnail", maxSize: 108)
                guard !Task.isCancelled else { return }; completion(image)
            }
            return { task.cancel() }
        }
        return view
    }
    func updateUIView(_ view: PhotoFilmstrip, context: Context) {
        view.onSelect = { selection = $0 }
        view.update(count: data.total, selection: selection)
    }
}
