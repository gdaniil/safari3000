import AppKit
import ApplicationServices

struct SafariGestureRegion {
    let window: AXUIElement
    /// Window token from `SafariWindowRegistry`; doesn't depend on AXIdentifier.
    let context: String
    let bounds: CGRect
    let tabBarBounds: CGRect
}

enum SafariRegionInspection {
    case available(SafariGestureRegion)
    case unavailable(String)
}

/// A window's identity is the AXUIElement itself (compared with CFEqual).
/// The registry gives it a stable token for `SwipeEvent.context`.
@MainActor
enum SafariWindowRegistry {
    private static var entries: [(window: AXUIElement, id: Int)] = []
    private static var nextID = 1

    static func token(for window: AXUIElement) -> String {
        if let known = entries.first(where: { CFEqual($0.window, window) }) { return "w\(known.id)" }
        let id = nextID
        nextID += 1
        entries.append((window, id))
        if entries.count > 64 { entries.removeFirst(entries.count - 64) }
        return "w\(id)"
    }
}

/// The Safari window under the pointer without a hit test: kAXWindows is ordered front to back,
/// so take the first non-minimized window whose frame contains the point. Page content isn't touched.
@MainActor
func safariWindow(containing point: CGPoint, app: AXUIElement) -> AXUIElement? {
    for window in AX.elements(app, kAXWindowsAttribute) ?? [] {
        guard AX.role(window) == "AXWindow", AX.bool(window, kAXMinimizedAttribute) != true,
              let frame = AX.frame(of: window) else { continue }
        if frame.contains(point) { return window }
    }
    return nil
}

private func isVerticalTabBar(_ element: AXUIElement) -> Bool {
    guard AX.identifier(element) == "TabBar?isSeparate=false" else { return false }
    let role = AX.role(element)
    return role == "AXOpaqueProviderGroup" || role == "AXTabGroup"
}

/// Cheap tab list frame: window -> the only AXSplitGroup -> TabBar, without reading rows.
@MainActor
func safariTabBarFrame(in window: AXUIElement) -> CGRect? {
    let splits = AX.children(window).filter { AX.role($0) == "AXSplitGroup" }
    guard splits.count == 1 else { return nil }
    let bars = AX.children(splits[0]).filter {
        isVerticalTabBar($0)
    }
    guard bars.count == 1 else { return nil }
    return AX.frame(of: bars[0])
}

/// Gesture region for the Safari window under the pointer. Safari must be the active app.
/// The full calculation with visible rows runs only if the pointer is inside the TabBar frame.
@MainActor
func inspectSafariGestureRegion(at point: CGPoint, requireVisibleRows: Bool = true) -> SafariRegionInspection {
    guard let safari = frontmostSafari() else { return .unavailable("Safari inactive") }
    guard safariAXTrusted() else { return .unavailable("permission") }
    let app = AX.safariApplication(pid: safari.processIdentifier)
    guard let window = safariWindow(containing: point, app: app) else {
        return .unavailable("no Safari window under pointer")
    }
    guard let bar = safariTabBarFrame(in: window), bar.contains(point) else {
        return .unavailable("pointer outside tab bar")
    }
    return safariGestureRegion(in: window, requireVisibleRows: requireVisibleRows)
}

@MainActor
func safariGestureRegion(in window: AXUIElement, requireVisibleRows: Bool = true) -> SafariRegionInspection {
    switch safariTabViewport(in: window) {
    case let .unavailable(reason): return .unavailable(reason)
    case let .available(bar, tabBarBounds):
        return gestureRows(in: window, bar: bar, tabBarBounds: tabBarBounds, requireVisibleRows: requireVisibleRows)
    }
}

enum SafariTabViewport {
    case available(AXUIElement, CGRect)
    case unavailable(String)
}

