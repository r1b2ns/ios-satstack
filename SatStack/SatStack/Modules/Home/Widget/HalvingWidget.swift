import SwiftUI

// MARK: - View

/// Displays next-halving data as a compact card widget.
///
/// Shows the calendar icon, title, estimated days remaining,
/// and a progress bar reflecting how far into the current halving epoch we are.
struct HalvingWidget: View {

    let blocksUntil: Int
    let nextHalvingHeight: Int
    let estimatedDate: Date
    /// Fraction of the current epoch elapsed (0.0 – 1.0).
    let epochProgress: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            buildIcon()
            buildTitle()
            buildSubtitle()
            buildProgressBar()
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
    }

    // MARK: - Builders

    private func buildIcon() -> some View {
        Image(systemName: "calendar.badge.clock")
            .font(.largeTitle)
            .foregroundStyle(Color.purple)
            .accessibilityHidden(true)
    }

    private func buildTitle() -> some View {
        Text("Next Halving")
            .font(.headline)
            .fontWeight(.semibold)
            .lineLimit(1)
    }

    private func buildSubtitle() -> some View {
        Text(daysLabel)
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func buildProgressBar() -> some View {
        ProgressView(value: epochProgress)
            .tint(.purple)
            .accessibilityLabel("Halving epoch progress")
    }

    // MARK: - Computed labels

    /// Human-readable estimate of days remaining until the next halving.
    private var daysLabel: String {
        HalvingCountdown(until: estimatedDate).label
    }
}
