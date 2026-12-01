import Foundation

// MARK: - Protocol

/// Persisted preferences the Home screen reads and writes.
protocol HomePreferencesStoring {

    /// The saved widget layout, or `nil` when none was saved yet.
    func loadActiveWidgets() -> [WidgetConfiguration]?

    /// Saves the widget layout.
    func saveActiveWidgets(_ widgets: [WidgetConfiguration])

    /// The fiat currency chosen in Settings.
    var preferredFiatCurrency: FiatCurrency { get }
}

// MARK: - UserDefaults implementation

/// `HomePreferencesStoring` backed by `UserDefaults`, using the same keys and encoding
/// as earlier builds so saved layouts keep working. The preferred currency is the one
/// Settings writes (and mirrors to the App Group for the widget extension).
struct UserDefaultsHomePreferences: HomePreferencesStoring {

    /// Key of the JSON-encoded widget layout.
    static let activeWidgetsKey = "home_active_widgets"

    private let defaults: UserDefaults
    private let storage: KeyStorable

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.storage = UserDefaultsStorable(defaults: defaults)
    }

    func loadActiveWidgets() -> [WidgetConfiguration]? {
        storage.object(forKey: Self.activeWidgetsKey)
    }

    func saveActiveWidgets(_ widgets: [WidgetConfiguration]) {
        storage.setObject(widgets, forKey: Self.activeWidgetsKey)
    }

    var preferredFiatCurrency: FiatCurrency {
        defaults.preferredFiatCurrency
    }
}
