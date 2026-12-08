import SwiftUI
import MapKit

struct BrowseView: View {
    @State private var shelf = "Folders"
    @State private var selectionHeader: GallerySelectionSummary?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LibraryPageHeading(title: shelf, selection: selectionHeader).accessibilityIdentifier("browse-page-header")
            PageSections(options: [PageSectionOption(id: "Folders", label: "Folders", symbol: "folder"), .init(id: "Favorites", label: "Favorites", symbol: "heart"), .init(id: "Devices", label: "Devices", symbol: "externaldrive"), .init(id: "Places", label: "Places", symbol: "mappin.and.ellipse"), .init(id: "Sharing", label: "Sharing", symbol: "square.and.arrow.up")], selection: $shelf).accessibilityIdentifier("browse-section-bar").padding(.horizontal, -4).padding(.vertical, 4)
            switch shelf {
            case "Folders": FolderView(showsTitle: false)
            case "Favorites": GalleryView(title: "Favorites", path: "/assets?isFavorite=true", showsTitle: false)
            case "Devices": DevicesView(showsTitle: false)
            case "Places": PlacesView(showsTitle: false)
            default: SharingView(showsTitle: false)
            }
        }.background(Color(uiColor: LibraryTheme.bg)).navigationTitle("")
        .onPreferenceChange(GallerySelectionPreference.self) { selectionHeader = $0 }
    }
}
struct FolderView: View {
    @EnvironmentObject var store: AppState
    var folder: Item?
    var locked = false
    var showsTitle = true
    @StateObject private var collectionControls = CollectionControls(sort: "date", ascending: false)
    @State private var contents = JSON.null
    @State private var devices: [Item] = []
    @State private var create: String?
    @State private var share = false
    private var root: Bool { folder == nil }
    private var path: String { folder.map { "/folders/\($0.id)/contents" } ?? "/folders/root" }
    private var nodes: [ContainerNode] {
        contents["folders"].items.map { ContainerNode(item: Item($0), kind: "folder") } + contents["albums"].items.map { ContainerNode(item: Item($0), kind: "album") }
    }
    var body: some View {
        GalleryView(title: folder?.title ?? "Folders", path: path, itemsKey: "assets", leadingContent: AnyView(VStack(spacing: 12) {
            if root { FolderShortcuts() }
            if !contents["folders"].items.isEmpty || !contents["albums"].items.isEmpty {
                ContainerCollection(nodes: nodes, locked: locked, controls: collectionControls, showsOptionsButton: false, showsSectionTitles: true).padding(.horizontal, 16).padding(.vertical, 8)
            }
        }), onRefresh: { do { try await readContents() } catch { store.show(error) } }, showEmptyState: nodes.isEmpty, additionalOptions: folder.map { AnyView(ContainerActions(item: $0, kind: "folder")) }, showsTitle: showsTitle, sectionTitle: "Photos", containerNodes: nodes, controls: collectionControls)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Menu("New folder or album", systemImage: "plus") {
                Button("New folder", systemImage: "folder.badge.plus") { create = "folder" }
                Button("New album", systemImage: "rectangle.stack.badge.plus") { create = "album" }
            }.imadeoAddButton() }
        }
        .task(id: store.revision) { do { try await readContents() } catch { store.show(error) } }
        .refreshable { do { try await readContents() } catch { store.show(error) } }
        .sheet(isPresented: Binding(get: { create != nil }, set: { if !$0 { create = nil } })) {
            let kind = create ?? "folder"
            NativeEditForm(title: "New " + kind, fields: [.init("name", "Name")]) { values in
                if kind == "folder" { _ = try await store.api.json("/folders", method: "POST", fields: ["name": .string(values["name"] ?? ""), "parentId": folder.map { .string($0.id) } ?? .null, "isLocked": .bool(locked)]) }
                else { _ = try await store.api.json("/albums", method: "POST", fields: ["albumName": .string(values["name"] ?? ""), "folderId": folder.map { .string($0.id) } ?? .null, "isLocked": .bool(locked)]) }
            }
        }
    }
    private func readContents() async throws {
        contents = try await store.api.json(path + "?size=1")
        if locked, let folder {
            let tree = try await store.api.json("/folders/tree?includeLocked=true")
            func find(_ nodes: [JSON]) -> JSON? { for node in nodes { if node["id"].text == folder.id { return node }; if let nested = find(node["children"].items) { return nested } }; return nil }
            if let node = find(tree.items) { var fields = contents.fields; fields["folders"] = node["children"]; fields["albums"] = node["albums"]; contents = .object(fields) }
        }
    }

}
struct AlbumsView: View {
    var showsTitle = true
    @EnvironmentObject var store: AppState
    @State private var albums: [Item] = []
    @State private var create = false
    var body: some View { ScrollView { LazyVStack(alignment: .leading, spacing: 16) {
        HStack { shortcut("Favorites", symbol: "heart") { GalleryView(title: "Favorites", path: "/assets?isFavorite=true") }.frame(maxWidth: 140); Spacer() }
        ContainerCollection(nodes: albums.map { ContainerNode(item: $0, kind: "album") })
    }.padding(16) }.imadeoPage().imadeoTitle("Albums", visible: showsTitle).toolbar { ToolbarItem(placement: .confirmationAction) { Button("New album", systemImage: "plus") { create = true }.imadeoAddButton() } }
        .task(id: store.revision) { do { albums = try await store.api.json("/albums").items.map(Item.init) } catch { store.show(error) } }
        .sheet(isPresented: $create) { NativeEditForm(title: "New album", fields: [.init("name", "Name")]) { values in _ = try await store.api.json("/albums", method: "POST", fields: ["albumName": .string(values["name"] ?? ""), "folderId": .null]) } }
    }
}
struct ContainerActions: View {
    @EnvironmentObject var store: AppState
    let item: Item
    let kind: String
    @State private var edit = false
    @State private var move = false
    @State private var sharing = false
    @State private var remove = false
    private var endpoint: String { "/" + (kind == "folder" ? "folders" : "albums") + "/" + item.id }
    var body: some View {
        Menu {
            Button("Rename", systemImage: "pencil") { edit = true }; Button("Move", systemImage: "folder") { move = true }; Button("Share with people", systemImage: "person.2") { sharing = true }
            Button(item["isLocked"].flag ? "Unlock" : "Lock", systemImage: item["isLocked"].flag ? "lock.open" : "lock") { store.run { _ = try await store.api.json(endpoint + "/lock", method: "PUT", fields: ["isLocked": .bool(!item["isLocked"].flag)]); store.libraryChanged() } }
            Button(role: .destructive) { remove = true } label: { DestructiveActionLabel("Delete") }
        } label: { Label(kind.capitalized + " actions", systemImage: "ellipsis.circle") }
        .confirmationDialog("Delete \(item.title)?", isPresented: $remove) { Button("Delete", role: .destructive) { store.run { _ = try await store.api.json(endpoint, method: "DELETE"); store.libraryChanged() } } }
        .sheet(isPresented: $edit) { NativeEditForm(title: "Rename " + kind, fields: [.init("name", "Name")], initial: ["name": item.title]) { values in _ = try await store.api.json(endpoint, method: "PUT", fields: [kind == "folder" ? "name" : "albumName": .string(values["name"] ?? "")]) } }
        .sheet(isPresented: $move) { NativeItemPicker(kind: "folder", includeRoot: true) { ids in
            let parent: JSON = ids.first.map { $0.isEmpty ? .null : .string($0) } ?? .null
            _ = try await store.api.json(endpoint + (kind == "folder" ? "/move" : ""), method: "PUT", fields: [kind == "folder" ? "parentId" : "folderId": parent]); store.libraryChanged()
        } }
        .sheet(isPresented: $sharing) { NativeItemPicker(kind: "share", multiple: true) { ids in
            let fields: [String: JSON] = kind == "folder" ? ["userIds": .strings(ids)] : ["albumUsers": .array(ids.map { .object(["userId": .string($0), "role": .string("VIEWER")]) })]
            _ = try await store.api.json(endpoint + "/users", method: kind == "folder" ? "POST" : "PUT", fields: fields); store.libraryChanged()
        } }
    }
}
struct DevicesView: View {
    var showsTitle = true
    @EnvironmentObject var store: AppState
    @State private var devices: [Item] = []
    @State private var loading = true
    @State private var error: String?
    var body: some View {
        ScrollView {
            LazyVGrid(columns: store.listView ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: store.listView ? 2 : 12) {
                ForEach(devices) { item in
                    NavigationLink { DeviceView(item: item) } label: {
                        CollectionCard(title: item.title, subtitle: "\(item["assetCount"].count.formatted()) " + (item["assetCount"].count == 1 ? "item" : "items"), list: store.listView) {
                            LibraryCollectionCover(item: item, symbol: "externaldrive")
                        }
                    }.buttonStyle(.plain).accessibilityIdentifier("device-" + item.id)
                }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
            if let error { PageError(message: error) { Task { await load() } }.padding(.horizontal, 16) }
            if loading { ProgressView().frame(maxWidth: .infinity) }
        }.accessibilityIdentifier("devices-collection").imadeoPage().imadeoTitle("Devices", visible: showsTitle)
            .overlay {
                if devices.isEmpty && !loading && error == nil {
                    ContentUnavailableView("No devices", systemImage: "externaldrive", description: Text("Devices will appear here after backing up photos and videos."))
                }
            }
            .toolbar { ToolbarItem(placement: .primaryAction) { Menu("Options", systemImage: "ellipsis.circle") {
                Button(store.listView ? "Show as grid" : "Show as list", systemImage: store.listView ? "square.grid.2x2" : "list.bullet") { store.listView.toggle() }
            } } }
            .task(id: store.revision) { await load() }
            .refreshable { await load() }
    }
    private func load() async {
        loading = true
        defer { loading = false }
        do { devices = try await store.api.json("/devices").items.map(Item.init); error = nil }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
struct DeviceView: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    let item: Item
    @State private var removing = false
    var body: some View { GalleryView(title: item.title, path: "/assets?deviceId=" + escaped(item.id))
        .toolbar { Button(role: .destructive) { removing = true } label: { DestructiveActionLabel("Remove device") } }
        .confirmationDialog("Remove this device library?", isPresented: $removing) { Button("Remove device", role: .destructive) { store.run {
            let isCurrent = item["clientId"].text == (try store.engine.deviceID())
            if isCurrent { store.automaticBackup = false; await store.engine.cancel() }
            _ = try await store.api.json("/devices/\(item.id)", method: "DELETE"); await store.engine.reconcile(force: true); store.libraryChanged(); dismiss()
        } } }
    }
}
struct SharingView: View {
    var showsTitle = true
    @EnvironmentObject var store: AppState
    @StateObject private var collectionControls = CollectionControls(sort: "date", ascending: false)
    @State private var folders: [Item] = []
    @State private var albums: [Item] = []
    private var nodes: [ContainerNode] { folders.map { ContainerNode(item: $0, kind: "folder") } + albums.map { ContainerNode(item: $0, kind: "album") } }
    var body: some View {
        GalleryView(title: "Sharing", path: "/assets?ownership=shared", leadingContent: AnyView(Group {
            if !nodes.isEmpty {
                ContainerCollection(nodes: nodes, controls: collectionControls, showsOptionsButton: false, showsSectionTitles: true, allowsManagement: false)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
        }), onRefresh: { await load() }, showEmptyState: nodes.isEmpty, showsTitle: showsTitle, sectionTitle: "Photos", controls: collectionControls)
            .task(id: store.revision) { await load() }
    }
    private func load() async {
        do {
            let root = try await store.api.json("/folders/root?size=1")
            folders = root["folders"].items.filter { $0["shared"].flag }.map(Item.init)
            albums = try await store.api.json("/albums?shared=true").items.filter { $0["owner"]["id"].text != store.me?.id }.map(Item.init)
        } catch { store.show(error) }
    }
}
struct SubjectsView: View {
    @EnvironmentObject var store: AppState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var items: [Item] = []
    @State private var filter = "All"
    @State private var query = ""
    @State private var status = JSON.null
    var body: some View { VStack(alignment: .leading, spacing: 0) {
        LibraryPageHeading(title: "People & Pets").accessibilityIdentifier("subjects-page-header")
        PageSearchField(text: $query, verticalPadding: 4)
        HStack(spacing: 8) {
            filterBadge("All", value: "All", symbol: "person.2")
            filterBadge("People", value: "PERSON", symbol: "person")
            filterBadge("Pets", value: "PET", symbol: "pawprint")
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain).accessibilityIdentifier("subjects-section-bar")
            .padding(.horizontal, 16).padding(.vertical, 4)
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 16) {
                ForEach(items.filter { (filter == "All" || $0["kind"].text == filter) && (query.isEmpty || subjectName($0).localizedCaseInsensitiveContains(query)) }) { item in
                    NavigationLink { SubjectView(item: item) } label: { VStack(alignment: .leading, spacing: 8) {
                        GeometryReader { proxy in ServerThumbnail(path: "/people-and-pets/\(item.id)/thumbnail.jpg?v=" + escaped(item["thumbnailUpdatedAt"].text)).frame(width: proxy.size.width, height: proxy.size.height).clipped() }.aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusLg))
                        Text(subjectName(item)).font(.headline).foregroundStyle(Color(uiColor: LibraryTheme.text)).lineLimit(1)
                        Text(item["faceCount"].text + " photos").font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted))
                    } }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
            if status["processing"].flag { Label("Recognition is processing", systemImage: "hourglass").font(.caption).foregroundStyle(.secondary) }
        }.scrollDismissesKeyboard(.interactively)
    }.imadeoPage().navigationTitle("")
        .task(id: store.revision) { do { items = try await store.api.json("/people-and-pets?minFaces=1&size=500").items.map(Item.init); status = try await store.api.json("/people-and-pets/status") } catch { store.show(error) } }

    }
    @ViewBuilder private func filterBadge(_ title: String, value: String, symbol: String) -> some View {
        Group {
            if filter == value {
                Button { filter = value } label: { filterLabel(title, symbol: symbol) }
                    .buttonStyle(.borderedProminent).tint(Color(uiColor: LibraryTheme.primary)).foregroundStyle(Color(uiColor: LibraryTheme.onPrimary))
            } else {
                Button { filter = value } label: { filterLabel(title, symbol: symbol) }
                    .buttonStyle(.bordered).tint(Color(uiColor: LibraryTheme.muted)).foregroundStyle(Color(uiColor: LibraryTheme.text))
            }
        }.buttonBorderShape(.capsule).accessibilityLabel(title).accessibilityIdentifier("browse-" + value)
            .accessibilityAddTraits(filter == value ? .isSelected : [])
    }
    private func filterLabel(_ title: String, symbol: String) -> some View {
        Label(title, systemImage: symbol).labelStyle(.titleAndIcon).font(.subheadline.weight(.semibold)).lineLimit(1)
            .frame(maxWidth: horizontalSizeClass == .compact ? .infinity : nil)
    }
}

