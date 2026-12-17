import AppKit
import ApplicationServices

struct SafariGestureRegion {
    let window: AXUIElement
    /// Токен окна из `SafariWindowRegistry`; не зависит от AXIdentifier.
    let context: String
    let bounds: CGRect
    let tabBarBounds: CGRect
}

enum SafariRegionInspection {
    case available(SafariGestureRegion)
    case unavailable(String)
}

/// Идентичность окна — сам AXUIElement (сравнение через CFEqual).
/// Реестр выдаёт для него стабильный токен для `SwipeEvent.context`.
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

/// Окно Safari под указателем без hit-test: kAXWindows упорядочен спереди назад,
/// берём первое не свёрнутое окно, чья рамка содержит точку. Содержимое страницы не трогается.
@MainActor
func safariWindow(containing point: CGPoint, app: AXUIElement) -> AXUIElement? {
    for window in AX.elements(app, kAXWindowsAttribute) ?? [] {
        guard AX.role(window) == "AXWindow", AX.bool(window, kAXMinimizedAttribute) != true,
              let frame = AX.frame(of: window) else { continue }
        if frame.contains(point) { return window }
    }
    return nil
}

/// Дешёвая рамка списка вкладок: окно -> единственный AXSplitGroup -> TabBar, без чтения строк.
@MainActor
func safariTabBarFrame(in window: AXUIElement) -> CGRect? {
    let splits = AX.children(window).filter { AX.role($0) == "AXSplitGroup" }
    guard splits.count == 1 else { return nil }
    let bars = AX.children(splits[0]).filter {
        AX.role($0) == "AXOpaqueProviderGroup" && AX.identifier($0) == "TabBar?isSeparate=false"
    }
    guard bars.count == 1 else { return nil }
    return AX.frame(of: bars[0])
}

/// Область жеста для окна Safari под указателем. Safari должен быть активным приложением.
/// Полный расчёт с видимыми строками выполняется только если указатель внутри рамки TabBar.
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
    guard AX.role(window) == "AXWindow", let windowFrame = AX.frame(of: window) else {
        return .unavailable("window AX or geometry")
    }
    let windowChildren = AX.children(window)
    let splits = windowChildren.filter { AX.role($0) == "AXSplitGroup" }
    let toolbars = windowChildren.filter { AX.role($0) == "AXToolbar" }
    guard splits.count == 1, toolbars.count == 1, let toolbar = AX.frame(of: toolbars[0]) else {
        return .unavailable("missing unique split or toolbar")
    }
    let bars = AX.children(splits[0]).filter {
        AX.role($0) == "AXOpaqueProviderGroup" && AX.identifier($0) == "TabBar?isSeparate=false"
    }
    guard bars.count == 1, let barFrame = AX.frame(of: bars[0]), barFrame.height > barFrame.width else {
        return .unavailable("missing unique TabBar or geometry")
    }
    var tabBarBounds = barFrame.intersection(windowFrame)
    guard !tabBarBounds.isNull, !tabBarBounds.isEmpty else { return .unavailable("layout geometry") }
    if tabBarBounds.intersects(toolbar) {
        guard toolbar.minY <= tabBarBounds.minY, toolbar.maxY < tabBarBounds.maxY else {
            return .unavailable("layout geometry")
        }
        tabBarBounds = CGRect(x: tabBarBounds.minX, y: toolbar.maxY, width: tabBarBounds.width,
                              height: tabBarBounds.maxY - toolbar.maxY)
    }
    let context = SafariWindowRegistry.token(for: window)
    if !requireVisibleRows {
        return .available(SafariGestureRegion(window: window, context: context,
                                              bounds: tabBarBounds, tabBarBounds: tabBarBounds))
    }
    let rows = AX.children(bars[0]).filter {
        AX.role($0) == "AXRadioButton" && (AX.identifier($0)?.hasPrefix("TabBarTab?") ?? false)
    }
    .compactMap { AX.frame(of: $0) }
    .map { $0.intersection(barFrame).intersection(windowFrame) }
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
