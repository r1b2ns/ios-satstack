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

    /// Key of the user's preferred balance format (`BalanceDisplayFormat` raw value),
    /// mirrored from the app.
    static let preferredBalanceFormatKey = "preferredBalanceFormat"

    /// The user's preferred fiat currency code (e.g. "USD"), as last set in the app.
    static var preferredFiatCurrencyCode: String {
        preferredFiatCurrencyCode(in: defaults)
    }

    /// The preferred fiat currency code stored in `store`, or "USD" when none is.
    static func preferredFiatCurrencyCode(in store: UserDefaults) -> String {
        store.string(forKey: preferredFiatCurrencyKey) ?? "USD"
    }

    /// The preferred balance format (`BalanceDisplayFormat` raw value) stored in
    /// `store`, or `nil` when the app has not mirrored one yet.
    static func preferredBalanceFormatRawValue(in store: UserDefaults = defaults) -> String? {
        store.string(forKey: preferredBalanceFormatKey)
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
    static func saveFearAndGreed(_ entry: FearAndGreedEntry, fetchedAt: Date = .now, in store: UserDefaults = defaults) {
        saveRecord(entry, fetchedAt: fetchedAt, forKey: fearAndGreedKey, in: store)
    }

    /// Reads the last persisted Fear and Greed entry, if any.
    static func loadFearAndGreed(in store: UserDefaults = defaults) -> AppGroupRecord<FearAndGreedEntry>? {
        loadRecord(FearAndGreedEntry.self, forKey: fearAndGreedKey, in: store)
    }

    // MARK: - Recommended Fees

    static let feesKey = "widget_recommended_fees"

    static func saveFees(_ fees: RecommendedFeesResponse, fetchedAt: Date = .now, in store: UserDefaults = defaults) {
        saveRecord(fees, fetchedAt: fetchedAt, forKey: feesKey, in: store)
    }

    static func loadFees(in store: UserDefaults = defaults) -> AppGroupRecord<RecommendedFeesResponse>? {
        loadRecord(RecommendedFeesResponse.self, forKey: feesKey, in: store)
    }

    // MARK: - Halving

    static let halvingKey = "widget_halving_info"

    static func saveHalving(_ info: HalvingInfo, fetchedAt: Date = .now, in store: UserDefaults = defaults) {
        saveRecord(info, fetchedAt: fetchedAt, forKey: halvingKey, in: store)
    }

    static func loadHalving(in store: UserDefaults = defaults) -> AppGroupRecord<HalvingInfo>? {
        loadRecord(HalvingInfo.self, forKey: halvingKey, in: store)
    }

    // MARK: - Fiat Prices

    static let pricesKey = "widget_fiat_prices"

    static func savePrices(_ prices: PricesResponse, fetchedAt: Date = .now, in store: UserDefaults = defaults) {
        saveRecord(prices, fetchedAt: fetchedAt, forKey: pricesKey, in: store)
    }

    static func loadPrices(in store: UserDefaults = defaults) -> AppGroupRecord<PricesResponse>? {
        loadRecord(PricesResponse.self, forKey: pricesKey, in: store)
    }
}
