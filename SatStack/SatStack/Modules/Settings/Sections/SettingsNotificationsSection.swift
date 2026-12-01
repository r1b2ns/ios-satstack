import SwiftUI

/// Settings section with the push notification registration, opening the
/// Notifications screen.
struct SettingsNotificationsSection: View {

    let hasAPNsToken: Bool
    @EnvironmentObject private var coordinator: SettingsCoordinator

    var body: some View {
        Section("Notifications") {
            buildAPNsTokenIndicator()
        }
    }

    // MARK: - APNs indicator

    private func buildAPNsTokenIndicator() -> some View {
        Button {
            coordinator.navigateToNotifications()
        } label: {
            SettingsRowLabel(
                systemImage: hasAPNsToken ? "bell.badge.fill" : "bell.slash.fill",
                tint: hasAPNsToken ? Color.green : Color.secondary,
                title: "Push Notifications",
                subtitle: Text(hasAPNsToken ? "Registered" : "Not registered")
            )
        }
        .foregroundStyle(.foreground)
    }
}
