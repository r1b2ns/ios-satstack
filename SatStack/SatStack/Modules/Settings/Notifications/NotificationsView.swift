import SwiftUI

// MARK: - Factory

struct NotificationsViewFactory {
    /// Screen entry point, pushed by the Settings module.
    /// Returns a view that internally manages the lifecycle of its viewModel.
    static func build() -> some View {
        NotificationsEntry()
    }
}

// MARK: - Entry point (@StateObject owner)

/// Private view that holds the lifecycle of `viewModel`, ensuring it survives
/// re-renders from the parent.
private struct NotificationsEntry: View {
    @StateObject private var viewModel = NotificationsViewModel()

    var body: some View {
        NotificationsView(viewModel: viewModel)
    }
}

// MARK: - View

/// Shows whether the app may send notifications. Before the app has asked, it offers
/// to allow them (the system prompt); afterwards it opens the app's notification
/// settings. The status is read again whenever the app returns to the foreground,
/// e.g. after the user changed it in Settings.
struct NotificationsView<ViewModel: NotificationsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    init(viewModel: ViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        List {
            buildStatusSection()
            buildActionSection()
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.refresh()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await viewModel.refresh() }
        }
    }

    // MARK: - Status

    private func buildStatusSection() -> some View {
        Section {
            buildStatusRow(viewModel.uiState.status)
        } header: {
            Text("Status")
        }
    }

    private func buildStatusRow(_ status: NotificationPermissionStatus) -> some View {
        HStack(spacing: 12) {
            Image(systemName: status.systemImage)
                .font(.title3)
                .foregroundStyle(statusColor(status))
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(status.title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                if !status.detail.isEmpty {
                    Text(status.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func statusColor(_ status: NotificationPermissionStatus) -> Color {
        switch status {
        case .allowed:                    return .green
        case .deliveredQuietly:           return .orange
        case .denied:                     return .red
        case .checking, .notDetermined:   return .secondary
        }
    }

    // MARK: - Action

    @ViewBuilder
    private func buildActionSection() -> some View {
        switch viewModel.uiState.status.action {
        case .requestPermission:
            buildAllowSection()
        case .openSettings:
            buildSettingsSection()
        case nil:
            EmptyView()
        }
    }

    private func buildAllowSection() -> some View {
        Section {
            Button {
                Task { await viewModel.requestPermission() }
            } label: {
                Text("Allow Notifications")
            }
            .disabled(viewModel.uiState.isRequestingPermission)
        }
    }

    private func buildSettingsSection() -> some View {
        Section {
            Button {
                guard let url = URL(string: UIApplication.openNotificationSettingsURLString) else { return }
                openURL(url)
            } label: {
                HStack {
                    Text("Open Notification Settings")
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
        } footer: {
            Text("Notification preferences are managed in the Settings app.")
        }
    }
}
