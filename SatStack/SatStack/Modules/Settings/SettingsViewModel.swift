import Combine
import Foundation
import SwiftUI

// MARK: - FiatCurrency

enum FiatCurrency: String, CaseIterable, Identifiable {
    case usd = "USD"
    case eur = "EUR"
    case gbp = "GBP"
    case cad = "CAD"
    case chf = "CHF"
    case aud = "AUD"
    case jpy = "JPY"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .usd: return String(localized: "US Dollar")
        case .eur: return String(localized: "Euro")
        case .gbp: return String(localized: "British Pound")
        case .cad: return String(localized: "Canadian Dollar")
        case .chf: return String(localized: "Swiss Franc")
        case .aud: return String(localized: "Australian Dollar")
        case .jpy: return String(localized: "Japanese Yen")
        }
    }

    var flag: String {
        switch self {
        case .usd: return "🇺🇸"
        case .eur: return "🇪🇺"
        case .gbp: return "🇬🇧"
        case .cad: return "🇨🇦"
        case .chf: return "🇨🇭"
        case .aud: return "🇦🇺"
        case .jpy: return "🇯🇵"
        }
    }

    /// Extracts the BTC price for this currency from a `PricesResponse`, or `nil` when
    /// the response has no valid price for it (see `PricesResponse.price(for:)`).
    func price(from prices: PricesResponse) -> Double? {
        prices.price(for: rawValue)
    }

    /// Formats a price value in this currency (locale-aware, no fractional digits).
    func formattedPrice(_ value: Double, locale: Locale = .current) -> String {
        MarketDataFormatter.fiatPrice(value, currencyCode: rawValue, locale: locale)
    }

    /// The value of `sats` in this currency, formatted, or `nil` when `prices` has no
    /// valid price for it: the caller then shows its unavailable state.
    func formattedValue(ofSats sats: UInt64, prices: PricesResponse, locale: Locale = .current) -> String? {
        guard let price = price(from: prices) else { return nil }
        let btc = Double(sats) / 100_000_000.0
        return formattedPrice(btc * price, locale: locale)
    }
}

// MARK: - BalanceDisplayFormat

/// The unit in which wallet balances are displayed throughout the app.
enum BalanceDisplayFormat: String, CaseIterable, Identifiable {

    /// Traditional BTC notation: ₿ 0.12345678
    case bitcoin = "bitcoin"

    /// Satoshi count with "sats" suffix: 12,345,678 sats
    case sats = "sats"

    /// BIP-177 format — satoshi as primary unit, styled with ₿: 12,345,678 ₿
    case bip177 = "bip177"

    /// Fiat equivalent using the user's preferred currency.
    case fiat = "fiat"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .bitcoin: return String(localized: "Bitcoin (BTC)")
        case .sats:    return String(localized: "Satoshis (sats)")
        case .bip177:  return String(localized: "BIP-177")
        case .fiat:    return String(localized: "Fiat Currency")
        }
    }

    var example: String {
        switch self {
        case .bitcoin: return "₿ 0.12345678"
        case .sats:    return "12,345,678 sats"
        case .bip177:  return "12,345,678 ₿"
        case .fiat:    return String(localized: "According to preferred currency")
        }
    }
}

// MARK: - UserDefaults + FiatCurrency

extension UserDefaults {
    private static let preferredCurrencyKey = "preferredFiatCurrency"

    var preferredFiatCurrency: FiatCurrency {
        get {
            let raw = string(forKey: Self.preferredCurrencyKey) ?? FiatCurrency.usd.rawValue
            return FiatCurrency(rawValue: raw) ?? .usd
        }
        set {
            setPreferredFiatCurrency(newValue, appGroup: AppGroupStore.defaults)
        }
    }

    /// Stores `currency` and mirrors it to `appGroup`, where the widget extension reads it.
    func setPreferredFiatCurrency(_ currency: FiatCurrency, appGroup: UserDefaults) {
        set(currency.rawValue, forKey: Self.preferredCurrencyKey)
        appGroup.set(currency.rawValue, forKey: AppGroupStore.preferredFiatCurrencyKey)
    }
}

// MARK: - UserDefaults + BalanceDisplayFormat

extension UserDefaults {
    private static let preferredBalanceFormatKey = "preferredBalanceFormat"

    var preferredBalanceFormat: BalanceDisplayFormat {
        get {
            let raw = string(forKey: Self.preferredBalanceFormatKey) ?? BalanceDisplayFormat.bitcoin.rawValue
            return BalanceDisplayFormat(rawValue: raw) ?? .bitcoin
        }
        set {
            setPreferredBalanceFormat(newValue, appGroup: AppGroupStore.defaults)
        }
    }

    /// Stores `format` and mirrors it to `appGroup`, where the widget extension (Live
    /// Activity) reads it.
    func setPreferredBalanceFormat(_ format: BalanceDisplayFormat, appGroup: UserDefaults) {
        set(format.rawValue, forKey: Self.preferredBalanceFormatKey)
        appGroup.set(format.rawValue, forKey: AppGroupStore.preferredBalanceFormatKey)
    }

