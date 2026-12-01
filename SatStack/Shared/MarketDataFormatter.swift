import Foundation

/// Number formatting shared by the in-app cards and the home screen widgets.
enum MarketDataFormatter {

    /// A block height with grouping separators (e.g. "892,450").
    static func blockHeight(_ height: Int, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        return formatter.string(from: NSNumber(value: height)) ?? "\(height)"
    }

    /// A fiat amount in `currencyCode`, without fractional digits (e.g. "$98,000").
    static func fiatPrice(_ value: Double, currencyCode: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.locale = locale
        formatter.maximumFractionDigits = 0
        return formatter.string(from: NSNumber(value: value)) ?? "\(currencyCode) \(Int(value))"
    }
}
