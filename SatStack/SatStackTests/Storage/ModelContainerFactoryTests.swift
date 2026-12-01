import SwiftData
import XCTest
@testable import SatStack

/// Covers the recovery sequence used when the SwiftData store cannot be opened at launch.
final class ModelContainerFactoryTests: XCTestCase {

    // MARK: - Doubles

    private struct OpenError: Error {}

    /// Records how often each step of `ModelContainerFactory.load` ran.
    private final class Steps {
        var persistentAttempts = 0
        var moveAttempts = 0
        var inMemoryAttempts = 0
    }

    // MARK: - Temporary folder

    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ModelContainerFactoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        folder = nil
        try super.tearDownWithError()
    }

    // MARK: - load

    func test_load_usesPersistentStore_whenItOpens() throws {
        let steps = Steps()

        let result = try ModelContainerFactory.load(
            openPersistent: { steps.persistentAttempts += 1; return "disk" },
            moveStoreAside: { steps.moveAttempts += 1 },
            openInMemory: { steps.inMemoryAttempts += 1; return "memory" }
        )

        XCTAssertEqual(result.container, "disk")
        XCTAssertEqual(result.outcome, .persistent)
        XCTAssertEqual(steps.persistentAttempts, 1)
        XCTAssertEqual(steps.moveAttempts, 0)
        XCTAssertEqual(steps.inMemoryAttempts, 0)
    }

    func test_load_movesStoreAsideAndRetriesOnce_whenStoreFailsToOpen() throws {
        let steps = Steps()

        let result = try ModelContainerFactory.load(
            openPersistent: {
                steps.persistentAttempts += 1
                if steps.persistentAttempts == 1 { throw OpenError() }
                return "new disk"
            },
            moveStoreAside: { steps.moveAttempts += 1 },
            openInMemory: { steps.inMemoryAttempts += 1; return "memory" }
        )

        XCTAssertEqual(result.container, "new disk")
        XCTAssertEqual(result.outcome, .recreated)
        XCTAssertEqual(steps.persistentAttempts, 2)
        XCTAssertEqual(steps.moveAttempts, 1)
        XCTAssertEqual(steps.inMemoryAttempts, 0)
    }

    func test_load_fallsBackToInMemory_whenRetryAlsoFails() throws {
        let steps = Steps()

        let result = try ModelContainerFactory.load(
            openPersistent: { () throws -> String in steps.persistentAttempts += 1; throw OpenError() },
            moveStoreAside: { steps.moveAttempts += 1 },
            openInMemory: { steps.inMemoryAttempts += 1; return "memory" }
        )

        XCTAssertEqual(result.container, "memory")
        XCTAssertEqual(result.outcome, .inMemory)
        XCTAssertEqual(steps.persistentAttempts, 2, "The persistent store must be retried exactly once")
        XCTAssertEqual(steps.moveAttempts, 1)
        XCTAssertEqual(steps.inMemoryAttempts, 1)
    }

    func test_load_fallsBackToInMemory_withoutRetry_whenStoreCannotBeMovedAside() throws {
        let steps = Steps()

        let result = try ModelContainerFactory.load(
            openPersistent: { () throws -> String in steps.persistentAttempts += 1; throw OpenError() },
            moveStoreAside: { steps.moveAttempts += 1; throw OpenError() },
            openInMemory: { steps.inMemoryAttempts += 1; return "memory" }
        )

        XCTAssertEqual(result.outcome, .inMemory)
        XCTAssertEqual(steps.persistentAttempts, 1)
        XCTAssertEqual(steps.inMemoryAttempts, 1)
    }

    // MARK: - moveStoreAside

    func test_moveStoreAside_renamesStoreAndSideFiles() throws {
        let storeURL = folder.appendingPathComponent("default.store")
        for suffix in ["", "-wal", "-shm"] {
            try Data("content\(suffix)".utf8).write(to: folder.appendingPathComponent("default.store\(suffix)"))
        }
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let moved = try ModelContainerFactory.moveStoreAside(at: storeURL, now: now)

        XCTAssertEqual(moved.map(\.lastPathComponent), [
            "default.store.broken-1700000000",
            "default.store.broken-1700000000-wal",
            "default.store.broken-1700000000-shm",
        ])
        for suffix in ["", "-wal", "-shm"] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: storeURL.path + suffix))
            let kept = try Data(contentsOf: folder.appendingPathComponent("default.store.broken-1700000000\(suffix)"))
            XCTAssertEqual(String(decoding: kept, as: UTF8.self), "content\(suffix)")
        }
    }

    func test_moveStoreAside_movesNothing_whenNoStoreExists() throws {
        let moved = try ModelContainerFactory.moveStoreAside(at: folder.appendingPathComponent("default.store"))

        XCTAssertTrue(moved.isEmpty)
    }

    // MARK: - SwiftData integration

    @MainActor
    func test_make_opensExistingUnversionedStore_andKeepsItsData() throws {
        let storeURL = folder.appendingPathComponent("existing.store")
        // A store written the way builds before the versioned schema created it.
        do {
            let legacy = try ModelContainer(for: PersistedItem.self, configurations: ModelConfiguration(url: storeURL))
            legacy.mainContext.insert(PersistedItem(typeName: "Stub", identifier: "kept", payload: Data("{}".utf8)))
            try legacy.mainContext.save()
        }

        let result = ModelContainerFactory.make(
            configuration: ModelConfiguration(schema: ModelContainerFactory.schema, url: storeURL)
        )

        XCTAssertEqual(result.outcome, .persistent)
        let items = try result.container.mainContext.fetch(FetchDescriptor<PersistedItem>())
        XCTAssertEqual(items.map(\.identifier), ["kept"])
    }

    @MainActor
    func test_make_recreatesStore_whenStoreFileIsCorrupt() throws {
        let storeURL = folder.appendingPathComponent("corrupt.store")
        try Data("this is not a SQLite database".utf8).write(to: storeURL)

        let result = ModelContainerFactory.make(
            configuration: ModelConfiguration(schema: ModelContainerFactory.schema, url: storeURL)
        )

        XCTAssertEqual(result.outcome, .recreated)
        let brokenStores = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { $0.hasPrefix("corrupt.store.broken-") && !$0.hasSuffix("-wal") && !$0.hasSuffix("-shm") }
        XCTAssertEqual(brokenStores.count, 1, "The corrupt store must be kept aside, not deleted")
        // The new store is usable.
        result.container.mainContext.insert(PersistedItem(typeName: "Stub", identifier: "new", payload: Data("{}".utf8)))
        XCTAssertNoThrow(try result.container.mainContext.save())
    }
}
