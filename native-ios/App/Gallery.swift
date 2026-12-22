import SwiftUI

struct MediaDay { var day: String; var items: [Item] }
struct GalleryRoute: Identifiable { let id = UUID(); var items: [Item]; var index: Int; var total: Int; var path: String; var itemsKey: String }
final class CollectionControls: ObservableObject {
    @Published var selecting = false
    @Published var selected: Set<String> = []
    @Published var selectedPhotos: Set<String> = []
    @Published var confirm = false
    @Published var sort: String
    @Published var ascending: Bool
    init(sort: String = "name", ascending: Bool = true) { self.sort = sort; self.ascending = ascending }
    var selectedCount: Int { selected.count + selectedPhotos.count }
    func clearSelection() { selected = []; selectedPhotos = [] }
    func finishSelection() { selecting = false; clearSelection() }
}
struct GallerySelectionSummary: Equatable {
    let count: Int
    let finish: () -> Void
    static func == (lhs: Self, rhs: Self) -> Bool { lhs.count == rhs.count }
}
struct GallerySelectionPreference: PreferenceKey {
    static var defaultValue: GallerySelectionSummary? = nil
    static func reduce(value: inout GallerySelectionSummary?, nextValue: () -> GallerySelectionSummary?) { value = nextValue() ?? value }
}
struct GalleryView: View {
    @EnvironmentObject var store: AppState
    let title: String
    let path: String
    var itemsKey = "items"
    var subjectID: String?
    var leadingContent: AnyView?
    var onRefresh: (() async -> Void)?
    var showEmptyState = true
    var additionalOptions: AnyView?
    var showsTitle = true
    var sectionTitle: String?
    var containerNodes: [ContainerNode] = []
    @StateObject var controls = CollectionControls(sort: "date", ascending: false)
    @State private var items: [Item] = []
    @State private var page = 0
    @State private var total = 0
    @State private var loading = false
    @State private var hasMore = true
    @State private var error: String?
    @State private var viewer: GalleryRoute?
    @State private var loadEpoch = 0
    @State private var headerWidth: CGFloat = 280
    @State private var leadingContentHeight: CGFloat = 0
    @State private var dayPositions: [String: CGFloat] = [:]
    @State private var photoBounds: CGRect?
    private var selecting: Bool {
        get { controls.selecting }
        nonmutating set { controls.selecting = newValue }
    }
    private var selected: Set<String> {
        get { controls.selectedPhotos }
        nonmutating set { controls.selectedPhotos = newValue }
    }
    private var sort: String { controls.sort }
    private var order: String { controls.ascending ? "asc" : "desc" }
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: 120), spacing: 2)] }
    private var identity: String { "\(path)-\(sort)-\(order)-\(store.revision)" }
    private var sections: [MediaDay] {
        guard sort == "date" else { return [MediaDay(day: "", items: items)] }
        var result: [MediaDay] = []
        for item in items {
            let raw = item["localDateTime"].text.isEmpty ? item["fileCreatedAt"].text : item["localDateTime"].text
            let day = raw.isEmpty ? "Unknown date" : String(raw.prefix(10))
            if result.last?.day == day { result[result.count - 1].items.append(item) } else { result.append(MediaDay(day: day, items: [item])) }
        }
        return result
    }
    private var badgeDay: MediaDay? {
        let positioned = items.compactMap { item -> (Item, CGFloat)? in dayPositions[item.id].map { (item, $0) } }
        let underTop = positioned.filter { $0.1 <= 6 }.max { $0.1 < $1.1 }
        guard let item = (underTop ?? positioned.min { $0.1 < $1.1 })?.0 else { return sections.first }
        return sections.first { $0.items.contains { $0.id == item.id } }
    }
    private var showsDateBadge: Bool {
        guard let photoBounds, photoBounds.maxY > 0 else { return false }
        return selecting ? photoBounds.minY <= 6 : photoBounds.minY < -12
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if let leadingContent {
                    leadingContent.background { GeometryReader { proxy in
                        Color.clear.preference(key: GalleryLeadingHeight.self, value: proxy.size.height)
                    } }
                }
                if let error { PageError(message: error) { Task { await load(reset: true) } } }
                if let sectionTitle, !items.isEmpty {
                    GallerySectionHeading(title: sectionTitle).padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4)
                }
                Group {
                    if store.listView {
                        LazyVStack(spacing: 2) { ForEach(items) { item in timelineTile(item).frame(height: 58) } }
                    } else {
                        LazyVGrid(columns: columns, spacing: 2) { ForEach(items) { item in timelineTile(item).aspectRatio(1, contentMode: .fit) } }
                    }
                }.background { GeometryReader { proxy in
                    Color.clear.preference(key: GalleryPhotoBounds.self, value: proxy.frame(in: .named("photo-timeline")))
                } }
                if loading { ProgressView().frame(maxWidth: .infinity) }
            }
        }.background { GeometryReader { proxy in
            Color.clear.onAppear { headerWidth = max(0, proxy.size.width - 32) }
                .onChange(of: proxy.size.width) { _, width in headerWidth = max(0, width - 32) }
        } }.accessibilityIdentifier("server-photo-grid").coordinateSpace(name: "photo-timeline")
            .onPreferenceChange(GalleryDayPositions.self) { dayPositions = $0 }
            .onPreferenceChange(GalleryPhotoBounds.self) { photoBounds = $0 }
            .onPreferenceChange(GalleryLeadingHeight.self) { leadingContentHeight = $0 }
            .overlay {
                if showEmptyState && items.isEmpty && !loading && error == nil {
                    ContentUnavailableView("No photos", systemImage: "photo", description: Text("Photos and videos will appear here."))
                        .padding(.top, leadingContentHeight).allowsHitTesting(false)
                }
            }
            .overlay(alignment: .topLeading) {
                if sort == "date", showsDateBadge, let day = badgeDay {
                    Button {
                        let ids = Set(day.items.map(\.id))
                        if ids.isSubset(of: selected) { selected.subtract(ids) } else { selected.formUnion(ids) }
                    } label: {
                        HStack(spacing: 6) {
                            if selecting { Image(uiImage: PhotoSelectionBadge.image(selected: day.items.allSatisfy { selected.contains($0.id) })) }
                            Text(displayDay(day.day))
                        }.font(.system(size: 13, weight: .bold)).padding(.horizontal, 13).padding(.vertical, 6).foregroundStyle(Color(uiColor: LibraryTheme.text)).viewerGlass(corner: LibraryTheme.radiusPill)
                    }.buttonStyle(.plain).allowsHitTesting(selecting).accessibilityLabel(selecting ? "Select all photos from " + displayDay(day.day) : displayDay(day.day)).accessibilityIdentifier("timeline-date-badge").padding(.leading, 16).padding(.top, 6)
                }
            }.background(Color(uiColor: LibraryTheme.bg)).imadeoPage().navigationTitle("").navigationBarTitleDisplayMode(.inline)
            .preference(key: GallerySelectionPreference.self, value: !showsTitle && selecting ? GallerySelectionSummary(count: controls.selectedCount, finish: controls.finishSelection) : nil)
            .toolbar {
                if showsTitle {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 12) {
                        PageTitle(title: selecting ? "\(controls.selectedCount) selected" : title)
                        if selecting { Button("Done") { controls.finishSelection() }.frame(height: 44) }
                    }.frame(width: headerWidth, height: 44).buttonStyle(.plain).foregroundStyle(Color(uiColor: LibraryTheme.text))
                }
                }
                ToolbarItem(placement: .primaryAction) {
                    if selecting && !selected.isEmpty {
                        AssetActions(items: items.filter { selected.contains($0.id) }, subjectID: subjectID, additionalActions: controls.selected.isEmpty ? nil : AnyView(Button(role: .destructive) { controls.confirm = true } label: { DestructiveActionLabel("Delete selected folders and albums") }))
                    } else { Menu {
                    if selecting && !controls.selected.isEmpty {
                        Button(role: .destructive) { controls.confirm = true } label: { DestructiveActionLabel("Move selected folders and albums to Trash") }
                        Divider()
                    }
                    Group {
                        Picker("Sort", selection: $controls.sort) { Label("Date", systemImage: "calendar").tag("date"); Label("Name", systemImage: "textformat.abc").tag("name"); Label("Type", systemImage: "square.stack.3d.up").tag("type") }
                        Divider()
                        Button(order == "desc" ? "Ascending" : "Descending", systemImage: "arrow.up.arrow.down") { controls.ascending.toggle() }
                        Button(store.listView ? "Show as grid" : "Show as list", systemImage: store.listView ? "square.grid.2x2" : "list.bullet") { store.listView.toggle() }
                        if selecting {
                            Button(containerNodes.isEmpty ? "Select loaded photos" : "Select all items", systemImage: "checkmark.circle.fill") { selected.formUnion(items.map(\.id)); controls.selected.formUnion(containerNodes.map(\.id)) }
                            Button("Clear selection", systemImage: "xmark.circle") { controls.clearSelection() }
                        } else if !containerNodes.isEmpty {
                            Button("Select items", systemImage: "checkmark.circle") { controls.clearSelection(); selecting = true }
                        }
                    }.labelStyle(.titleAndIcon)
                    if let additionalOptions { Divider(); additionalOptions }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel(additionalOptions == nil && containerNodes.isEmpty && leadingContent == nil ? "Photo options" : "Options")
                    }
                }
            }
            .refreshable { await load(reset: true); await onRefresh?() }.task(id: identity) { await load(reset: true) }
            .fullScreenCover(item: $viewer) { route in ServerViewer(items: route.items, start: route.index, total: route.total, path: route.path, itemsKey: route.itemsKey) }
    }
    private func timelineTile(_ item: Item) -> some View {
        tile(item).background { GeometryReader { geometry in Color.clear.preference(key: GalleryDayPositions.self, value: [item.id: geometry.frame(in: .named("photo-timeline")).minY]) } }
            .task { if item.id == items.last?.id { await load() } }
    }
    private func tile(_ item: Item) -> some View {
        Button {
            if selecting { selected = LibrarySelection.toggling(item.id, in: selected) }
            else { viewer = GalleryRoute(items: items, index: items.firstIndex(where: { $0.id == item.id }) ?? 0, total: max(total, items.count), path: path + (path.contains("?") ? "&" : "?") + "sortBy=\(sort)&order=\(order)", itemsKey: itemsKey) }
        } label: {
            if store.listView {
                HStack(spacing: 12) {
                    thumbnail(item).frame(width: 48, height: 48).clipped().clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
                    Text(item.title).font(.subheadline).foregroundStyle(Color(uiColor: LibraryTheme.text)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58).contentShape(Rectangle())
            } else {
                GeometryReader { proxy in thumbnail(item).frame(width: proxy.size.width, height: proxy.size.height).clipped() }.contentShape(Rectangle())
            }
        }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityIdentifier("media-" + item.id).accessibilityValue(selecting ? (selected.contains(item.id) ? "Selected" : "Not selected") : "").highPriorityGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in selecting = true; selected.insert(item.id) })
    }
    private func thumbnail(_ item: Item) -> some View {
        let isSelected = selecting && selected.contains(item.id)
        return ServerThumbnail(path: "/assets/\(item.id)/thumbnail").allowsHitTesting(false).overlay {
            if isSelected { Rectangle().strokeBorder(Color(uiColor: PhotoSelectionBadge.accent), lineWidth: PhotoSelectionBadge.borderWidth) }
        }.overlay(alignment: .bottomTrailing) {
            if selecting { Image(uiImage: PhotoSelectionBadge.image(selected: isSelected)).padding(6) }
            else if item["type"].text == "VIDEO" { MediaTypeBadge() }
        }
    }

    private func load(reset: Bool = false) async {
        if reset { loadEpoch += 1; items = []; page = 0; hasMore = true; controls.clearSelection() }
        guard !loading || reset, hasMore else { return }
        let epoch = loadEpoch; loading = true
        defer { if epoch == loadEpoch { loading = false } }
        do {
            let separator = path.contains("?") ? "&" : "?"
            let search = path.hasPrefix("/assets/search/")
            let json = try await store.api.json(path + separator + "page=\(page + 1)&size=\(search ? 200 : 60)&sortBy=\(sort)&order=\(order)")
            guard epoch == loadEpoch, !Task.isCancelled else { return }
            let list = json[itemsKey].items; let next = list.map(Item.init)
            let existing = Set(items.map(\.id)); items += next.filter { !existing.contains($0.id) }
            page += 1; total = json["pagination"]["total"].count
            hasMore = !path.hasPrefix("/assets/search/") && (total > 0 ? items.count < total : next.count == 60)
            error = nil
        } catch { if epoch == loadEpoch && !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
struct GallerySectionHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: LibraryTheme.muted))
            .frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("gallery-section-" + title.lowercased())
    }
}
private enum AssetPanel: String, Identifiable { case move, share, subject, rename, details, vault; var id: String { rawValue } }
struct AssetActions: View {
    @EnvironmentObject var store: AppState
    let items: [Item]
    var subjectID: String?
    var viewer = false
    var additionalActions: AnyView?
    @State private var panel: AssetPanel?
    @State private var trash = false
    @State private var exporting = false
    @State private var activity: ActivityFiles?
    private var ids: JSON { .strings(items.map(\.id)) }
    var body: some View {
        Menu {
            Button(items.allSatisfy { $0["isFavorite"].flag } ? "Remove from Favorites" : "Add to Favorites", systemImage: "heart") { bulk(["isFavorite": .bool(!items.allSatisfy { $0["isFavorite"].flag })]) }
            Button("Move", systemImage: "folder") { panel = .move }
            Button("Share with people", systemImage: "person.2") { panel = .share }
            Button("Assign person or pet", systemImage: "person.crop.circle") { panel = .subject }
            Button("Download", systemImage: "square.and.arrow.down") { export(save: true) }
            Button(items.allSatisfy { $0["visibility"].text == "LOCKED" } ? "Unlock" : "Lock", systemImage: "lock") {
                if store.vaultUnlocked { lockAssets() } else { panel = .vault }
            }
            if items.count == 1 {
                Button("Rename", systemImage: "pencil") { panel = .rename }
                Button("Details", systemImage: "info.circle") { panel = .details }
            }
            if let subjectID { Button("Move selected detections to another subject") { panel = .subject }; Button("Detach from this subject") { store.run {
                let faces = items.flatMap { $0["faces"].items.map { $0["id"].text } }
                _ = try await store.api.json("/people-and-pets/\(subjectID)/detach", method: "POST", fields: ["faceIds": .strings(faces)]); store.libraryChanged()
            } } }
            if let additionalActions { additionalActions }
            Button(role: .destructive) { trash = true } label: { DestructiveActionLabel("Delete") }
        } label: { Label(exporting ? "Preparing originals…" : "Photo actions", systemImage: viewer ? "ellipsis" : "ellipsis.circle") }.disabled(items.isEmpty || exporting)
        .confirmationDialog("Delete \(items.count) items?", isPresented: $trash) { Button("Delete", role: .destructive) { store.run { _ = try await store.api.json("/assets", method: "DELETE", fields: ["ids": ids]); store.libraryChanged() } } } message: { Text("They can be recovered for 30 days.") }
        .sheet(item: $panel) { kind in sheet(kind) }
        .sheet(item: $activity, onDismiss: { if let activity { MediaExport.clean(activity.files) }; activity = nil }) { ShareActivity(files: $0.files) }
    }
    private func lockAssets() { store.run { _ = try await store.api.json("/assets/lock", method: "PUT", fields: ["ids": ids, "isLocked": .bool(!items.allSatisfy { $0["visibility"].text == "LOCKED" })]); store.libraryChanged() } }
    private func bulk(_ fields: [String: JSON]) { store.run { var values = fields; values["ids"] = ids; _ = try await store.api.json("/assets/bulk", method: "PUT", fields: values); store.libraryChanged() } }
    @ViewBuilder private func sheet(_ kind: AssetPanel) -> some View {
        switch kind {
        case .vault: NavigationStack { NativeVaultPrompt { lockAssets() } }
        case .details: NavigationStack { AssetDetails(item: items[0]) }
        case .rename: NativeEditForm(title: "Rename", fields: [.init("name", "Filename")], initial: ["name": items[0].title]) { values in _ = try await store.api.json("/assets/\(items[0].id)", method: "PUT", fields: ["originalFileName": .string(values["name"] ?? "")]) }
        case .move: NativeMovePicker { destination in
            switch destination {
            case .folder(let id):
                _ = try await store.api.json("/folders/\(id)/assets", method: "PUT", fields: ["assetIds": ids])
            case .album(let id):
                _ = try await store.api.json("/albums/\(id)/assets", method: "PUT", fields: ["assetIds": ids, "removeFromFolder": .bool(true)])
            }
            store.libraryChanged()
        }
        default: NativeItemPicker(kind: kind.rawValue, multiple: kind == .share) { chosen in
            switch kind {
            case .share: _ = try await store.api.json("/assets/share", method: "POST", fields: ["ids": ids, "userIds": .strings(chosen)])
            case .subject:
                guard let id = chosen.first else { return }
                let faces = items.flatMap { $0["faces"].items.map { $0["id"].text } }
                if subjectID != nil && !faces.isEmpty { _ = try await store.api.json("/people-and-pets/faces/reassign", method: "POST", fields: ["faceIds": .strings(faces), "personId": .string(id)]) }
                else { _ = try await store.api.json("/people-and-pets/\(id)/assets", method: "POST", fields: ["assetIds": ids]) }
            default: break
            }
            store.libraryChanged()
        }
        }
    }
    private func export(save: Bool) {
        exporting = true
        Task { var files: [URL] = []; defer { exporting = false }
            do { for item in items { let file = try await MediaExport.original(item); files.append(file); if save { try await MediaExport.save(file, video: item["type"].text == "VIDEO") } }
                if save { MediaExport.clean(files) } else { activity = ActivityFiles(files: files) }
            } catch { MediaExport.clean(files); store.show(error) }
        }
    }
}
private enum MediaMoveDestination: Hashable {
    case folder(String)
    case album(String)
}

