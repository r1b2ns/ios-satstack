import SwiftUI

/// A small colored dot that marks a status (connected, pending, syncing…).
///
/// Color alone does not tell every user the status apart, so when the
/// "Differentiate Without Color" accessibility setting is on the dot is replaced by
/// `symbol` in the same color and at a similar size. The dot is hidden from
/// VoiceOver: the view that shows it must describe the status in text.
///
/// Compiled in both the app and the widget extension.
struct StatusDot: View {

    /// Fill color of the dot, also used for the symbol.
    let color: Color

    /// SF Symbol shown instead of the dot when color must not carry the meaning alone.
    let symbol: String

    /// Diameter of the dot, in points.
    let diameter: CGFloat

    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        Group {
            if differentiateWithoutColor {
                Image(systemName: symbol)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(color)
                    .frame(width: symbolSize, height: symbolSize)
            } else {
                Circle()
                    .fill(color)
                    .frame(width: diameter, height: diameter)
            }
        }
        .accessibilityHidden(true)
    }

    /// The symbol is drawn a little larger than the dot so its shape stays legible.
    private var symbolSize: CGFloat {
        diameter * 1.6
    }
}
