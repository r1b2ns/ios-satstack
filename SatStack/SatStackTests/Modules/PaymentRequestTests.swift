import BitcoinDevKit
import XCTest
@testable import SatStack

/// Covers reading a recipient from a scanned or pasted text: bare addresses and BIP21
/// `bitcoin:` URIs, including the upper-case form QR encoders use.
final class PaymentRequestTests: XCTestCase {

    // MARK: - Fixtures

    private static let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"

    /// First receive address of the BIP-84 wallet for the fixture phrase on the app's network.
    private func segwitAddress() throws -> String {
        let key = DescriptorSecretKey(
            network: BDKNetworkConfig.network,
            mnemonic: try Mnemonic.fromString(mnemonic: Self.phrase),
            password: nil
        )
        let wallet = try BitcoinDevKit.Wallet(
            descriptor: Descriptor.newBip84(secretKey: key, keychainKind: .external, network: BDKNetworkConfig.network),
            changeDescriptor: Descriptor.newBip84(secretKey: key, keychainKind: .internal, network: BDKNetworkConfig.network),
            network: BDKNetworkConfig.network,
            persister: try Persister.newInMemory()
        )
        return wallet.peekAddress(keychain: .external, index: 0).address.description
    }

    // MARK: - Bare addresses

    func test_parse_bareAddress_returnsItTrimmed() throws {
        let address = try segwitAddress()

        let request = try PaymentRequest.parse("  \(address)\n")

        XCTAssertEqual(request, PaymentRequest(address: address))
    }

    func test_parse_upperCaseBech32Address_isLowercased() throws {
        let address = try segwitAddress()

        let request = try PaymentRequest.parse(address.uppercased())

        XCTAssertEqual(request.address, address)
    }

    func test_normalizedAddress_keepsBase58AndMixedCaseUnchanged() {
        XCTAssertEqual(BDKWalletService.normalizedAddress("3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy"), "3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy")
        XCTAssertEqual(BDKWalletService.normalizedAddress("tb1QW508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx"), "tb1QW508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx")
    }

    // MARK: - BIP21 URIs

    func test_parse_upperCaseURI_fromQRCode_isAccepted() throws {
        let address = try segwitAddress()

        let request = try PaymentRequest.parse("BITCOIN:\(address.uppercased())")

        XCTAssertEqual(request, PaymentRequest(address: address))
    }

    func test_parse_uriWithAmountLabelAndMessage_keepsThemAll() throws {
        let address = try segwitAddress()

        let request = try PaymentRequest.parse("bitcoin:\(address)?amount=0.00123456&label=Luke%20Jr&message=Donation%20for%20project%20xyz")

        XCTAssertEqual(request.address, address)
        XCTAssertEqual(request.amountSats, 123_456)
        XCTAssertEqual(request.label, "Luke Jr")
        XCTAssertEqual(request.message, "Donation for project xyz")
    }

    func test_parse_amount_isExactInSatoshis() throws {
        let address = try segwitAddress()

        XCTAssertEqual(try PaymentRequest.parse("bitcoin:\(address)?amount=0.29").amountSats, 29_000_000)
        XCTAssertEqual(try PaymentRequest.parse("bitcoin:\(address)?amount=20.3").amountSats, 2_030_000_000)
        XCTAssertEqual(try PaymentRequest.parse("bitcoin:\(address)?amount=0.00000001").amountSats, 1)
    }

    func test_parse_invalidAmount_isRejected() throws {
        let address = try segwitAddress()

        for amount in ["0,5", "1e-3", "-1", "0.000000001", "abc", "", "1.000.000"] {
            XCTAssertThrowsError(try PaymentRequest.parse("bitcoin:\(address)?amount=\(amount)"), amount) { error in
                XCTAssertEqual(error as? PaymentRequest.ParseError, .invalidAmount)
            }
        }
        XCTAssertThrowsError(try PaymentRequest.parse("bitcoin:\(address)?amount=1&amount=2")) { error in
            XCTAssertEqual(error as? PaymentRequest.ParseError, .invalidAmount)
        }
    }

    func test_parse_unknownRequiredParameter_isRejected() throws {
        let address = try segwitAddress()

        XCTAssertThrowsError(try PaymentRequest.parse("bitcoin:\(address)?amount=1&req-somethingyoudontunderstand=50")) { error in
            XCTAssertEqual(error as? PaymentRequest.ParseError, .unsupportedRequirement("req-somethingyoudontunderstand"))
        }
    }

    func test_parse_unknownOptionalParameter_isIgnored() throws {
        let address = try segwitAddress()

        let request = try PaymentRequest.parse("bitcoin:\(address)?somethingyoudontunderstand=50&lightning=lnbc1&amount=0.5")

        XCTAssertEqual(request, PaymentRequest(address: address, amountSats: 50_000_000))
    }
}
