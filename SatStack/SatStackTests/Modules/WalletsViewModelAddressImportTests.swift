import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers how the import screen recognises an address: with BDK, for every address
/// format of both networks, not by its first characters.
@MainActor
final class WalletsViewModelAddressImportTests: XCTestCase {

    // MARK: - Dependencies

    private var storage: InMemoryPersistentStorage!
    private var service: SpyWalletService!

    override func setUp() {
        super.setUp()
        storage = InMemoryPersistentStorage()
        service = SpyWalletService()
    }

    override func tearDown() {
        storage = nil
        service = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Builds the view model and waits until its initial (empty) load has finished.
    private func makeSUT() async throws -> WalletsViewModel {
        let sut = WalletsViewModel(
            syncManager: StubWalletSyncManager(),
            walletLifecycleService: service,
            swiftDataStorage: storage,
            keychainStorage: InMemorySecretStorage(),
            authenticator: StubDeviceOwnerAuthenticator(),
            userDefaults: try makeIsolatedDefaults()
        )
        for _ in 0..<200 where storage.fetchAllCallCount < 2 || sut.uiState.isLoadingWallets {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        return sut
    }

    /// First receive address of a fixture wallet of `kind` on `network`.
    private func address(_ kind: (DescriptorSecretKey, KeychainKind, Network) -> Descriptor, on network: Network) throws -> String {
        let fixturePhrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        let key = DescriptorSecretKey(network: network, mnemonic: try Mnemonic.fromString(mnemonic: fixturePhrase), password: nil)
        let wallet = try BitcoinDevKit.Wallet(
            descriptor: kind(key, .external, network),
            changeDescriptor: kind(key, .internal, network),
            network: network,
            persister: try Persister.newInMemory()
        )
        return wallet.peekAddress(keychain: .external, index: 0).address.description
    }

    /// Legacy (`1…` / `m…`/`n…`) and nested segwit (`3…` / `2…`) addresses of both networks.
    private func base58Addresses() throws -> [String] {
        let otherNetwork: Network = BDKNetworkConfig.network == .bitcoin ? .signet : .bitcoin
        return try [BDKNetworkConfig.network, otherNetwork].flatMap { network in
            [
                try address({ Descriptor.newBip44(secretKey: $0, keychainKind: $1, network: $2) }, on: network),
                try address({ Descriptor.newBip49(secretKey: $0, keychainKind: $1, network: $2) }, on: network)
            ]
        }
    }

    func test_importBase58Address_ofEitherNetwork_isImportedAsAnAddress() async throws {
        for address in try base58Addresses() {
            let sut = try await makeSUT()
            service.importResult = .success(
                SatStack.Wallet(id: UUID(), name: "Watch-only", theme: .watchOnly, balanceBTC: 0, descriptor: address)
            )

            try await sut.importWallet(input: address)

            guard case .address(let imported) = service.importSources.last else {
                return XCTFail("\(address) was not imported as an address")
            }
            XCTAssertEqual(imported, address)
            XCTAssertFalse(WalletsViewModel.isSeedPhraseInput(address))
        }
    }

    func test_importUpperCaseBech32Address_isLowercased() async throws {
        let address = try address({ Descriptor.newBip84(secretKey: $0, keychainKind: $1, network: $2) }, on: BDKNetworkConfig.network)
        let sut = try await makeSUT()
        service.importResult = .success(
            SatStack.Wallet(id: UUID(), name: "Watch-only", theme: .watchOnly, balanceBTC: 0, descriptor: address)
        )

        try await sut.importWallet(input: address.uppercased())

        guard case .address(let imported) = service.importSources.last else {
            return XCTFail("Expected an address import")
        }
        XCTAssertEqual(imported, address)
    }

    func test_isAddressWallet_anyAddressFormat_isTrue_extendedKey_isFalse() throws {
        for address in try base58Addresses() {
            let wallet = SatStack.Wallet(id: UUID(), name: "Watch-only", theme: .watchOnly, balanceBTC: 0, descriptor: address)
            XCTAssertTrue(wallet.isAddressWallet, address)
        }
        let xpubWallet = SatStack.Wallet(id: UUID(), name: "Watch-only", theme: .watchOnly, balanceBTC: 0, descriptor: "tpubExample")
        XCTAssertFalse(xpubWallet.isAddressWallet)
    }
}
