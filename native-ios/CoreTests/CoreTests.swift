import XCTest
@testable import ImadeoCore
final class CoreTests: XCTestCase {
    func testPublicHTTPIsRejectedWhilePrivateAddressesRemainSupported() {
        for value in ["http://example.com", "http://fc.example.com", "http://192.168.example.com", "http://172.32.0.1", "http://10.999.0.1", "https://name:password@example.com"] { XCTAssertNil(ServerAddress.normalize(value), value) }
        for value in ["http://192.168.0.16:1111", "http://10.0.0.1", "http://172.16.0.1", "http://home.local", "http://[fd00::1]", "https://photos.example.com"] { XCTAssertNotNil(ServerAddress.normalize(value), value) }
        XCTAssertEqual(ServerAddress.normalize("photos.example.com/"), "https://photos.example.com")
    }
    func testLargeQuotaAndNestedMetadataRoundTripWithoutLosingStringPrecision() throws {
        let json = try JSON.decode(Data("{\"quotaUsageInBytes\":\"9223372036854775807\",\"items\":[{\"id\":\"a\",\"isFavorite\":true}],\"pagination\":{\"total\":22680}}".utf8))
        XCTAssertEqual(json["quotaUsageInBytes"].text, "9223372036854775807")
        XCTAssertEqual(json["pagination"]["total"].count, 22680)
        XCTAssertTrue(json["items"].items[0]["isFavorite"].flag)
        XCTAssertEqual(try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(json)), json)
    }
    func testSessionCacheIdentityIsDecodedWithoutAuthenticatingLocally() {
        let payload = Data("{\"sub\":\"account-a\"}".utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(NativeSession(accessToken: "header.\(payload).signature", refreshToken: "r", serverId: "nas").accountID, "account-a")
        XCTAssertEqual(NativeSession(accessToken: "invalid", refreshToken: "r", serverId: "nas").accountID, "")
    }
}
final class BackupPolicyTests: XCTestCase {
    func testOfflineNeverSendsAndCellularRespectsIndependentPolicies() {
        XCTAssertFalse(BackupPolicy.allows(connected: false, cellular: false, video: false, photosOnCellular: true, videosOnCellular: true))
        XCTAssertTrue(BackupPolicy.allows(connected: true, cellular: false, video: true, photosOnCellular: false, videosOnCellular: false))
        XCTAssertTrue(BackupPolicy.allows(connected: true, cellular: true, video: false, photosOnCellular: true, videosOnCellular: false))
        XCTAssertFalse(BackupPolicy.allows(connected: true, cellular: true, video: true, photosOnCellular: true, videosOnCellular: false))
    }
}