struct SubjectView: View {
    @EnvironmentObject var store: AppState
    let item: Item
    @State private var rename = false
    var body: some View { GalleryView(title: subjectName(item), path: "/people-and-pets/\(item.id)/assets", subjectID: item.id)
        .toolbar { Menu("Person or pet actions", systemImage: "person.crop.circle") {
            Button("Rename", systemImage: "pencil") { rename = true }
            Button(item["kind"].text == "PET" ? "Move to People" : "Move to Pets", systemImage: item["kind"].text == "PET" ? "person" : "pawprint") { store.run { _ = try await store.api.json("/people-and-pets/\(item.id)", method: "PUT", fields: ["kind": .string(item["kind"].text == "PET" ? "PERSON" : "PET")]); store.libraryChanged() } }
        } }
        .sheet(isPresented: $rename) { NativeEditForm(title: "Name", fields: [.init("name", "Name")], initial: ["name": item.title]) { values in _ = try await store.api.json("/people-and-pets/\(item.id)", method: "PUT", fields: values.mapValues(JSON.string)) } }
    }
}
struct PlacesView: View {
    var showsTitle = true
    @EnvironmentObject var store: AppState
    @State private var places: [Item] = []
    @State private var query = ""
    @State private var camera: MapCameraPosition = .automatic
    @State private var selectedPlace: String?
    @State private var loading = true
    @State private var error: String?
    private var matches: [Item] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return places.filter { text.isEmpty || placeName($0).localizedCaseInsensitiveContains(text) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PageSearchField(text: $query, prompt: "Search places", verticalPadding: 4).submitLabel(.search)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if matches.contains(where: { placeCoordinate($0) != nil }) {
                        Map(position: $camera, selection: $selectedPlace) {
                            ForEach(matches, id: \.placeID) { place in
                                if let coordinate = placeCoordinate(place) {
                                    Marker(place.title, coordinate: coordinate).tint(Color(uiColor: LibraryTheme.primary)).tag(place.placeID)
                                }
                            }
                        }.frame(height: 240).clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusMd)).accessibilityIdentifier("places-map")
                    }
                    LazyVGrid(columns: store.listView ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: store.listView ? 2 : 12) {
                        ForEach(matches, id: \.placeID) { place in
                            NavigationLink { GalleryView(title: place.title, path: placePath(place)) } label: {
                                CollectionCard(title: placeName(place), subtitle: "\(place["count"].count.formatted()) " + (place["count"].count == 1 ? "photo" : "photos"), list: store.listView) {
                                    LibraryCollectionCover(item: place, symbol: "mappin.and.ellipse")
                                }
                            }.buttonStyle(.plain).accessibilityIdentifier("place-" + place.placeID)
                        }
                    }
                    if let error { PageError(message: error) { Task { await load() } } }
                    if loading { ProgressView().frame(maxWidth: .infinity) }
                }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 16)
            }.scrollDismissesKeyboard(.interactively).accessibilityIdentifier("places-collection")
                .overlay {
                    if matches.isEmpty && !loading && error == nil {
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            ContentUnavailableView("No places", systemImage: "mappin.and.ellipse", description: Text("Photos with locations will appear here."))
                        } else { ContentUnavailableView.search(text: query) }
                    }
                }
                .refreshable { await load() }
        }.imadeoPage().imadeoTitle("Places", visible: showsTitle)
            .toolbar { ToolbarItem(placement: .primaryAction) { Menu("Options", systemImage: "ellipsis.circle") {
                Button(store.listView ? "Show as grid" : "Show as list", systemImage: store.listView ? "square.grid.2x2" : "list.bullet") { store.listView.toggle() }
            } } }
            .task(id: store.revision) { await load() }
            .onChange(of: query) { _, _ in frameMap() }
            .navigationDestination(item: $selectedPlace) { id in
                if let place = places.first(where: { $0.placeID == id }) { GalleryView(title: place.title, path: placePath(place)) }
            }
    }
    private func frameMap() {
        let coordinates = matches.compactMap(placeCoordinate)
        camera = coordinates.count == 1 ? .region(MKCoordinateRegion(center: coordinates[0], span: MKCoordinateSpan(latitudeDelta: 0.16, longitudeDelta: 0.16))) : .automatic
    }
    private func load() async {
        loading = true
        defer { loading = false }
        do { places = try await store.api.json("/assets/places").items.map(Item.init); error = nil; frameMap() }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
}
struct LockedView: View {
    @EnvironmentObject var store: AppState
    @Environment(\.scenePhase) var phase
    @State private var status = JSON.null
    @State private var password = ""
    @State private var confirm = ""

