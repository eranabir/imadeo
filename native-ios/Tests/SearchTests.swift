import XCTest
@testable import Imadeo

private actor SearchFixture {
    var descriptionFails = false
    func failDescriptions() { descriptionFails = true }
    func load(_ source: AppSearch.Source, _ text: String, _ excluded: Set<String>, _ page: Int) async throws -> JSON {
        if source == .descriptions, descriptionFails { throw APIError(503, "Description search unavailable") }
        if source == .files, text == "old" { try await Task.sleep(for: .milliseconds(100)) }
        switch source {
        case .files:
            let items = page == 1 ? [item("common", text + " photo"), item("filename", text + " video")] : [item("common", text + " photo"), item("later", text + " later")]
            return .object(["items": .array(items), "pagination": .object(["total": .number(3)])])
        case .descriptions: return .object(["items": .array([item("common", text + " photo"), item("semantic", text + " description")])])
        case .folders: return .array([
            .object(["id": .string("parent"), "name": .string("Unmatched parent"), "children": .array([item("nested", "Shared family")])]),
            .object(["id": .string("locked"), "name": .string("Shared locked"), "isLocked": .bool(true), "children": .array([item("secret", "Shared secret")])])
        ])
        case .albums: return .array([item("album", "Shared album"), .object(["id": .string("deleted"), "name": .string("Shared deleted"), "deletedAt": .string("2026-01-01")])])
        case .subjects: return .array([item("person", "Shared person"), .object(["id": .string("hidden"), "name": .string("Shared hidden"), "isHidden": .bool(true)])])
        case .places: return .array([.object(["city": .string("Shared city"), "country": .string("Country")])])
        case .devices: return .array([item("device", "Shared phone")])
        case .phone: return .array([item("local", text + ".jpg")])
        }
    }
    private func item(_ id: String, _ name: String) -> JSON { .object(["id": .string(id), "name": .string(name)]) }
}

@MainActor final class SearchTests: XCTestCase {
    private func model(_ fixture: SearchFixture) -> AppSearch {
        AppSearch { source, text, excluded, page in try await fixture.load(source, text, excluded, page) }
    }
    func testOneQueryFindsEveryKindDeduplicatesPhotosAndPagesFilenames() async {
        let search = model(SearchFixture())
        await search.search("Shared", delay: .zero)
        XCTAssertEqual(Set(search.hits.map(\.kind)), Set(SearchHit.Kind.allCases))
        XCTAssertTrue(search.hits.contains { $0.item.id == "nested" })
        XCTAssertFalse(search.hits.contains { ["locked", "secret", "hidden", "deleted"].contains($0.item.id) })
        XCTAssertEqual(search.media.map(\.id), ["common", "filename", "semantic"])
        XCTAssertTrue(search.canLoadMore)
        await search.loadMore()
        XCTAssertEqual(search.media.map(\.id), ["common", "filename", "later", "semantic"])
        XCTAssertFalse(search.canLoadMore)
    }
    func testDescriptionFailureDoesNotHideOtherResultsAndClearingRemovesEverything() async {
        let fixture = SearchFixture(); await fixture.failDescriptions()
        let search = model(fixture)
        await search.search("Shared", delay: .zero)
        XCTAssertEqual(search.unavailable, [.descriptions])
        XCTAssertFalse(search.hits.isEmpty); XCTAssertEqual(search.media.count, 2)
        await search.search("  ", delay: .zero)
        XCTAssertTrue(search.hits.isEmpty); XCTAssertTrue(search.media.isEmpty); XCTAssertTrue(search.unavailable.isEmpty)
        XCTAssertFalse(search.loading)
    }
    func testLateResponsesCannotOverwriteANewerQuery() async throws {
        let search = model(SearchFixture())
        let old = Task { await search.search("old", delay: .zero) }
        try await Task.sleep(for: .milliseconds(10))
        await search.search("new", delay: .zero)
        await old.value
        XCTAssertTrue(search.media.allSatisfy { $0.title.hasPrefix("new") })
        XCTAssertEqual(search.hits.first { $0.kind == .phone }?.title, "new.jpg")
        XCTAssertFalse(search.loading)
    }
}
