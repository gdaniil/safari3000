import AppKit
import ApplicationServices
import GestureCore

/// Вертикальная колонка вкладок Safari и её разделитель в окне.
/// Путь: окно -> единственный AXSplitGroup -> TabBar (AXOpaqueProviderGroup) и AXSplitter рядом с его правым краем.
struct SafariTabBarLayout {
    let window: AXUIElement
    let windowFrame: CGRect
    let tabBar: AXUIElement
    let tabBarFrame: CGRect
    let splitter: AXUIElement?
    let splitterFrame: CGRect?
    let splitterValue: Double?
    let splitterSettable: Bool
}

enum SafariTabBarLayoutInspection {
    case available(SafariTabBarLayout)
    case unavailable(String)
}

enum SafariTabBarToggleResult {
    case collapsed(width: Double)
    case expanded(width: Double)
    case failed(String)
}

enum SafariTabBarSettings {
    static let expandedWidthKey = "tabBarExpandedWidth"
    static let hotKeyEnabledKey = "tabBarHotKeyEnabled"

    static var rememberedExpandedWidth: Double? {
        get { UserDefaults.standard.object(forKey: expandedWidthKey) as? Double }
        set { UserDefaults.standard.set(newValue, forKey: expandedWidthKey) }
    }

    /// Горячая клавиша ⌃⌥⌘T. По умолчанию включена.
    static var hotKeyEnabled: Bool {
        get { UserDefaults.standard.object(forKey: hotKeyEnabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: hotKeyEnabledKey) }
    }

    static let shortcutKey = "tabBarShortcut"

    /// Комбинация для сворачивания панели вкладок. По умолчанию ⌃⌥⌘T.
    static var shortcut: KeyboardShortcut {
        get {
            guard let data = UserDefaults.standard.data(forKey: shortcutKey),
                  let value = try? JSONDecoder().decode(KeyboardShortcut.self, from: data) else { return .defaultTabBar }
            return value
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: shortcutKey) }
            NotificationCenter.default.post(name: .tabBarShortcutDidChange, object: nil)
        }
    }

    static func resetShortcut() { shortcut = .defaultTabBar }
}

extension Notification.Name {
    static let tabBarShortcutDidChange = Notification.Name("safari3000.tabBarShortcutDidChange")
}

private func isTabBar(_ element: AXUIElement) -> Bool {
    AX.role(element) == "AXOpaqueProviderGroup" && (AX.identifier(element)?.hasPrefix("TabBar?") ?? false)
}

