import XCTest
@testable import SatStack

/// Covers the Home view model's data loading and its persisted preferences.
@MainActor
final class HomeViewModelTests: XCTestCase {

    // MARK: - Doubles

    private struct Unavailable: Error {}

    /// In-memory `HomePreferencesStoring`.
    private final class StubPreferences: HomePreferencesStoring {
        var savedWidgets: [WidgetConfiguration]?
        var preferredFiatCurrency: FiatCurrency = .usd
        private(set) var saveCount = 0

        func loadActiveWidgets() -> [WidgetConfiguration]? { savedWidgets }

        func saveActiveWidgets(_ widgets: [WidgetConfiguration]) {
            savedWidgets = widgets
            saveCount += 1
        }
    }

    /// Counts fetches; every fetch fails, so nothing is cached or shared with the widgets.
    private final class CountingAPI: AlternativeMeAPIProtocol, MempoolSpaceAPIProtocol {
        private let lock = NSLock()
        private var calls: [String: Int] = [:]

        func count(_ name: String) -> Int { lock.withLock { calls[name, default: 0] } }
        var total: Int { lock.withLock { calls.values.reduce(0, +) } }

        private func record(_ name: String) throws -> Never {
            lock.withLock { calls[name, default: 0] += 1 }
            throw Unavailable()
        }

        func fetchFearAndGreedIndex() async throws -> FearAndGreedIndexResponse { try record("fearAndGreed") }
        func fetchPrices() async throws -> PricesResponse { try record("prices") }
        func fetchDifficultyAdjustment() async throws -> DifficultyAdjustmentResponse { try record("difficulty") }
        func fetchBlock(hash: String) async throws -> BlockResponse { try record("block") }
        func fetchRecommendedFees() async throws -> RecommendedFeesResponse { try record("fees") }
        func fetchBlockTipHeight() async throws -> Int { try record("tipHeight") }
        func fetchTransaction(txId: String) async throws -> MempoolTransactionResponse { try record("transaction") }
        func fetchAddressInfo(address: String) async throws -> AddressInfoResponse { try record("addressInfo") }
        func fetchAddressTransactions(address: String) async throws -> [AddressTransactionResponse] { try record("addressTransactions") }
    }

    /// Returns `prices` from the prices endpoint; every other fetch fails.
    private final class PricesAPI: AlternativeMeAPIProtocol, MempoolSpaceAPIProtocol {
        private let prices: PricesResponse

        init(prices: PricesResponse) {
            self.prices = prices
        }

        func fetchPrices() async throws -> PricesResponse { prices }
        func fetchFearAndGreedIndex() async throws -> FearAndGreedIndexResponse { throw Unavailable() }
        func fetchDifficultyAdjustment() async throws -> DifficultyAdjustmentResponse { throw Unavailable() }
        func fetchBlock(hash: String) async throws -> BlockResponse { throw Unavailable() }
        func fetchRecommendedFees() async throws -> RecommendedFeesResponse { throw Unavailable() }
        func fetchBlockTipHeight() async throws -> Int { throw Unavailable() }
        func fetchTransaction(txId: String) async throws -> MempoolTransactionResponse { throw Unavailable() }
        func fetchAddressInfo(address: String) async throws -> AddressInfoResponse { throw Unavailable() }
        func fetchAddressTransactions(address: String) async throws -> [AddressTransactionResponse] { throw Unavailable() }
    }

    /// What `GET /v1/prices` returns on signet: no real price.
    private static let signetPrices = PricesResponse(time: 0, usd: -1, eur: -1, gbp: -1, cad: -1, chf: -1, aud: -1, jpy: -1)

    // MARK: - Dependencies

    private var preferences: StubPreferences!
    private var api: CountingAPI!
    private var storage: InMemoryPersistentStorage!

    override func setUp() {
        super.setUp()
        preferences = StubPreferences()
        api = CountingAPI()
        storage = InMemoryPersistentStorage()
    }

    override func tearDown() {
        preferences = nil
        api = nil
        storage = nil
        super.tearDown()
    }

    private func makeSUT() -> HomeViewModel {
        HomeViewModel(preferences: preferences, api: api, mempoolSpaceAPI: api, storage: storage)
    }

    // MARK: - Fetching

    func test_init_doesNotFetch() async throws {
        _ = makeSUT()

        // Leaves room for any fetch started by init to run.
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(api.total, 0, "Data is fetched by refresh() when the view appears, not by init")
    }

