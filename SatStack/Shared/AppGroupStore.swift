import Foundation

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

    static func saveFees(_ fees: RecommendedFeesResponse, fetchedAt: Date = .now) {
        saveRecord(fees, fetchedAt: fetchedAt, forKey: feesKey)
    }

    static func loadFees() -> AppGroupRecord<RecommendedFeesResponse>? {
        loadRecord(RecommendedFeesResponse.self, forKey: feesKey)
    }

    // MARK: - Halving

    static let halvingKey = "widget_halving_info"

    static func saveHalving(_ info: HalvingInfo, fetchedAt: Date = .now) {
        saveRecord(info, fetchedAt: fetchedAt, forKey: halvingKey)
    }

    static func loadHalving() -> AppGroupRecord<HalvingInfo>? {
        loadRecord(HalvingInfo.self, forKey: halvingKey)
    }

    // MARK: - Fiat Prices

    static let pricesKey = "widget_fiat_prices"

    static func savePrices(_ prices: PricesResponse, fetchedAt: Date = .now) {
        saveRecord(prices, fetchedAt: fetchedAt, forKey: pricesKey)
    }

    static func loadPrices() -> AppGroupRecord<PricesResponse>? {
        loadRecord(PricesResponse.self, forKey: pricesKey)
    }
}
