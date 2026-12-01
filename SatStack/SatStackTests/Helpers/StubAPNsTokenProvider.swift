import Foundation
@testable import SatStack

/// `APNsTokenProviding` stub: answers at once, never really waits, and records the
/// timeouts it was asked to wait for.
@MainActor
final class StubAPNsTokenProvider: APNsTokenProviding {

    /// The token known right away.
    var deviceToken: String?

    /// Whether notification authorization allows alerts.
    var allowsAlerts: Bool

    /// The token that "arrives" while waiting, when none is known yet.
    var tokenArrivingDuringWait: String?

    private(set) var requestedTimeouts: [Duration] = []

    init(deviceToken: String?, allowsAlerts: Bool = true, tokenArrivingDuringWait: String? = nil) {
        self.deviceToken = deviceToken
        self.allowsAlerts = allowsAlerts
        self.tokenArrivingDuringWait = tokenArrivingDuringWait
    }

    func canReceiveAlerts() async -> Bool {
        allowsAlerts
    }

    func waitForToken(timeout: Duration) async -> String? {
        requestedTimeouts.append(timeout)
        return deviceToken ?? tokenArrivingDuringWait
    }
}
