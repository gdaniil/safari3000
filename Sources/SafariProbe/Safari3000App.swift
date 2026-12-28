import AppKit
import ApplicationServices
import CoreGraphics
import Combine
import OSLog

@MainActor
private final class Safari3000Delegate: NSObject, NSApplicationDelegate {
    private let hud = SafariGroupHUD()
    private let log = Logger(subsystem: "com.gdaniil.safari3000", category: "agent")
    private var monitor: SafariSwipeMonitor!
    private var paused = false
    private var failure: String?
    private let tabHover = SafariTabHover()
    private let tabBarCollapser = SafariTabBarCollapser()
    private let hotKeys = SafariHotKeys()
    private let airPlay = SafariAirPlay()
    private var tabBarNote: String?
    private var observers: [NSObjectProtocol] = []
    private var permissionsCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        monitor = SafariSwipeMonitor(onConfirmedGroup: { [weak self] name in
            self?.log.info("Named group selected and confirmed")
            if AppSettings.showGroupNameNearCursor { self?.hud.show(groupName: name) }
        }, onTapDisabled: { [weak self] in
            guard let self else { return }
            self.hud.dismiss()
            self.log.warning("Input event tap disabled")
            self.paused = true
            self.failure = "Input monitoring stopped; resume to retry"
            self.refreshMenu()
        })
        hotKeys.perform = { [weak self] action in
            if action == .tabBar {
                self?.toggleTabBar()
            } else if action == .airPlay {
                guard let self else { return }
                self.airPlay.perform(notify: self.hud.showMessage)
            } else if let self, !performSafariShortcut(action, onLinkCopied: self.hud.showLinkCopied) {
                NSSound.beep()
            }
        }
        updateHotKeys()
        observers.append(NotificationCenter.default.addObserver(forName: .shortcutsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHotKeys() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .appSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refreshMenu()
            }
        })
        AppStatusModel.shared.togglePause = { [weak self] in self?.toggleMonitoring() }
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.addObserver(self, selector: #selector(workspaceDidWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspaceNotifications.addObserver(self, selector: #selector(workspaceWillSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspaceNotifications.addObserver(self, selector: #selector(activeAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        installMainMenu()
        AppUpdates.shared.start()
        startIfAllowed()

        let permissions = PermissionStatusModel.shared
        permissions.refresh()
        permissionsCancellable = permissions.$granted
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.permissionsChanged() }
            }
        OnboardingWindowController.shared.onDone = { [weak self] in
            AppSettings.onboardingCompleted = true
            if let self, !self.paused, !self.monitor.isRunning { self.startIfAllowed() }
            SettingsWindowController.shared.show()
        }
        if !AppSettings.onboardingCompleted || !permissions.allGranted {
            OnboardingWindowController.shared.show()
        }
    }

    private func permissionsChanged() {
        updateHotKeys()
        if PermissionStatusModel.shared.allGranted, !paused, !monitor.isRunning {
            startIfAllowed()
        } else {
            refreshMenu()
        }
    }

    private func installMainMenu() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "safari3000")
        appMenu.addItem(withTitle: "About safari3000", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(settings)
        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit safari3000", action: #selector(quit), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettings() { SettingsWindowController.shared.show() }

    private func startIfAllowed() {
        failure = nil
        guard AppPermission.safariControl.isGranted else {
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

    private func updateTabHover() {
        tabHover.setEnabled(AppSettings.expandTabsOnHover && !paused && frontmostSafari() != nil && safariAXTrusted())
    }

    private func refreshMenu() {
        updateTabHover()
        let state = failure ?? (paused ? "Paused" : (monitor.isRunning ? "Active" : "Stopped"))
        let model = AppStatusModel.shared
        model.statusText = state
        model.isRunning = monitor.isRunning
        model.isPaused = paused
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
    private func toggleTabBar() {
        tabHover.beginManualToggle()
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

    private func updateHotKeys() {
        let failures = hotKeys.refresh()
        if frontmostSafari() != nil {
            AppStatusModel.shared.unavailableShortcuts = failures
        }
    }

    @objc private func workspaceDidWake(_ notification: Notification) {
        guard !paused else { return }
        monitor.stop()
        startIfAllowed()
    }
    @objc private func workspaceWillSleep(_ notification: Notification) {
        tabHover.setEnabled(false)
        monitor.stop()
        hud.dismiss()
    }
    @objc private func activeAppChanged(_ notification: Notification) {
        updateTabHover()
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier != "com.apple.Safari" { hud.dismiss() }
        updateHotKeys()
    }
    @objc private func quit() { NSApp.terminate(nil) }

    /// With no menu bar item, opening the app again (Finder, Spotlight, Launchpad) brings up Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        tabHover.setEnabled(false)
        monitor?.stop()
        hud.dismiss()
        hotKeys.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        permissionsCancellable = nil
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
    }
}

@MainActor
func runSafari3000App() {
    let app = NSApplication.shared
    let delegate = Safari3000Delegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
