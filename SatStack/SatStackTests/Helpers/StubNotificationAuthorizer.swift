import Foundation
import UserNotifications
@testable import SatStack

/// In-memory `NotificationAuthorizing`: the system prompt answers `answer`, which also
/// becomes the authorization status (as the system does), and APNs registrations are counted.
final class StubNotificationAuthorizer: NotificationAuthorizing, @unchecked Sendable {
    private let lock = NSLock()
    private var currentStatus: UNAuthorizationStatus
    private let answer: Result<Bool, Error>
    private var requests = 0
    private var registrations = 0

    /// Runs on the main actor while the prompt is up.
    var onRequest: (@MainActor () -> Void)?

    init(_ status: UNAuthorizationStatus, answer: Result<Bool, Error> = .success(false)) {
        self.currentStatus = status
        self.answer = answer
    }

    var status: UNAuthorizationStatus {
        get { lock.withLock { currentStatus } }
        set { lock.withLock { currentStatus = newValue } }
    }

    var requestCount: Int { lock.withLock { requests } }
    var registerCount: Int { lock.withLock { registrations } }

    func authorizationStatus() async -> UNAuthorizationStatus {
        status
    }

    func requestAuthorization() async throws -> Bool {
        lock.withLock { requests += 1 }
        if let onRequest {
            await onRequest()
        }
        let granted = try answer.get()
        status = granted ? .authorized : .denied
        return granted
    }

    @MainActor
    func registerForRemoteNotifications() {
        lock.withLock { registrations += 1 }
    }
}
