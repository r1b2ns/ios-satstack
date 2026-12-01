import ActivityKit
import Foundation

// MARK: - Protocol

/// Abstraction over the transaction Live Activity lifecycle so callers can be
/// tested with a fake instead of the shared `LiveActivityManager`.
protocol LiveActivityManaging: AnyObject {

    /// Starts a Live Activity for `txId` and returns its push token as a hex string,
    /// or an empty string when no Live Activity could be started.
    func start(txId: String) async -> String

    /// Updates the Live Activity of `response.txId` with the server state.
    func update(with response: WatchTransactionResponse) async

    /// Ends the Live Activity of `txId` immediately.
    func end(txId: String) async
}

// MARK: - LiveActivityManager

/// Centralizes all Live Activity interactions for transaction monitoring.
///
/// Responsible for starting, updating, and ending Live Activities, and for keeping
/// the backend in sync with each activity's push token for the activity's whole life:
/// ActivityKit may rotate the token at any time, and the server must push to the
/// current one or the Live Activity silently stops updating.
///
/// Use the `shared` instance so activities started from any screen (and those still
/// on the Lock Screen after a relaunch) are managed in one place.
@MainActor
final class LiveActivityManager: LiveActivityManaging {

    // MARK: - Shared

    static let shared = LiveActivityManager()

    // MARK: - Constants

    /// How long to wait for ActivityKit to deliver the first push token.
    nonisolated static let pushTokenTimeout: Duration = .seconds(10)

    /// Content older than this is marked stale (roughly six blocks without an update).
    nonisolated static let staleInterval: TimeInterval = 60 * 60

    // MARK: - Dependencies

    private let api: MempoolMonitorAPIProtocol
    private let storage: KeyStorable
    private let deviceTokenProvider: @MainActor () -> String?

    // MARK: - State

    /// Live Activities managed by this instance, keyed by txId.
    private var activities: [String: Activity<TransactionActivityAttributes>] = [:]

    /// Tasks observing each activity's push token and lifecycle, keyed by txId.
    private var observationTasks: [String: [Task<Void, Never>]] = [:]

    /// Push tokens currently being re-registered, keyed by txId (avoids duplicate requests).
    private var tokensBeingRegistered: [String: String] = [:]

    // MARK: - Init

    /// - Parameters:
    ///   - api: Used to re-register the transaction when its push token rotates.
    ///   - storage: Persists the push token last registered with the backend per txId,
    ///     so a rotation that happened while the app was not running is detected at launch.
    ///   - deviceTokenProvider: Returns the current APNs device token.
    init(
        api: MempoolMonitorAPIProtocol = MempoolMonitorAPI.shared,
        storage: KeyStorable = UserDefaultsStorable(),
        deviceTokenProvider: @escaping @MainActor () -> String? = { APNsTokenManager.shared.deviceToken }
    ) {
        self.api = api
        self.storage = storage
        self.deviceTokenProvider = deviceTokenProvider
    }

    // MARK: - Start

    /// Starts a new Live Activity for the given transaction and returns the push token hex string.
    ///
    /// The Live Activity is only kept when a valid APNs push token can be obtained.
    /// If the system denies the token request (e.g. on Simulator or missing entitlement)
    /// or does not deliver it within `pushTokenTimeout`, the activity is ended immediately
    /// and an empty string is returned so the caller can proceed with transaction
    /// registration without Live Activity support.
    func start(txId: String) async -> String {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            Log.print.warning("⚠️ Live Activities disabled by user.")
            return ""
        }

