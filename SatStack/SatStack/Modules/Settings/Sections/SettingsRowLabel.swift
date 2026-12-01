import SwiftUI

/// The label shared by the Settings rows: a tinted icon, a title, a subtitle and a
/// trailing indicator (a chevron for a screen, an arrow for a page outside the app).
struct SettingsRowLabel: View {

    /// The trailing indicator of a row.
    enum Accessory {
        /// Opens a screen of the app.
        case disclosure
        /// Opens a page outside the app (Safari, App Store).
        case external

        var systemImage: String {
            switch self {
            case .disclosure: return "chevron.right"
            case .external:   return "arrow.up.right"
            }
        }
    }

    let systemImage: String
    var tint: Color = .accentColor
    let title: LocalizedStringKey
    let subtitle: Text
    var accessory: Accessory = .disclosure

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(tint)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .fontWeight(.medium)
                subtitle
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Image(systemName: accessory.systemImage)
                .foregroundStyle(.secondary)
                .font(.caption)
                .accessibilityHidden(true)
        }
    }
}
