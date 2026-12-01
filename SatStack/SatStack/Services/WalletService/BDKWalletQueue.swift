import Foundation

// MARK: - BDKWalletQueue

/// Runs BDK work one wallet at a time, off Swift's cooperative thread pool.
///
/// BDK's Swift API is synchronous: opening a wallet's SQLite database, a sync, a full scan
/// (minutes on a large wallet) and a broadcast all block the calling thread. On the
/// cooperative pool — which has only as many threads as CPU cores — a few of those calls
/// starve every other `async` task in the app.
///
/// Each wallet therefore gets its own serial `DispatchQueue`, shared by every
/// `BDKWalletService` instance: operations on one wallet run strictly one after another,
/// so its database is never opened twice at the same time, while different wallets do not
/// wait for each other.
///
/// A blocking BDK call cannot be interrupted. Cancellation is honoured where it is safe:
/// a task cancelled while waiting for its turn never starts its work, and long operations
/// call `Operation.checkCancellation()` between steps.
final class BDKWalletQueue: @unchecked Sendable {

    // MARK: - Shared instance

    /// The queue every `BDKWalletService` uses by default, so all of them serialise
    /// against each other.
    static let shared = BDKWalletQueue()

    // MARK: - Operation

    /// Handed to the work running on a wallet's queue, to stop between steps when the
    /// calling task was cancelled.
    final class Operation: @unchecked Sendable {

        private let lock = NSLock()
        private var cancelled = false

        /// True once the task that started this operation was cancelled.
        var isCancelled: Bool {
            lock.withLock { cancelled }
        }

        /// Throws `CancellationError` when the task that started this operation was cancelled.
        func checkCancellation() throws {
            if isCancelled {
                throw CancellationError()
            }
        }

        fileprivate func cancel() {
            lock.withLock { cancelled = true }
        }
    }

    // MARK: - State

    private let label: String
    private let lock = NSLock()
    private var queues: [UUID: DispatchQueue] = [:]

    /// - Parameter label: Prefix of the per-wallet dispatch queue labels.
    init(label: String = "space.underground.satstack.wallet") {
        self.label = label
    }

    // MARK: - Run

    /// Runs `work` on the wallet's serial queue and returns its result.
    ///
    /// - Throws: `CancellationError` when the calling task is cancelled before `work`
    ///   starts, or whatever `work` throws.
    func run<T>(walletId: UUID, _ work: @escaping (Operation) throws -> T) async throws -> T {
        let queue = queue(for: walletId)
        let operation = Operation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
                queue.async {
                    guard !operation.isCancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    continuation.resume(with: Result { try work(operation) })
                }
            }
        } onCancel: {
            operation.cancel()
        }
    }

    // MARK: - Private

    /// The serial queue of `walletId`, created on first use.
    private func queue(for walletId: UUID) -> DispatchQueue {
        lock.withLock {
            if let queue = queues[walletId] {
                return queue
            }
            let queue = DispatchQueue(label: "\(label).\(walletId.uuidString)", qos: .userInitiated)
            queues[walletId] = queue
            return queue
        }
    }
}
