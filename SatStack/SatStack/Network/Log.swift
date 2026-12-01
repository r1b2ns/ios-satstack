import Foundation
import os

#if DEBUG
    enum Log {
        static let subsystem = Bundle.main.bundleIdentifier ?? "missing"

        static let print = Logger(subsystem: subsystem, category: "UI")
    }
#else
    /// Release builds: use the disabled OSLog sink so all log calls are dropped at runtime
    /// while keeping the same call-site surface (privacy annotations still compile).
    enum Log {
        static let subsystem = Bundle.main.bundleIdentifier ?? "missing"

        static let print = Logger(OSLog.disabled)
    }
#endif

// MARK: - Redaction

extension Log {
    /// Returns a log-safe representation of a secret (push token, API key, …):
    /// only the first `visibleCharacters` characters followed by an ellipsis, so
    /// values can still be correlated across log lines without being exposed.
    /// Secrets shorter than twice `visibleCharacters` are fully masked.
    static func redacted(_ secret: String, visibleCharacters: Int = 8) -> String {
        guard secret.count >= visibleCharacters * 2 else { return "<redacted>" }
        return "\(secret.prefix(visibleCharacters))…"
    }
}
