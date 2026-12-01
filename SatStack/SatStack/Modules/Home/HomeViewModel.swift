import Foundation
import SwiftUI

// MARK: - Protocol

protocol HomeViewModelProtocol: ObservableObject {
    var uiState: HomeUiState { get set }
    func addWidget(_ item: WidgetItem)
    func removeWidget(id: UUID)
    func moveWidgets(from: IndexSet, to: Int)
    func refresh() async
}

// MARK: - UiState

struct HomeUiState {
    var activeWidgets: [WidgetConfiguration] = []

    /// Latest Fear and Greed Index entry fetched from the API.
    /// `nil` until the first successful fetch.
    var fearAndGreedEntry: FearAndGreedEntry? = nil

    /// Next halving data computed from the difficulty-adjustment API.
    /// `nil` until the first successful fetch.
    var halvingInfo: HalvingInfo? = nil

    /// Recommended fee rates fetched from the API.
    /// `nil` until the first successful fetch.
    var recommendedFees: RecommendedFeesResponse? = nil

    /// Bitcoin price in multiple fiat currencies fetched from the API.
    /// `nil` until the first successful fetch.
    var bitcoinPrice: PricesResponse? = nil

    /// The fiat currency the price widget shows, read from the user's preferences.
    var preferredFiatCurrency: FiatCurrency = .usd

    /// The Bitcoin price in `preferredFiatCurrency`, or `nil` (placeholder shown) until
    /// a price arrives or when the price for that currency is not valid (e.g. signet).
    var fiatPrice: Double? {
        bitcoinPrice.flatMap(preferredFiatCurrency.price(from:))
    }

    #if WALLET_ENABLED
    /// Total wallet balance in BTC, computed by summing all persisted wallets.
    /// `nil` until the first successful fetch from SwiftData.
    var totalWalletBalanceBTC: Double? = nil

    /// Total wallet balance in satoshis, computed by summing all persisted wallets.
    /// `nil` until the first successful fetch from SwiftData.
    var totalWalletBalanceSats: UInt64? = nil
    #endif

    /// Widgets available in this build and not yet present in the active list.
    var availableWidgets: [WidgetItem] {
        let activeItems = Set(activeWidgets.map(\.item))
        return WidgetItem.allCases.filter { !activeItems.contains($0) && $0.isAvailable }
    }
}

// MARK: - ViewModel

final class HomeViewModel: HomeViewModelProtocol {
    @Published var uiState: HomeUiState

    private let preferences: HomePreferencesStoring
    private let api: AlternativeMeAPIProtocol
    private let mempoolSpaceAPI: MempoolSpaceAPIProtocol
    private let storage: PersistentStorable

    /// Loads only the saved preferences: data is fetched by `refresh()`, which the
    /// view calls when it appears, so nothing is fetched twice at launch.
    ///
    /// - Parameter storage: Caches the last prices (and holds the wallets whose
    ///   balance the wallet card sums).
    init(
        uiState: HomeUiState = .init(),
        preferences: HomePreferencesStoring = UserDefaultsHomePreferences(),
        api: AlternativeMeAPIProtocol = AlternativeMeAPI.shared,
        mempoolSpaceAPI: MempoolSpaceAPIProtocol = MempoolSpaceAPI.shared,
        storage: PersistentStorable = SwiftDataStorable.shared
    ) {
        self.uiState          = uiState
        self.preferences      = preferences
        self.api              = api
        self.mempoolSpaceAPI  = mempoolSpaceAPI
        self.storage          = storage
        loadWidgets()
        self.uiState.preferredFiatCurrency = preferences.preferredFiatCurrency
    }

    // MARK: - Actions

    func addWidget(_ item: WidgetItem) {
        let config = WidgetConfiguration(item: item)
        uiState.activeWidgets.append(config)
        saveWidgets()
    }

    func removeWidget(id: UUID) {
        uiState.activeWidgets.removeAll { $0.id == id }
        saveWidgets()
    }

    func moveWidgets(from source: IndexSet, to destination: Int) {
        uiState.activeWidgets.move(fromOffsets: source, toOffset: destination)
        saveWidgets()
    }

    // MARK: - Refresh

