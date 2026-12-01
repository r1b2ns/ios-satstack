import Combine
import Foundation
import XCTest
@testable import SatStack

// MARK: - Isolated UserDefaults

extension XCTestCase {

    /// A UserDefaults suite of this test only, removed when it ends, so view models never
    /// read or write the test host's standard defaults.
    ///
    /// - Parameter installKeychainChecked: Whether `WalletsViewModel`'s post-install Keychain
    ///   cleanup already ran. `false` makes the view model's first load a first launch
    ///   after install.
    func makeIsolatedDefaults(installKeychainChecked: Bool = true) throws -> UserDefaults {
        let suite = "SatStackTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        if installKeychainChecked {
            defaults.set(true, forKey: WalletsViewModel.installKeychainCheckKey)
        }
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }
}

/// `DeviceOwnerAuthenticating` stub returning a fixed result and recording each prompt.
final class StubDeviceOwnerAuthenticator: DeviceOwnerAuthenticating {

    var result: DeviceOwnerAuthenticationResult

    /// The reason passed to every `authenticate(reason:)` call, in order.
    private(set) var reasons: [String] = []

    init(result: DeviceOwnerAuthenticationResult = .authenticated) {
        self.result = result
    }

    func authenticate(reason: String) async -> DeviceOwnerAuthenticationResult {
        reasons.append(reason)
        return result
    }
}

/// `WalletSyncManagerProtocol` stub that never syncs; `send(_:)` publishes an event.
final class StubWalletSyncManager: WalletSyncManagerProtocol {

    private let subject = PassthroughSubject<WalletSyncEvent, Never>()

    var syncEvents: AnyPublisher<WalletSyncEvent, Never> { subject.eraseToAnyPublisher() }

    /// Publishes `event` as if a sync produced it.
    func send(_ event: WalletSyncEvent) {
        subject.send(event)
    }

    func syncAllWallets(_ wallets: [Wallet]) async {}
    func syncNewWallet(_ wallet: Wallet) {}
    func syncSelectedWallet(_ wallet: Wallet) async {}
    func fullScanAllWallets(_ wallets: [Wallet]) async {}
    func fullScanSelectedWallet(_ wallet: Wallet) async {}
    func cancelSync(for walletId: UUID) {}
    func reloadServices() {}
}

/// In-memory `SecretStorable` with injectable failures.
final class InMemorySecretStorage: SecretStorable {

    /// Stored secrets by key.
    var values: [String: String] = [:]

    /// Thrown by every `set` call when non-nil.
    var writeError: Error?

    /// Thrown by every `string(forKey:)` call when non-nil.
    var readError: Error?

    /// When non-nil, reads return this value instead of the stored one
    /// (a Keychain that does not hold what was written).
    var readOverride: String?

    func string(forKey key: String) throws -> String? {
        if let readError { throw readError }
        return readOverride ?? values[key]
    }

    func set(_ value: String, forKey key: String) throws {
        if let writeError { throw writeError }
        values[key] = value
    }

    func removeObject(forKey key: String) throws {
        values[key] = nil
    }

    func keys(withPrefix prefix: String) throws -> [String] {
        if let readError { throw readError }
        return values.keys.filter { $0.hasPrefix(prefix) }.sorted()
    }
}

/// In-memory `PersistentStorable` keyed by type name and id.
final class InMemoryPersistentStorage: PersistentStorable {

    /// Thrown by every `save` call when non-nil.
    var saveError: Error?

    /// Thrown by every `delete` call when non-nil.
    var deleteError: Error?

    private var items: [String: Data] = [:]
    private let lock = NSLock()
    private var fetchAllCalls = 0

    /// Number of `fetchAll` calls so far (lets tests wait for a view model's initial load).
    var fetchAllCallCount: Int { lock.withLock { fetchAllCalls } }

    private func key<T>(_ type: T.Type, id: String) -> String { "\(T.self)/\(id)" }

    func save<T: Codable>(_ item: T, id: String) async throws {
        if let saveError { throw saveError }
        let data = try JSONEncoder().encode(item)
        lock.withLock { items[key(T.self, id: id)] = data }
    }

    func fetch<T: Codable>(_ type: T.Type, id: String) async throws -> T? {
        guard let data = lock.withLock({ items[key(type, id: id)] }) else { return nil }
        return try JSONDecoder().decode(type, from: data)
    }

    func fetchAll<T: Codable>(_ type: T.Type) async throws -> [T] {
        let prefix = "\(T.self)/"
        let matches = lock.withLock {
            fetchAllCalls += 1
            return items.filter { $0.key.hasPrefix(prefix) }.map(\.value)
        }
        return try matches.map { try JSONDecoder().decode(type, from: $0) }
    }

    func delete<T: Codable>(_ type: T.Type, id: String) async throws {
        if let deleteError { throw deleteError }
        lock.withLock { items[key(type, id: id)] = nil }
    }

    func deleteAll<T: Codable>(_ type: T.Type) async throws {
        let prefix = "\(T.self)/"
        lock.withLock { items = items.filter { !$0.key.hasPrefix(prefix) } }
    }
}
