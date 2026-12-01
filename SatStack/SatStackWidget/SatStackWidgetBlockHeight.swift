import WidgetKit
import SwiftUI

// MARK: - Timeline entry

struct BlockHeightWidgetEntry: TimelineEntry {
    let date: Date
    let state: WidgetDataState<Int>
}

// MARK: - Timeline provider

/// Fetches the current Bitcoin block height from Mempool.space.
struct BlockHeightProvider: TimelineProvider {

    /// How often a successful timeline is refreshed.
    private static let refreshInterval: TimeInterval = 10 * 60

    func placeholder(in context: Context) -> BlockHeightWidgetEntry {
        BlockHeightWidgetEntry(date: .now, state: .current(Self.sampleBlockHeight))
    }

    func getSnapshot(in context: Context, completion: @escaping (BlockHeightWidgetEntry) -> Void) {
        // The widget gallery shows sample data; a snapshot on the home screen shows real data.
        guard !context.isPreview else {
            completion(placeholder(in: context))
            return
        }
        Task {
            completion(BlockHeightWidgetEntry(date: .now, state: await resolveState()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BlockHeightWidgetEntry>) -> Void) {
        Task {
            let state = await resolveState()
            let entry = BlockHeightWidgetEntry(date: .now, state: state)
            let nextRefresh = WidgetEntryResolver.nextRefreshDate(for: state, refreshInterval: Self.refreshInterval)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    // MARK: - Sample data

    /// Only for the placeholder and the widget gallery.
    private static let sampleBlockHeight = 840_000

    // MARK: - State

    /// The fetched height, or the last stored one with its fetch time, or `.unavailable`.
    private func resolveState() async -> WidgetDataState<Int> {
        let state = await WidgetEntryResolver.resolve(
            fetch: fetchFromAPI,
            lastKnown: AppGroupStore.loadHalving
        )
        return state.map(\.currentBlockHeight)
    }

    // MARK: - Network fetch

    /// Fetches difficulty adjustment to derive the current block height
    /// (same approach as the in-app widget).
    private func fetchFromAPI() async throws -> SharedHalvingInfo {
        guard let url = URL(string: "https://mempool.space/api/v1/difficulty-adjustment") else {
            throw URLError(.badURL)
        }
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(WidgetDifficultyResponse.self, from: data)

        let currentHeight = response.nextRetargetHeight - response.remainingBlocks

        // Also save halving info since we already have the data
        let halvingInterval = 210_000
        let nextHalvingHeight = ((currentHeight / halvingInterval) + 1) * halvingInterval
        let blocksUntil = nextHalvingHeight - currentHeight
        let avgBlockSeconds = response.timeAvg > 0
            ? Double(response.timeAvg) / 1_000
            : 600
        let estimatedDate = Date().addingTimeInterval(Double(blocksUntil) * avgBlockSeconds)
        let blocksIntoEpoch = currentHeight % halvingInterval
        let epochProgress = Double(blocksIntoEpoch) / Double(halvingInterval)

        let halving = SharedHalvingInfo(
            currentBlockHeight: currentHeight,
            nextHalvingHeight: nextHalvingHeight,
            blocksUntil: blocksUntil,
            estimatedDateTimestamp: estimatedDate.timeIntervalSince1970,
            epochProgress: epochProgress
        )
        AppGroupStore.saveHalving(halving)
        return halving
    }
}

// MARK: - Lightweight response model (widget-only)

private struct WidgetDifficultyResponse: Decodable {
    let nextRetargetHeight: Int
    let remainingBlocks: Int
    let timeAvg: Int
}

// MARK: - Widget view

struct BlockHeightWidgetView: View {

    let entry: BlockHeightWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            buildIcon()
            buildTitle()
            buildContent()
        }
        .padding(4)
    }

    private func buildIcon() -> some View {
        Image(systemName: "cube.fill")
            .font(.largeTitle)
            .foregroundStyle(Color.blue)
    }

    private func buildTitle() -> some View {
        Text("Block Height")
            .font(.headline)
            .fontWeight(.semibold)
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if let blockHeight = entry.state.value {
            buildBlockHeight(blockHeight)
            if let fetchedAt = entry.state.lastUpdated {
                WidgetLastUpdatedLabel(fetchedAt: fetchedAt)
            }
        } else {
            WidgetUnavailableLabel()
        }
    }

    private func buildBlockHeight(_ blockHeight: Int) -> some View {
        Text(formatted(blockHeight))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func formatted(_ blockHeight: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: blockHeight)) ?? "\(blockHeight)"
    }
}

// MARK: - Widget definition

struct SatStackWidgetBlockHeight: Widget {

    let kind = "SatStackWidgetBlockHeight"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BlockHeightProvider()) { entry in
            BlockHeightWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Block Height")
        .description("Current Bitcoin block height from Mempool.space")
        .supportedFamilies([.systemSmall])
    }
}
