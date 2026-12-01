import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers how a wallet's SQLite database is opened: a new wallet is only created when
/// there is none yet, and the full-scan flag is written before the next sync reads it.
/// Everything runs offline against databases in a temporary directory.
final class BDKWalletDatabaseTests: XCTestCase {

    // MARK: - Fixtures

    private static let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
    private static let otherPhrase = "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong"

    private let sut = BDKWalletService()
    private var directory: URL!
    private var walletId: UUID!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BDKWalletDatabaseTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        walletId = UUID()
    }

    override func tearDownWithError() throws {
        BDKWalletService.resetFullScanFlag(for: walletId)
        try? FileManager.default.removeItem(at: directory)
        directory = nil
        walletId = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private var dbPath: String { directory.appendingPathComponent("wallet.sqlite").path }

    private func descriptors(for phrase: String) throws -> (external: Descriptor, internal: Descriptor) {
        let mnemonic = try Mnemonic.fromString(mnemonic: phrase)
        let key = DescriptorSecretKey(network: BDKNetworkConfig.network, mnemonic: mnemonic, password: nil)
        return (
            Descriptor.newBip84(secretKey: key, keychainKind: .external, network: BDKNetworkConfig.network),
            Descriptor.newBip84(secretKey: key, keychainKind: .internal, network: BDKNetworkConfig.network)
        )
    }

    private func open(_ phrase: String = phrase) throws -> (BitcoinDevKit.Wallet, Persister) {
        let pair = try descriptors(for: phrase)
        return try sut.loadOrCreateDualDescriptorWallet(
            walletId: walletId,
            externalDescriptor: pair.external,
            internalDescriptor: pair.internal,
            dbPath: dbPath
        )
    }

    // MARK: - Opening the database

    func test_missingDatabase_createsWalletThatNeedsFullScan() throws {
        BDKWalletService.markFullScanCompleted(for: walletId)

        _ = try open()

        XCTAssertTrue(FileManager.default.fileExists(atPath: dbPath))
        XCTAssertTrue(BDKWalletService.needsFullScan(for: walletId))
    }

    func test_existingDatabase_keepsRevealedAddresses() throws {
        let (wallet, persister) = try open()
        _ = wallet.revealAddressesTo(keychain: .external, index: 4)
        _ = try wallet.persist(persister: persister)
        BDKWalletService.markFullScanCompleted(for: walletId)

        let (reloaded, _) = try open()

        XCTAssertEqual(reloaded.nextDerivationIndex(keychain: .external), 5)
        XCTAssertFalse(BDKWalletService.needsFullScan(for: walletId))
    }

    func test_emptyDatabaseFile_createsWallet() throws {
        _ = try Persister.newSqlite(path: dbPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dbPath))

        let (wallet, _) = try open()

        XCTAssertEqual(wallet.nextDerivationIndex(keychain: .external), 0)
    }

    func test_databaseHoldingAnotherWallet_throwsAndKeepsDatabase() throws {
        let (wallet, persister) = try open()
        _ = wallet.revealAddressesTo(keychain: .external, index: 2)
        _ = try wallet.persist(persister: persister)

        XCTAssertThrowsError(try open(Self.otherPhrase)) { error in
            guard case WalletServiceError.walletDatabaseUnavailable = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        let (reloaded, _) = try open()
        XCTAssertEqual(reloaded.nextDerivationIndex(keychain: .external), 3)
    }

    // MARK: - Full-scan flag

    func test_fullScanFlag_isWrittenBeforeReturning() {
        BDKWalletService.markFullScanCompleted(for: walletId)
        XCTAssertFalse(BDKWalletService.needsFullScan(for: walletId))

        BDKWalletService.resetFullScanFlag(for: walletId)
        XCTAssertTrue(BDKWalletService.needsFullScan(for: walletId))
    }
}
