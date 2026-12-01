import Foundation

/// Represents a user's widget slot on the Home screen.
///
/// Combines a stable `id` for SwiftUI identity,
/// the `WidgetItem` that determines which widget is displayed,
/// and the `WidgetSize` that controls how much grid space it occupies.
struct WidgetConfiguration: Identifiable, Codable, Equatable {
    let id: UUID
    let item: WidgetItem
    var size: WidgetSize

    init(id: UUID = UUID(), item: WidgetItem, size: WidgetSize? = nil) {
        self.id   = id
        self.item = item
        self.size = size ?? item.defaultSize
    }
}

// MARK: - Default active widget list

extension WidgetConfiguration {

    /// The initial widget layout shown to new users.
    ///
    /// `greedAndFearsIndex` is expanded (full row);
    /// the remaining widgets are compact (two per row).
    /// Widgets not available in this build (see `WidgetItem.isAvailable`) are dropped.
    static let defaultActive: [WidgetConfiguration] = [
        WidgetConfiguration(item: .greedAndFearsIndex),   // .expanded (default)
        WidgetConfiguration(item: .currentBlockHeight),   // .compact  (default)
        WidgetConfiguration(item: .transactionFeeValue),  // .compact  (default)
        WidgetConfiguration(item: .walletBalance),        // .compact  (default)
        WidgetConfiguration(item: .nextHalving),          // .compact  (default)
        WidgetConfiguration(item: .fiatPrice),            // .compact  (default)
    ].filter { $0.item.isAvailable }
}
