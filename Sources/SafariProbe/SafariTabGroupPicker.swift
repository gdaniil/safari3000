import AppKit
import ApplicationServices
import CoreGraphics
import GestureCore

enum SafariPickerOutcome {
    case read(SafariNamedGroupState)
    /// The order was read, but the checkmark isn't on a named group (ungrouped tabs, or no checkmark).
    case notInNamedGroup(names: [String])
    case unavailable(String)
}

private let pickerIdentifierPrefix = "TabGroupPickerButton?TabGroup="
private let pickerMenuItemLimit = 300
private let pickerAppearPollSteps = 5          // 5 x 30 ms = 150 ms
private let pickerPollInterval: DispatchTimeInterval = .milliseconds(30)

/// The group picker button in the window toolbar: the only AXMenuButton with the expected identifier.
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

/// The open picker menu. The main signal is `AXShownMenuUIElement`.
/// A child AXMenu is used only if it wasn't there before the press (`allowChildFallback`).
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

/// Closes the menu: `AXCancel`; if the action isn't accepted or the menu stays open, Escape in Safari.
/// Polls on the main run loop, up to ~120 ms. `completion(true)` means the menu is closed.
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

/// Source 3. `window` must already be the main (focused) window.
/// Presses the picker, reads the items, closes the menu right away and updates the order cache.
/// The menu appears on screen for a moment; the group switch command isn't pressed
/// until the menu is closed.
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
    // Safari may hold the call while the menu is open; an AX timeout doesn't mean the menu didn't open.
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
            // The sidebar list is authoritative: the menu is only needed for the checked title.
            guard let merged = mergePickerReading(reading, cache: SafariGroupOrderStore.cache) else {
                finish(.unavailable("The Tab Group picker's selected group is not in the Sidebar group list."), menu: menu)
                return
            }
            SafariGroupOrderStore.update(names: reading.names, source: .picker)
            guard let index = merged.selectedIndex else {
                finish(.notInNamedGroup(names: merged.names), menu: menu)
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
            // The menu may have opened late; don't leave it hanging.
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(150)) {
                if let late = openPickerMenu(of: picker, allowChildFallback: allowChild) {
                    closePickerMenu(late, picker: picker, allowChildFallback: allowChild, pid: pid) { _ in }
                }
            }
        }
    }
    poll(pickerAppearPollSteps)
}
