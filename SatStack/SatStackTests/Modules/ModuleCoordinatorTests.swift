import SwiftUI
import XCTest
@testable import SatStack

/// Covers the navigation of the module coordinators: each `navigate*()` pushes its
/// route, presentations toggle their flag, and `popToRoot()` empties the stack.
final class ModuleCoordinatorTests: XCTestCase {

    // MARK: - Settings

    func test_settings_eachNavigationPushesItsRoute() {
        let cases: [(SettingsRoute, (SettingsCoordinator) -> Void)] = [
            (.notifications, { $0.navigateToNotifications() }),
            (.about, { $0.navigateToAbout() }),
            (.network, { $0.navigateToNetwork() }),
            (.openSourceSoftware, { $0.navigateToOpenSourceSoftware() }),
            (.buyMeACoffee, { $0.navigateToBuyMeACoffee() }),
            (.fiatCurrency, { $0.navigateToFiatCurrency() }),
            (.balanceFormat, { $0.navigateToBalanceFormat() }),
            (.syncMode, { $0.navigateToSyncMode() }),
            (.bitcoinWhitepaper, { $0.navigateToBitcoinWhitepaper() })
        ]

        for (route, navigate) in cases {
            let sut = SettingsCoordinator()

            navigate(sut)

            XCTAssertEqual(sut.path, Self.path(route), "\(route)")
        }
    }

    func test_settings_navigationsStackUpAndPopToRootEmptiesThem() {
        let sut = SettingsCoordinator()

        sut.navigateToAbout()
        sut.navigateToOpenSourceSoftware()

        XCTAssertEqual(sut.path, Self.path(SettingsRoute.about, SettingsRoute.openSourceSoftware))

        sut.popToRoot()

        XCTAssertTrue(sut.path.isEmpty)
    }

    // MARK: - Send Bitcoin

    func test_sendBitcoin_reviewThenSuccess() {
        let sut = SendBitcoinCoordinator()

        sut.navigateToReview()
        sut.navigateToSuccess()

        XCTAssertEqual(sut.path, Self.path(SendBitcoinRoute.reviewTransaction, SendBitcoinRoute.transactionSuccess))
    }

    // MARK: - Home

    func test_home_presentsTheCustomizeSheet() {
        let sut = HomeCoordinator()
        XCTAssertFalse(sut.showCustomizeWidgets)

        sut.presentCustomizeWidgets()

        XCTAssertTrue(sut.showCustomizeWidgets)
        XCTAssertTrue(sut.path.isEmpty, "Customizing is a sheet, not a pushed screen")
    }

    // MARK: - Wallets

    func test_wallets_navigateToDetailPushesTheWallet() {
        let sut = WalletsCoordinator()
        let walletId = UUID()

        sut.navigateToDetail(walletId: walletId)

        XCTAssertEqual(sut.path, Self.path(WalletsRoute.detail(walletId: walletId)))
    }

    // MARK: - Helpers

    private static func path<Route: Hashable>(_ routes: Route...) -> NavigationPath {
        var path = NavigationPath()
        routes.forEach { path.append($0) }
        return path
    }
}
