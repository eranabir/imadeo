import SwiftUI
import BackgroundTasks

@main struct ImadeoApp: App {
    @UIApplicationDelegateAdaptor(NativeAppDelegate.self) var delegate
    @StateObject private var store = AppState.shared
    var body: some Scene {
        WindowGroup {
            RootView().environmentObject(store)
                .preferredColorScheme(store.appearance == "dark" ? .dark : store.appearance == "light" ? .light : nil)
                .tint(Color(uiColor: LibraryTheme.primary))
                .scrollContentBackground(.hidden)
                .foregroundStyle(Color(uiColor: LibraryTheme.text))
                .task { await store.restore() }
        }
    }
}
final class NativeAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: "app.imadeo.mobile.backup", using: nil) { task in
            Task { @MainActor in
                let store = AppState.shared; await store.restore(); store.scheduleBackup()
                guard store.automaticBackup else { task.setTaskCompleted(success: true); return }
                let run = Task { try await store.engine.run(ids: nil) }
                task.expirationHandler = { run.cancel() }
                do { let result = try await run.value; task.setTaskCompleted(success: result.failed == 0) }
                catch { task.setTaskCompleted(success: false) }
            }
        }
        UINavigationBar.appearance().titleTextAttributes = [.font: UIFont.systemFont(ofSize: 30, weight: .bold), .foregroundColor: LibraryTheme.text]
        UIWindow.appearance().backgroundColor = LibraryTheme.bg
        UITableView.appearance().backgroundColor = LibraryTheme.bg
        UITableViewCell.appearance().backgroundColor = LibraryTheme.surface
        UICollectionView.appearance().backgroundColor = LibraryTheme.bg
        return true
    }
}
struct RootView: View {
    @EnvironmentObject var store: AppState
    var body: some View {
        Group {
            switch store.status {
            case .loading: VStack(spacing: 16) {
                if let error = store.restoreError { Text(error); Button("Try again") { Task { await store.restore() } } }
                else { ProgressView("Opening Imadeo…") }
            }.padding()
            case .signedOut: NavigationStack { AuthenticationView() }
            case .locked: VStack(spacing: 20) {
                Image(systemName: "lock.shield").font(.largeTitle)
                Text("Welcome back").font(.title.bold())
                Button("Unlock with Face ID or Touch ID") { store.run { try await store.unlock() } }.buttonStyle(.borderedProminent)
                Button("Sign in with password") { store.run { try await store.signOut() } }
            }.padding()
            case .authenticated: tabs.id(store.activeID)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(uiColor: LibraryTheme.bg).ignoresSafeArea())
    }
    @ViewBuilder private var tabs: some View {
        if #available(iOS 26, *) { destinations.tabViewStyle(.automatic).tabBarMinimizeBehavior(.never) }
        else { destinations.tabViewStyle(.automatic) }
    }
    private var destinations: some View {
        TabView(selection: $store.selectedTab) {
            NativeDeviceLibrary(store: store).ignoresSafeArea(.container).background(Color(uiColor: LibraryTheme.bg).ignoresSafeArea()).tabItem { Label("Library", systemImage: "iphone") }.tag(0)
            NavigationStack { SearchView() }.tabItem { Label("Search", systemImage: "magnifyingglass") }.tag(2)
            NavigationStack { BrowseView() }.tabItem { Label("Browse", systemImage: "photo.stack") }.tag(1)
            NavigationStack { SubjectsView() }.tabItem { Label("People & Pets", systemImage: "person.2") }.tag(3)
            NavigationStack { SettingsView() }.id(store.vaultRevision).tabItem { Label("Settings", systemImage: "gearshape") }.tag(4)
        }.accessibilityIdentifier("app-navigation")
    }
}
struct NativeDeviceLibrary: UIViewControllerRepresentable {
    @ObservedObject var store: AppState
    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = NativeLibraryNavigationController(rootViewController: NativeLibraryViewController(host: store))
        controller.view.tintColor = LibraryTheme.primary
        return controller
    }
    // Reapplying tint during SwiftUI updates retriggers the native bar's tint propagation.
    // The dynamic theme color follows trait changes after this one-time installation.
    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}
    static func dismantleUIViewController(_ controller: UINavigationController, coordinator: ()) { controller.dismiss(animated: false) }
}
struct AuthenticationView: View {
    @EnvironmentObject var store: AppState
    @State private var email = ""
    @State private var password = ""
    @State private var name = ""
    @State private var signup = false
    @State private var allowed = false
    @State private var busy = false
    @State private var registrationError: String?
    var body: some View {
        Form {
            Section("Server") {
                if let active = store.active { Text(active.name); Text(active.externalUrl ?? active.internalUrl ?? "").font(.caption).foregroundStyle(.secondary) }
                NavigationLink("Manage servers") { ServersView() }
            }.listRowBackground(Color(uiColor: LibraryTheme.surface))
            if store.active != nil {
                if let registrationError { Section { Text(registrationError); Button("Retry connection") { Task { await checkRegistration() } } }.listRowBackground(Color(uiColor: LibraryTheme.surface)) }
                Section(signup ? "Create account" : "Sign in") {
                    if signup { TextField("Name", text: $name).textContentType(.name) }
                    TextField("Email", text: $email).textContentType(.username).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Password", text: $password).textContentType(signup ? .newPassword : .password)
                    Button(signup ? "Create account" : "Sign in") {
                        busy = true
                        Task { defer { busy = false }; do { try await store.login(email: email, password: password, name: signup ? name : nil) } catch { store.show(error) } }
                    }.disabled(busy || email.isEmpty || password.isEmpty || (signup && name.isEmpty))
                    if busy { ProgressView() }
                    if allowed { Toggle("Create a new account", isOn: $signup) }
                }.listRowBackground(Color(uiColor: LibraryTheme.surface))
            }
        }.imadeoPage().imadeoTitle("Imadeo").task(id: store.activeID) { await checkRegistration() }
    }
    private func checkRegistration() async {
        guard store.active != nil else { return }
        do { try await store.api.resolve(); let value = try await store.api.json("/auth/registration"); allowed = value["allowed"].flag || value["isFirstUser"].flag; signup = value["isFirstUser"].flag; registrationError = nil }
        catch { if !Task.isCancelled { registrationError = error.localizedDescription } }
    }
}
struct ServersView: View {
    @EnvironmentObject var store: AppState
    @State private var editor: ServerProfile?
    @StateObject private var discovery = ServerDiscovery()
    var body: some View {
        List {
            ForEach(store.servers) { server in
                HStack(spacing: 12) {
                    Button { store.run { try await store.select(server) } } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(server.name, systemImage: server.id == store.activeID ? "checkmark.circle.fill" : "server.rack")
                            Text(server.externalUrl ?? server.internalUrl ?? "").font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted)).lineLimit(1)
                        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }.buttonStyle(.plain)
                    Button("Edit", systemImage: "pencil") { editor = server }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 44, height: 44).accessibilityLabel("Edit " + server.name)
                }.listRowBackground(Color(uiColor: LibraryTheme.surface))
                    .contextMenu { Button("Edit", systemImage: "pencil") { editor = server }; Button("Remove", systemImage: "trash", role: .destructive) { store.run { try await store.removeServer(server) } } }
            }
            Section("Nearby servers") { ForEach(discovery.found, id: \.self) { address in Button(address) { editor = ServerProfile(name: "Imadeo", externalUrl: nil, internalUrl: address) } } }.listRowBackground(Color(uiColor: LibraryTheme.surface))
        }.imadeoPage().imadeoTitle("Servers").toolbar { ToolbarItem(placement: .confirmationAction) { Button("Add", systemImage: "plus") { editor = ServerProfile(name: "", externalUrl: "", internalUrl: "") }.imadeoAddButton() } }
        .sheet(item: $editor) { server in NavigationStack { ServerEditor(profile: server) } }
        .onAppear { discovery.start() }.onDisappear { discovery.stop() }
    }
}
struct ServerEditor: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    @State var profile: ServerProfile
    @State private var wifi = ""
    @State private var busy = false
    var body: some View {
        Form {
            TextField("Server name", text: $profile.name)
            TextField("Public HTTPS address", text: Binding(get: { profile.externalUrl ?? "" }, set: { profile.externalUrl = $0 })).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Local address", text: Binding(get: { profile.internalUrl ?? "" }, set: { profile.internalUrl = $0 })).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Home Wi-Fi names (comma separated)", text: $wifi)
            Button("Use current Wi-Fi") { Task { do { wifi = try await WiFiReader.shared.current(request: true) ?? wifi } catch { store.show(error) } } }
            Button("Check and save") {
                busy = true
                Task { defer { busy = false }; do {
                    profile.ssids = wifi.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    if let raw = profile.externalUrl, !raw.isEmpty { guard let value = API.normalize(raw) else { throw APIError(0, "Public addresses must use HTTPS.") }; profile.externalUrl = value }
                    if let raw = profile.internalUrl, !raw.isEmpty { guard let value = API.normalize(raw) else { throw APIError(0, "Invalid local address.") }; profile.internalUrl = value }
                    guard !profile.candidates.isEmpty else { throw APIError(0, "Enter a server address.") }
                    profile.version = try await withThrowingTaskGroup(of: String.self) { group in
                        for candidate in profile.candidates { group.addTask { try await API.probe(candidate) } }
                        var last: Error = APIError(0, "Could not reach the server.")
                        while !group.isEmpty { do { if let value = try await group.next() { group.cancelAll(); return value } } catch { last = error } }
                        throw last
                    }; if profile.name.isEmpty { profile.name = "Imadeo" }
                    try await store.saveServer(profile); dismiss()
                } catch { store.show(error) } }
            }.disabled(busy)
            if busy { ProgressView() }
        }.imadeoPage().imadeoTitle("Server").toolbar { Button("Cancel") { dismiss() } }.onAppear { wifi = profile.ssids.joined(separator: ", ") }
    }
}
struct SettingsView: View {
    @EnvironmentObject var store: AppState
    @State private var statistics = JSON.null
    var body: some View {
        SettingsPage {
            SettingsCard(title: "Account & library") {
                SettingsNavigation(title: "Account", symbol: "person.crop.circle") { AccountView() }
                HStack(spacing: 16) {
                    statistic("Photos", value: statistics["images"].text, symbol: "photo")
                    statistic("Videos", value: statistics["videos"].text, symbol: "video")
                }
                LabeledContent("Storage used", value: ByteCountFormatter.string(fromByteCount: Int64(statistics["usageInBytes"].text) ?? 0, countStyle: .file))
                if let bytes = Int64(statistics["disk"]["availableBytes"].text) { LabeledContent("Server space available", value: ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) }
                if let value = Int64(store.me?["quotaSizeInBytes"].text ?? "") { LabeledContent("Quota", value: ByteCountFormatter.string(fromByteCount: value, countStyle: .file)) }
            }
            SettingsCard(title: "Backup") {
                SettingsToggle(title: "Automatic backup", symbol: "icloud.and.arrow.up", value: $store.automaticBackup)
                Text("Runs when you open Imadeo and when iOS allows background processing. Keep the app open for large backups.").font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted))
                SettingsNavigation(title: "Backup progress", symbol: "arrow.triangle.2.circlepath") { NativeBackupSummary(engine: store.engine) }
                SettingsToggle(title: "Use mobile data for photos", symbol: "photo", value: $store.cellularPhotos)
                SettingsToggle(title: "Use mobile data for videos", symbol: "video", value: $store.cellularVideos)
            }
            SettingsCard(title: "Preferences") {
                HStack(spacing: 12) {
                    SettingsLabel(title: "Theme", symbol: "circle.lefthalf.filled"); Spacer(minLength: 8)
                    Menu {
                        Picker("Theme", selection: $store.appearance) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") }
                    } label: {
                        HStack(spacing: 8) { Text(store.appearance.capitalized); Image(systemName: "chevron.up.chevron.down").font(.system(size: 12)) }
                            .padding(.horizontal, 12).frame(minHeight: 44).background(Color(uiColor: LibraryTheme.bg), in: RoundedRectangle(cornerRadius: LibraryTheme.radiusMd))
                            .overlay { RoundedRectangle(cornerRadius: LibraryTheme.radiusMd).strokeBorder(Color(uiColor: LibraryTheme.border), lineWidth: 1) }
                    }.buttonStyle(.plain).accessibilityLabel("Theme")
                }
                SettingsToggle(title: "Play videos automatically", symbol: "play.circle", value: $store.autoplayVideos)
                SettingsToggle(title: "List view", symbol: "list.bullet", value: $store.listView)
            }
            SettingsCard(title: "Privacy") {
                SettingsToggle(title: "Face ID / Touch ID", symbol: "faceid", value: Binding(get: { store.biometricLogin }, set: { value in store.run { try await store.setBiometrics(value) } }))
                SettingsNavigation(title: "Locked", symbol: "lock") { LockedView() }
                Link(destination: URL(string: "https://imadeo.app/privacy.html")!) { SettingsLabel(title: "Privacy policy", symbol: "hand.raised") }.frame(minHeight: 44)
            }
            SettingsCard(title: "Servers & support") {
                SettingsNavigation(title: "Manage servers", symbol: "server.rack") { ServersView() }
                Link(destination: URL(string: "https://imadeo.app/support.html")!) { SettingsLabel(title: "Support", symbol: "questionmark.circle") }.frame(minHeight: 44)
            }
            Text("Imadeo \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""))").font(.caption).foregroundStyle(Color(uiColor: LibraryTheme.muted)).frame(maxWidth: .infinity)
        }.imadeoTitle("Settings").task { statistics = (try? await store.api.json("/users/me/statistics")) ?? .null; store.refreshAccount() }
    }
    private func statistic(_ title: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) { SettingsLabel(title: title, symbol: symbol).font(.caption); Text(value).font(.title2.weight(.semibold)) }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct NativeBackupSummary: View {
    @EnvironmentObject var store: AppState
    @ObservedObject var engine: NativeBackupEngine
    var body: some View { List {
        Text(engine.phase.isEmpty ? "No backup has run yet." : engine.phase)
        if !engine.running { Button("Back up now") { store.run { _ = try await engine.run(ids: nil) } } }
        if engine.running { ProgressView(value: Double(engine.sent), total: Double(max(1, engine.total))); Button("Stop backup", role: .destructive) { Task { await engine.cancel() } } }
        LabeledContent("Sent", value: String(engine.sent)); LabeledContent("Waiting for allowed network", value: String(engine.held))
        if let error = engine.lastError { Text(error).foregroundStyle(Color(uiColor: LibraryTheme.danger)) }
        ForEach(engine.entries) { entry in BackupEntryRow(entry: entry) }
        ForEach(Array(engine.failures.enumerated()), id: \.offset) { _, failure in Text(failure) }
    }.imadeoPage().imadeoTitle("Backup") }
}
struct AccountView: View {
    @EnvironmentObject var store: AppState
    @State private var deleting = false
    @State private var changing = false
    var body: some View { SettingsPage {
        SettingsCard(title: "Profile") {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 48)).foregroundStyle(Color(uiColor: LibraryTheme.primary)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(store.me?.title ?? "").font(.title3.weight(.semibold))
                    Text(store.me?["email"].text ?? "").font(.subheadline).foregroundStyle(Color(uiColor: LibraryTheme.muted)).textSelection(.enabled)
                }
            }
        }
        SettingsCard(title: "Security") {
            Button { changing = true } label: { Label("Change password", systemImage: "key") }.buttonStyle(SettingsActionStyle())
        }
        HStack(spacing: 12) {
            Button { store.run { try await store.signOut() } } label: { Label("Sign out", systemImage: "rectangle.portrait.and.arrow.right") }
            Button("Delete account", role: .destructive) { deleting = true }
        }.buttonStyle(SettingsActionStyle())
    }.imadeoTitle("Account").sheet(isPresented: $deleting) { NavigationStack { AccountDeletionView() } }
        .sheet(isPresented: $changing) { NativeEditForm(title: "Change password", fields: [.init("password", "Current password", secure: true), .init("newPassword", "New password", secure: true)]) { values in _ = try await store.api.json("/auth/change-password", method: "POST", fields: values.mapValues(JSON.string)) } }
        .task { store.refreshAccount() }
    }
}
struct AccountDeletionView: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    @State private var options = JSON.null
    @State private var email = ""
    @State private var password = ""
    @State private var successor = ""
    @State private var acknowledged = false
    @State private var confirmed = false
    var body: some View { Form {
        Text("Your account and media will enter a \(options["gracePeriodDays"].text)-day deletion grace period.")
        TextField("Type your account email", text: $email).textInputAutocapitalization(.never).keyboardType(.emailAddress)
        if options["hasPassword"].flag { SecureField("Current password", text: $password) }
        if options["requiresSuccessor"].flag { Picker("Successor administrator", selection: $successor) { Text("Choose").tag(""); ForEach(options["successors"].items.map(Item.init)) { item in Text(item.title).tag(item.id) } } }
        if options["willEmptyServer"].flag || options["leavesServerWithoutAdmin"].flag { Toggle("I understand this can leave the server empty or without an administrator", isOn: $acknowledged) }
        Button("Request account deletion", role: .destructive) { confirmed = true }.disabled(options["gracePeriodDays"].count == 0 || ((options["willEmptyServer"].flag || options["leavesServerWithoutAdmin"].flag) && !acknowledged) || email != store.me?["email"].text || (options["hasPassword"].flag && password.isEmpty) || (options["requiresSuccessor"].flag && successor.isEmpty))
    }.imadeoPage().imadeoTitle("Delete account").task { do { options = try await store.api.json("/users/me/deletion") } catch { store.show(error); dismiss() } }
        .confirmationDialog("Request account deletion?", isPresented: $confirmed) { Button("Delete account", role: .destructive) { store.run {
            await store.engine.cancel()
            let receipt = try await store.api.json("/users/me", method: "DELETE", fields: ["confirmationEmail": .string(email), "currentPassword": .string(password), "successorId": successor.isEmpty ? .null : .string(successor), "acknowledgeServerLockout": .bool(acknowledged)])
            dismiss(); try await store.signOut(); store.show(APIError(0, "Account deletion requested. Grace period ends \(receipt["deleteAfter"].text)."))
        } } }
        .toolbar { Button("Cancel") { dismiss() } }
    }
}
struct NativeEditField: Identifiable {
    var id: String; var title: String; var secure = false
    init(_ id: String, _ title: String, secure: Bool = false) { self.id = id; self.title = title; self.secure = secure }
}
struct NativeEditForm: View {
    @EnvironmentObject var store: AppState
    @Environment(\.dismiss) var dismiss
    let title: String
    let fields: [NativeEditField]
    var initial: [String: String] = [:]
    let save: ([String: String]) async throws -> Void
    @State private var values: [String: String] = [:]
    @State private var busy = false
    var body: some View { NavigationStack { Form {
        ForEach(fields) { field in
            let value = Binding(get: { values[field.id] ?? "" }, set: { values[field.id] = $0 })
            if field.secure { SecureField(field.title, text: value) } else { TextField(field.title, text: value) }
        }
        if busy { ProgressView() }
    }.imadeoPage().imadeoTitle(title).toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
        ToolbarItem(placement: .confirmationAction) { Button("Save") { busy = true; Task { defer { busy = false }; do { try await save(values); store.libraryChanged(); dismiss() } catch { store.show(error) } } }.disabled(busy) }
    }.onAppear { values = initial } } }
}

struct BackupEntryRow: View {
    @ObservedObject var entry: BackupEntry
    var body: some View { VStack(alignment: .leading) { Text(entry.filename); Text(entry.state).font(.caption).foregroundStyle(.secondary) }.onAppear { entry.resolveName() } }
}
