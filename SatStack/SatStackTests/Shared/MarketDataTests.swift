import XCTest
@testable import SatStack

/// Covers the market data shared by the app and the widgets: how block heights and
/// fiat prices are formatted in English and Brazilian Portuguese, and how the
/// mempool.space and Alternative.me responses decode, including edge values.
final class MarketDataTests: XCTestCase {

    // MARK: - Fixtures

    private static let enUS = Locale(identifier: "en_US")
    private static let ptBR = Locale(identifier: "pt_BR")

    /// The space NumberFormatter puts between a currency symbol and the amount in pt-BR.
    private static let nbsp = "\u{00A0}"

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    // MARK: - Block height

    func test_blockHeight_usesTheGroupingOfTheLanguage() {
        XCTAssertEqual(MarketDataFormatter.blockHeight(892_450, locale: Self.enUS), "892,450")
        XCTAssertEqual(MarketDataFormatter.blockHeight(892_450, locale: Self.ptBR), "892.450")
        XCTAssertEqual(MarketDataFormatter.blockHeight(1_050_000, locale: Self.ptBR), "1.050.000")
    }

    func test_blockHeight_smallValuesHaveNoSeparator() {
        XCTAssertEqual(MarketDataFormatter.blockHeight(0, locale: Self.enUS), "0")
        XCTAssertEqual(MarketDataFormatter.blockHeight(999, locale: Self.ptBR), "999")
    }

    // MARK: - Fiat price in English

    func test_fiatPrice_english() {
        XCTAssertEqual(MarketDataFormatter.fiatPrice(98_000, currencyCode: "USD", locale: Self.enUS), "$98,000")
        XCTAssertEqual(MarketDataFormatter.fiatPrice(90_000, currencyCode: "EUR", locale: Self.enUS), "€90,000")
        XCTAssertEqual(MarketDataFormatter.fiatPrice(14_700_000, currencyCode: "JPY", locale: Self.enUS), "¥14,700,000")
    }

    // MARK: - Fiat price in Brazilian Portuguese

    func test_fiatPrice_brazilianPortuguese() {
        XCTAssertEqual(MarketDataFormatter.fiatPrice(98_000, currencyCode: "USD", locale: Self.ptBR), "US$\(Self.nbsp)98.000")
        XCTAssertEqual(MarketDataFormatter.fiatPrice(90_000, currencyCode: "EUR", locale: Self.ptBR), "€\(Self.nbsp)90.000")
        XCTAssertEqual(MarketDataFormatter.fiatPrice(77_000, currencyCode: "GBP", locale: Self.ptBR), "£\(Self.nbsp)77.000")
        XCTAssertEqual(MarketDataFormatter.fiatPrice(14_700_000, currencyCode: "JPY", locale: Self.ptBR), "JP¥\(Self.nbsp)14.700.000")
    }

    // MARK: - Fiat price edge values

    func test_fiatPrice_roundsToWholeUnits() {
        XCTAssertEqual(MarketDataFormatter.fiatPrice(98_000.6, currencyCode: "USD", locale: Self.enUS), "$98,001")
        XCTAssertEqual(MarketDataFormatter.fiatPrice(0.4, currencyCode: "USD", locale: Self.enUS), "$0")
    }

    func test_fiatPrice_halfUnitsRoundToEven() {
        XCTAssertEqual(MarketDataFormatter.fiatPrice(98_000.5, currencyCode: "USD", locale: Self.enUS), "$98,000")
        XCTAssertEqual(MarketDataFormatter.fiatPrice(98_001.5, currencyCode: "USD", locale: Self.enUS), "$98,002")
    }

    func test_fiatPrice_zero() {
        XCTAssertEqual(MarketDataFormatter.fiatPrice(0, currencyCode: "USD", locale: Self.enUS), "$0")
    }

    /// The formatter shows any number as is: this is the "-US$ 1" a signet price became
    /// on the Home card, which is why callers check `PricesResponse.price(for:)` first.
    func test_fiatPrice_doesNotHideANegativeValue() {
        XCTAssertEqual(MarketDataFormatter.fiatPrice(-1, currencyCode: "USD", locale: Self.ptBR), "-US$\(Self.nbsp)1")
    }

    func test_fiatCurrency_formatsWithItsOwnCode() {
        XCTAssertEqual(FiatCurrency.eur.formattedPrice(90_000, locale: Self.enUS), "€90,000")
        XCTAssertEqual(FiatCurrency.usd.formattedPrice(98_000, locale: Self.ptBR), "US$\(Self.nbsp)98.000")
    }

    // MARK: - Prices decoding

    func test_prices_decodeUppercaseCurrencyKeys() throws {
        let prices = try decode(PricesResponse.self, """
        {"time":1714000000,"USD":63500,"EUR":58900.5,"GBP":50100,"CAD":86700,"CHF":57500,"AUD":97200,"JPY":9826500}
        """)

        XCTAssertEqual(prices.time, 1_714_000_000)
        XCTAssertEqual(prices.price(for: "USD"), 63_500)
        XCTAssertEqual(prices.price(for: "EUR"), 58_900.5)
        XCTAssertEqual(prices.price(for: "JPY"), 9_826_500)
    }

