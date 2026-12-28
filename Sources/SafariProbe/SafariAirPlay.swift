import AppKit
import GestureCore
import OSLog

/// Sends the video on the current Safari tab to AirPlay, even when the site's player has no button.
/// Uses Apple events: Safari's Accessibility tree has no way to reach a page's video element.
@MainActor
final class SafariAirPlay {
    private let log = Logger(subsystem: "com.gdaniil.safari3000", category: "airplay")
    private var running = false

    /// `notify` shows a short message over the Safari window.
    func perform(notify: @escaping @MainActor (String) -> Void) {
        guard !running, let safari = frontmostSafari() else { return }
        running = true
        let pid = safari.processIdentifier
        Task { @MainActor [weak self] in
            // The first use shows the system's Automation prompt, which blocks until answered.
            let status = await Task.detached { Self.automationPermission(pid: pid) }.value
            guard let self else { return }
            defer { self.running = false }
            guard status != OSStatus(errAEEventNotPermitted) else { return self.explainAutomation() }
            guard frontmostSafari()?.processIdentifier == pid else { return }
            self.runScript(notify: notify)
        }
    }

    nonisolated private static func automationPermission(pid: pid_t) -> OSStatus {
        var pid = pid
        var target = AEAddressDesc()
        guard AECreateDesc(typeKernelProcessID, &pid, MemoryLayout<pid_t>.size, &target) == noErr else {
            return OSStatus(errAEEventNotPermitted)
        }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, true)
    }

    private func runScript(notify: @MainActor (String) -> Void) {
        let escaped = AirPlayScript.source
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        with timeout of 3 seconds
            tell application id "\(safariBundleIdentifier)" to do JavaScript "\(escaped)" in current tab of front window
        end timeout
        """
        var error: NSDictionary?
        let reply = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error {
            let number = error[NSAppleScript.errorNumber] as? Int ?? 0
            let message = error[NSAppleScript.errorMessage] as? String ?? "Unknown error"
            log.warning("AirPlay script failed: \(number, privacy: .public) \(message, privacy: .public)")
            if number == Int(errAEEventNotPermitted) { return explainAutomation() }
            return explainScripting(message)
        }
        switch AirPlayScript.Result(reply?.stringValue) {
        case .requested(streamOnly: false):
            notify("Choose a device, or click AirPlay")
        case .requested(streamOnly: true):
            notify("This stream may not play over AirPlay")
        case let .embeddedPlayer(url):
            guard let safari = NSWorkspace.shared.urlForApplication(withBundleIdentifier: safariBundleIdentifier) else { return }
            NSWorkspace.shared.open([url], withApplicationAt: safari, configuration: NSWorkspace.OpenConfiguration())
            notify("Player opened. Press play, then try again")
        case .noVideo:
            notify("No video found. Press play first")
            NSSound.beep()
        }
    }

    private func explainAutomation() {
        let open = alert(
            "safari3000 can’t control Safari",
            "To use AirPlay Video, turn on Safari under safari3000 in System Settings → Privacy & Security → Automation.",
            button: "Open Settings"
        )
        if open, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    private func explainScripting(_ message: String) {
        _ = alert(
            "Safari didn’t run the AirPlay script",
            """
            AirPlay Video needs a Safari setting:
            1. Safari → Settings → Advanced: turn on “Show features for web developers”.
            2. Safari → Settings → Developer: turn on “Allow JavaScript from Apple Events”.

            The setting also lets other apps you allow to control Safari run scripts on web pages.

            Safari said: \(message)
            """,
            button: "OK"
        )
    }

    private func alert(_ title: String, _ text: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: button)
        if button != "OK" { alert.addButton(withTitle: "Cancel") }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
