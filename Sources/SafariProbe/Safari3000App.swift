import AppKit
import ApplicationServices
import CoreGraphics
import Combine
import OSLog

@MainActor
private final class Safari3000Delegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let hud = SafariGroupHUD()
    private let log = Logger(subsystem: "com.gdaniil.safari3000", category: "agent")
    private var monitor: SafariSwipeMonitor!
    private var paused = false
    private var failure: String?
    private let tabBarCollapser = SafariTabBarCollapser()
    private var tabBarHotKey: GlobalHotKey!
    private var tabBarNote: String?
    private var observers: [NSObjectProtocol] = []
    private var permissionsCancellable: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "safari3000"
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
        tabBarHotKey = GlobalHotKey(shortcut: SafariTabBarSettings.shortcut) { [weak self] in
            self?.toggleTabBar()
        }
        updateTabBarHotKey()
        observers.append(NotificationCenter.default.addObserver(forName: .tabBarShortcutDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.tabBarHotKey.update(SafariTabBarSettings.shortcut) {
                    self.log.warning("Could not register tab bar hot key with new shortcut")
                }
                self.updateTabBarHotKey()
                self.refreshMenu()
            }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .appSettingsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.updateTabBarHotKey()
                self?.refreshMenu()
            }
        })
        AppStatusModel.shared.togglePause = { [weak self] in self?.toggleMonitoring() }
        let workspaceNotifications = NSWorkspace.shared.notificationCenter
        workspaceNotifications.addObserver(self, selector: #selector(workspaceDidWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        workspaceNotifications.addObserver(self, selector: #selector(workspaceWillSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        workspaceNotifications.addObserver(self, selector: #selector(activeAppChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        installMainMenu()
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
    @objc private func openOnboarding() { OnboardingWindowController.shared.show() }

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

    private func refreshMenu() {
        let menu = NSMenu()
        let state = failure ?? (paused ? "Paused" : (monitor.isRunning ? "Active" : "Stopped"))
        let status = NSMenuItem(title: state, action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        let setupItem = NSMenuItem(title: "Permissions Setup…", action: #selector(openOnboarding), keyEquivalent: "")
        setupItem.target = self
        menu.addItem(setupItem)
        menu.addItem(.separator())
        let toggle = NSMenuItem(title: monitor.isRunning ? "Pause" : "Resume", action: #selector(toggleMonitoring), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        let picker = NSMenuItem(title: "Read Tab Group picker when Sidebar is closed", action: #selector(togglePickerReading), keyEquivalent: "")
        picker.target = self
        picker.state = Safari3000Settings.readPickerWhenSidebarClosed ? .on : .off
        menu.addItem(picker)
        menu.addItem(.separator())
        let tabBar = NSMenuItem(title: "Collapse/Expand Tab Bar", action: #selector(toggleTabBarFromMenu), keyEquivalent: "")
        tabBar.target = self
        menu.addItem(tabBar)
        let hotKey = NSMenuItem(title: "Use \(SafariTabBarSettings.shortcut.display) in Safari to Collapse/Expand Tab Bar", action: #selector(toggleTabBarHotKey), keyEquivalent: "")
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
        let quit = NSMenuItem(title: "Quit safari3000", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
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
    @objc private func togglePickerReading() {
        Safari3000Settings.readPickerWhenSidebarClosed.toggle()
        NotificationCenter.default.post(name: .appSettingsDidChange, object: nil)
    }
    @objc private func toggleTabBarHotKey() {
        SafariTabBarSettings.hotKeyEnabled.toggle()
        NotificationCenter.default.post(name: .appSettingsDidChange, object: nil)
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
    @objc private func openAccessibility() { AppPermission.safariControl.openSystemSettings() }
    @objc private func openInputMonitoring() { AppPermission.inputMonitoring.openSystemSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
    func applicationWillTerminate(_ notification: Notification) {
        monitor?.stop()
        hud.dismiss()
        tabBarHotKey?.invalidate()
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
