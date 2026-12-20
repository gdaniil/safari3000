import AppKit
import Combine
import Sparkle
import UserNotifications

/// One Sparkle session survives closing and reopening Settings.
@MainActor
final class AppUpdates: NSObject, ObservableObject, SPUUserDriver, UNUserNotificationCenterDelegate {
    static let shared = AppUpdates()

    enum Phase: Equatable {
        case idle, checking, current, available, downloading, extracting, ready, installing, failed, disabled
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var progress: Double?
    @Published private(set) var automatic = false
    private(set) var version = ""
    private(set) var notes = ""
    private(set) var errorMessage = ""
    private var updater: SPUUpdater?
    private var choice: ((SPUUserUpdateChoice) -> Void)?
    private var cancelAction: (() -> Void)?
    private var received: UInt64 = 0
    private var expected: UInt64 = 0
    private let notificationID = "safari3000.update"

    func start() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil else {
            errorMessage = "This build has no update signing key."
            phase = .disabled
            return
        }
        let service = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: self, delegate: nil)
        do {
            try service.start()
            updater = service
            automatic = service.automaticallyChecksForUpdates
            UNUserNotificationCenter.current().delegate = self
        } catch {
            errorMessage = error.localizedDescription
            phase = .disabled
        }
    }

    func setAutomatic(_ enabled: Bool) {
        updater?.automaticallyChecksForUpdates = enabled
        automatic = updater?.automaticallyChecksForUpdates ?? false
    }

    func check() {
        guard let updater, updater.canCheckForUpdates else { return }
        updater.checkForUpdates()
    }

    func accept() {
        guard let reply = choice else { return }
        choice = nil
        clearReminder()
        progress = nil
        phase = phase == .ready ? .installing : .downloading
        reply(.install)
    }

    func dismiss() {
        let reply = choice
        let cancel = cancelAction
        choice = nil
        cancelAction = nil
        clearReminder()
        phase = .idle
        reply?(.dismiss)
        cancel?()
    }

    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: automatic, sendSystemProfile: false))
    }

    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {
        cancelAction = cancellation
        phase = .checking
    }

    func showUpdateFound(with item: SUAppcastItem, state: SPUUserUpdateState,
                         reply: @escaping (SPUUserUpdateChoice) -> Void) {
        cancelAction = nil
        version = item.displayVersionString
        notes = item.itemDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        choice = reply
        phase = state.stage == .installing ? .ready : .available
        if !state.userInitiated && !NSApp.isActive { remind() }
    }

    // Our signed feed carries inline plain text only.
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: Error) {}

    func showUpdateNotFoundWithError(_ error: Error, acknowledgement: @escaping () -> Void) {
        phase = .current
        acknowledgement()
    }

    func showUpdaterError(_ error: Error, acknowledgement: @escaping () -> Void) {
        errorMessage = error.localizedDescription
        phase = .failed
        acknowledgement()
    }

    func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelAction = cancellation
        expected = 0
        received = 0
        progress = nil
        phase = .downloading
    }

    func showDownloadDidReceiveExpectedContentLength(_ length: UInt64) { expected = length }

    func showDownloadDidReceiveData(ofLength length: UInt64) {
        received += length
        if expected > 0 { progress = min(1, Double(received) / Double(expected)) }
    }

    func showDownloadDidStartExtractingUpdate() {
        cancelAction = nil
        progress = nil
        phase = .extracting
    }

    func showExtractionReceivedProgress(_ value: Double) { progress = value }

    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        choice = reply
        phase = .ready
    }

    func showInstallingUpdate(withApplicationTerminated terminated: Bool,
                              retryTerminatingApplication: @escaping () -> Void) {
        phase = .installing
    }

    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) {
        phase = .idle
        acknowledgement()
    }

    func dismissUpdateInstallation() {
        cancelAction = nil
        choice = nil
        if phase != .failed && phase != .current { phase = .idle }
    }

    func showUpdateInFocus() { SettingsWindowController.shared.show() }

    private func clearReminder() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [notificationID])
    }

    private func remind() {
        Task {
            let center = UNUserNotificationCenter.current()
            guard (try? await center.requestAuthorization(options: [.alert])) == true,
                  phase == .available || phase == .ready else { return }
            let content = UNMutableNotificationContent()
            content.title = "safari3000 \(version) is available"
            content.body = "Open Settings to review and install the update."
            try? await center.add(UNNotificationRequest(identifier: notificationID, content: content, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        await MainActor.run { SettingsWindowController.shared.show() }
    }
}
