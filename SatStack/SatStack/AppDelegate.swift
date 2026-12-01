import UIKit
import UserNotifications
#if DEBUG
import netfox
#endif

class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {

        #if DEBUG
        NFX.sharedInstance().start()
        #endif

        // Mirror the balance format to the App Group so the Live Activity uses it.
        UserDefaults.standard.syncPreferredBalanceFormatToAppGroup()

        #if WALLET_ENABLED
        // Log the current sync mode for debugging.
        let syncMode = UserDefaults.standard.preferredSyncMode
        Log.print.info("[App] SyncMode: \(syncMode.displayName) (\(syncMode.rawValue))")

        // Register the background processing task for wallet synchronisation.
        BackgroundSyncManager.shared.registerBackgroundTask()
        #endif

        // Resume push-token observation for transaction Live Activities that are
        // still on the Lock Screen from a previous launch.
        LiveActivityManager.shared.resumeExistingActivities()

        // Set up the notification center
        UNUserNotificationCenter.current().delegate = self

        // Re-register for remote notifications if the user has already granted permission.
        // Permission is requested contextually (watch transaction / add wallet), not on launch.
        Task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            if settings.authorizationStatus == .authorized {
                await MainActor.run {
                    UIApplication.shared.registerForRemoteNotifications()
                }
            }
        }

        return true
    }

    // MARK: - APNs token

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        // Convert the token to a hexadecimal string
        let tokenString = deviceToken.map { String(format: "%02x", $0) }.joined()

        Log.print.info("✅ APNs token received: \(Log.redacted(tokenString))")

        // Save the token to the manager
        APNsTokenManager.shared.saveToken(tokenString)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Log.print.error("❌ Failed to register for remote notifications: \(error.localizedDescription)")
        // Keep the last good token: a failed registration is often temporary.
        APNsTokenManager.shared.handleRegistrationFailure(error)
    }

    // MARK: - UNUserNotificationCenterDelegate

    // Called when a notification arrives while the app is in the foreground
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        Log.print.info("📬 Notification received in foreground")
        return [.banner, .sound, .badge]
    }

    // Called when the user interacts with a notification, including the tap that launches the app.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        Log.print.info("👆 User interacted with notification")

        // Log only the payload's top-level keys: values may carry txids or tokens.
        let userInfo = response.notification.request.content.userInfo
        let payloadKeys = userInfo.keys.map { "\($0)" }.sorted().joined(separator: ", ")
        Log.print.info("📦 Payload keys: [\(payloadKeys)]")

        // Hand the tap to the SwiftUI layer, which routes it through MainCoordinator.
        let route = NotificationRouter.route(for: userInfo)
        await MainActor.run {
            NotificationRouter.shared.open(route)
        }
    }
}
