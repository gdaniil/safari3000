import AppKit
import SwiftUI

@MainActor
final class SafariGroupHUD {
    private final class HUDPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    /// Distance from the cursor point to the label's corner.
    private static let cursorGap: CGFloat = 6
    /// Transparent margin around the label inside the panel: room for the shadow and the scale animation.
    private static let margin: CGFloat = 12
    private static let pillHeight: CGFloat = 32
    private static let visibleDuration: Duration = .milliseconds(1500)
    private static let hideDuration: Duration = .milliseconds(130)

    private let panel: HUDPanel
    private let model = GroupHUDModel()
    private var dismissal: Task<Void, Never>?

    init() {
        panel = HUDPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // SwiftUI draws the shadow: the window shadow can't keep up with the content's scale.
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        let hosting = NSHostingView(rootView: GroupHUDView(model: model, margin: Self.margin))
        hosting.sizingOptions = []
        panel.contentView = hosting
    }

    func show(groupName: String) {
        let point = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        show(groupName, on: screen, cursor: point)
    }

    func showLinkCopied(windowFrame: CGRect?) {
        show("Link copied", over: windowFrame)
    }

    /// Shows a short message over Safari's focused window.
    func showMessage(_ text: String) {
        var frame: CGRect?
        if let safari = frontmostSafari() {
            let app = AX.safariApplication(pid: safari.processIdentifier)
            frame = AX.element(app, kAXFocusedWindowAttribute).flatMap { AX.frame(of: $0) }
        }
        show(text, over: frame)
    }

    private func show(_ text: String, over windowFrame: CGRect?) {
        let screens = NSScreen.screens
        var target = NSScreen.main
        if let frame = windowFrame, let primary = screens.first {
            // Accessibility uses a top-left origin on the primary display.
            let center = CGPoint(x: frame.midX, y: primary.frame.maxY - frame.midY)
            target = screens.first { $0.frame.contains(center) } ?? target
        }
        guard let target else { return }
        show(text, on: target, cursor: nil)
    }

    private func show(_ text: String, on screen: NSScreen, cursor: CGPoint?) {
        dismissal?.cancel()
        let bounds = screen.visibleFrame
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let measured = (text as NSString).size(withAttributes: [.font: font]).width
        let width = min(max(24 + ceil(measured), 48), max(1, bounds.width - 16), 400)
        let height = Self.pillHeight
        let pillX, pillY: CGFloat
        let anchor: UnitPoint
        if let point = cursor {
            pillX = min(max(point.x + Self.cursorGap, bounds.minX + 8), bounds.maxX - width - 8)
            pillY = min(max(point.y - height - Self.cursorGap, bounds.minY + 8), bounds.maxY - height - 8)
            anchor = UnitPoint(x: (point.x - pillX) / width, y: (pillY + height - point.y) / height)
        } else {
            pillX = bounds.maxX - width - 16
            pillY = bounds.maxY - height - 16
            anchor = .topTrailing
        }
        let m = Self.margin
        let frame = NSRect(x: pillX - m, y: pillY - m, width: width + 2 * m, height: height + 2 * m)
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        var setup = Transaction()
        setup.disablesAnimations = true
        withTransaction(setup) {
            model.name = text
            model.anchor = anchor
            model.reduceMotion = reduceMotion
        }
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.26, dampingFraction: 0.72)) {
            model.visible = true
        }

        dismissal = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.visibleDuration)
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeIn(duration: 0.12)) { self.model.visible = false }
            try? await Task.sleep(for: Self.hideDuration)
            guard !Task.isCancelled else { return }
            self.panel.orderOut(nil)
        }
    }

    func dismiss() {
        dismissal?.cancel()
        dismissal = nil
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) { model.visible = false }
        panel.orderOut(nil)
    }
}

@MainActor
private final class GroupHUDModel: ObservableObject {
    @Published var name = ""
    @Published var anchor = UnitPoint.topLeading
    @Published var visible = false
    @Published var reduceMotion = false
}

private struct GroupHUDView: View {
    @ObservedObject var model: GroupHUDModel
    let margin: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        pill
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .scaleEffect(model.visible || model.reduceMotion ? 1 : 0.3, anchor: model.anchor)
            .opacity(model.visible ? 1 : 0)
            .padding(margin)
    }

    @ViewBuilder private var pill: some View {
        let label = Text(model.name)
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        if reduceTransparency {
            label.background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        } else if #available(macOS 26.0, *) {
            label.glassEffect(.regular, in: Capsule())
        } else {
            label.background(.regularMaterial, in: Capsule())
        }
    }
}
