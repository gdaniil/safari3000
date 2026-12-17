import ApplicationServices
import Foundation
import GestureCore

/// Where the named group order and the current group came from.
enum GroupSource: String {
    /// Safari's sidebar (`LibraryView`).
    case sidebar
    /// Cached order and the window title.
    case titleCache
    /// The group picker menu in the toolbar, opened programmatically and closed right away.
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

enum Safari3000Settings {
    static let readPickerKey = "readTabGroupPickerWhenSidebarClosed"

    /// Source 3. On by default.
    static var readPickerWhenSidebarClosed: Bool {
        get { UserDefaults.standard.object(forKey: readPickerKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: readPickerKey) }
    }
}

/// Shared cache of the named group order: in memory plus UserDefaults (`namedGroupOrder`).
/// The out-of-date flag isn't saved: after a restart, the first press is checked against the title anyway.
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
            // A cache from an older version, or with menu commands instead of groups: remove it.
            defaults.removeObject(forKey: defaultsKey)
            defaults.removeObject(forKey: sourceKey)
        }
        current = loaded
        return loaded
    }

    /// The sidebar always updates the cache; the picker menu doesn't overwrite a sidebar cache.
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

/// A Safari window's title; a background window is read without raising it.
@MainActor
func safariWindowTitle(_ window: AXUIElement) -> String? {
    AX.string(window, kAXTitleAttribute)
}

/// Sources 1 and 2: reads that don't need to raise the window.
/// Source 1 (Sidebar) takes priority and updates the cache; source 2 takes the order from the cache
/// and the current group from the window title. If neither gives an answer, returns nil.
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

/// Why sources 1 and 2 didn't work (for diagnostics and messages).
@MainActor
func describeUnresolvedGroups(in window: AXUIElement) -> String {
    switch SafariGroupOrderStore.cache.lookup(title: safariWindowTitle(window)) {
    case .empty: "Sidebar is closed and the group order cache is empty."
    case .stale: "Sidebar is closed and the group order cache may be stale."
    case .noMatch: "Sidebar is closed and the window title matches no cached group (ungrouped tabs or an unknown group)."
    case .match: "Sidebar is closed."
    }
}

/// The full chain: Sidebar, cache + title and, if allowed, the picker menu.
/// Source 3 requires `window` to already be the main window; completion arrives asynchronously.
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
    /// The group list was read, but the current tabs don't belong to a named group.
    case notInNamedGroup
    case unavailable(String)
}
