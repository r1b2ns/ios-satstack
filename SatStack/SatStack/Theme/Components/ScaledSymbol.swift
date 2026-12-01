import SwiftUI

/// A large, decorative SF Symbol whose point size follows Dynamic Type.
///
/// `size` is the point size at the default text size; the symbol grows and shrinks
/// with the user's text size the way `textStyle` does. It is hidden from VoiceOver:
/// use it next to text that says the same thing.
///
/// ```swift
/// ScaledSymbol(systemName: "bolt.fill", size: 56)
///     .foregroundStyle(.yellow)
/// ```
struct ScaledSymbol: View {

    private let systemName: String
    @ScaledMetric private var size: CGFloat

    init(systemName: String, size: CGFloat, relativeTo textStyle: Font.TextStyle = .largeTitle) {
        self.systemName = systemName
        _size = ScaledMetric(wrappedValue: size, relativeTo: textStyle)
    }

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size))
            .accessibilityHidden(true)
    }
}
