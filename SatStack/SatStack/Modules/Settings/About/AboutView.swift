import SwiftUI

// MARK: - Factory

struct AboutViewFactory {
    /// Screen entry point, pushed by the Settings module.
    /// Returns a view that internally manages the lifecycle of its viewModel.
    static func build() -> some View {
        AboutEntry()
    }
}

// MARK: - Entry point (@StateObject owner)

/// Private view that holds the lifecycle of `viewModel`, ensuring it survives
/// re-renders from the parent.
private struct AboutEntry: View {
    @StateObject private var viewModel = AboutViewModel()

    var body: some View {
        AboutView(viewModel: viewModel)
    }
}

// MARK: - View

/// The app's name, version, build and network, with links to the source code
/// and to the open source acknowledgements.
struct AboutView<ViewModel: AboutViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: SettingsCoordinator

    init(viewModel: ViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        List {
            buildHeaderSection()
            buildBuildSection()
            buildLinksSection()
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: - Header

    private func buildHeaderSection() -> some View {
        Section {
            VStack(spacing: 8) {
                Image(systemName: "bitcoinsign.circle.fill")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(Color.orange)
                    .accessibilityHidden(true)
                Text(viewModel.uiState.appName)
                    .font(.title2)
                    .fontWeight(.bold)
                Text("Version \(viewModel.uiState.version) (\(viewModel.uiState.build))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Build

    private func buildBuildSection() -> some View {
        Section {
            LabeledContent("Version", value: viewModel.uiState.version)
            LabeledContent("Build", value: viewModel.uiState.build)
            LabeledContent("Network", value: viewModel.uiState.networkName)
        }
    }

    // MARK: - Links

    private func buildLinksSection() -> some View {
        Section {
            buildSourceCodeRow()
            buildOpenSourceRow()
        }
    }

    private func buildSourceCodeRow() -> some View {
        Link(destination: viewModel.uiState.sourceCodeURL) {
            buildLinkLabel(
                title: "Source Code",
                subtitle: "View the source code",
                systemImage: "chevron.left.forwardslash.chevron.right",
                trailingImage: "arrow.up.right"
            )
        }
        .foregroundStyle(.primary)
    }

    private func buildOpenSourceRow() -> some View {
        Button {
            coordinator.navigateToOpenSourceSoftware()
        } label: {
            buildLinkLabel(
                title: "Open Source Software",
                subtitle: "Acknowledgements",
                systemImage: "shippingbox.fill",
                trailingImage: "chevron.right"
            )
        }
        .foregroundStyle(.foreground)
    }

    private func buildLinkLabel(
        title: LocalizedStringKey,
        subtitle: LocalizedStringKey,
        systemImage: String,
        trailingImage: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(Color.accentColor)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: trailingImage)
                .foregroundStyle(.secondary)
                .font(.caption)
                .accessibilityHidden(true)
        }
    }
}
