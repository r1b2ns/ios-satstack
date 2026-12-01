import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers which script a watch-only `xpub`/`tpub` wallet is tracked with. Runs offline:
/// the key is derived here and every wallet database is removed afterwards.
final class BDKXpubWalletTests: XCTestCase {

    // MARK: - Fixtures

    private static let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"

    private let sut = BDKWalletService()
    private var walletIds: [UUID] = []

    override func tearDown() {
        for id in walletIds {
            try? FileManager.default.removeItem(atPath: BDKWalletService.walletDatabasePath(for: id))
            BDKWalletService.resetFullScanFlag(for: id)
        }
        walletIds = []
        super.tearDown()
    }

    // MARK: - Helpers

    private var isMainnet: Bool { BDKNetworkConfig.network == .bitcoin }

    /// Plain `xpub` (mainnet) or `tpub` (test networks) account key for the fixture phrase.
    private func plainExtendedKey() throws -> String {
        let mnemonic = try Mnemonic.fromString(mnemonic: Self.phrase)
        let root = DescriptorSecretKey(network: BDKNetworkConfig.network, mnemonic: mnemonic, password: nil)
        let account = try root.derive(path: try DerivationPath(path: "m/84h/1h/0h"))
        let description = account.asPublic().description
        let range = try XCTUnwrap(description.range(of: "[xt]pub[1-9A-HJ-NP-Za-km-z]+", options: .regularExpression))
        return String(description[range])
    }

    private func receiveAddress(scriptType: XpubScriptType?) async throws -> String {
        let wallet = SatStack.Wallet(
            id: UUID(),
            name: "Watch-only",
            theme: .watchOnly,
            balanceBTC: 0,
            descriptor: try plainExtendedKey(),
            xpubScriptType: scriptType
        )
        walletIds.append(wallet.id)
        return try await sut.getReceiveAddress(for: wallet)
    }

    // MARK: - Tests

    func test_importedPlainKey_keepsChosenScriptType() async throws {
        let wallet = try await sut.importWallet(from: .xpub(try plainExtendedKey(), scriptType: .taproot))
        walletIds.append(wallet.id)

        XCTAssertEqual(wallet.xpubScriptType, .taproot)
    }

    func test_receiveAddress_followsChosenScriptType() async throws {
        let nativeSegwit = try await receiveAddress(scriptType: .nativeSegwit)
        let taproot = try await receiveAddress(scriptType: .taproot)
        let nestedSegwit = try await receiveAddress(scriptType: .nestedSegwit)
        let legacy = try await receiveAddress(scriptType: .legacy)

        XCTAssertTrue(nativeSegwit.hasPrefix(isMainnet ? "bc1q" : "tb1q"), nativeSegwit)
        XCTAssertTrue(taproot.hasPrefix(isMainnet ? "bc1p" : "tb1p"), taproot)
        XCTAssertTrue(nestedSegwit.hasPrefix(isMainnet ? "3" : "2"), nestedSegwit)
        XCTAssertTrue(isMainnet ? legacy.hasPrefix("1") : (legacy.hasPrefix("m") || legacy.hasPrefix("n")), legacy)
    }

    func test_receiveAddress_walletImportedBeforeTheChoice_staysLegacy() async throws {
        let unchosen = try await receiveAddress(scriptType: nil)
        let legacy = try await receiveAddress(scriptType: .legacy)

        XCTAssertEqual(unchosen, legacy)
    }
}
