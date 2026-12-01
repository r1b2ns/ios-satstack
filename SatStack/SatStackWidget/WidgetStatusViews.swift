import SwiftUI

// MARK: - Last updated

/// Caption shown with a value from an earlier fetch, so it is never mistaken for
/// a current one: "Updated 10:32" (or "Updated 3 Dec, 10:32" on another day).
struct WidgetLastUpdatedLabel: View {

    let fetchedAt: Date

    var body: some View {
        Text("Updated \(WidgetEntryResolver.lastUpdatedText(for: fetchedAt))")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

// MARK: - Unavailable

/// Shown in place of a value when the fetch failed and no earlier value is stored.
struct WidgetUnavailableLabel: View {

    var body: some View {
        Text("Unavailable")
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}
