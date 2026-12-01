import Foundation

public enum LibrarySort: String, CaseIterable, Sendable {
    case date, name, type
    public var title: String { rawValue.capitalized }
}

public struct LibraryBackupResult: Sendable {
    public let sent: Set<String>
    public let failed: Int
    public let held: Int
    public let messages: [String]
    public init(sent: Set<String>, failed: Int, held: Int, messages: [String]) {
        self.sent = sent; self.failed = failed; self.held = held; self.messages = messages
    }
    public var summary: String {
        if failed > 0 { return messages.first ?? "\(failed) items could not be backed up. They remain on this phone." }
        if held > 0 { return "\(held) items are waiting for an allowed network. Connect to Wi-Fi or check your mobile-data backup settings." }
        return sent.isEmpty ? "No new items were sent." : "\(sent.count) items backed up."
    }
}

/** Kept separate from any framework adapter so the UIKit client can stand alone. */
public enum LibrarySelection {
    public static func toggling(_ id: String, in selection: Set<String>) -> Set<String> {
        var result = selection
        if !result.insert(id).inserted { result.remove(id) }
        return result
    }
    public static func surviving(_ selection: Set<String>, available: Set<String>) -> Set<String> {
        selection.intersection(available)
    }
}
