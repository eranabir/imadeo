#if canImport(UIKit)
import Foundation
import Network
import Darwin

/** Serves one temporary movie on Wi-Fi, behind an unguessable path, for its player's lifetime. */
final class NativeAirPlayFileServer {
    let url: URL
    private let listener: NWListener
    private let queue: DispatchQueue
    private let file: URL
    private let route: String
    private let size: Int64
    private init(file: URL, host: String, listener: NWListener, port: NWEndpoint.Port, queue: DispatchQueue) throws {
        self.file = file; self.listener = listener; self.queue = queue
        route = "/" + UUID().uuidString + ".mp4"
        size = (try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0, let url = URL(string: "http://\(host):\(port.rawValue)\(route)") else { throw CocoaError(.fileReadUnknown) }
        self.url = url
#if DEBUG
        print("IMADEO_AIRPLAY_SERVER ready")
#endif
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { connection.cancel(); return }
            self.accept(connection)
        }
    }
    deinit { listener.cancel()
#if DEBUG
        print("IMADEO_AIRPLAY_SERVER stopped")
#endif
    }
    static func start(file: URL, host testHost: String? = nil) async throws -> NativeAirPlayFileServer? {
        guard let host = testHost ?? wifiAddress() else { return nil }
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: .any)
        parameters.prohibitedInterfaceTypes = [.cellular]
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { $0.cancel() }
        let queue = DispatchQueue(label: "app.imadeo.airplay-file")
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                var finished = false
                listener.stateUpdateHandler = { state in
                    guard !finished else { return }
                    switch state {
                    case .ready:
                        finished = true; listener.stateUpdateHandler = nil
                        do {
                            guard let port = listener.port else { throw CocoaError(.fileReadUnknown) }
                            continuation.resume(returning: try NativeAirPlayFileServer(file: file, host: host, listener: listener, port: port, queue: queue))
                        } catch { listener.cancel(); continuation.resume(throwing: error) }
                    case .failed(let error): finished = true; listener.stateUpdateHandler = nil; listener.cancel(); continuation.resume(throwing: error)
                    case .cancelled: finished = true; listener.stateUpdateHandler = nil; continuation.resume(throwing: CancellationError())
                    default: break
                    }
                }
                listener.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 10) {
                    guard !finished else { return }; finished = true
                    listener.stateUpdateHandler = nil; listener.cancel()
                    continuation.resume(throwing: URLError(.cannotConnectToHost))
                }
            }
        } onCancel: { listener.cancel() }
    }
    private static func wifiAddress() -> String? {
        var addresses: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addresses) == 0 else { return nil }
        defer { freeifaddrs(addresses) }
        var cursor = addresses
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            guard String(cString: entry.pointee.ifa_name) == "en0", let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 { return String(cString: buffer) }
        }
        return nil
    }
    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        let timeout = DispatchWorkItem { connection.cancel() }
        queue.asyncAfter(deadline: .now() + 10, execute: timeout)
        readRequest(connection, data: Data(), timeout: timeout)
    }
    private func readRequest(_ connection: NWConnection, data: Data, timeout: DispatchWorkItem) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] bytes, _, complete, error in
            guard let self else { connection.cancel(); return }
            var request = data; request.append(bytes ?? Data())
            guard request.count <= 8192, error == nil else { connection.cancel(); return }
            if let text = String(data: request, encoding: .utf8), text.contains("\r\n\r\n") {
                timeout.cancel(); self.respond(connection, request: text)
            } else if !complete { self.readRequest(connection, data: request, timeout: timeout) }
            else { connection.cancel() }
        }
    }
    private func respond(_ connection: NWConnection, request: String) {
        let lines = request.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2, String(first[1]) == route else { sendError(connection, status: "404 Not Found"); return }
        let method = String(first[0])
#if DEBUG
        print("IMADEO_AIRPLAY_SERVER request peer=\(connection.endpoint) method=\(method)")
#endif
        guard method == "GET" || method == "HEAD" else { sendError(connection, status: "405 Method Not Allowed"); return }
        let rawRange = lines.dropFirst().first { $0.lowercased().hasPrefix("range:") }.map { String($0.dropFirst(6)).trimmingCharacters(in: .whitespaces) }
        guard let range = Self.byteRange(rawRange, size: size) else { sendError(connection, status: "416 Range Not Satisfiable", extra: "Content-Range: bytes */\(size)\r\n"); return }
        var header = "HTTP/1.1 \(rawRange == nil ? "200 OK" : "206 Partial Content")\r\nContent-Type: video/mp4\r\nAccept-Ranges: bytes\r\nContent-Length: \(range.count)\r\nCache-Control: no-store\r\nConnection: close\r\n"
        if rawRange != nil { header += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(size)\r\n" }
        header += "\r\n"
        connection.send(content: Data(header.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil, method == "GET", let self else { connection.cancel(); return }
            do {
                let handle = try FileHandle(forReadingFrom: self.file)
                try handle.seek(toOffset: UInt64(range.lowerBound))
                self.sendBody(connection, handle: handle, remaining: Int64(range.count))
            } catch { connection.cancel() }
        })
    }
    static func byteRange(_ raw: String?, size: Int64) -> Range<Int64>? {
        guard size > 0 else { return nil }
        guard let raw else { return 0..<size }
        guard raw.hasPrefix("bytes="), !raw.contains(",") else { return nil }
        let parts = raw.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            guard let suffix = Int64(parts[1]), suffix > 0 else { return nil }
            return max(0, size - suffix)..<size
        }
        guard let start = Int64(parts[0]), start >= 0, start < size else { return nil }
        let end: Int64
        if parts[1].isEmpty { end = size - 1 }
        else { guard let value = Int64(parts[1]), value >= start else { return nil }; end = min(value, size - 1) }
        return start..<(end + 1)
    }
    private func sendBody(_ connection: NWConnection, handle: FileHandle, remaining: Int64) {
        guard remaining > 0 else { try? handle.close(); connection.cancel(); return }
        do {
            guard let data = try handle.read(upToCount: Int(min(remaining, 64 * 1024))), !data.isEmpty else { try? handle.close(); connection.cancel(); return }
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard error == nil, let self else { try? handle.close(); connection.cancel(); return }
                self.sendBody(connection, handle: handle, remaining: remaining - Int64(data.count))
            })
        } catch { try? handle.close(); connection.cancel() }
    }
    private func sendError(_ connection: NWConnection, status: String, extra: String = "") {
        connection.send(content: Data("HTTP/1.1 \(status)\r\n\(extra)Content-Length: 0\r\nConnection: close\r\n\r\n".utf8), completion: .contentProcessed { _ in connection.cancel() })
    }
}
#endif
