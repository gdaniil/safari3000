import ApplicationServices
import Foundation
import GestureCore

enum GuardedTabGroupAttempt {
    case boundary
    case unavailable(String)
    case unconfirmed(String)
    case confirmed(String)
}

private let noGroupSourceHint = "Select a named group, open Safari's native Sidebar once, or enable reading the Tab Group picker."

/// Защищённое переключение в конкретном окне.
///
/// Цепочка источников «порядок групп + текущая группа»:
/// 1. Sidebar; 2. кэш порядка + заголовок окна (оба читаются без подъёма окна и дают проверку границы);
/// 3. меню селектора (если `allowPicker`), только после того как окно стало главным.
/// После нажатия команды результат подтверждается стратегией своего источника
/// (см. `groupSwitchReached`); HUD получает имя подтверждённой группы при любом источнике.
@MainActor
func pressGuardedSafariTabGroupCommand(
    _ direction: SwipeDirection,
    in window: AXUIElement,
    allowPicker: Bool = SafariSpacesSettings.readPickerWhenSidebarClosed,
    isSessionActive: @escaping @MainActor () -> Bool,
    completion: @escaping @MainActor (GuardedTabGroupAttempt) -> Void
) {
    guard isSessionActive() else {
        completion(.unavailable("Session is no longer active."))
        return
    }
    // Чтение AX фонового окна работает: границу проверяем до подъёма окна.
    if let resolved = resolveGroupsWithoutRaising(in: window) {
        guard let target = adjacentGroupIndex(in: direction, currentIndex: resolved.state.selectedIndex,
                                              groupCount: resolved.state.names.count) else {
            completion(.boundary)
            return
        }
        makeSafariWindowMain(window) { failure in
            guard isSessionActive() else { return }
            if let failure {
                completion(.unavailable(failure))
                return
            }
            guard groupStateStillValid(resolved, in: window) else {
                completion(.unavailable("Named groups changed while raising the window."))
                return
            }
            pressAndConfirm(direction, in: window, resolved: resolved, target: target,
                            isSessionActive: isSessionActive, completion: completion)
        }
        return
    }
    guard allowPicker else {
        completion(.unavailable("\(describeUnresolvedGroups(in: window)) \(noGroupSourceHint)"))
        return
    }
    // Источник 3: меню селектора читается только в главном окне.
    makeSafariWindowMain(window) { failure in
        guard isSessionActive() else { return }
        if let failure {
            completion(.unavailable(failure))
            return
        }
        readGroupsFromPicker(in: window, isSessionActive: isSessionActive) { outcome in
            guard isSessionActive() else { return }
            switch outcome {
            case .unavailable(let reason):
                completion(.unavailable(reason))
            case .notInNamedGroup:
                completion(.unavailable("The current tabs are not in a named group; switching from them is not supported."))
            case .read(let state):
                let resolved = ResolvedGroups(state: state, source: .picker)
                guard let target = adjacentGroupIndex(in: direction, currentIndex: state.selectedIndex,
                                                      groupCount: state.names.count) else {
                    completion(.boundary)
                    return
                }
                pressAndConfirm(direction, in: window, resolved: resolved, target: target,
                                isSessionActive: isSessionActive, completion: completion)
            }
        }
    }
}

/// Проверка непосредственно перед нажатием: прочитанное состояние не должно разойтись с реальным.
@MainActor
private func groupStateStillValid(_ resolved: ResolvedGroups, in window: AXUIElement) -> Bool {
    switch resolved.source {
    case .sidebar:
        guard let fresh = namedSafariGroups(in: window) else { return false }
        return fresh.names == resolved.state.names && fresh.selectedIndex == resolved.state.selectedIndex
    case .titleCache:
        let match = matchGroup(title: safariWindowTitle(window) ?? "", names: resolved.state.names)
        return match == resolved.state.selectedIndex
    case .picker:
        // Меню только что дало авторитетный ответ; заголовок, если он опознаётся, не должен ему противоречить.
        guard let match = matchGroup(title: safariWindowTitle(window) ?? "", names: resolved.state.names) else { return true }
        return match == resolved.state.selectedIndex
    }
}

