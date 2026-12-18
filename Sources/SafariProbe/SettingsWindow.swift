import AppKit
import SwiftUI

/// Local copies of settings (UserDefaults isn't observable); setters write to storage and notify the delegate.
@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var showGroupName: Bool { didSet { if showGroupName != oldValue { AppSettings.showGroupNameNearCursor = showGroupName; notify() } } }
    @Published var hotKeyEnabled: Bool { didSet { if hotKeyEnabled != oldValue { SafariTabBarSettings.hotKeyEnabled = hotKeyEnabled; notify() } } }
    @Published var shortcut: KeyboardShortcut { didSet { if shortcut != oldValue { SafariTabBarSettings.shortcut = shortcut } } }

    private var observers: [NSObjectProtocol] = []

    init() {
        showGroupName = AppSettings.showGroupNameNearCursor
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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                Section {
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

                Section {
                    Toggle(isOn: $model.hotKeyEnabled.animation(.snappy)) {
                        SettingsRowLabel(
                            "Collapse/Expand shortcut",
                            subtitle: "Works only while Safari is the active app",
                            symbol: "sidebar.left", tint: .indigo
                        )
                    }
                    if model.hotKeyEnabled {
                        LabeledContent {
                            ShortcutRecorderView(shortcut: $model.shortcut, defaultShortcut: .defaultTabBar)
                        } label: {
                            SettingsRowLabel("Shortcut", symbol: "command", tint: .gray)
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                } header: {
                    Text("Tab Bar")
                }

                Section {
                    ForEach(AppPermission.allCases) { permission in
                        permissionRow(permission)
                    }
                } header: {
                    Text("Permissions")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)

            footer
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .background(backdrop)
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)

            VStack(spacing: 2) {
                Text("safari3000")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                Text("Swipe between Safari tab groups")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                statusPill
                Button {
                    withAnimation(.snappy) { status.togglePause() }
                } label: {
                    Label(status.isRunning ? "Pause" : "Resume",
                          systemImage: status.isRunning ? "pause.fill" : "play.fill")
                        .contentTransition(.symbolEffect(.replace))
                }
                .modifier(GlassButtonStyle(prominent: !status.isRunning))
                .controlSize(.large)
            }
            .padding(.top, 4)
        }
        .padding(.top, 36) // room for the transparent title bar
        .padding(.bottom, 4)
    }

    private var statusPill: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(statusColor.gradient)
                .frame(width: 8, height: 8)
                .shadow(color: statusColor.opacity(0.8), radius: status.isRunning ? 4 : 0)
                .phaseAnimator([false, true], trigger: status.isRunning) { dot, on in
                    dot.scaleEffect(on && status.isRunning ? 1.25 : 1)
                }
            Text(status.statusText.isEmpty ? "Starting…" : status.statusText)
                .font(.callout.weight(.medium))
                .contentTransition(.opacity)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .modifier(GlassCapsule(reduceTransparency: reduceTransparency))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Status: \(status.statusText)")
    }

    // MARK: Rows

    @ViewBuilder
    private func permissionRow(_ permission: AppPermission) -> some View {
        let granted = permissions.granted[permission] == true
        LabeledContent {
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
        } label: {
            SettingsRowLabel(
                permission.title,
                subtitle: permission.purpose,
                symbol: permission.systemImage,
                tint: granted ? .green : .orange
            )
        }
        .animation(.snappy, value: granted)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Runs in the background. Open the app again to bring this window back.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Version \(appVersion)")
                    .foregroundStyle(.tertiary)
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

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    private var statusColor: Color {
        if status.isRunning { return .green }
        if status.isPaused { return .orange }
        return .red
    }
}

/// A System Settings-style row label: a colored icon tile, a title and an optional subtitle.
private struct SettingsRowLabel: View {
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
private struct GlassButtonStyle: ViewModifier {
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
private struct GlassCapsule: ViewModifier {
    let reduceTransparency: Bool

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: .controlBackgroundColor), in: Capsule())
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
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