    /// Refreshes all home data concurrently.
    /// Awaiting this method keeps the pull-to-refresh spinner active until all fetches complete.
    ///
    /// Also re-reads the preferred currency (it may have changed in Settings) and, before
    /// the first price arrives, shows the last cached price.
    @MainActor
    func refresh() async {
        uiState.preferredFiatCurrency = preferences.preferredFiatCurrency
        if uiState.bitcoinPrice == nil {
            await loadPersistedBitcoinPrice()
        }

        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.fetchFearAndGreedIndex() }
            group.addTask { await self.fetchHalvingInfo() }
            group.addTask { await self.fetchRecommendedFees() }
            group.addTask { await self.fetchBitcoinPrice() }
            #if WALLET_ENABLED
            group.addTask { await self.fetchWalletBalance() }
            #endif
        }
    }

    // MARK: - Fear and Greed fetch

    @MainActor
    private func fetchFearAndGreedIndex() async {
        do {
            let response = try await api.fetchFearAndGreedIndex()
            if let entry = response.data.first {
                uiState.fearAndGreedEntry = entry
                AppGroupStore.saveFearAndGreed(entry)
            }
        } catch {
            Log.print.error("Fear and Greed Index fetch failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Halving fetch

    @MainActor
    private func fetchHalvingInfo() async {
        do {
            let difficulty = try await mempoolSpaceAPI.fetchDifficultyAdjustment()
            let info = HalvingInfo(difficulty: difficulty)
            uiState.halvingInfo = info
            AppGroupStore.saveHalving(info)
        } catch {
            Log.print.error("Halving info fetch failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Recommended fees fetch

    @MainActor
    private func fetchRecommendedFees() async {
        do {
            let fees = try await mempoolSpaceAPI.fetchRecommendedFees()
            uiState.recommendedFees = fees
            AppGroupStore.saveFees(fees)
        } catch {
            Log.print.error("Recommended fees fetch failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Bitcoin price fetch

    /// Loads the last persisted `PricesResponse` from SwiftData so the widget
    /// shows a value immediately, before the network fetch completes.
    @MainActor
    private func loadPersistedBitcoinPrice() async {
        if let prices = try? await storage.fetch(
            PricesResponse.self,
            id: "bitcoin_prices"
        ) {
            uiState.bitcoinPrice = prices
            Log.print.info("Bitcoin prices loaded from cache")
        }
    }

    /// Fetches the prices and caches them for the fiat balance views and the widget.
    /// A response without any valid price (signet returns `-1`) is ignored, so it
    /// never replaces the last good prices.
    @MainActor
    private func fetchBitcoinPrice() async {
        do {
            let prices = try await mempoolSpaceAPI.fetchPrices()
            guard prices.hasValidPrice else {
                Log.print.warning("Bitcoin price fetch returned no valid price; keeping the last one")
                return
            }
            uiState.bitcoinPrice = prices
            try await storage.save(prices, id: "bitcoin_prices")
            AppGroupStore.savePrices(prices)
        } catch {
            Log.print.error("Bitcoin price fetch failed: \(error.localizedDescription)")
        }
    }

    #if WALLET_ENABLED
    // MARK: - Wallet balance fetch

    /// Loads all persisted wallets from SwiftData and sums their `balanceBTC`.
    @MainActor
    private func fetchWalletBalance() async {
        do {
            let wallets: [Wallet] = try await storage.fetchAll(Wallet.self)
            let total = wallets.reduce(0.0) { $0 + $1.balanceBTC }
            uiState.totalWalletBalanceBTC  = total
            uiState.totalWalletBalanceSats = wallets.reduce(0) { $0 + $1.balanceSats }
        } catch {
            Log.print.error("Wallet balance fetch failed: \(error.localizedDescription)")
        }
    }
    #endif

    // MARK: - Persistence

    /// Loads the saved layout, dropping widgets this build does not offer
    /// (e.g. a wallet balance widget saved by a build with wallets enabled).
    private func loadWidgets() {
        if let saved = preferences.loadActiveWidgets() {
            uiState.activeWidgets = saved.filter { $0.item.isAvailable }
        } else {
            uiState.activeWidgets = WidgetConfiguration.defaultActive
        }
    }

    private func saveWidgets() {
        preferences.saveActiveWidgets(uiState.activeWidgets)
    }
}
