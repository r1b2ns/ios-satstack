import Foundation

// MARK: - Request

/// `GET /blocks/tip/height` — returns the current best block height as a plain integer.
struct GetBlockTipHeightRequest: Requestable {

    typealias Response = Int

    /// Esplora API base URL (injected by `MempoolSpaceAPI`).
    let baseURL: URL

    var path: String       { "/blocks/tip/height" }
    var method: HTTPMethod { .get }
}
