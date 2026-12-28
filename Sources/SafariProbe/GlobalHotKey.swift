import AppKit
import Carbon.HIToolbox

enum SafariShortcut: UInt32, CaseIterable {
    case tabBar = 1, sidebar, nextGroup, previousGroup, nextTab, previousTab, copyLink
    case newWindow, privateWindow, hardRefresh, goBack, goForward, history, downloads, airPlay

    var title: String {
        switch self {
        case .tabBar: "Collapse or Expand Tab Bar"
        case .sidebar: "Show or Hide Sidebar"
        case .nextGroup: "Next Tab Group"
        case .previousGroup: "Previous Tab Group"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        case .copyLink: "Copy Page Link"
        case .newWindow: "New Window"
        case .privateWindow: "New Private Window"
        case .hardRefresh: "Hard Refresh"
        case .goBack: "Go Back"
        case .goForward: "Go Forward"
        case .history: "Show History"
        case .downloads: "Show Downloads"
        case .airPlay: "AirPlay Video"
        }
    }

    var defaultShortcut: KeyboardShortcut? {
        switch self {
        case .tabBar: .defaultTabBar
        case .sidebar: KeyboardShortcut(kVK_ANSI_L, shiftKey | cmdKey)
        case .nextGroup: KeyboardShortcut(kVK_DownArrow, shiftKey | cmdKey)
        case .previousGroup: KeyboardShortcut(kVK_UpArrow, shiftKey | cmdKey)
        case .nextTab: KeyboardShortcut(kVK_Tab, controlKey)
        case .previousTab: KeyboardShortcut(kVK_Tab, controlKey | shiftKey)
        case .copyLink: nil
        case .newWindow: KeyboardShortcut(kVK_ANSI_N, cmdKey)
        case .privateWindow: KeyboardShortcut(kVK_ANSI_N, shiftKey | cmdKey)
        case .hardRefresh: KeyboardShortcut(kVK_ANSI_R, optionKey | cmdKey)
        case .goBack: KeyboardShortcut(kVK_ANSI_LeftBracket, cmdKey)
        case .goForward: KeyboardShortcut(kVK_ANSI_RightBracket, cmdKey)
        case .history: KeyboardShortcut(kVK_ANSI_Y, cmdKey)
        case .downloads: KeyboardShortcut(kVK_ANSI_L, optionKey | cmdKey)
        case .airPlay: KeyboardShortcut(kVK_ANSI_A, controlKey | optionKey | cmdKey)
        }
    }

    /// Safari already handles its defaults, including alternate tab shortcuts.
    var shortcutToRegister: KeyboardShortcut? {
        let isOwnAction = self == .tabBar || self == .airPlay
        guard let shortcut, isOwnAction || shortcut != defaultShortcut else { return nil }
        return shortcut
    }

    // Keep the original tabBarShortcut key and JSON format.
    var shortcut: KeyboardShortcut? {
        let key = "\(self)Shortcut"
        guard let data = UserDefaults.standard.data(forKey: key) else { return defaultShortcut }
        return (try? JSONDecoder().decode(KeyboardShortcut.self, from: data)) ?? defaultShortcut
    }

    func save(_ value: KeyboardShortcut?) {
        let key = "\(self)Shortcut"
        if let value, value != defaultShortcut {
            guard let data = try? JSONEncoder().encode(value) else { return }
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        NotificationCenter.default.post(name: .shortcutsDidChange, object: nil)
    }
}

extension Notification.Name {
    static let shortcutsDidChange = Notification.Name("safari3000.shortcutsDidChange")
}

/// One Carbon handler routes all registered combinations by action ID.
@MainActor
final class SafariHotKeys {
    nonisolated private static let signature: OSType = 0x5353_5442 // SSTB
    private var refs: [SafariShortcut: EventHotKeyRef] = [:]
    private var handler: EventHandlerRef?
    var perform: (SafariShortcut) -> Void = { _ in }

    func refresh() -> [SafariShortcut] {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        guard frontmostSafari() != nil, safariAXTrusted() else { return [] }
        if handler == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
                var id = EventHotKeyID()
                guard let context,
                      GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                        nil, MemoryLayout<EventHotKeyID>.size, nil, &id) == noErr,
                      id.signature == SafariHotKeys.signature, let action = SafariShortcut(rawValue: id.id)
                else { return OSStatus(eventNotHandledErr) }
                let keys = Unmanaged<SafariHotKeys>.fromOpaque(context).takeUnretainedValue()
                MainActor.assumeIsolated {
                    if keys.refs[action] != nil, frontmostSafari() != nil { keys.perform(action) }
                }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        }
        return SafariShortcut.allCases.filter { action in
            guard let shortcut = action.shortcutToRegister else { return false }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
            guard handler != nil,
                  RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id,
                                      GetApplicationEventTarget(), 0, &ref) == noErr else { return true }
            refs[action] = ref
            return false
        }
    }

    func invalidate() {
        for ref in refs.values { UnregisterEventHotKey(ref) }
        refs.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }
}

/// A key combination in Carbon terms (virtual key code + modifiers).
struct KeyboardShortcut: Codable, Equatable, Sendable {
    var keyCode: UInt32
    var carbonModifiers: UInt32

    /// ⌃⌥⌘T
    static let defaultTabBar = KeyboardShortcut(
        keyCode: UInt32(kVK_ANSI_T),
        carbonModifiers: UInt32(controlKey | optionKey | cmdKey)
    )

    init(_ key: Int, _ modifiers: Int) {
        self.init(keyCode: UInt32(key), carbonModifiers: UInt32(modifiers))
    }

    init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    /// From a keyDown event. nil if none of ⌃⌥⌘ is held (so ordinary keys aren't captured).
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.isDisjoint(with: [.control, .option, .command]) else { return nil }
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        self.init(keyCode: UInt32(event.keyCode), carbonModifiers: UInt32(modifiers))
    }

    var eventFlags: CGEventFlags {
        var flags: CGEventFlags = []
        if carbonModifiers & UInt32(controlKey) != 0 { flags.insert(.maskControl) }
        if carbonModifiers & UInt32(optionKey) != 0 { flags.insert(.maskAlternate) }
        if carbonModifiers & UInt32(shiftKey) != 0 { flags.insert(.maskShift) }
        if carbonModifiers & UInt32(cmdKey) != 0 { flags.insert(.maskCommand) }
        return flags
    }

    /// For example "⌃⌥⌘T".
    var display: String {
        var result = ""
        if carbonModifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if carbonModifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if carbonModifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if carbonModifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + keyName
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "Tab",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    private var keyName: String {
        if let special = Self.specialKeys[Int(keyCode)] { return special }
        if let translated = Self.translate(keyCode: keyCode), !translated.isEmpty { return translated.uppercased() }
        return "Key \(keyCode)"
    }

    /// The key's character in the ASCII-capable keyboard layout, without modifiers.
    private static func translate(keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let layoutData = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(layoutData) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                    &deadKeys, chars.count, &length, &chars)
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
}
