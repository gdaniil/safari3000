import Foundation

/// The app's user settings (UserDefaults).
enum AppSettings {
    static var expandTabsOnHover: Bool {
        get { UserDefaults.standard.bool(forKey: "expandTabsOnHover") }
        set { UserDefaults.standard.set(newValue, forKey: "expandTabsOnHover") }
    }

    static let showGroupNameKey = "showGroupNameNearCursor"
    static let onboardingCompletedKey = "onboardingCompleted"

    /// Show the group name next to the cursor. On by default.
    static var showGroupNameNearCursor: Bool {
        get { UserDefaults.standard.object(forKey: showGroupNameKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: showGroupNameKey) }
    }

    /// Whether first launch (the permissions window) has been completed.
    static var onboardingCompleted: Bool {
        get { UserDefaults.standard.object(forKey: onboardingCompletedKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: onboardingCompletedKey) }
    }
}

/// App state for the settings window; updated by the delegate.
@MainActor
final class AppStatusModel: ObservableObject {
    static let shared = AppStatusModel()

    @Published var statusText: String = ""
    @Published var isRunning: Bool = false
    @Published var isPaused: Bool = false
    @Published var unavailableShortcuts: [SafariShortcut] = []
    var togglePause: () -> Void = {}
}

extension Notification.Name {
    /// Posted when the settings window changes flags (picker reading, group name near cursor).
    static let appSettingsDidChange = Notification.Name("appSettingsDidChange")
}
