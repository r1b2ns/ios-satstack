import XCTest
@testable import SatStack

/// Covers the post-creation seed phrase quiz.
final class SeedPhraseVerificationTests: XCTestCase {

    private let words = [
        "abandon", "ability", "able", "about",
        "above", "absent", "absorb", "abstract",
        "absurd", "abuse", "access", "accident"
    ]

    /// Deterministic SplitMix64 generator so position picks are reproducible.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: - Positions

    func test_randomPositions_areThreeDistinctSortedIndices() {
        for seed in UInt64(1)...50 {
            var generator = SeededGenerator(state: seed)
            let verification = SeedPhraseVerification(words: words, using: &generator)

            XCTAssertEqual(verification.positions.count, 3)
            XCTAssertEqual(Set(verification.positions).count, 3)
            XCTAssertEqual(verification.positions, verification.positions.sorted())
            XCTAssertTrue(verification.positions.allSatisfy { words.indices.contains($0) })
        }
    }

    func test_randomPositions_vary() {
        var picks = Set<[Int]>()
        for seed in UInt64(1)...20 {
            var generator = SeededGenerator(state: seed)
            picks.insert(SeedPhraseVerification(words: words, using: &generator).positions)
        }
        XCTAssertGreaterThan(picks.count, 1)
    }

    func test_explicitPositions_dropOutOfRangeAndDuplicates() {
        let verification = SeedPhraseVerification(words: words, positions: [11, 0, 0, 12, -1])
        XCTAssertEqual(verification.positions, [0, 11])
    }

    // MARK: - Answers

    func test_correctAnswers_verify() {
        let verification = SeedPhraseVerification(words: words, positions: [0, 4, 11])
        XCTAssertTrue(verification.isVerified(by: ["abandon", "above", "accident"]))
    }

    func test_answers_ignoreCaseAndWhitespace() {
        let verification = SeedPhraseVerification(words: words, positions: [0, 4, 11])
        XCTAssertTrue(verification.isVerified(by: [" Abandon", "ABOVE ", "accident\n"]))
    }

    func test_wrongOrMissingAnswers_reportTheirPositions() {
        let verification = SeedPhraseVerification(words: words, positions: [0, 4, 11])

        XCTAssertEqual(verification.incorrectPositions(in: ["abandon", "absent", "accident"]), [4])
        XCTAssertEqual(verification.incorrectPositions(in: ["abandon"]), [4, 11])
        XCTAssertFalse(verification.isVerified(by: ["abandon", "absent", "accident"]))
    }

    func test_answersInWrongOrder_doNotVerify() {
        let verification = SeedPhraseVerification(words: words, positions: [0, 4, 11])
        XCTAssertFalse(verification.isVerified(by: ["accident", "above", "abandon"]))
    }

    func test_noQuestions_neverVerifies() {
        let verification = SeedPhraseVerification(words: [], positions: [])
        XCTAssertFalse(verification.isVerified(by: []))
    }
}
