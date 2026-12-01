import Foundation
public enum ServerAddress {
    public static func normalize(_ input: String) -> String? {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if !value.contains("://") { value = "https://" + value }
        while value.hasSuffix("/") { value.removeLast() }
        guard let parts = URLComponents(string: value), let host = parts.host?.lowercased(), let scheme = parts.scheme, ["http", "https"].contains(scheme), parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        return scheme == "https" || isLocal(host) ? value : nil
    }
    public static func isLocal(_ raw: String) -> Bool {
        let host = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if host == "localhost" || host.hasSuffix(".local") || host == "::1" { return true }
        if host.contains(":") { return host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe8") || host.hasPrefix("fe9") || host.hasPrefix("fea") || host.hasPrefix("feb") }
        let parts = host.split(separator: "."); let numbers = parts.compactMap { Int($0) }
        guard parts.count == 4, numbers.count == 4, numbers.allSatisfy({ (0...255).contains($0) }) else { return false }
        return numbers[0] == 10 || numbers[0] == 127 || (numbers[0] == 192 && numbers[1] == 168) || (numbers[0] == 172 && (16...31).contains(numbers[1])) || (numbers[0] == 169 && numbers[1] == 254)
    }
}
public protocol CredentialStorage: Sendable {
    func read(_ key: String) throws -> String?
    func write(_ key: String, _ value: String?) throws
    func remove(_ key: String) throws
}
