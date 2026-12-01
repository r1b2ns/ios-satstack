import Foundation

// MARK: - Protocol

/// Supplies the APNs device token the backend needs to push transaction updates.
@MainActor
protocol APNsTokenProviding: AnyObject {

    /// Returns the APNs device token, waiting up to `timeout` for APNs to deliver one
    /// when none is known yet. Returns `nil` when no token arrived in time.
    func waitForToken(timeout: Duration) async -> String?
}

// MARK: - APNsTokenManager

/// Singleton manager for storing and accessing the APNs device token.
@MainActor
class APNsTokenManager: ObservableObject, APNsTokenProviding {
    static let shared = APNsTokenManager()

    /// How long callers wait for a device token that has not arrived yet.
    nonisolated static let defaultTokenWaitTimeout: Duration = .seconds(5)

    @Published private(set) var deviceToken: String?

    private let storage: KeyStorable
    private let tokenKey = "apns_device_token"

    /// Callers suspended in `waitForToken(timeout:)`, resumed by `saveToken(_:)` or their timeout.
    private var tokenWaiters: [UUID: CheckedContinuation<String?, Never>] = [:]

    init(storage: KeyStorable = UserDefaultsStorable()) {
        self.storage = storage
        // Load previously saved token on init
        self.deviceToken = storage.string(forKey: tokenKey)
    }

    /// Saves the APNs device token and hands it to every caller waiting for one.
    func saveToken(_ token: String) {
        self.deviceToken = token
        storage.set(token, forKey: tokenKey)
        Log.print.info("💾 APNs token saved: \(Log.redacted(token))")

        let waiters = tokenWaiters.values
        tokenWaiters.removeAll()
        waiters.forEach { $0.resume(returning: token) }
    }

    /// Handles a failed registration with APNs.
    ///
    /// The last good token is kept: a failure is often temporary (no network, APNs
    /// unreachable), and the previous token stays valid until APNs issues a new one.
    func handleRegistrationFailure(_ error: Error) {
        if deviceToken != nil {
            Log.print.warning("⚠️ APNs registration failed, keeping the last known token: \(error.localizedDescription)")
        } else {
            Log.print.warning("⚠️ APNs registration failed and no token is known yet: \(error.localizedDescription)")
        }
    }

    /// Clears the APNs device token.
    func clearToken() {
        self.deviceToken = nil
        storage.removeObject(forKey: tokenKey)
        Log.print.info("🗑️ APNs token removed")
    }

    /// Returns the current token or nil.
    func getToken() -> String? {
        return deviceToken
    }

    /// Whether a token is currently available.
    var hasToken: Bool {
        return deviceToken != nil
    }

    // MARK: - Waiting

    func waitForToken(timeout: Duration = APNsTokenManager.defaultTokenWaitTimeout) async -> String? {
        if let deviceToken, !deviceToken.isEmpty {
            return deviceToken
        }

        let id = UUID()
        // Runs on the main actor, so it can only fire after the continuation below is stored.
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            self?.resumeWaiter(id, with: nil)
        }
        let token = await withCheckedContinuation { continuation in
            tokenWaiters[id] = continuation
        }
        timeoutTask.cancel()
        return token
    }

    /// Resumes the waiter `id` once; does nothing when it was already resumed.
    private func resumeWaiter(_ id: UUID, with token: String?) {
        tokenWaiters.removeValue(forKey: id)?.resume(returning: token)
    }
}
