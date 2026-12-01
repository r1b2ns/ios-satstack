import WidgetKit
import SwiftUI

// MARK: - Timeline entry

struct FiatPriceWidgetEntry: TimelineEntry {
    let date: Date
    /// The user's preferred currency when the timeline was built.
    let currencyCode: String
    let state: WidgetDataState<PricesResponse>
}

// MARK: - Timeline provider

/// Fetches Bitcoin prices from Mempool.space and displays in the user's
/// preferred fiat currency.
struct FiatPriceProvider: TimelineProvider {

    /// How often a successful timeline is refreshed.
    private static let refreshInterval: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> FiatPriceWidgetEntry {
        FiatPriceWidgetEntry(date: .now, currencyCode: "USD", state: .current(.sample))
    }

    func getSnapshot(in context: Context, completion: @escaping (FiatPriceWidgetEntry) -> Void) {
        // The widget gallery shows sample data; a snapshot on the home screen shows real data.
        guard !context.isPreview else {
            completion(placeholder(in: context))
            return
        }
        Task {
            completion(await makeEntry())
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<FiatPriceWidgetEntry>) -> Void) {
        Task {
            let entry = await makeEntry()
            let nextRefresh = WidgetEntryResolver.nextRefreshDate(for: entry.state, refreshInterval: Self.refreshInterval)
            completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
        }
    }

    // MARK: - Entry

    /// The fetched prices, or the last stored ones with their fetch time, or
    /// `.unavailable`, shown in the currency the user prefers now (stored prices
    /// cover every supported currency).
    private func makeEntry() async -> FiatPriceWidgetEntry {
        let state = await WidgetEntryResolver.resolve(
            fetch: WidgetDataFetcher.prices,
            lastKnown: { AppGroupStore.loadPrices() }
        )
        return FiatPriceWidgetEntry(
            date: .now,
            currencyCode: AppGroupStore.preferredFiatCurrencyCode,
            state: state
        )
    }
}

// MARK: - Sample data

private extension PricesResponse {
    /// Only for the placeholder and the widget gallery.
    static let sample = PricesResponse(
        time: 0,
        usd: 98_000,
        eur: 90_000,
        gbp: 77_000,
        cad: 134_000,
        chf: 86_000,
        aud: 150_000,
        jpy: 14_700_000
    )
}

// MARK: - Widget view

struct FiatPriceWidgetView: View {

    let entry: FiatPriceWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            buildHeader()
            buildContent()
        }
        .padding(4)
    }

    private func buildHeader() -> some View {
        HStack(spacing: 6) {
            Image(systemName: "bitcoinsign.circle.fill")
                .font(.headline)
                .foregroundStyle(Color.orange)
                .accessibilityHidden(true)
            Text("Bitcoin")
                .font(.headline)
                .fontWeight(.semibold)
        }
    }

    /// The price, or "Unavailable" when there is none or it is not a valid price.
    @ViewBuilder
    private func buildContent() -> some View {
        if let price = entry.state.value?.price(for: entry.currencyCode) {
            buildPrice(MarketDataFormatter.fiatPrice(price, currencyCode: entry.currencyCode))
            if let fetchedAt = entry.state.lastUpdated {
                WidgetLastUpdatedLabel(fetchedAt: fetchedAt)
            }
        } else {
            WidgetUnavailableLabel()
        }
    }

    private func buildPrice(_ formattedPrice: String) -> some View {
        Text(formattedPrice)
            .font(.title2)
            .fontWeight(.bold)
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

// MARK: - Widget definition

struct SatStackWidgetFiatPrice: Widget {

    let kind = "SatStackWidgetFiatPrice"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FiatPriceProvider()) { entry in
            FiatPriceWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Bitcoin Price")
        .description("Bitcoin price in your preferred fiat currency from Mempool.space")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
