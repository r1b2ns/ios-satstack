import WidgetKit

// MARK: - Protocol

/// Asks WidgetKit to rebuild the home screen widgets, e.g. after a setting they
/// display changed in the app.
protocol WidgetTimelineReloading {
    func reloadAllTimelines()
}

// MARK: - WidgetKit implementation

/// Reloads every widget timeline of the app through `WidgetCenter`.
struct WidgetCenterTimelineReloader: WidgetTimelineReloading {

    func reloadAllTimelines() {
        WidgetCenter.shared.reloadAllTimelines()
        Log.print.info("[Widgets] Reloading all widget timelines.")
    }
}
