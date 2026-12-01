import SwiftUI

// MARK: - Factory

struct SettingsViewFactory {
    /// Module entry point.
    /// Returns a view that internally manages the lifecycle of the coordinator and viewModel.
    static func build() -> some View {
        SettingsEntry()
    }
}

// MARK: - Entry point (@StateObject owner)

/// Private view that holds the lifecycle of `coordinator` and `viewModel`,
/// ensuring both survive re-renders from the parent.
private struct SettingsEntry: View {
    @StateObject private var coordinator = SettingsCoordinator()
    @StateObject private var viewModel   = SettingsViewModel()

    var body: some View {
        SettingsView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

/// The Settings screen. Each section is its own view (see `Sections/`), sharing
/// `SettingsRowLabel` for its rows.
struct SettingsView<ViewModel: SettingsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: SettingsCoordinator

    init(viewModel: ViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            buildSections()
                .navigationTitle("Settings")
                .navigationDestinations()
        }
    }

    // MARK: - Sections

    private func buildSections() -> some View {
        List {
            SettingsNotificationsSection(hasAPNsToken: viewModel.uiState.hasAPNsToken)
            SettingsNetworkSection(uiState: viewModel.uiState)
            SettingsPreferencesSection(uiState: viewModel.uiState)
            SettingsAboutSection()
            SettingsSupportSection(rateAppURL: viewModel.uiState.rateAppURL)
        }
    }
}

// MARK: - Navigation destinations

private extension View {
    @ViewBuilder
    func navigationDestinations() -> some View {
        self.navigationDestination(for: SettingsRoute.self) { route in
            switch route {
            case .notifications:
                NotificationsViewFactory.build()
            case .about:
                AboutViewFactory.build()
            case .network:
                NetworkStatusViewFactory.build()
            case .openSourceSoftware:
                OpenSourceView()
            #if WALLET_ENABLED
            case .buyMeACoffee:
                BuyMeACoffeeView()
            #endif
            case .fiatCurrency:
                FiatCurrencyView()
            case .balanceFormat:
                BalanceFormatView()
            #if WALLET_ENABLED
            case .syncMode:
                SyncModeView()
            #endif
            case .bitcoinWhitepaper:
                BitcoinWhitepaperView()
            }
        }
    }
}
