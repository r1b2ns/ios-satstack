import Foundation

// MARK: - BitcoinAmount

/// Exact conversions between bitcoin (BTC) amounts and satoshis.
///
/// Satoshis (`UInt64`) are the unit amounts should travel in. BTC values only exist
/// at the edges — user input and legacy `Double` fields — and must never be converted
/// with `UInt64(btc * 100_000_000)`: most decimal BTC values have no exact binary
/// representation, so the truncation drops a satoshi (`0.29 * 100_000_000` is
/// `28_999_999.999…`, and `58 / 1e8 * 1e8` is `57.999…`).
enum BitcoinAmount {

    /// Number of satoshis in one bitcoin.
    static let satsPerBitcoin: UInt64 = 100_000_000

    /// Maximum number of fractional digits in a BTC amount (1 sat = 0.00000001 BTC).
    static let maxFractionDigits = 8

    /// The 21 million BTC supply cap, in satoshis. No valid amount is larger.
    static let maxSupplySats: UInt64 = 21_000_000 * satsPerBitcoin

    // MARK: - Double conversions

    /// Converts a BTC `Double` (a persisted balance, an API value) to satoshis,
    /// rounding to the nearest satoshi instead of truncating.
    ///
    /// Negative, NaN and infinite values return `0`; values above the supply cap are clamped.
    static func sats(fromBitcoin bitcoin: Double) -> UInt64 {
        guard bitcoin.isFinite, bitcoin > 0 else { return 0 }
        let sats = (bitcoin * Double(satsPerBitcoin)).rounded()
        return UInt64(min(sats, Double(maxSupplySats)))
    }

    /// Converts satoshis to a BTC `Double`. Only for display or legacy `Double` fields.
    static func bitcoin(fromSats sats: UInt64) -> Double {
        Double(sats) / Double(satsPerBitcoin)
    }

    /// Formats satoshis as a BTC amount without trailing zeros (`100_000` → `"0.001"`,
    /// `100_000_000` → `"1"`), which `parseBitcoin` reads back exactly.
    ///
    /// - Parameter decimalSeparator: Separator between whole bitcoins and the fraction.
    static func bitcoinString(fromSats sats: UInt64, decimalSeparator: String = ".") -> String {
        let whole = sats / satsPerBitcoin
        let fraction = sats % satsPerBitcoin
        guard fraction > 0 else { return String(whole) }

        var digits = String(fraction)
        digits = String(repeating: "0", count: maxFractionDigits - digits.count) + digits
        while digits.hasSuffix("0") {
            digits.removeLast()
        }
        return "\(whole)\(decimalSeparator)\(digits)"
    }

    // MARK: - User input

    /// Parses a whole number of satoshis typed by the user (`"58"` → `58`).
    ///
    /// Only decimal digits are accepted — no sign, grouping or decimal separator — so an
    /// ambiguous value such as `"1.000"` is rejected instead of guessed. Returns `nil` for
    /// empty input and for amounts above the supply cap.
    static func parseSats(_ text: String) -> UInt64? {
        parseDigits(text.trimmingCharacters(in: .whitespacesAndNewlines), limit: maxSupplySats)
    }

    /// Parses a BTC amount typed by the user (`"0.29"` → `29_000_000` sats) without going
    /// through floating point.
    ///
    /// - Accepts a single decimal separator: the locale's own (`,` in pt-BR) or `.` / `,`.
    ///   Grouping separators are never accepted, so the separator is never ambiguous.
    /// - Accepts at most 8 fractional digits; a value finer than one satoshi is rejected
    ///   rather than silently truncated.
    /// - Returns `nil` for empty, malformed or negative input and above the supply cap.
    static func parseBitcoin(_ text: String, locale: Locale = .current) -> UInt64? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        var separators: Set<Character> = [".", ","]
        if let localeSeparator = locale.decimalSeparator, localeSeparator.count == 1,
           let character = localeSeparator.first {
            separators.insert(character)
        }

        var integerPart = ""
        var fractionPart = ""
        var hasSeparator = false
        for character in trimmed {
            if separators.contains(character) {
                guard !hasSeparator else { return nil }
                hasSeparator = true
            } else if hasSeparator {
                fractionPart.append(character)
            } else {
                integerPart.append(character)
            }
        }

        guard !integerPart.isEmpty || !fractionPart.isEmpty,
              fractionPart.count <= maxFractionDigits else { return nil }

        let maxWholeBitcoin = maxSupplySats / satsPerBitcoin
        guard let whole = integerPart.isEmpty ? 0 : parseDigits(integerPart, limit: maxWholeBitcoin) else {
            return nil
        }

        let paddedFraction = fractionPart.padding(toLength: maxFractionDigits, withPad: "0", startingAt: 0)
        guard let fraction = parseDigits(paddedFraction, limit: satsPerBitcoin - 1) else { return nil }

        let total = whole * satsPerBitcoin + fraction
        return total <= maxSupplySats ? total : nil
    }

    // MARK: - Private

    /// Parses a non-empty string made only of decimal digits (any script) into an
    /// integer no greater than `limit`.
    private static func parseDigits(_ text: String, limit: UInt64) -> UInt64? {
        guard !text.isEmpty else { return nil }
        var value: UInt64 = 0
        for character in text {
            guard let digit = decimalDigitValue(of: character) else { return nil }
            // `limit` is far below `UInt64.max / 10`, so checking after each step
            // keeps the accumulator from ever overflowing.
            value = value * 10 + digit
            guard value <= limit else { return nil }
        }
        return value
    }

    /// The value of a single decimal digit character (`"7"`, `"٧"`, `"７"`), or `nil`.
    private static func decimalDigitValue(of character: Character) -> UInt64? {
        guard character.unicodeScalars.count == 1,
              let scalar = character.unicodeScalars.first,
              scalar.properties.numericType == .decimal,
              let value = scalar.properties.numericValue else { return nil }
        return UInt64(value)
    }
}
