import XCTest
@testable import SatStack

/// Covers what a wallet leaves on the device: its database is excluded from backups and
/// deleted with the wallet, and a stored wallet's seed phrase is read only when needed.
/// Runs offline against real BDK databases removed afterwards.
final class BDKWalletDataTests: XCTestCase {

    // MARK: - Fixtures

    private static let words = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        .components(separatedBy: " ")

    private var secrets: InMemorySecretStorage!
    private var sut: BDKWalletService!
    private var importedWalletIds: [UUID] = []

    override func setUp() {
        super.setUp()
        secrets = InMemorySecretStorage()
        sut = BDKWalletService(secrets: secrets)
    }

    override func tearDown() {
        for id in importedWalletIds {
            try? BDKWalletService.removeWalletDatabase(atPath: BDKWalletService.walletDatabasePath(for: id))
            BDKWalletService.resetFullScanFlag(for: id)
        }
        importedWalletIds = []
        secrets = nil
        sut = nil
        super.tearDown()
    }

    private func importSeedWallet() async throws -> Wallet {
        let wallet = try await sut.importWallet(from: .seedPhrase(Self.words))
        importedWalletIds.append(wallet.id)
        return wallet
    }

    // MARK: - Backups

    func test_walletDatabase_isExcludedFromBackup() async throws {
        let wallet = try await importSeedWallet()

        let url = URL(fileURLWithPath: BDKWalletService.walletDatabasePath(for: wallet.id))
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])

        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    // MARK: - Deletion

    func test_deleteWalletData_removesDatabaseSideFilesAndFullScanFlag() async throws {
        let wallet = try await importSeedWallet()
        let dbPath = BDKWalletService.walletDatabasePath(for: wallet.id)
        for suffix in ["-wal", "-shm"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: dbPath + suffix, contents: Data([1])))
        }
        BDKWalletService.markFullScanCompleted(for: wallet.id)

        try await sut.deleteWalletData(for: wallet.id)

        for url in BDKWalletService.databaseFiles(atPath: dbPath) {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        XCTAssertTrue(BDKWalletService.needsFullScan(for: wallet.id))
    }

    // MARK: - Seed phrase on demand

    func test_storedSeedWallet_readsItsSeedFromTheKeychainWhenNeeded() async throws {
        let imported = try await importSeedWallet()
        let expectedAddress = try await sut.getReceiveAddress(for: imported)

        // As the wallets screen holds it: no seed phrase in memory.
        var stored = imported
        stored.mnemonicPhrase = nil
        XCTAssertTrue(stored.hasSeedPhrase)
        secrets.values[WalletSecretKeys.mnemonic(for: imported.id)] = Self.words.joined(separator: " ")

        let address = try await sut.getReceiveAddress(for: stored)

        XCTAssertEqual(address, expectedAddress)
    }

    func test_storedSeedWallet_withoutStoredSeed_fails() async throws {
        let imported = try await importSeedWallet()
        var stored = imported
        stored.mnemonicPhrase = nil

        do {
            _ = try await sut.getReceiveAddress(for: stored)
            XCTFail("Expected an error")
        } catch {
            XCTAssertNotNil(error as? WalletServiceError)
        }
    }
}
