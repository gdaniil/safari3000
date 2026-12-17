import AppKit
import ApplicationServices

// Read-only inspection, except for one explicitly requested Tab Group menu action.
@MainActor
func runAccessibilityProbe(arguments: [String]) -> Int32 {
    if arguments.contains("--help") {
        print("Accessibility probe: --help; --hit-test (place cursor over unobscured Safari within 3 seconds); --inspect-front (activate Safari within 5 seconds); --inspect-commands (menu availability only); --inspect-picker (open picker within 6 seconds); --inspect-picker-closed (leave picker closed); --inspect-sidebar (open native Sidebar); --inspect-group-state [--allow-picker] (report which source gives the group order and current group; press nothing, the picker is read only with --allow-picker); --step next|previous (one explicit menu action if Safari remains foreground); --inspect-splitter (vertical tab column and its splitter, read only); --toggle-tab-bar (collapse or expand the vertical tab column once).")
        return 0
    }
    let step = arguments.count == 2 && arguments[0] == "--step" && ["next", "previous"].contains(arguments[1]) ? arguments[1] : nil
    let unknown = step == nil ? arguments.filter { $0 != "--hit-test" && $0 != "--inspect-front" && $0 != "--inspect-commands" && $0 != "--inspect-picker" && $0 != "--inspect-picker-closed" && $0 != "--inspect-sidebar" && $0 != "--inspect-group-state" && $0 != "--allow-picker" && $0 != "--inspect-splitter" && $0 != "--toggle-tab-bar" } : []
    guard unknown.isEmpty else { print("Unknown accessibility probe options: \(unknown.joined(separator: ", "))"); return 1 }
    guard !arguments.contains("--allow-picker") || arguments.contains("--inspect-group-state") else {
        print("--allow-picker is only valid with --inspect-group-state.")
        return 1
    }
    let trusted: Bool
    if #available(macOS 27.3, *) {
        trusted = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier as String: "com.apple.Safari"] as CFDictionary)
    } else {
        trusted = AXIsProcessTrusted()
    }
    guard trusted else {
        print("Accessibility access to Safari is unavailable; no permission prompt was issued. On macOS 27.3 or later check System Settings > Privacy & Security > System & App Protection Override.")
        return 2
    }
    guard let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first else { print("Safari is not running."); return 3 }
    if arguments.contains("--inspect-splitter") || arguments.contains("--toggle-tab-bar") {
        return runTabBarInspection(safari: safari, toggle: arguments.contains("--toggle-tab-bar"))
    }
    if arguments.contains("--inspect-group-state") {
        return runGroupStateInspection(allowPicker: arguments.contains("--allow-picker"), safari: safari)
    }
    let app = AXUIElementCreateApplication(safari.processIdentifier)
    func value(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil
    }
    func str(_ element: AXUIElement, _ name: String) -> String { (value(element, name) as? String) ?? "" }
    func bounds(_ element: AXUIElement) -> String {
        guard let p = value(element, kAXPositionAttribute), let s = value(element, kAXSizeAttribute), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return "unavailable" }
        var point = CGPoint.zero; var size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &point), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return "unavailable" }
        return "x=\(point.x) y=\(point.y) width=\(size.width) height=\(size.height)"
    }
    func toolbarPicker(in window: CFTypeRef) -> AXUIElement? {
        guard CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        let prefix = "TabGroupPickerButton?TabGroup="
        let children = value(window as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement] ?? []
        let toolbars = children.filter { str($0, kAXRoleAttribute) == "AXToolbar" }
        guard toolbars.count == 1, let toolbar = toolbars.first else { return nil }
        let toolbarChildren = value(toolbar, kAXChildrenAttribute) as? [AXUIElement] ?? []
        let groups = toolbarChildren.filter { str($0, kAXRoleAttribute) == "AXGroup" }
        let candidates = toolbarChildren + groups.flatMap {
            value($0, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        let pickers = candidates.filter {
            str($0, kAXRoleAttribute) == "AXMenuButton" && str($0, kAXIdentifierAttribute).hasPrefix(prefix)
        }
        return pickers.count == 1 ? pickers.first : nil
    }
    if arguments.contains("--hit-test") {
        print("Place the cursor over unobscured Safari within 3 seconds. App-scoped hit testing does not verify occlusion.")
        Thread.sleep(forTimeInterval: 3)
        guard let point = CGEvent(source: nil)?.location else { print("Cursor position unavailable."); return 4 }
        if case let .available(region) = inspectSafariGestureRegion(at: point) {
            print("Cursor inside visible row range: \(region.bounds.contains(point)); inside tab container: \(region.tabBarBounds.contains(point)).")
        } else {
            print("No vertical tab region in foreground Safari.")
        }
        var hit: AXUIElement?
        let error = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
        guard error == .success, let element = hit else { print("Hit test unavailable: \(error.rawValue)"); return 4 }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == safari.processIdentifier else { print("Hit is not in Safari."); return 4 }
        var current: AXUIElement? = element
        var roles: [String] = []
        for _ in 0..<20 {
            guard let node = current else { break }
            var owner: pid_t = 0
            guard AXUIElementGetPid(node, &owner) == .success, owner == safari.processIdentifier else { break }
            roles.append(str(node, kAXRoleAttribute))
            guard let parent = value(node, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = (parent as! AXUIElement)
        }
        print("Hit role path (leaf to root): \(roles.joined(separator: " -> "))")
        return 0
    }
    if arguments.contains("--inspect-sidebar") {
        print("Activate Safari with its native Sidebar open within 5 seconds. Row values are private local output.")
        Thread.sleep(forTimeInterval: 5)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier else {
            print("Safari did not become foreground before the sidebar inspection.")
            return 4
        }
        guard let window = value(app, kAXFocusedWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else {
            print("Safari is foreground, but its focused window is unavailable.")
            return 4
        }
        func children(_ element: AXUIElement) -> [AXUIElement] {
            value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        }
        var outlines: [AXUIElement] = []; var seen = 0; var truncated = false; var structural: [String] = []
        func search(_ node: AXUIElement, _ depth: Int) {
            guard depth <= 12, seen < 1500 else { truncated = true; return }; seen += 1
            let role = str(node, kAXRoleAttribute); let id = str(node, kAXIdentifierAttribute)
            if role == "AXWebArea" || id.hasPrefix("TabBar") || id.hasPrefix("BrowserView") { return }
            if id == "LibraryView" { outlines.append(node); structural.append("LibraryView role=\(role) depth=\(depth)"); return }
            if id.hasPrefix("SidebarButton") { print("SidebarButton description=\(String(reflecting: str(node, kAXDescriptionAttribute))) help=\(String(reflecting: str(node, "AXHelp")))") }
            if ["AXSplitGroup", "AXScrollArea", "AXOutline"].contains(role), structural.count < 50 { structural.append("role=\(role) id=\(id == "LibraryScrollView" ? id : "redacted") depth=\(depth)") }
            for child in children(node) { search(child, depth + 1) }
        }
        search(window as! AXUIElement, 0)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier else { print("Safari lost foreground."); return 4 }
        guard let current = value(app, kAXFocusedWindowAttribute), CFEqual(window, current) else { print("Focused window changed."); return 4 }
        guard !truncated else { print("Chrome search truncated."); return 4 }
        guard outlines.count == 1, let outline = outlines.first else { print("LibraryView candidates=\(outlines.count); structural candidates: \(structural.joined(separator: "; "))"); return 4 }
        print("LibraryView role=\(str(outline, kAXRoleAttribute))")
        print("AXSelectedRows count=\((value(outline, "AXSelectedRows") as? [AXUIElement])?.count.description ?? "unavailable")")
        var rows = 0; var rowTruncated = false
        func report(_ node: AXUIElement, _ depth: Int, descend: Bool) {
            guard depth <= 12, rows < 500 else { rowTruncated = true; return }; rows += 1
            let role = str(node, kAXRoleAttribute)
            if role == "AXWebArea" { return }
            if role == "AXRow" {
                var names: CFArray?; let error = AXUIElementCopyAttributeNames(node, &names)
                let namesList = (names as? [String] ?? []).filter { ["AXValue", "AXSelected", "AXDisclosureLevel", "AXDisclosing", "AXDisclosedByRow", "AXDisclosedRows"].contains($0) }
                let parent = value(node, "AXDisclosedByRow")
                let parentNode: AXUIElement? = parent.flatMap { CFGetTypeID($0) == AXUIElementGetTypeID() ? ($0 as! AXUIElement) : nil }
                func field(_ key: String) -> String { value(node, key).map { String(describing: $0) } ?? "unavailable" }
                print("row role=\(role) subrole=\(str(node, kAXSubroleAttribute)) value=\(String(reflecting: str(node, kAXValueAttribute))) description=\(str(node, kAXDescriptionAttribute).debugDescription) level=\(field("AXDisclosureLevel")) disclosing=\(field("AXDisclosing")) selected=\(field(kAXSelectedAttribute)) parentRole=\(parentNode.map { str($0, kAXRoleAttribute) } ?? "unavailable") parentValue=\(String(reflecting: parentNode.map { str($0, kAXValueAttribute) } ?? "")) disclosedCount=\((value(node, "AXDisclosedRows") as? [AXUIElement])?.count.description ?? "unavailable") attributes=\(namesList) attributeError=\(error.rawValue)")
            }
            if descend { for child in children(node) { report(child, depth + 1, descend: true) } }
        }
        if let axRows = value(outline, "AXRows") as? [AXUIElement], !axRows.isEmpty {
            for row in axRows { report(row, 0, descend: false) }
        } else {
            report(outline, 0, descend: true)
        }
        if rowTruncated { print("Row scan truncated; do not infer completeness."); return 4 }
        if let groups = namedSafariGroups(in: window as! AXUIElement) {
            print("Named groups verified: \(groups.names.count); current position: \(groups.selectedIndex + 1); active name: \(groups.names[groups.selectedIndex].debugDescription)")
        } else {
            print("Named group order or active name could not be verified.")
        }
        return 0
    }
    if arguments.contains("--inspect-picker") || arguments.contains("--inspect-picker-closed") {
        let closed = arguments.contains("--inspect-picker-closed")
        print(closed ? "Activate Safari and leave its Tab Group picker closed for 5 seconds. Menu names are private local output." : "Activate Safari and manually open its Tab Group picker within 6 seconds. Menu names are private local output.")
        Thread.sleep(forTimeInterval: closed ? 5 : 6)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier,
              let window = value(app, kAXFocusedWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() else { print("Safari foreground or focused window unavailable."); return 4 }
        guard let picker = toolbarPicker(in: window) else {
            print("Picker unavailable or ambiguous.")
            return 4
        }
        var menus: [AXUIElement] = []
        var menuSource = "AXShownMenuUIElement"
        if let shown = value(picker, kAXShownMenuUIElementAttribute), CFGetTypeID(shown) == AXUIElementGetTypeID() { menus.append(shown as! AXUIElement) }
        if menus.isEmpty, let children = value(picker, kAXChildrenAttribute) as? [AXUIElement] { menuSource = "AXChildren"; menus = children.filter { str($0, kAXRoleAttribute) == "AXMenu" } }
        guard menus.count == 1, str(menus[0], kAXRoleAttribute) == "AXMenu" else { print("Picker menu is not exposed uniquely through the picker."); return 4 }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier, let current = value(app, kAXFocusedWindowAttribute), CFEqual(window, current) else { print("Foreground or focused window changed."); return 4 }
        print("Picker menu source: \(menuSource)")
        var menuCount = 0; var menuTruncated = false
        func printMenu(_ node: AXUIElement, _ depth: Int) {
            guard depth <= 8, menuCount < 300 else { menuTruncated = true; return }
            menuCount += 1
            let role = str(node, kAXRoleAttribute)
            guard role == "AXMenu" || role == "AXMenuItem" else { return }
            if role == "AXMenuItem" { print("menu-item depth=\(depth) title=\(str(node, kAXTitleAttribute).debugDescription) mark=\(str(node, kAXMenuItemMarkCharAttribute).debugDescription) selected=\(value(node, kAXSelectedAttribute).map { String(describing: $0) } ?? "unavailable")") }
            if let children = value(node, kAXChildrenAttribute) as? [AXUIElement] { for child in children { printMenu(child, depth + 1) } }
        }
        printMenu(menus[0], 0)
        if menuTruncated { print("Menu scan truncated; do not infer order or selection."); return 4 }
        if menuCount <= 1 { print("Menu exposed without inspectable items."); return 4 }
        return 0
    }
    if arguments.contains("--inspect-front") || arguments.contains("--inspect-commands") || step != nil {
        print("Activate Safari within 5 seconds.")
        Thread.sleep(forTimeInterval: 5)
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier else { print("Safari is not foreground; inspection aborted."); return 4 }
        var focused: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focused)
        guard error == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { print("Focused window unavailable: AX error \(error.rawValue)"); return 4 }
    }
    let initialWindow = value(app, kAXFocusedWindowAttribute)
    var candidates: [AXUIElement] = []
    var count = 0
    var traversalTruncated = false
    func walk(_ element: AXUIElement, depth: Int, menu: Bool, focused: Bool) {
        guard depth <= 12, count < 1500 else {
            traversalTruncated = true
            return
        }
        count += 1
        let role = str(element, kAXRoleAttribute)
        if role == "AXWebArea" { return }
        let isMenu = menu || role == "AXMenuBar" || role == "AXMenu" || role == "AXMenuBarItem"
        if isMenu && role == "AXMenuItem" {
            let title = str(element, kAXTitleAttribute)
            let char = str(element, "AXMenuItemCmdChar")
            let virtual = value(element, "AXMenuItemCmdVirtualKey")
            if title == "Go To Previous Tab Group" || title == "Go To Next Tab Group" {
                if let step, title == (step == "next" ? "Go To Next Tab Group" : "Go To Previous Tab Group") { candidates.append(element) }
                var actions: CFArray?
                _ = AXUIElementCopyActionNames(element, &actions)
                print("menu title=\(title) key=\(char) virtualKey=\(virtual.map { String(describing: $0) } ?? "unavailable") modifiers=\(value(element, "AXMenuItemCmdModifiers").map { String(describing: $0) } ?? "unavailable") enabled=\(value(element, kAXEnabledAttribute).map { String(describing: $0) } ?? "unavailable") actions=\(actions as? [String] ?? [])")
            }
        } else if focused && role != "AXWebArea" {
            let identifier = str(element, kAXIdentifierAttribute).split(separator: "?").first ?? ""
            let knownIdentifier = ["TabBar", "TabBarTab", "TabGroupPickerButton", "SidebarButton"].contains(identifier)
            print("focused-window structural role=\(role) depth=\(depth) identifier=\(knownIdentifier ? String(identifier) : "redacted") bounds=\(bounds(element))")
        }
        if let children = value(element, kAXChildrenAttribute) as? [AXUIElement] {
            for child in children { walk(child, depth: depth + 1, menu: isMenu, focused: focused) }
        }
    }
    func pickerSnapshot() -> String? {
        guard let window = initialWindow, let picker = toolbarPicker(in: window) else { return nil }
        let prefix = "TabGroupPickerButton?TabGroup="
        let suffix = String(str(picker, kAXIdentifierAttribute).dropFirst(prefix.count))
        let title = str(picker, kAXTitleAttribute)
        let pickerValue = str(picker, kAXValueAttribute)
        let description = str(picker, kAXDescriptionAttribute)
        return "title=\(title.debugDescription) value=\(pickerValue.debugDescription) description=\(description.debugDescription) groupSuffix=\(suffix.debugDescription)"
    }
    var rawMenu: CFTypeRef?
    let menuError = AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &rawMenu)
    if menuError == .success, let menu = rawMenu, CFGetTypeID(menu) == AXUIElementGetTypeID() { walk(menu as! AXUIElement, depth: 0, menu: true, focused: false) }
    else { print("Menu bar unavailable: AX error \(menuError.rawValue)") }
    if step != nil {
        guard !traversalTruncated, candidates.count == 1, let initialWindow, CFGetTypeID(initialWindow) == AXUIElementGetTypeID(),
              let currentWindow = value(app, kAXFocusedWindowAttribute), CFGetTypeID(currentWindow) == AXUIElementGetTypeID(),
              CFEqual(initialWindow, currentWindow), NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier,
              (value(candidates[0], kAXEnabledAttribute) as? Bool) == true else {
            print("Step aborted: menu scan incomplete, command not unique/enabled, or foreground/window changed."); return 4
        }
        let before = pickerSnapshot()
        print("Picker before (local metadata; may include group name): \(before ?? "unavailable or ambiguous")")
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier, let current = value(app, kAXFocusedWindowAttribute), CFEqual(initialWindow, current) else { print("Step aborted: focus changed during snapshot."); return 4 }
        let result = AXUIElementPerformAction(candidates[0], kAXPressAction as CFString)
        print("AXPress returned \(result.rawValue); this does not confirm a Tab Group transition.")
        guard result == .success else { return 4 }
        var after: String?
        for _ in 0..<5 {
            Thread.sleep(forTimeInterval: 0.2)
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier, let current = value(app, kAXFocusedWindowAttribute), CFEqual(initialWindow, current) else { print("Picker poll stopped: focus changed."); return 4 }
            after = pickerSnapshot()
            if let before, let after, before != after {
                print("Picker metadata changed: \(after). Confirm the visible group in Safari.")
                return 0
            }
        }
        print("Picker after: \(after ?? "unavailable or ambiguous"); no transition established.")
        return 0
    }
    if arguments.contains("--inspect-commands") { return menuError == .success && !traversalTruncated ? 0 : 4 }
    if let window = value(app, kAXFocusedWindowAttribute), CFGetTypeID(window) == AXUIElementGetTypeID() { walk(window as! AXUIElement, depth: 0, menu: false, focused: true) }
    else { print("Focused Safari window unavailable.") }
    let picker = pickerSnapshot()
    print("Picker (local metadata; may include group name): \(picker ?? "unavailable or ambiguous")")
    print("Inspected \(count) elements (bounded; web content excluded). Sidebar and active group are not assumed identifiable.")
    return 0
}
