import Foundation
import SwiftData

// MARK: - Load outcome

/// How the app's `ModelContainer` was obtained.
enum ModelContainerLoadOutcome: Equatable {
    /// The on-disk store opened normally.
    case persistent
    /// The on-disk store could not be opened: it was moved aside and a new, empty store was created.
    case recreated
    /// No on-disk store could be opened: data lives in memory for this launch only.
    case inMemory
}

// MARK: - Factory

/// Builds the app's SwiftData container from the versioned schema without crashing
/// on a corrupt or incompatible store.
enum ModelContainerFactory {

    /// The schema every container is built from.
    static let schema = Schema(versionedSchema: SatStackSchemaV1.self)

    /// Creates the container for the app's default on-disk store.
    static func makeAppContainer() -> ModelContainer {
        make(configuration: ModelConfiguration(schema: schema)).container
    }

    /// Opens the store described by `configuration`, recovering when it cannot be opened:
    ///
    /// 1. Opens the on-disk store with `SatStackMigrationPlan`.
    /// 2. On failure, moves the store files aside (kept for inspection, not deleted)
    ///    and tries once more with a new, empty store.
    /// 3. If that fails too, falls back to an in-memory store so the app still starts.
    static func make(configuration: ModelConfiguration) -> (container: ModelContainer, outcome: ModelContainerLoadOutcome) {
        let storeURL = configuration.url
        do {
            return try load(
                openPersistent: {
                    try ModelContainer(
                        for: schema,
                        migrationPlan: SatStackMigrationPlan.self,
                        configurations: configuration
                    )
                },
                moveStoreAside: { try moveStoreAside(at: storeURL) },
                openInMemory: {
                    try ModelContainer(
                        for: schema,
                        migrationPlan: SatStackMigrationPlan.self,
                        configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                    )
                }
            )
        } catch {
            // An in-memory store does not read any file, so it can only fail when the
            // schema itself is invalid: a programming error that no store state can cause.
            fatalError("Failed to create an in-memory ModelContainer, the schema is invalid: \(error)")
        }
    }

    /// The recovery sequence, independent of SwiftData so it can be unit tested.
    ///
    /// - Throws: Only the error of `openInMemory`, when every other option already failed.
    static func load<Container>(
        openPersistent: () throws -> Container,
        moveStoreAside: () throws -> Void,
        openInMemory: () throws -> Container
    ) throws -> (container: Container, outcome: ModelContainerLoadOutcome) {
        do {
            return (try openPersistent(), .persistent)
        } catch {
            Log.print.error("[Storage] Could not open the SwiftData store: \(String(describing: error))")
        }

        do {
            try moveStoreAside()
            Log.print.warning("[Storage] Moved the unreadable SwiftData store aside, creating a new one.")
            do {
                return (try openPersistent(), .recreated)
            } catch {
                Log.print.error("[Storage] Could not create a new SwiftData store: \(String(describing: error))")
            }
        } catch {
            Log.print.error("[Storage] Could not move the unreadable SwiftData store aside: \(String(describing: error))")
        }

        Log.print.warning("[Storage] Using an in-memory SwiftData store: changes will not be kept after this launch.")
        return (try openInMemory(), .inMemory)
    }

    /// Renames the SQLite store at `storeURL` and its `-wal` / `-shm` side files to
    /// `<name>.broken-<timestamp>…` in the same folder, so a new store can be created
    /// while the old data stays available for inspection.
    ///
    /// - Returns: The new locations of the files that were moved.
    @discardableResult
    static func moveStoreAside(
        at storeURL: URL,
        fileManager: FileManager = .default,
        now: Date = .now
    ) throws -> [URL] {
        let folder = storeURL.deletingLastPathComponent()
        let brokenName = "\(storeURL.lastPathComponent).broken-\(Int(now.timeIntervalSince1970))"
        var moved: [URL] = []

        for suffix in ["", "-wal", "-shm"] {
            let source = folder.appendingPathComponent(storeURL.lastPathComponent + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            let destination = folder.appendingPathComponent(brokenName + suffix)
            try fileManager.moveItem(at: source, to: destination)
            moved.append(destination)
        }
        return moved
    }
}
