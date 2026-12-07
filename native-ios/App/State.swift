import SwiftUI
import LocalAuthentication
import Network
import BackgroundTasks
import Photos

@MainActor final class AppState: ObservableObject, NativeLibraryHost {
    static let shared = AppState()
    enum Status { case loading, signedOut, authenticated, locked }
    @Published var status = Status.loading
    @Published var servers: [ServerProfile] = []
    @Published var activeID = ""
    @Published var me: Item?
    @Published var selectedTab = 0
    @Published var revision = 0
    @Published var vaultRevision = 0
    @Published var restoreError: String?
    @Published var vaultUnlocked = false
    private var vaultTimer: Task<Void, Never>?
    @Published var connected = true
    @Published var cellularConnection = false
    @Published var appearance = "system" { didSet { save("imadeo.appearance", appearance) } }
    @Published var autoplayVideos = true { didSet { save("imadeo.autoplayVideos", String(autoplayVideos)) } }
    @Published var cellularPhotos = false { didSet { saveCellular() } }
    @Published var cellularVideos = false { didSet { saveCellular() } }
    @Published var automaticBackup = false { didSet { save("imadeo.autobackup.enabled", automaticBackup ? "yes" : "no"); scheduleBackup() } }
    @Published var biometricLogin = false
    @Published var listView = false { didSet { save("imadeo.mediaViewMode", listView ? "list" : "grid") } }
    let api = API.shared
    lazy var engine = NativeBackupEngine(store: self)
    private let monitor = NWPathMonitor()
    private var observers: [NSObjectProtocol] = []
    private var unlockEpoch = 0
    private var shield: UIView?
    private var lastAutoRun = Date.distantPast
    var active: ServerProfile? { servers.first { $0.id == activeID } }
    var serverName: String { active?.name ?? "your server" }
    var backupStates: [String: String] { Dictionary(uniqueKeysWithValues: engine.entries.map { ($0.id, $0.state) }) }
    var uploadedIDs: Set<String> { engine.done }
    var excludedIDs: Set<String> { engine.excluded }
    var canDismiss: Bool { false }
    func dismissLibrary() {}
    init() {
        observers.append(NotificationCenter.default.addObserver(forName: .nativeSessionExpired, object: nil, queue: .main) { [weak self] _ in Task { @MainActor in self?.status = .signedOut; self?.me = nil; self?.resetVault(); NativeImages.shared.clear() } })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.cover() } })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.uncover(); self?.autoBackup() } })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.background() } })
        monitor.pathUpdateHandler = { [weak self] path in Task { @MainActor in
            guard let self else { return }; let changed = self.connected != (path.status == .satisfied) || self.cellularConnection != path.usesInterfaceType(.cellular)
            self.connected = path.status == .satisfied; self.cellularConnection = path.usesInterfaceType(.cellular)
            if changed && self.connected { self.autoBackup(force: true) }
        } }; monitor.start(queue: DispatchQueue(label: "imadeo.native.network"))
    }
    func restore() async {
        guard status == .loading else { return }
        restoreError = nil
        do {
            try Keychain.ensureInstallation()
            #if DEBUG
            if Bundle.main.bundleIdentifier == "app.imadeo.mobile.nativeqa", let flag = ProcessInfo.processInfo.arguments.firstIndex(of: "--fixture-server"), ProcessInfo.processInfo.arguments.indices.contains(flag + 1) {
                let profile = ServerProfile(id: "native-ui-fixture", name: "Native test server", externalUrl: ProcessInfo.processInfo.arguments[flag + 1], internalUrl: nil)
                try Keychain.write("imadeo.servers.v2", String(data: JSONEncoder().encode([profile]), encoding: .utf8)!)
                try Keychain.write("imadeo.server.active", profile.id); if !ProcessInfo.processInfo.arguments.contains("--keep-fixture-session") { try Keychain.remove("imadeo.session.v3") }
                if ProcessInfo.processInfo.arguments.contains("--fixture-session"), URL(string: profile.externalUrl ?? "")?.host == "127.0.0.1" {
                    let payload = JSON.body(["sub": .string("native-user"), "exp": .number(Date().timeIntervalSince1970 + 3600)]).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
                    let fixture = NativeSession(accessToken: "header." + payload + ".signature", refreshToken: "native-refresh", serverId: profile.id)
                    try Keychain.write("imadeo.session.v3", String(data: JSONEncoder().encode(fixture), encoding: .utf8)!)
                }
                try Keychain.write("imadeo.biometricLogin", "false"); try Keychain.write("imadeo.autobackup.enabled", "no")
            }
            #endif

            if let raw = try Keychain.read("imadeo.servers.v2"), let data = raw.data(using: .utf8) { servers = try JSONDecoder().decode([ServerProfile].self, from: data) }
            if servers.isEmpty, let raw = try Keychain.read("imadeo.server") {
                let old = (try? JSON.decode(Data(raw.utf8))) ?? .null
                let address = old["url"].text.isEmpty ? raw : old["url"].text
                if let url = API.normalize(address) { servers = [ServerProfile(name: old["name"].text.isEmpty ? "Imadeo" : old["name"].text, externalUrl: url, internalUrl: nil)]; try persistServers() }
            }
            activeID = try Keychain.read("imadeo.server.active") ?? servers.first?.id ?? ""
            if active == nil { activeID = servers.first?.id ?? "" }
            try Keychain.write("imadeo.server.active", activeID.isEmpty ? nil : activeID)
            appearance = try Keychain.read("imadeo.appearance") ?? "system"
            autoplayVideos = (try Keychain.read("imadeo.autoplayVideos")) != "false"
            automaticBackup = (try Keychain.read("imadeo.autobackup.enabled")) == "yes"
            biometricLogin = (try Keychain.read("imadeo.biometricLogin")) == "true"
            listView = (try Keychain.read("imadeo.mediaViewMode")) == "list"
            if let raw = try Keychain.read("imadeo.cellular"), let data = raw.data(using: .utf8), let value = try? JSON.decode(data) { cellularPhotos = value["photos"].flag; cellularVideos = value["videos"].flag }
            let signedIn = try await api.restore(active)
            status = signedIn ? biometricLogin ? .locked : .authenticated : .signedOut
            await engine.loadCache()
            if status == .authenticated { refreshAccount(); autoBackup() }
        } catch { restoreError = error.localizedDescription }
    }
    func persistServers() throws { try Keychain.write("imadeo.servers.v2", String(data: try JSONEncoder().encode(servers), encoding: .utf8)!) }
    func select(_ profile: ServerProfile) async throws {
        guard profile.id != activeID else { return }
        await engine.cancel(); try await api.select(profile); activeID = profile.id; try Keychain.write("imadeo.server.active", activeID)
        me = nil; resetVault(); NativeImages.shared.clear(); unlockEpoch += 1; status = .signedOut; selectedTab = 0; await engine.loadCache(); revision += 1
    }
    func saveServer(_ profile: ServerProfile) async throws {
        if let index = servers.firstIndex(where: { $0.id == profile.id }) { servers[index] = profile } else { servers.append(profile) }
        try persistServers()
        if activeID == profile.id { await api.updateProfile(profile) }
        else if active == nil || status == .signedOut { try await select(profile) }
    }
    func removeServer(_ profile: ServerProfile) async throws {
        let wasActive = profile.id == activeID
        if wasActive { await engine.cancel(); try await api.select(nil); status = .signedOut; me = nil; resetVault(); NativeImages.shared.clear() }
        servers.removeAll { $0.id == profile.id }; try persistServers()
        if wasActive { activeID = ""; if let next = servers.first { try await select(next) } else { try Keychain.remove("imadeo.server.active") }; await engine.loadCache() }
    }
    func login(email: String, password: String, name: String? = nil) async throws {
        try await api.login(email: email, password: password, name: name); status = .authenticated; unlockEpoch += 1
        await engine.loadCache(); refreshAccount(); autoBackup()
    }
    func signOut() async throws { await engine.cancel(); try await api.logout(); unlockEpoch += 1; status = .signedOut; me = nil; resetVault(); NativeImages.shared.clear(); selectedTab = 0; revision += 1; await engine.loadCache() }
    func photoAccessChanged() { Task { await engine.reconcile() }; autoBackup() }
    func setListView(_ value: Bool) { listView = value }
    var preferredListView: Bool? { listView }
    func setVault(_ value: JSON) {
        vaultTimer?.cancel(); vaultTimer = nil
        guard value["isUnlocked"].flag, let until = ISO8601DateFormatter.fractional.date(from: value["unlockedUntil"].text) ?? ISO8601DateFormatter().date(from: value["unlockedUntil"].text), until > Date() else { if vaultUnlocked { resetVault() }; return }
        vaultUnlocked = true
        vaultTimer = Task { do { try await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow))); resetVault() } catch {} }
    }
    func resetVault() { guard vaultUnlocked || vaultTimer != nil else { return }; vaultTimer?.cancel(); vaultTimer = nil; vaultUnlocked = false; vaultRevision += 1; NativeImages.shared.clear() }
    func preferWiFiRoute() { Task {
        guard let profile = active, let ssid = try? await WiFiReader.shared.current(request: false), profile.ssids.contains(ssid), let local = profile.internalUrl else { return }
        await api.preferAddress(local, profileID: profile.id)
    } }
    func refreshAccount() { Task { do { let result = try await api.json("/users/me"); if status == .authenticated { me = Item(result) } } catch { if (error as? APIError)?.status == 401 { status = .signedOut } } } }
    func setBiometrics(_ next: Bool) async throws {
        if next { try await authenticate() }
        try Keychain.write("imadeo.biometricLogin", String(next)); biometricLogin = next
    }
    private func authenticate() async throws {
        let context = LAContext(); context.localizedFallbackTitle = ""
        var error: NSError?; guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else { throw error ?? APIError(0, "Set up Face ID or Touch ID in device settings.") as NSError }
        let success = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock Imadeo")
        guard success else { throw APIError(0, "Not unlocked. Try again or sign in with your password.") }
    }
    func unlock() async throws { let epoch = unlockEpoch; try await authenticate(); guard epoch == unlockEpoch, UIApplication.shared.applicationState != .background else { return }; status = .authenticated; refreshAccount(); autoBackup() }
    private func cover() {
        guard biometricLogin, shield == nil, let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        let view = UIView(frame: window.bounds); view.backgroundColor = LibraryTheme.bg; view.autoresizingMask = [.flexibleWidth, .flexibleHeight]; window.addSubview(view); shield = view
    }
    private func uncover() { shield?.removeFromSuperview(); shield = nil }
    private func background() {
        unlockEpoch += 1; resetVault()
        if biometricLogin && status == .authenticated {
            UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController?.dismiss(animated: false)
            status = .locked
        }
        Task { _ = try? await api.json("/auth/vault/lock", method: "POST") }
        engine.backgroundTime(); scheduleBackup()
    }
    func autoBackup(force: Bool = false) {
        preferWiFiRoute(); Task { await engine.reconcile(force: force) }
        let permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard permission == .authorized || permission == .limited else { return }
        preferWiFiRoute()
        guard status == .authenticated, automaticBackup, connected, !engine.running, force || Date().timeIntervalSince(lastAutoRun) > 30 else { return }
        lastAutoRun = Date()
        Task { do { _ = try await engine.run(ids: nil) } catch { engine.lastError = error.localizedDescription } }
    }
    func scheduleBackup() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: "app.imadeo.mobile.backup")
        guard automaticBackup else { return }
        let request = BGProcessingTaskRequest(identifier: "app.imadeo.mobile.backup"); request.earliestBeginDate = Date(timeIntervalSinceNow: 15 * 60); request.requiresNetworkConnectivity = true
        try? BGTaskScheduler.shared.submit(request)
    }
    func backup(ids: [String]?, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> LibraryBackupResult { try await engine.run(ids: ids, progress: progress) }
    func cancelBackup() async { await engine.cancel() }
    func libraryChanged() { revision += 1; NotificationCenter.default.post(name: .nativeLibraryChanged, object: nil) }
    func run(_ block: @escaping () async throws -> Void) { Task { do { try await block() } catch { show(error) } } }
    nonisolated static func shouldPresent(_ error: Error, taskCancelled: Bool) -> Bool {
        guard !taskCancelled, !(error is CancellationError) else { return false }
        let error = error as NSError
        return !(error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
    }
    func show(_ error: Error) {
        guard Self.shouldPresent(error, taskCancelled: Task.isCancelled), UIApplication.shared.applicationState != .background else { return }
        var top = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController
        while let next = top?.presentedViewController { top = next }
        if let top, !(top is UIAlertController) { showLibraryMessage(error.localizedDescription, on: top) }
    }
    private func save(_ key: String, _ value: String) { do { try Keychain.write(key, value) } catch { show(error) } }
    private func saveCellular() { save("imadeo.cellular", String(data: JSON.body(["photos": .bool(cellularPhotos), "videos": .bool(cellularVideos)]), encoding: .utf8)!) }
}

extension ISO8601DateFormatter { static var fractional: ISO8601DateFormatter { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f } }
