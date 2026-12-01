import XCTest
@testable import SatStack

/// Covers how an endpoint's connection status is told apart without color: the words
/// read by VoiceOver (and shown in the legend) and the symbol shown when
/// "Differentiate Without Color" is on.
final class ConnectionStatusTests: XCTestCase {

    private let allStatuses: [ConnectionStatus] = [.checking, .connected, .disconnected]

    func test_symbolName_isDistinctForEachStatus() {
        let symbols = Set(allStatuses.map(\.symbolName))

        XCTAssertEqual(symbols.count, allStatuses.count)
    }

    func test_label_keepsTheLegendWording() {
        XCTAssertEqual(Self.label(.checking, in: "en"), "Checking")
        XCTAssertEqual(Self.label(.connected, in: "en"), "Connected")
        XCTAssertEqual(Self.label(.disconnected, in: "en"), "Unreachable")
    }

    func test_label_isTranslatedToBrazilianPortuguese() {
        XCTAssertEqual(Self.label(.checking, in: "pt-BR"), "Verificando")
        XCTAssertEqual(Self.label(.connected, in: "pt-BR"), "Conectado")
        XCTAssertEqual(Self.label(.disconnected, in: "pt-BR"), "Inacessível")
    }

    // MARK: - Helpers

    /// Resolves the status text in a given language from the app's String Catalog.
    private static func label(_ status: ConnectionStatus, in localeIdentifier: String) -> String {
        var resource = status.label
        resource.locale = Locale(identifier: localeIdentifier)
        return String(localized: resource)
    }
}