private struct NativeMovePicker: View {
    @EnvironmentObject private var store: AppState
    @Environment(\.dismiss) private var dismiss
    let save: (MediaMoveDestination) async throws -> Void
    @State private var folders: [MoveTreeEntry] = []
    @State private var albums: [Item] = []
    @State private var expanded: Set<String> = []
    @State private var albumsExpanded = false
    @State private var chosen: MediaMoveDestination?
    @State private var search = ""
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if let error { PageError(message: error) { Task { await load() } } }
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                    Text("Folders").font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: LibraryTheme.muted)).padding(.bottom, 4)
                    ForEach(visibleFolders) { entry in
                        MoveFolderBranch(entry: entry, chosen: $chosen, expanded: $expanded)
                    }
                    if !albums.isEmpty {
                        Divider().overlay(Color(uiColor: LibraryTheme.border)).padding(.vertical, 8)
                        DisclosureGroup(isExpanded: $albumsExpanded) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(matches(albums)) { MoveDestinationRow(item: $0, destination: .album($0.id), kind: "album", chosen: $chosen) }
                                if matches(albums).isEmpty { Text("No matching albums").foregroundStyle(Color(uiColor: LibraryTheme.muted)) }
                            }.padding(.leading, 16)
                        } label: {
                            Label("Albums", systemImage: "rectangle.stack").font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: LibraryTheme.text)).frame(minHeight: 44)
                        }.tint(Color(uiColor: LibraryTheme.muted))
                    }
                }.padding(16)
            }
            .imadeoPage().navigationTitle("Move")
            .searchable(text: $search, prompt: "Search folders and albums")
            .scrollDismissesKeyboard(.immediately)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move") {
                        guard let chosen else { return }
                        busy = true
                        Task {
                            defer { busy = false }
                            do { try await save(chosen); dismiss() }
                            catch { self.error = error.localizedDescription }
                        }
                    }.disabled(chosen == nil || loading || busy).accessibilityIdentifier("confirm-media-move")
                }
            }
            .task { await load() }
            .onChange(of: search) { _, _ in expandSearchResults() }
            .disabled(busy)
        }.tint(Color(uiColor: LibraryTheme.primary))
    }
    private func matches(_ values: [Item]) -> [Item] { values.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) } }
    private var visibleFolders: [MoveTreeEntry] { folders.compactMap { $0.matching(search) } }
    private func expandSearchResults() {
        func branchIDs(_ entries: [MoveTreeEntry]) -> Set<String> {
            Set(entries.filter { !$0.children.isEmpty }.map(\.id)).union(entries.reduce(into: Set<String>()) { $0.formUnion(branchIDs($1.children)) })
        }
        expanded = search.isEmpty ? [] : branchIDs(visibleFolders)
        albumsExpanded = !search.isEmpty && !matches(albums).isEmpty
    }
    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let suffix = store.vaultUnlocked ? "?includeLocked=true" : ""
            async let folderData = store.api.json("/folders/tree" + suffix)
            async let albumData = store.api.json("/albums" + suffix)
            let values = try await (folderData, albumData)
            guard !Task.isCancelled else { return }
            let tree = MoveTreeEntry.build(values.0.items, albums: values.1.items.map(Item.init))
            folders = tree.folders; albums = tree.albums; error = nil
            expandSearchResults()
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

