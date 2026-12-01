import XCTest
@testable import SatStack

/// Covers the amount handling of the send flow: what the user types must reach the
/// wallet service as the exact same number of satoshis.
@MainActor
final class SendBitcoinViewModelTests: XCTestCase {

    // MARK: - Dependencies

    private var walletService: SpyWalletService!
    private var liveActivityManager: StubLiveActivityManager!
    private var authenticator: StubDeviceOwnerAuthenticator!
    private var tokenProvider: StubAPNsTokenProvider!
    private var monitorNetwork: MockNetworkManager!

    override func setUp() {
        super.setUp()
        walletService = SpyWalletService()
        liveActivityManager = StubLiveActivityManager()
        authenticator = StubDeviceOwnerAuthenticator(result: .authenticated)
        tokenProvider = StubAPNsTokenProvider(deviceToken: "device-token")
        monitorNetwork = MockNetworkManager()
        monitorNetwork.stubbedError = HTTPError.notFound
    }

    override func tearDown() {
        walletService = nil
        liveActivityManager = nil
        authenticator = nil
        tokenProvider = nil
        monitorNetwork = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private static let recipient = BDKNetworkConfig.network == .bitcoin
        ? "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        : "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"

    private func makeSUT(
        balanceBTC: Double = 1.0,
        pendingSats: UInt64? = nil,
        format: BalanceDisplayFormat,
        locale: Locale = Locale(identifier: "en_US")
    ) -> SendBitcoinViewModel {
        var wallet = Wallet(id: UUID(), name: "Test", theme: .bitcoin, balanceBTC: balanceBTC, mnemonicPhrase: "seed")
        wallet.pendingSats = pendingSats
        let sut = SendBitcoinViewModel(
            wallet: wallet,
            walletService: walletService,
            api: MempoolSpaceAPI(network: MockNetworkManager()),
            monitorAPI: MempoolMonitorAPI(baseURL: URL(string: "https://api.example.com")!, apiKey: "", network: monitorNetwork),
            liveActivityManager: liveActivityManager,
            tokenProvider: tokenProvider,
            tokenTimeout: .milliseconds(10),
            authenticator: authenticator,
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

    // MARK: - Recipient (BIP21)

    func test_handleScannedCode_upperCaseURI_fillsLowercasedAddressAndAmount() {
        let sut = makeSUT(format: .bitcoin)
        sut.uiState.address = ""

        sut.handleScannedCode("BITCOIN:\(Self.recipient.uppercased())?AMOUNT=0.00123")

        XCTAssertEqual(sut.uiState.address, Self.recipient)
        XCTAssertEqual(sut.uiState.amountText, "0.00123")
        XCTAssertEqual(sut.amountSats, 123_000)
        XCTAssertTrue(sut.isAddressValid)
        XCTAssertFalse(sut.uiState.isPresentingScanner)
    }

    func test_handleScannedCode_amount_isTypedInTheUsersUnit() {
        let sats = makeSUT(format: .sats)
        sats.handleScannedCode("bitcoin:\(Self.recipient)?amount=0.00123")
        XCTAssertEqual(sats.uiState.amountText, "123000")
        XCTAssertEqual(sats.amountSats, 123_000)

        let portuguese = makeSUT(format: .bitcoin, locale: Locale(identifier: "pt_BR"))
        portuguese.handleScannedCode("bitcoin:\(Self.recipient)?amount=0.00123")
        XCTAssertEqual(portuguese.uiState.amountText, "0,00123")
        XCTAssertEqual(portuguese.amountSats, 123_000)
    }

    func test_handleScannedCode_labelAndMessage_areShownForThatAddress() {
        let sut = makeSUT(format: .bitcoin)

        sut.handleScannedCode("bitcoin:\(Self.recipient)?label=Coffee%20Shop&message=Order%2042")

        XCTAssertEqual(sut.activePaymentRequest?.label, "Coffee Shop")
        XCTAssertEqual(sut.activePaymentRequest?.message, "Order 42")

        sut.uiState.address = "something else"
        XCTAssertNil(sut.activePaymentRequest)
    }

    func test_handleScannedCode_unknownRequiredParameter_fillsNothing() {
        let sut = makeSUT(format: .bitcoin)
        sut.uiState.amountText = "0.5"

        sut.handleScannedCode("bitcoin:\(Self.recipient)?amount=1&req-unknown=1")

        XCTAssertEqual(sut.uiState.address, "")
        XCTAssertEqual(sut.uiState.amountText, "0.5")
        XCTAssertNotNil(sut.rejectedPaymentRequestMessage)
        XCTAssertFalse(sut.isFormValid)
    }

    func test_prepare_upperCaseAddress_sendsToTheLowercasedAddress() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.address = Self.recipient.uppercased()
        sut.uiState.amountText = "1000"

        await sut.prepareTransaction()

        XCTAssertEqual(walletService.prepareCalls.first?.address, Self.recipient)
    }

    func test_isAddressValid_badChecksum_isInvalid() {
        let sut = makeSUT(format: .sats)
        // Last character changed: right length and alphabet, wrong checksum.
        sut.uiState.address = String(Self.recipient.dropLast()) + (Self.recipient.hasSuffix("q") ? "p" : "q")

        XCTAssertFalse(sut.isAddressValid)
        XCTAssertNotNil(sut.addressValidationHint)
    }

    // MARK: - Balance checks

    func test_isAmountExceedsBalance_comparesExactSats() {
        let sut = makeSUT(balanceBTC: 0.29, format: .bitcoin)

        sut.uiState.amountText = "0.29"
        XCTAssertFalse(sut.isAmountExceedsBalance)

        sut.uiState.amountText = "0.29000001"
        XCTAssertTrue(sut.isAmountExceedsBalance)
    }

    func test_pendingCoins_areNotAvailableToSend() {
        // 1 BTC held, of which 0.4 BTC is unconfirmed and received from someone else.
        let sut = makeSUT(balanceBTC: 1.0, pendingSats: 40_000_000, format: .bitcoin)

        XCTAssertEqual(sut.spendableSats, 60_000_000)
        XCTAssertEqual(sut.pendingSats, 40_000_000)
        XCTAssertEqual(sut.formattedBalance, "0.60000000")

        sut.uiState.amountText = "0.6"
        XCTAssertFalse(sut.isAmountExceedsBalance)

        sut.uiState.amountText = "0.60000001"
        XCTAssertTrue(sut.isAmountExceedsBalance)
        XCTAssertFalse(sut.isFormValid)
    }

    func test_isInsufficientFundsWithFee_checksTheSpendableBalance() {
        // Medium = 5 sat/vB × 140 vB = 700 sats of estimated fee.
        let sut = makeSUT(balanceBTC: 0.00002000, pendingSats: 1_000, format: .sats)

        sut.uiState.amountText = "300"
        XCTAssertFalse(sut.isInsufficientFundsWithFee)

        sut.uiState.amountText = "301"
        XCTAssertTrue(sut.isInsufficientFundsWithFee)
    }

    func test_isInsufficientFundsWithFee_addsEstimatedFeeInSats() {
        // Medium = 5 sat/vB × 140 vB = 700 sats of estimated fee.
        let sut = makeSUT(balanceBTC: 0.00001000, format: .sats)

        sut.uiState.amountText = "300"
        XCTAssertFalse(sut.isInsufficientFundsWithFee)

        sut.uiState.amountText = "301"
        XCTAssertTrue(sut.isInsufficientFundsWithFee)
    }

    // MARK: - Prepare

    func test_prepare_satsFormat_buildsTheTypedSats() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "58"

        let isReady = await sut.prepareTransaction()

        XCTAssertTrue(isReady)
        XCTAssertEqual(walletService.prepareCalls.map(\.amountSats), [58])
        XCTAssertEqual(walletService.prepareCalls.first?.feeRateSatVB, 5)
        XCTAssertEqual(walletService.prepareCalls.first?.address, Self.recipient)
        XCTAssertEqual(sut.uiState.preparedTransaction?.amountSats, 58)
    }

    func test_prepare_bitcoinFormat_buildsExactSats() async {
        let sut = makeSUT(format: .bitcoin)
        sut.uiState.amountText = "0.29"

        await sut.prepareTransaction()

        XCTAssertEqual(walletService.prepareCalls.map(\.amountSats), [29_000_000])
    }

    func test_prepare_invalidAmount_doesNotCallService() async {
        let sut = makeSUT(format: .bitcoin)
        sut.uiState.amountText = "0.123456789"

        let isReady = await sut.prepareTransaction()

        XCTAssertFalse(isReady)
        XCTAssertTrue(walletService.prepareCalls.isEmpty)
    }

    func test_prepare_failure_showsErrorAndKeepsNothingToSend() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"
        walletService.prepareResult = .failure(
            WalletServiceError.insufficientFunds(neededSats: 2_000, availableSats: 1_500)
        )

        let isReady = await sut.prepareTransaction()

        XCTAssertFalse(isReady)
        XCTAssertTrue(sut.uiState.isPreparationError)
        XCTAssertNotNil(sut.uiState.errorMessage)
        XCTAssertNil(sut.uiState.preparedTransaction)
        XCTAssertFalse(sut.isSendEnabled)
    }

