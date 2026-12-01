import Foundation
public enum JSON: Codable, Hashable, Sendable {
    case object([String: JSON]), array([JSON]), string(String), number(Double), bool(Bool), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .object(let v): try c.encode(v); case .array(let v): try c.encode(v); case .string(let v): try c.encode(v); case .number(let v): try c.encode(v); case .bool(let v): try c.encode(v); case .null: try c.encodeNil() }
    }
    public subscript(_ key: String) -> JSON { if case .object(let v) = self { return v[key] ?? .null }; return .null }
    public var text: String { switch self { case .string(let v): return v; case .number(let v): return v.rounded() == v ? String(format: "%.0f", v) : String(v); case .bool(let v): return String(v); default: return "" } }
    public var flag: Bool { if case .bool(let v) = self { return v }; return false }
    public var count: Int { Int(text) ?? 0 }
    public var items: [JSON] { if case .array(let v) = self { return v }; return [] }
    public var fields: [String: JSON] { if case .object(let v) = self { return v }; return [:] }
    public static func decode(_ data: Data) throws -> JSON { data.isEmpty ? .null : try JSONDecoder().decode(JSON.self, from: data) }
    public static func strings(_ values: [String]) -> JSON { .array(values.map(JSON.string)) }
    public static func body(_ values: [String: JSON]) -> Data { (try? JSONEncoder().encode(JSON.object(values))) ?? Data() }
}
public struct Item: Identifiable, Hashable, Sendable {
    public let value: JSON
    public init(_ value: JSON) { self.value = value }
    public var id: String { value["id"].text }
    public subscript(_ name: String) -> JSON { value[name] }
    public var title: String { ["name", "albumName", "originalFileName", "city", "email"].map { value[$0].text }.first(where: { !$0.isEmpty }) ?? id }
}
public struct ServerProfile: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var externalUrl: String?
    public var internalUrl: String?
    public var ssids: [String]
    public var version: String
    public var candidates: [String] { Array(NSOrderedSet(array: [externalUrl, internalUrl].compactMap { $0 }.filter { !$0.isEmpty })) as? [String] ?? [] }
    private enum CodingKeys: String, CodingKey { case id, name, externalUrl, internalUrl, ssids, version }
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id); name = try values.decode(String.self, forKey: .name)
        externalUrl = try values.decodeIfPresent(String.self, forKey: .externalUrl); internalUrl = try values.decodeIfPresent(String.self, forKey: .internalUrl)
        ssids = try values.decodeIfPresent([String].self, forKey: .ssids) ?? []; version = try values.decodeIfPresent(String.self, forKey: .version) ?? "unknown"
    }
    public init(id: String = UUID().uuidString, name: String, externalUrl: String?, internalUrl: String?, ssids: [String] = [], version: String = "") { self.id = id; self.name = name; self.externalUrl = externalUrl; self.internalUrl = internalUrl; self.ssids = ssids; self.version = version }
}
public struct NativeSession: Codable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var serverId: String?
    public var requestId: String?
    public var accountID: String {
        let parts = accessToken.split(separator: "."); guard parts.count > 1 else { return "" }
        var encoded = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded), let json = try? JSON.decode(data) else { return "" }
        return json["sub"].text
    }
}
public struct APIError: LocalizedError, Sendable {
    public let status: Int
    public let message: String
    public let code: String
    public var errorDescription: String? { message }
    public init(_ status: Int, _ message: String, code: String = "") { self.status = status; self.message = message; self.code = code }
}
public enum NativeStorageKey {
    public static let all = ["imadeo.biometricLogin", "imadeo.session.v3", "imadeo.access", "imadeo.refresh", "imadeo.server", "imadeo.servers.v2", "imadeo.server.active", "imadeo.uploaded", "imadeo.deviceId", "imadeo.autoplayVideos", "imadeo.appearance", "imadeo.cellular", "imadeo.mediaViewMode", "imadeo.autobackup.enabled", "imadeo.autobackup.lastRun"]
}
