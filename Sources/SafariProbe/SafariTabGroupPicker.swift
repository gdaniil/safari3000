import AppKit
import ApplicationServices
import CoreGraphics
import GestureCore

enum SafariPickerOutcome {
    case read(SafariNamedGroupState)
    /// Порядок прочитан, но отметка не на именованной группе (обычные вкладки или отметки нет).
    case notInNamedGroup
    case unavailable(String)
}

private let pickerIdentifierPrefix = "TabGroupPickerButton?TabGroup="
private let pickerMenuItemLimit = 300
private let pickerAppearPollSteps = 5          // 5 x 30 мс = 150 мс
private let pickerPollInterval: DispatchTimeInterval = .milliseconds(30)

/// Кнопка селектора групп в тулбаре окна: единственный AXMenuButton с нужным идентификатором.
@MainActor
func safariTabGroupPicker(in window: AXUIElement) -> AXUIElement? {
    let toolbars = AX.children(window).filter { AX.role($0) == "AXToolbar" }
    guard toolbars.count == 1 else { return nil }
    let direct = AX.children(toolbars[0])
    let nested = direct.filter { AX.role($0) == "AXGroup" }.flatMap { AX.children($0) }
    let pickers = (direct + nested).filter {
        AX.role($0) == "AXMenuButton" && (AX.identifier($0)?.hasPrefix(pickerIdentifierPrefix) ?? false)
    }
    return pickers.count == 1 ? pickers[0] : nil
}

/// Открытое меню селектора. Основной признак — `AXShownMenuUIElement`.
/// Дочерний AXMenu используется только если его не было до нажатия (`allowChildFallback`).
@MainActor
private func openPickerMenu(of picker: AXUIElement, allowChildFallback: Bool) -> AXUIElement? {
    if let shown = AX.element(picker, kAXShownMenuUIElementAttribute), !AX.children(shown).isEmpty { return shown }
    guard allowChildFallback else { return nil }
    return AX.children(picker).first { AX.role($0) == "AXMenu" && !AX.children($0).isEmpty }
}

@MainActor
private func readPickerItems(in menu: AXUIElement) -> [PickerMenuItem]? {
    let children = AX.children(menu)
    guard !children.isEmpty, children.count <= pickerMenuItemLimit else { return nil }
    return children.map { node in
        let isItem = AX.role(node) == "AXMenuItem"
        let title = isItem ? (AX.string(node, kAXTitleAttribute) ?? "") : ""
        let subrole = AX.string(node, kAXSubroleAttribute) ?? ""
        let role = AX.role(node) ?? ""
        let isSeparator = role.contains("Separator") || subrole.contains("Separator")
            || (isItem && title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let shortcut = (AX.string(node, "AXMenuItemCmdChar") ?? "").isEmpty == false
            || AX.int(node, "AXMenuItemCmdVirtualKey") != nil
        return PickerMenuItem(
            title: title,
            isMarked: isItem && AX.string(node, kAXMenuItemMarkCharAttribute) == "✓",
            isEnabled: AX.bool(node, kAXEnabledAttribute) != false,
            hasSubmenu: AX.children(node).contains { AX.role($0) == "AXMenu" },
            hasShortcut: shortcut,
            isSeparator: isSeparator
        )
    }
}

private func postEscape(toPid pid: pid_t) {
    guard let down = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: false) else { return }
    down.postToPid(pid)
    up.postToPid(pid)
}

