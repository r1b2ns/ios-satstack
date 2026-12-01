import ActivityKit
import BackgroundTasks
import Combine
import UIKit

/// Manages background wallet synchronisation and the wallet sync Live Activity.
///
/// ### Background processing task
/// `registerBackgroundTask()` registers a `BGProcessingTask`, scheduled whenever the app
/// enters the background and again at the start of every run. When the system runs it,
/// every stored wallet is synced through the shared `WalletSyncManager` — the same
/// serialized BDK service the app uses, so it never runs alongside a foreground sync of
/// the same wallet — and each result is saved, so the app opens with fresh balances. One
/// wallet's failure does not stop the others. Wallet keys are in the Keychain, readable
/// only while the device is unlocked: a run while it is locked syncs nothing and waits
/// for the next one.
///
/// ### Live Activity
/// When a foreground batch or single-wallet sync starts, `beginSync` is called to:
/// 1. Start a local-only Live Activity (no push) showing progress
/// 2. Request extended background execution via `UIApplication.beginBackgroundTask`
///    if the app goes to the background mid-sync
/// 3. Subscribe to `WalletSyncManager.syncEvents` and map them to Live Activity updates
///
/// The activity ends once every wallet of the session has finished, whether it synced or
/// failed: a failed wallet is reported, it does not end the session for the others.
///
/// The manager is a singleton, consistent with `LiveActivityManager` and `APNsTokenManager`.
final class BackgroundSyncManager {

    // MARK: - Singleton

    static let shared = BackgroundSyncManager()

    // MARK: - Constants

    static let taskIdentifier = "space.underground.satstack.wallet-sync"

    /// Earliest delay before the system may run the next background sync.
    static let backgroundSyncInterval: TimeInterval = 60 * 60

    // MARK: - Dependencies

    /// Shared with the wallets screen, so a background sync and a foreground sync of the
    /// same wallet never run at the same time and the screen sees the results.
    private let syncManager: any WalletSyncManagerProtocol

    /// Where wallet records and cached transactions are read and saved.
    private let storage: @MainActor () -> any PersistentStorable

    /// Where wallet keys are read from.
    private let secrets: SecretStorable

    /// True while the Keychain can be read (the device is unlocked).
    private let isProtectedDataAvailable: @MainActor () -> Bool

    // MARK: - Live Activity state

    private var currentActivity: Activity<WalletSyncActivityAttributes>?
    private var cancellables = Set<AnyCancellable>()
    private var appLifecycleCancellables = Set<AnyCancellable>()
    private var walletNames = [UUID: String]()
    private var finishedWalletIds = Set<UUID>()
    private var failedWalletErrors = [UUID: String]()
    private var totalWalletCount = 0
    private var backgroundTaskIdentifier: UIBackgroundTaskIdentifier = .invalid
    private var lastProgressUpdate = Date.distantPast
    private var isSyncing = false

    // MARK: - Init

