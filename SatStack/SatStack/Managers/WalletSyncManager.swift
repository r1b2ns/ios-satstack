import Combine
import Foundation

// MARK: - WalletSyncEvent

/// Events published by `WalletSyncManager` for the ViewModel to observe.
///
/// Each event represents a discrete state change in the sync lifecycle.
/// The ViewModel subscribes once and maps every event to the appropriate
/// `uiState` mutation.
enum WalletSyncEvent {

    /// A wallet's sync state changed (queued, syncing, synced, failed).
    case syncStateChanged(walletId: UUID, state: WalletSyncState)

    /// A batch or individual sync completed with a new balance.
    case balanceUpdated(walletId: UUID, balance: WalletBalance)

    /// A detail-view sync completed with both balance and transactions.
    case selectedWalletSynced(walletId: UUID, balance: WalletBalance, transactions: [WalletTransaction])

    /// The wallet was recently synced and the cooldown is still active.
    case cooldownActive(walletId: UUID)

    /// The wallet is already being synced by another operation.
    case alreadySyncing(walletId: UUID)

    /// A batch sync produced an updated transaction list for a wallet.
    /// The ViewModel caches these and, if the wallet is selected, updates the UI.
    case transactionsUpdated(walletId: UUID, transactions: [WalletTransaction])

    /// A sync failed with an error message.
    case syncFailed(walletId: UUID, error: String)
}

// MARK: - WalletSyncManagerProtocol

/// Centralises all wallet synchronisation orchestration.
///
/// The manager owns the `WalletServiceProtocol` dependency, tracks running
/// sync tasks, enforces the 60-second cooldown, and ensures sequential
/// Electrum connections. State changes are published via `syncEvents`.
protocol WalletSyncManagerProtocol: AnyObject {

    /// Stream of sync lifecycle events. The ViewModel subscribes to this
    /// to update `uiState` in real-time.
    var syncEvents: AnyPublisher<WalletSyncEvent, Never> { get }

    /// Syncs all wallets sequentially. Wallets already busy are skipped.
    /// Each wallet transitions: idle → queued → syncing → synced/failed.
    func syncAllWallets(_ wallets: [Wallet]) async

    /// Kicks off a background sync for a single newly added wallet.
    ///
    /// Main-actor isolated like the sync bookkeeping it updates: it starts the sync
    /// synchronously, so (unlike the `async` requirements) it cannot hop to the main
    /// actor on its own.
    @MainActor
    func syncNewWallet(_ wallet: Wallet)

    /// Syncs a wallet for the detail view, returning balance and transactions.
    /// Respects the 60-second cooldown and skips if already syncing.
    func syncSelectedWallet(_ wallet: Wallet) async

    /// Forces a full scan on all wallets sequentially, resetting the
    /// incremental sync flag so every wallet is scanned from scratch.
    func fullScanAllWallets(_ wallets: [Wallet]) async

    /// Forces a full scan for the selected wallet, ignoring the cooldown and
    /// bypassing the incremental sync. Used when the user explicitly requests
    /// a complete re-scan from wallet settings.
    func fullScanSelectedWallet(_ wallet: Wallet) async

    /// Cancels any running sync task for the given wallet and clears its
    /// cooldown tracking. Called when a wallet is deleted.
    func cancelSync(for walletId: UUID)

    /// Recreates the internal wallet service instances to match the current
    /// `UserDefaults.preferredSyncMode`. Called when the sync mode changes.
    func reloadServices()
}

// MARK: - WalletSyncManager

/// Production implementation of `WalletSyncManagerProtocol`.
///
/// ### Sequential sync
/// Wallets are synced one at a time to avoid concurrent `ElectrumClient`
/// connections that trigger `CryptoProvider` installation conflicts in the
/// underlying Rust TLS stack (`rustls`).
///
/// ### Cooldown
/// A wallet that was successfully synced within `cooldownInterval` seconds
/// will not be re-synced when entering the detail view. Pull-to-refresh
/// ignores the cooldown.
final class WalletSyncManager: WalletSyncManagerProtocol {

    // MARK: - Shared instance

    /// The instance shared by the wallets screen and the background sync, so both see —
    /// and never duplicate — each other's syncs.
    static let shared = WalletSyncManager()

    // MARK: - Published events

    private let eventSubject = PassthroughSubject<WalletSyncEvent, Never>()

    var syncEvents: AnyPublisher<WalletSyncEvent, Never> {
        eventSubject.eraseToAnyPublisher()
    }

    // MARK: - Dependencies

    /// Factory that creates a fresh `WalletServiceProtocol` instance.
    /// Used by batch and new-wallet syncs to guarantee a single Electrum
    /// connection per operation.
    private let walletServiceFactory: () -> any WalletServiceProtocol

    /// Shared service instance used for detail-view syncs (balance + txs
    /// in a single pass via `syncWallet`).
    private var detailSyncService: any WalletServiceProtocol

    // MARK: - Internal state

