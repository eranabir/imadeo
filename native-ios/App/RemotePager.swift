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
    @State private var details = false
    @State private var trash = false
    @State private var chromeHidden = false
    private var current: Item? { data.values[at] }
    private var date: Date? { current.flatMap { ISO8601DateFormatter().date(from: $0["localDateTime"].text) ?? ISO8601DateFormatter().date(from: $0["createdAt"].text) } }
    var body: some View {
        ZStack {
            NativeRemotePager(data: data, selection: $at, onTap: { withAnimation(.easeInOut(duration: 0.2)) { chromeHidden.toggle() } }).frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityIdentifier("photo-viewer-canvas")
            VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button("Close", systemImage: "chevron.left") { dismiss() }.labelStyle(.iconOnly).viewerControl()
                VStack(spacing: 2) {
                    Text(date?.formatted(date: .abbreviated, time: .omitted) ?? current?.title ?? "Photo").font(.headline).lineLimit(1)
                    Text(date?.formatted(date: .omitted, time: .shortened) ?? "\(at + 1) of \(data.total)").font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted))
                }.padding(.horizontal, 24).padding(.vertical, 6).viewerGlass(corner: LibraryTheme.radiusPill).frame(maxWidth: .infinity)
                if let item = current { AssetActions(items: [item], viewer: true).labelStyle(.iconOnly).viewerControl() }
            }.padding(.horizontal, 16).frame(height: 52).padding(.top, 8).opacity(chromeHidden ? 0 : 1).accessibilityIdentifier("photo-viewer-header")
            Spacer(minLength: 0)
            VStack(spacing: 12) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) { LazyHStack(spacing: 2) {
                        ForEach(strip, id: \.self) { index in
                            Button { at = index } label: {
                                Group { if let item = data.values[index] { ServerThumbnail(path: "/assets/\(item.id)/thumbnail") } else { Color(uiColor: LibraryTheme.surface) } }
                                    .frame(width: at == index ? 36 : 20, height: 32).clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
                                    .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusSm).stroke(at == index ? Color(uiColor: LibraryTheme.text) : .clear, lineWidth: 2) }
                            }.buttonStyle(.plain).id(index).accessibilityLabel("Photo \(index + 1)").accessibilityValue(at == index ? "Current photo" : "").task { await data.load(index) }
                        }
                    }.padding(.horizontal, 8).padding(.vertical, 6) }.scrollIndicators(.hidden).frame(height: 44).accessibilityIdentifier("photo-viewer-filmstrip")
                        .onChange(of: at) { _, value in proxy.scrollTo(value, anchor: .center) }.onAppear { proxy.scrollTo(at, anchor: .center) }
                }
                HStack(spacing: 16) {
                    dockButton("Share original", "square.and.arrow.up") { if let item = current { store.run { sharing = ActivityFiles(files: [try await MediaExport.original(item)]) } } }.viewerControl()
                    HStack(spacing: 0) {
                    dockButton(current?["isFavorite"].flag == true ? "Remove from Favorites" : "Add to Favorites", current?["isFavorite"].flag == true ? "heart.fill" : "heart") { if let item = current { store.run { _ = try await store.api.json("/assets/bulk", method: "PUT", fields: ["ids": .strings([item.id]), "isFavorite": .bool(!item["isFavorite"].flag)]); store.libraryChanged() } } }
                    dockButton("Details", "info.circle") { details = true }
                    dockButton("Rotate", "rotate.right") { if let item = current { store.run { _ = try await store.api.json("/assets/\(item.id)", method: "PUT", fields: ["rotation": .number(Double((item["rotation"].count + 90) % 360))]); store.libraryChanged() } } }
                    }.padding(.horizontal, 4).frame(height: 44).viewerGlass(corner: LibraryTheme.radiusPill)
                    dockButton("Move to Trash", "trash") { trash = true }.viewerControl()
                }.frame(maxWidth: 500).frame(height: 52).accessibilityIdentifier("photo-viewer-toolbar")
            }.padding(.horizontal, 16).padding(.bottom, 8).opacity(chromeHidden ? 0 : 1).allowsHitTesting(!chromeHidden)
            }.allowsHitTesting(!chromeHidden)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(uiColor: LibraryTheme.viewer).ignoresSafeArea()).preferredColorScheme(.dark).tint(Color(uiColor: LibraryTheme.text))
            .sheet(item: $sharing, onDismiss: { if let sharing { MediaExport.clean(sharing.files) }; sharing = nil }) { ShareActivity(files: $0.files) }
            .sheet(isPresented: $details) { if let item = current { NavigationStack { AssetDetails(item: item).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { details = false } } } } } }
            .confirmationDialog("Move to Trash?", isPresented: $trash) { Button("Move to Trash", role: .destructive) { if let item = current { store.run { _ = try await store.api.json("/assets", method: "DELETE", fields: ["ids": .strings([item.id])]); store.libraryChanged(); dismiss() } } } } message: { Text("It can be recovered for 30 days.") }
            .onChange(of: at) { _, value in data.selected = value }
            .onChange(of: store.revision) { _, _ in Task { await data.load(at, refresh: true) } }
            .onChange(of: data.total) { _, total in at = min(at, max(0, total - 1)) }
    }
    private func dockButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).labelStyle(.iconOnly).font(.system(size: 20)).frame(maxWidth: .infinity, minHeight: 44).buttonStyle(.plain)
    }
}

struct NativeRemotePager: UIViewControllerRepresentable {
    @ObservedObject var data: RemotePages
    @Binding var selection: Int
    var onTap: () -> Void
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
        func page(_ index: Int) -> IndexedPage { IndexedPage(index: index, data: parent.data, onTap: parent.onTap) }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerBefore controller: UIViewController) -> UIViewController? { guard let page = controller as? IndexedPage, page.index > 0 else { return nil }; return self.page(page.index - 1) }
        func pageViewController(_ pageViewController: UIPageViewController, viewControllerAfter controller: UIViewController) -> UIViewController? { guard let page = controller as? IndexedPage, page.index + 1 < parent.data.total else { return nil }; return self.page(page.index + 1) }
        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool, previousViewControllers: [UIViewController], transitionCompleted completed: Bool) { guard completed, let page = pageViewController.viewControllers?.first as? IndexedPage else { return }; parent.selection = page.index; parent.data.selected = page.index }
    }
}
@MainActor final class IndexedPage: UIHostingController<RemoteHostPage> {
    let index: Int
    init(index: Int, data: RemotePages, onTap: @escaping () -> Void) { self.index = index; super.init(rootView: RemoteHostPage(data: data, index: index, onTap: onTap)) }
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

private struct ViewerControlStyle: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.frame(width: 44, height: 44).glassEffect(.regular.interactive(), in: Circle()) }
        else { content.frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle()) }
    }
}
private struct ViewerGlassStyle: ViewModifier {
    let corner: CGFloat
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.glassEffect(.regular, in: RoundedRectangle(cornerRadius: corner)) }
        else { content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: corner)) }
    }
}
extension View {
    func viewerControl() -> some View { modifier(ViewerControlStyle()) }
    func viewerGlass(corner: CGFloat) -> some View { modifier(ViewerGlassStyle(corner: corner)) }
}
