import Foundation

// MARK: - Fear and Greed shared model

/// A single Fear and Greed Index data point.
///
/// Shared between the main app and the widget extension so both can
/// encode/decode the same representation via App Group UserDefaults.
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
}

// MARK: - Recommended fees shared model

/// Lightweight representation of recommended fee rates shared via App Group.
struct SharedRecommendedFees: Codable, Equatable {
    let fastestFee: Int
    let hourFee: Int
    let economyFee: Int
}

// MARK: - Halving shared model

/// Lightweight representation of halving data shared via App Group.
struct SharedHalvingInfo: Codable, Equatable {
    let currentBlockHeight: Int
    let nextHalvingHeight: Int
    let blocksUntil: Int
    /// Estimated halving date stored as `timeIntervalSince1970`.
    let estimatedDateTimestamp: Double
    let epochProgress: Double
}

// MARK: - Fiat price shared model

/// Lightweight representation of Bitcoin prices shared via App Group.
struct SharedPrices: Codable, Equatable {
    let usd: Double
    let eur: Double
    let gbp: Double
    let cad: Double
    let chf: Double
    let aud: Double
    let jpy: Double
    /// The user's preferred currency code (e.g. "USD") when the prices were saved.
    let preferredCurrencyCode: String

    /// Returns the price for `currencyCode`, or the USD price for an unknown code.
    func price(for currencyCode: String) -> Double {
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

    /// Formats the price for `currencyCode` using locale-aware number formatting.
    func formattedPrice(for currencyCode: String) -> String {
        let value = price(for: currencyCode)
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(Int(value))"
    }

    /// Returns the price for the user's preferred currency.
    var preferredPrice: Double {
        price(for: preferredCurrencyCode)
    }

    /// Formats the preferred currency price using locale-aware number formatting.
    var formattedPreferredPrice: String {
        formattedPrice(for: preferredCurrencyCode)
    }
}

// MARK: - App Group store

/// Lightweight helper for reading/writing data through the App Group UserDefaults
/// shared between the main app and widget extension.
///
/// Fetched values are saved as `AppGroupRecord`s, with the time they were fetched,
/// so a widget whose own fetch fails can say how old the value it shows is.
enum AppGroupStore {

    /// The suite name is read from the target's Info.plist (`APP_GROUP_IDENTIFIER`),
    /// which is populated by the xcconfig build setting.
    static let suiteName: String = {
        Bundle.main.infoDictionary?["APP_GROUP_IDENTIFIER"] as? String ?? ""
    }()

    /// App Group UserDefaults instance. Falls back to `.standard` if the suite
    /// name is missing (should not happen in production).
    static var defaults: UserDefaults {
        UserDefaults(suiteName: suiteName) ?? .standard
    }

    // MARK: - Preferences

    /// Key of the user's preferred fiat currency code, mirrored from the app.
    static let preferredFiatCurrencyKey = "preferredFiatCurrency"

    /// The user's preferred fiat currency code (e.g. "USD"), as last set in the app.
    static var preferredFiatCurrencyCode: String {
        defaults.string(forKey: preferredFiatCurrencyKey) ?? "USD"
    }

    // MARK: - Records

    /// Saves `value` under `key` with the time it was fetched.
    static func saveRecord<Value: Codable>(
        _ value: Value,
        fetchedAt: Date,
        forKey key: String,
        in store: UserDefaults = defaults
    ) {
        let record = AppGroupRecord(value: value, fetchedAt: fetchedAt)
        guard let data = try? JSONEncoder().encode(record) else { return }
        store.set(data, forKey: key)
    }

    /// Reads the record saved under `key`. Data saved without a fetch time (by an
    /// earlier version) is ignored, since its age is unknown.
    static func loadRecord<Value: Codable>(
        _ type: Value.Type,
        forKey key: String,
        in store: UserDefaults = defaults
    ) -> AppGroupRecord<Value>? {
        guard let data = store.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(AppGroupRecord<Value>.self, from: data)
    }

    // MARK: - Fear and Greed

    static let fearAndGreedKey = "widget_fear_and_greed"

    /// Persists the latest Fear and Greed entry so the widget can read it.
    static func saveFearAndGreed(_ entry: FearAndGreedEntry, fetchedAt: Date = .now) {
        saveRecord(entry, fetchedAt: fetchedAt, forKey: fearAndGreedKey)
    }

    /// Reads the last persisted Fear and Greed entry, if any.
    static func loadFearAndGreed() -> AppGroupRecord<FearAndGreedEntry>? {
        loadRecord(FearAndGreedEntry.self, forKey: fearAndGreedKey)
    }

    // MARK: - Recommended Fees

    static let feesKey = "widget_recommended_fees"

    static func saveFees(_ fees: SharedRecommendedFees, fetchedAt: Date = .now) {
        saveRecord(fees, fetchedAt: fetchedAt, forKey: feesKey)
    }

    static func loadFees() -> AppGroupRecord<SharedRecommendedFees>? {
        loadRecord(SharedRecommendedFees.self, forKey: feesKey)
    }

    // MARK: - Halving

    static let halvingKey = "widget_halving_info"

    static func saveHalving(_ info: SharedHalvingInfo, fetchedAt: Date = .now) {
        saveRecord(info, fetchedAt: fetchedAt, forKey: halvingKey)
    }

    static func loadHalving() -> AppGroupRecord<SharedHalvingInfo>? {
        loadRecord(SharedHalvingInfo.self, forKey: halvingKey)
    }

    // MARK: - Fiat Prices

    static let pricesKey = "widget_fiat_prices"

    static func savePrices(_ prices: SharedPrices, fetchedAt: Date = .now) {
        saveRecord(prices, fetchedAt: fetchedAt, forKey: pricesKey)
    }

    static func loadPrices() -> AppGroupRecord<SharedPrices>? {
        loadRecord(SharedPrices.self, forKey: pricesKey)
    }
}
