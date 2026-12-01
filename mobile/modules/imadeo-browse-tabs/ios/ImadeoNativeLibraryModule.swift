import ExpoModulesCore
import UIKit

struct NativeLibraryOptions: Record {
    @Field var uploadedIDs: [String] = []
    @Field var excludedIDs: [String] = []
    @Field var autoplayVideos: Bool = true
    @Field var serverName: String = "your server"
    @Field var appearance: String = "system"
}

/** Presentation/backup adapter only. Photo layout and interaction are pure UIKit. */
public final class ImadeoNativeLibraryModule: Module {
    private var host: LibraryBridgeHost?
    public func definition() -> ModuleDefinition {
        Name("ImadeoNativeLibrary")
        Events("onBackupRequested", "onBackupCancelled", "onLibraryClosed")
        AsyncFunction("open") { (options: NativeLibraryOptions, promise: Promise) in
          MainActor.assumeIsolated {
            guard self.host == nil else { promise.reject("ERR_LIBRARY_OPEN", "The native Library is already open."); return }
            guard let presenter = self.appContext?.utilities?.currentViewController() else { promise.reject("ERR_LIBRARY_PRESENT", "Could not present the Library."); return }
            let host = LibraryBridgeHost(options: options)
            host.send = { [weak self] event, values in self?.sendEvent(event, values) }
            host.closed = { [weak self] in self?.host = nil; self?.sendEvent("onLibraryClosed", [:]) }
            let controller = NativeLibraryViewController(host: host)
            let navigation = UINavigationController(rootViewController: controller)
            navigation.modalPresentationStyle = .fullScreen
            navigation.view.tintColor = LibraryTheme.primary
            navigation.overrideUserInterfaceStyle = options.appearance == "dark" ? .dark : options.appearance == "light" ? .light : .unspecified
            host.navigation = navigation; self.host = host
            presenter.present(navigation, animated: true) { promise.resolve(nil) }
          }
        }.runOnQueue(.main)
        AsyncFunction("progress") { (requestID: String, done: Int, total: Int) in MainActor.assumeIsolated { self.host?.report(requestID, done: done, total: total) } }.runOnQueue(.main)
        AsyncFunction("complete") { (requestID: String, sent: [String], failed: Int, held: Int, messages: [String], error: String?) in
            MainActor.assumeIsolated { self.host?.complete(requestID, result: LibraryBackupResult(sent: Set(sent), failed: failed, held: held, messages: messages), error: error) }
        }.runOnQueue(.main)
        AsyncFunction("dismiss") { MainActor.assumeIsolated { self.host?.dismissLibrary() } }.runOnQueue(.main)
    }
}

@MainActor private final class LibraryBridgeHost: NativeLibraryHost {
    var uploadedIDs: Set<String>
    var excludedIDs: Set<String>
    let autoplayVideos: Bool
    let serverName: String
    weak var navigation: UINavigationController?
    var send: ((String, [String: Any]) -> Void)?
    var closed: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var privacyCover: UIView?
    private var pending: (id: String, continuation: CheckedContinuation<LibraryBackupResult, Error>, progress: (Int, Int) -> Void)?
    init(options: NativeLibraryOptions) {
        uploadedIDs = Set(options.uploadedIDs); excludedIDs = Set(options.excludedIDs)
        autoplayVideos = options.autoplayVideos; serverName = options.serverName
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let navigation = self.navigation, self.privacyCover == nil else { return }
                let container: UIView = navigation.view.window ?? navigation.view
                let cover = UIView(frame: container.bounds); cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                cover.backgroundColor = LibraryTheme.bg; container.addSubview(cover); self.privacyCover = cover
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.privacyCover?.removeFromSuperview(); self?.privacyCover = nil }
        })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissLibrary() }
        })
    }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
    func backup(ids: [String]?, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> LibraryBackupResult {
        guard pending == nil else { throw NSError(domain: "Imadeo", code: 1, userInfo: [NSLocalizedDescriptionKey: "A backup is already running."]) }
        return try await withCheckedThrowingContinuation { continuation in
            let requestID = UUID().uuidString
            pending = (requestID, continuation, progress)
            var payload: [String: Any] = ["requestID": requestID]
            if let ids { payload["ids"] = ids }
            send?("onBackupRequested", payload)
        }
    }
    func report(_ requestID: String, done: Int, total: Int) { if pending?.id == requestID { pending?.progress(done, total) } }
    func complete(_ requestID: String, result: LibraryBackupResult, error: String?) {
        guard let operation = pending, operation.id == requestID else { return }
        pending = nil
        if let error { operation.continuation.resume(throwing: NSError(domain: "Imadeo", code: 2, userInfo: [NSLocalizedDescriptionKey: error])); return }
        uploadedIDs.formUnion(result.sent); excludedIDs.subtract(result.sent)
        operation.continuation.resume(returning: result)
    }
    func cancelBackup() async { if let pending { send?("onBackupCancelled", ["requestID": pending.id]) } }
    func dismissLibrary() {
        privacyCover?.removeFromSuperview(); privacyCover = nil
        if let operation = pending {
            pending = nil; send?("onBackupCancelled", ["requestID": operation.id]); operation.continuation.resume(throwing: CancellationError())
        }
        navigation?.dismiss(animated: UIApplication.shared.applicationState == .active) { [weak self] in self?.closed?() }
    }
}
