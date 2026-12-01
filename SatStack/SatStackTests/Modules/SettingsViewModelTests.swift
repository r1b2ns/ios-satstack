import XCTest
@testable import SatStack

/// Covers how the Settings view model follows the stored preferences and keeps the
/// home screen widgets in step with them.
@MainActor
final class SettingsViewModelTests: XCTestCase {

    // MARK: - Doubles

    /// Records reload requests; `onReload` lets a test wait for one.
    private final class SpyWidgetReloader: WidgetTimelineReloading {
        private(set) var reloadCount = 0
        var onReload: (() -> Void)?

        func reloadAllTimelines() {
            reloadCount += 1
            onReload?()
        }
    }

    // MARK: - Fixtures

    private static let suiteName = "SettingsViewModelTests"
    private static let currencyKey = "preferredFiatCurrency"
    private static let balanceFormatKey = "preferredBalanceFormat"

    private var defaults: UserDefaults!
    private var reloader: SpyWidgetReloader!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults.set(FiatCurrency.usd.rawValue, forKey: Self.currencyKey)
        defaults.set(BalanceDisplayFormat.bitcoin.rawValue, forKey: Self.balanceFormatKey)
        reloader = SpyWidgetReloader()
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        reloader = nil
        super.tearDown()
    }

    private func makeSUT(rateAppURL: URL? = nil) -> SettingsViewModel {
        SettingsViewModel(
            tokenManager: APNsTokenManager(storage: UserDefaultsStorable(defaults: defaults)),
            userDefaults: defaults,
            widgetReloader: reloader,
            rateAppURL: rateAppURL
        )
    }

    /// Changes `key` and announces it as the app's preference screens do.
    private func store(_ value: String, forKey key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: defaults)
    }

    // MARK: - Initial state

    func test_init_showsTheStoredPreferences() {
        defaults.set(FiatCurrency.eur.rawValue, forKey: Self.currencyKey)
        defaults.set(BalanceDisplayFormat.sats.rawValue, forKey: Self.balanceFormatKey)

        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.preferredCurrency, .eur)
        XCTAssertEqual(sut.uiState.preferredBalanceFormat, .sats)
        XCTAssertEqual(reloader.reloadCount, 0)
    }

    // MARK: - Rate the app

    func test_rateAppURL_isTheConfiguredReviewPage() {
        let url = AppStoreReviewLink.url(appStoreID: "1234567890")

        let sut = makeSUT(rateAppURL: url)

        XCTAssertEqual(sut.uiState.rateAppURL, url)
    }

    func test_rateAppURL_withoutAnAppStoreID_hidesTheRow() {
        let sut = makeSUT(rateAppURL: AppStoreReviewLink.url(appStoreID: ""))

        XCTAssertNil(sut.uiState.rateAppURL)
    }

    // MARK: - Widget reload

    func test_currencyChange_updatesTheStateAndReloadsTheWidgets() async {
        let sut = makeSUT()
        let reloaded = expectation(description: "widgets reloaded")
        reloader.onReload = { reloaded.fulfill() }

        store(FiatCurrency.jpy.rawValue, forKey: Self.currencyKey)

        await fulfillment(of: [reloaded], timeout: 2)
        XCTAssertEqual(sut.uiState.preferredCurrency, .jpy)
        XCTAssertEqual(reloader.reloadCount, 1)
    }

    func test_balanceFormatChange_updatesTheStateAndReloadsTheWidgets() async {
        let sut = makeSUT()
        let reloaded = expectation(description: "widgets reloaded")
        reloader.onReload = { reloaded.fulfill() }

        store(BalanceDisplayFormat.bip177.rawValue, forKey: Self.balanceFormatKey)

        await fulfillment(of: [reloaded], timeout: 2)
        XCTAssertEqual(sut.uiState.preferredBalanceFormat, .bip177)
        XCTAssertEqual(reloader.reloadCount, 1)
    }

    func test_unrelatedChange_doesNotReloadTheWidgets() async {
        let sut = makeSUT()
        let reloaded = expectation(description: "widgets reloaded")
        reloaded.isInverted = true
        reloader.onReload = { reloaded.fulfill() }

        store("value", forKey: "someOtherSetting")

        await fulfillment(of: [reloaded], timeout: 0.5)
        XCTAssertEqual(sut.uiState.preferredCurrency, .usd)
        XCTAssertEqual(reloader.reloadCount, 0)
    }
}
