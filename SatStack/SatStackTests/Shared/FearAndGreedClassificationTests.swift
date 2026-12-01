import XCTest
@testable import SatStack

/// Covers how the Fear and Greed classification sent by Alternative.me is shown:
/// known bands are translated, anything else is shown as the API sent it.
final class FearAndGreedClassificationTests: XCTestCase {

    func test_classification_matchesEveryKnownBand() {
        XCTAssertEqual(Self.entry("Extreme Fear").classification, .extremeFear)
        XCTAssertEqual(Self.entry("Fear").classification, .fear)
        XCTAssertEqual(Self.entry("Neutral").classification, .neutral)
        XCTAssertEqual(Self.entry("Greed").classification, .greed)
        XCTAssertEqual(Self.entry("Extreme Greed").classification, .extremeGreed)
    }

    func test_classification_isNilForAnUnknownValue() {
        XCTAssertNil(Self.entry("Euphoria").classification)
    }

    func test_displayClassification_keepsAnUnknownValueAsSent() {
        XCTAssertEqual(Self.entry("Euphoria").displayClassification, "Euphoria")
    }

    func test_displayName_isTranslatedToBrazilianPortuguese() {
        let expected: [FearAndGreedClassification: String] = [
            .extremeFear: "Medo Extremo",
            .fear: "Medo",
            .neutral: "Neutro",
            .greed: "Ganância",
            .extremeGreed: "Ganância Extrema"
        ]

        for classification in FearAndGreedClassification.allCases {
            XCTAssertEqual(Self.displayName(classification, in: "pt-BR"), expected[classification])
        }
    }

    func test_displayName_keepsTheEnglishWording() {
        for classification in FearAndGreedClassification.allCases {
            XCTAssertEqual(Self.displayName(classification, in: "en"), classification.rawValue)
        }
    }

    // MARK: - Helpers

    private static func entry(_ classification: String) -> FearAndGreedEntry {
        FearAndGreedEntry(value: "50", valueClassification: classification, timestamp: "0", timeUntilUpdate: nil)
    }

    /// Resolves the band name in a given language from the app's String Catalog.
    private static func displayName(_ classification: FearAndGreedClassification, in localeIdentifier: String) -> String {
        var resource = classification.displayName
        resource.locale = Locale(identifier: localeIdentifier)
        return String(localized: resource)
    }
}
