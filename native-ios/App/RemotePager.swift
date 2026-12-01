import SwiftUI

@MainActor final class RemotePages: ObservableObject {
    @Published var values: [Int: Item]
    @Published var total: Int
    @Published var selected: Int
    @Published var errors: [Int: String] = [:]
    private var loading: Set<Int> = []
    let path: String
    let api: API
    let itemsKey: String
    init(items: [Item], start: Int, total: Int, path: String, itemsKey: String, api: API = .shared) {
        values = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.offset, $0.element) }); self.total = max(items.count, total); selected = start; self.path = path; self.itemsKey = itemsKey; self.api = api
    }
    func load(_ index: Int, refresh: Bool = false) async {
        guard index >= 0 && index < total, !path.isEmpty, refresh || values[index] == nil else { return }
        let page = index / 60 + 1; guard !loading.contains(page) else { return }; loading.insert(page); defer { loading.remove(page) }
        do {
            let result = try await api.json(path + (path.contains("?") ? "&" : "?") + "size=60&page=\(page)")
            try Task.checkCancellation()
            for (offset, value) in result[itemsKey].items.enumerated() { values[(page - 1) * 60 + offset] = Item(value) }
            if result["pagination"]["total"].count > 0 { total = result["pagination"]["total"].count }
            errors[index] = nil
        } catch { if !Task.isCancelled { errors[index] = error.localizedDescription } }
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
    private var strip: Range<Int> { max(0, at - 30)..<min(data.total, at + 31) }
    @State private var sharing: ActivityFiles?
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("Close", systemImage: "xmark") { dismiss() }.labelStyle(.iconOnly).viewerControl()
                VStack(alignment: .leading, spacing: 3) {
                    Text(data.values[at]?.title ?? "Photo").font(.headline).lineLimit(1)
                    Text("\(at + 1) of \(data.total)").font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted))
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button("Share original", systemImage: "square.and.arrow.up") { if let item = data.values[at] { store.run { sharing = ActivityFiles(files: [try await MediaExport.original(item)]) } } }.labelStyle(.iconOnly).viewerControl()
                if let item = data.values[at] { AssetActions(items: [item]).labelStyle(.iconOnly).viewerControl() }
            }.padding(.horizontal, 16).padding(.vertical, 10).accessibilityIdentifier("photo-viewer-header")
            NativeRemotePager(data: data, selection: $at).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("photo-viewer-canvas")
            ScrollViewReader { proxy in ScrollView(.horizontal) { LazyHStack(spacing: 6) {
                ForEach(strip, id: \.self) { index in
                    Button { at = index } label: {
                        Group { if let item = data.values[index] { ServerThumbnail(path: "/assets/\(item.id)/thumbnail") } else { Color(uiColor: LibraryTheme.surface) } }
                            .frame(width: 48, height: 56).clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
                            .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusSm).stroke(at == index ? Color(uiColor: LibraryTheme.primary) : .clear, lineWidth: 2) }
                    }.buttonStyle(.plain).id(index).accessibilityLabel("Photo \(index + 1)").task { await data.load(index) }
                }
            }.padding(.horizontal, 16).padding(.vertical, 8) }.scrollIndicators(.hidden).frame(height: 72).accessibilityIdentifier("photo-viewer-filmstrip")
                .onChange(of: at) { _, value in proxy.scrollTo(value, anchor: .center) }.onAppear { proxy.scrollTo(at, anchor: .center) } }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(uiColor: LibraryTheme.viewer).ignoresSafeArea()).preferredColorScheme(.dark).tint(Color(uiColor: LibraryTheme.text))
            .sheet(item: $sharing) { ShareActivity(files: $0.files) }
            .onChange(of: at) { _, value in data.selected = value }
            .onChange(of: store.revision) { _, _ in Task { await data.load(at, refresh: true) } }
            .onChange(of: data.total) { _, total in at = min(at, max(0, total - 1)) }
    }

}
struct NativeRemotePager: UIViewControllerRepresentable {
    @ObservedObject var data: RemotePages
    @Binding var selection: Int
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        controller.dataSource = context.coordinator; controller.delegate = context.coordinator
        controller.setViewControllers([context.coordinator.page(selection)], direction: .forward, animated: false)
        return controller
    }
    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.parent = self
        guard (controller.viewControllers?.first as? IndexedPage)?.index != selection else { return }
        let previous = (controller.viewControllers?.first as? IndexedPage)?.index ?? 0
        controller.setViewControllers([context.coordinator.page(selection)], direction: selection >= previous ? .forward : .reverse, animated: false)
    }
    @MainActor final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: NativeRemotePager
        init(_ parent: NativeRemotePager) { self.parent = parent }
        func page(_ index: Int) -> IndexedPage { IndexedPage(index: index, data: parent.data) }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? { guard let page = controller as? IndexedPage, page.index > 0 else { return nil }; return self.page(page.index - 1) }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? { guard let page = controller as? IndexedPage, page.index + 1 < parent.data.total else { return nil }; return self.page(page.index + 1) }
        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) { guard completed, let page = pageViewController.viewControllers?.first as? IndexedPage else { return }; parent.selection = page.index; parent.data.selected = page.index }
    }
}
@MainActor final class IndexedPage: UIHostingController<RemoteHostPage> {
    let index: Int
    init(index: Int, data: RemotePages) { self.index = index; super.init(rootView: RemoteHostPage(data: data, index: index)) }
    @MainActor required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
struct RemoteHostPage: View {
    @ObservedObject var data: RemotePages
    let index: Int
    var body: some View { Group {
        if let item = data.values[index] { RemoteMediaPage(item: item, active: index == data.selected).environmentObject(AppState.shared) }
        else if let error = data.errors[index] { VStack { Text(error); Button("Retry") { Task { await data.load(index) } } } }
        else { ProgressView() }
    }.background(Color(uiColor: LibraryTheme.viewer)).task { await data.load(index) } }
}

private struct ViewerControlStyle: ViewModifier {
    func body(content: Content) -> some View { content.frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()).foregroundStyle(Color(uiColor: LibraryTheme.text)) }
}
extension View { func viewerControl() -> some View { modifier(ViewerControlStyle()) } }
