import SwiftUI

/// Settings section with the ways to support the project (donation in builds with
/// wallets, App Store review) and the app version in its footer.
struct SettingsSupportSection: View {

    /// The App Store review page; `nil` hides the "Rate the App" row.
    let rateAppURL: URL?
    @EnvironmentObject private var coordinator: SettingsCoordinator
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            #if WALLET_ENABLED
            buildBuyMeACoffeeRow()
            #endif
            if let rateAppURL {
                buildRateAppRow(url: rateAppURL)
            }
        } header: {
            if hasSupportRows {
                Text("Support")
            }
        } footer: {
            Text(appVersion)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 12)
        }
    }

    // MARK: - Footer

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return "v\(version) (\(build))"
    }

    /// Whether the section has a row (it always keeps the version footer).
    private var hasSupportRows: Bool {
        #if WALLET_ENABLED
        return true
        #else
        return rateAppURL != nil
        #endif
    }

    #if WALLET_ENABLED
    // MARK: - Buy Me a Coffee

    private func buildBuyMeACoffeeRow() -> some View {
        Button {
            coordinator.navigateToBuyMeACoffee()
        } label: {
            SettingsRowLabel(
                systemImage: "cup.and.saucer.fill",
                title: "Buy Me a Coffee",
                subtitle: Text("Support the developer")
            )
        }
        .foregroundStyle(.foreground)
    }
    #endif

    // MARK: - Rate App

    /// Opens the App Store review page. The system review prompt is rate-limited and
    /// often shows nothing, which would leave this explicit action without effect.
    private func buildRateAppRow(url: URL) -> some View {
        Button {
            openURL(url)
        } label: {
            SettingsRowLabel(
                systemImage: "star.fill",
                title: "Rate the App",
                subtitle: Text("Leave a review on the App Store"),
                accessory: .external
            )
        }
        .foregroundStyle(.foreground)
    }
}
