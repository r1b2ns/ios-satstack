import XCTest
@testable import SatStack

/// Covers the shortened transaction ID that VoiceOver reads instead of all 64
/// characters, and its label in English and Brazilian Portuguese.
final class TransactionIdFormatterTests: XCTestCase {

    private static let txId = "15e10745f15593a899cef391191bdd3d7c12412cc4696b7bcb669d0feadc8521"

    // MARK: - shortened

    func test_shortened_keepsTheFirstAndLastEightCharacters() {
        let short = TransactionIdFormatter.shortened(Self.txId)

        XCTAssertEqual(short, "15e10745…eadc8521")
        XCTAssertEqual(short.count, 17)
    }

    func test_shortened_withAnotherEdgeLength() {
        XCTAssertEqual(TransactionIdFormatter.shortened(Self.txId, edgeLength: 6), "15e107…dc8521")
    }

    func test_shortened_leavesAnIdThatIsNotLongerThanTheShortForm() {
        let seventeen = String(Self.txId.prefix(17))

        XCTAssertEqual(TransactionIdFormatter.shortened(seventeen), seventeen)
        XCTAssertEqual(TransactionIdFormatter.shortened("abc"), "abc")
        XCTAssertEqual(TransactionIdFormatter.shortened(""), "")
    }

    func test_shortened_shortensFromEighteenCharacters() {
        let eighteen = String(Self.txId.prefix(18))

        XCTAssertEqual(TransactionIdFormatter.shortened(eighteen), "15e10745…5593a899")
    }

    func test_shortened_withoutAnEdgeLeavesTheId() {
        XCTAssertEqual(TransactionIdFormatter.shortened(Self.txId, edgeLength: 0), Self.txId)
    }

    // MARK: - accessibilityLabel

    func test_accessibilityLabel_readsTheShortenedId() {
        XCTAssertEqual(Self.resolve(TransactionIdFormatter.accessibilityLabel(for: Self.txId), in: "en"), "Transaction ID 15e10745…eadc8521")
        XCTAssertEqual(Self.resolve(TransactionIdFormatter.fullIdLabel, in: "en"), "Transaction ID")
    }

    func test_accessibilityLabel_isTranslatedToBrazilianPortuguese() {
        XCTAssertEqual(Self.resolve(TransactionIdFormatter.accessibilityLabel(for: Self.txId), in: "pt-BR"), "ID da Transação 15e10745…eadc8521")
        XCTAssertEqual(Self.resolve(TransactionIdFormatter.fullIdLabel, in: "pt-BR"), "ID da Transação")
    }

    /// The Live Activity resolves the same keys from the widget extension's String Catalog.
    func test_widgetCatalog_hasTheBrazilianPortugueseLabels() throws {
        let pluginsURL = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let widgetBundle = try XCTUnwrap(Bundle(url: pluginsURL.appendingPathComponent("SatStackWidget.appex")))
        let portuguesePath = try XCTUnwrap(widgetBundle.path(forResource: "pt-BR", ofType: "lproj"))
        let portuguese = try XCTUnwrap(Bundle(path: portuguesePath))

        XCTAssertEqual(portuguese.localizedString(forKey: "Transaction ID %@", value: nil, table: nil), "ID da Transação %@")
        XCTAssertEqual(portuguese.localizedString(forKey: "Transaction ID", value: nil, table: nil), "ID da Transação")
    }

    // MARK: - Helpers

    /// Resolves `resource` in a given language from the app's String Catalog.
    private static func resolve(_ resource: LocalizedStringResource, in localeIdentifier: String) -> String {
        var resource = resource
        resource.locale = Locale(identifier: localeIdentifier)
        return String(localized: resource)
    }
}