/// Стратегия подтверждения по источнику.
/// - Sidebar: порядок не изменился, выбрана целевая строка.
/// - Кэш + заголовок и Picker: заголовок окна указывает на целевую группу среди имён источника.
@MainActor
private func groupSwitchReached(_ resolved: ResolvedGroups, target: Int, in window: AXUIElement) -> Bool {
    switch resolved.source {
    case .sidebar:
        guard let after = namedSafariGroups(in: window) else { return false }
        return after.names == resolved.state.names && after.selectedIndex == target
    case .titleCache, .picker:
        return matchGroup(title: safariWindowTitle(window) ?? "", names: resolved.state.names) == target
    }
}

@MainActor
private func pressAndConfirm(
    _ direction: SwipeDirection,
    in window: AXUIElement,
    resolved: ResolvedGroups,
    target: Int,
    isSessionActive: @escaping @MainActor () -> Bool,
    completion: @escaping @MainActor (GuardedTabGroupAttempt) -> Void
) {
    let result = pressSafariTabGroupMenuCommand(direction, in: window, shouldPress: {
        isSessionActive() && groupStateStillValid(resolved, in: window) && isSessionActive()
    })
    switch result {
    case .unavailable(let reason):
        completion(.unavailable(reason))
        return
    case .rejected(let error):
        completion(.unconfirmed("AXPress returned error \(error)."))
        return
    case .accepted:
        break
    }

    let titleBased = resolved.source != .sidebar

    @MainActor func verify(_ remaining: Int, unmatchedPolls: Int) {
        guard isSessionActive() else { return }
        if groupSwitchReached(resolved, target: target, in: window) {
            completion(.confirmed(resolved.state.names[target]))
            return
        }
        // Заголовок не совпал ни с одним именем два опроса подряд: Safari, скорее всего, вышел
        // из списка групп в обычные вкладки (первая/последняя группа). Возвращаем обратной командой.
        var unmatched = 0
        if titleBased, matchGroup(title: safariWindowTitle(window) ?? "", names: resolved.state.names) == nil {
            unmatched = unmatchedPolls + 1
            if unmatched >= 2 {
                returnFromUngroupedTabs()
                return
            }
        }
        if remaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(90)) {
                verify(remaining - 1, unmatchedPolls: unmatched)
            }
        } else {
            completion(.unconfirmed(unconfirmedReason(resolved, target: target, in: window)))
        }
    }

    /// Один раз за жест, без цикла: нажимает противоположную команду в том же окне.
    @MainActor func returnFromUngroupedTabs() {
        SafariGroupOrderStore.markStale()
        let opposite: SwipeDirection = direction == .next ? .previous : .next
        let back = pressSafariTabGroupMenuCommand(opposite, in: window, shouldPress: { isSessionActive() })
        switch back {
        case .accepted:
            completion(.boundary)
        case .unavailable(let reason):
            completion(.unconfirmed("Safari left the named groups and the return command was unavailable: \(reason)"))
        case .rejected(let error):
            completion(.unconfirmed("Safari left the named groups and the return AXPress failed with error \(error)."))
        }
    }

    verify(6, unmatchedPolls: 0)
}

/// Итог без подтверждения. Для источников по заголовку заголовок, не совпавший ни с исходной,
/// ни с целевой группой, делает кэш подозрительным: порядок или имена изменились.
@MainActor
private func unconfirmedReason(_ resolved: ResolvedGroups, target: Int, in window: AXUIElement) -> String {
    switch resolved.source {
    case .sidebar:
        return "Safari accepted AXPress, but the expected row never became selected."
    case .titleCache, .picker:
        let outcome = pressOutcome(title: safariWindowTitle(window), names: resolved.state.names,
                                   origin: resolved.state.selectedIndex, target: target)
        SafariGroupOrderStore.apply(outcome)
        if outcome == .inconsistent {
            return "Safari accepted AXPress, but the window title matches no expected group; the group order cache was marked stale."
        }
        return "Safari accepted AXPress, but the window title did not change to the target group."
    }
}
