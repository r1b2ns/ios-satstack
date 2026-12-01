import SwiftUI

/// Apple-style welcome screen displayed on first launch.
///
/// Follows the Human Interface Guidelines pattern seen in first-party
/// apps: a prominent title, a list of feature highlights with coloured
/// icons, and a full-width "Continue" button at the bottom.
struct WelcomeView: View {

    /// Called when the user taps "Continue".
    let onContinue: () -> Void

    #if WALLET_ENABLED
    @Environment(\.openURL) private var openURL

    private let bdkURL = URL(string: "https://github.com/bitcoindevkit")!
    #endif

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            buildTitle()

            Spacer()
                .frame(height: 40)

            buildFeatures()

            Spacer()

            #if WALLET_ENABLED
            buildDisclaimer()
            #endif
            Spacer().frame(height: 12)
            buildContinueButton()
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 32)
    }

    // MARK: - Title

    private func buildTitle() -> some View {
        VStack(spacing: 8) {
            Text("Welcome to")
                .font(.largeTitle)
                .fontWeight(.bold)

            Text("SatStack")
                .font(.largeTitle)
                .fontWeight(.bold)
                .foregroundStyle(Color.accentColor)
        }
        .multilineTextAlignment(.center)
    }

    // MARK: - Features

    private func buildFeatures() -> some View {
        VStack(spacing: 28) {
            buildFeatureRow(
                icon: "chart.line.uptrend.xyaxis",
                iconColor: .green,
                title: "Real-Time Dashboard",
                description: "Live Bitcoin price, network fees, block height and market sentiment at a glance."
            )

            #if WALLET_ENABLED
            buildFeatureRow(
                icon: "key.fill",
                iconColor: .accentColor,
                title: "Self-Custody Wallets",
                description: "Create or import wallets. Your keys, your coins — always under your control."
            )
            #endif

            buildFeatureRow(
                icon: "bell.badge.fill",
                iconColor: .purple,
                title: "Transaction Monitoring",
                description: "Watch transactions and get real-time updates with Live Activities on your Lock Screen."
            )

            buildFeatureRow(
                icon: "lock.open.fill",
                iconColor: .orange,
                title: "Open Source",
                description: "Fully transparent codebase you can audit, contribute to, and trust, no hidden tracking."
            )
        }
    }

    private func buildFeatureRow(
        icon: String,
        iconColor: Color,
        title: LocalizedStringKey,
        description: LocalizedStringKey
    ) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title)
                .foregroundStyle(iconColor)
                .frame(width: 48, height: 48)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.body)
                    .fontWeight(.semibold)

                Text(description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    #if WALLET_ENABLED
    // MARK: - Disclaimer

    /// Credits Bitcoin Dev Kit, which powers the wallet feature.
    private func buildDisclaimer() -> some View {
        VStack(spacing: 4) {
            Text("Independent project powered by")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button {
                openURL(bdkURL)
            } label: {
                Text("Bitcoin Dev Kit")
                    .font(.caption)
                    .fontWeight(.medium)
            }
        }
        .padding(.bottom, 16)
    }
    #endif

    // MARK: - Continue button

    private func buildContinueButton() -> some View {
        Button(action: onContinue) {
            Text("Continue")
                .font(.headline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Color.accentColor)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

// MARK: - UserDefaults + welcome

extension UserDefaults {
    /// Key of the flag recording that the welcome screen was already shown.
    static let hasSeenWelcomeKey = "hasSeenWelcome"

    /// Whether the welcome screen was already shown (and dismissed) once.
    var hasSeenWelcome: Bool {
        get { bool(forKey: Self.hasSeenWelcomeKey) }
        set { set(newValue, forKey: Self.hasSeenWelcomeKey) }
    }
}
