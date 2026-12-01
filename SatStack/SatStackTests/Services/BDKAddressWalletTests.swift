import XCTest
@testable import SatStack

/// Covers the wallet logic that needs neither BDK sync nor the network: the balance
/// and history of a single-address (watch-only) wallet built from mempool.space
/// responses, and the SLIP-0132 to BIP-32 conversion of extended public keys.
final class BDKAddressWalletTests: XCTestCase {

    // MARK: - Doubles

    private struct Unavailable: Error {}

    /// Serves fixed address responses and fails every other call.
    private final class AddressAPI: MempoolSpaceAPIProtocol, @unchecked Sendable {
        var info: AddressInfoResponse?
        var transactions: [AddressTransactionResponse] = []
        private(set) var requestedAddresses: [String] = []

        func fetchAddressInfo(address: String) async throws -> AddressInfoResponse {
            requestedAddresses.append(address)
            guard let info else { throw Unavailable() }
            return info
        }

        func fetchAddressTransactions(address: String) async throws -> [AddressTransactionResponse] {
            transactions
        }

        func fetchPrices() async throws -> PricesResponse { throw Unavailable() }
        func fetchDifficultyAdjustment() async throws -> DifficultyAdjustmentResponse { throw Unavailable() }
        func fetchBlock(hash: String) async throws -> BlockResponse { throw Unavailable() }
        func fetchRecommendedFees() async throws -> RecommendedFeesResponse { throw Unavailable() }
        func fetchBlockTipHeight() async throws -> Int { throw Unavailable() }
        func fetchTransaction(txId: String) async throws -> MempoolTransactionResponse { throw Unavailable() }
    }

    // MARK: - Fixtures

    private static let address = "tb1qar0srrr7xfkvy5l643lydnw9re59gtzzw5mdq"
    private static let other = "tb1qother0srrr7xfkvy5l643lydnw9re59gtzz"

    private var api: AddressAPI!

    override func setUp() {
        super.setUp()
        api = AddressAPI()
    }

    override func tearDown() {
        api = nil
        super.tearDown()
    }

    private func info(chain: (funded: Int64, spent: Int64), mempool: (funded: Int64, spent: Int64)) throws -> AddressInfoResponse {
        try JSONDecoder().decode(AddressInfoResponse.self, from: Data("""
        {
            "address": "\(Self.address)",
            "chain_stats": { "funded_txo_count": 1, "funded_txo_sum": \(chain.funded), "spent_txo_count": 1, "spent_txo_sum": \(chain.spent), "tx_count": 2 },
            "mempool_stats": { "funded_txo_count": 0, "funded_txo_sum": \(mempool.funded), "spent_txo_count": 0, "spent_txo_sum": \(mempool.spent), "tx_count": 0 }
        }
        """.utf8))
    }

    private func transactions(_ json: String) throws -> [AddressTransactionResponse] {
        try JSONDecoder().decode([AddressTransactionResponse].self, from: Data(json.utf8))
    }

    private func sync() async throws -> (balance: WalletBalance, transactions: [WalletTransaction]) {
        try await BDKWalletService.syncAddressWallet(address: Self.address, api: api)
    }

    // MARK: - Balance

    func test_balance_confirmedFundsAreSpendableAndIncomingMempoolFundsArePending() async throws {
        api.info = try info(chain: (150_000, 50_000), mempool: (20_000, 0))

        let result = try await sync()

        XCTAssertEqual(result.balance, WalletBalance(spendableSats: 100_000, pendingSats: 20_000))
        XCTAssertEqual(result.balance.totalSats, 120_000)
        XCTAssertEqual(api.requestedAddresses, [Self.address])
    }

    func test_balance_anUnconfirmedPaymentReducesTheSpendableFunds() async throws {
        api.info = try info(chain: (150_000, 50_000), mempool: (0, 30_000))

        let result = try await sync()

        XCTAssertEqual(result.balance, WalletBalance(spendableSats: 70_000, pendingSats: 0))
    }

