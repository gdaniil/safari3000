import Foundation

/// One focused window. Only a successful hover expansion grants permission to restore.
public struct TabHoverIntent {
    public enum Action: Equatable {
        case expand
        case restore(Double)
    }

    private var since: TimeInterval?
    private var suppressed: Bool
    private var expansion: (original: Double, expanded: Double)?

    public init(waitForExit: Bool = false) {
        suppressed = waitForExit
    }

    public var ownsExpansion: Bool { expansion != nil }

    public mutating func didExpand(from original: Double, to expanded: Double) {
        expansion = (original, expanded)
        since = nil
    }

    public func restoreWidth(current: Double) -> Double? {
        guard let expansion, abs(current - expansion.expanded) <= 1 else { return nil }
        return expansion.original
    }

    public mutating func update(at time: TimeInterval, inside: Bool, width: Double,
                                mouseDown: Bool) -> Action? {
        if ownsExpansion && restoreWidth(current: width) == nil {
            self = TabHoverIntent(waitForExit: inside)
        }
        if !inside { suppressed = false }
        let shouldAct = ownsExpansion ? !inside :
            inside && !suppressed && width > 0 && width <= TabBarWidthPolicy().collapsedThreshold
        guard shouldAct, !mouseDown else { since = nil; return nil }
        let start = since ?? time
        since = start
        guard time >= start + 0.100 else { return nil }
        since = nil
        if let expansion { return .restore(expansion.original) }
        suppressed = true
        return .expand
    }
}
