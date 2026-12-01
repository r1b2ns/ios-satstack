import SwiftUI

// MARK: - Route

/// Navigation destinations within the Settings module.
enum SettingsRoute: Hashable {
    case notifications
    case about
    case network
    case openSourceSoftware
    #if WALLET_ENABLED
    /// Bitcoin donation screen, shown only in builds with wallets (Debug).
    case buyMeACoffee
    #endif
    case fiatCurrency
    case balanceFormat
    #if WALLET_ENABLED
    /// Wallet sync backend selection.
    case syncMode
    #endif
    case bitcoinWhitepaper
}

// MARK: - Coordinator

/// Manages the navigation stack for the Settings module.
///
/// Exposed via `environmentObject` so any view in the module
/// can trigger transitions without direct coupling.
final class SettingsCoordinator: MainCoordinatorProtocol {

    @Published var path = NavigationPath()

    // MARK: - Navigation

    func navigateToNotifications() {
        path.append(SettingsRoute.notifications)
    }

    func navigateToAbout() {
        path.append(SettingsRoute.about)
    }

    func navigateToNetwork() {
        path.append(SettingsRoute.network)
    }

    func navigateToOpenSourceSoftware() {
        path.append(SettingsRoute.openSourceSoftware)
    }

    #if WALLET_ENABLED
    func navigateToBuyMeACoffee() {
        path.append(SettingsRoute.buyMeACoffee)
    }
    #endif

    func navigateToFiatCurrency() {
        path.append(SettingsRoute.fiatCurrency)
    }

    func navigateToBalanceFormat() {
        path.append(SettingsRoute.balanceFormat)
    }

    #if WALLET_ENABLED
    func navigateToSyncMode() {
        path.append(SettingsRoute.syncMode)
    }
    #endif

    func navigateToBitcoinWhitepaper() {
        path.append(SettingsRoute.bitcoinWhitepaper)
    }
}
