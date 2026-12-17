import AppKit
import ApplicationServices

/// `ax --inspect-splitter`: только чтение. Печатает структуру AXSplitGroup, ширину TabBar и свойства разделителя.
/// `ax --toggle-tab-bar`: одно явное сворачивание/разворачивание колонки (как горячая клавиша в приложении).
@MainActor
func runTabBarInspection(safari: NSRunningApplication, toggle: Bool) -> Int32 {
    print("Activate Safari (Tab Layout: Vertical) within 5 seconds.")
    Thread.sleep(forTimeInterval: 5)
    guard frontmostSafari()?.processIdentifier == safari.processIdentifier else {
        print("Safari did not become foreground.")
        return 4
    }
    let app = AX.safariApplication(pid: safari.processIdentifier)
    guard let window = AX.element(app, kAXFocusedWindowAttribute) else { print("Focused Safari window unavailable."); return 4 }
    if toggle {
        var outcome: SafariTabBarToggleResult?
        let collapser = SafariTabBarCollapser()
        collapser.toggle { outcome = $0 }
        let deadline = Date().addingTimeInterval(3)
        while outcome == nil && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        switch outcome {
        case let .collapsed(width)?: print("Collapsed; TabBar width now \(width) pt."); return 0
        case let .expanded(width)?: print("Expanded; TabBar width now \(width) pt."); return 0
        case let .failed(reason)?: print("Toggle failed: \(reason)"); return 4
        case nil: print("Toggle timed out."); return 4
        }
    }
    print("window bounds=\(AX.frame(of: window).map { "\($0)" } ?? "unavailable")")
    let splits = AX.children(window).filter { AX.role($0) == "AXSplitGroup" }
    print("AXSplitGroup count=\(splits.count)")
    for split in splits {
        for child in AX.children(split) {
            let role = AX.role(child) ?? ""
            let identifier = AX.identifier(child) ?? ""
            let known = identifier.hasPrefix("TabBar") || identifier.hasPrefix("BrowserView") || identifier.hasPrefix("Sidebar")
            var line = "child role=\(role) identifier=\(known ? identifier : (identifier.isEmpty ? "none" : "redacted")) bounds=\(AX.frame(of: child).map { "\($0)" } ?? "unavailable")"
            if role == "AXSplitter" {
                var settable: DarwinBoolean = false
                let settableError = AXUIElementIsAttributeSettable(child, kAXValueAttribute as CFString, &settable)
                func field(_ name: String) -> String { AX.value(child, name).map { String(describing: $0) } ?? "unavailable" }
                var actions: CFArray?
                _ = AXUIElementCopyActionNames(child, &actions)
                line += " value=\(field(kAXValueAttribute)) settable=\(settable.boolValue) (error \(settableError.rawValue)) min=\(field(kAXMinValueAttribute)) max=\(field(kAXMaxValueAttribute)) orientation=\(field(kAXOrientationAttribute)) actions=\(actions as? [String] ?? [])"
            }
            print(line)
        }
    }
    switch inspectSafariTabBarLayout(in: window) {
    case let .available(layout):
        print("TabBar width=\(layout.tabBarFrame.width) splitter=\(layout.splitter == nil ? "not found" : "found") splitterValue=\(layout.splitterValue.map { "\($0)" } ?? "unavailable") settable=\(layout.splitterSettable)")
    case let .unavailable(reason):
        print("TabBar layout unavailable: \(reason)")
    }
    print("Mouse event posting allowed (drag fallback): \(CGPreflightPostEventAccess())")
    print("Remembered expanded width: \(SafariTabBarSettings.rememberedExpandedWidth.map { "\($0)" } ?? "none")")
    return 0
}
