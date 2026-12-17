/// Решение для переключения ширины вертикальной колонки вкладок Safari:
/// широкая колонка сворачивается до минимума (иконки), узкая разворачивается обратно.
public struct TabBarWidthPolicy: Sendable, Equatable {
    /// Колонка уже этого порога считается свёрнутой.
    public var collapsedThreshold: Double
    /// Запрашиваемая ширина при сворачивании; Safari сам ограничит её своим минимумом.
    public var collapsedRequest: Double
    /// Ширина разворачивания, если запомненной нет или она неправдоподобна.
    public var defaultExpandedWidth: Double

    public init(collapsedThreshold: Double = 120, collapsedRequest: Double = 0, defaultExpandedWidth: Double = 240) {
        self.collapsedThreshold = collapsedThreshold
        self.collapsedRequest = collapsedRequest
        self.defaultExpandedWidth = defaultExpandedWidth
    }
}

public enum TabBarToggle: Equatable, Sendable {
    /// Свернуть; `remember` — текущая ширина, которую нужно сохранить для разворачивания.
    case collapse(targetWidth: Double, remember: Double)
    case expand(targetWidth: Double)
}

/// Возвращает nil, если текущая ширина нечисловая или неположительная.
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
    // Запомненная ширина годится, только если она шире порога и оставляет место для страницы.
    let limit = windowWidth.isFinite && windowWidth > 0 ? windowWidth * 0.6 : .infinity
    let candidate = rememberedExpandedWidth.flatMap { width -> Double? in
        width.isFinite && width > policy.collapsedThreshold && width <= limit ? width : nil
    }
    return .expand(targetWidth: candidate ?? min(policy.defaultExpandedWidth, limit))
}

/// Переводит желаемую ширину колонки в значение разделителя (AXValue у AXSplitter),
/// сохраняя наблюдаемое смещение между текущим значением и текущей шириной.
public func splitterValue(forWidth width: Double, currentWidth: Double, currentSplitterValue: Double) -> Double {
    max(0, width + (currentSplitterValue - currentWidth))
}
