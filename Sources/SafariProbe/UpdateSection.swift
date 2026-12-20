import SwiftUI

struct UpdateSection: View {
    @ObservedObject private var updates = AppUpdates.shared
    @State private var details = false
    private let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    private var status: String {
        switch updates.phase {
        case .idle: "Version \(installed)"
        case .checking: "Checking for updates…"
        case .current: "Version \(installed) is up to date"
        case .available: "Version \(updates.version) available"
        case .downloading: "Downloading \(updates.version)…"
        case .extracting: "Preparing update…"
        case .ready: "Version \(updates.version) ready"
        case .installing: "Restarting…"
        case .failed: "Update failed"
        case .disabled: "Version \(installed) · Updates unavailable"
        }
    }

    var body: some View {
        Section("Updates") {
            LabeledContent {
                actions
            } label: {
                SettingsRowLabel(status, symbol: "arrow.triangle.2.circlepath", tint: .blue)
            }
            if updates.phase == .failed || updates.phase == .disabled {
                Text(updates.errorMessage).font(.callout).textSelection(.enabled)
            }
            if updates.phase == .available || updates.phase == .ready {
                if !updates.notes.isEmpty {
                    DisclosureGroup("What’s New", isExpanded: $details) {
                        Text(verbatim: updates.notes).font(.callout).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if updates.phase == .ready {
                    Text("The update will also install when you quit. macOS may ask you to grant permissions again.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if updates.phase == .downloading || updates.phase == .extracting {
                ProgressView(value: updates.progress).progressViewStyle(.linear)
            }
            Toggle("Automatically check for updates", isOn: Binding(
                get: { updates.automatic }, set: updates.setAutomatic
            )).disabled(updates.phase == .disabled)
        }
    }

    @ViewBuilder private var actions: some View {
        switch updates.phase {
        case .idle, .current, .failed:
            Button("Check for Updates", action: updates.check)
                .modifier(GlassButtonStyle(prominent: false))
        case .checking, .downloading:
            Button("Cancel", action: updates.dismiss)
        case .available, .ready:
            HStack {
                if updates.phase == .available { Button("Later", action: updates.dismiss) }
                Button(updates.phase == .ready ? "Restart and Update" : "Update", action: updates.accept)
                    .modifier(GlassButtonStyle(prominent: true))
            }
        case .extracting, .installing:
            ProgressView().controlSize(.small)
        case .disabled:
            EmptyView()
        }
    }
}
