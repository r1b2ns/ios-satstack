import XCTest
@testable import SatStack

/// Covers the App Group store shared by the app and the widget extension: the fetched
/// values with their fetch time, the defaults, the last good value a failed fetch falls
/// back to, and the preferences the app mirrors for the widgets.
///
/// Every test uses isolated UserDefaults suites, never the real App Group.
final class AppGroupStoreTests: XCTestCase {

    // MARK: - Fixtures

    private struct FetchFailed: Error {}

    private static let fetchedAt = Date(timeIntervalSince1970: 1_764_585_120)
    private static let fees = RecommendedFeesResponse(fastestFee: 21, halfHourFee: 13, hourFee: 8, economyFee: 3, minimumFee: 1)
    private static let prices = PricesResponse(time: 1_764_585_120, usd: 98_000, eur: 90_000, gbp: 77_000, cad: 134_000, chf: 86_000, aud: 150_000, jpy: 14_700_000)
    private static let halving = HalvingInfo(currentBlockHeight: 900_000, averageBlockTime: 600, now: fetchedAt)
    private static let fearAndGreed = FearAndGreedEntry(value: "72", valueClassification: "Greed", timestamp: "1764585120", timeUntilUpdate: "3600")

    /// Stands in for the App Group suite.
    private var appGroup: UserDefaults!
    /// Stands in for the app's standard defaults.
    private var app: UserDefaults!
    private var suiteNames: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        appGroup = try makeSuite()
        app = try makeSuite()
    }

    override func tearDown() {
        suiteNames.forEach { UserDefaults().removePersistentDomain(forName: $0) }
        suiteNames = []
        appGroup = nil
        app = nil
        super.tearDown()
    }

    private func makeSuite() throws -> UserDefaults {
        let name = "AppGroupStoreTests.\(UUID().uuidString)"
        suiteNames.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    // MARK: - Suite

    func test_suiteName_isTheAppGroupOfTheBuild() {
        XCTAssertEqual(AppGroupStore.suiteName, Bundle.main.infoDictionary?["APP_GROUP_IDENTIFIER"] as? String)
        XCTAssertTrue(AppGroupStore.suiteName.hasPrefix("group."), AppGroupStore.suiteName)
    }

    // MARK: - Writes and reads

    func test_fees_roundTripWithTheirFetchTime() {
        AppGroupStore.saveFees(Self.fees, fetchedAt: Self.fetchedAt, in: appGroup)

        XCTAssertEqual(AppGroupStore.loadFees(in: appGroup), AppGroupRecord(value: Self.fees, fetchedAt: Self.fetchedAt))
    }

    func test_prices_roundTripWithTheirFetchTime() {
        AppGroupStore.savePrices(Self.prices, fetchedAt: Self.fetchedAt, in: appGroup)

        XCTAssertEqual(AppGroupStore.loadPrices(in: appGroup), AppGroupRecord(value: Self.prices, fetchedAt: Self.fetchedAt))
    }

    func test_halving_roundTripsWithItsFetchTime() {
        AppGroupStore.saveHalving(Self.halving, fetchedAt: Self.fetchedAt, in: appGroup)

        XCTAssertEqual(AppGroupStore.loadHalving(in: appGroup), AppGroupRecord(value: Self.halving, fetchedAt: Self.fetchedAt))
    }

    func test_fearAndGreed_roundTripsWithItsFetchTime() {
        AppGroupStore.saveFearAndGreed(Self.fearAndGreed, fetchedAt: Self.fetchedAt, in: appGroup)

        XCTAssertEqual(AppGroupStore.loadFearAndGreed(in: appGroup), AppGroupRecord(value: Self.fearAndGreed, fetchedAt: Self.fetchedAt))
    }

    func test_save_usesTheKeysOfEarlierBuilds() {
        AppGroupStore.saveFees(Self.fees, fetchedAt: Self.fetchedAt, in: appGroup)
        AppGroupStore.savePrices(Self.prices, fetchedAt: Self.fetchedAt, in: appGroup)
        AppGroupStore.saveHalving(Self.halving, fetchedAt: Self.fetchedAt, in: appGroup)
        AppGroupStore.saveFearAndGreed(Self.fearAndGreed, fetchedAt: Self.fetchedAt, in: appGroup)

        for key in ["widget_recommended_fees", "widget_fiat_prices", "widget_halving_info", "widget_fear_and_greed"] {
            XCTAssertNotNil(appGroup.data(forKey: key), key)
        }
    }

    func test_save_withoutAFetchTime_usesNow() throws {
        let before = Date()

        AppGroupStore.saveFees(Self.fees, in: appGroup)

        let record = try XCTUnwrap(AppGroupStore.loadFees(in: appGroup))
        XCTAssertGreaterThanOrEqual(record.fetchedAt.timeIntervalSince1970, before.timeIntervalSince1970.rounded(.down))
        XCTAssertLessThanOrEqual(record.fetchedAt, Date())
    }

    // MARK: - Defaults

    func test_emptyStore_hasNoValues() {
        XCTAssertNil(AppGroupStore.loadFees(in: appGroup))
        XCTAssertNil(AppGroupStore.loadPrices(in: appGroup))
        XCTAssertNil(AppGroupStore.loadHalving(in: appGroup))
        XCTAssertNil(AppGroupStore.loadFearAndGreed(in: appGroup))
    }

    func test_emptyStore_usesUSDAndNoBalanceFormat() {
        XCTAssertEqual(AppGroupStore.preferredFiatCurrencyCode(in: appGroup), "USD")
        XCTAssertNil(AppGroupStore.preferredBalanceFormatRawValue(in: appGroup), "The Live Activity then shows BTC")
    }

    func test_valueOfAnotherType_isIgnored() {
        AppGroupStore.saveRecord(Self.fees, fetchedAt: Self.fetchedAt, forKey: AppGroupStore.pricesKey, in: appGroup)

        XCTAssertNil(AppGroupStore.loadPrices(in: appGroup))
    }

    func test_unreadableData_isIgnored() {
        appGroup.set(Data("not json".utf8), forKey: AppGroupStore.feesKey)

        XCTAssertNil(AppGroupStore.loadFees(in: appGroup))
    }

    // MARK: - Last good value

    func test_save_replacesTheLastGoodValue() {
        let later = Self.fetchedAt.addingTimeInterval(900)
        let newer = RecommendedFeesResponse(fastestFee: 30, halfHourFee: 20, hourFee: 10, economyFee: 4, minimumFee: 1)

        AppGroupStore.saveFees(Self.fees, fetchedAt: Self.fetchedAt, in: appGroup)
        AppGroupStore.saveFees(newer, fetchedAt: later, in: appGroup)

        XCTAssertEqual(AppGroupStore.loadFees(in: appGroup), AppGroupRecord(value: newer, fetchedAt: later))
    }

    func test_failedFetch_fallsBackToTheLastGoodValueWithItsFetchTime() async {
        AppGroupStore.savePrices(Self.prices, fetchedAt: Self.fetchedAt, in: appGroup)
        let store = appGroup!

        let state = await WidgetEntryResolver.resolve(
            fetch: { () async throws -> PricesResponse in throw FetchFailed() },
            lastKnown: { AppGroupStore.loadPrices(in: store) }
        )

        XCTAssertEqual(state, .lastKnown(Self.prices, fetchedAt: Self.fetchedAt))
    }

    // MARK: - Currency round-trip

    func test_preferredCurrency_isMirroredForTheWidget() {
        app.setPreferredFiatCurrency(.eur, appGroup: appGroup)

        XCTAssertEqual(app.preferredFiatCurrency, .eur)
        XCTAssertEqual(AppGroupStore.preferredFiatCurrencyCode(in: appGroup), "EUR")
    }

    func test_preferredCurrency_roundTripsEveryCurrency() {
        for currency in FiatCurrency.allCases {
            app.setPreferredFiatCurrency(currency, appGroup: appGroup)

            XCTAssertEqual(app.preferredFiatCurrency, currency)
            XCTAssertEqual(FiatCurrency(rawValue: AppGroupStore.preferredFiatCurrencyCode(in: appGroup)), currency)
        }
    }

    func test_preferredCurrency_unknownStoredCode_fallsBackToUSD() {
        app.set("XYZ", forKey: AppGroupStore.preferredFiatCurrencyKey)

        XCTAssertEqual(app.preferredFiatCurrency, .usd)
    }

    // MARK: - Balance format round-trip

    func test_balanceFormat_isMirroredForTheLiveActivity() {
        app.setPreferredBalanceFormat(.sats, appGroup: appGroup)

        XCTAssertEqual(app.preferredBalanceFormat, .sats)
        XCTAssertEqual(AppGroupStore.preferredBalanceFormatRawValue(in: appGroup), "sats")
    }

    func test_balanceFormat_roundTripsEveryFormat() {
        for format in BalanceDisplayFormat.allCases {
            app.setPreferredBalanceFormat(format, appGroup: appGroup)

            XCTAssertEqual(app.preferredBalanceFormat, format)
            XCTAssertEqual(AppGroupStore.preferredBalanceFormatRawValue(in: appGroup).flatMap(BalanceDisplayFormat.init(rawValue:)), format)
        }
    }

    func test_syncBalanceFormat_copiesAChoiceSavedBeforeTheMirrorExisted() {
        app.set(BalanceDisplayFormat.bip177.rawValue, forKey: AppGroupStore.preferredBalanceFormatKey)

        app.syncPreferredBalanceFormatToAppGroup(appGroup)

        XCTAssertEqual(AppGroupStore.preferredBalanceFormatRawValue(in: appGroup), "bip177")
    }

    func test_syncBalanceFormat_withoutAChoice_writesBitcoin() {
        app.syncPreferredBalanceFormatToAppGroup(appGroup)

        XCTAssertEqual(AppGroupStore.preferredBalanceFormatRawValue(in: appGroup), "bitcoin")
    }
}
