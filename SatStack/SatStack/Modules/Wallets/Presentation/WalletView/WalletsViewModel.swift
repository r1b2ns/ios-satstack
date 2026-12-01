import Combine
import Foundation
import UserNotifications

/// Wrapper for persisting a wallet's transaction list to SwiftData.
struct WalletTransactionList: Codable {
    let walletId: UUID
    let transactions: [WalletTransaction]

    /// Storage id of the cached transaction list of a wallet.
    static func storageId(for walletId: UUID) -> String { "txs_\(walletId.uuidString)" }
}

// MARK: - WalletSyncState

/// Lifecycle state of an on-chain wallet synchronisation.
enum WalletSyncState: Equatable {

    /// Sync has not been triggered yet for this session.
    case idle

    /// Waiting in the sequential sync queue — another wallet is syncing first.
    case queued

    /// An incremental sync is currently running.
    /// `progress` is `nil` for indeterminate or `0.0–1.0` for determinate progress.
    case syncing(progress: Double?)

    /// A full BIP-84 scan is running; `count` is the number of scripts inspected so far.
    case fullScanning(count: UInt64)

    /// The last sync completed successfully.
    case synced

    /// The last sync failed with the given reason.
    case failed(String)

    /// Convenience check for any syncing variant.
    var isSyncing: Bool {
        switch self {
        case .syncing, .fullScanning: return true
        default: return false
        }
    }

    /// True when the wallet is either queued or actively syncing/scanning.
    var isBusy: Bool {
        switch self {
        case .queued, .syncing, .fullScanning: return true
        default: return false
        }
    }
}

// MARK: - WalletKeyIssue

/// Why a stored wallet's seed phrase or descriptor is not loaded from the Keychain.
///
/// Such a wallet is kept — never deleted automatically — but it is not synced and
/// cannot receive or send until its keys are available again.
enum WalletKeyIssue: Equatable {

    /// The Keychain could not be read, usually because the device is locked.
    /// Loading is retried when the app becomes active again.
    case unavailable

    /// The wallet record exists but the Keychain holds no seed phrase or descriptor
    /// for it. The wallet can only be used again by importing it once more.
    case missing

    /// Explanation shown to the user.
    var message: String {
        switch self {
        case .unavailable:
            return String(localized: "This wallet's keys can't be read right now, usually because the device is locked. SatStack tries again when you return to the app.")
        case .missing:
            return String(localized: "This wallet's keys are missing from this device, so it can't sync, receive or send. Import it again with its seed phrase, xpub or address. This entry stays until you delete it.")
        }
    }
}

// MARK: - WalletPersistenceError

/// Errors thrown while saving a new wallet.
enum WalletPersistenceError: LocalizedError {

    /// The wallet has neither a seed phrase nor a descriptor to store.
    case missingSecret

    /// The Keychain did not return the secret that was just written.
    case secretVerificationFailed

    /// The wallet was not added; `reason` describes the underlying failure.
    case notSaved(reason: String)

    var errorDescription: String? {
        switch self {
        case .missingSecret:
            return String(localized: "This wallet has no seed phrase or descriptor to store.")
        case .secretVerificationFailed:
            return String(localized: "The Keychain did not return the value that was saved.")
        case .notSaved(let reason):
            return String(localized: "The wallet could not be saved securely on this device, so it was not added. \(reason)")
        }
    }
}

// MARK: - WalletsViewModelProtocol

protocol WalletsViewModelProtocol: ObservableObject {
    var uiState: WalletsUiState { get set }
    func showAddWallet()

    /// The add button: shows the add-wallet sheet, first presenting the notification
    /// permission sheet when the app has not asked for permission yet.
    func requestAddWallet() async

    /// The permission sheet's Allow button: asks for notification permission, registers
    /// for push notifications when it is granted, then continues to the add-wallet sheet.
    func allowNotifications() async

    /// The permission sheet's Skip button: continues to the add-wallet sheet without asking.
    func skipNotificationPermission()

    func selectWallet(_ id: UUID)
    func deselectWallet()
    func showRenameAlert()
    func showWalletSettings()
    func updateWalletName(id: UUID, name: String)

    /// Stores a newly created wallet (its secret in the Keychain, verified, then its
    /// record) and shows it. On failure nothing is added and
    /// `uiState.addWalletErrorMessage` explains why.
    func addWallet(_ wallet: Wallet) async

    /// Presents the import screen on its own, to re-import a wallet whose keys are missing.
    func showReimportWallet()

    /// Reads the Keychain again for wallets whose keys could not be read
    /// (e.g. while the device was locked) and syncs those that recover.
    func reloadUnavailableWalletKeys() async

    /// True when deleting the wallet must first be confirmed with "I have my seed phrase
    /// backed up": it has a seed phrase and a balance that is non-zero or not yet synced.
    func requiresSeedBackupConfirmation(toDelete id: UUID) -> Bool

    /// Asks the device owner to authenticate, then deletes the wallet and its keys.
    /// - Parameter seedBackupConfirmed: Whether the user confirmed having the seed phrase
    ///   backed up. Required when `requiresSeedBackupConfirmation(toDelete:)` is `true`.
    /// - Returns: `true` when the wallet was deleted.
    @discardableResult
    func deleteWallet(id: UUID, seedBackupConfirmed: Bool) async -> Bool

    /// Asks the device owner to authenticate, then reads the wallet's seed phrase from
    /// the Keychain into `uiState.seedBackupWords` for the backup screen.
    /// - Returns: `true` when the seed phrase is loaded and may be displayed. On a read
    ///   failure `uiState.seedBackupErrorMessage` explains why.
    func revealSeedBackup(for id: UUID) async -> Bool

