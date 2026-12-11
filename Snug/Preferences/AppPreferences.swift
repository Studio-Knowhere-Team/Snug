import Foundation

/// User preferences, backed by `UserDefaults`.
///
/// The values are stored properties so `@Observable` tracks them: a SwiftUI
/// view that reads `isAutoHide` re-renders when it changes (the "Collapse
/// after" picker appears as soon as auto-collapse is switched on). A
/// computed property reading `UserDefaults` directly is invisible to
/// Observation, so the Settings form would only catch up on an unrelated
/// redraw. Each `didSet` writes the new value straight back to defaults.
@MainActor
@Observable
final class AppPreferences {
    static let shared = AppPreferences()

    /// Callback for AppKit code that needs to react to preference changes.
    /// Single-subscriber by design — the status bar controller owns this
    /// slot. Assigning here silently displaces any previous observer; if a
    /// second subscriber is ever needed, replace this with NotificationCenter
    /// or a callback list.
    @ObservationIgnored var onPreferencesChanged: (() -> Void)?

    var isAutoHide: Bool {
        didSet {
            UserDefaults.standard.set(isAutoHide, forKey: Keys.isAutoHide)
            onPreferencesChanged?()
        }
    }

    var autoHideInterval: AutoHideInterval {
        didSet {
            UserDefaults.standard.set(autoHideInterval.rawValue, forKey: Keys.autoHideInterval)
            onPreferencesChanged?()
        }
    }

    var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    private init() {
        let defaults = UserDefaults.standard
        isAutoHide = defaults.bool(forKey: Keys.isAutoHide)
        // A missing or unknown raw value (e.g. the removed 15-second option)
        // falls back to the default interval rather than the first case.
        if defaults.object(forKey: Keys.autoHideInterval) != nil,
           let stored = AutoHideInterval(rawValue: defaults.integer(forKey: Keys.autoHideInterval)) {
            autoHideInterval = stored
        } else {
            autoHideInterval = .tenSeconds
        }
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
    }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Keys.isAutoHide: false,
            Keys.autoHideInterval: AutoHideInterval.tenSeconds.rawValue,
            Keys.hasCompletedOnboarding: false,
        ])
    }

    enum Keys {
        static let isAutoHide = "isAutoHide"
        static let autoHideInterval = "numberOfSecondForAutoHide"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
    }
}
