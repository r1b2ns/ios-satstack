import SwiftUI

// MARK: - Factory

struct NetworkStatusViewFactory {
    /// Screen entry point, pushed by the Settings module.
    /// Returns a view that internally manages the lifecycle of its viewModel.
    static func build() -> some View {
        NetworkStatusEntry()
    }
}

// MARK: - Entry point (@StateObject owner)

/// Private view that holds the lifecycle of `viewModel`, ensuring it survives
/// re-renders from the parent.
private struct NetworkStatusEntry: View {
    @StateObject private var viewModel = NetworkStatusViewModel()

    var body: some View {
        NetworkStatusView(viewModel: viewModel)
    }
}

// MARK: - View

/// Shows every network endpoint the app connects to with a live connection status indicator.
///
/// Each row displays the endpoint name, its URL, and a coloured circle:
/// - **Gray (pulsing)** — connectivity check in progress
/// - **Green** — connected successfully
/// - **Red** — unreachable
///
/// The circle becomes a symbol when "Differentiate Without Color" is on, and VoiceOver
/// reads the status in words.
struct NetworkStatusView<ViewModel: NetworkStatusViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    init(viewModel: ViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        List {
            buildEndpointsSection()
        }
        .navigationTitle("Network")
        .task {
            await viewModel.checkConnectivity()
        }
    }

    // MARK: - Section

    private func buildEndpointsSection() -> some View {
        Section {
            ForEach(viewModel.uiState.endpoints) { endpoint in
                buildEndpointRow(endpoint)
            }
        } header: {
            Text(NetworkConfig.networkName.capitalized)
        } footer: {
            buildLegend()
        }
    }

    private func buildLegend() -> some View {
        HStack(spacing: 20) {
            buildLegendItem(.connected)
            buildLegendItem(.disconnected)
            buildLegendItem(.checking)
        }
        .padding(.top, 4)
    }

    private func buildLegendItem(_ status: ConnectionStatus) -> some View {
        HStack(spacing: 6) {
            StatusDot(color: circleColor(for: status), symbol: status.symbolName, diameter: 8)
            Text(status.label)
                .font(.caption2)
        }
    }

    // MARK: - Row

    private func buildEndpointRow(_ endpoint: NetworkEndpoint) -> some View {
        HStack(spacing: 12) {
            buildEndpointLabels(endpoint)
            Spacer()
            buildStatusCircle(endpoint.status)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(endpoint.status.label))
    }

    // MARK: - Status circle

    private func buildStatusCircle(_ status: ConnectionStatus) -> some View {
        StatusDot(color: circleColor(for: status), symbol: status.symbolName, diameter: 10)
            .opacity(status == .checking ? 0.5 : 1)
            .animation(
                status == .checking
                    ? .easeInOut(duration: 0.8).repeatForever(autoreverses: true)
                    : .default,
                value: status == .checking
            )
    }

    // MARK: - Labels

    private func buildEndpointLabels(_ endpoint: NetworkEndpoint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(endpoint.name)
                .font(.subheadline)
                .fontWeight(.medium)

            #if DEBUG
            Text(endpoint.url)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            #endif
        }
    }

    // MARK: - Helpers

    private func circleColor(for status: ConnectionStatus) -> Color {
        switch status {
        case .checking:
            return .gray
        case .connected:
            return .green
        case .disconnected:
            return .red
        }
    }
}
