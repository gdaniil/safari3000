import Carbon.HIToolbox

/// Глобальная горячая клавиша через Carbon RegisterEventHotKey: отдельных разрешений не требует.
/// Регистрируется только пока Safari активен, чтобы не перехватывать комбинацию в других приложениях.
@MainActor
final class GlobalHotKey {
    let keyCode: UInt32
    let modifiers: UInt32
    private let action: @MainActor () -> Void
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    init(keyCode: UInt32, modifiers: UInt32, action: @escaping @MainActor () -> Void) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.action = action
    }

    var isRegistered: Bool { hotKeyRef != nil }

    @discardableResult
    func register() -> Bool {
        guard hotKeyRef == nil else { return true }
        if handlerRef == nil {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let hotKey = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
                MainActor.assumeIsolated { hotKey.action() }
                return noErr
            }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
            guard status == noErr else { return false }
        }
        let id = EventHotKeyID(signature: OSType(0x5353_5442), id: 1) // 'SSTB'
        return RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef) == noErr
    }

    func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    func invalidate() {
        unregister()
        if let handlerRef { RemoveEventHandler(handlerRef) }
        handlerRef = nil
    }
}

/// ⌃⌥⌘T
enum TabBarHotKey {
    static let keyCode = UInt32(kVK_ANSI_T)
    static let modifiers = UInt32(controlKey | optionKey | cmdKey)
    static let display = "⌃⌥⌘T"
}