    func test_balance_unconfirmedChangeOnlyCountsWhatIsLeft() async throws {
        // Spends 30,000 confirmed sats in the mempool and gets 10,000 back as change.
        api.info = try info(chain: (100_000, 0), mempool: (10_000, 30_000))

        let result = try await sync()

        XCTAssertEqual(result.balance, WalletBalance(spendableSats: 80_000, pendingSats: 0))
    }

    func test_balance_neverGoesBelowZero() async throws {
        api.info = try info(chain: (0, 0), mempool: (0, 5_000))

        let result = try await sync()

        XCTAssertEqual(result.balance, WalletBalance(spendableSats: 0, pendingSats: 0))
    }

    func test_sync_failingAddressInfo_throws() async {
        api.info = nil

        do {
            _ = try await sync()
            XCTFail("Expected the fetch error")
        } catch {
            XCTAssertTrue(error is Unavailable, "\(error)")
        }
    }

    // MARK: - Transactions

    func test_transactions_netAmountFromTheAddressPointOfView() async throws {
        api.info = try info(chain: (0, 0), mempool: (0, 0))
        api.transactions = try transactions("""
        [
            {
                "txid": "received", "version": 2, "locktime": 0, "size": 1, "weight": 1, "fee": 1,
                "vin": [ { "prevout": { "scriptpubkey_address": "\(Self.other)", "value": 60000 } } ],
                "vout": [ { "scriptpubkey_address": "\(Self.address)", "value": 50000 },
                          { "scriptpubkey_address": "\(Self.other)", "value": 9000 } ],
                "status": { "confirmed": true, "block_height": 200000, "block_time": 1700000000 }
            },
            {
                "txid": "sent", "version": 2, "locktime": 0, "size": 1, "weight": 1, "fee": 1,
                "vin": [ { "prevout": { "scriptpubkey_address": "\(Self.address)", "value": 80000 } } ],
                "vout": [ { "scriptpubkey_address": "\(Self.other)", "value": 30000 },
                          { "scriptpubkey_address": "\(Self.address)", "value": 49000 } ],
                "status": { "confirmed": true, "block_height": 200100, "block_time": 1700060000 }
            }
        ]
        """)

        let result = try await sync()
        let byId = Dictionary(uniqueKeysWithValues: result.transactions.map { ($0.address, $0) })

        XCTAssertEqual(try XCTUnwrap(byId["received"]).valueBTC, 0.0005, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(byId["sent"]).valueBTC, -0.00031, accuracy: 1e-12)
        XCTAssertTrue(try XCTUnwrap(byId["received"]).isReceived)
        XCTAssertFalse(try XCTUnwrap(byId["sent"]).isReceived)
    }

    func test_transactions_unconfirmedFirstThenNewestConfirmed() async throws {
        api.info = try info(chain: (0, 0), mempool: (0, 0))
        api.transactions = try transactions("""
        [
            { "txid": "older", "version": 2, "locktime": 0, "size": 1, "weight": 1, "fee": 1, "vin": [], "vout": [],
              "status": { "confirmed": true, "block_time": 1700000000 } },
            { "txid": "pending", "version": 2, "locktime": 0, "size": 1, "weight": 1, "fee": 1, "vin": [], "vout": [],
              "status": { "confirmed": false } },
            { "txid": "newer", "version": 2, "locktime": 0, "size": 1, "weight": 1, "fee": 1, "vin": [], "vout": [],
              "status": { "confirmed": true, "block_time": 1700060000 } }
        ]
        """)

        let result = try await sync()

        XCTAssertEqual(result.transactions.map(\.address), ["pending", "newer", "older"])
        XCTAssertEqual(result.transactions.map(\.isConfirmed), [false, true, true])
        XCTAssertEqual(result.transactions[1].date, Date(timeIntervalSince1970: 1_700_060_000))
    }

