import SwiftUI

// MARK: - Style

/// Semantic text roles available in the app.
enum AppTextStyle {
    /// Screen-level titles.
    case largeTitle
    /// Section or card titles.
    case title
    /// Widget titles and list primary labels (semibold).
    case headline
    /// Supporting descriptions below a headline.
    case subheadline
    /// Default body copy.
    case body
    /// Small auxiliary text.
    case caption
    /// Extra-small badge labels.
    case caption2
    /// Fixed-width text for transaction IDs.
    case monospaced
    /// Large numeric display (e.g. Greed & Fear score).
    case scoreLarge
}

// MARK: - Color role

/// Semantic foreground color roles.
enum AppTextColor {
    case primary
    case secondary
    case tertiary
    case accent
    /// Use a fully custom color when semantic roles don't apply.
    case custom(Color)
}

// MARK: - View

/// A themed text view.
///
/// Reads font and color tokens from the active theme so that
/// typographic changes propagate automatically to every screen.
///
/// Like `Text`, a string literal is a localization key, while a `String` value
/// (a transaction ID, an amount, text that is already localized) is shown verbatim.
///
/// ```swift
/// AppText("Block Height", style: .headline)              // localized
/// AppText("\(count) conf.", style: .caption)            // localized, with a plural rule
/// AppText(txId, style: .monospaced, color: .secondary)   // verbatim
///     .lineLimit(1)
///     .truncationMode(.middle)
/// ```
struct AppText: View {

    private let text: Text
    private let style: AppTextStyle
    private let color: AppTextColor

    /// Point size of `.scoreLarge`: 48 at the default text size, scaled with Dynamic Type.
    @ScaledMetric(relativeTo: .largeTitle) private var scoreLargeSize: CGFloat = 48

    /// Localized text: `key` is looked up in the String Catalog.
    init(_ key: LocalizedStringKey, style: AppTextStyle = .body, color: AppTextColor = .primary) {
        self.init(text: Text(key), style: style, color: color)
    }

    /// Localized text from a resource built elsewhere (e.g. a view model).
    ///
    /// Disfavored so that a string literal resolves to the `LocalizedStringKey`
    /// initializer, as it does for `Text`.
    @_disfavoredOverload
    init(_ resource: LocalizedStringResource, style: AppTextStyle = .body, color: AppTextColor = .primary) {
        self.init(text: Text(resource), style: style, color: color)
    }

    /// Verbatim text: `content` is shown as is, without localization.
    ///
    /// Disfavored, like `Text.init<S: StringProtocol>(_:)`, so that a string literal is
    /// treated as a localization key instead of being shown verbatim.
    @_disfavoredOverload
    init<S: StringProtocol>(_ content: S, style: AppTextStyle = .body, color: AppTextColor = .primary) {
        self.init(text: Text(content), style: style, color: color)
    }

    private init(text: Text, style: AppTextStyle, color: AppTextColor) {
        self.text  = text
        self.style = style
        self.color = color
    }

    var body: some View {
        text
            .font(resolvedFont)
            .foregroundStyle(resolvedColor)
    }

    // MARK: - Resolved tokens

    private var resolvedFont: Font {
        switch style {
        case .largeTitle:  return .largeTitle
        case .title:       return .title
        case .headline:    return .headline
        case .subheadline: return .subheadline
        case .body:        return .body
        case .caption:     return .caption
        case .caption2:    return .caption2
        case .monospaced:  return .system(.footnote, design: .monospaced)
        case .scoreLarge:  return .system(size: scoreLargeSize, weight: .bold, design: .rounded)
        }
    }

    private var resolvedColor: Color {
        switch color {
        case .primary:          return .primary
        case .secondary:        return .secondary
        case .tertiary:         return Color(UIColor.tertiaryLabel)
        case .accent:           return .accentColor
        case .custom(let c):    return c
        }
    }
}
