import Foundation
import SwiftUI

// MARK: - FeeOption

/// Available fee-rate tiers for Bitcoin transaction sending.
/// Cases are ordered slow → medium → fast for display purposes.
enum FeeOption: String, CaseIterable, Identifiable {
    case slow
    case medium
    case fast

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fast:   return String(localized: "Fast")
        case .medium: return String(localized: "Medium")
        case .slow:   return String(localized: "Slow")
        }
    }

    var icon: String {
        switch self {
        case .fast:   return "hare.fill"
        case .medium: return "figure.walk"
        case .slow:   return "tortoise.fill"
        }
    }

    var estimatedTime: String {
        switch self {
        case .fast:   return String(localized: "~10 min")
        case .medium: return String(localized: "~30 min")
        case .slow:   return String(localized: "~1 hour")
        }
    }
}

// MARK: - FeeWarning

/// Why the real fee of a prepared transaction needs an explicit extra confirmation.
enum FeeWarning: Equatable {

    /// The fee is at least half of the amount being sent.
    case feeHighRelativeToAmount

    /// The effective fee rate is more than twice the current "fast" estimate.
    case feeRateFarAboveFastest(fastestSatVB: Int)

    var message: String {
        switch self {
        case .feeHighRelativeToAmount:
            return String(localized: "The network fee is at least half of the amount you are sending.")
        case .feeRateFarAboveFastest(let fastest):
            return String(localized: "The fee rate is more than twice the current fast rate (\(fastest) sat/vB). Paying more will not confirm it faster.")
        }
    }
}

// MARK: - SendBitcoinUiState

/// Holds all UI-related state for the Send Bitcoin screen.
struct SendBitcoinUiState {

    /// The destination Bitcoin address entered by the user.
    var address: String = ""

    /// The scanned or pasted payment request the address came from, or `nil`. Its label
    /// and message are shown while the address field still holds its address.
    var paymentRequest: PaymentRequest? = nil

    /// Why the last scanned or pasted payment request was not used, or `nil`.
    var rejectedPaymentRequestMessage: String? = nil

    /// The amount in BTC entered by the user (text to support decimal input).
    var amountText: String = ""

    /// Currently selected fee tier. `nil` until the user picks one.
    var selectedFee: FeeOption? = nil

    /// Recommended fee rates fetched from mempool.space, or `nil` while loading.
    var recommendedFees: RecommendedFeesResponse? = nil

    /// True while the fee rates are being fetched.
    var isLoadingFees: Bool = false

    /// Non-nil when an error should be shown to the user.
    var errorMessage: String? = nil

    /// Controls whether the QR scanner sheet is presented.
    var isPresentingScanner: Bool = false

    /// Controls whether the fee explanation sheet is presented.
    var isPresentingFeeInfo: Bool = false

    /// The built transaction under review — its real fee and size — or `nil` before review.
    var preparedTransaction: PreparedTransaction? = nil

    /// True while the transaction is being built for review.
    var isPreparing: Bool = false

    /// True when building the transaction failed and an error alert should be shown.
    var isPreparationError: Bool = false

    /// True once the user explicitly accepted an unusually high fee on the review screen.
    var isHighFeeAcknowledged: Bool = false

    /// True while the device owner is being asked to authenticate before sending.
    var isAuthenticating: Bool = false

    /// True when sending was refused because the device owner cannot be verified.
    var isAuthenticationError: Bool = false

    /// True while the reviewed transaction is being signed and broadcast.
    var isBroadcasting: Bool = false

    /// The txid returned after a successful broadcast, or `nil`.
    var broadcastTxId: String? = nil

    /// True when the broadcast failed and an error alert should be shown.
    var isBroadcastError: Bool = false

    /// Why the sent transaction is not being watched for confirmations (no device token
    /// and no Live Activity), or `nil`.
    var monitoringErrorMessage: String? = nil

    /// True when the transaction was sent but could not be watched, and an alert should be shown.
    var isMonitoringError: Bool = false

    /// Set to `true` to dismiss the entire Send Bitcoin sheet flow.
    var shouldDismiss: Bool = false
}

// MARK: - SendBitcoinViewModelProtocol

protocol SendBitcoinViewModelProtocol: ObservableObject {
    var uiState: SendBitcoinUiState { get set }
    var wallet: Wallet { get }

    /// Fetches recommended fee rates from mempool.space.
    func loadFees() async

    /// Fills the recipient from the clipboard: an address, or a BIP21 URI with its amount.
    func pasteAddress()

