import AppKit
import ApplicationServices

let safariBundleIdentifier = "com.apple.Safari"

/// Timeout for AX messages to Safari. Without it, a busy Safari blocks the main thread
/// (and the event tap with it) for the default ~6 s.
let safariAXMessagingTimeout: Float = 0.25

/// A small set of AX attribute reads shared by all of the app's modules.
enum AX {
    static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        value(element, attribute) as? String
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        value(element, attribute) as? Bool
    }

    static func int(_ element: AXUIElement, _ attribute: String) -> Int? {
        value(element, attribute) as? Int
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let raw = value(element, attribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement)
    }

    static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        value(element, attribute) as? [AXUIElement]
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        elements(element, kAXChildrenAttribute) ?? []
    }

    static func role(_ element: AXUIElement) -> String? { string(element, kAXRoleAttribute) }

    static func identifier(_ element: AXUIElement) -> String? { string(element, kAXIdentifierAttribute) }

    /// The element's frame in screen coordinates; nil for a zero or non-numeric size.
    static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = value(element, kAXPositionAttribute),
              let size = value(element, kAXSizeAttribute),
              CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &extent),
              origin.x.isFinite, origin.y.isFinite, extent.width.isFinite, extent.height.isFinite,
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// The Safari application element with a limited message timeout.
    static func safariApplication(pid: pid_t) -> AXUIElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, safariAXMessagingTimeout)
        return app
    }
}

/// `kAXTrustedCheckOptionTargetBundleIdentifier` is declared only in the macOS 27.3 SDK, so
/// referencing it directly would not compile with older SDKs (CI builds with 27.0). Look the
/// symbol up at run time instead: it is nil before macOS 27.3.
private func axTrustedCheckTargetKey() -> CFString? {
    guard let handle = dlopen(nil, RTLD_NOW),
          let symbol = dlsym(handle, "kAXTrustedCheckOptionTargetBundleIdentifier") else { return nil }
    return symbol.assumingMemoryBound(to: CFString.self).pointee
}

/// Whether this process may use accessibility on Safari. On macOS 27.3 and later the check is
/// per application; before that, `AXIsProcessTrusted()` is all there is.
func safariAXTrusted() -> Bool {
    guard let key = axTrustedCheckTargetKey() else { return AXIsProcessTrusted() }
    return AXIsProcessTrustedWithOptions([key as String: safariBundleIdentifier] as CFDictionary)
}

/// Safari, if it's currently the active (frontmost) app.
@MainActor
func frontmostSafari() -> NSRunningApplication? {
    guard let app = NSWorkspace.shared.frontmostApplication,
          app.bundleIdentifier == safariBundleIdentifier else { return nil }
    return app
}