@MainActor
func inspectSafariTabBarLayout(in window: AXUIElement) -> SafariTabBarLayoutInspection {
    guard AX.role(window) == "AXWindow", let windowFrame = AX.frame(of: window) else {
        return .unavailable("window unavailable")
    }
    let splits = AX.children(window).filter { AX.role($0) == "AXSplitGroup" }
    guard splits.count == 1 else { return .unavailable("expected one AXSplitGroup, found \(splits.count)") }
    let children = AX.children(splits[0])
    let bars = children.filter(isTabBar)
    guard bars.count == 1, let bar = bars.first, let barFrame = AX.frame(of: bar) else {
        return .unavailable("vertical TabBar not found (is Tab Layout set to Vertical?)")
    }
    // Разделитель колонки — ближайший к её правому краю. Ширина AXSplitter может быть 0, поэтому frame не обязателен.
    let splitters = children.filter { AX.role($0) == "AXSplitter" }
    func position(_ element: AXUIElement) -> CGPoint? {
        guard let raw = AX.value(element, kAXPositionAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(raw as! AXValue, .cgPoint, &point) ? point : nil
    }
    let splitter = splitters
        .compactMap { element in position(element).map { (element, abs($0.x - barFrame.maxX)) } }
        .filter { $0.1 <= 16 }
        .min { $0.1 < $1.1 }?.0
    var settable: DarwinBoolean = false
    if let splitter { _ = AXUIElementIsAttributeSettable(splitter, kAXValueAttribute as CFString, &settable) }
    let splitterValue = splitter.flatMap { (AX.value($0, kAXValueAttribute) as? NSNumber)?.doubleValue }
    let splitterFrame = splitter.flatMap { element -> CGRect? in
        guard let origin = position(element) else { return nil }
        var size = CGSize(width: 1, height: barFrame.height)
        if let raw = AX.value(element, kAXSizeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() {
            AXValueGetValue(raw as! AXValue, .cgSize, &size)
        }
        return CGRect(origin: origin, size: CGSize(width: max(size.width, 1), height: max(size.height, 1)))
    }
    return .available(SafariTabBarLayout(
        window: window, windowFrame: windowFrame, tabBar: bar, tabBarFrame: barFrame,
        splitter: splitter, splitterFrame: splitterFrame, splitterValue: splitterValue,
        splitterSettable: settable.boolValue
    ))
}

/// Сворачивает вертикальную колонку вкладок в окне Safari в фокусе до минимальной ширины или разворачивает обратно.
/// Сначала пробует AXValue разделителя; если Safari его не принял, перетаскивает разделитель синтетическими событиями мыши.
/// Результат подтверждается повторным чтением ширины TabBar.
@MainActor
final class SafariTabBarCollapser {
    private var busy = false

    func toggle(completion: @escaping @MainActor (SafariTabBarToggleResult) -> Void) {
        guard !busy else { completion(.failed("A toggle is already in progress.")); return }
        guard safariAXTrusted() else { completion(.failed("Safari control permission needed.")); return }
        guard let safari = frontmostSafari() else { completion(.failed("Safari is not the active app.")); return }
        let app = AX.safariApplication(pid: safari.processIdentifier)
        guard let window = AX.element(app, kAXFocusedWindowAttribute) else {
            completion(.failed("Focused Safari window unavailable.")); return
        }
        let layout: SafariTabBarLayout
        switch inspectSafariTabBarLayout(in: window) {
        case let .available(found): layout = found
        case let .unavailable(reason): completion(.failed(reason)); return
        }
        let width = Double(layout.tabBarFrame.width)
        guard let decision = tabBarToggle(
            currentWidth: width,
            rememberedExpandedWidth: SafariTabBarSettings.rememberedExpandedWidth,
            windowWidth: Double(layout.windowFrame.width)
        ) else { completion(.failed("TabBar width unavailable.")); return }

        let target: Double
        let collapsing: Bool
        switch decision {
        case let .collapse(targetWidth, _): target = targetWidth; collapsing = true
        case let .expand(targetWidth): target = targetWidth; collapsing = false
        }
        busy = true
        let finish: @MainActor (SafariTabBarToggleResult) -> Void = { [weak self] result in
            self?.busy = false
            if case .collapsed = result, case let .collapse(_, remember) = decision {
                SafariTabBarSettings.rememberedExpandedWidth = remember
            }
            completion(result)
        }

        let usedAX = setSplitter(layout, toWidth: target)
        verify(window: window, before: width, collapsing: collapsing, attempts: 6) { [weak self] result in
            guard let self else { return }
            if case .failed = result {
                guard self.dragSplitter(layout, toWidth: target) else {
                    finish(.failed(usedAX
                        ? "Safari ignored the splitter value and dragging is unavailable (allow safari3000 in Accessibility to post mouse events)."
                        : "Splitter is not settable and dragging is unavailable (allow safari3000 in Accessibility to post mouse events)."))
                    return
                }
                self.verify(window: window, before: width, collapsing: collapsing, attempts: 8, completion: finish)
            } else {
                finish(result)
            }
        }
    }

    /// Возвращает true, если AXValue был принят вызовом (это ещё не подтверждает изменение ширины).
    private func setSplitter(_ layout: SafariTabBarLayout, toWidth width: Double) -> Bool {
        guard let splitter = layout.splitter, layout.splitterSettable, let current = layout.splitterValue else { return false }
        let value = splitterValue(forWidth: width, currentWidth: Double(layout.tabBarFrame.width), currentSplitterValue: current)
        return AXUIElementSetAttributeValue(splitter, kAXValueAttribute as CFString, NSNumber(value: value)) == .success
    }

    /// Перетаскивает разделитель от правого края колонки к целевой ширине и возвращает курсор на место.
    /// false, если процессу не разрешено отправлять события.
    private func dragSplitter(_ layout: SafariTabBarLayout, toWidth width: Double) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        let bar = layout.tabBarFrame
        let startX = layout.splitterFrame.map { $0.midX } ?? (bar.maxX + 1)
        let start = CGPoint(x: startX, y: bar.midY)
        let end = CGPoint(x: bar.minX + max(CGFloat(width), 1), y: bar.midY)
        let original = CGEvent(source: nil)?.location
        let source = CGEventSource(stateID: .hidSystemState)
        func post(_ type: CGEventType, _ point: CGPoint) {
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        post(.mouseMoved, start)
        post(.leftMouseDown, start)
        let steps = 12
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y))
        }
        post(.leftMouseUp, end)
        if let original { CGWarpMouseCursorPosition(original) }
        return true
    }

    private func verify(
        window: AXUIElement, before: Double, collapsing: Bool, attempts: Int,
        completion: @escaping @MainActor (SafariTabBarToggleResult) -> Void
    ) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(60)) {
            if case let .available(layout) = inspectSafariTabBarLayout(in: window) {
                let now = Double(layout.tabBarFrame.width)
                if collapsing && now < before - 4 { completion(.collapsed(width: now)); return }
                if !collapsing && now > before + 4 { completion(.expanded(width: now)); return }
            }
            if attempts > 1 {
                self.verify(window: window, before: before, collapsing: collapsing, attempts: attempts - 1, completion: completion)
            } else {
                completion(.failed("TabBar width did not change."))
            }
        }
    }
}
