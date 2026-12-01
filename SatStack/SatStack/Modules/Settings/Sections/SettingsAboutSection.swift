import SwiftUI

/// Settings section about the app and Bitcoin: the About screen, the whitepaper,
/// the source code and the open source acknowledgements.
struct SettingsAboutSection: View {

    @EnvironmentObject private var coordinator: SettingsCoordinator

    var body: some View {
        Section("About") {
            buildAboutAppRow()
            buildBitcoinWhitepaperRow()
            buildProjectOnGitHubRow()
            buildOpenSourceRow()
        }
    }

    // MARK: - About the app

    private func buildAboutAppRow() -> some View {
        Button {
            coordinator.navigateToAbout()
        } label: {
            SettingsRowLabel(
                systemImage: "info.circle.fill",
                title: "About SatStack",
                subtitle: Text("Version and network")
            )
        }
        .foregroundStyle(.foreground)
    }

    // MARK: - Bitcoin Whitepaper

    private func buildBitcoinWhitepaperRow() -> some View {
        Button {
            coordinator.navigateToBitcoinWhitepaper()
        } label: {
            SettingsRowLabel(
                systemImage: "doc.text.fill",
                tint: Color.orange,
                title: "Bitcoin Whitepaper",
                subtitle: Text("By Satoshi Nakamoto")
            )
        }
        .foregroundStyle(.foreground)
    }

    // MARK: - Project on GitHub

    private func buildProjectOnGitHubRow() -> some View {
        Link(destination: ProjectLinks.sourceCode) {
            SettingsRowLabel(
                systemImage: "chevron.left.forwardslash.chevron.right",
                title: "Project on GitHub",
                subtitle: Text("View the source code"),
                accessory: .external
            )
        }
        .foregroundStyle(.primary)
    }

    // MARK: - Open Source Software

    private func buildOpenSourceRow() -> some View {
        Button {
            coordinator.navigateToOpenSourceSoftware()
        } label: {
            SettingsRowLabel(
                systemImage: "shippingbox.fill",
                title: "Open Source Software",
                subtitle: Text("Acknowledgements")
            )
        }
        .foregroundStyle(.foreground)
    }
}
