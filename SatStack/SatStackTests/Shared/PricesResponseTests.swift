import XCTest
@testable import SatStack

/// Covers how prices that are not real (signet returns `-1`, or a value that is zero,
/// negative or not finite) are treated as unavailable instead of being shown.
final class PricesResponseTests: XCTestCase {

    // MARK: - Fixtures

    private static let validPrices = PricesResponse(
        time: 1_764_585_120, usd: 100_000, eur: 90_000, gbp: 80_000, cad: 140_000, chf: 85_000, aud: 150_000, jpy: 15_000_000
    )

    /// What `GET /v1/prices` returns on signet.
    private static let signetJSON = Data("""
    {"time":1764585120,"USD":-1,"EUR":-1,"GBP":-1,"CAD":-1,"CHF":-1,"AUD":-1,"JPY":-1}
    """.utf8)

    private static func prices(usd: Double = 100_000, jpy: Double = 15_000_000) -> PricesResponse {
        PricesResponse(time: 0, usd: usd, eur: 90_000, gbp: 80_000, cad: 140_000, chf: 85_000, aud: 150_000, jpy: jpy)
    }

    // MARK: - isValidPrice

    func test_isValidPrice_acceptsOnlyFinitePositiveValues() {
        XCTAssertTrue(PricesResponse.isValidPrice(98_000))
        XCTAssertTrue(PricesResponse.isValidPrice(0.01))

        for invalid in [-1, 0, -0.0, .nan, .infinity, -.infinity] as [Double] {
            XCTAssertFalse(PricesResponse.isValidPrice(invalid), "\(invalid)")
        }
    }

    // MARK: - price(for:)

    func test_price_returnsAValidPrice() {
        XCTAssertEqual(Self.validPrices.price(for: "USD"), 100_000)
        XCTAssertEqual(Self.validPrices.price(for: "JPY"), 15_000_000)
    }

    func test_price_isNilForAnInvalidPrice() {
        for invalid in [-1, 0, .nan, .infinity] as [Double] {
            XCTAssertNil(Self.prices(usd: invalid).price(for: "USD"), "\(invalid)")
        }
    }

    func test_price_isCheckedPerCurrency() {
        let prices = Self.prices(jpy: -1)

        XCTAssertNil(prices.price(for: "JPY"))
        XCTAssertEqual(prices.price(for: "USD"), 100_000)
        XCTAssertEqual(FiatCurrency.eur.price(from: prices), 90_000)
        XCTAssertNil(FiatCurrency.jpy.price(from: prices))
    }

    // MARK: - Signet response

    func test_signetResponse_decodesWithoutAnyValidPrice() throws {
        let prices = try JSONDecoder().decode(PricesResponse.self, from: Self.signetJSON)

        XCTAssertFalse(prices.hasValidPrice)
        for currency in FiatCurrency.allCases {
            XCTAssertNil(currency.price(from: prices), currency.rawValue)
        }
    }

    func test_hasValidPrice_isTrueWhenAnyCurrencyHasOne() {
        XCTAssertTrue(Self.validPrices.hasValidPrice)
        XCTAssertTrue(PricesResponse(time: 0, usd: -1, eur: -1, gbp: -1, cad: -1, chf: -1, aud: -1, jpy: 15_000_000).hasValidPrice)
        XCTAssertFalse(PricesResponse(time: 0, usd: -1, eur: 0, gbp: .nan, cad: .infinity, chf: -1, aud: -1, jpy: -1).hasValidPrice)
    }

    // MARK: - Balance in fiat

    func test_formattedValue_convertsSatsWithAValidPrice() {
        let value = FiatCurrency.usd.formattedValue(
            ofSats: 50_000_000,
            prices: Self.validPrices,
            locale: Locale(identifier: "en_US")
        )

        XCTAssertEqual(value, "$50,000")
    }

    func test_formattedValue_isNilWithoutAValidPrice() {
        let prices = Self.prices(usd: -1)

        XCTAssertNil(FiatCurrency.usd.formattedValue(ofSats: 50_000_000, prices: prices, locale: Locale(identifier: "pt_BR")))
        XCTAssertNil(FiatCurrency.usd.formattedValue(ofSats: 0, prices: prices))
    }

    // MARK: - Home card

    func test_homeFiatPrice_followsThePreferredCurrency() {
        let state = HomeUiState(bitcoinPrice: Self.validPrices, preferredFiatCurrency: .gbp)

        XCTAssertEqual(state.fiatPrice, 80_000)
    }

    func test_homeFiatPrice_isNilWithoutAValidPrice() {
        XCTAssertNil(HomeUiState(bitcoinPrice: nil, preferredFiatCurrency: .usd).fiatPrice)
        XCTAssertNil(HomeUiState(bitcoinPrice: Self.prices(usd: -1), preferredFiatCurrency: .usd).fiatPrice,
                     "The card shows its placeholder instead of \"-US$ 1\"")
    }
}
