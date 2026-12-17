import AppKit
import ApplicationServices
import GestureCore

enum TabGroupMenuAttempt {
    case unavailable(String)
    case rejected(Int32)
    case accepted
}

/// Команды меню действуют на главное окно Safari. Если нужное окно не в фокусе,
/// поднимает его и ждёт (опрос на main run loop, до ~300 мс), пока оно станет focused.
/// `completion` получает nil при успехе или причину отказа.
@MainActor
func makeSafariWindowMain(_ window: AXUIElement, completion: @escaping @MainActor (String?) -> Void) {
    guard let safari = frontmostSafari(), AX.role(window) == "AXWindow" else {
        completion("Safari is no longer foreground or the window is gone.")
        return
    }
    let app = AX.safariApplication(pid: safari.processIdentifier)
    @MainActor func isFocused() -> Bool {
        AX.element(app, kAXFocusedWindowAttribute).map { CFEqual($0, window) } ?? false
    }
    if isFocused() { completion(nil); return }
    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
    AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    @MainActor func poll(_ remaining: Int) {
        if isFocused() {
            completion(nil)
        } else if remaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(30)) { poll(remaining - 1) }
        } else {
            completion("Safari window could not be brought to the front.")
        }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(30)) { poll(9) }
}

/// Ищет пункт меню по `AXMenuItemCmdVirtualKey` (125 вперёд, 126 назад) среди пунктов
/// первого уровня верхних меню; английские названия используются только как подсказка.
@MainActor
private func findTabGroupCommand(
    _ direction: SwipeDirection, menuBar: AXUIElement
) -> (command: AXUIElement?, failure: String?) {
    let wanted = direction == .next ? "Go To Next Tab Group" : "Go To Previous Tab Group"
    let virtualKey = direction == .next ? 125 : 126
    var matches: [(item: AXUIElement, inWindowMenu: Bool)] = []
    var scanned = 0
    for topItem in AX.children(menuBar).prefix(20) where AX.role(topItem) == "AXMenuBarItem" {
        let isWindowMenu = AX.string(topItem, kAXTitleAttribute) == "Window"
        for menu in AX.children(topItem).filter({ AX.role($0) == "AXMenu" }) {
            let items = AX.children(menu)
            scanned += items.count
            guard items.count <= 200, scanned <= 800 else { return (nil, "Menu bar exceeds diagnostic limit.") }
            for item in items where AX.int(item, "AXMenuItemCmdVirtualKey") == virtualKey {
                if AX.role(item) == "AXMenuItem" { matches.append((item, isWindowMenu)) }
            }
        }
    }
    let windowMatches = matches.filter { $0.inWindowMenu }
    let pool = windowMatches.isEmpty ? matches : windowMatches
    if pool.count == 1 { return (pool[0].item, nil) }
    let titled = pool.filter { AX.string($0.item, kAXTitleAttribute) == wanted }
    if titled.count == 1 { return (titled[0].item, nil) }
    return (nil, "Could not identify one verified group command.")
}

/// Нажимает команду смены группы. Окно `window` должно быть focused (см. `makeSafariWindowMain`).
@MainActor
func pressSafariTabGroupMenuCommand(
    _ direction: SwipeDirection,
    in window: AXUIElement,
    shouldPress: () -> Bool = { true }
) -> TabGroupMenuAttempt {
    guard let safari = frontmostSafari() else { return .unavailable("Safari is no longer foreground.") }
    let app = AX.safariApplication(pid: safari.processIdentifier)
    guard AX.role(window) == "AXWindow",
          let focused = AX.element(app, kAXFocusedWindowAttribute), CFEqual(focused, window),
          let bar = AX.element(app, kAXMenuBarAttribute) else {
        return .unavailable("Target window or menu bar unavailable.")
    }
    let lookup = findTabGroupCommand(direction, menuBar: bar)
    guard let command = lookup.command else { return .unavailable(lookup.failure ?? "Group command unavailable.") }
    var actions: CFArray?
    guard AXUIElementCopyActionNames(command, &actions) == .success,
          (actions as? [String])?.contains(kAXPressAction) == true,
          AX.bool(command, kAXEnabledAttribute) == true,
          frontmostSafari()?.processIdentifier == safari.processIdentifier,
          let current = AX.element(app, kAXFocusedWindowAttribute), CFEqual(window, current)
    else { return .unavailable("Command disabled or focused window changed.") }
    guard shouldPress() else {
        return .unavailable("Named group order, selection, or session changed before AXPress.")
    }
    let action = AXUIElementPerformAction(command, kAXPressAction as CFString)
    return action == .success ? .accepted : .rejected(action.rawValue)
}
