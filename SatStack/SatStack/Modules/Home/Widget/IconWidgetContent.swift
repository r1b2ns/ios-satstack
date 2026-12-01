import SwiftUI

/// The standard widget card content: an SF Symbol, a title and a subtitle.
///
/// Layout adapts to the widget size — compact uses a vertical stack,
/// expanded uses a horizontal layout.
struct IconWidgetContent: View {

    let image: Image
    let title: String
    let subtitle: String
    let tintColor: Color
    let size: WidgetSize

    /// Icon size of the expanded layout: 40 pt at the default text size, scaled with
    /// Dynamic Type.
    @ScaledMetric(relativeTo: .largeTitle) private var expandedIconSize: CGFloat = 40

    init(image: Image, title: String, subtitle: String, tintColor: Color, size: WidgetSize) {
        self.image = image
        self.title = title
        self.subtitle = subtitle
        self.tintColor = tintColor
        self.size = size
    }

    var body: some View {
        Group {
            if size == .expanded {
                buildExpandedLayout()
            } else {
                buildCompactLayout()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
    }

    // MARK: - Layouts

    private func buildCompactLayout() -> some View {
        VStack(alignment: .leading, spacing: 6) {
            image
                .font(.largeTitle)
                .foregroundStyle(tintColor)
                .accessibilityHidden(true)
            AppText(title, style: .headline)
                .lineLimit(1)
            AppText(subtitle, style: .caption, color: .secondary)
                .lineLimit(1)
        }
    }

    private func buildExpandedLayout() -> some View {
        HStack(alignment: .center, spacing: 16) {
            image
                .font(.system(size: expandedIconSize))
                .foregroundStyle(tintColor)
                .accessibilityHidden(true)
            buildExpandedTextStack()
        }
    }

    private func buildExpandedTextStack() -> some View {
        VStack(alignment: .leading, spacing: 4) {
            AppText(title, style: .headline)
            AppText(subtitle, style: .subheadline, color: .secondary)
        }
    }
}
