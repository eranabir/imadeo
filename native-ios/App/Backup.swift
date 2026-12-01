import Foundation
import UIKit
import Photos
import UniformTypeIdentifiers

@MainActor final class BackupEntry: ObservableObject, Identifiable {
    let asset: PHAsset
    nonisolated let id: String
    @Published var state: String
    @Published var filename = "Photo or video"
    init(_ asset: PHAsset, state: String) { self.asset = asset; self.id = asset.localIdentifier; self.state = state }
    func resolveName() { filename = PHAssetResource.assetResources(for: asset).first?.originalFilename ?? filename }
}

@MainActor final class NativeBackupEngine: ObservableObject {
    @Published var running = false
    @Published var done: Set<String> = []
    @Published var excluded: Set<String> = []
    @Published var sent = 0
    @Published var total = 0
    @Published var held = 0
    @Published var failures: [String] = []
    @Published var phase = ""
    @Published var entries: [BackupEntry] = []
    private var mutation = 0
    private var reconciling = false
    private var lastReconciled = Date.distantPast
    @Published var lastError: String?
    private unowned let store: AppState
    private var work: Task<LibraryBackupResult, Error>?
    private var backgroundID = UIBackgroundTaskIdentifier.invalid
    private struct Cache: Codable { var uploaded: [String]; var excluded: [String] }
    init(store: AppState) { self.store = store }
    private func cacheURL() async -> URL? {
        let (_, account, _) = await store.api.snapshot(); guard !account.isEmpty, let server = store.active else { return nil }
        guard let device = try? deviceID() else { return nil }
        let safe = Data((server.id + ":" + account + ":" + device).utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_")
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("native-backup-" + safe + ".json")
    }
    func loadCache() async {
        mutation += 1; lastReconciled = .distantPast; done = []; excluded = []; entries = []
        let epoch = mutation
        var savedDone: Set<String> = [], savedExcluded: Set<String> = []
        if let url = await cacheURL(), let data = try? Data(contentsOf: url), let value = try? JSONDecoder().decode(Cache.self, from: data) { savedDone = Set(value.uploaded); savedExcluded = Set(value.excluded) }
        // Import only scoped Trash bookkeeping from the previous client.
        let (_, account, _) = await store.api.snapshot()
        let legacy = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("backup-exclusions.json")
        if let data = try? Data(contentsOf: legacy), let json = try? JSON.decode(data), let server = store.active {
            let device = try? deviceID()
            for scope in json.items where scope["accountId"].text == account && scope["deviceId"].text == device && server.candidates.contains(scope["baseUrl"].text) { savedExcluded.formUnion(scope["ids"].items.map(\.text)) }
        }
        guard mutation == epoch else { return }
        done = savedDone; excluded = savedExcluded
    }
    func reconcile(force: Bool = false) async {
        guard !running, !reconciling, store.status == .authenticated, store.connected, force || Date().timeIntervalSince(lastReconciled) > 30 else { return }
        reconciling = true; defer { reconciling = false }
        let epoch = mutation, generation = (await store.api.snapshot()).2
        do {
            let device = escaped(try deviceID())
            async let uploaded = store.api.json("/assets/backed-up?deviceId=" + device)
            async let deleted = store.api.json("/assets/backup-exclusions?deviceId=" + device)
            let (safe, trash) = try await (uploaded, deleted)
            guard epoch == mutation, !running, generation == (await store.api.snapshot()).2 else { return }
            let nextDone = Set(safe.items.map(\.text)), nextExcluded = excluded.union(trash.items.map(\.text)).subtracting(nextDone)
            let changed = nextDone != done || nextExcluded != excluded
            done = nextDone; excluded = nextExcluded; try await persist(); lastReconciled = Date()
            if changed { store.libraryChanged() }
        } catch { /* Cached status remains available offline; a backup always performs strict preflight. */ }
    }
    private func persist() async throws {
        guard let url = await cacheURL() else { return }
        try JSONEncoder().encode(Cache(uploaded: Array(done), excluded: Array(excluded))).write(to: url, options: .atomic)
    }
    func deviceID() throws -> String {
        if let value = try Keychain.read("imadeo.deviceId") { return value }
        let value = "mobile-" + UUID().uuidString; try Keychain.write("imadeo.deviceId", value); return value
    }
    func run(ids: [String]?, progress: @escaping @MainActor (Int, Int) -> Void = { _, _ in }) async throws -> LibraryBackupResult {
        guard work == nil else { throw APIError(409, "A backup is already running.") }
        mutation += 1; entries = []; running = true; sent = 0; total = 0; held = 0; failures = []; lastError = nil; phase = "Connecting to server…"
        let task = Task { try await self.send(ids: ids, progress: progress) }; work = task
        defer { running = false; work = nil; if backgroundID != .invalid { UIApplication.shared.endBackgroundTask(backgroundID); backgroundID = .invalid } }
        do { return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() }) }
        catch { lastError = error is CancellationError ? "Backup stopped. Unsent photos stay on this phone." : error.localizedDescription; throw error }
    }
    func cancel() async { work?.cancel(); _ = try? await work?.value }
    func backgroundTime() {
        guard running, backgroundID == .invalid else { return }
        backgroundID = UIApplication.shared.beginBackgroundTask(withName: "Finish photo backup") { [weak self] in Task { @MainActor in await self?.cancel() } }
    }
    private func send(ids: [String]?, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> LibraryBackupResult {
        let api = store.api; let (_, account, generation) = await api.snapshot()
        guard !account.isEmpty else { throw APIError(401, "Sign in before backing up.") }
        let permission = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard permission == .authorized || permission == .limited else { throw APIError(0, "Allow photo access before backing up.") }
        try await api.resolve(); try Task.checkCancellation()
        let device = try deviceID(); let escaped = device.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)!
        async let uploaded = api.json("/assets/backed-up?deviceId=" + escaped)
        async let deleted = api.json("/assets/backup-exclusions?deviceId=" + escaped)
        let (uploadedJSON, deletedJSON) = try await (uploaded, deleted)
        guard (await api.snapshot()).2 == generation else { throw APIError(409, "The selected session changed.") }
        done = Set(uploadedJSON.items.map(\.text)); excluded.formUnion(deletedJSON.items.map(\.text)); excluded.subtract(done); try await persist()
        phase = "Reading this phone…"
        let options = PHFetchOptions(); options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let fetched = ids.map { PHAsset.fetchAssets(withLocalIdentifiers: $0, options: options) } ?? PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []; fetched.enumerateObjects { asset, _, _ in if !self.done.contains(asset.localIdentifier) && (ids != nil || !self.excluded.contains(asset.localIdentifier)) { assets.append(asset) } }
        let pending = assets.filter { asset in
            BackupPolicy.allows(connected: store.connected, cellular: store.cellularConnection, video: asset.mediaType == .video, photosOnCellular: store.cellularPhotos, videosOnCellular: store.cellularVideos)
        }
        total = pending.count; held = assets.count - pending.count; progress(0, total)
        let allowed = Set(pending.map(\.localIdentifier))
        entries = assets.map { BackupEntry($0, state: allowed.contains($0.localIdentifier) ? "Waiting" : "Waiting for allowed network") }
        let entryByID = Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })
        var sentIDs: Set<String> = []
        for asset in pending {
            try Task.checkCancellation(); guard (await api.snapshot()).2 == generation else { throw APIError(409, "The selected session changed.") }
            let entry = entryByID[asset.localIdentifier]; entry?.state = "Reading original"
            let resources = PHAssetResource.assetResources(for: asset); let type: PHAssetResourceType = asset.mediaType == .video ? .video : .photo
            guard let resource = resources.first(where: { $0.type == type }) else { failures.append("Photos could not find an original."); continue }
            entry?.filename = resource.originalFilename
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                defer { try? FileManager.default.removeItem(at: directory) }
                let file = directory.appendingPathComponent("original")
                phase = "Reading \(resource.originalFilename)…"
                try await ResourceExport.write(resource, to: file)
                try Task.checkCancellation()
                let boundary = UUID().uuidString, multipart = directory.appendingPathComponent("upload.multipart")
                let date = ISO8601DateFormatter(); date.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                let fields = ["deviceAssetId": asset.localIdentifier, "deviceId": device, "deviceName": UIDevice.current.name, "devicePlatform": "ios", "restoreDeletedBackup": ids != nil ? "true" : "false", "fileCreatedAt": date.string(from: asset.creationDate ?? Date()), "fileModifiedAt": date.string(from: asset.modificationDate ?? asset.creationDate ?? Date())]
                let mime = UTType(resource.uniformTypeIdentifier)?.preferredMIMEType ?? "application/octet-stream"
                let composing = Task.detached(priority: .utility) { try Self.multipart(original: file, target: multipart, fields: fields, name: resource.originalFilename, mime: mime, boundary: boundary) }
                try await withTaskCancellationHandler(operation: { try await composing.value }, onCancel: { composing.cancel() })
                phase = "Sending \(resource.originalFilename)…"; entry?.state = "Sending"
                do { _ = try await api.upload(multipart, boundary: boundary) }
                catch let error as APIError where error.status == 409 && error.code == "BACKUP_EXCLUDED" { excluded.insert(asset.localIdentifier); entry?.state = "Excluded by server Trash"; try await persist(); continue }
                guard (await api.snapshot()).2 == generation else { throw APIError(409, "The selected session changed.") }
                done.insert(asset.localIdentifier); excluded.remove(asset.localIdentifier); sentIDs.insert(asset.localIdentifier); sent += 1
                try await persist(); entry?.state = "Backed up"; progress(sent, total)
            } catch is CancellationError { throw CancellationError() }
            catch { entry?.state = error.localizedDescription; failures.append(resource.originalFilename + ": " + error.localizedDescription) }
        }
        lastReconciled = Date()
        phase = held > 0 ? "Waiting for an allowed network" : "Backup finished"
        try Keychain.write("imadeo.autobackup.lastRun", String(data: JSON.body(["at": .number(Date().timeIntervalSince1970 * 1000), "sent": .number(Double(sent)), "failed": .number(Double(failures.count))]), encoding: .utf8)!)
        if !sentIDs.isEmpty { store.libraryChanged() }
        return LibraryBackupResult(sent: sentIDs, failed: failures.count, held: held, messages: failures)
    }
    nonisolated private static func multipart(original: URL, target: URL, fields: [String: String], name: String, mime: String, boundary: String) throws {
        FileManager.default.createFile(atPath: target.path, contents: nil)
        let output = try FileHandle(forWritingTo: target); defer { try? output.close() }
        func write(_ text: String) throws { try output.write(contentsOf: Data(text.utf8)) }
        for (key, value) in fields { try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n") }
        let clean = name.replacingOccurrences(of: "\"", with: "_").replacingOccurrences(of: "\r", with: "_").replacingOccurrences(of: "\n", with: "_")
        try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"assetData\"; filename=\"\(clean)\"; filename*=UTF-8''\(clean.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? clean)\r\nContent-Type: \(mime)\r\n\r\n")
        let input = try FileHandle(forReadingFrom: original); defer { try? input.close() }
        while let bytes = try input.read(upToCount: 1024 * 1024), !bytes.isEmpty { try Task.checkCancellation(); try output.write(contentsOf: bytes) }
        try write("\r\n--\(boundary)--\r\n")
    }
}