/// Закрывает меню: `AXCancel`; если действие не принято или меню осталось открытым, Escape в Safari.
/// Опрос на main run loop, до ~120 мс. `completion(true)` — меню закрыто.
@MainActor
private func closePickerMenu(
    _ menu: AXUIElement, picker: AXUIElement, allowChildFallback: Bool, pid: pid_t,
    completion: @escaping @MainActor (Bool) -> Void
) {
    var escaped = false
    if AXUIElementPerformAction(menu, kAXCancelAction as CFString) != .success {
        postEscape(toPid: pid)
        escaped = true
    }
    @MainActor func check(_ step: Int) {
        if openPickerMenu(of: picker, allowChildFallback: allowChildFallback) == nil {
            completion(true)
            return
        }
        guard step < 4 else { completion(false); return }
        if !escaped {
            postEscape(toPid: pid)
            escaped = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + pickerPollInterval) { check(step + 1) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + pickerPollInterval) { check(0) }
}

/// Источник 3. Окно `window` уже должно быть главным (focused).
/// Нажимает селектор, читает пункты, сразу закрывает меню и обновляет кэш порядка.
/// Меню на мгновение появляется на экране; команда смены группы не нажимается,
/// пока меню не закрыто.
@MainActor
func readGroupsFromPicker(
    in window: AXUIElement,
    isSessionActive: @escaping @MainActor () -> Bool = { true },
    completion: @escaping @MainActor (SafariPickerOutcome) -> Void
) {
    guard let safari = frontmostSafari(), AX.role(window) == "AXWindow" else {
        completion(.unavailable("Safari is no longer foreground or the window is gone."))
        return
    }
    let pid = safari.processIdentifier
    let app = AX.safariApplication(pid: pid)
    guard let focused = AX.element(app, kAXFocusedWindowAttribute), CFEqual(focused, window) else {
        completion(.unavailable("The target window is not the main window."))
        return
    }
    guard let picker = safariTabGroupPicker(in: window) else {
        completion(.unavailable("Tab Group picker not found in the toolbar."))
        return
    }
    guard AX.element(picker, kAXShownMenuUIElementAttribute) == nil else {
        completion(.unavailable("Tab Group picker is already open."))
        return
    }
    let childMenuExisted = AX.children(picker).contains { AX.role($0) == "AXMenu" }
    let allowChild = !childMenuExisted
    guard isSessionActive() else { return }
    let press = AXUIElementPerformAction(picker, kAXPressAction as CFString)
    // Safari может держать вызов, пока меню открыто; тайм-аут AX не означает, что меню не открылось.
    guard press == .success || press == .cannotComplete else {
        completion(.unavailable("AXPress on the Tab Group picker returned error \(press.rawValue)."))
        return
    }

    @MainActor func finish(_ outcome: SafariPickerOutcome, menu: AXUIElement) {
        closePickerMenu(menu, picker: picker, allowChildFallback: allowChild, pid: pid) { closed in
            guard closed else {
                completion(.unavailable("Tab Group picker menu could not be closed."))
                return
            }
            guard isSessionActive() else { return }
            completion(outcome)
        }
    }

    @MainActor func poll(_ remaining: Int) {
        if let menu = openPickerMenu(of: picker, allowChildFallback: allowChild) {
            guard let items = readPickerItems(in: menu) else {
                finish(.unavailable("Tab Group picker menu is empty or exceeds \(pickerMenuItemLimit) items."), menu: menu)
                return
            }
            guard let reading = classifyPickerItems(items) else {
                finish(.unavailable("Tab Group picker menu is ambiguous."), menu: menu)
                return
            }
            // Список из сайдбара авторитетен: меню нужно только ради отмеченного заголовка.
            guard let merged = mergePickerReading(reading, cache: SafariGroupOrderStore.cache) else {
                finish(.unavailable("The Tab Group picker's selected group is not in the Sidebar group list."), menu: menu)
                return
            }
            SafariGroupOrderStore.update(names: reading.names, source: .picker)
            guard let index = merged.selectedIndex else {
                finish(.notInNamedGroup, menu: menu)
                return
            }
            if let title = safariWindowTitle(window), let matched = matchGroup(title: title, names: merged.names),
               matched != index {
                finish(.unavailable("Picker selection disagrees with the window title."), menu: menu)
                return
            }
            finish(.read(SafariNamedGroupState(names: merged.names, selectedIndex: index)), menu: menu)
        } else if remaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + pickerPollInterval) { poll(remaining - 1) }
        } else {
            completion(.unavailable("Tab Group picker menu did not appear."))
            // Меню могло открыться с опозданием; не оставляем его висеть.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
                if let late = openPickerMenu(of: picker, allowChildFallback: allowChild) {
                    closePickerMenu(late, picker: picker, allowChildFallback: allowChild, pid: pid) { _ in }
                }
            }
        }
    }
    poll(pickerAppearPollSteps)
}
