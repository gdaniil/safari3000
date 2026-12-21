import AppKit
import ApplicationServices
import GestureCore

/// Temporarily resize Safari's own divider. Never synthesize a drag on hover.
@MainActor
final class SafariTabHover {
    private var task: Task<Void, Never>?
    private var window: AXUIElement?
    private var bounds: CGRect?
    private var intent = TabHoverIntent()
    private var waitForExit = false
    private var nextRefresh = 0.0

    func setEnabled(_ enabled: Bool) {
        guard enabled != (task != nil) else { return }
        if enabled {
            task = Task { [weak self] in
                while !Task.isCancelled {
                    self?.tick()
                    try? await Task.sleep(for: .milliseconds(20))
                }
            }
        } else {
            task?.cancel()
            task = nil
            leaveWindow()
        }
    }

    /// The shortcut must see the current width and a manual collapse must stick.
    func beginManualToggle() {
        intent = TabHoverIntent()
        setEnabled(false)
        waitForExit = true
    }

    private func leaveWindow() {
        if let window, intent.ownsExpansion, NSEvent.pressedMouseButtons == 0 {
            restore(in: window)
        }
        window = nil
        bounds = nil
        nextRefresh = 0
        intent = TabHoverIntent()
    }

    private func focusedWindow() -> AXUIElement? {
        guard let safari = frontmostSafari() else { return nil }
        let app = AX.safariApplication(pid: safari.processIdentifier)
        return AX.element(app, kAXFocusedWindowAttribute)
    }

    private var pointer: CGPoint {
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - mouse.y)
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        // Track the pointer locally between geometry reads. Recheck before any write.
        if now >= nextRefresh {
            let focused = focusedWindow()
            if let window, focused.map({ CFEqual($0, window) }) != true { leaveWindow() }
            if let focused, case let .available(_, frame) = safariTabViewport(in: focused) {
                if window == nil {
                    window = focused
                    intent = TabHoverIntent(waitForExit: waitForExit)
                    waitForExit = false
                }
                bounds = frame
            } else {
                bounds = nil
            }
            nextRefresh = now + (intent.ownsExpansion ? 0.2 : 0.55)
        }
        guard let window, let bounds else { return }
        let action = intent.update(at: now, inside: bounds.contains(pointer), width: bounds.width,
                                   mouseDown: NSEvent.pressedMouseButtons != 0)
        guard let action, let focused = focusedWindow(), CFEqual(focused, window),
              case let .available(_, fresh) = safariTabViewport(in: window),
              NSEvent.pressedMouseButtons == 0 else { return }
        self.bounds = fresh
        switch action {
        case .expand:
            guard fresh.contains(pointer),
                  case let .available(layout) = inspectSafariTabBarLayout(in: window),
                  isCollapsed(layout.tabBar),
                  case let .expand(target) = tabBarToggle(
                    currentWidth: layout.tabBarFrame.width,
                    rememberedExpandedWidth: SafariTabBarSettings.rememberedExpandedWidth,
                    windowWidth: layout.windowFrame.width
                  ), target > TabBarWidthPolicy().collapsedThreshold,
                  NSEvent.pressedMouseButtons == 0, fresh.contains(pointer),
                  SafariTabBarCollapser.setSplitter(layout, toWidth: target) else { return }
            // Safari can snap the requested width. Use the actual result if already available.
            let actual = AX.frame(of: layout.tabBar)?.width ?? 0
            let expanded = actual > TabBarWidthPolicy().collapsedThreshold ? actual : target
            intent.didExpand(from: layout.tabBarFrame.width, to: expanded)
            nextRefresh = now + 0.10
            self.bounds?.size.width = expanded
        case .restore:
            guard !fresh.contains(pointer) else { return }
            restore(in: window)
            nextRefresh = 0
        }
    }

    /// A narrow custom width can still show titles. Prefer Safari's own state when available.
    private func isCollapsed(_ bar: AXUIElement) -> Bool {
        for child in AX.children(bar) {
            guard let id = AX.identifier(child), id.hasPrefix("TabBarTab?"),
                  !id.contains("isPinned=true") else { continue }
            return !id.contains("isNarrow=false")
        }
        // The width policy already ruled out an expanded column.
        return true
    }

    private func restore(in window: AXUIElement) {
        guard case let .available(layout) = inspectSafariTabBarLayout(in: window),
              let original = intent.restoreWidth(current: layout.tabBarFrame.width),
              SafariTabBarCollapser.setSplitter(layout, toWidth: original) else { return }
        intent = TabHoverIntent()
    }
}
