import SwiftUI

// MARK: - Coordinator

/// Manages the navigation of the TransactionList module.
///
/// Exposed via `environmentObject` so any view in the module
/// can trigger transitions without direct coupling.
///
/// The module pushes no screens of its own: a watched transaction opens on the
/// block explorer (mempool.space). `path` stays so the module keeps the shared
/// coordinator shape; add a route enum when a pushed destination is needed.
///
/// ```swift
/// @EnvironmentObject var coordinator: TransactionListCoordinator
///
/// Button("View on mempool.space") {
///     coordinator.showTransaction(txId: tx.txId)
/// }
/// ```
final class TransactionListCoordinator: MainCoordinatorProtocol {

    @Published var path = NavigationPath()
    @Published var showRegisterTransaction = false

    /// Opens an external URL (the block explorer).
    private let openURL: @MainActor (URL) -> Void

    /// - Parameter openURL: Opens an external URL. Defaults to the system handler
    ///   (Safari for the block explorer).
    init(openURL: @escaping @MainActor (URL) -> Void = { UIApplication.shared.open($0) }) {
        self.openURL = openURL
    }

    // MARK: - Navigation

    func presentRegisterTransaction() {
        showRegisterTransaction = true
    }

    /// Opens `txId` on the block explorer of the active network, as tapping its row does.
    @MainActor
    func showTransaction(txId: String) {
        guard let url = NetworkConfig.transactionURL(txid: txId) else {
            Log.print.error("[Transactions] No explorer URL for transaction \(txId)")
            return
        }
        openURL(url)
    }

    /// Shows `txId` from outside the module, e.g. a tapped notification: closes
    /// whatever the module was showing and opens the transaction as its row does.
    @MainActor
    func openTransaction(txId: String) {
        showRegisterTransaction = false
        popToRoot()
        showTransaction(txId: txId)
    }
}
