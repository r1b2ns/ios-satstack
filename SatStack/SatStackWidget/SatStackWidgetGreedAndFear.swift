import WidgetKit
import SwiftUI

// MARK: - Timeline entry

/// A single snapshot of the Fear & Greed Index for the widget timeline.
struct GreedAndFearWidgetEntry: TimelineEntry {
    let date: Date
    let state: WidgetDataState<FearAndGreedEntry>
}

// MARK: - Timeline provider

/// Fetches the Crypto Fear & Greed Index from Alternative.me and builds
/// a one-entry timeline that refreshes every hour.
struct GreedAndFearProvider: TimelineProvider {

    /// How often a successful timeline is refreshed.
    private static let refreshInterval: TimeInterval = 60 * 60

    // MARK: - Placeholder

    func placeholder(in context: Context) -> GreedAndFearWidgetEntry {
        GreedAndFearWidgetEntry(date: .now, state: .current(.sample))
    }

    // MARK: - Snapshot

    func getSnapshot(in context: Context, completion: @escaping (GreedAndFearWidgetEntry) -> Void) {
        // The widget gallery shows sample data; a snapshot on the home screen shows real data.
        guard !context.isPreview else {
            completion(placeholder(in: context))
            return
        }
        Task {
            completion(GreedAndFearWidgetEntry(date: .now, state: await resolveState()))
        }
    }

    // MARK: - Timeline

    func getTimeline(in context: Context, completion: @escaping (Timeline<GreedAndFearWidgetEntry>) -> Void) {
        Task {
            let state = await resolveState()
            let entry = GreedAndFearWidgetEntry(date: .now, state: state)
            let nextRefresh = WidgetEntryResolver.nextRefreshDate(for: state, refreshInterval: Self.refreshInterval)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    // MARK: - State

    /// The fetched index, or the last stored one with its fetch time, or `.unavailable`.
    private func resolveState() async -> WidgetDataState<FearAndGreedEntry> {
        await WidgetEntryResolver.resolve(
            fetch: fetchFromAPI,
            lastKnown: AppGroupStore.loadFearAndGreed
        )
    }

    // MARK: - Network fetch

    /// Lightweight network call to `api.alternative.me/fng/` using plain URLSession.
    /// The widget extension cannot use the app's `NetworkManager` / `Requestable` layer.
    private func fetchFromAPI() async throws -> FearAndGreedEntry {
        guard let url = URL(string: "https://api.alternative.me/fng/") else {
            throw URLError(.badURL)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(WidgetFearAndGreedResponse.self, from: data)

        guard let first = response.data.first, first.score != nil else {
            throw URLError(.cannotParseResponse)
        }

        // Persist for snapshot / fallback
        AppGroupStore.saveFearAndGreed(first)
        return first
    }
}

// MARK: - Sample data

private extension FearAndGreedEntry {
    /// Only for the placeholder and the widget gallery.
    static let sample = FearAndGreedEntry(
        value: "50",
        valueClassification: "Neutral",
        timestamp: "0",
        timeUntilUpdate: nil
    )
}

// MARK: - Lightweight response model (widget-only)

/// Minimal decodable wrapper used exclusively by the widget's URLSession call.
/// The full `FearAndGreedIndexResponse` lives in the main app target and
/// depends on `Requestable`, which is unavailable in the widget extension.
private struct WidgetFearAndGreedResponse: Decodable {
    let data: [FearAndGreedEntry]
}

// MARK: - Widget view

/// Replicates the in-app `GreedFearWidget` visual for the iOS home screen.
struct GreedAndFearWidgetView: View {

    let entry: GreedAndFearWidgetEntry

    @Environment(\.widgetFamily) private var family

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let index = entry.state.value, let score = index.score {
                buildHeader(label: index.valueClassification, score: score)
                if family != .systemSmall {
                    buildColorBand(score: score)
                }
            } else {
                buildUnavailableHeader()
            }
        }
        .padding(family == .systemSmall ? 4 : 8)
    }

    // MARK: - Header

    private func buildHeader(label: String, score: Int) -> some View {
        HStack(alignment: .top) {
            buildTitleStack(label: label, score: score)
            Spacer()
            buildScoreLabel(score)
        }
    }

    private func buildTitleStack(label: String, score: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            buildTitle()
            Text(label)
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(scoreColor(score))
            if let fetchedAt = entry.state.lastUpdated {
                WidgetLastUpdatedLabel(fetchedAt: fetchedAt)
            }
        }
    }

    private func buildUnavailableHeader() -> some View {
        VStack(alignment: .leading, spacing: 2) {
            buildTitle()
            WidgetUnavailableLabel()
        }
    }

    private func buildTitle() -> some View {
        Text("Greed & Fear")
            .font(.caption2)
            .fontWeight(.semibold)
            .foregroundStyle(.secondary)
    }

    private func buildScoreLabel(_ score: Int) -> some View {
        Text("\(score)")
            .font(.system(size: 32, weight: .bold, design: .rounded))
            .foregroundStyle(scoreColor(score))
    }

    // MARK: - Color band

    private func buildColorBand(score: Int) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                buildGradientCapsule()
                buildIndicator(score: score, in: proxy)
            }
        }
        .frame(height: 16)
    }

    private func buildGradientCapsule() -> some View {
        Capsule()
            .fill(LinearGradient(
                colors: [.red, .orange, .yellow, .green],
                startPoint: .leading,
                endPoint: .trailing
            ))
            .frame(height: 8)
            .padding(.vertical, 4)
    }

    private func buildIndicator(score: Int, in proxy: GeometryProxy) -> some View {
        let clamped  = min(max(score, 0), 100)
        let position = proxy.size.width * (Double(clamped) / 100.0)
        return Circle()
            .fill(.white)
            .shadow(color: .black.opacity(0.25), radius: 3, x: 0, y: 1)
            .frame(width: 16, height: 16)
            .offset(x: position - 8)
    }

    // MARK: - Score color

    private func scoreColor(_ score: Int) -> Color {
        switch score {
        case 0..<25:  return .red
        case 25..<50: return .orange
        case 50..<75: return .yellow
        default:      return .green
        }
    }
}

// MARK: - Widget definition

/// WidgetKit home screen widget displaying the Crypto Fear & Greed Index.
struct SatStackWidgetGreedAndFear: Widget {

    let kind = "SatStackWidgetGreedAndFear"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: GreedAndFearProvider()) { entry in
            GreedAndFearWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Greed & Fear Index")
        .description("Crypto Fear and Greed Index from Alternative.me")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
