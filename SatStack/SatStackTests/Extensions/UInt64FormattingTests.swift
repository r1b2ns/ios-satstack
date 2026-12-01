import XCTest
@testable import SatStack

/// Covers the BIP-177 balance text ("2M ₿", "500K ₿", "1,234,567 ₿") shown when the
/// user picks the BIP-177 balance format.
final class UInt64FormattingTests: XCTestCase {

    func test_formattedBip177_wholeMillionsUseM() {
        XCTAssertEqual(UInt64(1_000_000).formattedBip177(), "1M")
        XCTAssertEqual(UInt64(2_000_000).formattedBip177(), "2M")
        XCTAssertEqual(UInt64(2_100_000_000_000_000).formattedBip177(), "2100000000M", "21 million BTC")
    }

    func test_formattedBip177_wholeThousandsUseK() {
        XCTAssertEqual(UInt64(1_000).formattedBip177(), "1K")
        XCTAssertEqual(UInt64(500_000).formattedBip177(), "500K")
        XCTAssertEqual(UInt64(1_500_000).formattedBip177(), "1500K", "Not a whole million, but whole thousands")
    }

    func test_formattedBip177_otherAmountsAreGroupedWithCommas() {
        XCTAssertEqual(UInt64(1_234_567).formattedBip177(), "1,234,567")
        XCTAssertEqual(UInt64(1_001).formattedBip177(), "1,001")
        XCTAssertEqual(UInt64(999).formattedBip177(), "999")
        XCTAssertEqual(UInt64(1).formattedBip177(), "1")
    }

    func test_formattedBip177_zeroIsPlain() {
        XCTAssertEqual(UInt64(0).formattedBip177(), "0")
    }
}
