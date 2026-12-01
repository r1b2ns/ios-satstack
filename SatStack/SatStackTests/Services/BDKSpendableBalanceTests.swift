import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers which coins count as spendable: unconfirmed coins received from others are
/// pending — neither in the spendable balance nor used to build a transaction — while
/// the wallet's own unconfirmed change is spendable. Runs offline: unconfirmed
/// transactions are applied to a wallet imported into a database removed afterwards.
final class BDKSpendableBalanceTests: XCTestCase {

    // MARK: - Fixtures

    private static let words = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        .components(separatedBy: " ")

    private let sut = BDKWalletService()
    private var importedWalletIds: [UUID] = []

    override func tearDown() {
        for id in importedWalletIds {
            try? FileManager.default.removeItem(atPath: BDKWalletService.walletDatabasePath(for: id))
            BDKWalletService.resetFullScanFlag(for: id)
        }
        importedWalletIds = []
        super.tearDown()
    }

    // MARK: - Helpers

    private func importSeedWallet() async throws -> SatStack.Wallet {
        let wallet = try await sut.importWallet(from: .seedPhrase(Self.words))
        importedWalletIds.append(wallet.id)
        return wallet
    }

    /// Records an unconfirmed transaction paying `sats` to the wallet's first address on
    /// `keychain`, persists it, and returns the wallet's balance afterwards.
    @discardableResult
    private func receiveUnconfirmed(_ sats: UInt64, on keychain: KeychainKind, in wallet: SatStack.Wallet) throws -> WalletBalance {
        let (bdkWallet, persister) = try sut.loadBDKWallet(for: wallet)
        let script = bdkWallet.peekAddress(keychain: keychain, index: 0).address.scriptPubkey()
        let tx = try Self.transaction(paying: sats, to: script)
        bdkWallet.applyUnconfirmedTxs(unconfirmedTxs: [UnconfirmedTx(tx: tx, lastSeen: UInt64(Date().timeIntervalSince1970))])
        _ = try bdkWallet.persist(persister: persister)
        return BDKWalletService.walletBalance(of: bdkWallet)
    }

    /// A one-input, one-output transaction spending an output unknown to the wallet.
    private static func transaction(paying sats: UInt64, to script: Script) throws -> BitcoinDevKit.Transaction {
        func littleEndian<T: FixedWidthInteger>(_ value: T) -> [UInt8] {
            withUnsafeBytes(of: value.littleEndian, Array.init)
        }
        let scriptBytes = [UInt8](script.toBytes())
        var bytes: [UInt8] = []
        bytes += littleEndian(Int32(2))                      // version
        bytes += [1]                                          // input count
        bytes += (0..<32).map { _ in UInt8.random(in: 0...255) } // previous txid
        bytes += littleEndian(UInt32(0))                     // previous output index
        bytes += [0]                                          // empty scriptSig
        bytes += littleEndian(UInt32(0xFFFF_FFFD))           // sequence
        bytes += [1]                                          // output count
        bytes += littleEndian(sats)                           // value
        bytes += [UInt8(scriptBytes.count)] + scriptBytes     // scriptPubKey
        bytes += littleEndian(UInt32(0))                     // lock time
        return try BitcoinDevKit.Transaction(transactionBytes: Data(bytes))
    }

    /// An address of the same wallet to send to.
    private func recipient(for wallet: SatStack.Wallet) throws -> String {
        let (bdkWallet, _) = try sut.loadBDKWallet(for: wallet)
        return bdkWallet.peekAddress(keychain: .external, index: 5).address.description
    }

    // MARK: - Balance

    func test_unconfirmedPaymentFromOthers_isPendingNotSpendable() async throws {
        let wallet = try await importSeedWallet()

        let balance = try receiveUnconfirmed(100_000, on: .external, in: wallet)

        XCTAssertEqual(balance, WalletBalance(spendableSats: 0, pendingSats: 100_000))
        XCTAssertEqual(balance.totalSats, 100_000)
    }

    func test_unconfirmedOwnChange_isSpendable() async throws {
        let wallet = try await importSeedWallet()

        let balance = try receiveUnconfirmed(100_000, on: .internal, in: wallet)

        XCTAssertEqual(balance, WalletBalance(spendableSats: 100_000, pendingSats: 0))
    }

    // MARK: - Coin selection

    func test_prepareTransaction_neverSpendsUnconfirmedCoinsFromOthers() async throws {
        let wallet = try await importSeedWallet()
        try receiveUnconfirmed(100_000, on: .external, in: wallet)

        do {
            _ = try await sut.prepareTransaction(from: wallet, to: try recipient(for: wallet), amountSats: 10_000, feeRateSatVB: 1)
            XCTFail("Expected insufficient funds")
        } catch WalletServiceError.insufficientFunds(_, let availableSats) {
            XCTAssertEqual(availableSats, 0)
        }
    }

    func test_prepareTransaction_spendsUnconfirmedOwnChange() async throws {
        let wallet = try await importSeedWallet()
        try receiveUnconfirmed(100_000, on: .internal, in: wallet)

        let prepared = try await sut.prepareTransaction(from: wallet, to: try recipient(for: wallet), amountSats: 10_000, feeRateSatVB: 1)

        XCTAssertEqual(prepared.amountSats, 10_000)
        XCTAssertGreaterThan(prepared.feeSats, 0)
    }

    func test_coinSelectionShortfallMessage_isReadExactly() {
        let shortfall = BDKWalletService.insufficientFunds(
            fromCoinSelectionMessage: "Insufficient funds: 0.00005 BTC available of 0.00010042 BTC needed"
        )

        XCTAssertEqual(shortfall?.available, 5_000)
        XCTAssertEqual(shortfall?.needed, 10_042)
        XCTAssertNil(BDKWalletService.insufficientFunds(fromCoinSelectionMessage: "Some other coin selection error"))
    }
}
