import Foundation

// MARK: - SeedPhraseVerification

/// A short quiz that proves the user wrote the seed phrase down before a new wallet
/// becomes usable: a few randomly chosen words are asked back by position.
struct SeedPhraseVerification: Equatable {

    /// Number of words asked back.
    static let defaultQuestionCount = 3

    /// The seed phrase being verified, in order.
    let words: [String]

    /// Zero-based positions of the words asked back, in ascending order.
    let positions: [Int]

    /// Picks `questionCount` distinct random positions.
    init<Generator: RandomNumberGenerator>(
        words: [String],
        questionCount: Int = SeedPhraseVerification.defaultQuestionCount,
        using generator: inout Generator
    ) {
        self.words = words
        let count = min(max(questionCount, 0), words.count)
        self.positions = Array(words.indices.shuffled(using: &generator).prefix(count)).sorted()
    }

    /// Picks the positions with the system random number generator.
    init(words: [String], questionCount: Int = SeedPhraseVerification.defaultQuestionCount) {
        var generator = SystemRandomNumberGenerator()
        self.init(words: words, questionCount: questionCount, using: &generator)
    }

    /// Asks back exactly the given positions (ignoring any that are out of range).
    init(words: [String], positions: [Int]) {
        self.words = words
        self.positions = Array(Set(positions.filter { words.indices.contains($0) })).sorted()
    }

    /// The positions in `positions` whose answer does not match the seed phrase.
    /// Answers are compared ignoring case and surrounding whitespace.
    /// - Parameter answers: One answer per entry of `positions`, in the same order.
    func incorrectPositions(in answers: [String]) -> [Int] {
        positions.enumerated().compactMap { offset, position in
            let answer = offset < answers.count ? answers[offset] : ""
            return Self.normalized(answer) == Self.normalized(words[position]) ? nil : position
        }
    }

    /// True when every asked word was entered correctly.
    func isVerified(by answers: [String]) -> Bool {
        !positions.isEmpty && incorrectPositions(in: answers).isEmpty
    }

    private static func normalized(_ word: String) -> String {
        word.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