    func test_refresh_fetchesEachSourceOnce() async {
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertEqual(api.count("fearAndGreed"), 1)
        XCTAssertEqual(api.count("difficulty"), 1)
        XCTAssertEqual(api.count("fees"), 1)
        XCTAssertEqual(api.count("prices"), 1)
    }

    // MARK: - Prices

    func test_refresh_withoutAValidPrice_showsThePlaceholderAndStoresNothing() async throws {
        let pricesAPI = PricesAPI(prices: Self.signetPrices)
        let sut = HomeViewModel(preferences: preferences, api: pricesAPI, mempoolSpaceAPI: pricesAPI, storage: storage)

        await sut.refresh()

        XCTAssertNil(sut.uiState.bitcoinPrice)
        XCTAssertNil(sut.uiState.fiatPrice)
        let stored = try await storage.fetch(PricesResponse.self, id: "bitcoin_prices")
        XCTAssertNil(stored, "An invalid response must not be cached for the fiat balances")
    }

    func test_refresh_withoutAValidPrice_keepsTheCachedPrice() async throws {
        let cached = PricesResponse(time: 1, usd: 98_000, eur: 90_000, gbp: 77_000, cad: 134_000, chf: 86_000, aud: 150_000, jpy: 14_700_000)
        try await storage.save(cached, id: "bitcoin_prices")
        let pricesAPI = PricesAPI(prices: Self.signetPrices)
        let sut = HomeViewModel(preferences: preferences, api: pricesAPI, mempoolSpaceAPI: pricesAPI, storage: storage)

        await sut.refresh()

        XCTAssertEqual(sut.uiState.bitcoinPrice, cached)
        XCTAssertEqual(sut.uiState.fiatPrice, 98_000)
        let stored = try await storage.fetch(PricesResponse.self, id: "bitcoin_prices")
        XCTAssertEqual(stored, cached)
    }

    func test_refresh_withAnInvalidCachedPrice_showsThePlaceholder() async throws {
        // A price cached by an earlier build, before invalid prices were rejected.
        try await storage.save(Self.signetPrices, id: "bitcoin_prices")
        let sut = makeSUT()

        await sut.refresh()

        XCTAssertNil(sut.uiState.fiatPrice)
    }

    // MARK: - Preferences

    func test_init_readsPreferredCurrency() {
        preferences.preferredFiatCurrency = .eur

        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.preferredFiatCurrency, .eur)
    }

    func test_refresh_rereadsPreferredCurrency() async {
        let sut = makeSUT()
        preferences.preferredFiatCurrency = .jpy

        await sut.refresh()

        XCTAssertEqual(sut.uiState.preferredFiatCurrency, .jpy)
    }

    func test_init_withoutSavedLayout_usesDefaultLayout() {
        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.activeWidgets, WidgetConfiguration.defaultActive)
    }

    func test_init_loadsSavedLayout() {
        let saved = [WidgetConfiguration(item: .fiatPrice), WidgetConfiguration(item: .nextHalving)]
        preferences.savedWidgets = saved

        let sut = makeSUT()

        XCTAssertEqual(sut.uiState.activeWidgets, saved)
    }

    func test_addRemoveAndMoveWidgets_saveTheLayout() throws {
        preferences.savedWidgets = [WidgetConfiguration(item: .fiatPrice)]
        let sut = makeSUT()

        sut.addWidget(.nextHalving)
        sut.moveWidgets(from: IndexSet(integer: 1), to: 0)
        let first = try XCTUnwrap(sut.uiState.activeWidgets.first)
        sut.removeWidget(id: first.id)

        XCTAssertEqual(preferences.saveCount, 3)
        XCTAssertEqual(preferences.savedWidgets?.map(\.item), [.fiatPrice])
    }

    // MARK: - UserDefaults implementation

    func test_userDefaultsPreferences_keepTheExistingKeys() throws {
        let suite = "HomeViewModelTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sut = UserDefaultsHomePreferences(defaults: defaults)
        let layout = [WidgetConfiguration(item: .currentBlockHeight)]

        sut.saveActiveWidgets(layout)
        defaults.set("GBP", forKey: "preferredFiatCurrency")

        XCTAssertNotNil(defaults.data(forKey: "home_active_widgets"), "Saved layouts must stay under the same key")
        XCTAssertEqual(UserDefaultsHomePreferences(defaults: defaults).loadActiveWidgets(), layout)
        XCTAssertEqual(sut.preferredFiatCurrency, .gbp)
    }
}
