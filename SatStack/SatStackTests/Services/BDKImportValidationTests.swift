import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers import validation with BDK against the configured network. Runs offline:
/// every address and key is derived here, for this network and for the other one.
final class BDKImportValidationTests: XCTestCase {

    // MARK: - Fixtures

    private static let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"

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

    /// The network the app is not using.
    private var otherNetwork: Network {
        BDKNetworkConfig.network == .bitcoin ? .signet : .bitcoin
    }

    private func rootKey(on network: Network) throws -> DescriptorSecretKey {
        DescriptorSecretKey(network: network, mnemonic: try Mnemonic.fromString(mnemonic: Self.phrase), password: nil)
    }

    /// First receive address of the BIP-84 wallet for the fixture phrase on `network`.
    private func address(on network: Network) throws -> String {
        let key = try rootKey(on: network)
        let wallet = try BitcoinDevKit.Wallet(
            descriptor: Descriptor.newBip84(secretKey: key, keychainKind: .external, network: network),
            changeDescriptor: Descriptor.newBip84(secretKey: key, keychainKind: .internal, network: network),
            network: network,
            persister: try Persister.newInMemory()
        )
        return wallet.peekAddress(keychain: .external, index: 0).address.description
    }

    /// Account-level extended public key (`xpub` or `tpub`) for the fixture phrase on `network`.
    private func extendedKey(on network: Network) throws -> String {
        let account = try rootKey(on: network).derive(path: try DerivationPath(path: "m/84h/1h/0h"))
        let description = account.asPublic().description
        let range = try XCTUnwrap(description.range(of: "[xt]pub[1-9A-HJ-NP-Za-km-z]+", options: .regularExpression))
        return String(description[range])
    }

    private func importError(_ source: WalletImportSource) async -> Error? {
        do {
            let wallet = try await sut.importWallet(from: source)
            importedWalletIds.append(wallet.id)
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Addresses

    func test_address_forThisNetwork_isImported() async throws {
        let address = try address(on: BDKNetworkConfig.network)

        let wallet = try await sut.importWallet(from: .address(address))
        importedWalletIds.append(wallet.id)

        XCTAssertEqual(wallet.descriptor, address)
    }

    func test_address_forOtherNetwork_isRejected() async throws {
        let error = await importError(.address(try address(on: otherNetwork)))

        XCTAssertEqual(error as? WalletImportError, .addressForOtherNetwork)
    }

    func test_address_malformed_isRejected() async throws {
        var address = try address(on: BDKNetworkConfig.network)
        address.removeLast()

        let error = await importError(.address(address))

        XCTAssertEqual(error as? WalletImportError, .invalidAddress)
    }

    // MARK: - Extended public keys

    func test_extendedKey_forThisNetwork_isImported() async throws {
        let key = try extendedKey(on: BDKNetworkConfig.network)

        let error = await importError(.xpub(key, scriptType: .nativeSegwit))

        XCTAssertNil(error)
    }

    func test_extendedKey_forOtherNetwork_isRejected() async throws {
        let error = await importError(.xpub(try extendedKey(on: otherNetwork), scriptType: .nativeSegwit))

        XCTAssertEqual(error as? WalletImportError, .extendedKeyForOtherNetwork)
    }

    func test_extendedKey_corrupted_isRejected() async throws {
        var key = try extendedKey(on: BDKNetworkConfig.network)
        let last = key.removeLast()
        key.append(last == "A" ? "B" : "A")

        let error = await importError(.xpub(key, scriptType: .nativeSegwit))

        XCTAssertEqual(error as? WalletImportError, .invalidExtendedKey)
    }

    // MARK: - Seed phrases

    func test_seedPhrase_isNormalized() async throws {
        let words = ["  ABANDON"] + Array(repeating: "Abandon", count: 10) + ["about\n"]

        let wallet = try await sut.importWallet(from: .seedPhrase(words))
        importedWalletIds.append(wallet.id)

        XCTAssertEqual(wallet.mnemonicPhrase, Self.phrase)
    }

    func test_seedPhrase_wrongWordCount_isRejected() async {
        let words = Array(Self.phrase.components(separatedBy: " ").dropLast())

        let error = await importError(.seedPhrase(words))

        XCTAssertEqual(error as? WalletImportError, .seedWordCount(11))
    }

    func test_seedPhrase_unknownWord_reportsItsPosition() async {
        var words = Self.phrase.components(separatedBy: " ")
        words[2] = "bitcoinz"

        let error = await importError(.seedPhrase(words))

        XCTAssertEqual(error as? WalletImportError, .unknownSeedWord(position: 3))
    }

    func test_seedPhrase_badChecksum_isRejected() async {
        let words = Array(repeating: "abandon", count: 12)

        let error = await importError(.seedPhrase(words))

        XCTAssertEqual(error as? WalletImportError, .invalidSeedChecksum)
    }
}
