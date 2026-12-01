import Foundation
import SwiftUI

// MARK: - Protocol

@MainActor
protocol RegisterTransactionViewModelProtocol: ObservableObject {
    var uiState: RegisterTransactionUiState { get set }

    func checkClipboard()
    func pasteFromClipboard()
    func watchTransaction() async
}

// MARK: - UiState

struct RegisterTransactionUiState {
    var txid: String = ""
    var statusMessage: String = ""
    var statusIsSuccess: Bool = false
    var isLoading: Bool = false
    var shouldDismiss: Bool = false
    var clipboardHasContent: Bool = false
    var isShowingError: Bool = false
    var errorMessage: String?
    var transaction: WatchTransactionResponse?
}

// MARK: - ViewModel

final class RegisterTransactionViewModel: @MainActor RegisterTransactionViewModelProtocol {
    @Published var uiState: RegisterTransactionUiState

    private let tokenProvider: any APNsTokenProviding
    private let tokenTimeout: Duration
    private let api: MempoolMonitorAPIProtocol
    private let liveActivityManager: any LiveActivityManaging
    private let storage: PersistentStorable

    /// - Parameters:
    ///   - tokenProvider: Supplies the APNs device token for the alert push.
    ///   - tokenTimeout: How long to wait for a device token that has not arrived yet,
    ///     when notifications are allowed.
    init(
        uiState: RegisterTransactionUiState = .init(),
        tokenProvider: any APNsTokenProviding,
        tokenTimeout: Duration = APNsTokenManager.defaultTokenWaitTimeout,
        api: MempoolMonitorAPIProtocol,
        liveActivityManager: any LiveActivityManaging,
        storage: PersistentStorable
    ) {
        self.uiState = uiState
        self.tokenProvider = tokenProvider
        self.tokenTimeout = tokenTimeout
        self.api = api
        self.liveActivityManager = liveActivityManager
        self.storage = storage
    }

    /// Convenience initializer that uses shared instances.
    convenience init() {
        self.init(
            tokenProvider: APNsTokenManager.shared,
            api: MempoolMonitorAPI.shared,
            liveActivityManager: LiveActivityManager.shared,
            storage: SwiftDataStorable.shared
        )
    }

    // MARK: - Messages

    /// Shown when there is neither an APNs device token nor a Live Activity token,
    /// so nothing could ever tell the user about the transaction.
    static let cannotWatchMessage = String(
        localized: "Turn on notifications or Live Activities for SatStack in Settings to watch this transaction."
    )

    // MARK: - Validation

    /// A valid Bitcoin transaction ID is a 64-character hexadecimal string.
    private static let txidRegex = /^[a-fA-F0-9]{64}$/

    private func isValidTxid(_ txid: String) -> Bool {
        txid.wholeMatch(of: Self.txidRegex) != nil
    }

    // MARK: - Actions

    func checkClipboard() {
        uiState.clipboardHasContent = UIPasteboard.general.hasStrings
    }

    func pasteFromClipboard() {
        guard let text = UIPasteboard.general.string else { return }
        uiState.txid = text
    }

    func watchTransaction() async {
        let cleanTxid = uiState.txid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTxid.isEmpty else { return }

        guard isValidTxid(cleanTxid) else {
            uiState.errorMessage = String(localized: "Invalid transaction ID. A valid TXID must be a 64-character hexadecimal string.")
            uiState.isShowingError = true
            return
        }

        uiState.isLoading = true
        uiState.statusMessage = ""
        defer { uiState.isLoading = false }

        // 1. The device token for the alert push (optional for the server). It is only
        //    awaited when notifications are allowed.
        let deviceToken = await tokenProvider.deviceTokenForWatch(timeout: tokenTimeout)

        // 2. Start the Live Activity to obtain its push token.
        let activityToken = await liveActivityManager.start(txId: cleanTxid)

        // 3. Without either token nothing could ever tell the user about the transaction.
        guard deviceToken != nil || !activityToken.isEmpty else {
            Log.print.warning("[RegisterTransaction] No APNs device token and no Live Activity, the watch was not registered.")
            uiState.errorMessage = Self.cannotWatchMessage
            uiState.isShowingError = true
            return
        }
        if deviceToken == nil {
            Log.print.info("[RegisterTransaction] No APNs device token: only the Live Activity will be updated.")
        }

        // 4. Register the transaction on the server.
        do {
            let response = try await api.watchTransaction(
                txId: cleanTxid,
                deviceToken: deviceToken,
                activityToken: activityToken.isEmpty ? nil : activityToken
            )
            uiState.transaction = response

            // 5. Update the Live Activity with the real data from the server.
            await liveActivityManager.update(with: response)

            // 6. Persist the transaction locally (skip if already saved).
            let alreadySaved = (try? await storage.fetch(WatchTransactionResponse.self, id: cleanTxid)) != nil
            if !alreadySaved {
                try? await storage.save(response, id: cleanTxid)
                Log.print.info("💾 Transaction saved to SwiftData: \(cleanTxid)")
            } else {
                Log.print.info("ℹ️ Transaction already in SwiftData, skipping save: \(cleanTxid)")
            }

            uiState.statusMessage = String(localized: "Watching transaction.")
            uiState.statusIsSuccess = true

            try? await Task.sleep(for: .seconds(1))
            uiState.shouldDismiss = true
        } catch {
            Log.print.error("[RegisterTransaction] Watch failed: \(error.localizedDescription)")
            uiState.errorMessage = (error as? HTTPError)?.localizedDescription
                ?? error.localizedDescription
            uiState.isShowingError = true
            await liveActivityManager.end(txId: cleanTxid)
        }
    }
}
