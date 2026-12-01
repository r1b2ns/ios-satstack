import Foundation

/// The tabs of the root TabView.
///
/// A tab whose feature is not compiled into the build has no case, so it can
/// never be selected: `wallets` only exists when `WALLET_ENABLED` is set (Debug).
enum AppTab: Hashable {
    case home
    #if WALLET_ENABLED
    case wallets
    #endif
    case watching
    case settings
}

/// Shared observable that controls which tab is visible in the root TabView.
///
/// Inject via `.environmentObject(tabSelection)` at the app root so any view
/// can switch tabs without coupling to the parent hierarchy.
final class AppTabSelection: ObservableObject {
    @Published var selectedTab: AppTab = .home
}
