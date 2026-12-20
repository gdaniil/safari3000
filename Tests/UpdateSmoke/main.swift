// Isolated app for testing the production driver without monitoring input or touching Safari.
import AppKit
import Combine

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    func show() {}
}

@MainActor
final class SmokeDelegate: NSObject, NSApplicationDelegate {
    private var observation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as! String
        print("Started \(version)")
        if version == "0.9.1" {
            try! version.write(to: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("restarted"),
                               atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
            return
        }
        let driver = AppUpdates.shared
        observation = driver.$phase.sink { phase in
            print(phase, driver.errorMessage)
            fflush(nil)
            DispatchQueue.main.async {
                switch phase {
                case .available, .ready: driver.accept()
                case .failed, .disabled, .current: NSApp.terminate(nil)
                default: break
                }
            }
        }
        driver.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { driver.check() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { NSApp.terminate(nil) }
    }
}

let app = NSApplication.shared
let delegate = SmokeDelegate()
app.delegate = delegate
app.run()