    /// Copies the stored balance format to `appGroup` without changing it.
    ///
    /// Call once at launch so a choice saved before the App Group mirror existed
    /// also reaches the widget extension.
    func syncPreferredBalanceFormatToAppGroup(_ appGroup: UserDefaults = AppGroupStore.defaults) {
        appGroup.set(preferredBalanceFormat.rawValue, forKey: AppGroupStore.preferredBalanceFormatKey)
    }
}

#if WALLET_ENABLED
// MARK: - SyncMode

/// The blockchain sync backend used for wallet synchronisation.
enum SyncMode: String, CaseIterable, Identifiable {

    /// Traditional server-based sync using Electrum (TCP) and Esplora (HTTP) backends.
    case electrumEsplora = "electrumEsplora"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .electrumEsplora: return "Electrum"
        }
    }

    var description: String {
        switch self {
        case .electrumEsplora: return String(localized: "Sync via Electrum and Esplora servers")
        }
    }

    var icon: String {
        switch self {
        case .electrumEsplora: return "server.rack"
        }
    }
}

// MARK: - UserDefaults + SyncMode

extension UserDefaults {
    private static let preferredSyncModeKey = "preferredSyncMode"

    var preferredSyncMode: SyncMode {
        get {
            let raw = string(forKey: Self.preferredSyncModeKey) ?? SyncMode.electrumEsplora.rawValue
            return SyncMode(rawValue: raw) ?? .electrumEsplora
        }
        set {
            set(newValue.rawValue, forKey: Self.preferredSyncModeKey)
        }
    }
}

// MARK: - Notification.Name + SyncMode

extension Notification.Name {
    /// Posted when the user changes the wallet sync mode in Settings.
    static let syncModeDidChange = Notification.Name("syncModeDidChange")
}
#endif

// MARK: - Protocol

protocol SettingsViewModelProtocol: ObservableObject {
    var uiState: SettingsUiState { get set }
}

// MARK: - UiState

struct SettingsUiState {
    var hasAPNsToken: Bool = false
    /// The App Store "Write a Review" page, or `nil` (row hidden) when no App Store ID is configured.
    var rateAppURL: URL? = nil
    var preferredCurrency: FiatCurrency = UserDefaults.standard.preferredFiatCurrency
    var preferredBalanceFormat: BalanceDisplayFormat = UserDefaults.standard.preferredBalanceFormat
    #if WALLET_ENABLED
    var preferredSyncMode: SyncMode = UserDefaults.standard.preferredSyncMode
    #endif
}

// MARK: - ViewModel

final class SettingsViewModel: SettingsViewModelProtocol {
    @Published var uiState: SettingsUiState

    private let tokenManager: APNsTokenManager
    private let userDefaults: UserDefaults
    private let widgetReloader: WidgetTimelineReloading
    private var cancellables = Set<AnyCancellable>()

    /// - Parameters:
    ///   - tokenManager: Defaults to `APNsTokenManager.shared`, resolved inside the
    ///     main-actor initializer (a default argument would be evaluated outside it).
    ///   - userDefaults: Where the preferences shown on this screen are stored.
    ///   - widgetReloader: Reloads the home screen widgets when a preference they show changes.
    ///   - rateAppURL: The App Store review page opened by "Rate the App"; `nil` hides the row.
    @MainActor
    init(
        uiState: SettingsUiState = .init(),
        tokenManager: APNsTokenManager? = nil,
        userDefaults: UserDefaults = .standard,
        widgetReloader: WidgetTimelineReloading = WidgetCenterTimelineReloader(),
        rateAppURL: URL? = AppStoreReviewLink.configuredURL
    ) {
        let tokenManager = tokenManager ?? .shared
        self.uiState = uiState
        self.tokenManager = tokenManager
        self.userDefaults = userDefaults
        self.widgetReloader = widgetReloader
        self.uiState.hasAPNsToken = tokenManager.hasToken
        self.uiState.preferredCurrency = userDefaults.preferredFiatCurrency
        self.uiState.preferredBalanceFormat = userDefaults.preferredBalanceFormat
        self.uiState.rateAppURL = rateAppURL

        tokenManager.$deviceToken
            .receive(on: RunLoop.main)
            .map { $0 != nil }
            .sink { [weak self] hasToken in
                self?.uiState.hasAPNsToken = hasToken
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.applyStoredPreferences()
            }
            .store(in: &cancellables)
    }

    // MARK: - Preferences

    /// Shows the stored preferences. The home screen widgets display prices in the
    /// fiat currency and follow the balance format, so they are reloaded when either
    /// one changed.
    private func applyStoredPreferences() {
        let currency = userDefaults.preferredFiatCurrency
        let balanceFormat = userDefaults.preferredBalanceFormat
        let widgetsNeedReload = currency != uiState.preferredCurrency
            || balanceFormat != uiState.preferredBalanceFormat

        uiState.preferredCurrency = currency
        uiState.preferredBalanceFormat = balanceFormat
        #if WALLET_ENABLED
        uiState.preferredSyncMode = userDefaults.preferredSyncMode
        #endif

        if widgetsNeedReload {
            widgetReloader.reloadAllTimelines()
        }
    }
}
