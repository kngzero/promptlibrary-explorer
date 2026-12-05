import XCTest
@testable import PromptLibraryExplorer

/// Curation stores post `CurationStoreEvents.didChange` after a write, and
/// observers (Spotlight, curation sync) read the store back synchronously. The
/// notice used to be posted with the store's lock still held, so the read
/// deadlocked the main thread (seen when adding a folder whose
/// .promptlibrary/curation.json carried tags). Each write runs on a background
/// thread here, so a regression fails on the timeout instead of hanging the run.
final class CurationStoreDeadlockTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suiteName = "deadlock-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func assertNoDeadlock(read: @escaping @Sendable () -> Void, write: @escaping @Sendable () -> Void, file: StaticString = #filePath, line: UInt = #line) {
        let observer = NotificationCenter.default.addObserver(forName: CurationStoreEvents.didChange, object: nil, queue: nil) { _ in read() }
        defer { NotificationCenter.default.removeObserver(observer) }
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            write()
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success, "a store write deadlocked its change observer", file: file, line: line)
    }

    func testTagWritesCanBeReadFromTheChangeNotice() {
        let tags = TagService(defaults: defaults)
        nonisolated(unsafe) let service = tags
        let tag = FileTag(name: "Hero", colorHex: "#EF4444")
        assertNoDeadlock(read: { _ = service.loadTags(); _ = service.loadAssignments() }) {
            service.saveTags([tag])
            service.assignTag(tag.id, toPath: "/tmp/a.png")
        }
        XCTAssertEqual(tags.loadTags().map(\.name), ["Hero"])
        XCTAssertEqual(tags.loadAssignments()["/tmp/a.png"], [tag.id])
    }

    func testFavoriteWritesCanBeReadFromTheChangeNotice() {
        let favorites = FavoritesService(defaults: defaults)
        nonisolated(unsafe) let service = favorites
        assertNoDeadlock(read: { _ = service.loadFavorites() }) {
            service.saveFavorites(["/tmp/a.png"])
        }
        XCTAssertEqual(favorites.loadFavorites(), ["/tmp/a.png"])
    }
}