    func test_prices_missingCurrency_failsToDecode() {
        XCTAssertThrowsError(try decode(PricesResponse.self, """
        {"time":1714000000,"USD":63500,"EUR":58900,"GBP":50100,"CAD":86700,"CHF":57500,"AUD":97200}
        """))
    }

    func test_prices_encodeWithTheAPIKeys() throws {
        let prices = PricesResponse(time: 1, usd: 2, eur: 3, gbp: 4, cad: 5, chf: 6, aud: 7, jpy: 8)

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(prices)) as? [String: Any])

        XCTAssertEqual(Set(object.keys), ["time", "USD", "EUR", "GBP", "CAD", "CHF", "AUD", "JPY"])
        XCTAssertEqual(try JSONDecoder().decode(PricesResponse.self, from: JSONEncoder().encode(prices)), prices)
    }

    // MARK: - Fees decoding

    func test_fees_decode() throws {
        let fees = try decode(RecommendedFeesResponse.self, """
        {"fastestFee":21,"halfHourFee":18,"hourFee":15,"economyFee":12,"minimumFee":1}
        """)

        XCTAssertEqual(fees, RecommendedFeesResponse(fastestFee: 21, halfHourFee: 18, hourFee: 15, economyFee: 12, minimumFee: 1))
    }

    func test_fees_fractionalRate_failsToDecode() {
        XCTAssertThrowsError(try decode(RecommendedFeesResponse.self, """
        {"fastestFee":2.5,"halfHourFee":2,"hourFee":1,"economyFee":1,"minimumFee":1}
        """), "Fee rates are whole sat/vB values")
    }

    // MARK: - Difficulty adjustment decoding

    func test_difficulty_decodesFractionalValuesAndTheBlockHeight() throws {
        let difficulty = try decode(DifficultyAdjustmentResponse.self, """
        {"progressPercent":71.25,"difficultyChange":-1.5,"estimatedRetargetDate":1764585120000,
         "remainingBlocks":580,"remainingTime":348000,"previousRetarget":2.31,"previousTime":1763380000,
         "nextRetargetHeight":927360,"timeAvg":600000,"timeOffset":0,"expectedBlocks":1436.14}
        """)

        XCTAssertEqual(difficulty.expectedBlocks, 1_436.14, accuracy: 0.001)
        XCTAssertEqual(difficulty.difficultyChange, -1.5, accuracy: 0.001)
        XCTAssertEqual(difficulty.currentBlockHeight, 926_780)
    }

    func test_difficulty_atARetargetHeight_hasNoBlocksRemaining() throws {
        let difficulty = try decode(DifficultyAdjustmentResponse.self, """
        {"progressPercent":100,"difficultyChange":0,"estimatedRetargetDate":0,"remainingBlocks":0,
         "remainingTime":0,"previousRetarget":0,"previousTime":0,"nextRetargetHeight":927360,
         "timeAvg":0,"timeOffset":0,"expectedBlocks":2016}
        """)

        XCTAssertEqual(difficulty.currentBlockHeight, 927_360)
    }

    // MARK: - Fear and Greed decoding

    func test_fearAndGreed_decodesTheLatestEntry() throws {
        let response = try decode(FearAndGreedIndexResponse.self, """
        {"name":"Fear and Greed Index","data":[
          {"value":"25","value_classification":"Extreme Fear","timestamp":"1764547200","time_until_update":"38000"},
          {"value":"30","value_classification":"Fear","timestamp":"1764460800"}
        ],"metadata":{"error":null}}
        """)

        XCTAssertEqual(response.data.count, 2)
        XCTAssertEqual(response.data.first?.score, 25)
        XCTAssertEqual(response.data.first?.classification, .extremeFear)
        XCTAssertEqual(response.data.first?.timeUntilUpdate, "38000")
        XCTAssertNil(response.data.last?.timeUntilUpdate, "Only the latest entry has time_until_update")
        XCTAssertNil(response.metadata.error)
    }

    func test_fearAndGreed_decodesAnAPIError() throws {
        let response = try decode(FearAndGreedIndexResponse.self, """
        {"name":"Fear and Greed Index","data":[],"metadata":{"error":"Rate limited"}}
        """)

        XCTAssertTrue(response.data.isEmpty)
        XCTAssertEqual(response.metadata.error, "Rate limited")
    }

    func test_fearAndGreed_scoreEdgeValues() {
        XCTAssertEqual(Self.entry(value: "0").score, 0)
        XCTAssertEqual(Self.entry(value: "100").score, 100)
        XCTAssertNil(Self.entry(value: "").score)
        XCTAssertNil(Self.entry(value: "72.5").score)
    }

    func test_fearAndGreedEntry_roundTripsTheAPIKeys() throws {
        let entry = FearAndGreedEntry(value: "72", valueClassification: "Greed", timestamp: "1764585120", timeUntilUpdate: "3600")

        let data = try JSONEncoder().encode(entry)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(object["value_classification"] as? String, "Greed")
        XCTAssertEqual(object["time_until_update"] as? String, "3600")
        XCTAssertEqual(try JSONDecoder().decode(FearAndGreedEntry.self, from: data), entry)
    }

    private static func entry(value: String) -> FearAndGreedEntry {
        FearAndGreedEntry(value: value, valueClassification: "Neutral", timestamp: "0", timeUntilUpdate: nil)
    }
}