    /// Drops the seed phrase loaded by `revealSeedBackup(for:)`. Call it when the backup
    /// screen goes away.
    func hideSeedBackup()

    /// Generates a new BIP-39 wallet via the service. Caller must show the seed
    /// phrase and then call `addWallet(_:)` on confirm.
    /// - Returns: `nil` on failure, with `uiState.walletCreationErrorMessage` explaining why.
    func createWallet() async -> WalletCreationResult?

    /// Detects the input type (seed phrase, xpub, or Bitcoin address), validates
    /// it with the wallet service, checks for duplicates, and persists — all in one step.
    /// A plain `xpub`/`tpub` is tracked with `uiState.importScriptType`.
    func importWallet(input: String) async throws

    /// Syncs all wallets sequentially. Called on first load.
    func syncAllWallets() async

    /// Forces a full scan on all wallets sequentially. Called on pull-to-refresh.
    func fullScanAllWallets() async

    /// Forces a full re-scan of the currently selected wallet, bypassing
    /// the incremental sync and cooldown.
    func forceFullScan()

    /// Gets the next unused receive address for the selected wallet and presents
    /// the receive sheet with a QR code. On failure the sheet shows
    /// `uiState.receiveAddressErrorMessage`; calling this again retries.
    func showReceiveAddress()

    /// Presents the send-bitcoin sheet for the currently selected wallet.
    func showSendSheet()
}

// MARK: - WalletsUiState

struct WalletsUiState {

    /// Ordered list of wallets — empty until `loadWallets()` completes.
    var wallets: [Wallet] = []

    /// Non-nil while a wallet is selected (detail mode).
    var selectedWalletId: UUID? = nil

    /// Controls whether the "Add Wallet" sheet is presented.
    var isPresentingAddSheet: Bool = false

    /// Controls whether the notification permission sheet is presented.
    var isPresentingNotificationPermission: Bool = false

    /// Controls whether the wallet settings sheet is presented.
    var isPresentingWalletSettings: Bool = false

    /// Controls whether the rename alert is presented.
    var isPresentingRenameAlert: Bool = false

    /// Editable text shown in the rename alert text field.
    var renameText: String = ""

    /// Transactions for the selected wallet — empty until the sync completes.
    var transactions: [WalletTransaction] = []

    /// Live balance for the currently selected wallet in satoshis, pending coins included.
    /// `nil` means the balance has not been fetched yet (loading state).
    var selectedWalletBalanceSats: UInt64? = nil

    /// Per-wallet balances in satoshis — everything each wallet holds, pending coins
    /// included — populated by the background sync and by detail-view syncs. The pending
    /// part is in each wallet's `pendingSats`.
    var walletBalances: [UUID: UInt64] = [:]

    /// Per-wallet sync lifecycle state. Updated by both background sync
    /// (on launch) and the detail-view sync (on wallet selection).
    var walletSyncStates: [UUID: WalletSyncState] = [:]

    /// True while the initial wallet list is being loaded.
    var isLoadingWallets: Bool = false

    /// True while transactions for the selected wallet are being fetched.
    var isLoadingTransactions: Bool = false

    /// Controls whether the receive-address sheet is presented.
    var isPresentingReceiveSheet: Bool = false

    /// The derived receive address for the selected wallet, or `nil` while loading.
    var receiveAddress: String? = nil

    /// Non-nil when the receive address could not be derived. The receive sheet then
    /// shows it with Try Again and Close instead of loading forever.
    var receiveAddressErrorMessage: String? = nil

    /// Controls whether the send-bitcoin sheet is presented.
    var isPresentingSendSheet: Bool = false

    /// Total wallet balance in BTC, computed by summing all persisted wallets.
    /// `nil` until the first successful fetch from SwiftData.
    var totalWalletBalanceBTC: Double? = nil

    /// Total wallet balance in satoshis, computed by summing all per-wallet balances.
    /// `nil` until the first successful fetch from SwiftData.
    var totalWalletBalanceSats: UInt64? = nil

    /// Non-nil when a sync error should be shown to the user.
    var syncErrorMessage: String? = nil

    /// Controls whether the sync-error alert is presented.
    var isPresentingSyncError: Bool {
        get { syncErrorMessage != nil }
        set { if !newValue { syncErrorMessage = nil } }
    }

    /// Non-nil when a protected action was refused because the device owner
    /// cannot be verified (e.g. no device passcode).
    var authenticationErrorMessage: String? = nil

    /// Controls whether the authentication-error alert is presented.
    var isPresentingAuthenticationError: Bool {
        get { authenticationErrorMessage != nil }
        set { if !newValue { authenticationErrorMessage = nil } }
    }

    /// The seed phrase shown on the backup screen, loaded from the Keychain only while that
    /// screen is open (`revealSeedBackup(for:)` / `hideSeedBackup()`). Seed phrases are
    /// otherwise never kept in memory.
    var seedBackupWords: [String]? = nil

    /// Non-nil when the seed phrase could not be read for the backup screen.
    var seedBackupErrorMessage: String? = nil

    /// Controls whether the seed-backup error alert is presented.
    var isPresentingSeedBackupError: Bool {
        get { seedBackupErrorMessage != nil }
        set { if !newValue { seedBackupErrorMessage = nil } }
    }

    /// Wallets whose seed phrase or descriptor could not be loaded from the Keychain.
    var walletKeyIssues: [UUID: WalletKeyIssue] = [:]

    /// Controls whether the import screen is presented on its own (re-import flow).
    var isPresentingImportSheet: Bool = false

