import Foundation
import UserNotifications

// MARK: - Protocol

/// Supplies the APNs device token the backend uses for the alert push of a watched
/// transaction. The token is optional for the backend: without one it only updates
/// the Live Activity.
@MainActor
protocol APNsTokenProviding: AnyObject {

    /// The last known device token, or `nil`.
    var deviceToken: String? { get }

    /// Whether notification authorization lets alerts reach the user
    /// (authorized, provisional or ephemeral).
    func canReceiveAlerts() async -> Bool

    /// Returns the APNs device token, waiting up to `timeout` for APNs to deliver one
    /// when none is known yet. Returns `nil` when no token arrived in time.
    func waitForToken(timeout: Duration) async -> String?
}

extension APNsTokenProviding {

    /// The device token to register a watch with, or `nil` to register without one.
    ///
    /// A token that has not arrived yet is awaited for up to `timeout`, but only when
    /// alerts can reach the user: with notifications denied or not determined yet the
    /// known token (if any) is returned at once, without waiting.
    func deviceTokenForWatch(timeout: Duration) async -> String? {
        let token: String?
        if await canReceiveAlerts() {
            token = await waitForToken(timeout: timeout)
        } else {
            token = deviceToken
        }
        guard let token, !token.isEmpty else { return nil }
        return token
    }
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
    private let authorizationStatus: @Sendable () async -> UNAuthorizationStatus

    /// Callers suspended in `waitForToken(timeout:)`, resumed by `saveToken(_:)` or their timeout.
    private var tokenWaiters: [UUID: CheckedContinuation<String?, Never>] = [:]

    /// - Parameters:
    ///   - storage: Persists the last good token across launches.
    ///   - authorizationStatus: Returns the current notification authorization.
    init(
        storage: KeyStorable = UserDefaultsStorable(),
        authorizationStatus: @escaping @Sendable () async -> UNAuthorizationStatus = {
            await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        }
    ) {
        self.storage = storage
        self.authorizationStatus = authorizationStatus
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

    // MARK: - Authorization

    func canReceiveAlerts() async -> Bool {
        Self.allowsAlerts(await authorizationStatus())
    }

    /// Whether `status` lets alerts reach the user.
    nonisolated static func allowsAlerts(_ status: UNAuthorizationStatus) -> Bool {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied, .notDetermined:
            return false
        @unknown default:
            return false
        }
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