    /// Fills the recipient from a scanned QR code: an address, or a BIP21 URI with its amount.
    func handleScannedCode(_ code: String)

    /// The address field, trimmed and normalised: what is validated and paid.
    var recipientAddress: String { get }

    /// The payment request whose address is in the address field, or `nil`.
    var activePaymentRequest: PaymentRequest? { get }

    /// Why the scanned or pasted payment request was not used, shown until the user
    /// enters an address; otherwise `nil`.
    var rejectedPaymentRequestMessage: String? { get }

    /// Returns the fee rate in sat/vB for the given option, or `nil` if fees haven't loaded.
    func feeRate(for option: FeeOption) -> Int?

    /// Returns the estimated fee cost in sats for the given option, or `nil` if fees haven't loaded.
    func estimatedFeeSats(for option: FeeOption) -> Int?

    /// The entered amount in satoshis, parsed exactly in the user's balance unit,
    /// or `nil` when the text is empty or not a valid amount.
    var amountSats: UInt64? { get }

    /// True when all fields are valid and the form can be reviewed.
    var isFormValid: Bool { get }

    /// The wallet's spendable balance formatted as a BTC string.
    var formattedBalance: String { get }

    /// What can be sent now, in satoshis: confirmed coins and the wallet's own unconfirmed
    /// change. Unconfirmed coins received from others are not included.
    var spendableSats: UInt64 { get }

    /// Coins received but not confirmed yet, in satoshis: not spendable until confirmed.
    var pendingSats: UInt64 { get }

    /// True when the address field is non-empty and matches the current network.
    var isAddressValid: Bool { get }

    /// A hint message shown when the address is invalid, or `nil` when valid/empty.
    var addressValidationHint: String? { get }

    /// True when the entered amount exceeds the wallet's spendable balance.
    var isAmountExceedsBalance: Bool { get }

    /// True when amount + selected fee exceeds the wallet's spendable balance.
    var isInsufficientFundsWithFee: Bool { get }

    /// Builds the composed transaction (without signing it) so the review screen can show
    /// its real fee. Stores it in `uiState.preparedTransaction`.
    /// - Returns: `true` when the transaction is ready to be reviewed.
    @discardableResult
    func prepareTransaction() async -> Bool

    /// Reasons the reviewed fee is unusually high; empty when it looks normal.
    var feeWarnings: [FeeWarning] { get }

    /// True when the reviewed transaction can be sent: it exists, nothing is in flight,
    /// and any unusually high fee has been explicitly acknowledged.
    var isSendEnabled: Bool { get }

    /// Asks the device owner to authenticate, then signs and broadcasts the reviewed
    /// transaction, unchanged.
    func broadcastTransaction() async
}

// MARK: - SendBitcoinViewModel

final class SendBitcoinViewModel: SendBitcoinViewModelProtocol {

    @Published var uiState = SendBitcoinUiState()
    let wallet: Wallet

    private let walletService: WalletServiceProtocol
    private let api: MempoolSpaceAPIProtocol
    private let monitorAPI: MempoolMonitorAPIProtocol
    private let liveActivityManager: any LiveActivityManaging
    private let tokenProvider: any APNsTokenProviding
    private let tokenTimeout: Duration
    private let authenticator: DeviceOwnerAuthenticating
    private let balanceFormat: () -> BalanceDisplayFormat
    private let locale: Locale

    /// Average transaction size in virtual bytes for a typical
    /// single-input, two-output (P2WPKH) transaction. Only used for the form's
    /// estimates; the review screen shows the real fee of the built transaction.
    private let estimatedTxSizeVB: Int = 140

    /// A fee of at least this fraction of the amount needs explicit confirmation: paying
    /// half of a payment to miners is almost never intended — it usually means many small
    /// UTXOs are being spent or the payment is dust-sized.
    static let highFeeToAmountRatio: Double = 0.5

    /// An effective fee rate above this multiple of the current "fast" estimate needs
    /// explicit confirmation: it buys no faster confirmation (e.g. dust change was
    /// added to the fee, or the estimate moved since the form was filled).
    static let highFeeRateMultiplier: Double = 2

    /// Shown after a broadcast when there is neither an APNs device token nor a Live
    /// Activity token, so nothing could tell the user when the transaction confirms.
    static let monitoringUnavailableMessage = String(
        localized: "Your transaction was sent, but it can't be watched. Turn on notifications or Live Activities for SatStack in Settings to watch the next one."
    )

