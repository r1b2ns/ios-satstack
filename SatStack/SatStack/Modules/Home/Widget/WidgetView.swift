import SwiftUI

/// Renders a single widget card around the content its caller builds.
///
/// The content decides its own layout (e.g. `IconWidgetContent` for the standard
/// icon card, or a custom widget such as `FeesWidget`); this view only wraps it in
/// the shared card container.
///
/// An optional `cornerIcon` + `onCornerAction` pair renders an icon in the top-right
/// corner of the card (e.g. an info button or a navigation chevron). With an action,
/// the whole card is a button: VoiceOver reads the card's content as its label and
/// `actionHint` as what activating it does.
struct WidgetView<Content: View>: View {

    let cornerIcon: String?
    let cornerIconColor: Color
    let onCornerAction: (() -> Void)?
    let actionHint: LocalizedStringResource?
    private let content: Content

    init(
        cornerIcon: String? = nil,
        cornerIconColor: Color = .secondary,
        onCornerAction: (() -> Void)? = nil,
        actionHint: LocalizedStringResource? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.cornerIcon = cornerIcon
        self.cornerIconColor = cornerIconColor
        self.onCornerAction = onCornerAction
        self.actionHint = actionHint
        self.content = content()
    }

    var body: some View {
        if let onCornerAction {
            Button(action: onCornerAction) {
                buildCardStack()
            }
            .buttonStyle(CardButtonStyle())
            .accessibilityHint(actionHint.map { Text($0) } ?? Text(verbatim: ""))
        } else {
            buildCardStack()
        }
    }

    // MARK: - Card

    private func buildCardStack() -> some View {
        ZStack(alignment: .topTrailing) {
            buildCard()
            buildCornerIcon()
        }
        .contentShape(Rectangle())
    }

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
                .accessibilityHidden(true)
        }
    }
}

// MARK: - Button style

/// Leaves the card exactly as drawn: no tint and no pressed highlight, as when the
/// card handled the tap with a gesture.
private struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}
