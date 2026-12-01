import Foundation

// MARK: - Request

// The response model, `RecommendedFeesResponse`, lives in `Shared/MarketDataModels.swift`
// so the widget extension decodes the same model.

/// `GET /v1/fees/recommended` — fetches the current recommended Bitcoin transaction fee rates.
struct GetRecommendedFeesRequest: Requestable {

    typealias Response = RecommendedFeesResponse

    /// Esplora API base URL (injected by `MempoolSpaceAPI`).
    let baseURL: URL

    var path: String       { "/v1/fees/recommended" }
    var method: HTTPMethod { .get }
}
