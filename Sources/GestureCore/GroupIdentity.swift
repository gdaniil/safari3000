import Foundation

/// Separators between the group name and the rest of a Safari window title
/// (for example, `Work — Page Title`).
public let groupTitleSeparators = [" — ", " – ", " - ", ": "]

/// Finds the index of the named group from the window title.
///
/// A name matches if the title equals it or starts with it followed by one of the separators.
/// Of several matches, the longest name wins. If the longest match
/// is ambiguous (duplicate names in the list), the result is nil. No match is also nil:
/// that means the profile's ungrouped tabs or an unknown group.
public func matchGroup(title: String, names: [String]) -> Int? {
    var best: (index: Int, length: Int)?
    var ambiguous = false
    for (index, name) in names.enumerated() where !name.isEmpty {
        let matches = title == name || groupTitleSeparators.contains { title.hasPrefix(name + $0) }
        guard matches else { continue }
        let length = name.count
        if let current = best {
            if length > current.length {
                best = (index, length)
                ambiguous = false
            } else if length == current.length {
                ambiguous = true
            }
        } else {
            best = (index, length)
        }
    }
    return ambiguous ? nil : best?.index
}

/// Outcome of checking the title after pressing the command.
public enum PressOutcome: Equatable, Sendable {
    /// The title points to the target group.
    case reached
    /// The title still points to the source group: Safari may not have updated yet.
    case pending
    /// The title matches neither the source nor the target group: the order or names are out of date.
    case inconsistent
}

/// `origin == nil` means the press started from the ungrouped tabs (a title that matches no name).
public func pressOutcome(title: String?, names: [String], origin: Int?, target: Int) -> PressOutcome {
    let match = matchGroup(title: title ?? "", names: names)
    if match == target { return .reached }
    if match == origin { return .pending }
    return .inconsistent
}

/// Result of finding the current group from the cached order and the window title.
public enum GroupCacheLookup: Equatable, Sendable {
    case match(Int)
    /// There is no cache.
    case empty
    /// The cache is marked possibly out of date: its order can't be trusted.
    case stale
    /// The title matches no name: ungrouped tabs, or a renamed or unknown group.
    case noMatch
}

/// Where the cached order came from. The sidebar is authoritative: the picker menu doesn't overwrite it.
public enum GroupOrderSource: String, Equatable, Sendable {
    case sidebar
    case picker
}

/// Cache of the named group order. A plain value with no storage or AX.
public struct GroupOrderCache: Equatable, Sendable {
    public private(set) var names: [String]
    public private(set) var isStale: Bool
    public private(set) var source: GroupOrderSource?

    public init(names: [String] = [], isStale: Bool = false, source: GroupOrderSource? = nil) {
        self.names = names
        self.isStale = isStale
        self.source = source
    }

    /// Restores from saved values. A cache with no source (written by an older version)
    /// or with a "New …" name (a menu command, not a group) is discarded.
    public static func restored(names: [String], sourceRawValue: String?) -> GroupOrderCache {
        guard let raw = sourceRawValue, let source = GroupOrderSource(rawValue: raw),
              !names.contains(where: { $0.hasPrefix("New ") }) else { return GroupOrderCache() }
        var cache = GroupOrderCache()
        cache.update(names: names, source: source)
        return cache
    }

    /// Accepts a full list. The sidebar always overwrites the cache. The picker menu doesn't touch
    /// a cache taken from the sidebar (if the list matches in order, it only clears "out of date").
    /// An empty list or duplicate names reset the cache.
    public mutating func update(names newNames: [String], source newSource: GroupOrderSource = .sidebar) {
        if newSource == .picker, source == .sidebar, !names.isEmpty {
            if newNames == names { isStale = false }
            return
        }
        guard !newNames.isEmpty,
              !newNames.contains(where: { $0.isEmpty }),
              Set(newNames).count == newNames.count else {
            invalidate()
            return
        }
        names = newNames
        source = newSource
        isStale = false
    }

    /// The order may have changed; the cache isn't used until the next full read.
    public mutating func markStale() {
        guard !names.isEmpty else { return }
        isStale = true
    }

    public mutating func invalidate() {
        names = []
        isStale = false
        source = nil
    }

    /// Takes the press outcome into account: a title that matches neither the source nor the target group
    /// means the cache may be out of date. Waiting (`pending`) leaves the cache alone.
    public mutating func apply(_ outcome: PressOutcome) {
        if outcome == .inconsistent { markStale() }
    }

    public func lookup(title: String?) -> GroupCacheLookup {
        guard !names.isEmpty else { return .empty }
        guard !isStale else { return .stale }
        guard let title, let index = matchGroup(title: title, names: names) else { return .noMatch }
        return .match(index)
    }
}

