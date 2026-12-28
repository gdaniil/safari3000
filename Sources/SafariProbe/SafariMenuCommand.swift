import AppKit
import ApplicationServices
import GestureCore

enum TabGroupMenuAttempt {
    case unavailable(String)
    case rejected(Int32)
    case accepted
}

/// Menu commands act on Safari's main window. If the target window isn't focused,
/// raises it and waits (polling on the main run loop, up to ~300 ms) until it becomes focused.
/// `completion` gets nil on success or the reason for failure.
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

/// Finds the menu item by `AXMenuItemCmdVirtualKey` (125 forward, 126 back) among the
/// top-level items of the top menus; English titles are used only as a hint.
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

/// Presses the group switch command. `window` must be focused (see `makeSafariWindowMain`).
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

private func safariPageLink(in window: AXUIElement) -> String? {
    func address(_ value: CFTypeRef?) -> String? {
        let text = (value as? URL)?.absoluteString ?? (value as? String)
        guard let text, URL(string: text)?.scheme != nil else { return nil }
        return text
    }

    if let document = address(AX.value(window, kAXDocumentAttribute)) { return document }

    // Safari can expose the address only as an NSURL on the top-level web area.
    // Skip tab buttons, sidebar lists and the page's own links and subframes.
    var pending = [window]
    for _ in 0..<100 {
        guard let node = pending.popLast() else { break }
        switch AX.role(node) {
        case "AXWebArea":
            return address(AX.value(node, kAXURLAttribute))
        case "AXWindow", "AXSplitGroup", "AXTabGroup", "AXGroup", "AXScrollArea":
            pending.append(contentsOf: AX.children(node).reversed())
        default:
            continue
        }
    }
    return nil
}

/// Resolve the destination at key-down, independently of the pointer location.
@MainActor
func performSafariShortcut(_ action: SafariShortcut, onLinkCopied: (CGRect?) -> Void) -> Bool {
    guard let safari = frontmostSafari() else { return false }
    let pid = safari.processIdentifier
    let app = AX.safariApplication(pid: pid)
    let focusedWindow = AX.element(app, kAXFocusedWindowAttribute)

    switch action {
    case .copyLink:
        guard let window = focusedWindow, let document = safariPageLink(in: window),
              frontmostSafari()?.processIdentifier == pid,
              let current = AX.element(app, kAXFocusedWindowAttribute), CFEqual(current, window)
        else { return false }
        let board = NSPasteboard.general
        board.clearContents()
        guard board.setString(document, forType: .string) else { return false }
        onLinkCopied(AX.frame(of: window))
        return true
    case .nextGroup, .previousGroup:
        guard let window = focusedWindow else { return false }
        let result = pressSafariTabGroupMenuCommand(action == .nextGroup ? .next : .previous, in: window)
        if case .accepted = result { return true }
        return false
    case .sidebar, .nextTab, .previousTab, .newWindow, .privateWindow,
         .hardRefresh, .goBack, .goForward, .history, .downloads:
        // Safari accepts window creation and history even with no browser window open.
        guard focusedWindow != nil || [.newWindow, .privateWindow, .history].contains(action),
              let native = action.defaultShortcut else { return false }
        let key = CGKeyCode(native.keyCode)
        let flags = native.eventFlags
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: false),
              frontmostSafari()?.processIdentifier == pid else { return false }
        down.flags = flags
        up.flags = flags
        down.postToPid(pid)
        up.postToPid(pid)
        return true
    case .tabBar, .airPlay:
        return false // Handled by SafariTabBarCollapser and SafariAirPlay.
    }
}
