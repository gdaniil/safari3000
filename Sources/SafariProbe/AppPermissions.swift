import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Permissions the app needs to work.
enum AppPermission: CaseIterable, Identifiable {
    case safariControl
    case inputMonitoring

    var id: Self { self }

    var title: String {
        switch self {
        case .safariControl: "Safari Control"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    /// One short line: why the permission is needed.
    var purpose: String {
        switch self {
        case .safariControl: "Reads Safari tab groups and switches them"
        case .inputMonitoring: "Detects swipes over the tab list"
        }
    }

    /// SF Symbol name.
    var systemImage: String {
        switch self {
        case .safariControl: "safari"
        case .inputMonitoring: "hand.draw"
        }
    }

    @MainActor
    var isGranted: Bool {
        switch self {
        case .safariControl:
            if #available(macOS 27.3, *) {
                return AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionTargetBundleIdentifier as String: "com.apple.Safari"] as CFDictionary)
            } else {
                return AXIsProcessTrusted()
            }
        case .inputMonitoring:
            return CGPreflightListenEventAccess()
        }
    }

    /// Opens the right Privacy & Security page. For Input Monitoring, requests access first.
    @MainActor
    func openSystemSettings() {
        let anchor: String
        switch self {
        case .safariControl:
            anchor = "Privacy_Accessibility"
        case .inputMonitoring:
            if !CGPreflightListenEventAccess() { _ = CGRequestListenEventAccess() }
            anchor = "Privacy_ListenEvent"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Current permission state for SwiftUI. Publishes changes only when a value actually changed.
@MainActor
final class PermissionStatusModel: ObservableObject {
    static let shared = PermissionStatusModel()

    @Published private(set) var granted: [AppPermission: Bool]
    private var timer: Timer?
    private var pollingClients = 0

    init() {
        granted = Dictionary(uniqueKeysWithValues: AppPermission.allCases.map { ($0, $0.isGranted) })
    }

    var allGranted: Bool { AppPermission.allCases.allSatisfy { granted[$0] == true } }

    func refresh() {
        var next = granted
        for permission in AppPermission.allCases { next[permission] = permission.isGranted }
        if next != granted { granted = next }
    }

    /// Increments the polling client count; the timer runs while the count is above zero.
    func beginPolling() {
        pollingClients += 1
        refresh()
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func endPolling() {
        guard pollingClients > 0 else { return }
        pollingClients -= 1
        if pollingClients == 0 {
            timer?.invalidate()
            timer = nil
        }
    }
}
