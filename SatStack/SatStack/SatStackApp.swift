import SwiftData
import SwiftUI
import TipKit

@main
struct SatStackApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    /// Controls which tab is visible. Injected as an environment object so
    /// any view can switch tabs programmatically (e.g. from a widget action).
    @StateObject private var tabSelection = AppTabSelection()

    /// Controls the welcome screen shown on first launch.
    @State private var showWelcome = !UserDefaults.standard.bool(forKey: "hasSeenWelcome")

    /// Shared ModelContainer for SwiftData persistence.
    /// Created once at app launch; the schema includes only `PersistedItem`.
    private let modelContainer: ModelContainer

    init() {
        do {
            let container = try ModelContainer(for: PersistedItem.self)
            self.modelContainer = container
            SwiftDataStorable.shared = SwiftDataStorable(modelContainer: container)
        } catch {
            fatalError("Failed to create ModelContainer: \(error)")
        }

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

                TransactionListViewFactory.build()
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
            .sheet(isPresented: $showWelcome) {
                WelcomeView {
                    UserDefaults.standard.set(true, forKey: "hasSeenWelcome")
                    showWelcome = false
                }
                .presentationDetents([.large])
            }
        }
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
