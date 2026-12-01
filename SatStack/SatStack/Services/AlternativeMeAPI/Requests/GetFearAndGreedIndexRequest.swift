import Foundation

// MARK: - Request

// The response model, `FearAndGreedIndexResponse`, lives in `Shared/MarketDataModels.swift`
// so the widget extension decodes the same model.

/// `GET /fng/` — fetches the latest Crypto Fear and Greed Index from Alternative.me.
struct GetFearAndGreedIndexRequest: Requestable {

    typealias Response = FearAndGreedIndexResponse

    var baseURL: URL       { URL(string: "https://api.alternative.me")! }
    var path: String       { "/fng/" }
    var method: HTTPMethod { .get }
}
