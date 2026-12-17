import AppKit
import SwiftUI

/// Управляет записью комбинации: локальные мониторы событий и их снятие.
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
        // Клик по самому полю во время записи останавливает её на mouseDown; не даём mouseUp сразу начать заново.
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

    /// Возвращает true, если событие поглощено.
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

/// Поле записи комбинации клавиш со сбросом к значению по умолчанию.
struct ShortcutRecorderView: View {
    @Binding var shortcut: KeyboardShortcut
    let defaultShortcut: KeyboardShortcut

    @StateObject private var controller = ShortcutRecorderController()

    var body: some View {
        HStack(spacing: 6) {
            field
            if shortcut != defaultShortcut {
                Button {
                    controller.stop()
                    shortcut = defaultShortcut
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.borderless)
                .help("Reset to \(defaultShortcut.display)")
                .accessibilityLabel("Reset shortcut")
            }
        }
        .onDisappear { controller.stop() }
    }

    private var fieldText: String {
        guard controller.isRecording else { return shortcut.display }
        return controller.heldModifiers.isEmpty ? "Type shortcut…" : controller.heldModifiers + "…"
    }

    private var field: some View {
        Text(fieldText)
            .font(.system(.body, design: .rounded))
            .foregroundStyle(controller.isRecording && controller.heldModifiers.isEmpty ? .secondary : .primary)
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
            .onTapGesture {
                controller.start { shortcut = $0 }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Collapse/Expand Tab Bar shortcut")
            .accessibilityValue(shortcut.display)
            .accessibilityHint("Press to record a new shortcut")
            .accessibilityAddTraits(.isButton)
    }
}