    /// A running sync of one wallet. `id` tells it apart from a later sync of the same wallet.
    private struct ActiveSync {
        let id: UUID
        let task: Task<Void, Never>
    }

    /// The sync running for each wallet, whichever operation started it. A wallet with an
    /// entry is "already syncing": no other sync is started for it, and `cancelSync(for:)`
    /// cancels it.
    private var activeSyncs = [UUID: ActiveSync]()

    /// Wallets waiting for their turn in a running batch (`syncAllWallets` /
    /// `fullScanAllWallets`). They also count as already syncing.
    private var queuedWalletIds = Set<UUID>()

    /// Tracks when each wallet last completed a successful sync.
    private var lastSyncDates = [UUID: Date]()

    /// Cooldown interval in seconds. Exposed for testability.
    let cooldownInterval: TimeInterval

    // MARK: - Init

    init(
        walletServiceFactory: @escaping () -> any WalletServiceProtocol = { WalletSyncManager.makeWalletService() },
        detailSyncService: (any WalletServiceProtocol)? = nil,
        cooldownInterval: TimeInterval = 300
    ) {
        self.walletServiceFactory = walletServiceFactory
        self.detailSyncService = detailSyncService ?? WalletSyncManager.makeWalletService()
        self.cooldownInterval = cooldownInterval
    }

    /// Returns the appropriate `WalletServiceProtocol` based on the user's
    /// preferred sync mode stored in `UserDefaults`.
    static func makeWalletService() -> any WalletServiceProtocol {
        return BDKWalletService()
    }

    // MARK: - Helpers

    /// Decodes a raw `onProgress` value into the appropriate `WalletSyncState`.
    ///
    /// `performFullScan` encodes the running script count as a **negative** Double.
    /// Any negative value is interpreted as a full-scan count; non-negative values
    /// are treated as a normal 0.0–1.0 incremental-sync fraction.
    private func syncState(fromProgress progress: Double?) -> WalletSyncState {
        if let p = progress, p < 0 {
            return .fullScanning(count: UInt64(-p))
        }
        return .syncing(progress: progress)
    }

    /// True while the wallet is syncing or waiting in a batch.
    @MainActor
    private func isSyncing(_ walletId: UUID) -> Bool {
        activeSyncs[walletId] != nil || queuedWalletIds.contains(walletId)
    }

    // MARK: - syncAllWallets

    @MainActor
    func syncAllWallets(_ wallets: [Wallet]) async {
        await runBatch(wallets, fullScan: false)
    }

    // MARK: - fullScanAllWallets

    @MainActor
    func fullScanAllWallets(_ wallets: [Wallet]) async {
        await runBatch(wallets, fullScan: true)
    }

    // MARK: - syncNewWallet

    @MainActor
    func syncNewWallet(_ wallet: Wallet) {
        guard !isSyncing(wallet.id) else { return }
        startSync(of: wallet, fullScan: false, service: walletServiceFactory(), deliversToDetailView: false)
    }

    // MARK: - syncSelectedWallet

    @MainActor
    func syncSelectedWallet(_ wallet: Wallet) async {
        // A batch, a new-wallet sync or an earlier selection is already on it.
        if isSyncing(wallet.id) {
            eventSubject.send(.alreadySyncing(walletId: wallet.id))
            Log.print.info("[Sync] Wallet '\(wallet.name)' is already syncing")
            return
        }

        // Check cooldown.
        if let lastSync = lastSyncDates[wallet.id],
           Date().timeIntervalSince(lastSync) < cooldownInterval {
            eventSubject.send(.cooldownActive(walletId: wallet.id))
            Log.print.info("[Sync] Wallet '\(wallet.name)' synced \(Int(Date().timeIntervalSince(lastSync)))s ago — cooldown active")
            return
        }

        await startSync(of: wallet, fullScan: false, service: detailSyncService, deliversToDetailView: true).value
    }

    // MARK: - fullScanSelectedWallet

    @MainActor
    func fullScanSelectedWallet(_ wallet: Wallet) async {
        // The full scan replaces any sync of this wallet: a queued one leaves its batch, a
        // running one is cancelled. A BDK call already in progress still finishes first —
        // the full scan waits for it on the wallet's queue — but its result is discarded.
        queuedWalletIds.remove(wallet.id)
        activeSyncs[wallet.id]?.task.cancel()

        await startSync(of: wallet, fullScan: true, service: detailSyncService, deliversToDetailView: true).value
    }

    // MARK: - cancelSync

    func cancelSync(for walletId: UUID) {
        activeSyncs[walletId]?.task.cancel()
        activeSyncs.removeValue(forKey: walletId)
        queuedWalletIds.remove(walletId)
        lastSyncDates.removeValue(forKey: walletId)
    }

    // MARK: - Sync execution

