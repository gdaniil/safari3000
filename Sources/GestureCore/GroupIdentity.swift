import Foundation

/// Разделители между именем группы и остальным заголовком окна Safari
/// (например, `Работа — Заголовок страницы`).
public let groupTitleSeparators = [" — ", " – ", " - ", ": "]

/// Определяет индекс именованной группы по заголовку окна.
///
/// Имя подходит, если заголовок равен ему или начинается с него и одного из разделителей.
/// Из нескольких подходящих берётся самое длинное имя. Если самое длинное совпадение
/// неоднозначно (одинаковые имена в списке), результат nil. Нет совпадения — тоже nil:
/// это обычные вкладки профиля или неизвестная группа.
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

/// Итог проверки заголовка после нажатия команды.
public enum PressOutcome: Equatable, Sendable {
    /// Заголовок указывает на целевую группу.
    case reached
    /// Заголовок всё ещё указывает на исходную группу: Safari мог не успеть обновиться.
    case pending
    /// Заголовок не совпал ни с исходной, ни с целевой группой: порядок или имена устарели.
    case inconsistent
}

public func pressOutcome(title: String?, names: [String], origin: Int, target: Int) -> PressOutcome {
    let match = matchGroup(title: title ?? "", names: names)
    if match == target { return .reached }
    if match == origin { return .pending }
    return .inconsistent
}

/// Результат поиска текущей группы по кэшу порядка и заголовку окна.
public enum GroupCacheLookup: Equatable, Sendable {
    case match(Int)
    /// Кэша нет.
    case empty
    /// Кэш помечен возможно устаревшим: порядку доверять нельзя.
    case stale
    /// Заголовок не совпал ни с одним именем: обычные вкладки, переименованная или неизвестная группа.
    case noMatch
}

/// Откуда взят порядок в кэше. Сайдбар авторитетен: меню селектора его не перезаписывает.
public enum GroupOrderSource: String, Equatable, Sendable {
    case sidebar
    case picker
}

/// Кэш порядка именованных групп. Чистое значение без хранилища и AX.
public struct GroupOrderCache: Equatable, Sendable {
    public private(set) var names: [String]
    public private(set) var isStale: Bool
    public private(set) var source: GroupOrderSource?

    public init(names: [String] = [], isStale: Bool = false, source: GroupOrderSource? = nil) {
        self.names = names
        self.isStale = isStale
        self.source = source
    }

    /// Восстановление из сохранённых значений. Кэш без источника (записан старой версией)
    /// или с именем «New …» (команда меню, а не группа) отбрасывается.
    public static func restored(names: [String], sourceRawValue: String?) -> GroupOrderCache {
        guard let raw = sourceRawValue, let source = GroupOrderSource(rawValue: raw),
              !names.contains(where: { $0.hasPrefix("New ") }) else { return GroupOrderCache() }
        var cache = GroupOrderCache()
        cache.update(names: names, source: source)
        return cache
    }

    /// Принимает полный список. Сайдбар всегда перезаписывает кэш. Меню селектора не трогает
    /// кэш, взятый из сайдбара (если список совпал по порядку, лишь снимает «устарел»).
    /// Пустой список или повторяющиеся имена сбрасывают кэш.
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

    /// Порядок мог измениться; до следующего полного чтения кэш не используется.
    public mutating func markStale() {
        guard !names.isEmpty else { return }
        isStale = true
    }

    public mutating func invalidate() {
        names = []
        isStale = false
        source = nil
    }

    /// Учитывает итог нажатия: несовпадение заголовка с исходной и целевой группами
    /// означает возможное устаревание кэша. Ожидание (`pending`) кэш не трогает.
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

/// Сводит чтение меню селектора с кэшем. Если в кэше есть список из сайдбара, меню нужно
/// только ради отмеченного заголовка: он обязан найтись в списке сайдбара. nil — не найден.
/// Без кэша из сайдбара чтение меню возвращается как есть.
public func mergePickerReading(_ reading: PickerGroupReading, cache: GroupOrderCache) -> PickerGroupReading? {
    guard cache.source == .sidebar, !cache.names.isEmpty else { return reading }
    guard let selected = reading.selectedIndex else {
        return PickerGroupReading(names: cache.names, selectedIndex: nil)
    }
    guard let index = cache.names.firstIndex(of: reading.names[selected]) else { return nil }
    return PickerGroupReading(names: cache.names, selectedIndex: index)
}

/// Пункт меню селектора групп в виде, независимом от AX.
public struct PickerMenuItem: Equatable, Sendable {
    public var title: String
    public var isMarked: Bool
    public var isEnabled: Bool
    public var hasSubmenu: Bool
    public var hasShortcut: Bool
    /// Разделитель: AXMenuItem с пустым заголовком или элемент с ролью/подролью separator.
    /// Пункт с пустым заголовком тоже считается разделителем.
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
    /// Именованные группы в порядке меню.
    public let names: [String]
    /// nil — отметка стоит не на именованной группе или отсутствует.
    public let selectedIndex: Int?

    public init(names: [String], selectedIndex: Int?) {
        self.names = names
        self.selectedIndex = selectedIndex
    }
}

private func isUngroupedEntryTitle(_ title: String, profileNames: Set<String>) -> Bool {
    profileNames.contains(title) || title.range(of: #"^[0-9]+ Tabs?$"#, options: .regularExpression) != nil
}

/// Отделяет именованные группы от записи обычных вкладок и команд меню селектора.
///
/// Правила:
/// - пустые заголовки и разделители пропускаются (и делят меню на секции);
/// - первый непустой включённый пункт меню — запись обычных вкладок (в Safari она названа
///   по вкладке, например «Start Page»), а не группа; так же исключаются `^[0-9]+ Tabs?$`
///   и имена профилей из `profileNames`;
/// - любой пункт, заголовок которого начинается с «New », — команда (New Empty Tab Group,
///   New Tab Group with N Tabs, New <Profile> Window, New Private Window…). Побочный эффект:
///   группа, чьё имя начинается с «New », не распознаётся;
/// - отключённые, с подменю, с сочетанием клавиш, оканчивающиеся «…» — тоже не группы;
/// - если в меню есть разделители, берётся одна секция сразу после секции с записью обычных
///   вкладок; если в ней нет кандидатов (неоднозначно) — весь отфильтрованный список.
/// Отметка на записи обычных вкладок даёт `selectedIndex == nil`.
/// Неоднозначность (несколько отметок, повторяющиеся имена, нет групп) даёт nil.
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
