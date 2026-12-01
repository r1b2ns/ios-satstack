import Foundation

// MARK: - Request

// The response model, `PricesResponse`, lives in `Shared/MarketDataModels.swift`
// so the widget extension decodes the same model.

/// `GET /v1/prices` — fetches the current Bitcoin price in multiple fiat currencies.
struct GetPricesRequest: Requestable {

    typealias Response = PricesResponse

    /// Esplora API base URL (injected by `MempoolSpaceAPI`).
    let baseURL: URL

    var path: String       { "/v1/prices" }
    var method: HTTPMethod { .get }
}
