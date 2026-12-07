import SwiftUI
import Photos

struct SearchHit: Identifiable, Hashable {
    enum Kind: String, CaseIterable {
        case phone, folder, album, subject, place, device
        var title: String { switch self {
        case .phone: return "On this iPhone"
        case .folder: return "Folders"
        case .album: return "Albums"
        case .subject: return "People & Pets"
        case .place: return "Places"
        case .device: return "Devices"
        } }
        var symbol: String { switch self {
        case .phone: return "iphone"
        case .folder: return "folder"
        case .album: return "rectangle.stack"
        case .subject: return "person.crop.square"
        case .place: return "mappin.and.ellipse"
        case .device: return "externaldrive"
        } }
    }
    let kind: Kind
    let item: Item
    var id: String { kind.rawValue + ":" + (kind == .place ? item.placeID : item.id) }
    var title: String { kind == .place ? [item["city"].text, item["state"].text, item["country"].text].filter { !$0.isEmpty }.joined(separator: ", ") : item.title }
}

/** Each source can finish independently; one unavailable service never hides other matches. */
@MainActor final class AppSearch: ObservableObject {
    enum Source: String, CaseIterable, Sendable {
        case files, descriptions, folders, albums, subjects, places, devices, phone
        func path(_ text: String, page: Int = 1) -> String {
            switch self {
            case .files: return "/assets?filename=" + escaped(text) + "&size=60&page=\(page)"
            case .descriptions: return "/assets/search/context?text=" + escaped(text) + "&size=200"
            case .folders: return "/folders/tree"
            case .albums: return "/albums"
            case .subjects: return "/people-and-pets?minFaces=1"
            case .places: return "/assets/places"
            case .devices: return "/devices"
            case .phone: return ""
            }
        }
    }
    typealias Loader = @Sendable (Source, String, Set<String>, Int) async throws -> JSON
    @Published private(set) var hits: [SearchHit] = []
    @Published private(set) var media: [Item] = []
    @Published private(set) var loading = false
    @Published private(set) var loadingMore = false
    @Published private(set) var unavailable: Set<Source> = []
    @Published private(set) var canLoadMore = false
    private var responses: [Source: JSON] = [:]
    private var metadataCache: [Source: JSON] = [:]
    private var cacheRevision = -1
    private var generation = 0
    private var query = ""
    private var filePage = 1
    private let loader: Loader
    init(loader: @escaping Loader = { source, query, excluded, page in
        if source == .phone { return try await PhoneSearch.find(query, excluding: excluded) }
        return try await API.shared.json(source.path(query, page: page))
    }) { self.loader = loader }