        do {
            let attributes = TransactionActivityAttributes(txId: txId)
            let initialState = TransactionActivityAttributes.ContentState(
                confirmations: 0,
                status: .pending,
                txId: txId
            )

            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: initialState, staleDate: Self.makeStaleDate()),
                pushType: .token
            )

            let tokenHex = await awaitPushToken(for: activity)

            guard !tokenHex.isEmpty else {
                Log.print.warning("⚠️ Push token not received — ending the Live Activity.")
                await activity.end(nil, dismissalPolicy: .immediate)
                return ""
            }

            // Ends any previous activity for the same transaction so only one is shown.
            if let previous = activities[txId], previous.id != activity.id {
                stopObserving(txId: txId)
                await previous.end(nil, dismissalPolicy: .immediate)
            }

            activities[txId] = activity
            storeRegisteredToken(tokenHex, for: txId)
            observe(activity)
            Log.print.info("🏃 Live Activity started — activityToken: \(Log.redacted(tokenHex))")
            return tokenHex

        } catch {
            Log.print.warning("⚠️ Live Activity not started: \(error.localizedDescription)")
            return ""
        }
    }

    // MARK: - Resume

    /// Picks up Live Activities that survived an app relaunch and resumes observing
    /// their push tokens. Call once at launch.
    ///
    /// If an activity's current token differs from the one last registered with the
    /// backend (rotated while the app was not running), it is re-registered.
    func resumeExistingActivities() {
        for activity in Activity<TransactionActivityAttributes>.activities {
            switch activity.activityState {
            case .active, .stale:
                let txId = activity.attributes.txId
                activities[txId] = activity
                observe(activity)
                Log.print.info("🔁 Resumed Live Activity for txId: \(txId)")

                if let token = activity.pushToken {
                    Task { await self.handlePushToken(token.hexString, txId: txId) }
                }
            default:
                continue
            }
        }
    }

    // MARK: - Update

    /// Updates the Live Activity of `response.txId` with data from a server response.
    func update(with response: WatchTransactionResponse) async {
        guard let activity = activities[response.txId] else { return }

        let updatedState = TransactionActivityAttributes.ContentState(
            confirmations: response.confirmations,
            status: response.status,
            txId: response.txId,
            valueBtc: response.valueBtc,
            feeSats: response.feeSats,
            estimatedMinutes: response.estimatedMinutes,
            senderAddress: response.senderAddress,
            blockPosition: response.blockPosition
        )

        await activity.update(.init(state: updatedState, staleDate: Self.makeStaleDate()))
    }

    // MARK: - End

    /// Ends the Live Activity of `txId` immediately and stops observing it.
    func end(txId: String) async {
        let activity = activities[txId]
        stopObserving(txId: txId)
        await activity?.end(nil, dismissalPolicy: .immediate)
    }

    // MARK: - Push token rotation

    /// Re-registers the transaction with the backend when ActivityKit hands out a push
    /// token different from the one last registered for `txId`.
    ///
    /// Uses `POST /tx/watch` (the only endpoint available), relying on the server to
    /// treat a repeated watch for the same txId as an update of its tokens.
    func handlePushToken(_ tokenHex: String, txId: String) async {
        guard !tokenHex.isEmpty,
              tokenHex != registeredToken(for: txId),
              tokensBeingRegistered[txId] != tokenHex else { return }

        // Never register an empty device token. The previous push token stays stored,
        // so the next token update or launch tries again.
        guard let deviceToken = deviceTokenProvider(), !deviceToken.isEmpty else {
            Log.print.warning("[LiveActivity] No APNs device token available, push token not re-registered.")
            return
        }

        tokensBeingRegistered[txId] = tokenHex
        defer { tokensBeingRegistered[txId] = nil }

        Log.print.info("🔄 Live Activity push token changed for txId: \(txId) — re-registering.")
        do {
            let response = try await api.watchTransaction(
                txId: txId,
                deviceToken: deviceToken,
                activityToken: tokenHex
            )
            // The activity may have ended while the request was in flight.
            guard activities[txId] != nil else { return }
            storeRegisteredToken(tokenHex, for: txId)
            await update(with: response)
        } catch {
            // Keep the previous token stored so the next update or launch retries.
            Log.print.error("[LiveActivity] Failed to re-register push token: \(error.localizedDescription)")
        }
    }

    // MARK: - Private

    /// Content state is considered outdated if no update arrives within `staleInterval`.
    private static func makeStaleDate() -> Date {
        Date().addingTimeInterval(staleInterval)
    }

    /// Observes the activity's push token updates and lifecycle until it ends.
    private func observe(_ activity: Activity<TransactionActivityAttributes>) {
        let txId = activity.attributes.txId
        observationTasks[txId]?.forEach { $0.cancel() }

        let tokenTask = Task { [weak self] in
            for await tokenData in activity.pushTokenUpdates {
                guard let self else { return }
                await self.handlePushToken(tokenData.hexString, txId: txId)
            }
        }

        let activityID = activity.id
        let stateTask = Task { [weak self] in
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                // Only clean up if this activity is still the one managed for `txId`.
                if self?.activities[txId]?.id == activityID {
                    self?.stopObserving(txId: txId)
                }
                return
            }
        }

        observationTasks[txId] = [tokenTask, stateTask]
    }

    /// Cancels the observation tasks of `txId` and forgets its activity and token.
    private func stopObserving(txId: String) {
        observationTasks[txId]?.forEach { $0.cancel() }
        observationTasks[txId] = nil
        activities[txId] = nil
        storage.removeObject(forKey: Self.tokenKey(for: txId))
    }

    private static func tokenKey(for txId: String) -> String {
        "live_activity_registered_token_\(txId)"
    }

    private func registeredToken(for txId: String) -> String? {
        storage.string(forKey: Self.tokenKey(for: txId))
    }

    private func storeRegisteredToken(_ tokenHex: String, for txId: String) {
        storage.set(tokenHex, forKey: Self.tokenKey(for: txId))
    }

    /// Returns the first push token for the activity as a hex string, or an empty
    /// string if none arrives within `pushTokenTimeout`.
    ///
    /// Fast path: `activity.pushToken` is checked synchronously first, since the system
    /// can populate it immediately after `Activity.request`. Only if it is nil do we
    /// subscribe to `pushTokenUpdates`. This avoids the race where the token is emitted
    /// before the async subscription starts.
    private func awaitPushToken(for activity: Activity<TransactionActivityAttributes>) async -> String {
        // Fast path — token already available right after Activity.request.
        if let token = activity.pushToken {
            Log.print.info("⚡️ Push token available immediately.")
            return token.hexString
        }

        // Slow path — wait for the token via the async stream with a timeout.
        return await withTaskGroup(of: String.self) { group in
            defer { group.cancelAll() }

            group.addTask {
                for await tokenData in activity.pushTokenUpdates {
                    return tokenData.hexString
                }
                return ""
            }

            group.addTask {
                try? await Task.sleep(for: Self.pushTokenTimeout)
                guard !Task.isCancelled else { return "" }
                Log.print.warning("⏱️ Push token not received within timeout.")
                return ""
            }

            return await group.next() ?? ""
        }
    }
}

// MARK: - Data + hex

private extension Data {
    /// Lowercase hexadecimal representation, as expected by APNs.
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
