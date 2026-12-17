import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// Разрешения, которые нужны приложению для работы.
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

    /// Одна короткая строка: зачем нужно разрешение.
    var purpose: String {
        switch self {
        case .safariControl: "Reads Safari tab groups and switches them"
        case .inputMonitoring: "Detects swipes over the tab list"
        }
    }

    /// Название SF Symbol.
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

    /// Открывает нужный экран «Конфиденциальность и безопасность». Для Input Monitoring сначала запрашивает доступ.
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

/// Текущее состояние разрешений для SwiftUI. Публикует изменения только когда значение реально поменялось.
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

    /// Увеличивает счётчик клиентов опроса; таймер работает, пока счётчик больше нуля.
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
