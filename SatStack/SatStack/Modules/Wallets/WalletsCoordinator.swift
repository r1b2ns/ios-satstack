import SwiftUI

// MARK: - Coordinator

/// Manages the navigation of the Wallets module.
///
/// Exposed via `environmentObject` so any view in the module
/// can trigger transitions without direct coupling.
///
/// The module pushes no screens of its own: a selected wallet's detail is shown in
/// place of the card stack, and the other flows are sheets driven by `WalletsUiState`.
/// `path` stays so the module keeps the shared coordinator shape; add a route enum,
/// its `navigate*()` methods and their destinations when a pushed screen is needed.
final class WalletsCoordinator: MainCoordinatorProtocol {

    @Published var path = NavigationPath()
}
