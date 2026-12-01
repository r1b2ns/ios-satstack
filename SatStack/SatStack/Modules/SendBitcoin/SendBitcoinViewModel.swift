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
        case .fast:   return "Fast"
        case .medium: return "Medium"
        case .slow:   return "Slow"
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
        case .fast:   return "~10 min"
        case .medium: return "~30 min"
        case .slow:   return "~1 hour"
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

    /// Set to `true` to dismiss the entire Send Bitcoin sheet flow.
    var shouldDismiss: Bool = false
}

// MARK: - SendBitcoinViewModelProtocol

protocol SendBitcoinViewModelProtocol: ObservableObject {
    var uiState: SendBitcoinUiState { get set }
    var wallet: Wallet { get }

    /// Fetches recommended fee rates from mempool.space.
    func loadFees() async

    /// Reads the clipboard and populates the address field.
    func pasteAddress()

    /// Processes a scanned QR code result, stripping the `bitcoin:` URI prefix if present.
    func handleScannedCode(_ code: String)

    /// Returns the fee rate in sat/vB for the given option, or `nil` if fees haven't loaded.
    func feeRate(for option: FeeOption) -> Int?

    /// Returns the estimated fee cost in sats for the given option, or `nil` if fees haven't loaded.
    func estimatedFeeSats(for option: FeeOption) -> Int?

    /// The entered amount in satoshis, parsed exactly in the user's balance unit,
    /// or `nil` when the text is empty or not a valid amount.
    var amountSats: UInt64? { get }

    /// True when all fields are valid and the form can be reviewed.
    var isFormValid: Bool { get }

    /// The wallet's balance formatted as a BTC string.
    var formattedBalance: String { get }

    /// True when the address field is non-empty and matches the current network.
    var isAddressValid: Bool { get }

    /// A hint message shown when the address is invalid, or `nil` when valid/empty.
    var addressValidationHint: String? { get }

    /// True when the entered amount exceeds the wallet's available balance.
    var isAmountExceedsBalance: Bool { get }

    /// True when amount + selected fee exceeds the wallet's available balance.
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

    /// `@MainActor` because it falls back to the main-actor-isolated `LiveActivityManager.shared`.
    /// - Parameters:
    ///   - balanceFormat: The unit the amount field is typed in (BTC, or sats for `.sats` / `.bip177`).
    ///   - locale: Decides which decimal separator is accepted in BTC amounts.
    @MainActor
    init(
        wallet: Wallet,
        walletService: WalletServiceProtocol = WalletSyncManager.makeWalletService(),
        api: MempoolSpaceAPIProtocol = MempoolSpaceAPI.shared,
        monitorAPI: MempoolMonitorAPIProtocol = MempoolMonitorAPI.shared,
        liveActivityManager: (any LiveActivityManaging)? = nil,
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
            uiState.errorMessage = "Could not load fee estimates."
        }
        uiState.isLoadingFees = false
    }

    // MARK: - Address helpers

    func pasteAddress() {
        guard let clipboard = UIPasteboard.general.string, !clipboard.isEmpty else { return }
        uiState.address = parseBitcoinAddress(from: clipboard)
    }

    func handleScannedCode(_ code: String) {
        uiState.address = parseBitcoinAddress(from: code)
        uiState.isPresentingScanner = false
    }

    // MARK: - Address validation

    /// True when the address field is non-empty and matches the current network.
    var isAddressValid: Bool {
        let address = uiState.address
        guard !address.isEmpty else { return true } // Empty is not invalid, just incomplete
        return Self.validateAddress(address)
    }

    /// A hint message shown when the address doesn't match the network, or `nil` when valid/empty.
    var addressValidationHint: String? {
        let address = uiState.address
        guard !address.isEmpty else { return nil }
        if Self.validateAddress(address) { return nil }

        let networkName = NetworkConfig.networkName
        return "Invalid address for \(networkName)"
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

    /// True when the entered amount exceeds the wallet's available balance.
    var isAmountExceedsBalance: Bool {
        guard let amountSats, amountSats > 0 else { return false }
        return amountSats > wallet.balanceSats
    }

    /// True when amount + selected fee exceeds the wallet's available balance.
    var isInsufficientFundsWithFee: Bool {
        guard let amountSats, amountSats > 0 else { return false }
        guard !isAmountExceedsBalance else { return false } // Already caught by amount check
        guard let selectedFee = uiState.selectedFee,
              let feeSats = estimatedFeeSats(for: selectedFee) else { return false }
        return amountSats + UInt64(feeSats) > wallet.balanceSats
    }

    // MARK: - Form validation

    /// True when all fields are valid and the form can be reviewed.
    var isFormValid: Bool {
        let hasAddress = !uiState.address.isEmpty
        let hasAmount = (amountSats ?? 0) > 0
        let hasFee = uiState.selectedFee != nil
        let hasFees = uiState.recommendedFees != nil
        let addressOk = isAddressValid
        let amountOk = !isAmountExceedsBalance
        let fundsOk = !isInsufficientFundsWithFee

        return hasAddress && hasAmount && hasFee && hasFees && addressOk && amountOk && fundsOk
    }

    /// The wallet's balance formatted in BTC.
    var formattedBalance: String {
        String(format: "%.8f", wallet.balanceBTC)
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
                to: uiState.address,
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
    private func startMonitoring(txId: String) async {
        let activityToken = await liveActivityManager.start(txId: txId)
        let deviceToken = await APNsTokenManager.shared.deviceToken ?? ""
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

    /// Strips `bitcoin:` URI scheme and query parameters from a raw string,
    /// returning only the bare Bitcoin address.
    private func parseBitcoinAddress(from input: String) -> String {
        var address = input.trimmingCharacters(in: .whitespacesAndNewlines)

        // Handle BIP-21 URI: bitcoin:<address>?amount=X&label=Y
        if address.lowercased().hasPrefix("bitcoin:") {
            address = String(address.dropFirst("bitcoin:".count))
            if let queryIndex = address.firstIndex(of: "?") {
                address = String(address[..<queryIndex])
            }
        }

        return address
    }

    /// Validates a Bitcoin address against the currently configured network using regex.
    ///
    /// - Mainnet: P2PKH (`1...`), P2SH (`3...`), Bech32/Bech32m (`bc1...`)
    /// - Signet/Testnet: P2PKH (`m.../n...`), P2SH (`2...`), Bech32/Bech32m (`tb1...`)
    private static func validateAddress(_ address: String) -> Bool {
        let pattern: String

        switch BDKNetworkConfig.network {
        case .bitcoin:
            // Mainnet: 1..., 3..., bc1...
            pattern = #"^(1[1-9A-HJ-NP-Za-km-z]{25,34}|3[1-9A-HJ-NP-Za-km-z]{25,34}|bc1[a-zA-HJ-NP-Z0-9]{25,90})$"#

        default:
            // Signet / Testnet: m..., n..., 2..., tb1...
            pattern = #"^([mn2][1-9A-HJ-NP-Za-km-z]{25,34}|tb1[a-zA-HJ-NP-Z0-9]{25,90})$"#
        }

        return address.range(of: pattern, options: .regularExpression) != nil
    }
}
