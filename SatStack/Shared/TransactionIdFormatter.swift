import Foundation

/// Shortens transaction IDs for VoiceOver.
///
/// A TXID is 64 hexadecimal characters, and VoiceOver would read every one of them.
/// Views keep showing the ID as they do, but give VoiceOver the shortened form as the
/// label and the full ID as accessibility custom content ("More Content" rotor).
///
/// Compiled in both the app and the widget extension (Live Activity).
enum TransactionIdFormatter {

    /// Characters kept at each end of the ID by `shortened(_:edgeLength:)`.
    static let defaultEdgeLength = 8

    /// The first and last `edgeLength` characters joined by "…"
    /// (e.g. "15e10745…eadc8521"), or `txId` unchanged when it is not longer than the
    /// shortened form would be.
    static func shortened(_ txId: String, edgeLength: Int = defaultEdgeLength) -> String {
        guard edgeLength > 0, txId.count > edgeLength * 2 + 1 else { return txId }
        return "\(txId.prefix(edgeLength))…\(txId.suffix(edgeLength))"
    }

    /// What VoiceOver reads for a transaction ID, e.g. "Transaction ID 15e10745…eadc8521".
    static func accessibilityLabel(for txId: String) -> LocalizedStringResource {
        LocalizedStringResource(
            "Transaction ID \(shortened(txId))",
            comment: "VoiceOver label of a transaction ID; the argument is the ID shortened to its first and last 8 characters"
        )
    }

    /// Label of the accessibility custom content that holds the full ID.
    static let fullIdLabel = LocalizedStringResource(
        "Transaction ID",
        comment: "Label of the full transaction ID (RegisterTransactionView input field, VoiceOver custom content of transaction rows and the Live Activity)"
    )
}
