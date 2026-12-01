import SwiftUI

/// Settings section with the network status and, in builds with wallets, the
/// wallet sync mode.
struct SettingsNetworkSection: View {

    let uiState: SettingsUiState
    @EnvironmentObject private var coordinator: SettingsCoordinator

    var body: some View {
        Section("Network") {
            buildNetworkRow()
            #if WALLET_ENABLED
            buildSyncModeRow()
            #endif
        }
    }

    // MARK: - Network

    private func buildNetworkRow() -> some View {
        Button {
            coordinator.navigateToNetwork()
        } label: {
            SettingsRowLabel(
                systemImage: "network",
                title: "Network",
                subtitle: Text(NetworkConfig.networkName.capitalized)
            )
        }
        .foregroundStyle(.foreground)
    }

    #if WALLET_ENABLED
    // MARK: - Sync Mode

    private func buildSyncModeRow() -> some View {
        Button {
            coordinator.navigateToSyncMode()
        } label: {
            SettingsRowLabel(
                systemImage: "arrow.triangle.2.circlepath",
                title: "Sync Mode",
                subtitle: Text(uiState.preferredSyncMode.displayName)
            )
        }
        .foregroundStyle(.foreground)
    }
    #endif
}
