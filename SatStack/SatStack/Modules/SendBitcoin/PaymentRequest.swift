import Foundation

// MARK: - PaymentRequest

/// A recipient read from a scanned QR code or the pasteboard: a bare address, or a
/// BIP21 `bitcoin:` URI with an optional amount, label and message.
struct PaymentRequest: Equatable {

    /// The recipient address, normalised with `BDKWalletService.normalizedAddress(_:)`.
    let address: String

    /// The requested amount in satoshis, from the BIP21 `amount` parameter (in BTC).
    var amountSats: UInt64? = nil

    /// The BIP21 `label` parameter: who is being paid.
    var label: String? = nil

    /// The BIP21 `message` parameter: what the payment is for.
    var message: String? = nil

    // MARK: - ParseError

    /// Why a BIP21 URI cannot be used.
    enum ParseError: LocalizedError, Equatable {

        /// The URI names a `req-` parameter this app does not understand. BIP21 requires
        /// such a URI to be rejected rather than paid without the requirement.
        case unsupportedRequirement(String)

        /// The `amount` parameter is not a BTC amount with up to 8 decimals and a `.`
        /// separator, or appears more than once.
        case invalidAmount

        var errorDescription: String? {
            switch self {
            case .unsupportedRequirement(let parameter):
                return String(localized: "This payment request requires “\(parameter)”, which SatStack does not support, so it was not used.")
            case .invalidAmount:
                return String(localized: "The amount in this payment request is not valid, so it was not used.")
            }
        }
    }

    // MARK: - Parsing

    /// The URI scheme of a BIP21 payment request, matched case-insensitively.
    static let scheme = "bitcoin:"

    /// Parses `text` as a BIP21 URI when it starts with `bitcoin:` (in any case, as QR
    /// codes often use upper case), otherwise as a bare address.
    ///
    /// Unknown optional parameters (e.g. `lightning`, `pj`) are ignored.
    /// - Throws: `ParseError` when the URI must not be used.
    static func parse(_ text: String) throws -> PaymentRequest {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix(scheme) else {
            return PaymentRequest(address: BDKWalletService.normalizedAddress(trimmed))
        }

        let body = trimmed.dropFirst(scheme.count)
        let parts = body.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let rawAddress = String(parts[0])
        var request = PaymentRequest(
            address: BDKWalletService.normalizedAddress(rawAddress.removingPercentEncoding ?? rawAddress)
        )

        let query = parts.count > 1 ? parts[1] : ""
        var hasAmount = false
        for parameter in query.split(separator: "&") {
            let pair = parameter.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(pair[0]).lowercased()
            let rawValue = pair.count > 1 ? String(pair[1]) : ""
            let value = rawValue.removingPercentEncoding ?? rawValue

            switch name {
            case "amount":
                guard !hasAmount, let sats = parseAmount(value) else { throw ParseError.invalidAmount }
                hasAmount = true
                request.amountSats = sats
            case "label":
                request.label = value.isEmpty ? nil : value
            case "message":
                request.message = value.isEmpty ? nil : value
            default:
                if name.hasPrefix("req-") {
                    throw ParseError.unsupportedRequirement(name)
                }
            }
        }
        return request
    }

    /// Parses a BIP21 amount: decimal BTC with `.` as the only separator and at most
    /// 8 decimals (`"0.001"` → `100_000` sats). Grouping, `,` and exponents are rejected.
    static func parseAmount(_ text: String) -> UInt64? {
        guard !text.isEmpty, text.allSatisfy({ $0 == "." || ("0"..."9").contains($0) }) else { return nil }
        return BitcoinAmount.parseBitcoin(text, locale: Locale(identifier: "en_US_POSIX"))
    }
}