    /// `@MainActor` because it falls back to the main-actor-isolated `LiveActivityManager.shared`
    /// and `APNsTokenManager.shared`.
    /// - Parameters:
    ///   - tokenProvider: Supplies the APNs device token for the alert push.
    ///   - tokenTimeout: How long to wait for a device token that has not arrived yet,
    ///     when notifications are allowed.
    ///   - balanceFormat: The unit the amount field is typed in (BTC, or sats for `.sats` / `.bip177`).
    ///   - locale: Decides which decimal separator is accepted in BTC amounts.
    @MainActor
    init(
        wallet: Wallet,
        walletService: WalletServiceProtocol = WalletSyncManager.makeWalletService(),
        api: MempoolSpaceAPIProtocol = MempoolSpaceAPI.shared,
        monitorAPI: MempoolMonitorAPIProtocol = MempoolMonitorAPI.shared,
        liveActivityManager: (any LiveActivityManaging)? = nil,
        tokenProvider: (any APNsTokenProviding)? = nil,
        tokenTimeout: Duration = APNsTokenManager.defaultTokenWaitTimeout,
        authenticator: DeviceOwnerAuthenticating = DeviceOwnerAuthenticator(),
        balanceFormat: @escaping () -> BalanceDisplayFormat = { UserDefaults.standard.preferredBalanceFormat },
        locale: Locale = .current
    ) {
        self.wallet = wallet
        self.walletService = walletService
        self.api = api
        self.monitorAPI = monitorAPI
        self.authenticator = authenticator
        self.balanceFormat = balanceFormat
        self.locale = locale
        if let liveActivityManager {
            self.liveActivityManager = liveActivityManager
        } else {
            self.liveActivityManager = LiveActivityManager.shared
        }
        self.tokenProvider = tokenProvider ?? APNsTokenManager.shared
        self.tokenTimeout = tokenTimeout
    }

    // MARK: - Fee loading

    @MainActor
    func loadFees() async {
        uiState.isLoadingFees = true
        do {
            let fees = try await api.fetchRecommendedFees()
            uiState.recommendedFees = fees
        } catch {
            Log.print.error("Failed to fetch recommended fees: \(error.localizedDescription)")
            uiState.errorMessage = String(localized: "Could not load fee estimates.")
        }
        uiState.isLoadingFees = false
    }

    // MARK: - Address helpers

    func pasteAddress() {
        guard let clipboard = UIPasteboard.general.string, !clipboard.isEmpty else { return }
        applyRecipient(from: clipboard)
    }

    func handleScannedCode(_ code: String) {
        applyRecipient(from: code)
        uiState.isPresentingScanner = false
    }

