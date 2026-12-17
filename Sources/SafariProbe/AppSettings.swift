import Foundation

/// Пользовательские настройки приложения (UserDefaults).
enum AppSettings {
    static let showGroupNameKey = "showGroupNameNearCursor"
    static let onboardingCompletedKey = "onboardingCompleted"

    /// Показывать название группы рядом с курсором. По умолчанию включено.
    static var showGroupNameNearCursor: Bool {
        get { UserDefaults.standard.object(forKey: showGroupNameKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: showGroupNameKey) }
    }

    /// Пройден ли первый запуск (окно с разрешениями).
    static var onboardingCompleted: Bool {
        get { UserDefaults.standard.object(forKey: onboardingCompletedKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: onboardingCompletedKey) }
    }
}

/// Состояние приложения для окна настроек; обновляется делегатом.
@MainActor
final class AppStatusModel: ObservableObject {
    static let shared = AppStatusModel()

    @Published var statusText: String = ""
    @Published var isRunning: Bool = false
    @Published var isPaused: Bool = false
    var togglePause: () -> Void = {}
}

extension Notification.Name {
    /// Отправляется, когда окно настроек меняет флаги (горячая клавиша, чтение пикера, название группы у курсора).
    static let appSettingsDidChange = Notification.Name("appSettingsDidChange")
}
