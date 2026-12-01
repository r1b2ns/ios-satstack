import WidgetKit
import SwiftUI

// MARK: - Timeline entry

struct TransactionFeeWidgetEntry: TimelineEntry {
    let date: Date
    let state: WidgetDataState<RecommendedFeesResponse>
}

// MARK: - Timeline provider

/// Fetches recommended Bitcoin transaction fee rates from Mempool.space.
struct TransactionFeeProvider: TimelineProvider {

    /// How often a successful timeline is refreshed.
    private static let refreshInterval: TimeInterval = 10 * 60

    func placeholder(in context: Context) -> TransactionFeeWidgetEntry {
        TransactionFeeWidgetEntry(date: .now, state: .current(.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (TransactionFeeWidgetEntry) -> Void) {
        // The widget gallery shows sample data; a snapshot on the home screen shows real data.
        guard !context.isPreview else {
            completion(placeholder(in: context))
            return
        }
        Task {
            completion(TransactionFeeWidgetEntry(date: .now, state: await resolveState()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TransactionFeeWidgetEntry>) -> Void) {
        Task {
            let state = await resolveState()
            let entry = TransactionFeeWidgetEntry(date: .now, state: state)
            let nextRefresh = WidgetEntryResolver.nextRefreshDate(for: state, refreshInterval: Self.refreshInterval)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    // MARK: - State

    /// The fetched fees, or the last stored ones with their fetch time, or `.unavailable`.
    private func resolveState() async -> WidgetDataState<RecommendedFeesResponse> {
        await WidgetEntryResolver.resolve(
            fetch: WidgetDataFetcher.recommendedFees,
            lastKnown: { AppGroupStore.loadFees() }
        )
    }
}

// MARK: - Sample data

private extension RecommendedFeesResponse {
    /// Only for the placeholder and the widget gallery.
    static let sample = RecommendedFeesResponse(fastestFee: 10, halfHourFee: 7, hourFee: 5, economyFee: 2, minimumFee: 1)
}

// MARK: - Widget view

struct TransactionFeeWidgetView: View {

    let entry: TransactionFeeWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            buildHeader()
            buildContent()
        }
        .padding(4)
    }

    private func buildHeader() -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.arrow.down")
                .font(.headline)
                .foregroundStyle(Color.green)
                .accessibilityHidden(true)
            Text("Fees")
                .font(.headline)
                .fontWeight(.semibold)
        }
    }

    @ViewBuilder
    private func buildContent() -> some View {
        if let fees = entry.state.value {
            buildFeeRows(fees)
            if let fetchedAt = entry.state.lastUpdated {
                WidgetLastUpdatedLabel(fetchedAt: fetchedAt)
            }
        } else {
            WidgetUnavailableLabel()
        }
    }

    private func buildFeeRows(_ fees: RecommendedFeesResponse) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            buildFeeRow(label: "Fast", value: fees.fastestFee, color: .red)
            buildFeeRow(label: "Hour", value: fees.hourFee, color: .orange)
            buildFeeRow(label: "Economy", value: fees.economyFee, color: .green)
        }
    }

    private func buildFeeRow(label: LocalizedStringKey, value: Int, color: Color) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text("\(value) sat/vB")
                .font(.caption)
                .fontWeight(.medium)
                .foregroundStyle(color)
        }
    }
}

// MARK: - Widget definition

struct SatStackWidgetTransactionFee: Widget {

    let kind = "SatStackWidgetTransactionFee"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: TransactionFeeProvider()) { entry in
            TransactionFeeWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Transaction Fees")
        .description("Recommended Bitcoin transaction fee rates from Mempool.space")
        .supportedFamilies([.systemSmall])
    }
}
