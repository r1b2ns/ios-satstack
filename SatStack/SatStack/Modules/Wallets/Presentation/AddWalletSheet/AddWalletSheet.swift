import SwiftUI

// MARK: - AddWalletSheetView

/// Bottom sheet that lets the user choose how to add a wallet.
///
/// Navigation:
/// - Initial list  → **Create**, **Import**, **SatsCard** (Bitcoin section)
///                 → **Lightning Wallet** (Lightning section)
/// - Create        → `SeedPhraseView` → `SeedVerificationView` — wallet saved only after
///                   the user re-enters three random words of the seed phrase
/// - Import        → `ImportWalletView` — BIP-39 phrase entry
/// - SatsCard      → `SatsCardView` — NFC-based SatsCard flow
/// - Lightning     → `LightningWalletView` — Lightning wallet placeholder
struct AddWalletSheetView<ViewModel: WalletsViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel

    @State private var showSeedPhrase = false
    @State private var showSeedVerification = false
    @State private var showImport = false
    @State private var showSatsCard = false
    @State private var showLightning = false
    @State private var isCreating = false
    @State private var creationResult: CreationResult?
    @State private var sheetDetent: PresentationDetent = .height(380)

    /// True whenever a child screen is pushed — used to expand the sheet.
    private var isNavigated: Bool {
        showSeedPhrase || showImport || showSatsCard || showLightning
    }

    var body: some View {
        NavigationStack {
            buildOptionList()
                .navigationTitle("Choose an option")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(isPresented: $showSeedPhrase) {
                    if let result = creationResult {
                        SeedPhraseView(words: result.words) {
                            showSeedVerification = true
                        }
                        .navigationDestination(isPresented: $showSeedVerification) {
                            // The wallet only becomes usable once the backup is proven.
                            SeedVerificationView(verification: result.verification) {
                                Task { await viewModel.addWallet(result.wallet) }
                            }
                        }
                    }
                }
                .navigationDestination(isPresented: $showImport) {
                    ImportWalletView(viewModel: viewModel)
                }
                .navigationDestination(isPresented: $showSatsCard) {
                    SatsCardView()
                }
                .navigationDestination(isPresented: $showLightning) {
                    LightningWalletView()
                }
                .onChange(of: isNavigated) { _, navigated in
                    sheetDetent = navigated ? .large : .height(380)
                }
        }
        .alert("Couldn't Add Wallet", isPresented: $viewModel.uiState.isPresentingAddWalletError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.uiState.addWalletErrorMessage ?? "")
        }
        .presentationDetents([.height(380), .large], selection: $sheetDetent)
        .presentationDragIndicator(.visible)
    }

    // MARK: - Option list

    private func buildOptionList() -> some View {
        List {
            Section {
                ForEach(BitcoinOption.allCases, id: \.self) { option in
                    buildBitcoinRow(option)
                }
            }

            Section("Lightning") {
                buildLightningRow()
            }
        }
        .listStyle(.insetGrouped)
        .alert("Couldn't Create Wallet", isPresented: $viewModel.uiState.isPresentingWalletCreationError) {
            Button("Try Again") {
                Task { await createWallet() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(viewModel.uiState.walletCreationErrorMessage ?? "")
        }
    }

    private func buildBitcoinRow(_ option: BitcoinOption) -> some View {
        Button {
            handleSelection(option)
        } label: {
            HStack(spacing: 14) {
                buildLeadingIcon(systemName: option.icon, color: option.iconColor)
                Text(option.title)
                    .foregroundStyle(.primary)
                Spacer()
                buildTrailingIndicator(isLoading: isCreating && option == .create)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isCreating)
    }

    private func buildLightningRow() -> some View {
        Button {
            showLightning = true
        } label: {
            HStack(spacing: 14) {
                buildLeadingIcon(systemName: "bolt.fill", color: .yellow)
                Text("Lightning Wallet")
                    .foregroundStyle(.primary)
                Spacer()
                buildTrailingIndicator(isLoading: false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func buildLeadingIcon(systemName: String, color: Color) -> some View {
        Image(systemName: systemName)
            .font(.title3)
            .foregroundStyle(color)
            .frame(width: 32, alignment: .center)
            .accessibilityHidden(true)
    }

    private func buildTrailingIndicator(isLoading: Bool) -> some View {
        Group {
            if isLoading {
                ProgressView()
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .fontWeight(.semibold)
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }

    // MARK: - Actions

    private func handleSelection(_ option: BitcoinOption) {
        switch option {
        case .create:   Task { await createWallet() }
        case .import:   showImport = true
        case .satsCard: showSatsCard = true
        }
    }

    /// Failures are surfaced by the view model through `uiState.walletCreationErrorMessage`.
    @MainActor
    private func createWallet() async {
        isCreating = true
        if let result = await viewModel.createWallet(), case .seedPhrase(let words) = result.backup.kind {
            creationResult = CreationResult(
                words: words,
                wallet: result.wallet,
                verification: SeedPhraseVerification(words: words)
            )
            showSeedPhrase = true
        }
        isCreating = false
    }
}

// MARK: - BitcoinOption

private enum BitcoinOption: CaseIterable {
    case create
    case `import`
    case satsCard

    var title: LocalizedStringResource {
        switch self {
        case .create:   return "New Wallet"
        case .import:   return "Import"
        case .satsCard: return "SatsCard"
        }
    }

    var icon: String {
        switch self {
        case .create:   return "plus.circle.fill"
        case .import:   return "arrow.down.circle.fill"
        case .satsCard: return "creditcard.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .create:   return .orange
        case .import:   return .blue
        case .satsCard: return .purple
        }
    }
}

// MARK: - CreationResult

private struct CreationResult {
    let words: [String]
    let wallet: Wallet
    /// Created once per wallet so the asked positions stay stable across re-renders.
    let verification: SeedPhraseVerification
}
