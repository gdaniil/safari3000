import AppKit
import SwiftUI

/// Manages recording a shortcut: local event monitors and removing them.
@MainActor
final class ShortcutRecorderController: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var heldModifiers = ""

    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var lastStopFromClick = Date.distantPast
    private var onCapture: ((KeyboardShortcut) -> Void)?

    func start(onCapture: @escaping (KeyboardShortcut) -> Void) {
        guard !isRecording else { return }
        // Clicking the field itself while recording stops it on mouseDown; don't let mouseUp start it again right away.
        guard Date().timeIntervalSince(lastStopFromClick) > 0.3 else { return }
        self.onCapture = onCapture
        isRecording = true
        heldModifiers = ""

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            nonisolated(unsafe) let captured = event
            let consumed = MainActor.assumeIsolated { self?.handle(captured) ?? false }
            return consumed ? nil : event
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                if let self, self.isRecording {
                    self.lastStopFromClick = Date()
                    self.stop()
                }
            }
            return event
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        keyMonitor = nil
        mouseMonitor = nil
        resignObserver = nil
        onCapture = nil
        isRecording = false
        heldModifiers = ""
    }

    /// Returns true if the event was consumed.
    private func handle(_ event: NSEvent) -> Bool {
        guard isRecording else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.type == .flagsChanged {
            heldModifiers = Self.modifierSymbols(flags)
            return true
        }

        let hasModifiers = !flags.isDisjoint(with: [.control, .option, .shift, .command])
        if !hasModifiers, event.keyCode == 53 || event.keyCode == 51 || event.keyCode == 117 { // Esc, Delete, Forward Delete
            stop()
            return true
        }
        guard let shortcut = KeyboardShortcut(event: event) else {
            NSSound.beep()
            return true
        }
        let callback = onCapture
        stop()
        callback?(shortcut)
        return true
    }

    private static func modifierSymbols(_ flags: NSEvent.ModifierFlags) -> String {
        var result = ""
        if flags.contains(.control) { result += "⌃" }
        if flags.contains(.option) { result += "⌥" }
        if flags.contains(.shift) { result += "⇧" }
        if flags.contains(.command) { result += "⌘" }
        return result
    }
}

/// A shortcut recording field with a reset to the default.
struct ShortcutRecorderView: View {
    @Binding var shortcut: KeyboardShortcut?
    let action: SafariShortcut

    @StateObject private var controller = ShortcutRecorderController()

    var body: some View {
        HStack(spacing: 6) {
            field
            ZStack {
                Button {
                    controller.stop()
                    shortcut = action.defaultShortcut
                } label: {
                    Image(systemName: action.defaultShortcut == nil ? "xmark.circle" : "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .opacity(shortcut == action.defaultShortcut ? 0 : 1)
                .disabled(shortcut == action.defaultShortcut)
                .accessibilityHidden(shortcut == action.defaultShortcut)
                .help(action.defaultShortcut.map { "Reset to \($0.display)" } ?? "Clear shortcut")
                .accessibilityLabel(action.defaultShortcut == nil ? "Clear shortcut" : "Reset shortcut")
            }
            .frame(width: 16)
        }
        .onDisappear { controller.stop() }
    }

    private var fieldText: String {
        guard controller.isRecording else { return shortcut?.display ?? "Record Shortcut" }
        return controller.heldModifiers.isEmpty ? "Type shortcut…" : controller.heldModifiers + "…"
    }

    private var field: some View {
        Button {
            controller.start { shortcut = $0 }
        } label: {
            Text(fieldText)
                .font(.system(.body, design: .rounded))
                .foregroundStyle(controller.heldModifiers.isEmpty && (controller.isRecording || shortcut == nil) ? .secondary : .primary)
                .frame(minWidth: 110)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(controller.isRecording ? Color.accentColor : Color(nsColor: .separatorColor),
                                      lineWidth: controller.isRecording ? 2 : 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(action.title) shortcut")
        .accessibilityValue(controller.isRecording ? fieldText : shortcut?.display ?? "Unassigned")
        .accessibilityHint("Press to record a new shortcut")
    }
}