    func test_transactions_coinbaseInputsAndAddresslessOutputsAreIgnored() async throws {
        api.info = try info(chain: (0, 0), mempool: (0, 0))
        api.transactions = try transactions("""
        [
            { "txid": "coinbase", "version": 2, "locktime": 0, "size": 1, "weight": 1, "fee": 0,
              "vin": [ { "prevout": null } ],
              "vout": [ { "scriptpubkey_address": "\(Self.address)", "value": 312500000 },
                        { "scriptpubkey_asm": "OP_RETURN", "value": 0 } ],
              "status": { "confirmed": true, "block_time": 1700000000 } }
        ]
        """)

        let result = try await sync()

        XCTAssertEqual(result.transactions.first?.valueBTC ?? 0, 3.125, accuracy: 1e-12)
    }

    // MARK: - SLIP-0132 → BIP-32

    /// BIP-84 test vector (account 0 of "abandon … about").
    private static let bip84Zpub = "zpub6rFR7y4Q2AijBEqTUquhVz398htDFrtymD9xYYfG1m4wAcvPhXNfE3EfH1r1ADqtfSdVCToUG868RvUUkgDKf31mGDtKsAYz2oz2AGutZYs"
    private static let bip84Xpub = "xpub6CatWdiZiodmUeTDp8LT5or8nmbKNcuyvz7WyksVFkKB4RHwCD3XyuvPEbvqAQY3rAPshWcMLoP2fMFMKHPJ4ZeZXYVUhLv1VMrjPC7PW6V"

    /// The same key with the ypub, tpub, vpub and upub version bytes.
    private static let ypub = "ypub6XR9pJPUsVBFKweLeV85HtwdxjjmKEuUr6djm9mNdkh47X7ASsD6byaXFotRAKByFoWgSzCuoTjaYdrv2yoJroLAPtBuHFjVm5vNmhyNehE"
    private static let tpub = "tpubDCxX2sYFS5bDkSe5GKKYHjBW7tgyN1R3UchpLJvdbf54ohxeGRtd8MbDUe1cguVHe4vnK68DsuD5MXjxi9EXx16rb9EnNsaF5KT99CinaJz"
    private static let vpub = "vpub5YvMuJNjRSYon44z9QmCfdf8SqJRVNvz6m55Qy5iVjZQxDfUgtiQjnc7CC1fAbED2tAGCZRERUfvtn2DstZGU6HMns6dXXH2wujSc2wfi2x"
    private static let upub = "upub5E66bdhpGm1KvkssK3yaTYZdGs9yYkwVBeYrdaBq7jBXu7rFSEYr7iwyAz45AgaHdF3TT5pfxpKP1VQfAC9FfrbkvXQCwcTYgBfoDTNH1hz"

    func test_convertToStandardKey_zpubBecomesTheBIP84Xpub() {
        XCTAssertEqual(BDKWalletService.convertToStandardKey(Self.bip84Zpub), Self.bip84Xpub)
    }

    func test_convertToStandardKey_ypubBecomesAnXpub() {
        XCTAssertEqual(BDKWalletService.convertToStandardKey(Self.ypub), Self.bip84Xpub)
    }

    func test_convertToStandardKey_testNetworkKeysBecomeATpub() {
        XCTAssertEqual(BDKWalletService.convertToStandardKey(Self.vpub), Self.tpub)
        XCTAssertEqual(BDKWalletService.convertToStandardKey(Self.upub), Self.tpub)
    }

    func test_convertToStandardKey_leavesStandardKeysUnchanged() {
        XCTAssertEqual(BDKWalletService.convertToStandardKey(Self.bip84Xpub), Self.bip84Xpub)
        XCTAssertEqual(BDKWalletService.convertToStandardKey(Self.tpub), Self.tpub)
        XCTAssertEqual(BDKWalletService.convertToStandardKey("not a key"), "not a key")
    }

    func test_convertToStandardKey_leavesAKeyWithABadChecksumUnchanged() {
        let badChecksum = String(Self.bip84Zpub.dropLast()) + "t"

        XCTAssertEqual(BDKWalletService.convertToStandardKey(badChecksum), badChecksum)
    }

    func test_convertToStandardKey_leavesAKeyWithANonBase58CharacterUnchanged() {
        let invalid = "zpub0" + Self.bip84Zpub.dropFirst(5)

        XCTAssertEqual(BDKWalletService.convertToStandardKey(invalid), invalid)
    }
}
