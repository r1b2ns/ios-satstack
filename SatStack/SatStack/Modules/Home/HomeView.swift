import SwiftUI
#if WALLET_ENABLED
import TipKit

// MARK: - Beta Tip

/// Tip displayed at the top of the Home screen warning users
/// that the wallet feature is in beta and should be used with caution.
struct BetaWalletTip: Tip {
    var title: Text {
        Text("Beta Version")
    }

    var message: Text? {
        Text("This wallet is currently in beta. Use it with caution and avoid storing large amounts until the app has been fully tested.")
    }

    var image: Image? {
        Image(systemName: "exclamationmark.triangle.fill")
    }

    var actions: [Action] {
        Action(id: "see-more", title: String(localized: "See more"))
    }
}
#endif

// MARK: - Factory

struct HomeViewFactory {
    /// Module entry point.
    /// Returns a view that internally manages the lifecycle of the coordinator and viewModel.
    static func build() -> some View {
        HomeEntry()
    }
}

// MARK: - Entry point (@StateObject owner)

/// Private view that holds the lifecycle of `coordinator` and `viewModel`,
/// ensuring both survive re-renders from the parent.
private struct HomeEntry: View {
    @StateObject private var coordinator = HomeCoordinator()
    @StateObject private var viewModel   = HomeViewModel()

    var body: some View {
        HomeView(viewModel: viewModel)
            .environmentObject(coordinator)
    }
}

// MARK: - View

struct HomeView<ViewModel: HomeViewModelProtocol>: View {

    @ObservedObject var viewModel: ViewModel
    @EnvironmentObject private var coordinator: HomeCoordinator
    #if WALLET_ENABLED
    @EnvironmentObject private var tabSelection: AppTabSelection
    #endif

    /// The widget whose info sheet is currently being presented. `nil` = no sheet.
    @State private var infoItem: WidgetItem? = nil

    #if WALLET_ENABLED
    private let betaTip = BetaWalletTip()
    #endif