    func search(_ text: String, excluding: Set<String> = [], revision: Int = 0, delay: Duration = .milliseconds(350)) async {
        if revision != cacheRevision { metadataCache = [:]; cacheRevision = revision }
        generation += 1
        let epoch = generation
        query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        responses = [:]; hits = []; media = []; unavailable = []; filePage = 1; canLoadMore = false; loadingMore = false
        loading = !query.isEmpty
        guard !query.isEmpty else { return }
        let currentQuery = query, load = loader
        defer { if generation == epoch { loading = false } }
        do { try await Task.sleep(for: delay); try Task.checkCancellation() } catch { return }
        await withTaskGroup(of: (Source, JSON?, String?).self) { group in
            for source in Source.allCases {
                if let cached = metadataCache[source] { responses[source] = cached; rebuild(); continue }
                group.addTask {
                    do { return (source, try await load(source, currentQuery, excluding, 1), nil) }
                    catch { return (source, nil, error.localizedDescription) }
                }
            }
            for await (source, value, _) in group {
                guard generation == epoch, !Task.isCancelled else { group.cancelAll(); return }
                if let value {
                    responses[source] = value
                    if ![Source.files, .descriptions, .phone].contains(source) { metadataCache[source] = value }
                } else { unavailable.insert(source) }
                rebuild()
            }
        }
    }
    func loadMore() async {
        guard canLoadMore, !loadingMore else { return }
        let epoch = generation, next = filePage + 1, currentQuery = query
        loadingMore = true
        defer { if generation == epoch { loadingMore = false } }
        do {
            let response = try await loader(.files, currentQuery, [], next)
            guard generation == epoch, !Task.isCancelled else { return }
            let previous = responses[.files]?["items"].items ?? []
            var fields = response.fields; fields["items"] = .array(previous + response["items"].items)
            responses[.files] = .object(fields); filePage = next; unavailable.remove(.files); rebuild()
        } catch { if generation == epoch, !Task.isCancelled { unavailable.insert(.files); canLoadMore = false } }
    }
    private func rebuild() {
        var ids: Set<String> = []
        media = ([Source.files, .descriptions].flatMap { responses[$0]?["items"].items ?? [] }).map(Item.init).filter { ids.insert($0.id).inserted }
        let files = responses[.files] ?? .null
        canLoadMore = files["items"].items.count < files["pagination"]["total"].count
        func matches(_ item: Item, fields: [String]) -> Bool { fields.contains { item[$0].text.localizedCaseInsensitiveContains(query) } }
        var result: [SearchHit] = []
        func append(_ values: [JSON], kind: SearchHit.Kind, fields: [String]) {
            for value in values {
                let item = Item(value)
                guard !item["isLocked"].flag, !item["isHidden"].flag, item["deletedAt"].text.isEmpty, matches(item, fields: fields) else { continue }
                result.append(SearchHit(kind: kind, item: item))
            }
        }
        func folders(_ values: [JSON]) {
            for value in values where !value["isLocked"].flag {
                append([value], kind: .folder, fields: ["name"])
                folders(value["children"].items)
            }
        }
        folders(responses[.folders]?.items ?? [])
        append(responses[.albums]?.items ?? [], kind: .album, fields: ["name", "albumName"])
        append(responses[.subjects]?.items ?? [], kind: .subject, fields: ["name", "species"])
        append(responses[.places]?.items ?? [], kind: .place, fields: ["city", "state", "country"])
        append(responses[.devices]?.items ?? [], kind: .device, fields: ["name", "model"])
        // PhoneSearch already matches filenames and dates using local metadata only.
        result += (responses[.phone]?.items ?? []).map { SearchHit(kind: .phone, item: Item($0)) }
        var seen: Set<String> = []
        hits = result.filter { seen.insert($0.id).inserted }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

private enum PhoneSearch {
    static func find(_ text: String, excluding: Set<String>) async throws -> JSON {
        let task = Task.detached(priority: .userInitiated) { () throws -> JSON in
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard access == .authorized || access == .limited else { return .array([]) }
            let options = PHFetchOptions(); options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let assets = PHAsset.fetchAssets(with: options)
            var matches: [JSON] = []
            let isoFormatter = ISO8601DateFormatter()
            for index in 0..<assets.count {
                try Task.checkCancellation()
                let asset = assets.object(at: index)
                guard !excluding.contains(asset.localIdentifier), !asset.isHidden else { continue }
                let name = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? ""
                let date = asset.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? ""
                let isoDate = asset.creationDate.map { isoFormatter.string(from: $0) } ?? ""
                if [name, date, isoDate].contains(where: { $0.localizedCaseInsensitiveContains(text) }) {
                    matches.append(.object(["id": .string(asset.localIdentifier), "originalFileName": .string(name), "type": .string(asset.mediaType == .video ? "VIDEO" : "IMAGE")]))
                }
            }
            return .array(matches)
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }
}

struct SearchView: View {
    @EnvironmentObject var store: AppState
    @StateObject private var search = AppSearch()
    @State private var text = ""
    @State private var retry = 0
    @State private var viewer: GalleryRoute?
    @State private var phone: SearchHit?
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LibraryPageHeading(title: "Search").accessibilityIdentifier("search-page-header")
            PageSearchField(text: $text, prompt: "Search everything").submitLabel(.search).onSubmit {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            if query.isEmpty {
                ContentUnavailableView("Search everything", systemImage: "magnifyingglass", description: Text("Find photos, videos, folders, albums, people, pets, places and devices."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if !search.unavailable.isEmpty {
                            Button("Some results are unavailable. Try again", systemImage: "arrow.clockwise") { retry += 1 }.font(.subheadline)
                        }
                        ForEach(SearchHit.Kind.allCases, id: \.self) { kind in
                            let hits = search.hits.filter { $0.kind == kind }
                            if !hits.isEmpty {
                                Text(kind.title).font(.headline)
                                ForEach(hits) { hit in
                                    if kind == .phone { Button { phone = hit } label: { row(hit) }.buttonStyle(.plain).accessibilityIdentifier("search-" + hit.id) }
                                    else { NavigationLink { destination(hit) } label: { row(hit) }.buttonStyle(.plain).accessibilityIdentifier("search-" + hit.id) }
                                }
                            }
                        }
                        if !search.media.isEmpty {
                            Text("Photos & videos").font(.headline)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 2)], spacing: 2) {
                                ForEach(Array(search.media.enumerated()), id: \.element.id) { index, item in
                                    Button {
                                        viewer = GalleryRoute(items: search.media, index: index, total: search.media.count, path: "", itemsKey: "items")
                                    } label: {
                                        ServerThumbnail(path: "/assets/\(item.id)/thumbnail").aspectRatio(1, contentMode: .fill).clipped()
                                            .overlay(alignment: .bottomTrailing) { if item["type"].text == "VIDEO" { Image(systemName: "play.fill").padding(6) } }
                                    }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityIdentifier("search-media-" + item.id)
                                }
                            }
                            if search.canLoadMore { ProgressView().frame(maxWidth: .infinity).task { await search.loadMore() }.id(search.media.count) }
                        }
                        if search.loading || search.loadingMore { ProgressView().frame(maxWidth: .infinity) }
                        if !search.loading, search.hits.isEmpty, search.media.isEmpty, search.unavailable.isEmpty { ContentUnavailableView.search(text: query) }
                    }.padding(16)
                }.scrollDismissesKeyboard(.interactively)
            }
        }.imadeoPage().navigationTitle("")
            .task(id: "\(text)|\(retry)|\(store.revision)") { await search.search(text, excluding: store.excludedIDs, revision: store.revision) }
            .fullScreenCover(item: $viewer) { route in ServerViewer(items: route.items, start: route.index, total: route.total, path: route.path, itemsKey: route.itemsKey) }
            .fullScreenCover(item: $phone) { hit in PhoneSearchViewer(ids: search.hits.filter { $0.kind == .phone }.map { $0.item.id }, selected: hit.item.id, store: store) }
    }
    private func row(_ hit: SearchHit) -> some View {
        HStack(spacing: 12) {
            Image(systemName: hit.kind == .subject && hit.item["kind"].text == "PET" ? "pawprint" : hit.kind.symbol).frame(width: 24).foregroundStyle(Color(uiColor: LibraryTheme.primary))
            Text(hit.title).foregroundStyle(Color(uiColor: LibraryTheme.text)).frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted))
        }.frame(minHeight: 44).contentShape(Rectangle())
    }
    @ViewBuilder private func destination(_ hit: SearchHit) -> some View {
        switch hit.kind {
        case .folder: FolderView(folder: hit.item)
        case .album: GalleryView(title: hit.title, path: "/albums/" + escaped(hit.item.id), itemsKey: "assets")
        case .subject: SubjectView(item: hit.item)
        case .place: GalleryView(title: hit.title, path: placePath(hit.item))
        case .device: DeviceView(item: hit.item)
        case .phone: EmptyView()
        }
    }
}

private struct PhoneSearchViewer: UIViewControllerRepresentable {
    let ids: [String]
    let selected: String
    let store: AppState
    func makeUIViewController(context: Context) -> UINavigationController {
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var byID: [String: PHAsset] = [:]
        fetched.enumerateObjects { asset, _, _ in byID[asset.localIdentifier] = asset }
        let assets = ids.compactMap { byID[$0] }
        return UINavigationController(rootViewController: NativePhotoViewer(assets: assets, start: assets.firstIndex { $0.localIdentifier == selected } ?? 0, host: store))
    }
    func updateUIViewController(_ controller: UINavigationController, context: Context) {}
}
