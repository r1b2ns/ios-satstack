import SwiftUI

// MARK: - WalletSettingsSheet

/// Sheet presented when the user taps the gear icon on a selected wallet.
///
/// Options:
/// - **Change Name** — dismisses the sheet and triggers the rename alert
/// - **Backup** — after device-owner authentication, loads the seed phrase from the Keychain
///   and navigates to `SeedPhraseView` in read-only mode; the phrase is dropped again when
///   the backup screen closes
/// - **Delete** — after device-owner authentication removes the wallet. A seed wallet
///   holding (or possibly holding) funds shows its balance and requires an explicit
///   "I have my seed phrase backed up" confirmation; any other wallet a confirmation alert.
struct WalletSettingsSheet<ViewModel: WalletsViewModelProtocol>: View {

    let wallet: Wallet
    @ObservedObject var viewModel: ViewModel

    @Environment(\.dismiss) private var dismiss

    @State private var showBackup = false
    @State private var showDeleteAlert = false
    @State private var showDeleteConfirmation = false
    @State private var isSeedBackupConfirmed = false
    @State private var sheetDetent: PresentationDetent = .medium

    var body: some View {
        NavigationStack {
            buildOptionList()
                .navigationTitle(wallet.name)
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(isPresented: $showBackup) {
                    buildBackupView()
                }
                .navigationDestination(isPresented: $showDeleteConfirmation) {
                    buildDeleteConfirmationView()
                }
                .alert("Delete Wallet", isPresented: $showDeleteAlert) {
                    buildDeleteAlertActions()
                } message: {
                    Text("Are you sure you want to delete \"\(wallet.name)\"? This action cannot be undone.")
                }
        }
        .alert("Authentication Required", isPresented: $viewModel.uiState.isPresentingAuthenticationError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.uiState.authenticationErrorMessage ?? "")
        }
        .alert("Seed Phrase Unavailable", isPresented: $viewModel.uiState.isPresentingSeedBackupError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.uiState.seedBackupErrorMessage ?? "")
        }
        .presentationDetents([.medium, .large], selection: $sheetDetent)
        .presentationDragIndicator(.visible)
        .onChange(of: showBackup) { _, navigated in
            sheetDetent = navigated ? .large : .medium
            if !navigated {
                viewModel.hideSeedBackup()
            }
        }
        .onDisappear {
            viewModel.hideSeedBackup()
        }
        .onChange(of: showDeleteConfirmation) { _, navigated in
            sheetDetent = navigated ? .large : .medium
            if !navigated {
                isSeedBackupConfirmed = false
            }
        }
    }

    // MARK: - Option list

    private func buildOptionList() -> some View {
        List {
            Section {
                buildOptionRow(
                    icon: "pencil",
                    iconColor: .blue,
                    title: "Change Name"
                ) {
                    dismiss()
                    viewModel.showRenameAlert()
                }
                
                if wallet.hasSeedPhrase {
                    buildOptionRow(
                        icon: "key.fill",
                        iconColor: .orange,
                        title: "Backup"
                    ) {
                        Task {
                            if await viewModel.revealSeedBackup(for: wallet.id) {
                                showBackup = true
                            }
                        }
                    }
                }
                
                buildOptionRow(
                    icon: "arrow.triangle.2.circlepath",
                    iconColor: .purple,
                    title: "Force Full Scan"
                ) {
                    dismiss()
                    viewModel.forceFullScan()
                }
            }
            
            buildAddressTypeSection()

            Section {
                buildOptionRow(
                    icon: "trash.fill",
                    iconColor: .red,
                    title: "Delete",
                    titleColor: .red,
                    shouldShowChevron: false
                ) {
                    if viewModel.requiresSeedBackupConfirmation(toDelete: wallet.id) {
                        showDeleteConfirmation = true
                    } else {
                        showDeleteAlert = true
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// For watch-only extended public keys: which addresses are tracked.
    @ViewBuilder
    private func buildAddressTypeSection() -> some View {
        if !wallet.hasSeedPhrase, !wallet.isAddressWallet, let key = wallet.descriptor {
            Section {
                LabeledContent(
                    "Address Type",
                    value: XpubScriptType.resolved(forKey: key, chosen: wallet.xpubScriptType).title
                )
            } footer: {
                if wallet.xpubScriptType == nil, XpubScriptType.requiresChoice(forKey: key) {
                    Text("This xpub was imported before its address type could be chosen, so it keeps using Legacy addresses. If your wallet uses another type, import the xpub again and choose it.")
                }
            }
        }
    }

    private func buildOptionRow(
        icon: String,
        iconColor: Color,
        title: LocalizedStringKey,
        titleColor: Color = .primary,
        shouldShowChevron: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.title3)
                    .foregroundStyle(iconColor)
                    .frame(width: 32, alignment: .center)
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(titleColor)
                Spacer()
                if shouldShowChevron {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Backup view

    @ViewBuilder
    private func buildBackupView() -> some View {
        if let words = viewModel.uiState.seedBackupWords {
            SeedPhraseView(
                words: words,
                showConfirmButton: false,
                onConfirm: {}
            )
        }
    }

    // MARK: - Delete alert actions

    @ViewBuilder
    private func buildDeleteAlertActions() -> some View {
        Button("Yes", role: .destructive) {
            Task {
                if await viewModel.deleteWallet(id: wallet.id, seedBackupConfirmed: false) {
                    dismiss()
                }
            }
        }
        Button("Cancel", role: .cancel) {}
    }

    // MARK: - Funded wallet delete confirmation

    /// Shown instead of the alert when the wallet has a seed phrase and funds:
    /// states the balance and only enables deletion once the user confirms the backup.
    private func buildDeleteConfirmationView() -> some View {
        List {
            Section {
                Label(
                    "Deleting this wallet removes its keys from this device. Only your seed phrase can restore access to these funds.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.subheadline)
                .foregroundStyle(.primary)
            }

            buildDeleteBalanceSection()

            Section {
                Toggle("I have my seed phrase backed up", isOn: $isSeedBackupConfirmed)
            }

            Section {
                buildConfirmDeleteButton()
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Delete Wallet")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func buildDeleteBalanceSection() -> some View {
        Section {
            BalanceDisplayFormatView(sats: viewModel.uiState.walletBalances[wallet.id] ?? wallet.balanceSats)
                .font(.title3)
                .fontWeight(.semibold)
                .monospacedDigit()
        } header: {
            Text("Balance")
        } footer: {
            if viewModel.uiState.walletSyncStates[wallet.id] != .synced {
                Text("Last known balance. The wallet may hold more until it finishes syncing.")
            }
        }
    }

    private func buildConfirmDeleteButton() -> some View {
        Button(role: .destructive) {
            Task {
                if await viewModel.deleteWallet(id: wallet.id, seedBackupConfirmed: isSeedBackupConfirmed) {
                    dismiss()
                }
            }
        } label: {
            Text("Delete Wallet")
                .fontWeight(.semibold)
                .frame(maxWidth: .infinity)
        }
        .disabled(!isSeedBackupConfirmed)
    }
}
