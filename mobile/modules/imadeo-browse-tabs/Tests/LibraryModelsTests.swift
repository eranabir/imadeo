import XCTest
@testable import ImadeoNativeLibrary
final class LibraryModelsTests: XCTestCase {
    func testBackupHoldIsVisibleInsteadOfClaimingSuccess() {
        let result = LibraryBackupResult(sent: [], failed: 0, held: 1, messages: [])
        XCTAssertTrue(result.summary.contains("Wi-Fi"))
        XCTAssertFalse(result.summary.contains("backed up"))
    }
    func testFailureKeepsServerReason() {
        XCTAssertEqual(LibraryBackupResult(sent: [], failed: 1, held: 0, messages: ["Could not reach your server."]).summary, "Could not reach your server.")
    }
    func testSelectionSurvivesOnlyExistingAssets() {
        let selection = LibrarySelection.toggling("b", in: ["a"])
        XCTAssertEqual(selection, ["a", "b"])
        XCTAssertEqual(LibrarySelection.surviving(selection, available: ["b", "c"]), ["b"])
        XCTAssertEqual(LibrarySelection.toggling("b", in: selection), ["a"])
    }
}
