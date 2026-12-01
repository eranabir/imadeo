import Foundation

/** One actor owns rotation, durable storage and all authenticated native requests. */
actor API {
    static let shared = API()
    private var profile: ServerProfile?
    private var address = ""
    private var credentials: NativeSession?
    private var generation = 0
    private var rotation: Task<String, Error>?
    private let session: URLSession
    private let storage: any CredentialStorage
    init(storage: any CredentialStorage = SecureCredentials(), session: URLSession? = nil) { self.storage = storage; let config = URLSessionConfiguration.ephemeral; config.httpShouldSetCookies = false; config.timeoutIntervalForRequest = 12; config.urlCache = nil; self.session = session ?? URLSession(configuration: config) }
    func restore(_ profile: ServerProfile?) throws -> Bool {
        credentials = nil
        self.profile = profile; address = profile?.externalUrl ?? profile?.internalUrl ?? ""
        if let raw = try storage.read("imadeo.session.v3"), let data = raw.data(using: .utf8) { credentials = try JSONDecoder().decode(NativeSession.self, from: data) }
        else if let access = try storage.read("imadeo.access"), let refresh = try storage.read("imadeo.refresh") {
            credentials = NativeSession(accessToken: access, refreshToken: refresh, serverId: profile?.id)
            try persist(); try storage.remove("imadeo.access"); try storage.remove("imadeo.refresh")
        }
        if credentials?.serverId != profile?.id { credentials = nil }
        return credentials != nil && profile != nil
    }
    func select(_ profile: ServerProfile?) throws { generation += 1; rotation?.cancel(); rotation = nil; credentials = nil; try storage.remove("imadeo.session.v3"); try storage.remove("imadeo.access"); try storage.remove("imadeo.refresh"); self.profile = profile; address = profile?.externalUrl ?? profile?.internalUrl ?? "" }
    func snapshot() -> (String, String, Int) { (address, credentials?.accountID ?? "", generation) }
    func authorizedMediaURL(_ path: String) async throws -> (URL, String) {
        let expected = generation; let token = try await freshToken()
        guard generation == expected else { throw APIError(409, "The selected session changed.") }
        return (try url(path), token)
    }
    func currentToken() -> String? { credentials?.accessToken }
    func logout() async throws {
        let old = credentials, oldAddress = address
        generation += 1; rotation?.cancel(); rotation = nil; credentials = nil
        try storage.remove("imadeo.session.v3"); try storage.remove("imadeo.access"); try storage.remove("imadeo.refresh")
        if let old { _ = try? await transport(oldAddress, "/auth/logout", method: "POST", body: nil, token: old.accessToken) }
    }
    private func persist() throws {
        if let credentials { try storage.write("imadeo.session.v3", String(data: try JSONEncoder().encode(credentials), encoding: .utf8)!) }
        else { try storage.remove("imadeo.session.v3") }
    }
    func login(email: String, password: String, name: String? = nil) async throws {
        let expected = generation
        try await resolve()
        var fields: [String: JSON] = ["email": .string(email.trimmingCharacters(in: .whitespacesAndNewlines)), "password": .string(password)]
        if let name { fields["name"] = .string(name) }
        let (data, response) = try await transport(address, name == nil ? "/auth/login" : "/auth/sign-up", method: "POST", body: JSON.body(fields), token: nil)
        try validate(data, response); let result = try JSON.decode(data)
        guard generation == expected else { throw APIError(409, "The selected session changed.") }
        guard !result["accessToken"].text.isEmpty, !result["refreshToken"].text.isEmpty else { throw APIError(500, "The server did not return a valid session.") }
        credentials = NativeSession(accessToken: result["accessToken"].text, refreshToken: result["refreshToken"].text, serverId: profile?.id)
        try persist()
    }
    func resolve() async throws {
        guard let profile else { throw APIError(0, "Choose a server first.") }
        let expected = generation
        let urls = Array(Set(([address] + profile.candidates).filter { !$0.isEmpty }))
        let found = await withTaskGroup(of: String?.self) { group -> String? in
            for value in urls { group.addTask { (try? await Self.probe(value)) == nil ? nil : value } }
            for await value in group { if let value { group.cancelAll(); return value } }
            return nil
        }
        guard expected == generation else { throw APIError(409, "The selected session changed.") }
        guard let found else { throw APIError(0, "Could not reach your server. Check your connection.") }; address = found
    }
    static func probe(_ raw: String) async throws -> String {
        guard let base = normalize(raw), let url = URL(string: base + "/api") else { throw APIError(0, "Enter a valid server address.") }
        var request = URLRequest(url: url); request.timeoutInterval = 6
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode), let json = try? JSON.decode(data), !json["version"].text.isEmpty else { throw APIError(0, "That address did not respond as an Imadeo server.") }
        return json["version"].text
    }
    nonisolated static func normalize(_ value: String) -> String? { ServerAddress.normalize(value) }
    func updateProfile(_ profile: ServerProfile) {
        guard self.profile?.id == profile.id else { return }; self.profile = profile
        if !profile.candidates.contains(address) { address = profile.externalUrl ?? profile.internalUrl ?? "" }
    }
    func preferAddress(_ value: String, profileID: String) { if profile?.id == profileID && profile?.candidates.contains(value) == true { address = value } }
    func freshToken(force: Bool = false) async throws -> String {
        guard let saved = credentials else { throw APIError(401, "Please sign in again.") }
        if !force {
            let parts = saved.accessToken.split(separator: ".")
            if parts.count > 1 { var raw = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/"); raw += String(repeating: "=", count: (4 - raw.count % 4) % 4)
                if let data = Data(base64Encoded: raw), let json = try? JSON.decode(data), Double(json["exp"].text) ?? 0 > Date().timeIntervalSince1970 + 60 { return saved.accessToken }
            }
        }
        if let rotation { return try await rotation.value }
        let expected = generation
        var pending = saved; pending.requestId = pending.requestId ?? UUID().uuidString
        credentials = pending; try persist()
        let target = address
        let task = Task<String, Error> {
            let (data, response) = try await self.transport(target, "/auth/refresh", method: "POST", body: JSON.body(["refreshToken": .string(pending.refreshToken), "requestId": .string(pending.requestId!)]), token: nil)
            guard await self.isGeneration(expected) else { throw APIError(409, "The selected session changed.") }
            if response.statusCode == 401 { try await self.expire(expected); throw APIError(401, "Your session has expired. Please sign in again.") }
            try self.validate(data, response); let result = try JSON.decode(data)
            guard !result["accessToken"].text.isEmpty, !result["refreshToken"].text.isEmpty else { throw APIError(500, "Invalid refresh response.") }
            return try await self.commitRefresh(result, expected: expected)
        }
        rotation = task
        do { let value = try await task.value; if expected == generation { rotation = nil }; return value }
        catch { if expected == generation { rotation = nil }; throw error }
    }
    private func isGeneration(_ value: Int) -> Bool { value == generation }
    private func commitRefresh(_ value: JSON, expected: Int) throws -> String {
        guard generation == expected else { throw APIError(409, "The selected session changed.") }
        let next = NativeSession(accessToken: value["accessToken"].text, refreshToken: value["refreshToken"].text, serverId: profile?.id)
        // Preserve the pending request ID if a Keychain write fails after rotation.
        try storage.write("imadeo.session.v3", String(data: try JSONEncoder().encode(next), encoding: .utf8)!); credentials = next
        return next.accessToken
    }
    private func expire(_ expected: Int) throws {
        guard generation == expected else { return }; generation += 1; credentials = nil
        defer { NotificationCenter.default.post(name: .nativeSessionExpired, object: nil) }
        try storage.remove("imadeo.session.v3"); try storage.remove("imadeo.access"); try storage.remove("imadeo.refresh")
    }
    func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        let expected = generation; let token = credentials?.accessToken
        var pair: (Data, HTTPURLResponse)
        do { pair = try await transport(address, path, method: method, body: body, token: token) }
        catch { try Task.checkCancellation(); guard expected == generation else { throw APIError(409, "The selected session changed.") }; guard method == "GET" || method == "HEAD" else { throw error }; try await resolve(); guard expected == generation else { throw APIError(409, "The selected session changed.") }; pair = try await transport(address, path, method: method, body: body, token: token) }
        guard expected == generation else { throw APIError(409, "The selected session changed.") }
        if pair.1.statusCode == 401, token != nil { let renewed = credentials?.accessToken != token ? credentials!.accessToken : try await freshToken(force: true); pair = try await transport(address, path, method: method, body: body, token: renewed) }
        guard expected == generation else { throw APIError(409, "The selected session changed.") }
        try validate(pair.0, pair.1); return pair.0
    }
    func json(_ path: String, method: String = "GET", fields: [String: JSON]? = nil) async throws -> JSON { try JSON.decode(await request(path, method: method, body: fields.map(JSON.body))) }
    func url(_ path: String) throws -> URL { guard let url = URL(string: address + "/api" + path) else { throw APIError(0, "Invalid server address.") }; return url }
    private func transport(_ base: String, _ path: String, method: String, body: Data?, token: String?) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: base + "/api" + path), !base.isEmpty else { throw APIError(0, "Choose a server first.") }
        var request = URLRequest(url: url); request.httpMethod = method; request.httpBody = body; request.setValue("native", forHTTPHeaderField: "x-imadeo-client")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }; if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request); guard let http = response as? HTTPURLResponse else { throw APIError(0, "Invalid server response.") }; return (data, http)
    }
    nonisolated private func validate(_ data: Data, _ response: HTTPURLResponse) throws {
        guard (200..<300).contains(response.statusCode) else {
            let error = (try? JSON.decode(data)) ?? .null
            throw APIError(response.statusCode, error["message"].items.first?.text ?? (error["message"].text.isEmpty ? "Server answered \(response.statusCode)" : error["message"].text), code: error["code"].text)
        }
        if let result = try? JSON.decode(data) {
            let entries = result.items + result["results"].items
            let failed = entries.filter { $0["success"] == .bool(false) && $0["error"].text != "duplicate" }
            if !failed.isEmpty { throw APIError(409, "\(failed.count) items could not be changed. Check access and try again.") }
        }
    }
    func upload(_ file: URL, boundary: String) async throws -> JSON {
        let expected = generation; let token = try await freshToken()
        func perform(_ token: String) async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: try url("/assets/upload")); request.httpMethod = "POST"; request.timeoutInterval = 3600
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization"); request.setValue("native", forHTTPHeaderField: "x-imadeo-client")
            request.setValue("multipart/form-data; boundary=" + boundary, forHTTPHeaderField: "Content-Type")
            let (data, response) = try await session.upload(for: request, fromFile: file); return (data, response as! HTTPURLResponse)
        }
        var pair = try await perform(token); if pair.1.statusCode == 401 { pair = try await perform(freshToken(force: true)) }
        guard generation == expected else { throw APIError(409, "The selected session changed.") }
        try validate(pair.0, pair.1); return try JSON.decode(pair.0)
    }
}
