import XCTest
@testable import SatStack

/// Covers how BDK work is scheduled: one operation at a time per wallet, off the main
/// thread and the cooperative pool, and never started once its task is cancelled.
@MainActor
final class BDKWalletQueueTests: XCTestCase {

    private let sut = BDKWalletQueue(label: "test.BDKWalletQueueTests")

    // MARK: - Serialisation

    func test_run_sameWallet_runsOneOperationAtATime() async throws {
        let walletId = UUID()
        let tracker = ConcurrencyTracker()

        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask { [sut] in
                    try await sut.run(walletId: walletId) { _ in
                        tracker.enter()
                        Thread.sleep(forTimeInterval: 0.01)
                        tracker.leave()
                    }
                }
            }
            try await group.waitForAll()
        }

        XCTAssertEqual(tracker.completed, 8)
        XCTAssertEqual(tracker.maxConcurrent, 1)
    }

    func test_run_differentWallets_doNotWaitForEachOther() async throws {
        let otherWalletRan = DispatchSemaphore(value: 0)

        // The first operation only finishes once the second wallet's operation has run.
        async let firstSawSecond = sut.run(walletId: UUID()) { _ in
            otherWalletRan.wait(timeout: .now() + 5) == .success
        }
        try await sut.run(walletId: UUID()) { _ in _ = otherWalletRan.signal() }

        let sawSecond = try await firstSawSecond
        XCTAssertTrue(sawSecond)
    }

    func test_run_fromTheMainActor_runsOffTheMainThread() async throws {
        let ranOnMainThread = try await sut.run(walletId: UUID()) { _ in Thread.isMainThread }

        XCTAssertFalse(ranOnMainThread)
    }

    func test_run_returnsResultAndRethrowsError() async throws {
        let value = try await sut.run(walletId: UUID()) { _ in 42 }
        XCTAssertEqual(value, 42)

        do {
            try await sut.run(walletId: UUID()) { _ in throw WalletServiceError.staleTransaction }
            XCTFail("Expected the operation's error")
        } catch WalletServiceError.staleTransaction {
            // Expected.
        }
    }

    // MARK: - Cancellation

    func test_run_cancelledWhileWaitingForTheWallet_neverStartsWork() async throws {
        let walletId = UUID()
        let release = DispatchSemaphore(value: 0)
        let firstStarted = Flag()
        let secondStarted = Flag()

        let first = Task { [sut] in
            try await sut.run(walletId: walletId) { _ in
                firstStarted.set()
                release.wait()
            }
        }
        try await waitUntil { firstStarted.isSet }

        let second = Task { [sut] in
            try await sut.run(walletId: walletId) { _ in secondStarted.set() }
        }
        second.cancel()
        release.signal()

        do {
            try await second.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected.
        }
        try await first.value
        XCTAssertFalse(secondStarted.isSet)
    }

    func test_run_cancelledDuringWork_isVisibleToTheOperation() async throws {
        let started = Flag()

        let task = Task { [sut] in
            try await sut.run(walletId: UUID()) { operation in
                started.set()
                let deadline = Date().addingTimeInterval(5)
                while !operation.isCancelled, Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.005)
                }
                try operation.checkCancellation()
            }
        }
        try await waitUntil { started.isSet }
        task.cancel()

        do {
            try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {
            // Expected.
        }
    }

    // MARK: - Helpers

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertTrue(condition(), "Timed out")
    }
}

// MARK: - Test helpers

/// Thread-safe boolean set from any thread.
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool { lock.withLock { value } }

    func set() { lock.withLock { value = true } }
}

/// Counts how many operations run at the same time.
private final class ConcurrencyTracker: @unchecked Sendable {
    private let lock = NSLock()
    private var running = 0
    private var maxRunning = 0
    private var done = 0

    var maxConcurrent: Int { lock.withLock { maxRunning } }
    var completed: Int { lock.withLock { done } }

    func enter() {
        lock.withLock {
            running += 1
            maxRunning = max(maxRunning, running)
        }
    }

    func leave() {
        lock.withLock {
            running -= 1
            done += 1
        }
    }
}
