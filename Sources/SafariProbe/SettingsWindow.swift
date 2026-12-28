import AppKit
import SwiftUI

/// Local copies of settings (UserDefaults isn't observable); setters write to storage and notify the delegate.
@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var expandTabsOnHover: Bool {
        didSet {
            guard expandTabsOnHover != oldValue else { return }
            AppSettings.expandTabsOnHover = expandTabsOnHover
            notify()
        }
    }
    @Published var showGroupName: Bool { didSet { if showGroupName != oldValue { AppSettings.showGroupNameNearCursor = showGroupName; notify() } } }
    @Published private(set) var shortcuts: [SafariShortcut: KeyboardShortcut] = [:]
    @Published var conflict: String?

    func binding(for action: SafariShortcut) -> Binding<KeyboardShortcut?> {
        Binding(get: { self.shortcuts[action] }, set: { value in
            if let value, let other = self.shortcuts.first(where: { $0.key != action && $0.value == value }) {
                self.conflict = "\(value.display) is already assigned to “\(other.key.title)”."
                return
            }
            AppStatusModel.shared.unavailableShortcuts.removeAll { $0 == action }
            action.save(value)
        })
    }

    private var observers: [NSObjectProtocol] = []

    init() {
        expandTabsOnHover = AppSettings.expandTabsOnHover
        showGroupName = AppSettings.showGroupNameNearCursor
        reload()
        for name in [Notification.Name.appSettingsDidChange, .shortcutsDidChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            })
        }
    }

    /// Re-reads values from UserDefaults (the oldValue check avoids writing back and notifying).
    func reload() {
        expandTabsOnHover = AppSettings.expandTabsOnHover
        showGroupName = AppSettings.showGroupNameNearCursor
        shortcuts = Dictionary(uniqueKeysWithValues: SafariShortcut.allCases.map { ($0, $0.shortcut) }).compactMapValues { $0 }
    }

    private func notify() {
        NotificationCenter.default.post(name: .appSettingsDidChange, object: nil)
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsViewModel
    @ObservedObject private var status = AppStatusModel.shared
    @ObservedObject private var permissions = PermissionStatusModel.shared

    private enum Pane: String, CaseIterable {
        case general = "General", shortcuts = "Shortcuts"
    }
    @State private var pane = Pane.general

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(Pane.allCases, id: \.self) { item in
                    Button {
                        pane = item
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item == .general ? "gearshape.fill" : "keyboard")
                                .font(.system(size: 21, weight: .medium))
                                .frame(height: 24)
                            Text(item.rawValue).font(.callout.weight(.medium))
                        }
                        .frame(width: 92, height: 58)
                        .foregroundStyle(pane == item ? Color.primary : .secondary)
                        .background(Color.white.opacity(pane == item ? 0.14 : 0), in: RoundedRectangle(cornerRadius: 12))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(pane == item ? .isSelected : [])
                }
            }
            .padding(.top, 22)
            .padding(.bottom, 8)
            Divider()
            Group {
                switch pane {
                case .general:
                    VStack(spacing: 0) {
                        generalForm
                        footer
                    }
                case .shortcuts:
                    shortcutsForm
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(height: max(320, min(612, (NSScreen.main?.visibleFrame.height ?? 800) - 130)))
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .background(backdrop)
        .alert("Shortcut Already in Use", isPresented: Binding(
            get: { model.conflict != nil }, set: { if !$0 { model.conflict = nil } }
        )) {
            Button("OK") { model.conflict = nil }
        } message: {
            Text(model.conflict ?? "")
        }
    }

    private var generalForm: some View {
        Form {
            Section {
                appStatusRow
            }

            Section {
                Toggle(isOn: $model.expandTabsOnHover) {
                    SettingsRowLabel(
                        "Expand tabs on hover",
                        subtitle: "Temporarily expands Safari’s collapsed tab bar",
                        symbol: "sidebar.left", tint: .indigo
                    )
                }
                Toggle(isOn: $model.showGroupName) {
                    SettingsRowLabel(
                        "Group name next to cursor",
                        subtitle: "Shows which tab group you swiped to",
                        symbol: "text.bubble.fill", tint: .blue
                    )
                }
            } header: {
                Text("General")
            }

            UpdateSection()

            Section {
                ForEach(AppPermission.allCases) { permission in
                    permissionRow(permission)
                }
            } header: {
                Text("Permissions")
            }
        }
    }

    private var shortcutsForm: some View {
        Form {
            Section("Video") {
                shortcutRow(.airPlay, "airplayvideo", .pink)
            }
            Section("Panels") {
                shortcutRow(.tabBar, "rectangle.leadingthird.inset.filled", .indigo)
                shortcutRow(.sidebar, "sidebar.left", .indigo)
            }
            Section("Windows") {
                shortcutRow(.newWindow, "macwindow.badge.plus", .purple)
                shortcutRow(.privateWindow, "eyeglasses", .purple)
            }
            Section("Tab Groups") {
                shortcutRow(.nextGroup, "arrow.down", .teal)
                shortcutRow(.previousGroup, "arrow.up", .teal)
            }
            Section("Tabs") {
                shortcutRow(.nextTab, "arrow.right", .blue)
                shortcutRow(.previousTab, "arrow.left", .blue)
            }
            Section("Navigation") {
                shortcutRow(.goBack, "chevron.left", .orange)
                shortcutRow(.goForward, "chevron.right", .orange)
                shortcutRow(.hardRefresh, "arrow.clockwise", .orange)
                shortcutRow(.copyLink, "link", .orange)
            }
            Section {
                shortcutRow(.history, "clock.arrow.circlepath", .green)
                shortcutRow(.downloads, "arrow.down.circle", .green)
            } header: {
                Text("History & Downloads")
            } footer: {
                Text("Shortcuts work while Safari is active. Click a field and press a key with ⌃, ⌥ or ⌘. Press Esc to cancel.")
            }
        }
    }

    private func shortcutRow(_ action: SafariShortcut, _ symbol: String, _ tint: Color) -> some View {
        LabeledContent {
            ShortcutRecorderView(shortcut: model.binding(for: action), action: action)
        } label: {
            SettingsRowLabel(action.title,
                subtitle: status.unavailableShortcuts.contains(action) ? "Unavailable. Try another shortcut." : nil,
                symbol: symbol, tint: tint)
        }
    }

    // MARK: Rows

    private var appStatusRow: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("safari3000")
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor.gradient)
                        .frame(width: 7, height: 7)
                    Text(status.statusText.isEmpty ? "Starting…" : status.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .contentTransition(.opacity)
                }
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(.snappy) { status.togglePause() }
            } label: {
                Label(status.isRunning ? "Pause" : "Resume",
                      systemImage: status.isRunning ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
            }
            .modifier(GlassButtonStyle(prominent: !status.isRunning))
        }
    }

    @ViewBuilder
    private func permissionRow(_ permission: AppPermission) -> some View {
        let granted = permissions.granted[permission] == true
        HStack(alignment: .center, spacing: 12) {
            SettingsRowLabel(
                permission.title,
                subtitle: permission.purpose,
                symbol: permission.systemImage,
                tint: granted ? .green : .orange
            )
            Spacer(minLength: 0)
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .symbolRenderingMode(.hierarchical)
            } else {
                Button("Allow…") { permission.openSystemSettings() }
                    .modifier(GlassButtonStyle(prominent: true))
                    .tint(.orange)
            }
        }
        .animation(.snappy, value: granted)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Runs in the background. Open the app again to bring this window back.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Button("Quit", role: .destructive) { NSApp.terminate(nil) }
                .modifier(GlassButtonStyle(prominent: false))
        }
        .padding(.horizontal, 24)
        .padding(.top, 2)
        .padding(.bottom, 20)
    }

    // MARK: Background

    /// A soft tint at the top gives the glass something to refract.
    private var backdrop: some View {
        ZStack(alignment: .top) {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [Color.accentColor.opacity(0.22), statusColor.opacity(0.08), .clear],
                startPoint: .top, endPoint: .bottom
            )
            .frame(height: 260)
            .animation(.easeInOut(duration: 0.6), value: status.isRunning)
        }
        .ignoresSafeArea()
    }

    private var statusColor: Color {
        if status.isRunning { return .green }
        if status.isPaused { return .orange }
        return .red
    }
}

/// A System Settings-style row label: a colored icon tile, a title and an optional subtitle.
struct SettingsRowLabel: View {
    let title: String
    var subtitle: String?
    let symbol: String
    let tint: Color

    init(_ title: String, subtitle: String? = nil, symbol: String, tint: Color) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .shadow(color: tint.opacity(0.3), radius: 2, y: 1)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// Liquid Glass buttons on macOS 26+, bordered buttons before that.
struct GlassButtonStyle: ViewModifier {
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                content.buttonStyle(.glassProminent)
            } else {
                content.buttonStyle(.glass)
            }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

/// A glass capsule on macOS 26+, material before that, solid when transparency is reduced.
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
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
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
