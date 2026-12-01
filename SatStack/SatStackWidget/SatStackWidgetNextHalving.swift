import WidgetKit
import SwiftUI

// MARK: - Timeline entry

struct NextHalvingWidgetEntry: TimelineEntry {
    let date: Date
    let state: WidgetDataState<HalvingInfo>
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
    private func resolveState() async -> WidgetDataState<HalvingInfo> {
        await WidgetEntryResolver.resolve(
            fetch: WidgetDataFetcher.halvingInfo,
            lastKnown: { AppGroupStore.loadHalving() }
        )
    }
}

// MARK: - Sample data

private extension HalvingInfo {
    /// Only for the placeholder and the widget gallery.
    static var sample: HalvingInfo {
        HalvingInfo(currentBlockHeight: 950_000, averageBlockTime: HalvingInfo.defaultBlockTime)
    }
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
                .accessibilityHidden(true)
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

    private func buildSubtitle(_ info: HalvingInfo) -> some View {
        Text(HalvingCountdown(until: info.estimatedDate).label)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func buildProgressBar(_ info: HalvingInfo) -> some View {
        ProgressView(value: info.epochProgress)
            .tint(.purple)
            .accessibilityLabel("Halving epoch progress")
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
