import AppKit
import ApplicationServices
import Foundation

@MainActor
private final class GroupResolutionBox {
    var value: SafariGroupResolution?
}

/// `safari-probe ax --inspect-group-state [--allow-picker]`.
/// Shows which source would give the order and current group for the focused window. Presses nothing
/// in Safari; the only exception is opening and immediately closing the picker menu with `--allow-picker`.
@MainActor
func runGroupStateInspection(allowPicker: Bool, safari: NSRunningApplication) -> Int32 {
    print("Activate Safari within 5 seconds. Group names are private local output.")
    Thread.sleep(forTimeInterval: 5)
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == safari.processIdentifier else {
        print("Safari did not become foreground before the inspection.")
        return 4
    }
    let app = AX.safariApplication(pid: safari.processIdentifier)
    guard let window = AX.element(app, kAXFocusedWindowAttribute), AX.role(window) == "AXWindow" else {
        print("Safari is foreground, but its focused window is unavailable.")
        return 4
    }
    let cache = SafariGroupOrderStore.cache
    print("Cache before: \(cache.names.count) names, stale: \(cache.isStale). Picker reading allowed: \(allowPicker).")

    let box = GroupResolutionBox()
    resolveNamedGroups(in: window, allowPicker: allowPicker) { box.value = $0 }
    let deadline = ProcessInfo.processInfo.systemUptime + 3
    while box.value == nil, ProcessInfo.processInfo.systemUptime < deadline {
        CFRunLoopRunInMode(.defaultMode, 0.02, true)
    }
    switch box.value {
    case .resolved(let resolved):
        let state = resolved.state
        print("Source: \(resolved.source.label).")
        print("Named groups: \(state.names.count); current position: \(state.selectedIndex + 1); active name: \(state.names[state.selectedIndex].debugDescription)")
        let after = SafariGroupOrderStore.cache
        print("Cache after: \(after.names.count) names, stale: \(after.isStale).")
        return 0
    case .notInNamedGroup:
        print("Source: \(GroupSource.picker.label). The current tabs are not in a named group.")
        return 4
    case .unavailable(let reason):
        print("No source available. \(reason)")
        if !allowPicker { print("Re-run with --allow-picker to also try the Tab Group picker.") }
        return 4
    case nil:
        print("Timed out waiting for the group state.")
        return 4
    }
}
