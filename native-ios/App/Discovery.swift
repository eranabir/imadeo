import Foundation
import CoreLocation
import NetworkExtension

@MainActor final class ServerDiscovery: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published var found: [String] = []
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    func start() { browser.delegate = self; browser.searchForServices(ofType: "_imadeo._tcp.", inDomain: "local.") }
    func stop() { browser.stop(); services.forEach { $0.stop() }; services = [] }
    nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) { Task { @MainActor in self.services.append(service); service.delegate = self; service.resolve(withTimeout: 5) } }
    nonisolated func netServiceDidResolveAddress(_ service: NetService) { Task { @MainActor in
        guard let host = service.hostName else { return }; let address = "http://\(host):\(service.port)"
        if !self.found.contains(address) { self.found.append(address) }
    } }
}
@MainActor final class WiFiReader: NSObject, CLLocationManagerDelegate {
    static let shared = WiFiReader()
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<Void, Never>?
    override init() { super.init(); manager.delegate = self }
    func current(request: Bool) async throws -> String? {
        if manager.authorizationStatus == .notDetermined && request { await withCheckedContinuation { waiting = $0; manager.requestWhenInUseAuthorization() } }
        guard manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse else { return nil }
        return await withCheckedContinuation { continuation in NEHotspotNetwork.fetchCurrent { continuation.resume(returning: $0?.ssid) } }
    }
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { Task { @MainActor in if manager.authorizationStatus != .notDetermined { self.waiting?.resume(); self.waiting = nil } } }
}
