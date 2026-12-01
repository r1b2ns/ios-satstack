import Foundation

// Response models of the public market data APIs (mempool.space and Alternative.me).
//
// Compiled in both the app and the widget extension: the app fetches them through its
// `Requestable` layer, the widget through plain `URLSession` calls, and both save them
// to the App Group (`AppGroupStore`) in this same shape.

// MARK: - Fear and Greed

/// Top-level response for `GET /fng/` (Alternative.me).
struct FearAndGreedIndexResponse: Decodable {
    let name: String
    let data: [FearAndGreedEntry]
    let metadata: FearAndGreedMetadata
}

/// API-level error wrapper returned in every response.
struct FearAndGreedMetadata: Decodable {
    let error: String?
}

/// A single Fear and Greed Index data point.
struct FearAndGreedEntry: Codable, Equatable {

    /// Numeric score from 0 (Extreme Fear) to 100 (Extreme Greed).
    let value: String

    /// Human-readable classification (e.g. "Extreme Fear", "Greed").
    let valueClassification: String

    /// Unix timestamp of the reading.
    let timestamp: String

    /// Seconds until the next update. Present only on the latest entry.
    let timeUntilUpdate: String?

    enum CodingKeys: String, CodingKey {
        case value
        case valueClassification = "value_classification"
        case timestamp
        case timeUntilUpdate     = "time_until_update"
    }

    /// `value` as a number, or `nil` when it is not one.
    var score: Int? {
        Int(value)
    }

    /// `valueClassification` as a known band, or `nil` when the API sends another value.
    var classification: FearAndGreedClassification? {
        FearAndGreedClassification(rawValue: valueClassification)
    }

    /// The classification to display: translated for a known band, otherwise the API
    /// text as is.
    var displayClassification: String {
        classification.map { String(localized: $0.displayName) } ?? valueClassification
    }
}

/// The bands of the Fear and Greed Index, keyed by the API's English `value_classification`.
enum FearAndGreedClassification: String, CaseIterable {
    case extremeFear  = "Extreme Fear"
    case fear         = "Fear"
    case neutral      = "Neutral"
    case greed        = "Greed"
    case extremeGreed = "Extreme Greed"

    /// The band name as a String Catalog entry.
    var displayName: LocalizedStringResource {
        switch self {
        case .extremeFear:  return LocalizedStringResource("Extreme Fear", comment: "Fear and Greed Index band")
        case .fear:         return LocalizedStringResource("Fear", comment: "Fear and Greed Index band")
        case .neutral:      return LocalizedStringResource("Neutral", comment: "Fear and Greed Index band")
        case .greed:        return LocalizedStringResource("Greed", comment: "Fear and Greed Index band")
        case .extremeGreed: return LocalizedStringResource("Extreme Greed", comment: "Fear and Greed Index band")
        }
    }
}

// MARK: - Recommended fees

/// Top-level response for `GET /v1/fees/recommended`.
struct RecommendedFeesResponse: Codable, Equatable {

    /// Fastest confirmation fee rate, in sat/vB (typically next block).
    let fastestFee: Int

    /// Fee rate for confirmation within approximately 30 minutes, in sat/vB.
    let halfHourFee: Int

    /// Fee rate for confirmation within approximately 1 hour, in sat/vB.
    let hourFee: Int

    /// Low-priority economy fee rate, in sat/vB.
    let economyFee: Int

    /// Minimum relay fee rate accepted by the network, in sat/vB.
    let minimumFee: Int
}

// MARK: - Prices

/// Top-level response for `GET /v1/prices`.
struct PricesResponse: Codable, Equatable {

    /// Unix timestamp of the price snapshot.
    let time: Int

    /// Price in US dollars.
    let usd: Double

    /// Price in euros.
    let eur: Double

    /// Price in British pounds.
    let gbp: Double

    /// Price in Canadian dollars.
    let cad: Double

    /// Price in Swiss francs.
    let chf: Double

    /// Price in Australian dollars.
    let aud: Double

    /// Price in Japanese yen.
    let jpy: Double

    enum CodingKeys: String, CodingKey {
        case time
        case usd = "USD"
        case eur = "EUR"
        case gbp = "GBP"
        case cad = "CAD"
        case chf = "CHF"
        case aud = "AUD"
        case jpy = "JPY"
    }

    /// The price in `currencyCode` (e.g. "EUR"), or the USD price for an unknown code.
    ///
    /// `nil` when that price is not a real price (see `isValidPrice(_:)`): some
    /// networks report none, e.g. signet returns `-1` for every currency. Callers show
    /// their unavailable or placeholder state instead of formatting it.
    func price(for currencyCode: String) -> Double? {
        let price = rawPrice(for: currencyCode)
        return Self.isValidPrice(price) ? price : nil
    }

    /// `true` when at least one currency has a real price. A response without any is
    /// not stored, so it never replaces the last good prices.
    var hasValidPrice: Bool {
        [usd, eur, gbp, cad, chf, aud, jpy].contains(where: Self.isValidPrice)
    }

    /// Whether `price` can be a Bitcoin price: finite and greater than zero.
    static func isValidPrice(_ price: Double) -> Bool {
        price.isFinite && price > 0
    }

    /// The price in `currencyCode` as decoded, valid or not.
    private func rawPrice(for currencyCode: String) -> Double {
        switch currencyCode {
        case "EUR": return eur
        case "GBP": return gbp
        case "CAD": return cad
        case "CHF": return chf
        case "AUD": return aud
        case "JPY": return jpy
        default:    return usd
        }
    }
}

// MARK: - Difficulty adjustment

/// Top-level response for `GET /v1/difficulty-adjustment`.
struct DifficultyAdjustmentResponse: Decodable {

    /// Percentage of the current difficulty epoch that has elapsed (0–100).
    let progressPercent: Double

    /// Expected difficulty change at the next retarget, as a percentage.
    /// Negative values indicate a difficulty decrease.
    let difficultyChange: Double

    /// Unix timestamp of the estimated next retarget.
    let estimatedRetargetDate: Int

    /// Number of blocks remaining until the next retarget.
    let remainingBlocks: Int

    /// Estimated seconds remaining until the next retarget.
    let remainingTime: Int

    /// Difficulty change from the previous retarget, as a percentage.
    let previousRetarget: Double

    /// Unix timestamp of the previous retarget block.
    let previousTime: Int

    /// Block height of the next retarget.
    let nextRetargetHeight: Int

    /// Average time between recent blocks, in milliseconds.
    let timeAvg: Int

    /// Offset between expected and actual block time, in milliseconds.
    let timeOffset: Int

    /// Number of blocks expected to have been mined so far in the epoch.
    /// Returned as a fractional `Double` by the API (e.g. 1436.14).
    let expectedBlocks: Double

    /// The current block height: the next retarget height minus the blocks left to it.
    var currentBlockHeight: Int {
        nextRetargetHeight - remainingBlocks
    }
}