    /// Script type picked on the import screen for a plain `xpub`/`tpub`, whose prefix
    /// does not say which addresses it was used with.
    var importScriptType: XpubScriptType = .importDefault

    /// Non-nil when adding a wallet failed, e.g. because its secret could not be stored.
    var addWalletErrorMessage: String? = nil

    /// Controls whether the add-wallet error alert is presented.
    var isPresentingAddWalletError: Bool {
        get { addWalletErrorMessage != nil }
        set { if !newValue { addWalletErrorMessage = nil } }
    }

    /// Non-nil when generating a new wallet failed.
    var walletCreationErrorMessage: String? = nil

    /// Controls whether the wallet-creation error alert is presented.
    var isPresentingWalletCreationError: Bool {
        get { walletCreationErrorMessage != nil }
        set { if !newValue { walletCreationErrorMessage = nil } }
    }
}

// MARK: - WalletsViewModel

final class WalletsViewModel: WalletsViewModelProtocol {

    @Published var uiState: WalletsUiState = .init()

    /// Sync orchestration — owns the `WalletServiceProtocol`, task tracking,
    /// cooldown logic, and sequential Electrum connection management.
    private let syncManager: any WalletSyncManagerProtocol

    /// Service used exclusively for wallet lifecycle operations (create / import).
    /// Sync operations are delegated to the `syncManager`.
    private let walletLifecycleService: any WalletServiceProtocol

    /// Persistent storage backend for non-sensitive wallet data and cached transactions.
    private let swiftDataStorage: any PersistentStorable

    /// Secure storage for sensitive fields (`mnemonicPhrase`, `descriptor`).
    private let keychainStorage: SecretStorable

    /// Holds the marker of the post-install Keychain cleanup (see `removeSecretsLeftByEarlierInstall`).
    private let userDefaults: UserDefaults

    /// Verifies the device owner before revealing a seed phrase or deleting a wallet.
    private let authenticator: DeviceOwnerAuthenticating

    /// Reads and requests the app's notification permission, asked for before the
    /// first wallet is added.
    private let notificationAuthorizer: NotificationAuthorizing

    /// Combine subscriptions for sync event observation.
    private var cancellables = Set<AnyCancellable>()

    /// Wallets whose `addWallet` call is still saving. A repeated confirmation is ignored,
    /// so its failure can never roll back the secret of a wallet that was saved.
    private var walletIdsBeingAdded = Set<UUID>()

    /// Wallets inside `saveNewWallet`: their secret may already be in the Keychain while
    /// their record is not saved yet.
    private var walletIdsBeingSaved = Set<UUID>()

    @MainActor
    init(
        syncManager: any WalletSyncManagerProtocol = WalletSyncManager.shared,
        walletLifecycleService: any WalletServiceProtocol = WalletSyncManager.makeWalletService(),
        swiftDataStorage: any PersistentStorable = SwiftDataStorable.shared,
        keychainStorage: SecretStorable = KeychainStorable.shared,
        authenticator: DeviceOwnerAuthenticating = DeviceOwnerAuthenticator(),
        userDefaults: UserDefaults = .standard,
        notificationAuthorizer: NotificationAuthorizing = SystemNotificationAuthorizer()
    ) {
        self.syncManager = syncManager
        self.walletLifecycleService = walletLifecycleService
        self.swiftDataStorage = swiftDataStorage
        self.keychainStorage = keychainStorage
        self.authenticator = authenticator
        self.userDefaults = userDefaults
        self.notificationAuthorizer = notificationAuthorizer
        subscribeSyncEvents()
        observeSyncModeChange()
        Task { @MainActor in await self.loadWallets() }
        Task { @MainActor in await self.fetchWalletBalance() }
    }

    // MARK: - Sync event subscription