    var body: some View { Group {
        if store.vaultUnlocked { List {
            NavigationLink("Locked photos") { GalleryView(title: "Locked", path: "/assets/locked") }
            NavigationLink("Locked folders") { LockedContainers(kind: "folder") }
            NavigationLink("Locked albums") { LockedContainers(kind: "album") }
            Button("Lock now") { lock() }
        } } else { SettingsPage {
            VaultPasswordCard(configured: status["isConfigured"].flag, password: $password, confirm: $confirm) {
                unlock()
            }
        } }
    }.imadeoPage().imadeoTitle("Locked Folder").task { do { status = try await store.api.json("/auth/vault"); store.setVault(status) } catch { store.show(error) } }
        .onChange(of: phase) { _, value in if value != .active { store.resetVault(); password = ""; confirm = "" } }
        .onChange(of: store.selectedTab) { _, _ in lock() }
    }
    private func unlock() {
        store.run {
            guard password.count >= 8 else { throw APIError(0, "The private password must be at least 8 characters.") }
            if !status["isConfigured"].flag { guard password == confirm else { throw APIError(0, "Passwords do not match.") }; _ = try await store.api.json("/auth/vault/pin", method: "POST", fields: ["pin": .string(password)]) }
            let grant = try await store.api.json("/auth/vault/unlock", method: "POST", fields: ["pin": .string(password)]); password = ""; confirm = ""; store.setVault(grant)
        }
    }
    private func lock() { store.resetVault(); store.run { _ = try await store.api.json("/auth/vault/lock", method: "POST") } }
}
struct LockedContainers: View {
    @EnvironmentObject var store: AppState
    let kind: String
    @State private var items: [Item] = []
    @State private var create = false
    var body: some View { List(items) { item in NavigationLink { if kind == "folder" { FolderView(folder: item, locked: true) } else { GalleryView(title: item.title, path: "/albums/\(item.id)", itemsKey: "assets") } } label: { Text(item.title) }.contextMenu { ContainerActions(item: item, kind: kind) } }
        .imadeoPage().imadeoTitle("Locked " + (kind == "folder" ? "folders" : "albums")).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Create", systemImage: "plus") { create = true }.imadeoAddButton() } }
        .task(id: store.revision) { do { let result = try await store.api.json(kind == "folder" ? "/folders/tree?includeLocked=true" : "/albums?includeLocked=true"); items = (kind == "folder" ? flattenFolders(result.items) : result.items.map(Item.init)).filter { $0["isLocked"].flag } } catch { store.show(error) } }
        .sheet(isPresented: $create) { NativeEditForm(title: "New locked " + kind, fields: [.init("name", "Name")]) { values in _ = try await store.api.json(kind == "folder" ? "/folders" : "/albums", method: "POST", fields: [kind == "folder" ? "name" : "albumName": .string(values["name"] ?? ""), "isLocked": .bool(true)]) } }
    }
}
func escaped(_ string: String) -> String { string.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "" }
/** One themed unlock surface for Locked Folder and the photo-action prompt. */
struct VaultPasswordCard: View {
    let configured: Bool
    @Binding var password: String
    @Binding var confirm: String
    var busy = false
    let unlock: () -> Void
    var body: some View {
        SettingsCard(title: configured ? "Unlock Locked Folder" : "Set up Locked Folder") {
            SecureField("Private password", text: $password, prompt: Text("Private password").foregroundStyle(Color(uiColor: LibraryTheme.muted)))
                .textContentType(configured ? .password : .newPassword).modifier(VaultFieldStyle())
            if !configured {
                SecureField("Confirm private password", text: $confirm, prompt: Text("Confirm private password").foregroundStyle(Color(uiColor: LibraryTheme.muted)))
                    .textContentType(.newPassword).modifier(VaultFieldStyle())
            }
            Button("Unlock", action: unlock).buttonStyle(SettingsActionStyle()).disabled(busy)
            if busy { ProgressView().frame(maxWidth: .infinity) }
        }
    }
}
private struct VaultFieldStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12).frame(minHeight: 44)
            .background(Color(uiColor: LibraryTheme.bg), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
            .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusSm).strokeBorder(Color(uiColor: LibraryTheme.border), lineWidth: 1) }
    }
}
struct NativeVaultPrompt: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    let completed: () -> Void
    @State private var status = JSON.null
    @State private var password = ""
    @State private var confirm = ""
    @State private var busy = false
    var body: some View { SettingsPage {
        VaultPasswordCard(configured: status["isConfigured"].flag, password: $password, confirm: $confirm, busy: busy) {
            busy = true
            Task { defer { busy = false }; do {
                guard password.count >= 8 else { throw APIError(0, "The private password must be at least 8 characters.") }
                if !status["isConfigured"].flag { guard password == confirm else { throw APIError(0, "Passwords do not match.") }; _ = try await store.api.json("/auth/vault/pin", method: "POST", fields: ["pin": .string(password)]) }
                let grant = try await store.api.json("/auth/vault/unlock", method: "POST", fields: ["pin": .string(password)]); store.setVault(grant); password = ""; confirm = ""; completed(); dismiss()
            } catch { store.show(error) } }
        }
    }.imadeoSheetTitle("Locked Folder").toolbar { Button("Cancel") { dismiss() } }.task { do { status = try await store.api.json("/auth/vault") } catch { store.show(error) } }
    }
}