    var recipientAddress: String {
        BDKWalletService.normalizedAddress(uiState.address.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var activePaymentRequest: PaymentRequest? {
        guard let request = uiState.paymentRequest, request.address == recipientAddress else { return nil }
        return request
    }

    var rejectedPaymentRequestMessage: String? {
        recipientAddress.isEmpty ? uiState.rejectedPaymentRequestMessage : nil
    }

    // MARK: - Address validation

    /// True when the address field is empty or holds an address BDK accepts for the
    /// current network (checksum included).
    var isAddressValid: Bool {
        let address = recipientAddress
        guard !address.isEmpty else { return true } // Empty is not invalid, just incomplete
        return BDKWalletService.isValidAddress(address)
    }

    /// A hint message shown when the address doesn't match the network, or `nil` when valid/empty.
    var addressValidationHint: String? {
        let address = recipientAddress
        guard !address.isEmpty else { return nil }
        if BDKWalletService.isValidAddress(address) { return nil }

        let networkName = NetworkConfig.networkName
        return String(localized: "Invalid address for \(networkName)")
    }

    // MARK: - Fee helpers

    /// Returns the fee rate in sat/vB for the given option.
    func feeRate(for option: FeeOption) -> Int? {
        guard let fees = uiState.recommendedFees else { return nil }
        switch option {
        case .fast:   return fees.fastestFee
        case .medium: return fees.halfHourFee
        case .slow:   return fees.hourFee
        }
    }

    /// Returns the estimated total fee in sats for the given option,
    /// based on a typical P2WPKH transaction size (~140 vB).
    func estimatedFeeSats(for option: FeeOption) -> Int? {
        guard let rate = feeRate(for: option) else { return nil }
        return rate * estimatedTxSizeVB
    }

    // MARK: - Amount validation

    /// The entered amount in satoshis, parsed exactly in the user's balance unit.
    /// BTC input keeps up to 8 decimals; sats / BIP-177 input must be a whole number.
    var amountSats: UInt64? {
        switch balanceFormat() {
        case .bitcoin, .fiat: return BitcoinAmount.parseBitcoin(uiState.amountText, locale: locale)
        case .sats, .bip177:  return BitcoinAmount.parseSats(uiState.amountText)
        }
    }

    var spendableSats: UInt64 { wallet.spendableSats }

    var pendingSats: UInt64 { wallet.pendingSats ?? 0 }

    /// True when the entered amount exceeds the wallet's spendable balance.
    var isAmountExceedsBalance: Bool {
        guard let amountSats, amountSats > 0 else { return false }
        return amountSats > spendableSats
    }

    /// True when amount + selected fee exceeds the wallet's spendable balance.
    var isInsufficientFundsWithFee: Bool {
        guard let amountSats, amountSats > 0 else { return false }
        guard !isAmountExceedsBalance else { return false } // Already caught by amount check
        guard let selectedFee = uiState.selectedFee,
              let feeSats = estimatedFeeSats(for: selectedFee) else { return false }
        return amountSats + UInt64(feeSats) > spendableSats
    }

    // MARK: - Form validation

    /// True when all fields are valid and the form can be reviewed.
    var isFormValid: Bool {
        let hasAddress = !recipientAddress.isEmpty
        let hasAmount = (amountSats ?? 0) > 0
        let hasFee = uiState.selectedFee != nil
        let hasFees = uiState.recommendedFees != nil
        let addressOk = isAddressValid
        let amountOk = !isAmountExceedsBalance
        let fundsOk = !isInsufficientFundsWithFee

        return hasAddress && hasAmount && hasFee && hasFees && addressOk && amountOk && fundsOk
    }

    /// The wallet's spendable balance formatted in BTC.
    var formattedBalance: String {
        String(format: "%.8f", BitcoinAmount.bitcoin(fromSats: spendableSats))
    }

    // MARK: - Prepare (review)

    @MainActor
    @discardableResult
    func prepareTransaction() async -> Bool {
        guard !uiState.isPreparing, !uiState.isAuthenticating, !uiState.isBroadcasting,
              uiState.broadcastTxId == nil,
              isFormValid,
              let amountSats,
              let selectedFee = uiState.selectedFee,
              let rate = feeRate(for: selectedFee) else { return false }

        uiState.isPreparing = true
        uiState.preparedTransaction = nil
        uiState.isHighFeeAcknowledged = false
        defer { uiState.isPreparing = false }

        do {
            let prepared = try await walletService.prepareTransaction(
                from: wallet,
                to: recipientAddress,
                amountSats: amountSats,
                feeRateSatVB: UInt64(clamping: rate)
            )
            Log.print.info("[SendBitcoin] Transaction prepared: fee \(prepared.feeSats) sats, \(prepared.vsize) vB")
            uiState.preparedTransaction = prepared
            return true
        } catch {
            Log.print.error("[SendBitcoin] Could not prepare transaction: \(error.localizedDescription)")
            uiState.errorMessage = error.localizedDescription
            uiState.isPreparationError = true
            return false
        }
    }

    // MARK: - Fee sanity check

    var feeWarnings: [FeeWarning] {
        guard let prepared = uiState.preparedTransaction else { return [] }
        return Self.feeWarnings(for: prepared, fastestFeeRate: uiState.recommendedFees?.fastestFee)
    }

    /// Flags a prepared transaction whose real fee is unusually high.
    /// See `highFeeToAmountRatio` and `highFeeRateMultiplier` for the thresholds.
    static func feeWarnings(for prepared: PreparedTransaction, fastestFeeRate: Int?) -> [FeeWarning] {
        var warnings: [FeeWarning] = []
        if Double(prepared.feeSats) >= Double(prepared.amountSats) * highFeeToAmountRatio {
            warnings.append(.feeHighRelativeToAmount)
        }
        if let fastest = fastestFeeRate,
           prepared.effectiveFeeRateSatVB > Double(max(fastest, 1)) * highFeeRateMultiplier {
            warnings.append(.feeRateFarAboveFastest(fastestSatVB: fastest))
        }
        return warnings
    }

    var isSendEnabled: Bool {
        uiState.preparedTransaction != nil
            && !uiState.isAuthenticating
            && !uiState.isBroadcasting
            && uiState.broadcastTxId == nil
            && (feeWarnings.isEmpty || uiState.isHighFeeAcknowledged)
    }

    // MARK: - Broadcast

    @MainActor
    func broadcastTransaction() async {
        // Re-entrancy guard: a double tap must never broadcast twice, and nothing
        // may be sent again once this flow has produced a txid.
        guard !uiState.isAuthenticating, !uiState.isBroadcasting, uiState.broadcastTxId == nil else {
            Log.print.warning("[SendBitcoin] Ignoring broadcast request: one is already in flight or done.")
            return
        }
        guard let prepared = uiState.preparedTransaction else { return }
        guard feeWarnings.isEmpty || uiState.isHighFeeAcknowledged else {
            Log.print.warning("[SendBitcoin] Unusually high fee was not acknowledged; not sending.")
            return
        }

        // Only the device owner may move funds.
        uiState.isAuthenticating = true
        let authentication = await authenticator.authenticate(reason: String(localized: "Authenticate to send bitcoin."))
        uiState.isAuthenticating = false
        switch authentication {
        case .authenticated:
            break
        case .denied:
            Log.print.warning("[SendBitcoin] Device owner authentication denied; not sending.")
            return
        case .unavailable:
            uiState.errorMessage = DeviceOwnerAuthenticationResult.unavailableMessage
            uiState.isAuthenticationError = true
            return
        }

        uiState.isBroadcasting = true
        defer { uiState.isBroadcasting = false }

        do {
            let txid = try await walletService.signAndBroadcast(prepared, from: wallet)
            Log.print.info("[SendBitcoin] Transaction broadcast successfully: \(txid)")
            uiState.broadcastTxId = txid
            await startMonitoring(txId: txid)
        } catch {
            Log.print.error("[SendBitcoin] Broadcast failed: \(error.localizedDescription)")
            uiState.errorMessage = error.localizedDescription
            uiState.isBroadcastError = true
        }
    }

    // MARK: - Monitoring

    /// Starts a Live Activity and registers the transaction with the Mempool Monitor server.
    /// Does not persist anything to SwiftData — monitoring only.
    ///
    /// The APNs device token (for the alert push) is optional: without it only the Live
    /// Activity is updated. Only with neither token is nothing registered, and the user
    /// is told the transaction is not being watched.
    @MainActor
    private func startMonitoring(txId: String) async {
        let deviceToken = await tokenProvider.deviceTokenForWatch(timeout: tokenTimeout)
        let activityToken = await liveActivityManager.start(txId: txId)
        guard deviceToken != nil || !activityToken.isEmpty else {
            Log.print.warning("[SendBitcoin] No APNs device token and no Live Activity, the transaction is not monitored.")
            uiState.monitoringErrorMessage = Self.monitoringUnavailableMessage
            uiState.isMonitoringError = true
            return
        }
        if deviceToken == nil {
            Log.print.info("[SendBitcoin] No APNs device token: only the Live Activity will be updated.")
        }
        do {
            let response = try await monitorAPI.watchTransaction(
                txId: txId,
                deviceToken: deviceToken,
                activityToken: activityToken.isEmpty ? nil : activityToken
            )
            await liveActivityManager.update(with: response)
            Log.print.info("[SendBitcoin] Monitoring started for txId: \(txId)")
        } catch {
            Log.print.error("[SendBitcoin] Failed to start monitoring: \(error.localizedDescription)")
            // Nothing will push updates to it — don't leave it stuck on the Lock Screen.
            await liveActivityManager.end(txId: txId)
        }
    }

    // MARK: - Private

    /// Fills the form from a scanned or pasted text: the address and, for a BIP21 URI,
    /// its amount. A URI that must not be used (unknown `req-` parameter, invalid amount)
    /// fills nothing and clears the address, so nothing from it can be sent.
    private func applyRecipient(from text: String) {
        do {
            let request = try PaymentRequest.parse(text)
            uiState.address = request.address
            uiState.paymentRequest = request
            uiState.rejectedPaymentRequestMessage = nil
            if let amountSats = request.amountSats {
                uiState.amountText = amountText(fromSats: amountSats)
            }
        } catch {
            Log.print.warning("[SendBitcoin] Payment request not used: \(error.localizedDescription)")
            uiState.address = ""
            uiState.paymentRequest = nil
            uiState.rejectedPaymentRequestMessage = error.localizedDescription
        }
    }

    /// `sats` as text for the amount field, in the unit the user types amounts in.
    private func amountText(fromSats sats: UInt64) -> String {
        switch balanceFormat() {
        case .bitcoin, .fiat: return BitcoinAmount.bitcoinString(fromSats: sats, decimalSeparator: locale.decimalSeparator ?? ".")
        case .sats, .bip177:  return String(sats)
        }
    }
}
