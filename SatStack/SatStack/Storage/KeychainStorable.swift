import Foundation
import Security

// MARK: - KeychainError

/// Errors thrown by `KeychainStorable`.
enum KeychainError: LocalizedError, Equatable {

    /// The Keychain cannot be used right now: the device is locked or data protection
    /// is not available yet (`errSecInteractionNotAllowed`). Try again later — this
    /// never means the item is missing.
    case interactionNotAllowed

    /// The stored item is not valid UTF-8 text.
    case invalidData

    /// Any other Keychain failure.
    case unexpectedStatus(OSStatus)

    init(status: OSStatus) {
        self = status == errSecInteractionNotAllowed ? .interactionNotAllowed : .unexpectedStatus(status)
    }

    var errorDescription: String? {
        switch self {
        case .interactionNotAllowed:
            return String(localized: "The Keychain is not available while the device is locked.")
        case .invalidData:
            return String(localized: "The Keychain returned unreadable data.")
        case .unexpectedStatus(let status):
            return String(localized: "Keychain error \(Int(status)).")
        }
    }
}

// MARK: - KeychainStorable

/// `SecretStorable` implementation backed by the iOS Keychain (`SecItem` API).
///
/// Values are persisted as UTF-8 `Data` blobs under `kSecClassGenericPassword`
/// items, namespaced by `service` and keyed by `kSecAttrAccount`.
///
/// Every failure is thrown: a write that does not land, or a read that fails, must
/// never look like success or like a missing item.
///
/// **Security properties:**
/// - Items are encrypted at rest by the OS.
/// - `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` ensures data is accessible
///   only while the device is unlocked and is never migrated to a new device or
///   backed up to iCloud / iTunes. While the device is locked, reads and writes
///   throw `KeychainError.interactionNotAllowed`.
/// - Suitable for storing mnemonic phrases and watch-only descriptors.
///
/// **Usage:**
/// ```swift
/// try KeychainStorable.shared.set("word1 word2 …", forKey: "wallet.mnemonic")
/// let mnemonic = try KeychainStorable.shared.string(forKey: "wallet.mnemonic")
/// try KeychainStorable.shared.removeObject(forKey: "wallet.mnemonic")
/// ```
final class KeychainStorable: SecretStorable {

    // MARK: - Singleton

    /// Shared instance namespaced to the app's bundle identifier.
    static let shared = KeychainStorable()

    // MARK: - Properties

    /// `kSecAttrService` value used to namespace all Keychain entries.
    private let service: String

    // MARK: - Init

    /// - Parameter service: Namespace for all items in this store.
    ///   Defaults to the app's bundle identifier to avoid collisions with
    ///   other apps on the same device.
    init(service: String = Bundle.main.bundleIdentifier ?? "app.satstack") {
        self.service = service
    }

    // MARK: - Read

    func string(forKey key: String) throws -> String? {
        guard let data = try data(forKey: key) else { return nil }
        guard let string = String(data: data, encoding: .utf8) else {
            Log.print.error("[Keychain] Stored value for key '\(key)' is not UTF-8 text")
            throw KeychainError.invalidData
        }
        return string
    }

    /// Returns the data stored for `key`, or `nil` when no item exists.
    func data(forKey key: String) throws -> Data? {
        var query = baseQuery(forKey: key)
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            guard let data = result as? Data else { throw KeychainError.invalidData }
            return data
        case errSecItemNotFound:
            return nil
        default:
            Log.print.error("[Keychain] Read failed for key '\(key)': OSStatus \(status)")
            throw KeychainError(status: status)
        }
    }

    // MARK: - Write

    func set(_ value: String, forKey key: String) throws {
        try set(Data(value.utf8), forKey: key)
    }

    /// Inserts a new item for `key`, or replaces the payload of the existing one.
    func set(_ data: Data, forKey key: String) throws {
        var newItem = baseQuery(forKey: key)
        newItem[kSecValueData] = data
        newItem[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        var status = SecItemAdd(newItem as CFDictionary, nil)
        if status == errSecDuplicateItem {
            // The item already exists — update the data payload only.
            let update: [CFString: Any] = [kSecValueData: data]
            status = SecItemUpdate(baseQuery(forKey: key) as CFDictionary, update as CFDictionary)
        }

        guard status == errSecSuccess else {
            Log.print.error("[Keychain] Write failed for key '\(key)': OSStatus \(status)")
            throw KeychainError(status: status)
        }
        Log.print.info("[Keychain] Saved key '\(key)'")
    }

    // MARK: - Remove

    func removeObject(forKey key: String) throws {
        let status = SecItemDelete(baseQuery(forKey: key) as CFDictionary)

        guard status == errSecSuccess || status == errSecItemNotFound else {
            Log.print.error("[Keychain] Delete failed for key '\(key)': OSStatus \(status)")
            throw KeychainError(status: status)
        }
    }

    // MARK: - List

    /// The keys (`kSecAttrAccount`) of this store's items — only those of its `service` —
    /// that start with `prefix`.
    func keys(withPrefix prefix: String) throws -> [String] {
        let query: [CFString: Any] = [
            kSecClass:            kSecClassGenericPassword,
            kSecAttrService:      service,
            kSecMatchLimit:       kSecMatchLimitAll,
            kSecReturnAttributes: true
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        switch status {
        case errSecSuccess:
            let items = result as? [[String: Any]] ?? []
            return items
                .compactMap { $0[kSecAttrAccount as String] as? String }
                .filter { $0.hasPrefix(prefix) }
        case errSecItemNotFound:
            return []
        default:
            Log.print.error("[Keychain] Listing keys failed: OSStatus \(status)")
            throw KeychainError(status: status)
        }
    }

    // MARK: - Private

    /// The attributes that identify the item stored for `key`.
    private func baseQuery(forKey key: String) -> [CFString: Any] {
        [
            kSecClass:       kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: key
        ]
    }
}
