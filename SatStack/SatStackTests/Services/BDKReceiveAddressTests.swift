import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers which receive address a wallet hands out. Runs offline: the wallet is
/// imported from a seed phrase into a database that is removed afterwards.
final class BDKReceiveAddressTests: XCTestCase {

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

    private func importSeedWallet() async throws -> SatStack.Wallet {
        let wallet = try await sut.importWallet(from: .seedPhrase(Self.words))
        importedWalletIds.append(wallet.id)
        return wallet
    }

    // MARK: - Tests

    func test_getReceiveAddress_untilPaid_keepsReturningTheSameAddress() async throws {
        let wallet = try await importSeedWallet()

        let first = try await sut.getReceiveAddress(for: wallet)
        for _ in 0..<25 {
            let next = try await sut.getReceiveAddress(for: wallet)
            XCTAssertEqual(next, first)
        }

        // Only one address was revealed, so restoring the seed elsewhere stays within the stop gap.
        let (bdkWallet, _) = try sut.loadBDKWallet(for: wallet)
        XCTAssertEqual(bdkWallet.nextDerivationIndex(keychain: .external), 1)
    }
}