func subjectName(_ item: Item) -> String { item["name"].text.isEmpty ? "Unnamed" : item["name"].text }
extension Item { var placeID: String { [self["country"].text, self["state"].text, self["city"].text].joined(separator: "|") } }
func placeName(_ place: Item) -> String { [place["city"].text, place["state"].text, place["country"].text].filter { !$0.isEmpty }.joined(separator: ", ") }
private func placeCoordinate(_ place: Item) -> CLLocationCoordinate2D? {
    guard let latitude = Double(place["latitude"].text), let longitude = Double(place["longitude"].text) else { return nil }
    let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
}
func placePath(_ place: Item) -> String { "/assets?city=" + escaped(place["city"].text) + "&country=" + escaped(place["country"].text) }
struct ContainerNode: Identifiable {
    let item: Item
    let kind: String
    var id: String { kind + ":" + item.id }
    var contentsSummary: String {
        let photos = item["assetCount"].count
        let photoText = "\(photos.formatted()) " + (photos == 1 ? "photo" : "photos")
        guard kind == "folder" else { return photoText }
        let albums = max(item["albumCount"].count, item["albums"].items.count)
        return photoText + " · \(albums.formatted()) " + (albums == 1 ? "album" : "albums")
    }
}
struct ContainerOptions: View {
    @EnvironmentObject var store: AppState
    @ObservedObject var controls: CollectionControls
    var body: some View {
        Group {
            Picker("Sort containers", selection: $controls.sort) { Label("Name", systemImage: "textformat.abc").tag("name"); Label("Date", systemImage: "calendar").tag("date"); Label("Type", systemImage: "square.stack.3d.up").tag("type") }
            Divider()
            Button(controls.ascending ? "Descending" : "Ascending", systemImage: "arrow.up.arrow.down") { controls.ascending.toggle() }
            Button(store.listView ? "Show as grid" : "Show as list", systemImage: store.listView ? "square.grid.2x2" : "list.bullet") { store.listView.toggle() }
            Button(controls.selecting ? "Done selecting" : "Select folders and albums", systemImage: "checkmark.circle") { controls.selecting.toggle(); controls.clearSelection() }
        }.labelStyle(.titleAndIcon)
    }
}
struct ContainerCollection: View {
    @EnvironmentObject var store: AppState
    let nodes: [ContainerNode]
    var locked = false
    @StateObject var controls = CollectionControls()
    var showsOptionsButton = true
    var showsSectionTitles = false
    var allowsManagement = true
    private var list: Bool { store.listView }
    private var sorted: [ContainerNode] { nodes.sorted { a, b in
        let lhs = controls.sort == "name" ? a.item.title : controls.sort == "type" ? a.kind : a.item["createdAt"].text
        let rhs = controls.sort == "name" ? b.item.title : controls.sort == "type" ? b.kind : b.item["createdAt"].text
        return controls.ascending ? lhs.localizedStandardCompare(rhs) == .orderedAscending : lhs.localizedStandardCompare(rhs) == .orderedDescending
    } }
    var body: some View { LazyVStack(alignment: .leading, spacing: 12) {
        if showsSectionTitles {
            ForEach(["folder", "album"], id: \.self) { kind in
                let entries = sorted.filter { $0.kind == kind }
                if !entries.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        GallerySectionHeading(title: kind == "folder" ? "Folders" : "Albums")
                        collection(entries)
                    }
                }
            }
        } else {
            collection(sorted)
        }
    }.toolbar {
        if allowsManagement && showsOptionsButton { ToolbarItem(placement: .primaryAction) { Menu("Folder and album options", systemImage: "ellipsis.circle") { ContainerOptions(controls: controls) } } }
        if allowsManagement && showsOptionsButton && controls.selecting && !controls.selected.isEmpty { ToolbarItem(placement: .bottomBar) {
            HStack { Text("\(controls.selected.count) selected"); Button("Move to Trash", role: .destructive) { controls.confirm = true } }
        } }
    }.confirmationDialog("Move selected folders, albums and their contents to Trash?", isPresented: $controls.confirm) { Button("Move to Trash", role: .destructive) { store.run {
        defer { controls.selected = []; controls.selecting = false; store.libraryChanged() }
        for node in nodes where controls.selected.contains(node.id) { _ = try await store.api.json("/" + (node.kind == "folder" ? "folders" : "albums") + "/" + node.item.id, method: "DELETE") }
    } } }
    }
    private func collection(_ entries: [ContainerNode]) -> some View {
        LazyVGrid(columns: list ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: list ? 2 : 12) {
            ForEach(entries) { node in
                Group {
                    if allowsManagement && controls.selecting { Button { controls.selected = LibrarySelection.toggling(node.id, in: controls.selected) } label: { card(node) } }
                    else { NavigationLink { if node.kind == "folder" { FolderView(folder: node.item, locked: locked) } else { GalleryView(title: node.item.title, path: "/albums/\(node.item.id)", itemsKey: "assets") } } label: { card(node) }.contextMenu { if allowsManagement { ContainerActions(item: node.item, kind: node.kind) } } }
                }.buttonStyle(.plain).accessibilityLabel(node.item.title).accessibilityIdentifier("container-" + node.id)
                    .accessibilityValue(allowsManagement && controls.selecting ? (controls.selected.contains(node.id) ? "Selected" : "Not selected") : "")
            }
        }
    }
    private func card(_ node: ContainerNode) -> some View {
        CollectionCard(title: node.item.title, subtitle: node.contentsSummary, list: list, selected: controls.selected.contains(node.id)) {
            ContainerCover(node: node)
        }
    }
}

