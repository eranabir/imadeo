import SwiftUI

struct MediaDay { var day: String; var items: [Item] }
struct GalleryRoute: Identifiable { let id = UUID(); var items: [Item]; var index: Int; var total: Int; var path: String; var itemsKey: String }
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
    @State private var items: [Item] = []
    @State private var page = 0
    @State private var total = 0
    @State private var loading = false
    @State private var hasMore = true
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var sort = "date"
    @State private var order = "desc"
    @State private var error: String?
    @State private var viewer: GalleryRoute?
    @State private var loadEpoch = 0
    @State private var dayPositions: [String: CGFloat] = [:]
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
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if let leadingContent { leadingContent }
                if let error { Text(error).foregroundStyle(Color(uiColor: LibraryTheme.danger)); Button("Retry") { Task { await load(reset: true) } } }
                if store.listView {
                    LazyVStack(spacing: 2) { ForEach(items) { item in timelineTile(item).frame(height: 58) } }
                } else {
                    LazyVGrid(columns: columns, spacing: 2) { ForEach(items) { item in timelineTile(item).aspectRatio(1, contentMode: .fit) } }
                }
                if loading { ProgressView().frame(maxWidth: .infinity) }
                if showEmptyState && items.isEmpty && !loading && error == nil { ContentUnavailableView("No photos", systemImage: "photo", description: Text("Photos and videos will appear here.")) }
            }
        }.accessibilityIdentifier("server-photo-grid").coordinateSpace(name: "photo-timeline")
            .onPreferenceChange(GalleryDayPositions.self) { dayPositions = $0 }
            .overlay(alignment: .topLeading) {
                if sort == "date", let day = badgeDay, selecting || (dayPositions[items.first?.id ?? ""] ?? -.infinity) < -12 {
                    Button {
                        let ids = Set(day.items.map(\.id))
                        if ids.isSubset(of: selected) { selected.subtract(ids) } else { selected.formUnion(ids) }
                    } label: {
                        HStack(spacing: 6) {
                            if selecting { Image(systemName: day.items.allSatisfy { selected.contains($0.id) } ? "checkmark.circle.fill" : "circle") }
                            Text(displayDay(day.day))
                        }.font(.system(size: 13, weight: .bold)).padding(.horizontal, 13).padding(.vertical, 6).foregroundStyle(Color(uiColor: LibraryTheme.text)).viewerGlass(corner: LibraryTheme.radiusPill)
                    }.buttonStyle(.plain).allowsHitTesting(selecting).accessibilityLabel(selecting ? "Select all photos from " + displayDay(day.day) : displayDay(day.day)).accessibilityIdentifier("timeline-date-badge").padding(.leading, 16).padding(.top, 6)
                }
            }.background(Color(uiColor: LibraryTheme.bg)).imadeoPage().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 12) {
                        Text(selecting ? "\(selected.count) selected" : title).font(.headline).lineLimit(1).frame(width: 140, alignment: .leading)
                        Button(selecting ? "Done" : "Select") { selecting.toggle(); selected.removeAll() }.accessibilityLabel(selecting ? "Done selecting" : "Select photos").frame(width: 88, height: 44).viewerGlass(corner: LibraryTheme.radiusPill)
                        Menu {
                            if selecting && !selected.isEmpty { AssetActions(items: items.filter { selected.contains($0.id) }, subjectID: subjectID); Divider() }
                            Group {
                                Picker("Sort", selection: $sort) { Label("Date", systemImage: "calendar").tag("date"); Label("Name", systemImage: "textformat.abc").tag("name"); Label("Type", systemImage: "square.stack.3d.up").tag("type") }
                                Divider()
                                Button(order == "desc" ? "Ascending" : "Descending", systemImage: "arrow.up.arrow.down") { order = order == "desc" ? "asc" : "desc" }
                                Button(store.listView ? "Show as grid" : "Show as list", systemImage: store.listView ? "square.grid.2x2" : "list.bullet") { store.listView.toggle() }
                                if selecting { Button("Select loaded photos", systemImage: "checkmark.circle.fill") { selected.formUnion(items.map(\.id)) }; Button("Clear selection", systemImage: "xmark.circle") { selected = [] } }
                                Button(selecting ? "Done selecting" : "Select photos", systemImage: "checkmark.circle") { selecting.toggle(); selected.removeAll() }
                            }.labelStyle(.titleAndIcon)
                            if let additionalOptions { Divider(); additionalOptions }
                        } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).viewerGlass(corner: LibraryTheme.radiusPill) }
                        .accessibilityLabel(additionalOptions == nil ? "Photo options" : "Options")
                    }.buttonStyle(.plain).foregroundStyle(Color(uiColor: LibraryTheme.text))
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
                }.padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 58, maxHeight: 58).contentShape(Rectangle())
            } else {
                GeometryReader { proxy in thumbnail(item).frame(width: proxy.size.width, height: proxy.size.height).clipped() }.contentShape(Rectangle())
            }
        }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityIdentifier("media-" + item.id).accessibilityValue(selecting ? (selected.contains(item.id) ? "Selected" : "Not selected") : "").contextMenu { AssetActions(items: [item], subjectID: subjectID) }
    }
    private func thumbnail(_ item: Item) -> some View {
        ServerThumbnail(path: "/assets/\(item.id)/thumbnail").allowsHitTesting(false).overlay(alignment: .bottomTrailing) {
            if selecting { Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle").foregroundStyle(Color(uiColor: LibraryTheme.primary)).padding(6) }
            else if item["type"].text == "VIDEO" { Image(systemName: "play.fill").padding(6) }
        }
    }

    private func load(reset: Bool = false) async {
        if reset { loadEpoch += 1; items = []; page = 0; hasMore = true; selected = [] }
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
private enum AssetPanel: String, Identifiable { case folder, album, share, subject, rename, details, vault; var id: String { rawValue } }
struct AssetActions: View {
    @EnvironmentObject var store: AppState
    let items: [Item]
    var subjectID: String?
    var viewer = false
    @State private var panel: AssetPanel?
    @State private var copy = false
    @State private var trash = false
    @State private var exporting = false
    @State private var activity: ActivityFiles?
    private var ids: JSON { .strings(items.map(\.id)) }
    var body: some View {
        Menu {
            Button(items.allSatisfy { $0["isFavorite"].flag } ? "Remove from Favorites" : "Add to Favorites", systemImage: "heart") { bulk(["isFavorite": .bool(!items.allSatisfy { $0["isFavorite"].flag })]) }
            Button(items.allSatisfy { $0["visibility"].text == "ARCHIVE" } ? "Unarchive" : "Archive", systemImage: "archivebox") { bulk(["visibility": .string(items.allSatisfy { $0["visibility"].text == "ARCHIVE" } ? "TIMELINE" : "ARCHIVE")]) }
            Button("Move to folder", systemImage: "folder") { panel = .folder }
            Button("Move to album") { copy = false; panel = .album }
            Button("Copy to album") { copy = true; panel = .album }
            Button("Share with people", systemImage: "person.2") { panel = .share }
            Button("Assign person or pet", systemImage: "person.crop.circle") { panel = .subject }
            Button("Share originals", systemImage: "square.and.arrow.up") { export(save: false) }
            Button("Save originals to Photos", systemImage: "square.and.arrow.down") { export(save: true) }
            Button(items.allSatisfy { $0["visibility"].text == "LOCKED" } ? "Unlock" : "Lock", systemImage: "lock") {
                if store.vaultUnlocked { lockAssets() } else { panel = .vault }
            }
            if items.count == 1 {
                Button("Rename") { panel = .rename }
                Button("Rotate", systemImage: "rotate.right") { store.run { _ = try await store.api.json("/assets/\(items[0].id)", method: "PUT", fields: ["rotation": .number(Double((items[0]["rotation"].count + 90) % 360))]); store.libraryChanged() } }
                Button("Details", systemImage: "info.circle") { panel = .details }
            }
            if let subjectID { Button("Move selected detections to another subject") { panel = .subject }; Button("Detach from this subject") { store.run {
                let faces = items.flatMap { $0["faces"].items.map { $0["id"].text } }
                _ = try await store.api.json("/people-and-pets/\(subjectID)/detach", method: "POST", fields: ["faceIds": .strings(faces)]); store.libraryChanged()
            } } }
            Button("Move to Trash", systemImage: "trash", role: .destructive) { trash = true }
        } label: { Label(exporting ? "Preparing originals…" : "Photo actions", systemImage: viewer ? "ellipsis" : "ellipsis.circle") }.disabled(items.isEmpty || exporting)
        .confirmationDialog("Move \(items.count) items to Trash?", isPresented: $trash) { Button("Move to Trash", role: .destructive) { store.run { _ = try await store.api.json("/assets", method: "DELETE", fields: ["ids": ids]); store.libraryChanged() } } } message: { Text("They can be recovered for 30 days.") }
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
        default: NativeItemPicker(kind: kind.rawValue, multiple: kind == .share, includeRoot: kind == .folder) { chosen in
            switch kind {
            case .folder:
                if let id = chosen.first, !id.isEmpty { _ = try await store.api.json("/folders/\(id)/assets", method: "PUT", fields: ["assetIds": ids]) }
                else { _ = try await store.api.json("/assets/bulk", method: "PUT", fields: ["ids": ids, "folderId": .null]) }
            case .album: guard let id = chosen.first else { return }; _ = try await store.api.json("/albums/\(id)/assets", method: "PUT", fields: ["assetIds": ids, "removeFromFolder": .bool(!copy)])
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
struct NativeItemPicker: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    let kind: String
    var multiple = false
    var includeRoot = false
    let save: ([String]) async throws -> Void
    @State private var entries: [Item] = []
    @State private var chosen: Set<String> = []
    @State private var busy = false
    @State private var search = ""
    var body: some View { NavigationStack { List {
        if includeRoot { Button("Root") { chosen = [""] } }
        ForEach(entries.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { item in
            Button { if multiple { chosen = LibrarySelection.toggling(item.id, in: chosen) } else { chosen = [item.id] } } label: { HStack { Text(item.title); Spacer(); if chosen.contains(item.id) { Image(systemName: "checkmark") } } }
        }
    }.imadeoPage().navigationTitle(kind == "subject" ? "People & Pets" : kind.capitalized).searchable(text: $search)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Choose") { busy = true; Task { defer { busy = false }; do { try await save(Array(chosen)); dismiss() } catch { store.show(error) } } }.disabled(busy || chosen.isEmpty) } }
        .task { do {
            let path = kind == "folder" ? "/folders/tree" : kind == "album" ? "/albums" : kind == "subject" ? "/people-and-pets?minFaces=1&size=500" : "/users"
            let value = try await store.api.json(path)
            if kind == "folder" { entries = flattenFolders(value.items) } else { entries = value.items.map(Item.init) }
        } catch { store.show(error) } }
    } }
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