private struct MoveTreeEntry: Identifiable {
    let item: Item
    let kind: String
    var children: [MoveTreeEntry]
    var id: String { kind + ":" + item.id }
    var destination: MediaMoveDestination { kind == "folder" ? .folder(item.id) : .album(item.id) }
    func matching(_ query: String) -> MoveTreeEntry? {
        guard !query.isEmpty else { return self }
        let matches = children.compactMap { $0.matching(query) }
        guard item.title.localizedCaseInsensitiveContains(query) || !matches.isEmpty else { return nil }
        var result = self
        if !item.title.localizedCaseInsensitiveContains(query) { result.children = matches }
        return result
    }
    static func build(_ values: [JSON], albums: [Item]) -> (folders: [MoveTreeEntry], albums: [Item]) {
        var placed: Set<String> = []
        let byFolder = Dictionary(grouping: albums, by: { $0["folderId"].text })
        func folder(_ value: JSON) -> MoveTreeEntry {
            let item = Item(value)
            let contained = value["albums"].items.map(Item.init)
            var seen: Set<String> = []
            let assigned = (contained + (byFolder[item.id] ?? [])).filter { seen.insert($0.id).inserted }
            placed.formUnion(assigned.map(\.id))
            let children = value["children"].items.map(folder) + assigned.map { MoveTreeEntry(item: $0, kind: "album", children: []) }
            return MoveTreeEntry(item: item, kind: "folder", children: children)
        }
        let folders = values.map(folder)
        return (folders, albums.filter { !placed.contains($0.id) })
    }
}

