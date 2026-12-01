import SwiftData
import SwiftUI
import TipKit

@main
struct SatStackApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    /// Controls which tab is visible. Injected as an environment object so
    /// any view can switch tabs programmatically (e.g. from a widget action).
    @StateObject private var tabSelection: AppTabSelection

    /// App-level coordinator: navigation between modules (e.g. from a tapped notification).
    @StateObject private var mainCoordinator: MainCoordinator

    /// Controls the welcome screen shown on first launch.
    @State private var showWelcome = !UserDefaults.standard.hasSeenWelcome

    /// Shared ModelContainer for SwiftData persistence.
    /// Created once at app launch from the versioned schema (`SatStackSchemaV1`).
    /// A store that cannot be opened is recovered instead of crashing the app:
    /// see `ModelContainerFactory`.
    private let modelContainer: ModelContainer

    init() {
        let tabSelection = AppTabSelection()
        _tabSelection = StateObject(wrappedValue: tabSelection)
        _mainCoordinator = StateObject(wrappedValue: MainCoordinator(tabSelection: tabSelection))

        // Opens the store now, at launch, and shares its container with SwiftUI.
        self.modelContainer = SwiftDataStorable.shared.modelContainer

        #if DEBUG
        // Show every tip again on each debug launch; never wipe tip state in production.
        try? Tips.resetDatastore()
        #endif
        try? Tips.configure()
    }

    var body: some Scene {
        WindowGroup {
            TabView(selection: $tabSelection.selectedTab) {
                HomeViewFactory.build()
                    .tabItem {
                        Label {
                            Text("Home")
                        } icon: {
                            Image(systemName: "house.fill")
                        }
                    }
                    .tag(AppTab.home)

                #if WALLET_ENABLED
                WalletsViewFactory.build()
                    .tabItem {
                        Label {
                            Text("Wallets")
                        } icon: {
                            Image(systemName: "creditcard")
                        }
                    }
                    .tag(AppTab.wallets)
                #endif

                TransactionListViewFactory.build(mainCoordinator: mainCoordinator)
                    .tabItem {
                        Label {
                            Text("Watching")
                        } icon: {
                            Image(systemName: "list.bullet")
                        }
                    }
                    .tag(AppTab.watching)

                SettingsViewFactory.build()
                    .tabItem {
                        Label {
                            Text("Settings")
                        } icon: {
                            Image(systemName: "gear")
                        }
                    }
                    .tag(AppTab.settings)
            }
            .environmentObject(tabSelection)
            .modelContainer(modelContainer)
            .onOpenURL { url in
                handleDeepLink(url)
            }
            // Notification taps. Cold launch: the pending route is replayed on subscribe.
            // Warm launch: each tap is delivered once the router has stored it.
            .onReceive(NotificationRouter.shared.pendingRoutes) { _ in
                handleNotificationRoute()
            }
            // Marked as seen on any dismissal: the Continue button or a swipe down.
            .sheet(isPresented: $showWelcome, onDismiss: markWelcomeAsSeen) {
                WelcomeView {
                    showWelcome = false
                }
                .presentationDetents([.large])
            }
        }
    }

    // MARK: - Welcome

    private func markWelcomeAsSeen() {
        UserDefaults.standard.hasSeenWelcome = true
    }

    // MARK: - Notifications

    private func handleNotificationRoute() {
        guard let route = NotificationRouter.shared.consumePendingRoute() else { return }
        Log.print.info("[Notification] Opening the route of a tapped notification.")
        mainCoordinator.navigate(to: route)
    }

    // MARK: - Deep Link

    private func handleDeepLink(_ url: URL) {
        guard url.scheme == "satstack" else { return }

        switch url.host {
        case "wallets":
            #if WALLET_ENABLED
            tabSelection.selectedTab = .wallets
            #else
            Log.print.warning("[DeepLink] Wallets are not available in this build, ignoring: \(url.absoluteString)")
            #endif
        default:
            Log.print.warning("[DeepLink] Unhandled URL: \(url.absoluteString)")
        }
    }
}
