import XCTest
@testable import SatStack

/// Covers the amount handling of the send flow: what the user types must reach the
/// wallet service as the exact same number of satoshis.
@MainActor
final class SendBitcoinViewModelTests: XCTestCase {

    // MARK: - Dependencies

    private var walletService: SpyWalletService!
    private var liveActivityManager: StubLiveActivityManager!

    override func setUp() {
        super.setUp()
        walletService = SpyWalletService()
        liveActivityManager = StubLiveActivityManager()
    }

    override func tearDown() {
        walletService = nil
        liveActivityManager = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private static let recipient = BDKNetworkConfig.network == .bitcoin
        ? "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        : "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"

    private func makeSUT(
        balanceBTC: Double = 1.0,
        format: BalanceDisplayFormat,
        locale: Locale = Locale(identifier: "en_US")
    ) -> SendBitcoinViewModel {
        let monitorNetwork = MockNetworkManager()
        monitorNetwork.stubbedError = HTTPError.notFound
        let sut = SendBitcoinViewModel(
            wallet: Wallet(id: UUID(), name: "Test", theme: .bitcoin, balanceBTC: balanceBTC, mnemonicPhrase: "seed"),
            walletService: walletService,
            api: MempoolSpaceAPI(network: MockNetworkManager()),
            monitorAPI: MempoolMonitorAPI(baseURL: URL(string: "https://api.example.com")!, apiKey: "", network: monitorNetwork),
            liveActivityManager: liveActivityManager,
            balanceFormat: { format },
            locale: locale
        )
        sut.uiState.address = Self.recipient
        sut.uiState.recommendedFees = RecommendedFeesResponse(
            fastestFee: 10, halfHourFee: 5, hourFee: 2, economyFee: 1, minimumFee: 1
        )
        sut.uiState.selectedFee = .medium
        return sut
    }

    // MARK: - amountSats

    func test_amountSats_satsFormat_58_isExact() {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "58"
        XCTAssertEqual(sut.amountSats, 58)
    }

    func test_amountSats_bip177Format_isWholeSats() {
        let sut = makeSUT(format: .bip177)
        sut.uiState.amountText = "58"
        XCTAssertEqual(sut.amountSats, 58)

        sut.uiState.amountText = "5.8"
        XCTAssertNil(sut.amountSats)
    }

    func test_amountSats_bitcoinFormat_isExact() {
        let sut = makeSUT(format: .bitcoin)

        sut.uiState.amountText = "0.29"
        XCTAssertEqual(sut.amountSats, 29_000_000)

        sut.uiState.amountText = "2.01"
        XCTAssertEqual(sut.amountSats, 201_000_000)
    }

    func test_amountSats_bitcoinFormat_acceptsLocaleSeparator() {
        let sut = makeSUT(format: .bitcoin, locale: Locale(identifier: "pt_BR"))
        sut.uiState.amountText = "0,29"
        XCTAssertEqual(sut.amountSats, 29_000_000)
    }

    func test_amountSats_bitcoinFormat_rejectsSubSatoshiPrecision() {
        let sut = makeSUT(format: .bitcoin)
        sut.uiState.amountText = "0.000000001"
        XCTAssertNil(sut.amountSats)
        XCTAssertFalse(sut.isFormValid)
    }

    // MARK: - Balance checks

    func test_isAmountExceedsBalance_comparesExactSats() {
        let sut = makeSUT(balanceBTC: 0.29, format: .bitcoin)

        sut.uiState.amountText = "0.29"
        XCTAssertFalse(sut.isAmountExceedsBalance)

        sut.uiState.amountText = "0.29000001"
        XCTAssertTrue(sut.isAmountExceedsBalance)
    }

    func test_isInsufficientFundsWithFee_addsEstimatedFeeInSats() {
        // Medium = 5 sat/vB × 140 vB = 700 sats of estimated fee.
        let sut = makeSUT(balanceBTC: 0.00001000, format: .sats)

        sut.uiState.amountText = "300"
        XCTAssertFalse(sut.isInsufficientFundsWithFee)

        sut.uiState.amountText = "301"
        XCTAssertTrue(sut.isInsufficientFundsWithFee)
    }

    // MARK: - Broadcast

    func test_broadcast_satsFormat_sendsTheTypedSats() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "58"

        await sut.broadcastTransaction()

        XCTAssertEqual(walletService.broadcastCalls.map(\.amountSats), [58])
        XCTAssertEqual(walletService.broadcastCalls.first?.feeRateSatVB, 5)
    }

    func test_broadcast_bitcoinFormat_sendsExactSats() async {
        let sut = makeSUT(format: .bitcoin)
        sut.uiState.amountText = "0.29"

        await sut.broadcastTransaction()

        XCTAssertEqual(walletService.broadcastCalls.map(\.amountSats), [29_000_000])
    }

    func test_broadcast_doubleTap_broadcastsOnce() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"
        walletService.broadcastDelayNanoseconds = 200_000_000

        async let first: Void = sut.broadcastTransaction()
        async let second: Void = sut.broadcastTransaction()
        _ = await (first, second)

        XCTAssertEqual(walletService.broadcastCalls.count, 1)
        XCTAssertEqual(sut.uiState.broadcastTxId, "spy_txid")
        XCTAssertFalse(sut.uiState.isBroadcasting)
    }

    func test_broadcast_whileBroadcasting_isIgnored() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"
        sut.uiState.isBroadcasting = true

        await sut.broadcastTransaction()

        XCTAssertTrue(walletService.broadcastCalls.isEmpty)
    }

    func test_broadcast_afterSuccess_neverSendsAgain() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"

        await sut.broadcastTransaction()
        await sut.broadcastTransaction()

        XCTAssertEqual(walletService.broadcastCalls.count, 1)
    }

    func test_broadcast_failure_allowsRetryAndShowsError() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"
        walletService.broadcastResult = .failure(WalletServiceError.broadcastFailed("rejected"))

        await sut.broadcastTransaction()

        XCTAssertTrue(sut.uiState.isBroadcastError)
        XCTAssertNil(sut.uiState.broadcastTxId)
        XCTAssertFalse(sut.uiState.isBroadcasting)
    }

    func test_broadcast_invalidAmount_doesNotCallService() async {
        let sut = makeSUT(format: .bitcoin)
        sut.uiState.amountText = "0.123456789"

        await sut.broadcastTransaction()

        XCTAssertTrue(walletService.broadcastCalls.isEmpty)
    }
}
