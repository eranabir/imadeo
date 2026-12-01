import UIKit

@main final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: "Default", sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self; return configuration
    }
}

@MainActor final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var host: PrototypeHost?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: scene)
        let host = PrototypeHost(); self.host = host
        let library = NativeLibraryViewController(host: host)
        let navigation = UINavigationController(rootViewController: library)
        navigation.tabBarItem = UITabBarItem(title: "Library", image: UIImage(systemName: "iphone"), tag: 0)
        let tabs = UITabBarController(); tabs.viewControllers = [navigation]
        window.rootViewController = tabs; window.tintColor = LibraryTheme.primary
        host.root = tabs
        window.makeKeyAndVisible(); self.window = window
    }
}

/** Standalone interaction harness; production backup is supplied by the app adapter. */
@MainActor final class PrototypeHost: NativeLibraryHost {
    var uploadedIDs: Set<String> = []
    var excludedIDs: Set<String> = []
    let autoplayVideos = false
    let serverName = "Prototype test server"
    weak var root: UIViewController?
    private var cancelled = false
    func backup(ids: [String]?, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> LibraryBackupResult {
        guard ProcessInfo.processInfo.arguments.contains("--ui-testing") else {
            throw NSError(domain: "Imadeo", code: 1, userInfo: [NSLocalizedDescriptionKey: "Use Settings → Native photo Library in the installed Imadeo app to back up to your configured server. This standalone prototype does not use your account."])
        }
        cancelled = false; progress(0, 1)
        try await Task.sleep(nanoseconds: 500_000_000)
        if cancelled { throw CancellationError() }
        if ProcessInfo.processInfo.arguments.contains("--backup-offline") { throw NSError(domain: "Imadeo", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not reach your server. Your photos remain on this phone."]) }
        if ProcessInfo.processInfo.arguments.contains("--backup-held") { return LibraryBackupResult(sent: [], failed: 0, held: 1, messages: []) }
        let sent = Set(ids ?? []); uploadedIDs.formUnion(sent); progress(sent.count, sent.count)
        return LibraryBackupResult(sent: sent, failed: 0, held: 0, messages: [])
    }
    func cancelBackup() async { cancelled = true }
    func dismissLibrary() { if let root { showLibraryMessage("This is the standalone Library/viewer prototype. The existing Imadeo app retains all other features.", on: root) } }
}