private struct MoveFolderBranch: View {
    let entry: MoveTreeEntry
    @Binding var chosen: MediaMoveDestination?
    @Binding var expanded: Set<String>
    var body: some View {
        if entry.children.isEmpty {
            MoveDestinationRow(item: entry.item, destination: entry.destination, kind: entry.kind, chosen: $chosen)
        } else {
            DisclosureGroup(isExpanded: Binding(get: { expanded.contains(entry.id) }, set: { value in
                if value { expanded.insert(entry.id) } else { expanded.remove(entry.id) }
                chosen = entry.destination
            })) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(entry.children) { MoveFolderBranch(entry: $0, chosen: $chosen, expanded: $expanded) }
                }.padding(.leading, 16)
            } label: {
                MoveDestinationLabel(item: entry.item, destination: entry.destination, kind: entry.kind, chosen: chosen)
                    .accessibilityElement(children: .combine).accessibilityLabel(entry.item.title)
            }.tint(Color(uiColor: LibraryTheme.muted))
        }
    }
}

private struct MoveDestinationRow: View {
    let item: Item
    let destination: MediaMoveDestination
    let kind: String
    @Binding var chosen: MediaMoveDestination?
    var body: some View {
        Button { chosen = destination } label: {
            MoveDestinationLabel(item: item, destination: destination, kind: kind, chosen: chosen)
        }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityValue(chosen == destination ? "Selected" : "Not selected")
    }
}