/** Original bytes stream to disk, with cancellation while iCloud is downloading. */
private final class ResourceExport: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var request: PHAssetResourceDataRequestID?
    private var handle: FileHandle?
    private var finished = false
    static func write(_ resource: PHAssetResource, to file: URL) async throws {
        let state = ResourceExport(); FileManager.default.createFile(atPath: file.path, contents: nil); state.handle = try FileHandle(forWritingTo: file)
        try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                state.lock.lock(); if state.finished { state.lock.unlock(); continuation.resume(throwing: CancellationError()); return }; state.continuation = continuation; state.lock.unlock()
                let options = PHAssetResourceRequestOptions(); options.isNetworkAccessAllowed = true
                let id = PHAssetResourceManager.default().requestData(for: resource, options: options, dataReceivedHandler: { bytes in
                    state.lock.lock(); guard !state.finished else { state.lock.unlock(); return }
                    do { try state.handle?.write(contentsOf: bytes); state.lock.unlock() }
                    catch { state.lock.unlock(); state.finish(error) }
                }, completionHandler: { error in state.finish(error) })
                state.lock.lock(); state.request = id; let finished = state.finished; state.lock.unlock()
                if finished { PHAssetResourceManager.default().cancelDataRequest(id) }
            }
        }, onCancel: { state.finish(CancellationError()) })
    }
    private func finish(_ error: Error?) {
        lock.lock(); guard !finished else { lock.unlock(); return }; finished = true
        let continuation = continuation; self.continuation = nil; let request = request; let handle = handle; self.handle = nil; lock.unlock()
        try? handle?.close(); if error != nil, let request { PHAssetResourceManager.default().cancelDataRequest(request) }
        if let error { continuation?.resume(throwing: error) } else { continuation?.resume() }
    }
}
