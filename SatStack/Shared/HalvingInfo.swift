import Foundation

// MARK: - Model

/// Next-halving data derived from the current block height.
///
/// Compiled in both the app and the widget extension, so the in-app card and the
/// home screen widget compute it the same way. Saved to the App Group as is.
struct HalvingInfo: Codable, Equatable {

    /// Blocks between two halvings.
    static let halvingInterval = 210_000

    /// Block time assumed when the server reports no average (10 minutes).
    static let defaultBlockTime: TimeInterval = 600

    /// Current block height.
    let currentBlockHeight: Int

    /// Block height at which the next halving occurs (multiple of 210,000).
    let nextHalvingHeight: Int

    /// Number of blocks remaining until the next halving.
    let blocksUntil: Int

    /// Estimated wall-clock date of the next halving, computed from the average block time.
    let estimatedDate: Date

    /// Fraction of the current halving epoch that has already elapsed (0.0 – 1.0).
    let epochProgress: Double
}

// MARK: - Computation

extension HalvingInfo {

    /// Computes next-halving info for `currentBlockHeight`.
    ///
    /// The block that reaches a halving height starts a new epoch: at height 840,000
    /// the next halving is at 1,050,000 and the progress is zero.
    ///
    /// - Parameters:
    ///   - averageBlockTime: Average seconds between blocks; `defaultBlockTime` is
    ///     used when it is zero or negative.
    ///   - now: The date the estimate starts from.
    init(currentBlockHeight: Int, averageBlockTime: TimeInterval, now: Date = .now) {
        let interval = Self.halvingInterval
        let nextHalvingHeight = (currentBlockHeight / interval + 1) * interval
        let blocksUntil = nextHalvingHeight - currentBlockHeight
        let blockTime = averageBlockTime > 0 ? averageBlockTime : Self.defaultBlockTime

        self.init(
            currentBlockHeight: currentBlockHeight,
            nextHalvingHeight: nextHalvingHeight,
            blocksUntil: blocksUntil,
            estimatedDate: now.addingTimeInterval(Double(blocksUntil) * blockTime),
            epochProgress: Double(currentBlockHeight % interval) / Double(interval)
        )
    }

    /// Computes next-halving info from a `GET /v1/difficulty-adjustment` response:
    /// the current height is `nextRetargetHeight − remainingBlocks` and the average
    /// block time comes from `timeAvg` (milliseconds).
    init(difficulty: DifficultyAdjustmentResponse, now: Date = .now) {
        self.init(
            currentBlockHeight: difficulty.currentBlockHeight,
            averageBlockTime: Double(difficulty.timeAvg) / 1_000,
            now: now
        )
    }
}

// MARK: - Countdown

/// How far away the next halving is, as shown by the halving cards.
enum HalvingCountdown: Equatable {

    /// The estimated date has passed: the halving block may be mined any moment.
    case imminent

    /// Less than a day left.
    case lessThanADay

    /// About this many whole days left.
    case days(Int)

    init(until estimatedDate: Date, now: Date = .now) {
        let seconds = estimatedDate.timeIntervalSince(now)
        guard seconds > 0 else {
            self = .imminent
            return
        }
        let days = Int(seconds / 86_400)
        self = days > 0 ? .days(days) : .lessThanADay
    }

    /// The countdown text in the user's language (e.g. "~120 days").
    var label: String {
        String(localized: labelResource)
    }

    /// The countdown text as a String Catalog entry; the day count has plural variants.
    var labelResource: LocalizedStringResource {
        switch self {
        case .imminent:
            return LocalizedStringResource("Imminent!", comment: "Halving countdown when the estimated date has passed")
        case .lessThanADay:
            return LocalizedStringResource("< 1 day", comment: "Halving countdown with less than a day left")
        case .days(let days):
            return LocalizedStringResource("~\(days) days", comment: "Halving countdown; the argument is the number of days left")
        }
    }
}
