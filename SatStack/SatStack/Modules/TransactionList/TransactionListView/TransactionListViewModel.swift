import Foundation
import SwiftUI
import UserNotifications

// MARK: - Protocol

protocol TransactionListViewModelProtocol: ObservableObject {
    var uiState: TransactionListUiState { get set }
    func loadTransactions() async
    func deleteTransaction(txId: String) async

    /// Checks the notification permission before a transaction is watched. When the app
    /// has not asked yet it presents the permission sheet; when notifications are off it
    /// presents the alert that explains it.
    /// - Returns: `true` when the transaction can be registered right away.
    func checkNotificationPermission() async -> Bool

    /// The permission sheet's Allow button: asks for notification permission, registers
    /// for push notifications when it is granted, then closes the sheet.
    func allowNotifications() async

    /// The permission sheet's Skip button: closes the sheet without asking.
    func skipNotificationPermission()
}

// MARK: - UiState

struct TransactionListUiState {
    var transactions: [WatchTransactionResponse] = []
    var isLoading: Bool = false
    /// TxIds currently being refreshed via the API.
    var loadingTxIds: Set<String> = []

    /// Controls whether the notification permission sheet is presented.
    var isPresentingNotificationPermission: Bool = false

    /// Controls whether the "Push Notifications Disabled" alert is presented.
    var isPresentingNotificationsDisabledAlert: Bool = false

    var notFoundTransactions: [WatchTransactionResponse] {
        transactions.filter { $0.status == .notFound }
    }

    var pendingTransactions: [WatchTransactionResponse] {
        transactions.filter { $0.status == .pending }
    }

    var confirmedTransactions: [WatchTransactionResponse] {
        transactions.filter { $0.status == .confirmed }
    }

    /// Failed or unrecognised statuses, so a saved transaction is never hidden.
    var otherTransactions: [WatchTransactionResponse] {
        transactions.filter { $0.status == .failed || $0.status == .unknown }
    }

    func isRefreshing(_ txId: String) -> Bool {
        loadingTxIds.contains(txId)
    }
}

// MARK: - ViewModel

final class TransactionListViewModel: TransactionListViewModelProtocol {
    @Published var uiState: TransactionListUiState

    private let storage: PersistentStorable
    private let mempoolSpaceAPI: MempoolSpaceAPIProtocol
    private let notificationAuthorizer: NotificationAuthorizing

    /// The load in flight. A new load cancels it, so an older refresh never
    /// overwrites the results of a newer one.
    private var loadTask: Task<Void, Never>?

    /// - Parameter notificationAuthorizer: Reads and requests the app's notification
    ///   permission, asked for before the first transaction is watched.
    init(
        uiState: TransactionListUiState = .init(),
        storage: PersistentStorable,
        mempoolSpaceAPI: MempoolSpaceAPIProtocol,
        notificationAuthorizer: NotificationAuthorizing = SystemNotificationAuthorizer()
    ) {
        self.uiState = uiState
        self.storage = storage
        self.mempoolSpaceAPI = mempoolSpaceAPI
        self.notificationAuthorizer = notificationAuthorizer
    }

    /// Convenience initializer that uses the shared SwiftData store and API.
    @MainActor
    convenience init() {
        self.init(storage: SwiftDataStorable.shared, mempoolSpaceAPI: MempoolSpaceAPI.shared)
    }

    // MARK: - Actions