    init(viewModel: ViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        NavigationStack(path: $coordinator.path) {
            buildContent()
                .navigationTitle("Home")
                .toolbar { buildToolbar() }
                .sheet(isPresented: $coordinator.showCustomizeWidgets) {
                    buildCustomizeSheet()
                }
                .sheet(item: $infoItem) { item in
                    SheetInformationView(
                        title: item.displayName,
                        text: AttributedString(item.infoText)
                    )
                }
                .navigationDestinations()
        }
        .onAppear {
            Task { await viewModel.refresh() }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func buildContent() -> some View {
        if viewModel.uiState.activeWidgets.isEmpty {
            buildEmptyState()
        } else {
            buildGrid()
        }
    }

    private func buildGrid() -> some View {
        ScrollView {
            VStack(spacing: 12) {
                #if WALLET_ENABLED
                buildBetaTip()
                #endif
                ForEach(groupedRows, id: \.first?.id) { row in
                    buildWidgetRow(row)
                }
            }
            .padding()
        }
        .refreshable {
            await viewModel.refresh()
        }
    }

    #if WALLET_ENABLED
    // MARK: - Beta tip

    @Environment(\.openURL) private var openURL

    private func buildBetaTip() -> some View {
        TipView(betaTip) { action in
            if action.id == "see-more" {
                openURL(URL(string: "https://github.com/r1b2ns/ios-satstack")!)
            }
        }
        .tipImageSize(CGSize(width: 24, height: 24))
    }
    #endif

    /// Groups active widgets into rows for display.
    ///
    /// - `.expanded` widgets occupy an entire row on their own.
    /// - `.compact` widgets are paired two per row.
    private var groupedRows: [[WidgetConfiguration]] {
        var rows: [[WidgetConfiguration]] = []
        var compactPair: [WidgetConfiguration] = []

        for config in viewModel.uiState.activeWidgets {
            if config.size == .expanded {
                if !compactPair.isEmpty {
                    rows.append(compactPair)
                    compactPair = []
                }
                rows.append([config])
            } else {
                compactPair.append(config)
                if compactPair.count == 2 {
                    rows.append(compactPair)
                    compactPair = []
                }
            }
        }
        if !compactPair.isEmpty {
            rows.append(compactPair)
        }
        return rows
    }

    @ViewBuilder
    private func buildWidgetRow(_ row: [WidgetConfiguration]) -> some View {
        let isCompactRow = row.allSatisfy { $0.size == .compact }
        HStack(spacing: 12) {
            ForEach(row) { config in
                WidgetView(
                    cornerIcon: config.item.cornerIcon,
                    cornerIconColor: config.item.cornerIconColor,
                    onCornerAction: cornerAction(for: config.item),
                    actionHint: cornerActionHint(for: config.item)
                ) {
                    buildWidgetContent(for: config)
                }
            }
            // Keeps a lone compact widget at half-width instead of stretching full row
            if row.count == 1, row[0].size == .compact {
                Color.clear
            }
        }
        // Fix compact rows to a uniform height so all compact cards are the same size
        .frame(height: isCompactRow ? 120 : nil)
    }

    // MARK: - Widget content

    /// Maps each widget to its view: live data once loaded, a redacted placeholder until then.
    @ViewBuilder
    private func buildWidgetContent(for config: WidgetConfiguration) -> some View {
        switch config.item {
        case .greedAndFearsIndex:
            buildFearAndGreedContent()
        case .transactionFeeValue:
            buildFeesContent()
        case .currentBlockHeight:
            buildBlockHeightContent(size: config.size)
        case .nextHalving:
            buildHalvingContent()
        case .fiatPrice:
            buildFiatPriceContent()
        case .walletBalance:
            buildWalletBalanceContent(size: config.size)
        }
    }

    @ViewBuilder
    private func buildFearAndGreedContent() -> some View {
        if let entry = viewModel.uiState.fearAndGreedEntry, let score = Int(entry.value) {
            GreedFearWidget(score: score, label: entry.displayClassification)
        } else {
            GreedFearWidget(score: 72, label: String(localized: FearAndGreedClassification.greed.displayName))
                .redacted(reason: .placeholder)
        }
    }

    @ViewBuilder
    private func buildFeesContent() -> some View {
        if let fees = viewModel.uiState.recommendedFees {
            FeesWidget(
                fastestFee: fees.fastestFee,
                hourFee:    fees.hourFee,
                economyFee: fees.economyFee
            )
        } else {
            FeesWidget(fastestFee: 20, hourFee: 12, economyFee: 5)
                .redacted(reason: .placeholder)
        }
    }

    private func buildBlockHeightContent(size: WidgetSize) -> some View {
        let item = WidgetItem.currentBlockHeight
        // Sample value until the first fetch completes.
        let subtitle = viewModel.uiState.halvingInfo
            .map { MarketDataFormatter.blockHeight($0.currentBlockHeight) } ?? "840,123"
        return IconWidgetContent(
            image: Image(systemName: item.systemImage),
            title: item.displayName,
            subtitle: subtitle,
            tintColor: item.tintColor,
            size: size
        )
    }

    @ViewBuilder
    private func buildHalvingContent() -> some View {
        if let info = viewModel.uiState.halvingInfo {
            HalvingWidget(
                blocksUntil: info.blocksUntil,
                nextHalvingHeight: info.nextHalvingHeight,
                estimatedDate: info.estimatedDate,
                epochProgress: info.epochProgress
            )
        } else {
            HalvingWidget(
                blocksUntil: 12_450,
                nextHalvingHeight: 1_050_000,
                estimatedDate: Date().addingTimeInterval(89 * 86_400),
                epochProgress: 0.94
            )
            .redacted(reason: .placeholder)
        }
    }

    @ViewBuilder
    private func buildFiatPriceContent() -> some View {
        let currency = viewModel.uiState.preferredFiatCurrency
        if let prices = viewModel.uiState.bitcoinPrice {
            FiatPriceWidget(price: currency.price(from: prices), currency: currency)
        } else {
            FiatPriceWidget(price: 98_000, currency: currency)
                .redacted(reason: .placeholder)
        }
    }

    @ViewBuilder
    private func buildWalletBalanceContent(size: WidgetSize) -> some View {
        #if WALLET_ENABLED
        if let sats = viewModel.uiState.totalWalletBalanceSats {
            buildWalletBalance(sats: sats)
        } else {
            buildWalletBalancePlaceholder(size: size)
        }
        #else
        // Not offered without wallets (see `WidgetItem.isAvailable`).
        buildWalletBalancePlaceholder(size: size)
        #endif
    }

    #if WALLET_ENABLED
    private func buildWalletBalance(sats: UInt64) -> some View {
        let item = WidgetItem.walletBalance
        return VStack(alignment: .leading, spacing: 6) {
            Image(systemName: item.systemImage)
                .font(.largeTitle)
                .foregroundStyle(item.tintColor)
                .accessibilityHidden(true)
            AppText(item.displayName, style: .headline)
                .lineLimit(1)
            BalanceDisplayFormatView(sats: sats)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
    }
    #endif

    private func buildWalletBalancePlaceholder(size: WidgetSize) -> some View {
        let item = WidgetItem.walletBalance
        return IconWidgetContent(
            image: Image(systemName: item.systemImage),
            title: item.displayName,
            subtitle: "₿ 0.00420000",
            tintColor: item.tintColor,
            size: size
        )
    }

    // MARK: - Corner actions

    private func cornerAction(for item: WidgetItem) -> (() -> Void) {
        #if WALLET_ENABLED
        if item == .walletBalance {
            return { tabSelection.selectedTab = .wallets }
        }
        #endif
        return { infoItem = item }
    }

    /// What tapping the card does, read by VoiceOver after the card's content.
    private func cornerActionHint(for item: WidgetItem) -> LocalizedStringResource {
        #if WALLET_ENABLED
        if item == .walletBalance {
            return LocalizedStringResource("Opens your wallets.", comment: "HomeView — VoiceOver hint of the wallet balance card")
        }
        #endif
        return LocalizedStringResource("Shows what this value means.", comment: "HomeView — VoiceOver hint of a card that opens its information sheet")
    }

    // MARK: - Empty state

    private func buildEmptyState() -> some View {
        ContentUnavailableView(
            "No Widgets",
            systemImage: "square.grid.2x2",
            description: Text("Tap the grid icon to add widgets to your home.")
        )
    }

    // MARK: - Customize sheet

    private func buildCustomizeSheet() -> some View {
        CustomizeWidgetsView(
            activeWidgets: viewModel.uiState.activeWidgets,
            availableWidgets: viewModel.uiState.availableWidgets,
            onAdd: { viewModel.addWidget($0) },
            onRemove: { indexSet in
                for index in indexSet {
                    viewModel.removeWidget(id: viewModel.uiState.activeWidgets[index].id)
                }
            },
            onMove: { viewModel.moveWidgets(from: $0, to: $1) }
        )
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private func buildToolbar() -> some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                coordinator.presentCustomizeWidgets()
            } label: {
                Image(systemName: "square.grid.2x2")
            }
            .accessibilityLabel("Customize Widgets")
        }
    }
}

// MARK: - Navigation destinations

private extension View {
    @ViewBuilder
    func navigationDestinations() -> some View {
        self.navigationDestination(for: HomeRoute.self) { _ in
        }
    }
}
