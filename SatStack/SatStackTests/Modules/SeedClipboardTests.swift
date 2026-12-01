import XCTest
@testable import SatStack

/// Covers clearing a pasted seed phrase from the pasteboard.
final class SeedClipboardTests: XCTestCase {

    /// In-memory pasteboard.
    private final class FakePasteboard: SeedPasteboard {
        var string: String?
        private(set) var changeCount = 0
        private(set) var clearCount = 0

        init(string: String?) { self.string = string }

        func clearContents() {
            string = nil
            changeCount += 1
            clearCount += 1
        }
    }

    /// Pasteboard whose contents change between our change-count snapshot and our read.
    private final class RacingPasteboard: SeedPasteboard {
        private var contents: String
        private(set) var changeCount = 0
        private(set) var clearCount = 0

        init(string: String) { contents = string }

        var string: String? {
            // Another app copies the same text again right as we read it.
            changeCount += 1
            return contents
        }

        func clearContents() { clearCount += 1 }
    }

    private let seed = "abandon ability able about above absent absorb abstract absurd abuse access accident"

    func test_pastedSeedPhrase_isReturnedAndCleared() {
        let pasteboard = FakePasteboard(string: seed)

        XCTAssertEqual(SeedClipboard.paste(from: pasteboard), seed)
        XCTAssertEqual(pasteboard.clearCount, 1)
        XCTAssertNil(pasteboard.string)
    }

    func test_pastedXpub_staysOnThePasteboard() {
        let xpub = "vpub5SLqN2bLY4WeZF3kL4VqiWF1itbf3A6oRrq9aPf16AZMVWYCuN9TxpAZwCzVgW94TNzZPNc9XAHD4As6pdnExBtCDGYRmNJrcJ4eV9hNqcv"
        let pasteboard = FakePasteboard(string: xpub)

        XCTAssertEqual(SeedClipboard.paste(from: pasteboard), xpub)
        XCTAssertEqual(pasteboard.clearCount, 0)
    }

    func test_pastedAddress_staysOnThePasteboard() {
        let pasteboard = FakePasteboard(string: "tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx")

        _ = SeedClipboard.paste(from: pasteboard)

        XCTAssertEqual(pasteboard.clearCount, 0)
    }

    func test_pasteboardChangedWhileReading_isNotCleared() {
        let pasteboard = RacingPasteboard(string: seed)

        XCTAssertEqual(SeedClipboard.paste(from: pasteboard), seed)
        XCTAssertEqual(pasteboard.clearCount, 0)
    }

    func test_emptyPasteboard_returnsNil() {
        let pasteboard = FakePasteboard(string: nil)

        XCTAssertNil(SeedClipboard.paste(from: pasteboard))
        XCTAssertEqual(pasteboard.clearCount, 0)
    }

    func test_isSeedPhraseInput_matchesImportDetection() {
        XCTAssertTrue(WalletsViewModel.isSeedPhraseInput(seed))
        XCTAssertTrue(WalletsViewModel.isSeedPhraseInput("  \(seed)\n"))
        XCTAssertFalse(WalletsViewModel.isSeedPhraseInput("xpub6CUGRUonZSQ4TWtTMmzXdrXDtyPWKiK"))
        XCTAssertFalse(WalletsViewModel.isSeedPhraseInput("bc1qar0srrr7xfkvy5l643lydnw9re59gtzzwf5mdq"))
        XCTAssertFalse(WalletsViewModel.isSeedPhraseInput("3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy"))
        XCTAssertFalse(WalletsViewModel.isSeedPhraseInput("   "))
    }
}