/// Shared presentation for folder, album and device libraries.
struct CollectionCard<Cover: View>: View {
    let title: String
    let subtitle: String
    let list: Bool
    var selected = false
    @ViewBuilder let cover: Cover
    var body: some View {
        Group {
            if list {
                HStack(spacing: 12) {
                    cover.frame(width: 48, height: 48).clipped().clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
                    caption.frame(maxWidth: .infinity, alignment: .leading)
                    if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(uiColor: NativeMediaViewerStyle.mediaBadgeTint)) }
                }.frame(height: 58)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    cover.frame(height: 96).clipped().clipShape(RoundedRectangle(cornerRadius: LibraryTheme.radiusSm))
                        .overlay(alignment: .topTrailing) { if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(uiColor: NativeMediaViewerStyle.mediaBadgeTint)).padding(6) } }
                    caption
                }.padding(12).frame(height: 184)
            }
        }.frame(maxWidth: .infinity).background(list ? Color.clear : Color(uiColor: LibraryTheme.surface), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusMd)).contentShape(Rectangle())
    }
    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color(uiColor: LibraryTheme.text)).lineLimit(list ? 1 : 2).frame(height: list ? nil : 34, alignment: .topLeading)
            Text(subtitle).font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PlacesSearchView: View {
    @EnvironmentObject var store: AppState
    @State private var text = ""
    @State private var query = ""
    @State private var result = JSON.null
    var body: some View { VStack {
        if query.isEmpty { PlacesView() } else {
            ScrollView { ContainerCollection(nodes: result["folders"].items.map { ContainerNode(item: Item($0), kind: "folder") } + result["albums"].items.map { ContainerNode(item: Item($0), kind: "album") }).padding() }
            GalleryView(title: "Matching places", path: "/assets/search/places?text=" + escaped(query))
        }
    }.searchable(text: $text, prompt: "Folders, albums and places").task(id: text) { do { try await Task.sleep(for: .milliseconds(450)); query = text.trimmingCharacters(in: .whitespacesAndNewlines); if !query.isEmpty { result = try await store.api.json("/assets/search/places?text=" + escaped(query)) } } catch { if !Task.isCancelled { store.show(error) } } } }
}

