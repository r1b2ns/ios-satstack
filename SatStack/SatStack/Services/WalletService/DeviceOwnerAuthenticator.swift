import Foundation
import LocalAuthentication

// MARK: - DeviceOwnerAuthenticationResult

/// Outcome of a device-owner authentication request.
enum DeviceOwnerAuthenticationResult: Equatable {

    /// The device owner authenticated (Face ID, Touch ID or the device passcode).
    case authenticated

    /// The user cancelled or failed to authenticate.
    case denied

    /// The device has no passcode, so its owner cannot be verified.
    case unavailable

    /// Shown when a protected wallet action is refused because no passcode is set.
    static var unavailableMessage: String {
        String(localized: "Set up a device passcode in Settings to protect your wallet before continuing.")
    }
}

// MARK: - DeviceOwnerAuthenticating

/// Confirms that the person holding the device is its owner before a sensitive
/// wallet action: sending bitcoin, revealing a seed phrase or deleting a wallet.
protocol DeviceOwnerAuthenticating {

    /// Asks the device owner to authenticate.
    /// - Parameter reason: Localized explanation shown in the system prompt.
    func authenticate(reason: String) async -> DeviceOwnerAuthenticationResult
}

// MARK: - DeviceOwnerAuthenticator

/// `LocalAuthentication` implementation using `.deviceOwnerAuthentication`, so biometrics
/// fall back to the device passcode (and a biometry lockout does not lock the user out).
///
/// When the device has no passcode the action is refused (`.unavailable`) rather than
/// allowed without any check: anyone holding an unlocked phone could otherwise move the
/// funds or copy the seed phrase.
struct DeviceOwnerAuthenticator: DeviceOwnerAuthenticating {

    func authenticate(reason: String) async -> DeviceOwnerAuthenticationResult {
        let context = LAContext()
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            Log.print.warning("[Auth] Device owner authentication unavailable: \(policyError?.localizedDescription ?? "unknown reason")")
            return .unavailable
        }

        do {
            let success = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
            return success ? .authenticated : .denied
        } catch {
            Log.print.warning("[Auth] Device owner authentication not granted: \(error.localizedDescription)")
            return .denied
        }
    }
}
