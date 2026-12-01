import Foundation

/// Builds the App Store link that opens the "Write a Review" page of this app.
///
/// The system review prompt (`requestReview`) is rate-limited and often shows
/// nothing, so an explicit "Rate the App" action opens this page instead.
enum AppStoreReviewLink {

    /// Info.plist key holding the numeric App Store ID (`APP_STORE_ID` build setting).
    static let infoPlistKey = "AppStoreID"

    /// The review page of this build's App Store ID, or `nil` when none is configured.
    static var configuredURL: URL? {
        url(appStoreID: Bundle.main.infoDictionary?[infoPlistKey] as? String)
    }

    /// `https://apps.apple.com/app/id<appStoreID>?action=write-review`, or `nil` when
    /// `appStoreID` is missing, empty or not a number.
    static func url(appStoreID: String?) -> URL? {
        guard let appStoreID = appStoreID?.trimmingCharacters(in: .whitespacesAndNewlines),
              !appStoreID.isEmpty,
              appStoreID.allSatisfy(\.isASCIIDigit) else {
            return nil
        }
        return URL(string: "https://apps.apple.com/app/id\(appStoreID)?action=write-review")
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        isASCII && isNumber
    }
}