    /// Syncs `wallets` one at a time with a single service instance (one Electrum
    /// connection at a time). Wallets already syncing are left to that sync.
    @MainActor
    private func runBatch(_ wallets: [Wallet], fullScan: Bool) async {
        let batch = wallets.filter { !isSyncing($0.id) }
        guard !batch.isEmpty else { return }

        // Mark every wallet as queued so the UI shows they are waiting.
        for wallet in batch {
            queuedWalletIds.insert(wallet.id)
            eventSubject.send(.syncStateChanged(walletId: wallet.id, state: .queued))
        }

        let service = walletServiceFactory()

        for wallet in batch {
            // Gone from the queue: deleted, or taken over by a full scan of that wallet.
            guard queuedWalletIds.remove(wallet.id) != nil else { continue }

            guard !Task.isCancelled else {
                eventSubject.send(.syncStateChanged(walletId: wallet.id, state: .idle))
                continue
            }

            await startSync(of: wallet, fullScan: fullScan, service: service, deliversToDetailView: false).value
        }
    }

    /// Starts syncing one wallet and registers the sync in `activeSyncs` before returning,
    /// so it immediately counts as already syncing. Await the returned task's `value`
    /// to wait for it.
    ///
    /// A cancelled sync (wallet deleted, or replaced by a full scan) publishes nothing
    /// once it ends: its outcome no longer describes the wallet.
    ///
    /// Progress reaches the main actor in separate tasks — BDK's script inspector even
    /// delays some — so it can arrive after the sync ended. Such late progress is dropped:
    /// it would flip a `.synced` wallet back to `.syncing`, and a wallet stuck there is
    /// skipped by every later sync and cannot send.
    ///
    /// - Parameter deliversToDetailView: Publishes `.selectedWalletSynced` instead of
    ///   `.balanceUpdated` + `.transactionsUpdated`.
    @MainActor
    @discardableResult
    private func startSync(
        of wallet: Wallet,
        fullScan: Bool,
        service: any WalletServiceProtocol,
        deliversToDetailView: Bool
    ) -> Task<Void, Never> {
        let walletId = wallet.id
        let syncId = UUID()
        let label = fullScan ? "Full scan" : "Sync"
        eventSubject.send(.syncStateChanged(walletId: walletId, state: .syncing(progress: nil)))

        let task = Task { @MainActor [weak self] in
            defer { self?.endSync(syncId, of: walletId) }

            let onProgress: @Sendable (Double?) -> Void = { [weak self] progress in
                Task { @MainActor in
                    guard let self, self.isRunning(syncId, of: walletId) else { return }
                    self.eventSubject.send(.syncStateChanged(walletId: walletId, state: self.syncState(fromProgress: progress)))
                }
            }

            do {
                let result = fullScan
                    ? try await service.fullScanWallet(wallet, onProgress: onProgress)
                    : try await service.syncWallet(wallet, onProgress: onProgress)
                guard let self, !Task.isCancelled else { return }

                self.eventSubject.send(.syncStateChanged(walletId: walletId, state: .synced))
                if deliversToDetailView {
                    self.eventSubject.send(.selectedWalletSynced(walletId: walletId, balance: result.balance, transactions: result.transactions))
                } else {
                    self.eventSubject.send(.balanceUpdated(walletId: walletId, balance: result.balance))
                    self.eventSubject.send(.transactionsUpdated(walletId: walletId, transactions: result.transactions))
                }
                self.lastSyncDates[walletId] = Date()
                Log.print.info("[BDK] \(label) completed for wallet '\(wallet.name)' — balance: \(result.balance.totalSats) sats (\(result.balance.pendingSats) pending), \(result.transactions.count) txs")
            } catch {
                guard let self, !Task.isCancelled else { return }

                self.eventSubject.send(.syncStateChanged(walletId: walletId, state: .failed(error.localizedDescription)))
                self.eventSubject.send(.syncFailed(walletId: walletId, error: error.localizedDescription))
                Log.print.error("[BDK] \(label) failed for wallet '\(wallet.name)': \(error.localizedDescription)")
            }
        }

        // Registered before the task can run: it starts on the main actor only after this returns.
        activeSyncs[walletId] = ActiveSync(id: syncId, task: task)
        return task
    }

    /// True while `syncId` is the wallet's registered sync: it has not ended, been
    /// cancelled or been replaced.
    @MainActor
    private func isRunning(_ syncId: UUID, of walletId: UUID) -> Bool {
        activeSyncs[walletId]?.id == syncId
    }

    /// Unregisters a finished sync. A newer sync of the wallet (e.g. a full scan that
    /// replaced it) keeps its entry.
    @MainActor
    private func endSync(_ syncId: UUID, of walletId: UUID) {
        if isRunning(syncId, of: walletId) {
            activeSyncs.removeValue(forKey: walletId)
        }
    }

    // MARK: - reloadServices

    func reloadServices() {
        detailSyncService = WalletSyncManager.makeWalletService()
        Log.print.info("[Sync] Wallet services reloaded for mode: \(UserDefaults.standard.preferredSyncMode.displayName)")
    }
}
