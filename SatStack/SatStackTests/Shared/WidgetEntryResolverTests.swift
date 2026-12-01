import XCTest
@testable import SatStack

/// Covers how the home screen widgets build their entries: a successful fetch, the
/// last stored value after a failed fetch, the "unavailable" state, the refresh
/// schedule and the App Group records they read.
final class WidgetEntryResolverTests: XCTestCase {

    // MARK: - Fixtures

    private struct FetchFailed: Error {}

    private static let suiteName = "WidgetEntryResolverTests"
    private static let fees = RecommendedFeesResponse(fastestFee: 21, halfHourFee: 13, hourFee: 8, economyFee: 3, minimumFee: 1)
    private static let fetchedAt = Date(timeIntervalSince1970: 1_764_585_120) // 2025-12-01 10:32 UTC

    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: Self.suiteName)
        defaults.removePersistentDomain(forName: Self.suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: Self.suiteName)
        defaults = nil
        super.tearDown()
    }

    // MARK: - resolve

    func test_resolve_fetchSucceeds_isCurrentAndIgnoresTheStoredValue() async {
        var didReadStoredValue = false

        let state = await WidgetEntryResolver.resolve(
            fetch: { Self.fees },
            lastKnown: {
                didReadStoredValue = true
                return AppGroupRecord(value: RecommendedFeesResponse(fastestFee: 1, halfHourFee: 1, hourFee: 1, economyFee: 1, minimumFee: 1), fetchedAt: Self.fetchedAt)
            }
        )

        XCTAssertEqual(state, .current(Self.fees))
        XCTAssertFalse(didReadStoredValue)
    }

    func test_resolve_fetchFails_showsTheLastStoredValueWithItsFetchTime() async {
        let state = await WidgetEntryResolver.resolve(
            fetch: { () async throws -> RecommendedFeesResponse in throw FetchFailed() },
            lastKnown: { AppGroupRecord(value: Self.fees, fetchedAt: Self.fetchedAt) }
        )

        XCTAssertEqual(state, .lastKnown(Self.fees, fetchedAt: Self.fetchedAt))
        XCTAssertEqual(state.value, Self.fees)
        XCTAssertEqual(state.lastUpdated, Self.fetchedAt)
    }

    func test_resolve_fetchFailsWithNothingStored_isUnavailable() async {
        let state = await WidgetEntryResolver.resolve(
            fetch: { () async throws -> RecommendedFeesResponse in throw FetchFailed() },
            lastKnown: { nil }
        )

        XCTAssertEqual(state, .unavailable)
        XCTAssertNil(state.value, "No sample value may stand in for real data")
        XCTAssertNil(state.lastUpdated)
    }

    // MARK: - nextRefreshDate

    func test_nextRefreshDate_afterSuccess_usesTheRefreshInterval() {
        let now = Date(timeIntervalSince1970: 1_000_000)

        let date = WidgetEntryResolver.nextRefreshDate(
            for: WidgetDataState.current(Self.fees),
            refreshInterval: 3_600,
            now: now
        )

        XCTAssertEqual(date, now.addingTimeInterval(3_600))
    }

    func test_nextRefreshDate_afterFailure_retriesWithinFiveMinutes() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let states: [WidgetDataState<RecommendedFeesResponse>] = [
            .lastKnown(Self.fees, fetchedAt: Self.fetchedAt),
            .unavailable
        ]

        for state in states {
            let date = WidgetEntryResolver.nextRefreshDate(for: state, refreshInterval: 3_600, now: now)
            XCTAssertEqual(date, now.addingTimeInterval(5 * 60), "\(state)")
        }
    }

    func test_nextRefreshDate_afterFailure_neverWaitsLongerThanTheRefreshInterval() {
        let now = Date(timeIntervalSince1970: 1_000_000)

        let date = WidgetEntryResolver.nextRefreshDate(
            for: WidgetDataState<RecommendedFeesResponse>.unavailable,
            refreshInterval: 60,
            now: now
        )

        XCTAssertEqual(date, now.addingTimeInterval(60))
    }

    // MARK: - lastUpdatedText

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }

    func test_lastUpdatedText_sameDay_showsOnlyTheTime() {
        let now = Self.fetchedAt.addingTimeInterval(2 * 3_600)

        let text = WidgetEntryResolver.lastUpdatedText(
            for: Self.fetchedAt,
            now: now,
            locale: Locale(identifier: "en_US"),
            calendar: utcCalendar
        )

        XCTAssertTrue(text.contains("10:32"), text)
        XCTAssertFalse(text.contains("Dec"), text)
    }

    func test_lastUpdatedText_earlierDay_showsTheDayAndTheTime() {
        let now = Self.fetchedAt.addingTimeInterval(2 * 86_400)

        let text = WidgetEntryResolver.lastUpdatedText(
            for: Self.fetchedAt,
            now: now,
            locale: Locale(identifier: "en_US"),
            calendar: utcCalendar
        )

        XCTAssertTrue(text.contains("10:32"), text)
        XCTAssertTrue(text.contains("Dec"), text)
    }

    // MARK: - WidgetDataState

    func test_map_keepsTheStateAndTheFetchTime() {
        XCTAssertEqual(WidgetDataState.current(Self.fees).map(\.hourFee), .current(8))
        XCTAssertEqual(
            WidgetDataState.lastKnown(Self.fees, fetchedAt: Self.fetchedAt).map(\.hourFee),
            .lastKnown(8, fetchedAt: Self.fetchedAt)
        )
        XCTAssertEqual(WidgetDataState<RecommendedFeesResponse>.unavailable.map(\.hourFee), .unavailable)
    }

    // MARK: - App Group records

    func test_record_roundTripsTheValueAndItsFetchTime() {
        AppGroupStore.saveRecord(Self.fees, fetchedAt: Self.fetchedAt, forKey: "fees", in: defaults)

        let record = AppGroupStore.loadRecord(RecommendedFeesResponse.self, forKey: "fees", in: defaults)

        XCTAssertEqual(record, AppGroupRecord(value: Self.fees, fetchedAt: Self.fetchedAt))
    }

    func test_record_savedWithoutAFetchTimeIsIgnored() throws {
        // The format written before fetch times were stored: its age is unknown.
        defaults.set(try JSONEncoder().encode(Self.fees), forKey: "fees")

        XCTAssertNil(AppGroupStore.loadRecord(RecommendedFeesResponse.self, forKey: "fees", in: defaults))
    }

    func test_record_missingIsNil() {
        XCTAssertNil(AppGroupStore.loadRecord(RecommendedFeesResponse.self, forKey: "fees", in: defaults))
    }

    // MARK: - PricesResponse

    func test_prices_priceFollowsTheRequestedCurrency() {
        let prices = PricesResponse(time: 0, usd: 1, eur: 2, gbp: 3, cad: 4, chf: 5, aud: 6, jpy: 7)

        XCTAssertEqual(prices.price(for: "EUR"), 2)
        XCTAssertEqual(prices.price(for: "JPY"), 7)
        XCTAssertEqual(prices.price(for: "XXX"), 1, "An unknown code falls back to USD")
        XCTAssertEqual(FiatCurrency.gbp.price(from: prices), 3, "The app and the widget read the same price")
    }

    // MARK: - FearAndGreedEntry

    func test_fearAndGreedScore_parsesTheValue() {
        let valid = FearAndGreedEntry(value: "73", valueClassification: "Greed", timestamp: "0", timeUntilUpdate: nil)
        let invalid = FearAndGreedEntry(value: "n/a", valueClassification: "Greed", timestamp: "0", timeUntilUpdate: nil)

        XCTAssertEqual(valid.score, 73)
        XCTAssertNil(invalid.score)
    }
}
