import ApplicationServices
import Foundation
import GestureCore

/// Откуда взят порядок именованных групп и текущая группа.
enum GroupSource: String {
    /// Штатная боковая панель (`LibraryView`).
    case sidebar
    /// Кэш порядка и заголовок окна.
    case titleCache
    /// Меню селектора групп в тулбаре, открытое программно и сразу закрытое.
    case picker

    var label: String {
        switch self {
        case .sidebar: "Sidebar"
        case .titleCache: "cache + window title"
        case .picker: "Tab Group picker"
        }
    }
}

struct ResolvedGroups {
    let state: SafariNamedGroupState
    let source: GroupSource
}

enum SafariSpacesSettings {
    static let readPickerKey = "readTabGroupPickerWhenSidebarClosed"

    /// Источник 3. По умолчанию включён.
    static var readPickerWhenSidebarClosed: Bool {
        get { UserDefaults.standard.object(forKey: readPickerKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: readPickerKey) }
    }
}

/// Общий кэш порядка именованных групп: память плюс UserDefaults (`namedGroupOrder`).
/// Флаг устаревания не сохраняется: после перезапуска первое нажатие всё равно проверяется заголовком.
@MainActor
enum SafariGroupOrderStore {
    private static let defaultsKey = "namedGroupOrder"
    private static let sourceKey = "namedGroupOrderSource"
    private static var current: GroupOrderCache?

    static var cache: GroupOrderCache {
        if let current { return current }
        let defaults = UserDefaults.standard
        let stored = defaults.stringArray(forKey: defaultsKey) ?? []
        let loaded = GroupOrderCache.restored(names: stored, sourceRawValue: defaults.string(forKey: sourceKey))
        if loaded.names.isEmpty, !stored.isEmpty {
            // Кэш старой версии или с командами меню вместо групп: удаляем.
            defaults.removeObject(forKey: defaultsKey)
            defaults.removeObject(forKey: sourceKey)
        }
        current = loaded
        return loaded
    }

    /// Сайдбар всегда обновляет кэш; меню селектора не перезаписывает кэш из сайдбара.
    static func update(names: [String], source: GroupOrderSource) {
        var next = cache
        next.update(names: names, source: source)
        store(next)
    }

    static func markStale() {
        var next = cache
        next.markStale()
        store(next)
    }

    static func apply(_ outcome: PressOutcome) {
        var next = cache
        next.apply(outcome)
        store(next)
    }

    private static func store(_ next: GroupOrderCache) {
        let previous = cache
        current = next
        if previous.names != next.names || previous.source != next.source {
            if next.names.isEmpty {
                UserDefaults.standard.removeObject(forKey: defaultsKey)
                UserDefaults.standard.removeObject(forKey: sourceKey)
            } else {
                UserDefaults.standard.set(next.names, forKey: defaultsKey)
                UserDefaults.standard.set(next.source?.rawValue, forKey: sourceKey)
            }
        }
    }
}

/// Заголовок окна Safari; фоновое окно читается без подъёма.
@MainActor
func safariWindowTitle(_ window: AXUIElement) -> String? {
    AX.string(window, kAXTitleAttribute)
}

/// Источники 1 и 2: чтения, которым не нужно поднимать окно.
/// Источник 1 (Sidebar) имеет приоритет и обновляет кэш; источник 2 берёт порядок из кэша,
/// а текущую группу из заголовка окна. Если ни один не даёт ответа, возвращает nil.
@MainActor
func resolveGroupsWithoutRaising(in window: AXUIElement) -> ResolvedGroups? {
    if let sidebar = namedSafariGroups(in: window) {
        SafariGroupOrderStore.update(names: sidebar.names, source: .sidebar)
        return ResolvedGroups(state: sidebar, source: .sidebar)
    }
    let cache = SafariGroupOrderStore.cache
    if case .match(let index) = cache.lookup(title: safariWindowTitle(window)) {
        return ResolvedGroups(state: SafariNamedGroupState(names: cache.names, selectedIndex: index), source: .titleCache)
    }
    return nil
}

/// Почему источники 1 и 2 не сработали (для диагностики и сообщений).
@MainActor
func describeUnresolvedGroups(in window: AXUIElement) -> String {
    switch SafariGroupOrderStore.cache.lookup(title: safariWindowTitle(window)) {
    case .empty: "Sidebar is closed and the group order cache is empty."
    case .stale: "Sidebar is closed and the group order cache may be stale."
    case .noMatch: "Sidebar is closed and the window title matches no cached group (ungrouped tabs or an unknown group)."
    case .match: "Sidebar is closed."
    }
}

/// Полная цепочка: Sidebar, кэш + заголовок и, если разрешено, меню селектора.
/// Источник 3 требует, чтобы `window` уже было главным окном; завершение приходит асинхронно.
@MainActor
func resolveNamedGroups(
    in window: AXUIElement,
    allowPicker: Bool,
    isSessionActive: @escaping @MainActor () -> Bool = { true },
    completion: @escaping @MainActor (SafariGroupResolution) -> Void
) {
    if let resolved = resolveGroupsWithoutRaising(in: window) {
        completion(.resolved(resolved))
        return
    }
    guard allowPicker else {
        completion(.unavailable(describeUnresolvedGroups(in: window)))
        return
    }
    readGroupsFromPicker(in: window, isSessionActive: isSessionActive) { outcome in
        switch outcome {
        case .read(let state): completion(.resolved(ResolvedGroups(state: state, source: .picker)))
        case .notInNamedGroup: completion(.notInNamedGroup)
        case .unavailable(let reason): completion(.unavailable(reason))
        }
    }
}

enum SafariGroupResolution {
    case resolved(ResolvedGroups)
    /// Список групп получен, но текущие вкладки не принадлежат именованной группе.
    case notInNamedGroup
    case unavailable(String)
}
