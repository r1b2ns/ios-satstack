import Foundation

// MARK: - Request

// The response model, `DifficultyAdjustmentResponse`, lives in `Shared/MarketDataModels.swift`
// so the widget extension decodes the same model.

/// `GET /v1/difficulty-adjustment` — fetches Bitcoin mining difficulty adjustment statistics.
struct GetDifficultyAdjustmentRequest: Requestable {

    typealias Response = DifficultyAdjustmentResponse

    /// Esplora API base URL (injected by `MempoolSpaceAPI`).
    let baseURL: URL

    var path: String       { "/v1/difficulty-adjustment" }
    var method: HTTPMethod { .get }
}
