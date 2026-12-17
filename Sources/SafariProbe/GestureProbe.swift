import AppKit
import CoreGraphics
import Foundation

private final class ScrollCapture {
    var samples: [String] = []
    var dropped = 0
    var disabled = false
    let start = ProcessInfo.processInfo.systemUptime
}

private func scrollCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    let capture = Unmanaged<ScrollCapture>.fromOpaque(info).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        capture.disabled = true
        CFRunLoopStop(CFRunLoopGetMain())
    } else if type == .scrollWheel {
        guard capture.samples.count < 10000 else { capture.dropped += 1; return Unmanaged.passUnretained(event) }
        let fields: [CGEventField] = [.scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2, .scrollWheelEventIsContinuous, .scrollWheelEventScrollPhase, .scrollWheelEventMomentumPhase]
        let values = fields.map { event.getIntegerValueField($0) }
        let ns = NSEvent(cgEvent: event)
        let elapsed = ProcessInfo.processInfo.systemUptime - capture.start
        capture.samples.append("t=\(String(format: "%.3f", elapsed)) dy=\(values[0]) dx=\(values[1]) continuous=\(values[2]) phase=\(values[3]) momentum=\(values[4]) nsDX=\(ns?.scrollingDeltaX ?? 0) nsDY=\(ns?.scrollingDeltaY ?? 0) nsPhase=\(ns?.phase.rawValue ?? 0) nsMomentum=\(ns?.momentumPhase.rawValue ?? 0)")
    }
    return Unmanaged.passUnretained(event)
}

func runGestureProbe(arguments: [String]) -> Int32 {
    let usage = "Usage: safari-probe scroll [seconds: 1...120]"
    if arguments == ["--help"] || arguments == ["-h"] { print(usage); return 0 }
    let seconds: Double
    if arguments.isEmpty { seconds = 15 }
    else if arguments.count == 1, let value = Double(arguments[0]), value.isFinite, (1...120).contains(value) { seconds = value }
    else { print(usage); return 2 }
    print("Passive scroll capture for \(seconds) seconds; no coordinates, window titles, or keys are recorded.")
    print("Compare separate captures over Safari sidebar, page, toolbar, and another app; repeat with Natural Scrolling on and off. Record each region and setting separately. Public scroll events do not prove finger count or device type.")
    let capture = ScrollCapture()
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue, callback: scrollCallback, userInfo: Unmanaged.passUnretained(capture).toOpaque()) else {
        print("Could not create passive event tap. Check Input Monitoring permission for the running terminal or app in System Settings; no permission was requested.")
        return 1
    }
    guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { print("Could not create event tap run-loop source."); return 1 }
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    let enabled = CGEvent.tapIsEnabled(tap: tap)
    print("Event tap enabled: \(enabled); begin scrolling now.")
    if enabled { CFRunLoopRunInMode(.defaultMode, seconds, false) }
    CGEvent.tapEnable(tap: tap, enable: false)
    CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
    for sample in capture.samples { print(sample) }
    if capture.dropped > 0 { print("Dropped \(capture.dropped) samples after reaching buffer capacity.") }
    if capture.disabled { print("Event tap was disabled during capture.") }
    print("Capture ended.")
    return enabled && !capture.disabled ? 0 : 1
}
