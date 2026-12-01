import SwiftUI

/// Renders a single widget card around the content its caller builds.
///
/// The content decides its own layout (e.g. `IconWidgetContent` for the standard
/// icon card, or a custom widget such as `FeesWidget`); this view only wraps it in
/// the shared card container.
///
/// An optional `cornerIcon` + `onCornerAction` pair renders a tappable icon in the
/// top-right corner of the card (e.g. an info button or a navigation chevron).
struct WidgetView<Content: View>: View {

    let cornerIcon: String?
    let cornerIconColor: Color
    let onCornerAction: (() -> Void)?
    private let content: Content

    init(
        cornerIcon: String? = nil,
        cornerIconColor: Color = .secondary,
        onCornerAction: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerIcon = cornerIcon
        self.cornerIconColor = cornerIconColor
        self.onCornerAction = onCornerAction
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            buildCard()
            buildCornerIcon()
        }
        .contentShape(Rectangle())
        .onTapGesture {
            onCornerAction?()
        }
    }

    // MARK: - Card

    private func buildCard() -> some View {
        AppCard {
            content.frame(maxWidth: .infinity)
        }
    }

    // MARK: - Corner icon (decorative — tap is handled by the whole card)

    @ViewBuilder
    private func buildCornerIcon() -> some View {
        if let icon = cornerIcon {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(cornerIconColor)
                .padding(10)
        }
    }
}
