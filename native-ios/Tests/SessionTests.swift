import XCTest
import Security
@testable import Imadeo
final class MemoryCredentials: CredentialStorage, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    var failNextToken: String?
    func read(_ key: String) -> String? { lock.lock(); defer { lock.unlock() }; return values[key] }
    func write(_ key: String, _ value: String?) throws { lock.lock(); defer { lock.unlock() }; if let failNextToken, value?.contains(failNextToken) == true { self.failNextToken = nil; throw APIError(0, "Keychain temporarily unavailable") }; values[key] = value }
    func remove(_ key: String) { lock.lock(); defer { lock.unlock() }; values[key] = nil }
}
final class MockHTTP: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let (status, data) = Self.handler(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
final class SessionTests: XCTestCase {
    private let profile = ServerProfile(id: "nas", name: "NAS", externalUrl: "https://fixture.invalid", internalUrl: nil)
    private func client(_ storage: MemoryCredentials) -> API { let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [MockHTTP.self]; return API(storage: storage, session: URLSession(configuration: config)) }
    private func seed(_ storage: MemoryCredentials, server: String = "nas") throws { let saved = NativeSession(accessToken: "access", refreshToken: "refresh", serverId: server); try storage.write("imadeo.session.v3", String(data: JSONEncoder().encode(saved), encoding: .utf8)) }
    func testConcurrentRefreshesShareOneDurableRotation() async throws {
        let storage = MemoryCredentials(); try seed(storage); let api = client(storage); _ = try await api.restore(profile)
        var calls = 0
        MockHTTP.handler = { request in calls += 1; XCTAssertEqual(request.value(forHTTPHeaderField: "x-imadeo-client"), "native"); return (200, JSON.body(["accessToken": .string("next"), "refreshToken": .string("next-refresh")])) }
        async let a = api.freshToken(force: true); async let b = api.freshToken(force: true)
        let result = try await [a, b]; XCTAssertEqual(result, ["next", "next"]); XCTAssertEqual(calls, 1)
    }
    func testRetryAfterCredentialWriteLossReusesTheRefreshRequestID() async throws {
        let storage = MemoryCredentials(); try seed(storage); let api = client(storage); _ = try await api.restore(profile)
        var bodies: [Data] = []; storage.failNextToken = "next-access"
        MockHTTP.handler = { request in bodies.append(request.httpBody ?? Data()); return (200, JSON.body(["accessToken": .string("next-access"), "refreshToken": .string("next-refresh")])) }
        do { _ = try await api.freshToken(force: true); XCTFail("Expected storage failure") } catch {}
        _ = try await api.freshToken(force: true)
        XCTAssertEqual(bodies.count, 2); XCTAssertEqual(bodies[0], bodies[1])
        let saved = try JSON.decode(Data(storage.read("imadeo.session.v3")!.utf8)); XCTAssertEqual(saved["accessToken"].text, "next-access"); XCTAssertEqual(saved["requestId"], .null)
    }
    func testServerRevocationClearsSessionButProxyErrorsRetainIt() async throws {
        let storage = MemoryCredentials(); try seed(storage); let api = client(storage); _ = try await api.restore(profile)
        MockHTTP.handler = { _ in (403, JSON.body(["message": .string("Proxy blocked")])) }
        do { _ = try await api.freshToken(force: true); XCTFail("Expected rejection") } catch {}
        XCTAssertNotNil(storage.read("imadeo.session.v3"))
        MockHTTP.handler = { _ in (401, Data()) }
        do { _ = try await api.freshToken(force: true); XCTFail("Expected revocation") } catch {}
        XCTAssertNil(storage.read("imadeo.session.v3"))
    }
    func testCredentialsCannotRestoreOnAnotherServer() async throws {
        let storage = MemoryCredentials(); try seed(storage, server: "other"); let api = client(storage)
        let signedIn = try await api.restore(profile); XCTAssertFalse(signedIn)
        do { _ = try await api.freshToken(force: true); XCTFail("Expected sign-in required") } catch { XCTAssertEqual((error as? APIError)?.status, 401) }
    }
    @MainActor func testDistantViewerPageLoadsWithoutDownloadingEarlierPages() async throws {
        let storage = MemoryCredentials(); try seed(storage); let api = client(storage); _ = try await api.restore(profile)
        var requests: [String] = []
        MockHTTP.handler = { request in
            requests.append(request.url!.absoluteString)
            let items = (0..<60).map { JSON.object(["id": .string("last-\($0)")]) }
            return (200, JSON.body(["items": .array(items), "pagination": .object(["total": .number(22680)])]))
        }
        let pages = RemotePages(items: [], start: 22679, total: 22680, path: "/assets", itemsKey: "items", api: api)
        await pages.load(22679)
        XCTAssertEqual(requests.count, 1); XCTAssertTrue(requests[0].contains("page=378"))
        XCTAssertEqual(pages.values[22679]?.id, "last-59"); XCTAssertNil(pages.values[0])
    }
    func testBulkPartialFailureIsNotReportedAsSuccess() async throws {
        let storage = MemoryCredentials(); try seed(storage); let api = client(storage); _ = try await api.restore(profile)
        MockHTTP.handler = { _ in (200, Data("[{\"id\":\"a\",\"success\":false,\"error\":\"forbidden\"}]".utf8)) }
        do { _ = try await api.json("/assets/bulk", method: "PUT", fields: ["ids": .strings(["a"])]); XCTFail("Expected partial failure") } catch { XCTAssertEqual((error as? APIError)?.status, 409) }
    }

    func testLegacyCredentialsAreRemovedWhenMigratingAndChangingServer() async throws {
        let storage = MemoryCredentials()
        try storage.write("imadeo.access", "legacy"); try storage.write("imadeo.refresh", "legacy-refresh")
        let api = client(storage); let restored = try await api.restore(profile)
        XCTAssertTrue(restored); XCTAssertNil(storage.read("imadeo.access")); XCTAssertNil(storage.read("imadeo.refresh"))
        try await api.select(ServerProfile(id: "other", name: "Other", externalUrl: "https://other.test", internalUrl: nil))
        let afterSwitch = try await api.restore(ServerProfile(id: "other", name: "Other", externalUrl: "https://other.test", internalUrl: nil))
        XCTAssertFalse(afterSwitch)
    }

    func testExistingExpoSecureStoreEntryIsReadableAndUpdatedInPlace() throws {
        let key = "imadeo.nativeqa.migration." + UUID().uuidString
        let bytes = Data(key.utf8)
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "app:no-auth", kSecAttrAccount as String: bytes, kSecAttrGeneric as String: bytes]
        var item = query; item[kSecValueData as String] = Data("existing-session".utf8)
        XCTAssertEqual(SecItemAdd(item as CFDictionary, nil), errSecSuccess)
        defer { SecItemDelete(query as CFDictionary) }
        XCTAssertEqual(try Keychain.read(key), "existing-session")
        try Keychain.write(key, "updated-session")
        var read = query; read[kSecReturnData as String] = true
        var output: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(read as CFDictionary, &output), errSecSuccess)
        XCTAssertEqual(output as? Data, Data("updated-session".utf8))
    }

}

final class ErrorPresentationTests: XCTestCase {
    func testNavigationAndNetworkCancellationDoNotProduceAlerts() {
        XCTAssertFalse(AppState.shouldPresent(CancellationError(), taskCancelled: false))
        XCTAssertFalse(AppState.shouldPresent(URLError(.cancelled), taskCancelled: false))
        XCTAssertFalse(AppState.shouldPresent(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled), taskCancelled: false))
        XCTAssertFalse(AppState.shouldPresent(URLError(.timedOut), taskCancelled: true))
    }
    func testRealFailuresStillProduceAlerts() {
        XCTAssertTrue(AppState.shouldPresent(URLError(.timedOut), taskCancelled: false))
        XCTAssertTrue(AppState.shouldPresent(APIError(403, "Access denied"), taskCancelled: false))
        XCTAssertTrue(AppState.shouldPresent(NSError(domain: "Other", code: NSURLErrorCancelled), taskCancelled: false))
    }
}
