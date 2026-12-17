/// Decision for toggling the width of Safari's vertical tab column:
/// a wide column collapses to its minimum (icons), a narrow one expands back.
public struct TabBarWidthPolicy: Sendable, Equatable {
    /// A column narrower than this threshold counts as collapsed.
    public var collapsedThreshold: Double
    /// Width requested when collapsing; Safari clamps it to its own minimum.
    public var collapsedRequest: Double
    /// Width to expand to if none is remembered or the remembered one is implausible.
    public var defaultExpandedWidth: Double

    public init(collapsedThreshold: Double = 120, collapsedRequest: Double = 0, defaultExpandedWidth: Double = 240) {
        self.collapsedThreshold = collapsedThreshold
        self.collapsedRequest = collapsedRequest
        self.defaultExpandedWidth = defaultExpandedWidth
    }
}

public enum TabBarToggle: Equatable, Sendable {
    /// Collapse; `remember` is the current width to save for expanding later.
    case collapse(targetWidth: Double, remember: Double)
    case expand(targetWidth: Double)
}

/// Returns nil if the current width is non-numeric or not positive.
public func tabBarToggle(
    currentWidth: Double,
    rememberedExpandedWidth: Double?,
    windowWidth: Double,
    policy: TabBarWidthPolicy = TabBarWidthPolicy()
) -> TabBarToggle? {
    guard currentWidth.isFinite, currentWidth > 0 else { return nil }
    if currentWidth > policy.collapsedThreshold {
        return .collapse(targetWidth: policy.collapsedRequest, remember: currentWidth)
    }
    // The remembered width is valid only if it's above the threshold and leaves room for the page.
    let limit = windowWidth.isFinite && windowWidth > 0 ? windowWidth * 0.6 : .infinity
    let candidate = rememberedExpandedWidth.flatMap { width -> Double? in
        width.isFinite && width > policy.collapsedThreshold && width <= limit ? width : nil
    }
    return .expand(targetWidth: candidate ?? min(policy.defaultExpandedWidth, limit))
}

/// Converts the desired column width into a divider value (AXValue of AXSplitter),
/// keeping the observed offset between the current value and the current width.
public func splitterValue(forWidth width: Double, currentWidth: Double, currentSplitterValue: Double) -> Double {
    max(0, width + (currentSplitterValue - currentWidth))
}
