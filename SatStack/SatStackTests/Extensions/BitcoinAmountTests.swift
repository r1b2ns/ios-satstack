import XCTest
@testable import SatStack

/// Exact BTC ↔ sats conversion. The values below are the ones that used to lose a
/// satoshi when the app scaled a `Double` and truncated it.
final class BitcoinAmountTests: XCTestCase {

    private let enUS = Locale(identifier: "en_US")
    private let ptBR = Locale(identifier: "pt_BR")

    // MARK: - parseSats

    func test_parseSats_58_isExact() {
        XCTAssertEqual(BitcoinAmount.parseSats("58"), 58)
    }

    func test_parseSats_acceptsSurroundingWhitespace() {
        XCTAssertEqual(BitcoinAmount.parseSats(" 1000\n"), 1_000)
    }

    func test_parseSats_rejectsSeparatorsSignsAndLetters() {
        XCTAssertNil(BitcoinAmount.parseSats("1.000"))
        XCTAssertNil(BitcoinAmount.parseSats("1,000"))
        XCTAssertNil(BitcoinAmount.parseSats("1.5"))
        XCTAssertNil(BitcoinAmount.parseSats("-5"))
        XCTAssertNil(BitcoinAmount.parseSats("12a"))
        XCTAssertNil(BitcoinAmount.parseSats(""))
    }

    func test_parseSats_rejectsAmountAboveSupplyCap() {
        XCTAssertEqual(BitcoinAmount.parseSats("2100000000000000"), BitcoinAmount.maxSupplySats)
        XCTAssertNil(BitcoinAmount.parseSats("2100000000000001"))
        XCTAssertNil(BitcoinAmount.parseSats("99999999999999999999999"))
    }

    // MARK: - parseBitcoin

    func test_parseBitcoin_0_29_isExact() {
        XCTAssertEqual(BitcoinAmount.parseBitcoin("0.29", locale: enUS), 29_000_000)
    }

    func test_parseBitcoin_2_01_isExact() {
        XCTAssertEqual(BitcoinAmount.parseBitcoin("2.01", locale: enUS), 201_000_000)
    }

    func test_parseBitcoin_oneSatoshi() {
        XCTAssertEqual(BitcoinAmount.parseBitcoin("0.00000058", locale: enUS), 58)
        XCTAssertEqual(BitcoinAmount.parseBitcoin("0.00000001", locale: enUS), 1)
    }

    func test_parseBitcoin_acceptsLocaleDecimalSeparator() {
        XCTAssertEqual(BitcoinAmount.parseBitcoin("0,29", locale: ptBR), 29_000_000)
        XCTAssertEqual(BitcoinAmount.parseBitcoin("2,01", locale: ptBR), 201_000_000)
        // A dot is still read as the decimal separator — grouping is never accepted.
        XCTAssertEqual(BitcoinAmount.parseBitcoin("1.000", locale: ptBR), 100_000_000)
    }

    func test_parseBitcoin_acceptsMissingIntegerOrFractionPart() {
        XCTAssertEqual(BitcoinAmount.parseBitcoin(".5", locale: enUS), 50_000_000)
        XCTAssertEqual(BitcoinAmount.parseBitcoin("5.", locale: enUS), 500_000_000)
        XCTAssertEqual(BitcoinAmount.parseBitcoin("21", locale: enUS), 2_100_000_000)
    }

    func test_parseBitcoin_rejectsMoreThanEightDecimals() {
        XCTAssertNil(BitcoinAmount.parseBitcoin("0.000000001", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin("0.123456789", locale: enUS))
    }

    func test_parseBitcoin_rejectsMalformedInput() {
        XCTAssertNil(BitcoinAmount.parseBitcoin("", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin(".", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin("1.2.3", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin("1,000.5", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin("-0.1", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin("1e-3", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin("abc", locale: enUS))
    }

    func test_parseBitcoin_rejectsAmountAboveSupplyCap() {
        XCTAssertEqual(BitcoinAmount.parseBitcoin("21000000", locale: enUS), BitcoinAmount.maxSupplySats)
        XCTAssertNil(BitcoinAmount.parseBitcoin("21000000.00000001", locale: enUS))
        XCTAssertNil(BitcoinAmount.parseBitcoin("21000001", locale: enUS))
    }

    // MARK: - sats(fromBitcoin:)

    func test_satsFromBitcoin_roundsInsteadOfTruncating() {
        XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: 0.29), 29_000_000)
        XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: 2.01), 201_000_000)
        XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: 58.0 / 100_000_000.0), 58)
    }

    func test_satsFromBitcoin_roundTripsEverySatsValueStoredAsDouble() {
        let samples: [UInt64] = [1, 57, 58, 28_999_999, 29_000_000, 200_999_999, 201_000_000, BitcoinAmount.maxSupplySats]
        for sats in samples {
            XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: BitcoinAmount.bitcoin(fromSats: sats)), sats)
        }
    }

    func test_satsFromBitcoin_clampsInvalidValues() {
        XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: -0.5), 0)
        XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: .nan), 0)
        XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: .infinity), 0)
        XCTAssertEqual(BitcoinAmount.sats(fromBitcoin: 1e12), BitcoinAmount.maxSupplySats)
    }

    // MARK: - bitcoinString(fromSats:)

    func test_bitcoinString_dropsTrailingZeros() {
        XCTAssertEqual(BitcoinAmount.bitcoinString(fromSats: 100_000), "0.001")
        XCTAssertEqual(BitcoinAmount.bitcoinString(fromSats: 100_000_000), "1")
        XCTAssertEqual(BitcoinAmount.bitcoinString(fromSats: 1), "0.00000001")
        XCTAssertEqual(BitcoinAmount.bitcoinString(fromSats: 0), "0")
        XCTAssertEqual(BitcoinAmount.bitcoinString(fromSats: 2_030_000_000, decimalSeparator: ","), "20,3")
    }

    func test_bitcoinString_roundTripsThroughParseBitcoin() {
        let samples: [UInt64] = [1, 58, 29_000_000, 123_456_789, BitcoinAmount.maxSupplySats]
        for sats in samples {
            XCTAssertEqual(BitcoinAmount.parseBitcoin(BitcoinAmount.bitcoinString(fromSats: sats), locale: enUS), sats)
        }
    }
}