private struct MoveDestinationLabel: View {
    let item: Item
    let destination: MediaMoveDestination
    let kind: String
    let chosen: MediaMoveDestination?
    var body: some View {
        HStack(spacing: 10) {
            ContainerCover(node: ContainerNode(item: item, kind: kind)).frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
            Text(item.title).font(.subheadline).foregroundStyle(Color(uiColor: LibraryTheme.text)).frame(maxWidth: .infinity, alignment: .leading)
            if chosen == destination { Image(systemName: "checkmark").foregroundStyle(Color(uiColor: LibraryTheme.primary)) }
        }.padding(.horizontal, 8).frame(minHeight: 44)
            .background(chosen == destination ? Color(uiColor: LibraryTheme.pressed) : Color.clear, in: RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
            .contentShape(Rectangle())
    }
}

struct NativeItemPicker: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    let kind: String
    var multiple = false
    var includeRoot = false
    var title: String?
    let save: ([String]) async throws -> Void
    @State private var entries: [Item] = []
    @State private var chosen: Set<String> = []
    @State private var busy = false
    @State private var loading = true
    @State private var error: String?
    @State private var search = ""
    private var heading: String { kind == "folder" ? "Folders" : kind == "album" ? "Albums" : kind == "subject" ? "People & Pets" : "People" }
    var body: some View { NavigationStack {
        SettingsPage {
            PageSearchField(text: $search, prompt: "Search " + heading.lowercased(), horizontalPadding: 0)
            if let error { PageError(message: error) { Task { await load() } } }
            if loading { ProgressView().frame(maxWidth: .infinity) }
            SettingsCard(title: heading) {
                if includeRoot { destination(nil) }
                ForEach(entries.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { item in
                    destination(item)
                }
                if !loading && error == nil && entries.isEmpty { Text("No " + heading.lowercased()).foregroundStyle(Color(uiColor: LibraryTheme.muted)).frame(maxWidth: .infinity, minHeight: 48) }
            }
        }.imadeoSheetTitle(title ?? (kind == "subject" ? heading : kind == "share" ? "Share with people" : "Move to folder"))
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Choose") {
                busy = true
                Task { defer { busy = false }; do { try await save(Array(chosen)); dismiss() } catch { store.show(error) } }
            }.disabled(busy || chosen.isEmpty) }
        }.task { await load() }
    }.tint(Color(uiColor: LibraryTheme.primary)) }
    private func destination(_ item: Item?) -> some View {
        let id = item?.id ?? ""
        return Button {
            if multiple { chosen = LibrarySelection.toggling(id, in: chosen) } else { chosen = [id] }
        } label: {
            HStack(spacing: 12) {
                if let item, kind == "folder" || kind == "album" {
                    ContainerCover(node: ContainerNode(item: item, kind: kind)).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
                } else {
                    Image(systemName: item == nil ? "folder" : kind == "subject" ? "person.crop.circle" : "person.2")
                        .font(.title2).foregroundStyle(Color(uiColor: LibraryTheme.primary)).frame(width: 48, height: 48)
                }
                Text(item?.title ?? "Root").foregroundStyle(Color(uiColor: LibraryTheme.text)).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: chosen.contains(id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(Color(uiColor: chosen.contains(id) ? LibraryTheme.primary : LibraryTheme.muted))
            }.frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(item?.title ?? "Root").accessibilityValue(chosen.contains(id) ? "Selected" : "Not selected")
    }
    private func load() async {
        loading = true; defer { loading = false }
        do {
            let path = kind == "folder" ? "/folders/tree" : kind == "album" ? "/albums" : kind == "subject" ? "/people-and-pets?minFaces=1&size=500" : "/users"
            let value = try await store.api.json(path)
            if !Task.isCancelled { entries = kind == "folder" ? flattenFolders(value.items) : value.items.map(Item.init); error = nil }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}

func flattenFolders(_ values: [JSON], prefix: String = "") -> [Item] {
    values.flatMap { value -> [Item] in
        var fields = value.fields; let name = prefix + value["name"].text; fields["name"] = .string(name)
        return [Item(.object(fields))] + flattenFolders(value["children"].items, prefix: name + " / ")
    }
}

private func displayDay(_ day: String) -> String {
    let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"
    guard let value = formatter.date(from: day) else { return day }; return value.formatted(date: .long, time: .omitted)
}

private struct GalleryDayPositions: PreferenceKey {
    static var defaultValue: [String: CGFloat] { [:] }
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) { value.merge(nextValue(), uniquingKeysWith: { _, next in next }) }
}

private struct GalleryLeadingHeight: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct GalleryPhotoBounds: PreferenceKey {
    static var defaultValue: CGRect? { nil }
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) { if let next = nextValue() { value = next } }
}
