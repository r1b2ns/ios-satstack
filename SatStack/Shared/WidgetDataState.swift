import Foundation

// MARK: - Stored record

/// A value saved to the App Group together with the time it was fetched.
///
/// The timestamp lets a widget show the last good value with a "last updated" time
/// when a later fetch fails, instead of presenting it as current.
struct AppGroupRecord<Value: Codable>: Codable {
    let value: Value
    let fetchedAt: Date
}

extension AppGroupRecord: Equatable where Value: Equatable {}

// MARK: - Data state

/// What a home screen widget shows.
///
/// Sample data is never one of these states on its own: it is only used, as
/// `.current`, by `placeholder(in:)` and by gallery previews (`context.isPreview`).
enum WidgetDataState<Value> {

    /// Data fetched for this timeline.
    case current(Value)

    /// The last value fetched successfully, shown after a failed fetch.
    case lastKnown(Value, fetchedAt: Date)

    /// No data could be fetched and none is stored.
    case unavailable

    /// The value to display, if there is one.
    var value: Value? {
        switch self {
        case .current(let value):        return value
        case .lastKnown(let value, _):   return value
        case .unavailable:               return nil
        }
    }

    /// When the displayed value was fetched, only for a value from an earlier fetch.
    var lastUpdated: Date? {
        if case .lastKnown(_, let fetchedAt) = self { return fetchedAt }
        return nil
    }

    /// `true` when this timeline's fetch succeeded.
    var isCurrent: Bool {
        if case .current = self { return true }
        return false
    }

    /// The same state with its value transformed.
    func map<NewValue>(_ transform: (Value) -> NewValue) -> WidgetDataState<NewValue> {
        switch self {
        case .current(let value):
            return .current(transform(value))
        case .lastKnown(let value, let fetchedAt):
            return .lastKnown(transform(value), fetchedAt: fetchedAt)
        case .unavailable:
            return .unavailable
        }
    }
}

extension WidgetDataState: Equatable where Value: Equatable {}

// MARK: - Resolver

/// Builds the state of a widget timeline from a fetch and the last value stored
/// in the App Group.
enum WidgetEntryResolver {

    /// How soon a widget tries again after a failed fetch.
    static let retryInterval: TimeInterval = 5 * 60

    /// Runs `fetch`. On failure, falls back to the last stored value with its
    /// fetch time, or to `.unavailable` when nothing is stored.
    static func resolve<Value>(
        fetch: () async throws -> Value,
        lastKnown: () -> AppGroupRecord<Value>?
    ) async -> WidgetDataState<Value> {
        do {
            return .current(try await fetch())
        } catch {
            guard let record = lastKnown() else { return .unavailable }
            return .lastKnown(record.value, fetchedAt: record.fetchedAt)
        }
    }

    /// When the timeline should be reloaded: after `refreshInterval` when the fetch
    /// succeeded, and after `retryInterval` (sooner) when it failed.
    static func nextRefreshDate<Value>(
        for state: WidgetDataState<Value>,
        refreshInterval: TimeInterval,
        now: Date = .now
    ) -> Date {
        now.addingTimeInterval(state.isCurrent ? refreshInterval : min(retryInterval, refreshInterval))
    }

    /// The time shown next to a value from an earlier fetch: the time alone when it was
    /// fetched today, the day and the time otherwise.
    static func lastUpdatedText(
        for fetchedAt: Date,
        now: Date = .now,
        locale: Locale = .current,
        calendar: Calendar = .current
    ) -> String {
        var style: Date.FormatStyle = calendar.isDate(fetchedAt, inSameDayAs: now)
            ? .dateTime.hour().minute()
            : .dateTime.day().month(.abbreviated).hour().minute()
        style.locale = locale
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return fetchedAt.formatted(style)
    }
}
