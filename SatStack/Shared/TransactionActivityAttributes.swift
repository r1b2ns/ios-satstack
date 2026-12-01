import ActivityKit
import Foundation

// Compiled in both the app and the widget extension.
// The app uses it to start/update the activity; the widget uses it to display.

struct TransactionActivityAttributes: ActivityAttributes {

    // MARK: - Dynamic State (can be updated via push or code)
    struct ContentState: Codable, Hashable {
        var confirmations: Int
        var status: TransactionStatus
        /// Transaction TXID
        var txId: String
        /// Total value transferred in BTC (sum of outputs)
        var valueBtc: Double?
        /// Fee paid in satoshis
        var feeSats: Int?
        /// Estimated time until first confirmation, in minutes (nil when already confirmed)
        var estimatedMinutes: Int?
        /// Sender address (first input address), truncated for display
        var senderAddress: String?
        /// Position of the transaction in the mempool queue
        var blockPosition: BlockPosition?
    }

    // MARK: - Static Data (set at creation, immutable)
    var txId: String
}

// MARK: - Status

enum TransactionStatus: String, Codable, Hashable {
    case pending   = "pending"
    case confirmed = "confirmed"
    case failed    = "failed"
    case notFound  = "notFound"
    /// A status this build does not recognise (e.g. one added on the server later).
    case unknown   = "unknown"

    /// Decodes unrecognised values as `.unknown` instead of throwing, so a new
    /// server status cannot break `POST /tx/watch` or a Live Activity push update.
    init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = TransactionStatus(rawValue: rawValue) ?? .unknown
    }

    var label: String {
        switch self {
        case .pending:   return String(localized: "Pending")
        case .confirmed: return String(localized: "Confirmed")
        case .failed:    return String(localized: "Failed")
        case .notFound:  return String(localized: "Not Found")
        case .unknown:   return String(localized: "Unknown")
        }
    }
}

// MARK: - BlockPosition

/// Where the transaction sits in the mempool queue.
///
/// - `nextBlock`  — likely to be mined in the very next block
/// - `secondBlock`— likely to be mined two blocks from now
/// - `other`      — further back in the queue (or untracked depth)
/// - `unknown`    — a value this build does not recognise; rendered like `other`
enum BlockPosition: String, Codable, Hashable {
    case nextBlock   = "nextBlock"
    case secondBlock = "secondBlock"
    case other       = "other"
    case unknown     = "unknown"

    /// Decodes unrecognised values as `.unknown` instead of throwing, so a new
    /// server value cannot break `POST /tx/watch` or a Live Activity push update.
    init(from decoder: Decoder) throws {
        let rawValue = try decoder.singleValueContainer().decode(String.self)
        self = BlockPosition(rawValue: rawValue) ?? .unknown
    }
}