/// Reconciles a picker menu read with the cache. If the cache holds a list from the sidebar, the menu is needed
/// only for the checked title, which must be found in the sidebar list. nil means not found.
/// Without a sidebar cache, the menu read is returned as is.
public func mergePickerReading(_ reading: PickerGroupReading, cache: GroupOrderCache) -> PickerGroupReading? {
    guard cache.source == .sidebar, !cache.names.isEmpty else { return reading }
    guard let selected = reading.selectedIndex else {
        return PickerGroupReading(names: cache.names, selectedIndex: nil)
    }
    guard let index = cache.names.firstIndex(of: reading.names[selected]) else { return nil }
    return PickerGroupReading(names: cache.names, selectedIndex: index)
}

/// A group picker menu item in an AX-independent form.
public struct PickerMenuItem: Equatable, Sendable {
    public var title: String
    public var isMarked: Bool
    public var isEnabled: Bool
    public var hasSubmenu: Bool
    public var hasShortcut: Bool
    /// Separator: an AXMenuItem with an empty title, or an element with a separator role/subrole.
    /// An item with an empty title also counts as a separator.
    public var isSeparator: Bool

    public init(title: String, isMarked: Bool = false, isEnabled: Bool = true,
                hasSubmenu: Bool = false, hasShortcut: Bool = false, isSeparator: Bool = false) {
        self.isSeparator = isSeparator
        self.title = title
        self.isMarked = isMarked
        self.isEnabled = isEnabled
        self.hasSubmenu = hasSubmenu
        self.hasShortcut = hasShortcut
    }
}

public struct PickerGroupReading: Equatable, Sendable {
    /// Named groups in menu order.
    public let names: [String]
    /// nil means the checkmark isn't on a named group, or there is none.
    public let selectedIndex: Int?

    public init(names: [String], selectedIndex: Int?) {
        self.names = names
        self.selectedIndex = selectedIndex
    }
}

private func isUngroupedEntryTitle(_ title: String, profileNames: Set<String>) -> Bool {
    profileNames.contains(title) || title.range(of: #"^[0-9]+ Tabs?$"#, options: .regularExpression) != nil
}

/// Separates named groups from the ungrouped tabs entry and the picker menu's commands.
///
/// Rules:
/// - empty titles and separators are skipped (and split the menu into sections);
/// - the first non-empty enabled menu item is the ungrouped tabs entry (Safari names it
///   after a tab, for example "Start Page"), not a group; `^[0-9]+ Tabs?$`
///   and profile names from `profileNames` are excluded the same way;
/// - any item whose title starts with "New " is a command (New Empty Tab Group,
///   New Tab Group with N Tabs, New <Profile> Window, New Private Window…). Side effect:
///   a group whose name starts with "New " isn't recognized;
/// - disabled items, items with a submenu or a keyboard shortcut, and items ending in "…" aren't groups either;
/// - if the menu has separators, the one section right after the section with the ungrouped tabs
///   entry is used; if it has no candidates (ambiguous), the whole filtered list is used.
/// A checkmark on the ungrouped tabs entry gives `selectedIndex == nil`.
/// Ambiguity (several checkmarks, duplicate names, no groups) gives nil.
public func classifyPickerItems(_ items: [PickerMenuItem], profileNames: Set<String> = []) -> PickerGroupReading? {
    func isBlank(_ item: PickerMenuItem) -> Bool {
        item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    guard items.filter({ !isBlank($0) && $0.isMarked }).count <= 1 else { return nil }
    let ungroupedIndex = items.firstIndex { !isBlank($0) && !$0.isSeparator && $0.isEnabled }

    var section = 0
    var ungroupedSection = 0
    var hasSeparators = false
    var candidates: [(item: PickerMenuItem, section: Int)] = []
    for (index, item) in items.enumerated() {
        if item.isSeparator || isBlank(item) {
            hasSeparators = true
            section += 1
            continue
        }
        if index == ungroupedIndex { ungroupedSection = section; continue }
        let title = item.title
        guard item.isEnabled, !item.hasSubmenu, !item.hasShortcut,
              !title.hasSuffix("…"), !title.hasSuffix("..."),
              !title.hasPrefix("New "),
              !isUngroupedEntryTitle(title, profileNames: profileNames) else { continue }
        candidates.append((item, section))
    }
    var chosen = candidates
    if hasSeparators {
        let next = candidates.filter { $0.section == ungroupedSection + 1 }
        if !next.isEmpty { chosen = next }
    }
    let names = chosen.map(\.item.title)
    guard !names.isEmpty, Set(names).count == names.count else { return nil }
    return PickerGroupReading(names: names, selectedIndex: chosen.firstIndex { $0.item.isMarked })
}