    func test_prepare_resetsHighFeeAcknowledgement() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"
        sut.uiState.isHighFeeAcknowledged = true

        await sut.prepareTransaction()

        XCTAssertFalse(sut.uiState.isHighFeeAcknowledged)
    }

    // MARK: - Fee sanity check

    private func prepared(amountSats: UInt64, feeSats: UInt64, vsize: UInt64 = 141) -> PreparedTransaction {
        PreparedTransaction(
            walletId: UUID(),
            recipientAddress: Self.recipient,
            amountSats: amountSats,
            feeSats: feeSats,
            vsize: vsize,
            requestedFeeRateSatVB: 5,
            psbtBase64: "psbt"
        )
    }

    func test_feeWarnings_normalFee_isEmpty() {
        let warnings = SendBitcoinViewModel.feeWarnings(
            for: prepared(amountSats: 100_000, feeSats: 705),
            fastestFeeRate: 10
        )
        XCTAssertEqual(warnings, [])
    }

    func test_feeWarnings_feeAtLeastHalfTheAmount() {
        XCTAssertEqual(
            SendBitcoinViewModel.feeWarnings(for: prepared(amountSats: 1_410, feeSats: 705), fastestFeeRate: 10),
            [.feeHighRelativeToAmount]
        )
        XCTAssertEqual(
            SendBitcoinViewModel.feeWarnings(for: prepared(amountSats: 1_411, feeSats: 705), fastestFeeRate: 10),
            []
        )
    }

    func test_feeWarnings_manySmallInputs_feeAboveAmount() {
        // 40 inputs ≈ 2,800 vB at 5 sat/vB: the real fee is ~20× the 140 vB estimate.
        let warnings = SendBitcoinViewModel.feeWarnings(
            for: prepared(amountSats: 10_000, feeSats: 14_000, vsize: 2_800),
            fastestFeeRate: 10
        )
        XCTAssertEqual(warnings, [.feeHighRelativeToAmount])
    }

    func test_feeWarnings_rateMoreThanTwiceTheFastest() {
        // 21 sat/vB effective vs. 10 sat/vB fastest.
        let warnings = SendBitcoinViewModel.feeWarnings(
            for: prepared(amountSats: 1_000_000, feeSats: 2_961),
            fastestFeeRate: 10
        )
        XCTAssertEqual(warnings, [.feeRateFarAboveFastest(fastestSatVB: 10)])

        // Exactly twice the fastest rate is still accepted.
        XCTAssertEqual(
            SendBitcoinViewModel.feeWarnings(for: prepared(amountSats: 1_000_000, feeSats: 2_820), fastestFeeRate: 10),
            []
        )
    }

    // MARK: - Broadcast

    func test_broadcast_sendsThePreparedTransactionUnchanged() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "100000"
        await sut.prepareTransaction()
        let reviewed = sut.uiState.preparedTransaction

        await sut.broadcastTransaction()

        XCTAssertNotNil(reviewed)
        XCTAssertEqual(walletService.broadcastCalls, reviewed.map { [$0] })
        XCTAssertEqual(sut.uiState.broadcastTxId, "spy_txid")
    }

    func test_broadcast_withoutPreparedTransaction_doesNothing() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"

        await sut.broadcastTransaction()

        XCTAssertTrue(walletService.broadcastCalls.isEmpty)
    }

    func test_broadcast_highFeeNotAcknowledged_isBlocked() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "1000"
        sut.uiState.preparedTransaction = prepared(amountSats: 1_000, feeSats: 705)
        XCTAssertFalse(sut.isSendEnabled)

        await sut.broadcastTransaction()
        XCTAssertTrue(walletService.broadcastCalls.isEmpty)

        sut.uiState.isHighFeeAcknowledged = true
        XCTAssertTrue(sut.isSendEnabled)

        await sut.broadcastTransaction()
        XCTAssertEqual(walletService.broadcastCalls.count, 1)
    }

    func test_broadcast_doubleTap_broadcastsOnce() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()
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
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()
        sut.uiState.isBroadcasting = true

        await sut.broadcastTransaction()

        XCTAssertTrue(walletService.broadcastCalls.isEmpty)
    }

    func test_broadcast_afterSuccess_neverSendsAgain() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()

        await sut.broadcastTransaction()
        await sut.broadcastTransaction()
        let preparedAgain = await sut.prepareTransaction()

        XCTAssertEqual(walletService.broadcastCalls.count, 1)
        XCTAssertFalse(preparedAgain)
    }

    // MARK: - Monitoring

    func test_broadcast_withDeviceToken_registersTheWatch() async throws {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()

        await sut.broadcastTransaction()

        XCTAssertEqual(monitorNetwork.callCount, 1)
        let body = try XCTUnwrap(monitorNetwork.capturedRequests.first?.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["deviceToken"] as? String, "device-token")
        XCTAssertFalse(sut.uiState.isMonitoringError)
    }

    func test_broadcast_withoutDeviceToken_withActivityToken_registersTheWatchWithoutNotice() async throws {
        tokenProvider.deviceToken = nil
        tokenProvider.allowsAlerts = false
        liveActivityManager.activityToken = "activity-token"
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()

        await sut.broadcastTransaction()

        XCTAssertTrue(tokenProvider.requestedTimeouts.isEmpty, "No wait when alerts cannot reach the user")
        XCTAssertEqual(monitorNetwork.callCount, 1)
        let body = try XCTUnwrap(monitorNetwork.capturedRequests.first?.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertNil(json["deviceToken"])
        XCTAssertEqual(json["activityToken"] as? String, "activity-token")
        XCTAssertFalse(sut.uiState.isMonitoringError)
    }

    func test_broadcast_withoutAnyToken_doesNotRegisterTheWatch_andExplains() async {
        tokenProvider.deviceToken = nil
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()

        await sut.broadcastTransaction()

        XCTAssertEqual(sut.uiState.broadcastTxId, "spy_txid", "The transaction itself was sent")
        XCTAssertEqual(monitorNetwork.callCount, 0, "Nothing could tell the user when it confirms")
        XCTAssertTrue(sut.uiState.isMonitoringError)
        XCTAssertEqual(sut.uiState.monitoringErrorMessage, SendBitcoinViewModel.monitoringUnavailableMessage)
        XCTAssertFalse(sut.uiState.isBroadcastError)
    }

    func test_broadcast_failure_allowsRetryAndShowsError() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()
        walletService.broadcastResult = .failure(WalletServiceError.staleTransaction)

        await sut.broadcastTransaction()

        XCTAssertTrue(sut.uiState.isBroadcastError)
        XCTAssertNil(sut.uiState.broadcastTxId)
        XCTAssertFalse(sut.uiState.isBroadcasting)
        XCTAssertTrue(sut.isSendEnabled)
    }

    // MARK: - Device-owner authentication

    func test_broadcast_requiresDeviceOwnerAuthentication() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()

        await sut.broadcastTransaction()

        XCTAssertEqual(authenticator.reasons.count, 1)
        XCTAssertEqual(walletService.broadcastCalls.count, 1)
    }

    func test_broadcast_authenticationDenied_doesNotSend() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()
        authenticator.result = .denied

        await sut.broadcastTransaction()

        XCTAssertTrue(walletService.broadcastCalls.isEmpty)
        XCTAssertFalse(sut.uiState.isAuthenticationError)
        XCTAssertFalse(sut.uiState.isAuthenticating)
        XCTAssertTrue(sut.isSendEnabled)
    }

    func test_broadcast_authenticationUnavailable_doesNotSendAndExplains() async {
        let sut = makeSUT(format: .sats)
        sut.uiState.amountText = "10000"
        await sut.prepareTransaction()
        authenticator.result = .unavailable

        await sut.broadcastTransaction()

        XCTAssertTrue(walletService.broadcastCalls.isEmpty)
        XCTAssertTrue(sut.uiState.isAuthenticationError)
        XCTAssertEqual(sut.uiState.errorMessage, DeviceOwnerAuthenticationResult.unavailableMessage)
    }
}