    /// Shows the saved transactions, then refreshes them all from mempool.space.
    ///
    /// Returns only once every refresh has finished, so `.refreshable` keeps its
    /// spinner until the data has arrived.
    @MainActor
    func loadTransactions() async {
        loadTask?.cancel()
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.performLoad()
        }
        loadTask = task
        await task.value
    }

    /// Deletes a watched transaction from storage, then removes it from the list.
    ///
    /// Returns only once the deletion has finished; a failure keeps the transaction.
    @MainActor
    func deleteTransaction(txId: String) async {
        do {
            try await storage.delete(WatchTransactionResponse.self, id: txId)
            uiState.transactions.removeAll { $0.txId == txId }
            uiState.loadingTxIds.remove(txId)
            Log.print.info("🗑️ Transaction deleted: \(txId)")
        } catch {
            Log.print.error("❌ Failed to delete transaction \(txId): \(error.localizedDescription)")
        }
    }

    // MARK: - Notification permission

    @MainActor
    func checkNotificationPermission() async -> Bool {
        switch await notificationAuthorizer.authorizationStatus() {
        case .notDetermined:
            uiState.isPresentingNotificationPermission = true
            return false
        case .denied:
            uiState.isPresentingNotificationsDisabledAlert = true
            return false
        default:
            return true
        }
    }

    @MainActor
    func allowNotifications() async {
        do {
            let granted = try await notificationAuthorizer.requestAuthorization()
            Log.print.info("[Transactions] Notification permission \(granted ? "granted" : "not granted")")
            if granted {
                notificationAuthorizer.registerForRemoteNotifications()
            }
        } catch {
            Log.print.error("[Transactions] Notification permission request failed: \(error.localizedDescription)")
        }
        uiState.isPresentingNotificationPermission = false
    }

    func skipNotificationPermission() {
        uiState.isPresentingNotificationPermission = false
    }

    // MARK: - Private

    /// A named result type for each parallel refresh call.
    private struct RefreshResult: Sendable {
        let txId: String
        let response: WatchTransactionResponse?
    }

    @MainActor
    private func performLoad() async {
        uiState.isLoading = true
        // A cancelled load leaves the flag to the load that replaced it.
        defer { if !Task.isCancelled { uiState.isLoading = false } }

        // 1. Display saved transactions immediately from local storage.
        let stored: [WatchTransactionResponse]
        do {
            stored = try await storage.fetchAll(WatchTransactionResponse.self)
        } catch {
            Log.print.error("❌ Failed to load transactions: \(error.localizedDescription)")
            return
        }
        guard !Task.isCancelled else { return }
        uiState.transactions = stored
        uiState.loadingTxIds = Set(stored.map(\.txId))
        guard !stored.isEmpty else { return }

        // 2. Fetch the chain tip once and reuse it for every confirmation count.
        let tipHeight: Int?
        do {
            tipHeight = try await mempoolSpaceAPI.fetchBlockTipHeight()
        } catch {
            tipHeight = nil
            Log.print.warning("⚠️ Failed to fetch the block tip height: \(error.localizedDescription)")
        }

        // 3. Refresh all transactions in parallel; results are applied as each one completes.
        let api = mempoolSpaceAPI
        await withTaskGroup(of: RefreshResult.self) { group in
            for transaction in stored {
                let txId = transaction.txId
                group.addTask {
                    await Self.refresh(txId: txId, tipHeight: tipHeight, api: api)
                }
            }

            for await result in group {
                guard !Task.isCancelled else { return }
                uiState.loadingTxIds.remove(result.txId)
                guard let refreshed = result.response else { continue }
                if let index = uiState.transactions.firstIndex(where: { $0.txId == refreshed.txId }) {
                    uiState.transactions[index] = refreshed
                }
                do {
                    try await storage.save(refreshed, id: refreshed.txId)
                } catch {
                    Log.print.error("❌ Failed to persist transaction: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Fetches a single transaction from the mempool.space API.
    ///
    /// - Never fails: a network error resolves to a `nil` response, so the
    ///   loading indicator is removed regardless of outcome and the saved entry is kept.
    /// - Maps `MempoolTransactionResponse` to `WatchTransactionResponse`:
    ///   - `status`   ← confirmed boolean
    ///   - `feeSats`  ← fee in satoshis
    ///   - `valueBtc` ← sum of all outputs converted from satoshis to BTC
    ///   - `confirmations` ← tipHeight − txBlockHeight + 1 (or 0 if pending)
    /// - A confirmed transaction needs `tipHeight` for its confirmation count; without
    ///   it the response is `nil` and the saved entry is kept.
    private static func refresh(
        txId: String,
        tipHeight: Int?,
        api: MempoolSpaceAPIProtocol
    ) async -> RefreshResult {
        do {
            let tx = try await api.fetchTransaction(txId: txId)
            let confirmations: Int
            if tx.status.confirmed, let blockHeight = tx.status.blockHeight {
                guard let tipHeight else { return RefreshResult(txId: txId, response: nil) }
                confirmations = max(0, tipHeight - blockHeight + 1)
            } else {
                confirmations = 0
            }
            let totalSats = tx.vout.reduce(0) { $0 + $1.value }
            let response = WatchTransactionResponse(
                confirmations: confirmations,
                status: tx.status.confirmed ? .confirmed : .pending,
                txId: tx.txid,
                valueBtc: totalSats > 0 ? Double(totalSats) / 100_000_000 : nil,
                feeSats: tx.fee,
                estimatedMinutes: nil,
                senderAddress: nil,
                blockPosition: nil
            )
            return RefreshResult(txId: txId, response: response)
        } catch HTTPError.notFound {
            let notFound = WatchTransactionResponse(
                confirmations: 0,
                status: .notFound,
                txId: txId,
                valueBtc: nil,
                feeSats: nil,
                estimatedMinutes: nil,
                senderAddress: nil,
                blockPosition: nil
            )
            return RefreshResult(txId: txId, response: notFound)
        } catch {
            return RefreshResult(txId: txId, response: nil)
        }
    }
}
