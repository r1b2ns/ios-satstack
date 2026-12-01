import WidgetKit
import SwiftUI

// MARK: - Timeline entry

struct NextHalvingWidgetEntry: TimelineEntry {
    let date: Date
    let state: WidgetDataState<SharedHalvingInfo>
}

// MARK: - Timeline provider

/// Fetches difficulty adjustment data from Mempool.space to compute
/// next halving info.
struct NextHalvingProvider: TimelineProvider {

    /// How often a successful timeline is refreshed.
    private static let refreshInterval: TimeInterval = 60 * 60

    func placeholder(in context: Context) -> NextHalvingWidgetEntry {
        NextHalvingWidgetEntry(date: .now, state: .current(.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (NextHalvingWidgetEntry) -> Void) {
        // The widget gallery shows sample data; a snapshot on the home screen shows real data.
        guard !context.isPreview else {
            completion(placeholder(in: context))
            return
        }
        Task {
            completion(NextHalvingWidgetEntry(date: .now, state: await resolveState()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextHalvingWidgetEntry>) -> Void) {
        Task {
            let state = await resolveState()
            let entry = NextHalvingWidgetEntry(date: .now, state: state)
            let nextRefresh = WidgetEntryResolver.nextRefreshDate(for: state, refreshInterval: Self.refreshInterval)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    // MARK: - State

    /// The fetched halving info, or the last stored one with its fetch time, or `.unavailable`.
    private func resolveState() async -> WidgetDataState<SharedHalvingInfo> {
        await WidgetEntryResolver.resolve(
            fetch: fetchFromAPI,
            lastKnown: AppGroupStore.loadHalving
        )
    }

    // MARK: - Network fetch

    private func fetchFromAPI() async throws -> SharedHalvingInfo {
        guard let url = URL(string: "https://mempool.space/api/v1/difficulty-adjustment") else {
            throw URLError(.badURL)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(WidgetDifficultyResponse.self, from: data)

        let halvingInterval = 210_000
        let currentHeight = response.nextRetargetHeight - response.remainingBlocks
        let nextHalvingHeight = ((currentHeight / halvingInterval) + 1) * halvingInterval
        let blocksUntil = nextHalvingHeight - currentHeight

        let avgBlockSeconds = response.timeAvg > 0
            ? Double(response.timeAvg) / 1_000
            : 600
        let estimatedDate = Date().addingTimeInterval(Double(blocksUntil) * avgBlockSeconds)

        let blocksIntoEpoch = currentHeight % halvingInterval
        let epochProgress = Double(blocksIntoEpoch) / Double(halvingInterval)

        let shared = SharedHalvingInfo(
            currentBlockHeight: currentHeight,
            nextHalvingHeight: nextHalvingHeight,
            blocksUntil: blocksUntil,
            estimatedDateTimestamp: estimatedDate.timeIntervalSince1970,
            epochProgress: epochProgress
        )
        AppGroupStore.saveHalving(shared)
        return shared
    }
}

// MARK: - Sample data

private extension SharedHalvingInfo {
    /// Only for the placeholder and the widget gallery.
    static var sample: SharedHalvingInfo {
        SharedHalvingInfo(
            currentBlockHeight: 950_000,
            nextHalvingHeight: 1_050_000,
            blocksUntil: 100_000,
            estimatedDateTimestamp: Date().addingTimeInterval(86_400 * 365).timeIntervalSince1970,
            epochProgress: 0.52
        )
    }
}

// MARK: - Lightweight response model (widget-only)

private struct WidgetDifficultyResponse: Decodable {
    let nextRetargetHeight: Int
    let remainingBlocks: Int
    let timeAvg: Int
}

// MARK: - Widget view

struct NextHalvingWidgetView: View {

    let entry: NextHalvingWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            buildIconRow()
            buildTitle()
            buildContent()
        }
        .padding(4)
    }

    /// The icon, with the "last updated" time beside it for a value from an
    /// earlier fetch (the small widget has no room for another row).
    private func buildIconRow() -> some View {
        HStack(alignment: .top) {
            Image(systemName: "calendar.badge.clock")
                .font(.largeTitle)
                .foregroundStyle(Color.purple)
            if let fetchedAt = entry.state.lastUpdated {
                Spacer(minLength: 4)
                WidgetLastUpdatedLabel(fetchedAt: fetchedAt)
            }
        }
    }

    private func buildTitle() -> some View {
        Text("Next Halving")
            .font(.headline)
            .fontWeight(.semibold)
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if let info = entry.state.value {
            buildSubtitle(info)
            buildProgressBar(info)
        } else {
            WidgetUnavailableLabel()
        }
    }

    private func buildSubtitle(_ info: SharedHalvingInfo) -> some View {
        Text(daysLabel(until: Date(timeIntervalSince1970: info.estimatedDateTimestamp)))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func buildProgressBar(_ info: SharedHalvingInfo) -> some View {
        ProgressView(value: info.epochProgress)
            .tint(.purple)
    }

    private func daysLabel(until estimatedDate: Date) -> String {
        let seconds = estimatedDate.timeIntervalSinceNow
        guard seconds > 0 else { return "Imminent!" }
        let days = Int(seconds / 86_400)
        return days > 0 ? "~\(days) days" : "< 1 day"
    }
}

// MARK: - Widget definition

struct SatStackWidgetNextHalving: Widget {

    let kind = "SatStackWidgetNextHalving"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextHalvingProvider()) { entry in
            NextHalvingWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Next Halving")
        .description("Bitcoin halving countdown with epoch progress from Mempool.space")
        .supportedFamilies([.systemSmall])
    }
}
