import AppKit
import SwiftUI

/// First launch window: granting permissions and a "Done" button.
@MainActor
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    static let shared = OnboardingWindowController()

    /// Called after "Done" is clicked. By then the window is already closed.
    var onDone: () -> Void = {}

    private var window: NSWindow?
    private var hasBeenShown = false
    private var isPolling = false

    func show() {
        let window = self.window ?? makeWindow()
        self.window = window
        if !hasBeenShown {
            window.center()
            hasBeenShown = true
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        if !isPolling {
            isPolling = true
            PermissionStatusModel.shared.beginPolling()
        }
    }

    func close() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        if isPolling {
            isPolling = false
            PermissionStatusModel.shared.endPolling()
        }
    }

    private func finish() {
        close()
        onDone()
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingController(rootView: OnboardingView(model: .shared, onDone: { [weak self] in self?.finish() }))
        hosting.sizingOptions = [.preferredContentSize]
        let window = NSWindow(contentViewController: hosting)
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.title = "safari3000 Setup"
        window.backgroundColor = .windowBackgroundColor
        window.delegate = self
        return window
    }
}

private struct OnboardingView: View {
    @ObservedObject var model: PermissionStatusModel
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var firstPending: AppPermission? {
        AppPermission.allCases.first { model.granted[$0] != true }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            VStack(spacing: 12) {
                ForEach(AppPermission.allCases) { permission in
                    PermissionCard(
                        permission: permission,
                        isGranted: model.granted[permission] == true,
                        isPrimary: permission == firstPending
                    )
                }
            }
            .padding(.top, 24)
            footer
                .padding(.top, 20)
        }
        .padding(.horizontal, 28)
        .padding(.top, 52)
        .padding(.bottom, 24)
        .frame(width: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .animation(reduceMotion ? nil : .snappy, value: model.granted)
    }

    private var header: some View {
        VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.35, green: 0.62, blue: 1.0), Color(red: 0.0, green: 0.38, blue: 0.95)], startPoint: .top, endPoint: .bottom))
                Image(systemName: "rectangle.stack")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundStyle(.white)
            }
            .frame(width: 64, height: 64)
            .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
            .accessibilityHidden(true)
            .padding(.bottom, 4)

            Text("Set up safari3000")
                .font(.system(size: 22, weight: .semibold))
            Text("safari3000 needs two macOS permissions to switch Safari tab groups with a swipe.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380)
        }
    }

    private var footer: some View {
        VStack(spacing: 8) {
            if !model.allGranted {
                Text("Grant both permissions to continue")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .transition(.opacity)
            }
            Button(action: onDone) {
                Text("Done")
                    .frame(maxWidth: .infinity, minHeight: 28)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
            .disabled(!model.allGranted)
            .accessibilityLabel("Done")
        }
    }
}

private struct PermissionCard: View {
    let permission: AppPermission
    let isGranted: Bool
    let isPrimary: Bool

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.08))
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: permission.systemImage)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title)
                    .font(.headline)
                Text(permission.purpose)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if permission == .safariControl && !isGranted {
                    Text("In System & App Protection Override add safari3000, then choose Safari.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            trailing
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var trailing: some View {
        if isGranted {
            Label("Allowed", systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.green)
                .frame(minHeight: 28)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(permission.title) allowed")
        } else {
            let button = Button {
                permission.openSystemSettings()
            } label: {
                Text("Allow")
                    .frame(minWidth: 52, minHeight: 20)
            }
            .buttonBorderShape(.capsule)
            .controlSize(.large)
            .accessibilityLabel("Allow \(permission.title)")
            if isPrimary {
                button.buttonStyle(.borderedProminent)
            } else {
                button.buttonStyle(.bordered)
            }
        }
    }
}