private struct LibraryCollectionCover: View {
    let item: Item
    let symbol: String
    var body: some View {
        GeometryReader { proxy in
            Group {
                if !item["coverAssetId"].text.isEmpty { ServerThumbnail(path: "/assets/\(item["coverAssetId"].text)/thumbnail") }
                else { ZStack { Color(uiColor: LibraryTheme.raised); Image(systemName: symbol).font(.title).foregroundStyle(Color(uiColor: LibraryTheme.primary)) } }
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }
    }
}
struct ContainerCover: View {
    @EnvironmentObject var store: AppState
    let node: ContainerNode
    @State private var fallbackID: String?
    @State private var loadedRevision: Int?
    private var coverID: String { [node.item["coverAssetId"].text, node.item["thumbnailAssetId"].text, node.item["coverAssetIds"].items.first?.text ?? "", fallbackID ?? ""].first { !$0.isEmpty } ?? "" }
    var body: some View {
        GeometryReader { proxy in
            Group {
                if !coverID.isEmpty { ServerThumbnail(path: "/assets/\(coverID)/thumbnail") }
                else { ZStack { Color(uiColor: LibraryTheme.raised); Image(systemName: node.kind == "folder" ? "folder" : "rectangle.stack").font(.title).foregroundStyle(Color(uiColor: LibraryTheme.primary)) } }
            }.frame(width: proxy.size.width, height: proxy.size.height).clipped()
        }.task(id: node.id + "-\(store.revision)") {
            guard loadedRevision != store.revision else { return }
            fallbackID = nil
            guard coverID.isEmpty else { return }
            let endpoint = node.kind == "folder" ? "/folders/\(node.item.id)/contents?size=1" : "/albums/\(node.item.id)?size=1"
            if let result = try? await API.shared.json(endpoint) { fallbackID = result["assets"].items.first?["id"].text; loadedRevision = store.revision }
        }
    }
}
private struct FolderShortcuts: View {
    var body: some View { HStack(spacing: 12) {
        shortcut("Archived", symbol: "archivebox") { GalleryView(title: "Archived", path: "/assets?visibility=ARCHIVE") }.frame(maxWidth: 140)
        shortcut("Locked Folder", symbol: "lock") { LockedView() }.frame(maxWidth: 140)
        Spacer(minLength: 0)
    }.padding(.horizontal, 16).padding(.vertical, 8) }
}
private func shortcut<Destination: View>(_ title: String, symbol: String, @ViewBuilder destination: () -> Destination) -> some View {
    NavigationLink(destination: destination) { HStack(spacing: 6) {
        Image(systemName: symbol).font(.system(size: 16)).frame(width: 16)
        Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
    }.frame(maxWidth: .infinity, minHeight: 44).padding(.horizontal, 8)
        .foregroundStyle(Color(uiColor: LibraryTheme.text)).background(Color(uiColor: LibraryTheme.surface), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusMd))
        .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusMd).strokeBorder(Color(uiColor: LibraryTheme.border), lineWidth: 1) }
    }.buttonStyle(.plain).accessibilityLabel(title)
}

