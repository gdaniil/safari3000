import AppKit
import CoreGraphics
import Foundation
import GestureCore

@MainActor
private final class ObserverState {
    // The labelled local calibration measured positive X for a right-to-left swipe.
    var recognizer = SwipeRecognizer(configuration: .init(positiveX: .next))
    var persistent = false
    var onConfirmed: (@MainActor (String) -> Void)?
    var onDisabled: (@MainActor () -> Void)?
    var switchOnce = false
    var guardNamedGroups = false
    var deadline: TimeInterval = 0
    var guardedResult: GuardedTabGroupAttempt?
    var guardedStarted = false
    var calibrationLabel: String?
    var calibrationRawX: Double?
    var calibrationPhase: UInt = 0
    var calibrationCGX: Double = 0
    var calibrationAppKitX: Double = 0
    var calibrationNormalizedX: Double = 0
    var calibrationInverted = 0
    var calibrationSamples = 0
    var actionQueued = false
    var observing = false
    var actionResult: TabGroupMenuAttempt?
    var gestureStartedAt: TimeInterval?
    var beginToRecognition: TimeInterval?
    var recognizedAt: TimeInterval?
    var actionReturnedAt: TimeInterval?
    var validationFailure: String?
    var groupStateAfterValidationFailure: String?
    var startPoint: CGPoint?
    var region: SafariGestureRegion?
    var pid: pid_t = 0
    var tap: CFMachPort?
    var disabled = false
    var samples = 0
    var positive = 0
    var negative = 0
    var inverted = 0
    var next = 0
    var previous = 0
    var regionDetected = false
    var startsInside = 0
    var startsOutside = 0
    var eventInside = 0
    var pointerInContainer = 0
    var pointerUnavailable = 0
    var initialInside = false
    var directions: [SwipeDirection] = []
}

private func observerCallback(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent, _ info: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let info else { return Unmanaged.passUnretained(event) }
    let state = Unmanaged<ObserverState>.fromOpaque(info).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated {
            // A timeout (slow handler) is no reason to ask the user to press Resume:
            // turn the tap back on and carry on. A user-disabled tap is handled as before.
            if state.persistent, type == .tapDisabledByTimeout, let tap = state.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
                if CGEvent.tapIsEnabled(tap: tap) {
                    state.recognizer.reset()
                    state.region = nil
                    state.initialInside = false
                    return
                }
            }
            state.disabled = true
            if state.persistent { state.onDisabled?() }
            else { CFRunLoopStop(CFRunLoopGetMain()) }
        }
    } else if type == .scrollWheel,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0,
              event.getIntegerValueField(.scrollWheelEventMomentumPhase) == 0,
              let scroll = NSEvent(cgEvent: event), scroll.momentumPhase.isEmpty {
        let phase = scroll.phase.rawValue
        let location = event.location
        let cgX = Double(event.getIntegerValueField(.scrollWheelEventPointDeltaAxis2))
        let inverted = scroll.isDirectionInvertedFromDevice
        let scale = inverted ? -1.0 : 1.0
        let x = Double(scroll.scrollingDeltaX) * scale
        let y = Double(scroll.scrollingDeltaY) * scale
        MainActor.assumeIsolated {
            observeScroll(phase: NSEvent.Phase(rawValue: phase), location: location, x: x, y: y, inverted: inverted, cgX: cgX, state: state)
        }
    }
    return Unmanaged.passUnretained(event)
}

