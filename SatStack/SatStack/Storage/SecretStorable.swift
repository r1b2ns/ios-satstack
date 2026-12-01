import Foundation

/// Key-value storage for secrets such as seed phrases and watch-only descriptors.
///
/// Unlike `KeyStorable`, every operation reports its failure: a secret that silently
/// fails to save, or a failed read that looks like "no value", can cost the user
/// their funds.
protocol SecretStorable {

    /// Returns the string stored for `key`, or `nil` when no item exists for it.
    ///
    /// - Throws: `KeychainError.interactionNotAllowed` while the device is locked
    ///   (try again later), or another error for any other failure. A failed read
    ///   never returns `nil`.
    func string(forKey key: String) throws -> String?

    /// Stores `value` for `key`, replacing any existing item.
    func set(_ value: String, forKey key: String) throws

    /// Removes the item for `key`. Succeeds when no item exists.
    func removeObject(forKey key: String) throws

    /// The keys of every stored item whose key starts with `prefix`.
    func keys(withPrefix prefix: String) throws -> [String]
}
