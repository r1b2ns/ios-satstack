import Foundation
@testable import SatStack

/// `APNsTokenProviding` stub that answers at once with a fixed token (or `nil`)
/// and records the timeouts it was asked to wait for.
@MainActor
final class StubAPNsTokenProvider: APNsTokenProviding {

    var token: String?
    private(set) var requestedTimeouts: [Duration] = []

    init(token: String?) {
        self.token = token
    }

    func waitForToken(timeout: Duration) async -> String? {
        requestedTimeouts.append(timeout)
        return token
    }
}