    init(
        syncManager: any WalletSyncManagerProtocol = WalletSyncManager.shared,
        storage: @escaping @MainActor () -> any PersistentStorable = { SwiftDataStorable.shared },
        secrets: SecretStorable = KeychainStorable.shared,
        isProtectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable },
        observesAppLifecycle: Bool = true
    ) {
        self.syncManager = syncManager
        self.storage = storage
        self.secrets = secrets
        self.isProtectedDataAvailable = isProtectedDataAvailable
        if observesAppLifecycle {
            observeAppLifecycle()
        }
    }

    // MARK: - BGTaskScheduler Registration

    /// Registers the background processing task. Call once from `AppDelegate.didFinishLaunchingWithOptions`.
    func registerBackgroundTask() {
        let isRegistered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.taskIdentifier,
            using: .main
        ) { [weak self] task in
            guard let self, let processingTask = task as? BGProcessingTask else {
                task.setTaskCompleted(success: false)
                return
            }
            MainActor.assumeIsolated {
                self.handleBackgroundTask(processingTask)
            }
        }
        if isRegistered {
            Log.print.info("[BGSync] Background task registered: \(Self.taskIdentifier)")
        } else {
            Log.print.error("[BGSync] Background task could not be registered: \(Self.taskIdentifier)")
        }
    }

    // MARK: - Begin Sync

    /// Starts a Live Activity and requests background execution time.
    ///
    /// - Parameters:
    ///   - totalWallets: Number of wallets in this sync batch.
    ///   - walletNames: Mapping from wallet ID to display name.
    ///   - syncEvents: Publisher from `WalletSyncManager.syncEvents`.
    func beginSync(
        totalWallets: Int,
        walletNames: [UUID: String],
        syncEvents: AnyPublisher<WalletSyncEvent, Never>
    ) {
        // If a Live Activity is already running, add the new wallets to its session and
        // re-subscribe without creating a duplicate activity.
        if currentActivity != nil {
            let newWalletNames = walletNames.filter { self.walletNames[$0.key] == nil || finishedWalletIds.contains($0.key) }
            for walletId in newWalletNames.keys {
                finishedWalletIds.remove(walletId)
                failedWalletErrors.removeValue(forKey: walletId)
            }
            self.walletNames.merge(walletNames) { _, new in new }
            totalWalletCount = self.walletNames.count
            subscribeSyncEvents(syncEvents)
            Log.print.info("[BGSync] Reused existing Live Activity for new sync")
            return
        }

        self.totalWalletCount = totalWallets
        self.finishedWalletIds.removeAll()
        self.failedWalletErrors.removeAll()
        self.walletNames = walletNames
        self.lastProgressUpdate = .distantPast

        isSyncing = true
        startLiveActivity(totalWallets: totalWallets)
        subscribeSyncEvents(syncEvents)

        Log.print.info("[BGSync] Sync session started — \(totalWallets) wallet(s)")
    }

    // MARK: - End Sync

    /// Ends the sync session: updates the Live Activity to its final state and cleans up.
    /// The session counts as failed only when every wallet in it failed.
    private func endSync() {
        isSyncing = false
        unsubscribeSyncEvents()

        if failedWalletErrors.isEmpty {
            endLiveActivity(status: .completed, errorMessage: nil)
        } else {
            let allFailed = failedWalletErrors.count >= totalWalletCount
            let message = allFailed && failedWalletErrors.count == 1
                ? failedWalletErrors.values.first
                : String(localized: "\(failedWalletErrors.count) of \(totalWalletCount) wallets could not be synced.")
            endLiveActivity(status: allFailed ? .failed : .completed, errorMessage: message)
        }

        endBackgroundExecution()
        finishedWalletIds.removeAll()
        failedWalletErrors.removeAll()
        totalWalletCount = 0
        walletNames.removeAll()

        Log.print.info("[BGSync] Sync session ended")
    }

    // MARK: - Live Activity

    private func startLiveActivity(totalWallets: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            Log.print.warning("[BGSync] Live Activities disabled by user")
            return
        }

        // End any existing sync activity before starting a new one.
        if let existing = currentActivity {
            Task {
                await existing.end(nil, dismissalPolicy: .immediate)
            }
        }

        let attributes = WalletSyncActivityAttributes(startedAt: Date())
        let initialState = WalletSyncActivityAttributes.ContentState(
            status: .syncing,
            progress: 0.0,
            fullScanScriptCount: nil,
            currentWalletName: nil,
            completedWallets: 0,
            totalWallets: totalWallets,
            errorMessage: nil,
        )

        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: initialState, staleDate: nil),
                pushType: nil
            )
            currentActivity = activity
            Log.print.info("[BGSync] Live Activity started — id: \(activity.id)")
        } catch {
            Log.print.error("[BGSync] Failed to start Live Activity: \(error.localizedDescription)")
        }
    }

    private func updateLiveActivity(with state: WalletSyncActivityAttributes.ContentState) {
        guard let activity = currentActivity else { return }
        Task {
            await activity.update(.init(state: state, staleDate: nil))
        }
    }

    private func endLiveActivity(status: WalletSyncActivityStatus, errorMessage: String?) {
        guard let activity = currentActivity else { return }

        let finalState = WalletSyncActivityAttributes.ContentState(
            status: status,
            progress: status == .completed ? 1.0 : 0.0,
            fullScanScriptCount: nil,
            currentWalletName: nil,
            completedWallets: finishedWalletIds.count,
            totalWallets: totalWalletCount,
            errorMessage: errorMessage,
        )

        let finalContent = ActivityContent(state: finalState, staleDate: nil)

        // Completed syncs stay visible for 10 seconds so the user sees the result,
        // then iOS automatically dismisses the Live Activity.
        let dismissalPolicy: ActivityUIDismissalPolicy = status == .completed
            ? .after(Date().addingTimeInterval(10))
            : .default

        Task {
            await activity.end(finalContent, dismissalPolicy: dismissalPolicy)
        }

        currentActivity = nil
        Log.print.info("[BGSync] Live Activity ended — status: \(status.rawValue)")
    }

    // MARK: - Sync Event Subscription

    private func subscribeSyncEvents(_ publisher: AnyPublisher<WalletSyncEvent, Never>) {
        cancellables.removeAll()

        publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handleSyncEvent(event)
            }
            .store(in: &cancellables)
    }

    private func unsubscribeSyncEvents() {
        cancellables.removeAll()
    }

    private func handleSyncEvent(_ event: WalletSyncEvent) {
        switch event {
        case .syncStateChanged(let walletId, let state):
            handleSyncStateChange(walletId: walletId, state: state)

        case .cooldownActive(let walletId):
            // Synced recently, so this sync is skipped: nothing more will come for it.
            finishWallet(walletId, error: nil)

        case .balanceUpdated, .selectedWalletSynced, .alreadySyncing,
             .transactionsUpdated, .syncFailed:
            // Failures arrive as `.syncStateChanged(.failed)` too and are handled there.
            break
        }
    }

    private func handleSyncStateChange(walletId: UUID, state: WalletSyncState) {
        // Only wallets of this session count towards it.
        guard walletNames[walletId] != nil else { return }

        var contentState = WalletSyncActivityAttributes.ContentState(
            status: .syncing,
            progress: 0.0,
            fullScanScriptCount: nil,
            currentWalletName: walletNames[walletId],
            completedWallets: finishedWalletIds.count,
            totalWallets: totalWalletCount,
            errorMessage: nil,
        )

        switch state {
        case .syncing(let progress):
            // Throttle progress updates to avoid hitting iOS rate limits.
            let now = Date()
            guard now.timeIntervalSince(lastProgressUpdate) >= 1.0 else { return }
            lastProgressUpdate = now

            contentState.status = .syncing
            contentState.progress = progress

        case .fullScanning(let count):
            let now = Date()
            guard now.timeIntervalSince(lastProgressUpdate) >= 1.0 else { return }
            lastProgressUpdate = now

            contentState.status = .fullScanning
            contentState.fullScanScriptCount = count

        case .synced:
            finishWallet(walletId, error: nil)
            return

        case .failed(let error):
            finishWallet(walletId, error: error)
            return

        case .idle, .queued:
            return
        }

        updateLiveActivity(with: contentState)
    }

    /// Records that a wallet of the session is done, then ends the session when it was the
    /// last one, or shows the progress otherwise.
    private func finishWallet(_ walletId: UUID, error: String?) {
        guard walletNames[walletId] != nil, finishedWalletIds.insert(walletId).inserted else { return }
        if let error {
            failedWalletErrors[walletId] = error
        }

        guard finishedWalletIds.count < totalWalletCount else {
            endSync()
            return
        }

        updateLiveActivity(with: WalletSyncActivityAttributes.ContentState(
            status: .syncing,
            progress: nil,
            fullScanScriptCount: nil,
            currentWalletName: nil,
            completedWallets: finishedWalletIds.count,
            totalWallets: totalWalletCount,
            errorMessage: nil,
        ))
    }

    // MARK: - App Lifecycle

    /// Schedules the background sync when the app leaves the foreground, and requests
    /// extra execution time for a sync that is still running.
    private func observeAppLifecycle() {
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in
                guard let self else { return }
                self.scheduleBackgroundSync()
                if self.isSyncing {
                    self.requestBackgroundExecution()
                }
            }
            .store(in: &appLifecycleCancellables)

        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                self?.endBackgroundExecution()
            }
            .store(in: &appLifecycleCancellables)
    }

    // MARK: - Background Execution

    /// Requests extended background execution time (~30s) from the system.
    private func requestBackgroundExecution() {
        guard backgroundTaskIdentifier == .invalid else { return }
        // UIKit calls the expiration handler on the main thread.
        backgroundTaskIdentifier = UIApplication.shared.beginBackgroundTask(
            withName: "WalletSync"
        ) { [weak self] in
            Log.print.warning("[BGSync] Background execution expired")
            self?.markWaitingBackground()
            self?.endBackgroundExecution()
        }
        Log.print.info("[BGSync] Background execution requested")
    }

    /// Updates the Live Activity to indicate the app is suspended and waiting
    /// for the system to resume execution.
    private func markWaitingBackground() {
        guard currentActivity != nil else { return }
        let state = WalletSyncActivityAttributes.ContentState(
            status: .syncing,
            progress: 0.0,
            fullScanScriptCount: nil,
            currentWalletName: nil,
            completedWallets: finishedWalletIds.count,
            totalWallets: totalWalletCount,
            errorMessage: nil,
            isWaitingBackground: true,
        )
        updateLiveActivity(with: state)
    }

    private func endBackgroundExecution() {
        guard backgroundTaskIdentifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTaskIdentifier)
        backgroundTaskIdentifier = .invalid
    }

    // MARK: - BGProcessingTask

    /// Asks the system to run the background sync, no earlier than `backgroundSyncInterval`
    /// from now. Replaces any request already pending.
    func scheduleBackgroundSync() {
        let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        request.earliestBeginDate = Date(timeIntervalSinceNow: Self.backgroundSyncInterval)

        do {
            try BGTaskScheduler.shared.submit(request)
            Log.print.info("[BGSync] BGProcessingTask scheduled")
        } catch {
            Log.print.error("[BGSync] Failed to schedule BGProcessingTask: \(error.localizedDescription)")
        }
    }

    /// Runs the background sync for a task the system started, completing the task exactly
    /// once: when the sync ends, or right away when the system expires the task.
    @MainActor
    private func handleBackgroundTask(_ task: BGProcessingTask) {
        Log.print.info("[BGSync] BGProcessingTask started")
        scheduleBackgroundSync()

        let completion = BackgroundTaskCompletion(task: task)
        let work = Task { @MainActor in
            let success = await self.performBackgroundSync()
            completion.complete(success: success)
        }

        // The system may call this on any thread: state is only touched on the main actor.
        task.expirationHandler = {
            Task { @MainActor in
                Log.print.warning("[BGSync] BGProcessingTask expired")
                work.cancel()
                completion.complete(success: false)
            }
        }
    }

    /// Syncs every stored wallet whose keys can be read and saves each result.
    ///
    /// - Returns: `true` when every wallet synced; `false` when the Keychain could not be
    ///   read, any wallet failed, or the task was cancelled.
    @MainActor
    func performBackgroundSync() async -> Bool {
        guard isProtectedDataAvailable() else {
            Log.print.info("[BGSync] Device locked: wallet keys can't be read, skipping this run")
            return false
        }

        let storage = storage()
        let records: [Wallet]
        do {
            records = try await storage.fetchAll(Wallet.self)
        } catch {
            Log.print.error("[BGSync] Wallets could not be loaded: \(error.localizedDescription)")
            return false
        }

        var wallets: [Wallet] = []
        for var wallet in records {
            if let issue = secrets.loadWalletKeys(into: &wallet) {
                Log.print.warning("[BGSync] Skipping wallet \(wallet.id): keys not loaded (\(String(describing: issue)))")
                continue
            }
            wallets.append(wallet)
        }
        guard !wallets.isEmpty else { return true }

        var walletsById = Dictionary(uniqueKeysWithValues: wallets.map { ($0.id, $0) })
        var failedWalletIds = Set<UUID>()
        var pendingSaves: [Task<Void, Never>] = []

        // Each result is saved as it arrives, so an expiring task keeps what was synced.
        let subscription = syncManager.syncEvents.sink { event in
            MainActor.assumeIsolated {
                switch event {
                case .balanceUpdated(let walletId, let balance):
                    guard var wallet = walletsById[walletId] else { return }
                    wallet.balanceBTC = BitcoinAmount.bitcoin(fromSats: balance.totalSats)
                    wallet.pendingSats = balance.pendingSats
                    walletsById[walletId] = wallet
                    pendingSaves.append(Task { @MainActor in
                        await Self.save(wallet, in: storage)
                    })
                case .transactionsUpdated(let walletId, let transactions):
                    guard walletsById[walletId] != nil else { return }
                    pendingSaves.append(Task { @MainActor in
                        await Self.save(transactions, for: walletId, in: storage)
                    })
                case .syncFailed(let walletId, _):
                    failedWalletIds.insert(walletId)
                default:
                    break
                }
            }
        }

        Log.print.info("[BGSync] Syncing \(wallets.count) wallet(s) in the background")
        await syncManager.syncAllWallets(wallets)
        subscription.cancel()
        for save in pendingSaves {
            await save.value
        }

        Log.print.info("[BGSync] Background sync finished — \(failedWalletIds.count) of \(wallets.count) wallet(s) failed")
        return failedWalletIds.isEmpty && !Task.isCancelled
    }

    // MARK: - Persistence

    /// Saves a wallet record's synced balance. Secrets are not part of the record.
    @MainActor
    private static func save(_ wallet: Wallet, in storage: any PersistentStorable) async {
        do {
            try await storage.save(wallet, id: wallet.id.uuidString)
        } catch {
            Log.print.error("[BGSync] Balance of wallet \(wallet.id) could not be saved: \(error.localizedDescription)")
        }
    }

    /// Caches a wallet's transactions where the wallets screen reads them.
    @MainActor
    private static func save(_ transactions: [WalletTransaction], for walletId: UUID, in storage: any PersistentStorable) async {
        let list = WalletTransactionList(walletId: walletId, transactions: transactions)
        do {
            try await storage.save(list, id: WalletTransactionList.storageId(for: walletId))
        } catch {
            Log.print.error("[BGSync] Transactions of wallet \(walletId) could not be saved: \(error.localizedDescription)")
        }
    }
}

// MARK: - BackgroundTaskCompletion

/// Completes a background task exactly once, whichever of the sync or the system's
/// expiration gets there first.
@MainActor
private final class BackgroundTaskCompletion {

    private let task: BGTask
    private var isCompleted = false

    init(task: BGTask) {
        self.task = task
    }

    func complete(success: Bool) {
        guard !isCompleted else { return }
        isCompleted = true
        task.setTaskCompleted(success: success)
        Log.print.info("[BGSync] BGProcessingTask completed — success: \(success)")
    }
}