    private func subscribeSyncEvents() {
        syncManager.syncEvents
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                Task { @MainActor in
                    self?.handleSyncEvent(event)
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Sync mode change observation

    private func observeSyncModeChange() {
        NotificationCenter.default.publisher(for: .syncModeDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.syncManager.reloadServices()

                // Trigger a full scan/recovery on all wallets after the mode change.
                Task { @MainActor in
                    await self.fullScanAllWallets()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Actions

    func showAddWallet() {
        uiState.importScriptType = .importDefault
        uiState.isPresentingAddSheet = true
    }

    @MainActor
    func requestAddWallet() async {
        if await notificationAuthorizer.authorizationStatus() == .notDetermined {
            uiState.isPresentingNotificationPermission = true
        } else {
            showAddWallet()
        }
    }

    @MainActor
    func allowNotifications() async {
        do {
            let granted = try await notificationAuthorizer.requestAuthorization()
            Log.print.info("[Wallets] Notification permission \(granted ? "granted" : "not granted")")
            if granted {
                notificationAuthorizer.registerForRemoteNotifications()
            }
        } catch {
            Log.print.error("[Wallets] Notification permission request failed: \(error.localizedDescription)")
        }
        uiState.isPresentingNotificationPermission = false
        showAddWallet()
    }

    func skipNotificationPermission() {
        uiState.isPresentingNotificationPermission = false
        showAddWallet()
    }

    func showWalletSettings() {
        uiState.isPresentingWalletSettings = true
    }

    func selectWallet(_ id: UUID) {
        uiState.selectedWalletId = id
        guard let wallet = uiState.wallets.first(where: { $0.id == id }) else { return }

        // Show last known balance immediately.
        uiState.selectedWalletBalanceSats = uiState.walletBalances[wallet.id]

        Task { @MainActor in
            // Load cached transactions so the user sees something while the
            // network sync runs. Only show the loading spinner if there is
            // no cached data at all.
            let cachedTxs = await self.loadCachedTransactions(for: wallet.id)
            self.uiState.transactions = cachedTxs
            self.uiState.isLoadingTransactions = cachedTxs.isEmpty

            // If the wallet is already queued or syncing (e.g. from a batch
            // full scan), let the batch handle it — don't start a separate sync.
            let currentState = self.uiState.walletSyncStates[wallet.id]
            guard currentState?.isBusy != true else { return }

            // Without its keys the wallet cannot be loaded; the detail view explains why.
            guard self.uiState.walletKeyIssues[wallet.id] == nil else {
                self.uiState.isLoadingTransactions = false
                return
            }

            // Start the Live Activity for this single-wallet sync.
            BackgroundSyncManager.shared.beginSync(
                totalWallets: 1,
                walletNames: [wallet.id: wallet.name],
                syncEvents: self.syncManager.syncEvents,
            )

            // Delegate the actual sync to the manager.
            await self.syncManager.syncSelectedWallet(wallet)
        }
    }

    func deselectWallet() {
        uiState.selectedWalletId = nil
        uiState.transactions = []
        uiState.selectedWalletBalanceSats = nil
    }

    func showRenameAlert() {
        guard let id = uiState.selectedWalletId,
              let wallet = uiState.wallets.first(where: { $0.id == id }) else { return }
        uiState.renameText = wallet.name
        uiState.isPresentingRenameAlert = true
    }

    func updateWalletName(id: UUID, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty,
              let index = uiState.wallets.firstIndex(where: { $0.id == id }) else { return }
        uiState.wallets[index].name = trimmed
        Task { await persistWalletRecord(uiState.wallets[index]) }
    }

    @MainActor
    func addWallet(_ wallet: Wallet) async {
        guard !uiState.wallets.contains(where: { $0.id == wallet.id }),
              walletIdsBeingAdded.insert(wallet.id).inserted else { return }
        defer { walletIdsBeingAdded.remove(wallet.id) }

        do {
            try await saveNewWallet(wallet)
            didAddWallet(wallet)
        } catch {
            uiState.addWalletErrorMessage = error.localizedDescription
        }
    }

    /// Shows a wallet that has just been saved and starts its first sync. Its seed phrase,
    /// now in the Keychain, is not kept: it is read again only when needed.
    @MainActor
    private func didAddWallet(_ wallet: Wallet) {
        var wallet = wallet
        wallet.mnemonicPhrase = nil
        uiState.wallets.append(wallet)
        uiState.isPresentingAddSheet = false
        uiState.isPresentingImportSheet = false
        syncManager.syncNewWallet(wallet)
    }

    func showReimportWallet() {
        uiState.importScriptType = .importDefault
        uiState.isPresentingImportSheet = true
    }

    @MainActor
    func reloadUnavailableWalletKeys() async {
        let ids = uiState.walletKeyIssues.filter { $0.value == .unavailable }.map(\.key)
        guard !ids.isEmpty else { return }

        var recovered: [Wallet] = []
        for id in ids {
            guard let index = uiState.wallets.firstIndex(where: { $0.id == id }) else { continue }
            var wallet = uiState.wallets[index]
            let issue = loadSecrets(into: &wallet)
            uiState.wallets[index] = wallet
            setKeyIssue(issue, for: id)
            if issue == nil {
                recovered.append(wallet)
            }
        }

        if !recovered.isEmpty {
            Log.print.info("Keys loaded for \(recovered.count) wallet(s) after an earlier Keychain read failure.")
            await syncWallets(recovered)
        }
    }

    func requiresSeedBackupConfirmation(toDelete id: UUID) -> Bool {
        guard let wallet = uiState.wallets.first(where: { $0.id == id }),
              wallet.hasSeedPhrase else { return false }
        // Until a sync confirms it, a zero balance may just be stale — treat it as funded.
        let isBalanceConfirmed = uiState.walletSyncStates[id] == .synced
        let balanceSats = uiState.walletBalances[id] ?? wallet.balanceSats
        return balanceSats > 0 || !isBalanceConfirmed
    }

    @MainActor
    @discardableResult
    func deleteWallet(id: UUID, seedBackupConfirmed: Bool) async -> Bool {
        guard uiState.wallets.contains(where: { $0.id == id }) else { return false }
        guard seedBackupConfirmed || !requiresSeedBackupConfirmation(toDelete: id) else {
            Log.print.warning("Refusing to delete a funded wallet without a confirmed seed phrase backup.")
            return false
        }
        guard await authenticateDeviceOwner(reason: String(localized: "Authenticate to delete this wallet.")) else {
            return false
        }

        syncManager.cancelSync(for: id)

        uiState.wallets.removeAll { $0.id == id }
        uiState.selectedWalletId = nil
        uiState.transactions = []
        uiState.isPresentingWalletSettings = false
        uiState.walletSyncStates.removeValue(forKey: id)
        uiState.walletBalances.removeValue(forKey: id)
        uiState.walletKeyIssues.removeValue(forKey: id)
        uiState.seedBackupWords = nil
        Task {
            await removePersistedWallet(id: id)
            await removePersistedTransactions(for: id)
            await removeWalletData(for: id)
        }
        return true
    }

    @MainActor
    func revealSeedBackup(for id: UUID) async -> Bool {
        guard uiState.wallets.contains(where: { $0.id == id && $0.hasSeedPhrase }),
              await authenticateDeviceOwner(reason: String(localized: "Authenticate to view your seed phrase.")) else {
            return false
        }
        do {
            guard let phrase = try keychainStorage.string(forKey: Self.mnemonicKey(for: id)) else {
                throw WalletServiceError.backupUnavailable
            }
            uiState.seedBackupWords = phrase.components(separatedBy: " ")
            return true
        } catch {
            Log.print.error("Seed phrase could not be read for the backup screen: \(error.localizedDescription)")
            uiState.seedBackupErrorMessage = String(localized: "The seed phrase could not be read from the Keychain. \(error.localizedDescription)")
            return false
        }
    }

    func hideSeedBackup() {
        uiState.seedBackupWords = nil
    }

    /// Runs device-owner authentication, surfacing an alert when it cannot be performed.
    @MainActor
    private func authenticateDeviceOwner(reason: String) async -> Bool {
        switch await authenticator.authenticate(reason: reason) {
        case .authenticated:
            return true
        case .denied:
            Log.print.warning("Device owner authentication denied.")
            return false
        case .unavailable:
            uiState.authenticationErrorMessage = DeviceOwnerAuthenticationResult.unavailableMessage
            return false
        }
    }

    @MainActor
    func createWallet() async -> WalletCreationResult? {
        do {
            var result = try await walletLifecycleService.createNewWallet()
            result.wallet.name = String(localized: "My Wallet \(uiState.wallets.count + 1)")
            return result
        } catch {
            Log.print.error("Wallet creation failed: \(error.localizedDescription)")
            uiState.walletCreationErrorMessage = String(localized: "A new wallet could not be created. \(error.localizedDescription)")
            return nil
        }
    }

    /// True when `importWallet(input:)` treats the trimmed `input` as a Bitcoin address.
    ///
    /// BDK decides, on any network — so a signet `m…`/`n…`/`2…` address is recognised, and
    /// an address of the other network gets a precise error instead of a seed phrase one.
    /// A single word that starts like a bech32 address counts too, so a mistyped one is
    /// reported as an invalid address.
    static func isAddressInput(_ trimmed: String) -> Bool {
        if BDKWalletService.isBitcoinAddress(BDKWalletService.normalizedAddress(trimmed)) {
            return true
        }
        let lowercased = trimmed.lowercased()
        return !trimmed.contains(where: \.isWhitespace)
            && ["bc1", "tb1", "bcrt1"].contains { lowercased.hasPrefix($0) }
    }

    /// True when `importWallet(input:)` treats the trimmed `input` as an extended public key.
    static func isExtendedKeyInput(_ trimmed: String) -> Bool {
        Wallet.extendedKeyPrefixes.contains { trimmed.hasPrefix($0) }
    }

    /// True when `importWallet(input:)` would treat `input` as a seed phrase,
    /// i.e. it is neither an address nor an extended public key.
    static func isSeedPhraseInput(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return !isAddressInput(trimmed) && !isExtendedKeyInput(trimmed)
    }

    @MainActor
    func importWallet(input: String) async throws {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)

        let source: WalletImportSource

        if Self.isAddressInput(trimmed) {
            let address = BDKWalletService.normalizedAddress(trimmed)
            guard !uiState.wallets.contains(where: { $0.descriptor == address }) else {
                throw WalletServiceError.invalidImportSource(String(localized: "This address is already imported."))
            }
            source = .address(address)
        } else if Self.isExtendedKeyInput(trimmed) {
            let scriptType = XpubScriptType.implied(byKey: trimmed) ?? uiState.importScriptType
            // The same key tracked with another script type is a different set of addresses,
            // e.g. to fix an xpub imported before its type could be chosen.
            let isDuplicate = uiState.wallets.contains { wallet in
                wallet.descriptor == trimmed
                    && XpubScriptType.resolved(forKey: trimmed, chosen: wallet.xpubScriptType) == scriptType
            }
            guard !isDuplicate else {
                throw WalletServiceError.invalidImportSource(String(localized: "This xpub is already imported."))
            }
            source = .xpub(trimmed, scriptType: scriptType)
        } else {
            let words = WalletImportSource.seedWords(from: trimmed)
            let phrase = words.joined(separator: " ")
            guard !isSeedPhraseImported(phrase) else {
                throw WalletServiceError.invalidImportSource(String(localized: "This seed phrase is already imported."))
            }
            source = .seedPhrase(words)
        }

        var wallet = try await walletLifecycleService.importWallet(from: source)
        wallet.name = "\(wallet.name) \(uiState.wallets.count + 1)"
        try await saveNewWallet(wallet)
        didAddWallet(wallet)
    }
}

// MARK: - Batch sync (protocol conformance)

extension WalletsViewModel {

    /// Filters busy wallets (and wallets without keys) and delegates to the sync manager.
    @MainActor
    func syncAllWallets() async {
        await syncWallets(uiState.wallets)
    }

    /// Syncs the given wallets sequentially, skipping busy ones and those whose
    /// keys are not loaded.
    @MainActor
    private func syncWallets(_ wallets: [Wallet]) async {
        let walletsToSync = wallets.filter { wallet in
            uiState.walletSyncStates[wallet.id]?.isBusy != true
                && uiState.walletKeyIssues[wallet.id] == nil
        }
        guard !walletsToSync.isEmpty else { return }

        let walletNames = Dictionary(uniqueKeysWithValues: walletsToSync.map { ($0.id, $0.name) })
        BackgroundSyncManager.shared.beginSync(
            totalWallets: walletsToSync.count,
            walletNames: walletNames,
            syncEvents: syncManager.syncEvents,
        )

        let manager = syncManager
        Task { @MainActor in
            await manager.syncAllWallets(walletsToSync)
        }
    }

    /// Forces a full scan on all non-busy wallets. Called on pull-to-refresh.
    ///
    /// The sync is launched in a detached `Task` so it is not tied to
    /// SwiftUI's `.refreshable` cooperative task, which can be cancelled
    /// when the view re-renders after the first wallet finishes.
    @MainActor
    func fullScanAllWallets() async {
        let walletsToSync = uiState.wallets.filter { wallet in
            uiState.walletSyncStates[wallet.id]?.isBusy != true
                && uiState.walletKeyIssues[wallet.id] == nil
        }
        guard !walletsToSync.isEmpty else { return }

        let walletNames = Dictionary(uniqueKeysWithValues: walletsToSync.map { ($0.id, $0.name) })
        BackgroundSyncManager.shared.beginSync(
            totalWallets: walletsToSync.count,
            walletNames: walletNames,
            syncEvents: syncManager.syncEvents
        )

        let manager = syncManager
        Task { @MainActor in
            await manager.fullScanAllWallets(walletsToSync)
        }
    }

    /// Forces a full re-scan of the currently selected wallet.
    /// Dismisses settings, resets the transaction loading state, and delegates
    /// to the sync manager for a complete script-pubkey scan.
    func forceFullScan() {
        guard let id = uiState.selectedWalletId,
              uiState.walletKeyIssues[id] == nil,
              let wallet = uiState.wallets.first(where: { $0.id == id }) else { return }

        uiState.isPresentingWalletSettings = false
        uiState.isLoadingTransactions = true

        BackgroundSyncManager.shared.beginSync(
            totalWallets: 1,
            walletNames: [wallet.id: wallet.name],
            syncEvents: syncManager.syncEvents,
        )

        Task { @MainActor in
            await syncManager.fullScanSelectedWallet(wallet)
        }
    }

    /// Gets the next unused receive address and presents the receive sheet.
    /// For address-only watch wallets, shows the wallet's own descriptor address directly.
    func showReceiveAddress() {
        guard let id = uiState.selectedWalletId,
              uiState.walletKeyIssues[id] == nil,
              let wallet = uiState.wallets.first(where: { $0.id == id }) else { return }

        uiState.receiveAddress = nil
        uiState.receiveAddressErrorMessage = nil
        uiState.isPresentingReceiveSheet = true

        // Address wallets already have the receive address as their descriptor.
        if wallet.isAddressWallet, let address = wallet.descriptor {
            uiState.receiveAddress = address
            return
        }

        Task { @MainActor in
            do {
                let address = try await walletLifecycleService.getReceiveAddress(for: wallet)
                self.uiState.receiveAddress = address
            } catch {
                Log.print.error("Failed to get receive address: \(error.localizedDescription)")
                self.uiState.receiveAddressErrorMessage = error.localizedDescription
            }
        }
    }

    /// Presents the send-bitcoin sheet for the currently selected wallet.
    func showSendSheet() {
        guard let id = uiState.selectedWalletId, uiState.walletKeyIssues[id] == nil else { return }
        uiState.isPresentingSendSheet = true
    }
}

// MARK: - Sync event handling

private extension WalletsViewModel {

    /// Maps each `WalletSyncEvent` to the appropriate `uiState` mutation.
    @MainActor
    func handleSyncEvent(_ event: WalletSyncEvent) {
        switch event {
        case .syncStateChanged(let walletId, let state):
            // Ignore events for wallets that were deleted while syncing.
            guard uiState.wallets.contains(where: { $0.id == walletId }) else { return }
            uiState.walletSyncStates[walletId] = state

        case .balanceUpdated(let walletId, let balance):
            guard uiState.wallets.contains(where: { $0.id == walletId }) else { return }
            uiState.walletBalances[walletId] = balance.totalSats

            if let index = uiState.wallets.firstIndex(where: { $0.id == walletId }) {
                applyBalance(balance, toWalletAt: index)
            }

            if uiState.selectedWalletId == walletId {
                uiState.selectedWalletBalanceSats = balance.totalSats
            }

            uiState.totalWalletBalanceBTC  = uiState.walletBalances.values
                .reduce(0.0) { $0 + Double($1) / 100_000_000.0 }
            uiState.totalWalletBalanceSats = uiState.walletBalances.values.reduce(0, +)

        case .selectedWalletSynced(let walletId, let balance, let transactions):
            guard uiState.wallets.contains(where: { $0.id == walletId }) else { return }
            uiState.selectedWalletBalanceSats = balance.totalSats
            uiState.walletBalances[walletId] = balance.totalSats
            uiState.transactions = transactions
            uiState.isLoadingTransactions = false

            if let index = uiState.wallets.firstIndex(where: { $0.id == walletId }) {
                applyBalance(balance, toWalletAt: index)
            }
            Task { await self.persistTransactions(transactions, for: walletId) }

            uiState.totalWalletBalanceBTC  = uiState.walletBalances.values
                .reduce(0.0) { $0 + Double($1) / 100_000_000.0 }
            uiState.totalWalletBalanceSats = uiState.walletBalances.values.reduce(0, +)

        case .transactionsUpdated(let walletId, let transactions):
            guard uiState.wallets.contains(where: { $0.id == walletId }) else { return }
            // Cache transactions so they are available when the user opens this wallet.
            Task { await self.persistTransactions(transactions, for: walletId) }
            // If this wallet is currently selected, refresh the UI immediately.
            if uiState.selectedWalletId == walletId {
                uiState.transactions = transactions
                uiState.isLoadingTransactions = false
            }

        case .cooldownActive:
            uiState.isLoadingTransactions = false

        case .alreadySyncing:
            // No-op: cached data was already loaded by selectWallet().
            break

        case .syncFailed(let walletId, let error):
            guard uiState.wallets.contains(where: { $0.id == walletId }) else { return }
            uiState.syncErrorMessage = error
            if uiState.selectedWalletId == walletId {
                uiState.isLoadingTransactions = false
            }
        }
    }

    /// Stores a synced balance in the wallet record — total and pending part — and persists it.
    @MainActor
    func applyBalance(_ balance: WalletBalance, toWalletAt index: Int) {
        uiState.wallets[index].balanceBTC = BitcoinAmount.bitcoin(fromSats: balance.totalSats)
        uiState.wallets[index].pendingSats = balance.pendingSats
        let wallet = uiState.wallets[index]
        Task { await self.persistWalletRecord(wallet) }
    }
}

// MARK: - Private async (persistence + loading)

private extension WalletsViewModel {

    // MARK: - Wallet balance fetch

    /// Loads all persisted wallets from SwiftData and sums their `balanceBTC`.
    @MainActor
    func fetchWalletBalance() async {
        do {
            let wallets: [Wallet] = try await swiftDataStorage.fetchAll(Wallet.self)
            let total = wallets.reduce(0.0) { $0 + $1.balanceBTC }
            uiState.totalWalletBalanceBTC  = total
            uiState.totalWalletBalanceSats = wallets.reduce(0) { $0 + $1.balanceSats }
        } catch {
            Log.print.error("Wallet balance fetch failed: \(error.localizedDescription)")
        }
    }

    /// Loads persisted wallets from SwiftData on startup, seeds the balance
    /// dictionary from the last persisted `balanceBTC`, then triggers
    /// a background sync for all wallets.
    @MainActor
    func loadWallets() async {
        uiState.isLoadingWallets = true
        do {
            var stored: [Wallet] = try await swiftDataStorage.fetchAll(Wallet.self)
            removeSecretsLeftByEarlierInstall(walletRecords: stored)

            // Re-hydrate sensitive fields from the Keychain.
            // They are intentionally excluded from SwiftData via Wallet.CodingKeys.
            var keyIssues: [UUID: WalletKeyIssue] = [:]
            for index in stored.indices {
                if let issue = loadSecrets(into: &stored[index]) {
                    keyIssues[stored[index].id] = issue
                }
            }

            uiState.wallets = stored
            for wallet in stored {
                setKeyIssue(keyIssues[wallet.id], for: wallet.id)
            }

            // Seed per-wallet balances from the last persisted value so the UI
            // shows something immediately, even before the network sync completes.
            for wallet in stored where wallet.balanceBTC > 0 {
                uiState.walletBalances[wallet.id] = wallet.balanceSats
            }
        } catch {
            Log.print.error("Failed to load wallets: \(error.localizedDescription)")
            uiState.wallets = []
        }
        uiState.isLoadingWallets = false

        // Kick off background sync for every loaded wallet.
        await syncAllWallets()
    }

    // MARK: - Keychain secrets

    /// Checks the Keychain for the wallet's seed phrase and reads its descriptor into
    /// `wallet` — see `SecretStorable.loadWalletKeys(into:)`. The seed phrase is not kept.
    func loadSecrets(into wallet: inout Wallet) -> WalletKeyIssue? {
        keychainStorage.loadWalletKeys(into: &wallet)
    }

    /// True when a wallet in the list was imported from `phrase`. Their seed phrases are
    /// read from the Keychain for this check only.
    @MainActor
    func isSeedPhraseImported(_ phrase: String) -> Bool {
        uiState.wallets.contains { wallet in
            guard wallet.hasSeedPhrase else { return false }
            do {
                return try keychainStorage.string(forKey: Self.mnemonicKey(for: wallet.id)) == phrase
            } catch {
                Log.print.warning("Seed phrase of wallet \(wallet.id) could not be compared: \(error.localizedDescription)")
                return false
            }
        }
    }

    /// Removes wallet secrets an earlier installation left in the Keychain.
    ///
    /// Uninstalling the app erases its wallet records and UserDefaults, but not its Keychain
    /// items, so a reinstall would otherwise keep every old seed phrase on the device. Runs
    /// once per installation (no UserDefaults marker yet) and only when there are no wallet
    /// records at all: with any record the app was updated, not reinstalled, and nothing is
    /// touched. Only wallet secret keys (`WalletSecretKeys.prefixes`) of this app's Keychain
    /// service are removed. When the Keychain can't be read (device locked) it is retried
    /// on the next launch.
    @MainActor
    func removeSecretsLeftByEarlierInstall(walletRecords: [Wallet]) {
        guard !userDefaults.bool(forKey: Self.installKeychainCheckKey) else { return }
        guard walletRecords.isEmpty else {
            userDefaults.set(true, forKey: Self.installKeychainCheckKey)
            return
        }
        // A wallet being added has its secret stored before its record: check next launch.
        guard walletIdsBeingSaved.isEmpty else { return }

        do {
            let keys = try WalletSecretKeys.prefixes.flatMap { try keychainStorage.keys(withPrefix: $0) }
            for key in keys {
                try keychainStorage.removeObject(forKey: key)
            }
            userDefaults.set(true, forKey: Self.installKeychainCheckKey)
            if !keys.isEmpty {
                Log.print.info("Removed \(keys.count) wallet secret(s) left by an earlier installation.")
            }
        } catch {
            Log.print.warning("Wallet secrets left by an earlier installation could not be removed: \(error.localizedDescription)")
        }
    }

    /// Records (or clears) a key issue and reflects it in the wallet's sync state.
    @MainActor
    func setKeyIssue(_ issue: WalletKeyIssue?, for id: UUID) {
        let hadIssue = uiState.walletKeyIssues[id] != nil
        uiState.walletKeyIssues[id] = issue
        if let issue {
            uiState.walletSyncStates[id] = .failed(issue.message)
        } else if hadIssue {
            uiState.walletSyncStates[id] = .idle
        }
    }

    // MARK: - Persistence

    /// Saves a new wallet so it survives a relaunch, or throws without saving anything.
    ///
    /// The secret (seed phrase or descriptor) is written to the Keychain first and read
    /// back; only then is the record saved. If any step fails the secrets written so far
    /// are removed again: a record without its secret is a wallet that cannot be loaded
    /// after a relaunch, even though it worked — and may have been funded — before.
    @MainActor
    func saveNewWallet(_ wallet: Wallet) async throws {
        walletIdsBeingSaved.insert(wallet.id)
        defer { walletIdsBeingSaved.remove(wallet.id) }

        var secrets: [(key: String, value: String)] = []
        if let phrase = wallet.mnemonicPhrase {
            secrets.append((Self.mnemonicKey(for: wallet.id), phrase))
        }
        if let descriptor = wallet.descriptor {
            secrets.append((Self.descriptorKey(for: wallet.id), descriptor))
        }

        do {
            guard !secrets.isEmpty else { throw WalletPersistenceError.missingSecret }

            for secret in secrets {
                try keychainStorage.set(secret.value, forKey: secret.key)
                guard try keychainStorage.string(forKey: secret.key) == secret.value else {
                    throw WalletPersistenceError.secretVerificationFailed
                }
            }

            // SwiftData stores only non-sensitive fields (CodingKeys excludes mnemonic/descriptor).
            try await swiftDataStorage.save(wallet, id: wallet.id.uuidString)
            Log.print.info("Wallet saved: '\(wallet.name)'")
        } catch {
            Log.print.error("Failed to save new wallet: \(error.localizedDescription)")
            for secret in secrets {
                do {
                    try keychainStorage.removeObject(forKey: secret.key)
                } catch {
                    Log.print.error("Failed to roll back a wallet secret: \(error.localizedDescription)")
                }
            }
            throw WalletPersistenceError.notSaved(reason: error.localizedDescription)
        }
    }

    /// Saves the non-sensitive wallet record (name, balance). The secrets were stored
    /// when the wallet was added and are not written again.
    func persistWalletRecord(_ wallet: Wallet) async {
        do {
            try await swiftDataStorage.save(wallet, id: wallet.id.uuidString)
            Log.print.info("Wallet saved: '\(wallet.name)'")
        } catch {
            Log.print.error("Failed to persist wallet: \(error.localizedDescription)")
        }
    }

    func removePersistedWallet(id: UUID) async {
        do {
            try await swiftDataStorage.delete(Wallet.self, id: id.uuidString)

            // Remove sensitive fields from the Keychain along with the wallet record.
            for key in [Self.mnemonicKey(for: id), Self.descriptorKey(for: id)] {
                do {
                    try keychainStorage.removeObject(forKey: key)
                } catch {
                    Log.print.error("Failed to remove a wallet secret: \(error.localizedDescription)")
                }
            }

            Log.print.info("Wallet deleted: \(id)")
        } catch {
            Log.print.error("Failed to delete wallet: \(error.localizedDescription)")
        }
    }

    /// Deletes the wallet's local database (descriptors and full history) and sync state.
    func removeWalletData(for id: UUID) async {
        do {
            try await walletLifecycleService.deleteWalletData(for: id)
        } catch {
            Log.print.error("Failed to delete the wallet's local data: \(error.localizedDescription)")
        }
    }
}

// MARK: - Keychain key helpers

extension WalletsViewModel {

    /// Keychain key for the mnemonic phrase of a given wallet.
    static func mnemonicKey(for id: UUID) -> String { WalletSecretKeys.mnemonic(for: id) }

    /// Keychain key for the descriptor (xpub / address) of a given wallet.
    static func descriptorKey(for id: UUID) -> String { WalletSecretKeys.descriptor(for: id) }

    /// UserDefaults key set once the Keychain was checked for wallet secrets left by an
    /// earlier installation of the app.
    static let installKeychainCheckKey = "walletKeychainCheckedSinceInstall"
}

// MARK: - Transaction persistence

private extension WalletsViewModel {

    /// Persists the transaction list for a wallet so it can be shown from cache
    /// before the next network sync completes.
    func persistTransactions(_ transactions: [WalletTransaction], for walletId: UUID) async {
        let list = WalletTransactionList(walletId: walletId, transactions: transactions)
        do {
            try await swiftDataStorage.save(list, id: WalletTransactionList.storageId(for: walletId))
            let walletName = uiState.wallets.first(where: { $0.id == walletId })?.name ?? walletId.uuidString
            Log.print.info("Transactions cached for wallet: '\(walletName)'")
        } catch {
            Log.print.error("Failed to cache transactions: \(error.localizedDescription)")
        }
    }

    /// Loads previously cached transactions for a wallet from SwiftData.
    func loadCachedTransactions(for walletId: UUID) async -> [WalletTransaction] {
        do {
            let list: WalletTransactionList? = try await swiftDataStorage.fetch(
                WalletTransactionList.self,
                id: WalletTransactionList.storageId(for: walletId)
            )
            return list?.transactions ?? []
        } catch {
            Log.print.error("Failed to load cached transactions: \(error.localizedDescription)")
            return []
        }
    }

    /// Removes cached transactions for a deleted wallet.
    func removePersistedTransactions(for walletId: UUID) async {
        do {
            try await swiftDataStorage.delete(
                WalletTransactionList.self,
                id: WalletTransactionList.storageId(for: walletId)
            )
            Log.print.info("Cached transactions deleted for wallet: \(walletId)")
        } catch {
            Log.print.error("Failed to delete cached transactions: \(error.localizedDescription)")
        }
    }
}
