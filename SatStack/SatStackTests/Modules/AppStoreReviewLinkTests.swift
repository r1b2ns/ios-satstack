import XCTest
@testable import SatStack

/// Covers the App Store "Write a Review" link opened by the "Rate the App" row.
final class AppStoreReviewLinkTests: XCTestCase {

    func test_url_opensTheWriteReviewPageOfTheApp() {
        let url = AppStoreReviewLink.url(appStoreID: "1234567890")

        XCTAssertEqual(url?.absoluteString, "https://apps.apple.com/app/id1234567890?action=write-review")
    }

    func test_url_ignoresSurroundingWhitespace() {
        let url = AppStoreReviewLink.url(appStoreID: " 1234567890\n")

        XCTAssertEqual(url?.absoluteString, "https://apps.apple.com/app/id1234567890?action=write-review")
    }

    func test_url_withoutAnID_isNil() {
        XCTAssertNil(AppStoreReviewLink.url(appStoreID: nil))
        XCTAssertNil(AppStoreReviewLink.url(appStoreID: ""))
        XCTAssertNil(AppStoreReviewLink.url(appStoreID: "   "))
    }

    func test_url_withAnInvalidID_isNil() {
        XCTAssertNil(AppStoreReviewLink.url(appStoreID: "id123"))
        XCTAssertNil(AppStoreReviewLink.url(appStoreID: "$(APP_STORE_ID)"))
        XCTAssertNil(AppStoreReviewLink.url(appStoreID: "١٢٣"), "Only ASCII digits form an App Store ID")
    }
}
