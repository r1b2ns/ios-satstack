import XCTest
@testable import SatStack

/// Covers the halving math shared by the in-app card and the home screen widget:
/// blocks remaining, next halving height, estimated date, epoch progress and the
/// countdown shown on both, with its English and Brazilian Portuguese texts.
final class HalvingInfoTests: XCTestCase {

    private static let now = Date(timeIntervalSince1970: 1_764_585_120)

    // MARK: - Around a halving height

    func test_atAHalvingHeight_startsANewEpoch() {
        let info = HalvingInfo(currentBlockHeight: 840_000, averageBlockTime: 600, now: Self.now)

        XCTAssertEqual(info.currentBlockHeight, 840_000)
        XCTAssertEqual(info.nextHalvingHeight, 1_050_000)
        XCTAssertEqual(info.blocksUntil, 210_000)
        XCTAssertEqual(info.epochProgress, 0)
    }

    func test_justBeforeAHalvingHeight_hasOneBlockLeft() {
        let info = HalvingInfo(currentBlockHeight: 839_999, averageBlockTime: 600, now: Self.now)

        XCTAssertEqual(info.nextHalvingHeight, 840_000)
        XCTAssertEqual(info.blocksUntil, 1)
        XCTAssertEqual(info.epochProgress, 209_999.0 / 210_000.0, accuracy: 1e-12)
        XCTAssertLessThan(info.epochProgress, 1)
    }

    func test_justAfterAHalvingHeight_targetsTheFollowingHalving() {
        let info = HalvingInfo(currentBlockHeight: 840_001, averageBlockTime: 600, now: Self.now)

        XCTAssertEqual(info.nextHalvingHeight, 1_050_000)
        XCTAssertEqual(info.blocksUntil, 209_999)
        XCTAssertEqual(info.epochProgress, 1.0 / 210_000.0, accuracy: 1e-12)
    }

    // MARK: - Progress

    func test_progress_isTheFractionOfTheEpochMined() {
        let info = HalvingInfo(currentBlockHeight: 945_000, averageBlockTime: 600, now: Self.now)

        XCTAssertEqual(info.epochProgress, 0.5, accuracy: 1e-12)
        XCTAssertEqual(info.blocksUntil, 105_000)
    }

    // MARK: - Estimated date

    func test_estimatedDate_usesTheAverageBlockTime() {
        let info = HalvingInfo(currentBlockHeight: 1_049_900, averageBlockTime: 540, now: Self.now)

        XCTAssertEqual(info.blocksUntil, 100)
        XCTAssertEqual(info.estimatedDate, Self.now.addingTimeInterval(100 * 540))
    }

    func test_estimatedDate_withoutAnAverage_assumesTenMinuteBlocks() {
        let info = HalvingInfo(currentBlockHeight: 1_049_900, averageBlockTime: 0, now: Self.now)

        XCTAssertEqual(info.estimatedDate, Self.now.addingTimeInterval(100 * 600))
    }

    func test_fromDifficultyAdjustment_derivesTheHeightAndTheBlockTime() {
        let difficulty = DifficultyAdjustmentResponse(
            progressPercent: 50,
            difficultyChange: 1.5,
            estimatedRetargetDate: 0,
            remainingBlocks: 1_000,
            remainingTime: 600_000,
            previousRetarget: -0.5,
            previousTime: 0,
            nextRetargetHeight: 840_999,
            timeAvg: 570_000,
            timeOffset: 0,
            expectedBlocks: 1_008
        )

        let info = HalvingInfo(difficulty: difficulty, now: Self.now)

        XCTAssertEqual(info.currentBlockHeight, 839_999)
        XCTAssertEqual(info.blocksUntil, 1)
        XCTAssertEqual(info.estimatedDate, Self.now.addingTimeInterval(570))
    }

    // MARK: - Storage

    func test_codable_roundTrips() throws {
        let info = HalvingInfo(currentBlockHeight: 900_123, averageBlockTime: 600, now: Self.now)

        let decoded = try JSONDecoder().decode(HalvingInfo.self, from: JSONEncoder().encode(info))

        XCTAssertEqual(decoded, info)
    }

    // MARK: - Countdown

    func test_countdown() {
        XCTAssertEqual(HalvingCountdown(until: Self.now.addingTimeInterval(-60), now: Self.now), .imminent)
        XCTAssertEqual(HalvingCountdown(until: Self.now, now: Self.now), .imminent)
        XCTAssertEqual(HalvingCountdown(until: Self.now.addingTimeInterval(12 * 3_600), now: Self.now), .lessThanADay)
        XCTAssertEqual(HalvingCountdown(until: Self.now.addingTimeInterval(3.5 * 86_400), now: Self.now), .days(3))
    }

    func test_countdownLabel_usesThePluralFormOfDays() {
        XCTAssertEqual(Self.label(.days(1), in: "en"), "~1 day")
        XCTAssertEqual(Self.label(.days(120), in: "en"), "~120 days")
        XCTAssertEqual(Self.label(.days(1), in: "pt-BR"), "~1 dia")
        XCTAssertEqual(Self.label(.days(120), in: "pt-BR"), "~120 dias")
    }

    func test_countdownLabel_translatesTheFixedTexts() {
        XCTAssertEqual(Self.label(.imminent, in: "en"), "Imminent!")
        XCTAssertEqual(Self.label(.lessThanADay, in: "en"), "< 1 day")
        XCTAssertEqual(Self.label(.imminent, in: "pt-BR"), "Iminente!")
        XCTAssertEqual(Self.label(.lessThanADay, in: "pt-BR"), "< 1 dia")
    }

    /// Resolves the countdown text in a given language from the app's String Catalog.
    private static func label(_ countdown: HalvingCountdown, in localeIdentifier: String) -> String {
        var resource = countdown.labelResource
        resource.locale = Locale(identifier: localeIdentifier)
        return String(localized: resource)
    }

    // MARK: - Formatting

    func test_blockHeight_isGrouped() {
        XCTAssertEqual(MarketDataFormatter.blockHeight(892_450, locale: Locale(identifier: "en_US")), "892,450")
    }

    func test_fiatPrice_hasNoFractionDigits() {
        let text = MarketDataFormatter.fiatPrice(98_123.75, currencyCode: "USD", locale: Locale(identifier: "en_US"))

        XCTAssertEqual(text, "$98,124")
    }
}
