import Foundation

/// The network calls of the home screen widgets.
///
/// Plain `URLSession` requests: the extension cannot use the app's `NetworkManager` /
/// `Requestable` layer. The responses decode into the same models the app uses
/// (`Shared/MarketDataModels.swift`), and every successful fetch is saved to the App
/// Group so a later failed fetch can fall back to it.
enum WidgetDataFetcher {

    // MARK: - Endpoints

    private static let recommendedFeesURL = "https://mempool.space/api/v1/fees/recommended"
    private static let difficultyAdjustmentURL = "https://mempool.space/api/v1/difficulty-adjustment"
    private static let pricesURL = "https://mempool.space/api/v1/prices"
    private static let fearAndGreedURL = "https://api.alternative.me/fng/"

    // MARK: - Fetches

    /// Fetches and stores the recommended fee rates.
    static func recommendedFees() async throws -> RecommendedFeesResponse {
        let fees = try await fetch(RecommendedFeesResponse.self, from: recommendedFeesURL)
        AppGroupStore.saveFees(fees)
        return fees
    }

    /// Fetches the difficulty adjustment, derives the halving info (which also holds
    /// the current block height) and stores it.
    static func halvingInfo() async throws -> HalvingInfo {
        let difficulty = try await fetch(DifficultyAdjustmentResponse.self, from: difficultyAdjustmentURL)
        let info = HalvingInfo(difficulty: difficulty)
        AppGroupStore.saveHalving(info)
        return info
    }

    /// Fetches and stores the Bitcoin price in every supported fiat currency.
    static func prices() async throws -> PricesResponse {
        let prices = try await fetch(PricesResponse.self, from: pricesURL)
        AppGroupStore.savePrices(prices)
        return prices
    }

    /// Fetches and stores the latest Fear & Greed Index reading.
    static func fearAndGreed() async throws -> FearAndGreedEntry {
        let response = try await fetch(FearAndGreedIndexResponse.self, from: fearAndGreedURL)
        guard let latest = response.data.first, latest.score != nil else {
            throw URLError(.cannotParseResponse)
        }
        AppGroupStore.saveFearAndGreed(latest)
        return latest
    }

    // MARK: - Request

    private static func fetch<Response: Decodable>(_ type: Response.Type, from urlString: String) async throws -> Response {
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        if let httpResponse = response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}
