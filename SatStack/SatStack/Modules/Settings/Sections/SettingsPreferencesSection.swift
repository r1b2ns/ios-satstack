import SwiftUI

/// Settings section with the display preferences: balance format and fiat currency.
struct SettingsPreferencesSection: View {

    let uiState: SettingsUiState
    @EnvironmentObject private var coordinator: SettingsCoordinator

    var body: some View {
        Section("Preferences") {
            buildBalanceFormatRow()
            buildFiatCurrencyRow()
        }
    }

    // MARK: - Balance Format

    private func buildBalanceFormatRow() -> some View {
        Button {
            coordinator.navigateToBalanceFormat()
        } label: {
            SettingsRowLabel(
                systemImage: "bitcoinsign.circle.fill",
                title: "Balance Format",
                subtitle: Text(uiState.preferredBalanceFormat.displayName)
            )
        }
        .foregroundStyle(.foreground)
    }

    // MARK: - Fiat Currency

    private func buildFiatCurrencyRow() -> some View {
        Button {
            coordinator.navigateToFiatCurrency()
        } label: {
            SettingsRowLabel(
                systemImage: "dollarsign.circle.fill",
                title: "Fiat Price Preferred",
                subtitle: Text("\(uiState.preferredCurrency.flag) \(uiState.preferredCurrency.displayName)")
            )
        }
        .foregroundStyle(.foreground)
    }
}
