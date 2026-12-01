import XCTest
import UIKit
@testable import Imadeo
@MainActor final class FilmstripTests: XCTestCase {
    private func strip() -> PhotoFilmstrip {
        let strip = PhotoFilmstrip(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
        strip.update(count: 200, selection: 10); strip.layoutIfNeeded(); strip.collection.layoutIfNeeded()
        return strip
    }
    func testParentLayoutDoesNotRecenterUsersScrollPosition() {
        let strip = strip()
        strip.collection.setContentOffset(CGPoint(x: 1600, y: -6), animated: false)
        strip.setNeedsLayout(); strip.layoutIfNeeded()
        strip.update(count: 200, selection: 10)
        XCTAssertEqual(strip.collection.contentOffset.x, 1600, accuracy: 0.5)
    }
    func testSelectionDoesNotChangeSlotGeometryOrReloadVisibleThumbnails() {
        let strip = strip()
        var requests: [Int: Int] = [:]
        strip.requestImage = { index, _ in requests[index, default: 0] += 1; return nil }
        strip.collection.reloadData(); strip.collection.layoutIfNeeded()
        let beforeSize = strip.collection.contentSize
        let beforeSlot = strip.collection.layoutAttributesForItem(at: IndexPath(item: 10, section: 0))!.frame
        let beforeRequests = requests
        strip.update(count: 200, selection: 11); strip.collection.layoutIfNeeded()
        let afterSlot = strip.collection.layoutAttributesForItem(at: IndexPath(item: 10, section: 0))!.frame
        XCTAssertEqual(beforeSize, strip.collection.contentSize)
        XCTAssertEqual(beforeSlot, afterSlot)
        for index in beforeRequests.keys { XCTAssertEqual(requests[index], beforeRequests[index], "Existing thumbnails must not be requested again") }
    }
}
