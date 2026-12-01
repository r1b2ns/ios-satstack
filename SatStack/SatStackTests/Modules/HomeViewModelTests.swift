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

    // MARK: - Dependencies

    private var preferences: StubPreferences!
    private var api: CountingAPI!

    override func setUp() {
        super.setUp()
        preferences = StubPreferences()
        api = CountingAPI()
    }

    override func tearDown() {
        preferences = nil
        api = nil
        super.tearDown()
    }

    private func makeSUT() -> HomeViewModel {
        HomeViewModel(preferences: preferences, api: api, mempoolSpaceAPI: api)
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