@MainActor
private func observeScroll(phase: NSEvent.Phase, location: CGPoint, x: Double, y: Double, inverted: Bool, cgX: Double, state: ObserverState) {
    let normalizedPhase: SwipeEvent.Phase
    if phase.contains(.cancelled) { normalizedPhase = .cancelled }
    else if phase.contains(.began) { normalizedPhase = .began }
    else if phase.contains(.ended) { normalizedPhase = .ended }
    else if phase.contains(.changed) { normalizedPhase = .changed }
    else { return }

    guard state.calibrationRawX == nil, !state.persistent || !state.actionQueued else { return }
    if normalizedPhase == .began {
        // The window under the pointer is looked up on demand at gesture start, with no background polling.
        state.region = nil
        state.recognizer.reset()
        state.initialInside = false
        state.startPoint = nil
        if let pointer = CGEvent(source: nil)?.location {
            if case let .available(found) = inspectSafariGestureRegion(at: pointer, requireVisibleRows: !state.guardNamedGroups),
               let pid = frontmostSafari()?.processIdentifier {
                state.region = found
                state.pid = pid
                state.regionDetected = true
                state.startPoint = pointer
            }
        } else if !state.persistent {
            state.pointerUnavailable += 1
        }
    }
    guard let region = state.region,
          NSWorkspace.shared.frontmostApplication?.processIdentifier == state.pid else {
        state.region = nil
        state.recognizer.reset()
        state.initialInside = false
        return
    }
    if !state.persistent {
        if inverted { state.inverted += 1 }
        state.samples += 1
        if x > 0 { state.positive += 1 } else if x < 0 { state.negative += 1 }
    }
    if normalizedPhase == .began {
        state.gestureStartedAt = nil
        state.calibrationCGX = 0
        state.calibrationAppKitX = 0
        state.calibrationNormalizedX = 0
        state.calibrationInverted = 0
        state.calibrationSamples = 0
        if !state.persistent && region.bounds.contains(location) { state.eventInside += 1 }
        if let pointer = state.startPoint {
            if !state.persistent && region.tabBarBounds.contains(pointer) { state.pointerInContainer += 1 }
            state.initialInside = region.bounds.contains(pointer)
            if !state.persistent {
                if state.switchOnce && state.initialInside { state.gestureStartedAt = ProcessInfo.processInfo.systemUptime }
                if state.initialInside { state.startsInside += 1 } else { state.startsOutside += 1 }
            }
        }
    }
    if state.calibrationLabel != nil && state.initialInside {
        state.calibrationCGX += cgX
        state.calibrationAppKitX += inverted ? -x : x
        state.calibrationNormalizedX += x
        state.calibrationSamples += 1
        if inverted { state.calibrationInverted += 1 }
    }
    let sample = SwipeEvent(phase: normalizedPhase, x: x, y: y, eligible: state.initialInside, context: region.context)
    if let direction = state.recognizer.consume(sample) {
        if !state.persistent {
            if state.directions.count < 64 { state.directions.append(direction) }
            if direction == .next { state.next += 1 } else { state.previous += 1 }
        }
        if state.calibrationLabel != nil {
            state.calibrationRawX = inverted ? -x : x
            state.calibrationPhase = phase.rawValue
            CFRunLoopStop(CFRunLoopGetMain())
            return
        }
        if state.switchOnce && !state.actionQueued, let point = state.startPoint {
            state.actionQueued = true
            let recognized = ProcessInfo.processInfo.systemUptime
            state.recognizedAt = recognized
            state.beginToRecognition = state.gestureStartedAt.map { recognized - $0 }
            let expectedPID = state.pid
            let expectedWindow = region.window
            let expectedViewport = region.tabBarBounds
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated {
                    guard state.observing, !state.disabled, ProcessInfo.processInfo.systemUptime < state.deadline else { return }
                    @MainActor func fail(_ reason: String, inspectGroups: Bool = false) {
                        state.validationFailure = reason
                        if !state.persistent && state.guardNamedGroups && inspectGroups {
                            if let groups = resolveGroupsWithoutRaising(in: expectedWindow) {
                                state.groupStateAfterValidationFailure = "\(groups.state.names.count) named groups; selected position \(groups.state.selectedIndex + 1) (source: \(groups.source.label))."
                            } else {
                                state.groupStateAfterValidationFailure = "could not verify the named group list and selection."
                            }
                        }
                        if state.persistent {
                            state.actionQueued = false
                            state.recognizer.reset()
                            state.initialInside = false
                        } else { CFRunLoopStop(CFRunLoopGetMain()) }
                    }
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == expectedPID else {
                        fail("Safari foreground process changed"); return
                    }
                    let fresh: SafariGestureRegion
                    switch safariGestureRegion(in: expectedWindow, requireVisibleRows: !state.guardNamedGroups) {
                    case .available(let region):
                        fresh = region
                    case .unavailable(let reason):
                        fail("Safari tab region could not refresh (\(reason))", inspectGroups: true)
                        return
                    }
                    if state.guardNamedGroups {
                        let a = expectedViewport, b = fresh.tabBarBounds
                        guard abs(a.minX - b.minX) <= 2, abs(a.minY - b.minY) <= 2,
                              abs(a.width - b.width) <= 2, abs(a.height - b.height) <= 2 else {
                            fail("tab container viewport moved", inspectGroups: true); return
                        }
                        guard b.contains(point) else { fail("gesture start is outside the tab container", inspectGroups: true); return }
                    } else {
                        guard fresh.bounds.contains(point) else { fail("gesture start is outside the refreshed tab region"); return }
                    }
                    if state.guardNamedGroups {
                        state.guardedStarted = true
                        pressGuardedSafariTabGroupCommand(direction, in: expectedWindow, isSessionActive: {
                            state.observing && !state.disabled && ProcessInfo.processInfo.systemUptime < state.deadline
                        }, completion: { result in
                            guard state.observing, !state.disabled, ProcessInfo.processInfo.systemUptime < state.deadline else { return }
                            if state.persistent {
                                state.actionQueued = false
                                state.recognizer.reset()
                                state.initialInside = false
                                if case .confirmed(let name) = result { state.onConfirmed?(name) }
                            } else {
                                state.guardedResult = result
                                CFRunLoopStop(CFRunLoopGetMain())
                            }
                        })
                        return
                    }
                    makeSafariWindowMain(expectedWindow) { failure in
                        guard state.observing, !state.disabled, ProcessInfo.processInfo.systemUptime < state.deadline else { return }
                        if let failure {
                            state.actionResult = .unavailable(failure)
                        } else {
                            state.actionResult = pressSafariTabGroupMenuCommand(direction, in: expectedWindow)
                        }
                        state.actionReturnedAt = ProcessInfo.processInfo.systemUptime
                        CFRunLoopStop(CFRunLoopGetMain())
                    }
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }
    if normalizedPhase == .ended || normalizedPhase == .cancelled { state.initialInside = false }
}

@MainActor
func runSwipeObserver(arguments: [String], switchOnce: Bool = false, calibrationLabel: String? = nil, guardNamedGroups: Bool = false) -> Int32 {
    let command = guardNamedGroups ? "swipe-guarded" : (switchOnce ? "swipe-once" : "observe")
    let usage = "Usage: safari-probe \(command) [seconds: 1...120]"
    if arguments == ["--help"] || arguments == ["-h"] { print(usage); return 0 }
    let seconds: Double
    if arguments.isEmpty { seconds = 20 }
    else if arguments.count == 1, let value = Double(arguments[0]), value.isFinite, (1...120).contains(value) { seconds = value }
    else { print(usage); return 2 }
    let state = ObserverState()
    state.switchOnce = switchOnce
    state.guardNamedGroups = guardNamedGroups
    state.calibrationLabel = calibrationLabel
    guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue, callback: observerCallback, userInfo: Unmanaged.passUnretained(state).toOpaque()), let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
        print("Could not create passive event tap; check Input Monitoring permission."); return 1
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    let enabled = CGEvent.tapIsEnabled(tap: tap)
    if let label = calibrationLabel {
        print("Waiting up to \(seconds) seconds for one labelled \(label) swipe over a Safari tab row.")
    } else {
        if guardNamedGroups {
            print("Waiting up to \(seconds) seconds for one swipe over a named Tab Group (Sidebar, cache + window title, or the picker).")
        } else {
            print(switchOnce ? "Waiting up to \(seconds) seconds for one swipe. Start in a middle tab group." : "Observing passively for \(seconds) seconds.")
        }
    }
    state.deadline = ProcessInfo.processInfo.systemUptime + seconds
    state.observing = enabled
    if enabled { CFRunLoopRunInMode(.defaultMode, seconds, false) }
    state.observing = false
    CGEvent.tapEnable(tap: tap, enable: false)
    CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
    print("Safari vertical tab region detected: \(state.regionDetected). Gesture starts inside: \(state.startsInside), outside: \(state.startsOutside).")
    print("Starts inside by scroll event location: \(state.eventInside); current pointer in tab container: \(state.pointerInContainer); pointer unavailable: \(state.pointerUnavailable).")
    print("Phased samples: \(state.samples); normalized X positive: \(state.positive), negative: \(state.negative).")
    print("Samples reporting system inversion: \(state.inverted).")
    print("Recognizer mapping (positive X = next): next \(state.next), previous \(state.previous).")
    let sequence = state.directions.map { $0 == .next ? "positive X" : "negative X" }.joined(separator: ", ")
    print("Recognized sequence (first 64): \(sequence.isEmpty ? "none" : sequence).")
    if state.disabled { print("Event tap disabled during observation.") }
    if let label = calibrationLabel {
        guard let rawX = state.calibrationRawX else {
            print("Calibration \(label): no horizontal swipe captured.")
            return 1
        }
        let normalized = state.calibrationNormalizedX
        let sign = normalized > 0 ? "positive" : "negative"
        print("Calibration \(label): normalized signed X \(sign) (sum \(normalized)); AppKit raw X sum \(state.calibrationAppKitX); Quartz axis 2 sum \(state.calibrationCGX).")
        print("Calibration samples: \(state.calibrationSamples); inversion flagged: \(state.calibrationInverted); AppKit raw X on recognition sample: \(rawX); phase: \(state.calibrationPhase).")
        return enabled && !state.disabled ? 0 : 1
    }

    if switchOnce && guardNamedGroups {
        if let failure = state.validationFailure {
            if let groupState = state.groupStateAfterValidationFailure { print("Named group check: \(groupState)") }
            print("Validation failed: \(failure); no action attempted.")
            return 1
        }
        switch state.guardedResult {
        case .confirmed(let name): print("Switched to named group: \(name.debugDescription)."); return 0
        case .boundary: print("Blocked at the named group boundary."); return 0
        case .unavailable(let reason): print("Action unavailable: \(reason)")
        case .unconfirmed(let reason): print("Group change unconfirmed: \(reason)")
        case nil:
            print(state.guardedStarted ? "Observation ended before a result could be confirmed." : "No action attempted before observation ended.")
        }
        return 1
    }
    if switchOnce {
        if let elapsed = state.beginToRecognition {
            print(String(format: "Gesture begin to recognition: %.1f ms.", elapsed * 1000))
        }
        if let recognized = state.recognizedAt, let returned = state.actionReturnedAt {
            print(String(format: "Recognition to AX result: %.1f ms (group change not verified).", (returned - recognized) * 1000))
        }
        if let failure = state.validationFailure {
            if let groupState = state.groupStateAfterValidationFailure { print("Named group check: \(groupState)") }
            print("Validation failed: \(failure); no action attempted.")
            return 1
        }
        switch state.actionResult {
        case .accepted:
            print("AXPress accepted; group change was not verified.")
            return 0
        case .rejected(let error):
            print("AXPress failed with AX error \(error).")
        case .unavailable(let reason):
            print("No action attempted. \(reason)")
        case nil:
            print("No action attempted before observation ended.")
        }
        return 1
    }
    return enabled && !state.disabled ? 0 : 1
}

@MainActor
func runSwipeCalibration(arguments: [String]) -> Int32 {
    let usage = "Usage: safari-probe calibrate left|right [seconds: 1...120]"
    if arguments == ["--help"] || arguments == ["-h"] { print(usage); return 0 }
    guard let label = arguments.first, label == "left" || label == "right", arguments.count <= 2 else {
        print(usage)
        return 2
    }
    return runSwipeObserver(arguments: Array(arguments.dropFirst()), calibrationLabel: label)
}

@MainActor
final class SafariSwipeMonitor {
    private var state: ObserverState?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let onConfirmedGroup: @MainActor (String) -> Void
    private let onTapDisabled: @MainActor () -> Void

    init(onConfirmedGroup: @escaping @MainActor (String) -> Void, onTapDisabled: @escaping @MainActor () -> Void) {
        self.onConfirmedGroup = onConfirmedGroup
        self.onTapDisabled = onTapDisabled
    }
    var isRunning: Bool { state?.observing == true && state?.disabled == false }
    func start() -> Bool {
        if isRunning { return true }
        stop()
        let current = ObserverState()
        current.persistent = true
        current.switchOnce = true
        current.guardNamedGroups = true
        current.deadline = .infinity
        current.onConfirmed = onConfirmedGroup
        current.onDisabled = { [weak self] in
            guard let self else { return }
            self.stop()
            self.onTapDisabled()
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: CGEventMask(1) << CGEventType.scrollWheel.rawValue, callback: observerCallback, userInfo: Unmanaged.passUnretained(current).toOpaque()), let runSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0) else { return false }
        state = current
        current.tap = port
        tap = port
        source = runSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runSource, .commonModes)
        current.observing = true
        CGEvent.tapEnable(tap: port, enable: true)
        guard CGEvent.tapIsEnabled(tap: port) else { stop(); return false }
        return true
    }

    func stop() {
        state?.observing = false
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        state = nil
    }
}
