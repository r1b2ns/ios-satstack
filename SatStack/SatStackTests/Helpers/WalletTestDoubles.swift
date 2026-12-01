import Combine
import Foundation
@testable import SatStack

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

/// `WalletSyncManagerProtocol` stub that never syncs.
final class StubWalletSyncManager: WalletSyncManagerProtocol {

    private let subject = PassthroughSubject<WalletSyncEvent, Never>()

    var syncEvents: AnyPublisher<WalletSyncEvent, Never> { subject.eraseToAnyPublisher() }

    func syncAllWallets(_ wallets: [Wallet]) async {}
    func syncNewWallet(_ wallet: Wallet) {}
    func syncSelectedWallet(_ wallet: Wallet) async {}
    func fullScanAllWallets(_ wallets: [Wallet]) async {}
    func fullScanSelectedWallet(_ wallet: Wallet) async {}
    func cancelSync(for walletId: UUID) {}
    func reloadServices() {}
}

/// In-memory `PersistentStorable` keyed by type name and id.
final class InMemoryPersistentStorage: PersistentStorable {

    private var items: [String: Data] = [:]
    private let lock = NSLock()
    private var fetchAllCalls = 0

    /// Number of `fetchAll` calls so far (lets tests wait for a view model's initial load).
    var fetchAllCallCount: Int { lock.withLock { fetchAllCalls } }

    private func key<T>(_ type: T.Type, id: String) -> String { "\(T.self)/\(id)" }

    func save<T: Codable>(_ item: T, id: String) async throws {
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
        lock.withLock { items[key(type, id: id)] = nil }
    }

    func deleteAll<T: Codable>(_ type: T.Type) async throws {
        let prefix = "\(T.self)/"
        lock.withLock { items = items.filter { !$0.key.hasPrefix(prefix) } }
    }
}
