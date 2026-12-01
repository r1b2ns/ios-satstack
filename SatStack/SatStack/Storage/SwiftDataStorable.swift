import Foundation
import SwiftData

/// `PersistentStorable` implementation backed by SwiftData.
///
/// Uses `@ModelActor` to ensure all `ModelContext` operations run
/// on a dedicated serial executor, making it safe to call from any
/// concurrency context.
///
/// The read and delete requirements are `nonisolated`: their `T.Type` argument is not
/// `Sendable`, so it never enters the actor. Only the type name (`String`) and stored
/// payloads (`Data`) cross the boundary, and decoding happens outside the actor.
@ModelActor
final actor SwiftDataStorable: PersistentStorable {

    // MARK: - Helpers

    /// A stored payload and its identifier, handed out of the actor for decoding.
    private struct StoredPayload: Sendable {
        let identifier: String
        let payload: Data
    }

    /// Returns the type name string used to partition items in the store.
    private nonisolated func typeName<T>(for type: T.Type) -> String {
        String(describing: type)
    }

    /// Builds a `FetchDescriptor` that matches items by `typeName` and optionally `identifier`.
    private func descriptor(
        typeName name: String,
        identifier: String? = nil
    ) -> FetchDescriptor<PersistedItem> {
        if let identifier {
            let predicate = #Predicate<PersistedItem> {
                $0.typeName == name && $0.identifier == identifier
            }
            return FetchDescriptor(predicate: predicate)
        } else {
            let predicate = #Predicate<PersistedItem> {
                $0.typeName == name
            }
            return FetchDescriptor(predicate: predicate)
        }
    }

    // MARK: - Create / Update

    func save<T: Codable>(_ item: T, id: String) throws {
        let name = typeName(for: T.self)

        guard let payload = try? JSONEncoder().encode(item) else {
            throw PersistentStorableError.encodingFailed
        }

        let fetchDescriptor = descriptor(typeName: name, identifier: id)

        if let existing = try modelContext.fetch(fetchDescriptor).first {
            existing.payload = payload
            existing.updatedAt = .now
        } else {
            let newItem = PersistedItem(
                typeName: name,
                identifier: id,
                payload: payload
            )
            modelContext.insert(newItem)
        }

        try modelContext.save()
    }

    // MARK: - Read

    nonisolated func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T? {
        guard let payload = try await payload(typeName: typeName(for: type), identifier: id) else {
            return nil
        }

        guard let decoded = try? JSONDecoder().decode(T.self, from: payload) else {
            throw PersistentStorableError.decodingFailed
        }

        return decoded
    }

    nonisolated func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T] {
        let items = try await payloads(typeName: typeName(for: type))

        return items.compactMap { item in
            do {
                return try JSONDecoder().decode(T.self, from: item.payload)
            } catch {
                Log.print.warning("⚠️ Failed to decode PersistedItem (\(item.identifier)): \(error.localizedDescription)")
                return nil
            }
        }
    }

    // MARK: - Delete

    nonisolated func delete<T: Codable>(_ type: T.Type, id: String) async throws {
        try await deleteItem(typeName: typeName(for: type), identifier: id)
    }

    nonisolated func deleteAll<T: Codable>(_ type: T.Type) async throws {
        try await deleteItems(typeName: typeName(for: type))
    }

    // MARK: - Actor-isolated storage access

    private func payload(typeName name: String, identifier: String) throws -> Data? {
        try modelContext.fetch(descriptor(typeName: name, identifier: identifier)).first?.payload
    }

    private func payloads(typeName name: String) throws -> [StoredPayload] {
        try modelContext.fetch(descriptor(typeName: name)).map {
            StoredPayload(identifier: $0.identifier, payload: $0.payload)
        }
    }

    private func deleteItem(typeName name: String, identifier: String) throws {
        if let item = try modelContext.fetch(descriptor(typeName: name, identifier: identifier)).first {
            modelContext.delete(item)
            try modelContext.save()
        }
    }

    private func deleteItems(typeName name: String) throws {
        let items = try modelContext.fetch(descriptor(typeName: name))
        for item in items {
            modelContext.delete(item)
        }

        try modelContext.save()
    }
}

// MARK: - Shared Instance

extension SwiftDataStorable {

    /// Shared instance for production use, backed by the app's on-disk store.
    ///
    /// Created on first use, which is `SatStackApp.init` (it hands the same container to
    /// SwiftUI). It always exists: `ModelContainerFactory.makeAppContainer()` recovers
    /// from a store that cannot be opened and, as a last resort, falls back to memory.
    static let shared = SwiftDataStorable(modelContainer: ModelContainerFactory.makeAppContainer())
}