private struct SubjectEditor: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) private var dismiss
    let initialKind: String
    @State private var name = ""
    @State private var kind = "PERSON"
    @State private var busy = false
    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View { NavigationStack {
        SettingsPage {
            SettingsCard(title: "Details") {
                TextField("Name", text: $name).textContentType(.name).submitLabel(.done)
                    .padding(12).frame(minHeight: 48).background(Color(uiColor: LibraryTheme.bg), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusMd))
                    .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusMd).strokeBorder(Color(uiColor: LibraryTheme.border), lineWidth: 1) }
                Picker("Type", selection: $kind) { Label("Person", systemImage: "person").tag("PERSON"); Label("Pet", systemImage: "pawprint").tag("PET") }.pickerStyle(.segmented).accessibilityLabel("Type")
            }
            if busy { ProgressView().frame(maxWidth: .infinity) }
        }.imadeoTitle(kind == "PET" ? "New pet" : "New person").toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(cleanName.isEmpty || busy) }
        }.onAppear { kind = initialKind }.onSubmit { save() }
    } }
    private func save() {
        guard !busy, !cleanName.isEmpty else { return }; busy = true
        Task { defer { busy = false }; do {
            _ = try await store.api.json("/people-and-pets", method: "POST", fields: ["name": .string(cleanName), "kind": .string(kind)])
            store.libraryChanged(); dismiss()
        } catch { store.show(error) } }
    }
}
