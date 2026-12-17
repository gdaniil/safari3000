import AppKit
import SwiftUI

/// Local copies of settings (UserDefaults isn't observable); setters write to storage and notify the delegate.
@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var showGroupName: Bool { didSet { if showGroupName != oldValue { AppSettings.showGroupNameNearCursor = showGroupName; notify() } } }
    @Published var readPicker: Bool { didSet { if readPicker != oldValue { Safari3000Settings.readPickerWhenSidebarClosed = readPicker; notify() } } }
    @Published var hotKeyEnabled: Bool { didSet { if hotKeyEnabled != oldValue { SafariTabBarSettings.hotKeyEnabled = hotKeyEnabled; notify() } } }
    @Published var shortcut: KeyboardShortcut { didSet { if shortcut != oldValue { SafariTabBarSettings.shortcut = shortcut } } }

    private var observers: [NSObjectProtocol] = []

    init() {
        showGroupName = AppSettings.showGroupNameNearCursor
        readPicker = Safari3000Settings.readPickerWhenSidebarClosed
        hotKeyEnabled = SafariTabBarSettings.hotKeyEnabled
        shortcut = SafariTabBarSettings.shortcut
        for name in [Notification.Name.appSettingsDidChange, .tabBarShortcutDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            })
        }
    }

    /// Re-reads values from UserDefaults (the oldValue check avoids writing back and notifying).
    func reload() {
        showGroupName = AppSettings.showGroupNameNearCursor
        readPicker = Safari3000Settings.readPickerWhenSidebarClosed
        hotKeyEnabled = SafariTabBarSettings.hotKeyEnabled
        shortcut = SafariTabBarSettings.shortcut
    }

    private func notify() {
        NotificationCenter.default.post(name: .appSettingsDidChange, object: nil)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel
    @ObservedObject private var status = AppStatusModel.shared
    @ObservedObject private var permissions = PermissionStatusModel.shared

    var body: some View {
        Form {
            Section("General") {
                HStack {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Text(status.statusText)
                    Spacer()
                    Button(status.isRunning ? "Pause" : "Resume") { status.togglePause() }
                }
                Toggle("Show tab group name next to cursor", isOn: $model.showGroupName)
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Read Tab Group picker when Sidebar is closed", isOn: $model.readPicker)
                    Text("Used when the Safari Sidebar is closed and the group order isn't cached yet. The picker menu may flash briefly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Tab Bar") {
                Toggle("Collapse/Expand shortcut", isOn: $model.hotKeyEnabled)
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Shortcut") {
                        ShortcutRecorderView(shortcut: $model.shortcut, defaultShortcut: .defaultTabBar)
                            .disabled(!model.hotKeyEnabled)
                    }
                    Text("Works only while Safari is the active app.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Permissions") {
                ForEach(AppPermission.allCases) { permission in
                    HStack {
                        Label(permission.title, systemImage: permission.systemImage)
                            .font(.callout)
                        Spacer()
                        if permissions.granted[permission] == true {
                            Label("Allowed", systemImage: "checkmark.circle.fill")
                                .labelStyle(.titleAndIcon)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .symbolRenderingMode(.multicolor)
                        } else {
                            HStack(spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .font(.caption)
                                Button("Open Settings…") { permission.openSystemSettings() }
                                    .buttonStyle(.link)
                                    .font(.caption)
                            }
                        }
                    }
                }
            }

            Section {
                HStack {
                    Text("safari3000 runs in the background. Open it again to bring this window back.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Quit safari3000") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 460, height: 540)
    }

    private var statusColor: Color {
        if status.isRunning { return .green }
        if status.isPaused { return .orange }
        return .red
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private var window: NSWindow?
    private let model = SettingsViewModel()
    private var isPolling = false

    func show() {
        model.reload()
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model))
            hosting.sizingOptions = [.preferredContentSize]
            let window = NSWindow(contentViewController: hosting)
            window.title = "safari3000 Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
        if !isPolling {
            isPolling = true
            PermissionStatusModel.shared.beginPolling()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if isPolling {
            isPolling = false
            PermissionStatusModel.shared.endPolling()
        }
    }
}
