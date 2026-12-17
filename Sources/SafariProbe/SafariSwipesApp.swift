import AppKit
import ApplicationServices
import CoreGraphics
import OSLog

@MainActor
private final class SafariSwipesDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let hud = SafariGroupHUD()
    private let log = Logger(subsystem: "com.safariswipes.app", category: "agent")
    private var monitor: SafariSwipeMonitor!
    private var paused = false
    private var failure: String?
    private let tabBarCollapser = SafariTabBarCollapser()
    private var tabBarHotKey: GlobalHotKey!
    private var tabBarNote: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "Safari Spaces"
        monitor = SafariSwipeMonitor(onConfirmedGroup: { [weak self] name in
            self?.log.info("Named group selected and confirmed")
            self?.hud.show(groupName: name)
        }, onTapDisabled: { [weak self] in
            guard let self else { return }
            self.hud.dismiss()
            self.log.warning("Input event tap disabled")
            self.paused = true
            self.failure = "Input monitoring stopped; resume to retry"
            self.refreshMenu()
        })
        tabBarHotKey = GlobalHotKey(keyCode: TabBarHotKey.keyCode, modifiers: TabBarHotKey.modifiers) { [weak self] in
            self?.toggleTabBar()
        }
        updateTabBarHotKey()
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.addObserver(self, selector: #selector(workspaceDidWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspaceNotifications.addObserver(self, selector: #selector(workspaceWillSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspaceNotifications.addObserver(self, selector: #selector(activeAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        startIfAllowed()
    }

    private func startIfAllowed() {
        failure = nil
        let safariAccess: Bool
        if #available(macOS 27.3, *) {
            safariAccess = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier as String: "com.apple.Safari"] as CFDictionary)
        } else {
            safariAccess = AXIsProcessTrusted()
        }
        guard safariAccess else {
            failure = "Safari control permission needed"
            refreshMenu()
            return
        }
        if monitor.start() {
            log.info("Passive gesture monitor started")
        } else {
            failure = CGPreflightListenEventAccess() ? "Could not start input monitoring" : "Input Monitoring permission needed"
        }
        refreshMenu()
    }

    private func refreshMenu() {
        let menu = NSMenu()
        let state = failure ?? (paused ? "Paused" : (monitor.isRunning ? "Active" : "Stopped"))
        let status = NSMenuItem(title: state, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        let toggle = NSMenuItem(title: monitor.isRunning ? "Pause" : "Resume", action: #selector(toggleMonitoring), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        let picker = NSMenuItem(title: "Read Tab Group picker when Sidebar is closed", action: #selector(togglePickerReading), keyEquivalent: "")
        picker.target = self
        picker.state = SafariSpacesSettings.readPickerWhenSidebarClosed ? .on : .off
        menu.addItem(picker)
        menu.addItem(.separator())
        let tabBar = NSMenuItem(title: "Collapse/Expand Tab Bar", action: #selector(toggleTabBarFromMenu), keyEquivalent: "")
        tabBar.target = self
        menu.addItem(tabBar)
        let hotKey = NSMenuItem(title: "Use \(TabBarHotKey.display) in Safari to Collapse/Expand Tab Bar", action: #selector(toggleTabBarHotKey), keyEquivalent: "")
        hotKey.target = self
        hotKey.state = SafariTabBarSettings.hotKeyEnabled ? .on : .off
        menu.addItem(hotKey)
        if let tabBarNote {
            let note = NSMenuItem(title: tabBarNote, action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
        menu.addItem(.separator())
        let accessibility = NSMenuItem(title: "Open Safari Control Settings…", action: #selector(openAccessibility), keyEquivalent: "")
        accessibility.target = self
        menu.addItem(accessibility)
        let input = NSMenuItem(title: "Open Input Monitoring Settings…", action: #selector(openInputMonitoring), keyEquivalent: "")
        input.target = self
        menu.addItem(input)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Safari Spaces", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    @objc private func toggleMonitoring() {
        if monitor.isRunning {
            monitor.stop()
            hud.dismiss()
            paused = true
            failure = nil
            refreshMenu()
        } else {
            paused = false
            startIfAllowed()
        }
    }
    @objc private func togglePickerReading() {
        SafariSpacesSettings.readPickerWhenSidebarClosed.toggle()
        refreshMenu()
    }
    @objc private func toggleTabBarHotKey() {
        SafariTabBarSettings.hotKeyEnabled.toggle()
        updateTabBarHotKey()
        refreshMenu()
    }
    /// Пункт меню строки состояния: Safari при этом остаётся активным приложением.
    @objc private func toggleTabBarFromMenu() { toggleTabBar() }
    private func toggleTabBar() {
        tabBarCollapser.toggle { [weak self] result in
            guard let self else { return }
            switch result {
            case let .collapsed(width):
                self.log.info("Tab bar collapsed to \(width, privacy: .public) pt")
                self.tabBarNote = nil
            case let .expanded(width):
                self.log.info("Tab bar expanded to \(width, privacy: .public) pt")
                self.tabBarNote = nil
            case let .failed(reason):
                self.log.warning("Tab bar toggle failed: \(reason, privacy: .public)")
                self.tabBarNote = "Tab Bar: \(reason)"
                NSSound.beep()
            }
            self.refreshMenu()
        }
    }
    /// Комбинация зарегистрирована только пока Safari активен.
    private func updateTabBarHotKey() {
        let safariActive = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == safariBundleIdentifier
        if SafariTabBarSettings.hotKeyEnabled && safariActive {
            if !tabBarHotKey.register() { log.warning("Could not register tab bar hot key") }
        } else {
            tabBarHotKey.unregister()
        }
    }
    @objc private func workspaceDidWake(_ notification: Notification) {
        guard !paused else { return }
        monitor.stop()
        startIfAllowed()
    }
    @objc private func workspaceWillSleep(_ notification: Notification) {
        monitor.stop()
        hud.dismiss()
    }
    @objc private func activeAppChanged(_ notification: Notification) {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.Safari" { hud.dismiss() }
        updateTabBarHotKey()
    }
    @objc private func openAccessibility() { openSettings("Privacy_Accessibility") }
    @objc private func openInputMonitoring() {
        if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
        openSettings("Privacy_ListenEvent")
    }
    private func openSettings(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        hud.dismiss()
        tabBarHotKey?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}

@MainActor
func runSafariSwipesApp() {
    let app = NSApplication.shared
    let delegate = SafariSwipesDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