/// Read-only geometry shared by the gesture monitor and the hover reader.
func safariTabViewport(in window: AXUIElement) -> SafariTabViewport {
    guard AX.role(window) == "AXWindow", let windowFrame = AX.frame(of: window) else {
        return .unavailable("window AX or geometry")
    }
    let windowChildren = AX.children(window)
    let splits = windowChildren.filter { AX.role($0) == "AXSplitGroup" }
    var toolbars = windowChildren.filter { AX.role($0) == "AXToolbar" }
    if toolbars.isEmpty {
        // Some windows wrap the toolbar in a title bar group beside the split group.
        toolbars = windowChildren.filter { AX.role($0) == "AXGroup" }
            .flatMap { AX.children($0) }
            .filter { AX.role($0) == "AXToolbar" }
    }
    // In full screen macOS moves the toolbar into a separate auto-hiding window, so the AXWindow
    // has no AXToolbar child. That's the only case where a missing toolbar is acceptable.
    let isFullScreen = AX.bool(window, "AXFullScreen") == true
    guard splits.count == 1, toolbars.count == 1 || (toolbars.isEmpty && isFullScreen) else {
        return .unavailable("missing unique split or toolbar")
    }
    var toolbar: CGRect?
    if let element = toolbars.first {
        guard let frame = AX.frame(of: element) else { return .unavailable("missing unique split or toolbar") }
        toolbar = frame
    }
    let bars = AX.children(splits[0]).filter {
        isVerticalTabBar($0)
    }
    guard bars.count == 1, let barFrame = AX.frame(of: bars[0]), barFrame.height > barFrame.width else {
        return .unavailable("missing unique TabBar or geometry")
    }
    var tabBarBounds = barFrame.intersection(windowFrame)
    guard !tabBarBounds.isNull, !tabBarBounds.isEmpty else { return .unavailable("layout geometry") }
    if let toolbar, tabBarBounds.intersects(toolbar) {
        guard toolbar.minY <= tabBarBounds.minY, toolbar.maxY < tabBarBounds.maxY else {
            return .unavailable("layout geometry")
        }
        tabBarBounds = CGRect(x: tabBarBounds.minX, y: toolbar.maxY, width: tabBarBounds.width,
                              height: tabBarBounds.maxY - toolbar.maxY)
    }
    return .available(bars[0], tabBarBounds)
}

@MainActor
private func gestureRows(in window: AXUIElement, bar: AXUIElement, tabBarBounds: CGRect,
                         requireVisibleRows: Bool) -> SafariRegionInspection {
    let context = SafariWindowRegistry.token(for: window)
    if !requireVisibleRows {
        return .available(SafariGestureRegion(window: window, context: context,
                                              bounds: tabBarBounds, tabBarBounds: tabBarBounds))
    }
    let rows = AX.children(bar).filter {
        AX.role($0) == "AXRadioButton" && (AX.identifier($0)?.hasPrefix("TabBarTab?") ?? false)
    }
    .compactMap { AX.frame(of: $0) }
    .map { $0.intersection(tabBarBounds) }
    .filter { !$0.isNull && !$0.isEmpty }
    guard !rows.isEmpty else { return .unavailable("no usable visible rows") }
    let sorted = rows.sorted { $0.minY < $1.minY }
    guard sorted.allSatisfy({ $0.width > 0 && $0.height > 0 }),
          zip(sorted, sorted.dropFirst()).allSatisfy({
              $0.midY < $1.midY && abs($0.midX - $1.midX) < min($0.width, $1.width) / 2
          }) else { return .unavailable("layout geometry") }
    let rowSpan = CGRect(x: tabBarBounds.minX, y: sorted[0].minY, width: tabBarBounds.width,
                         height: sorted[sorted.count - 1].maxY - sorted[0].minY)
    let bounds = tabBarBounds.intersection(rowSpan)
    guard !bounds.isNull, !bounds.isEmpty else { return .unavailable("layout geometry") }
    return .available(SafariGestureRegion(window: window, context: context,
                                          bounds: bounds, tabBarBounds: tabBarBounds))
}
