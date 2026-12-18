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

/// Guarded switch in a specific window.
///
/// Chain of "group order + current group" sources:
/// 1. Sidebar; 2. cached order + window title (both read without raising the window and allow an edge check);
/// 3. the picker menu (if `allowPicker`), only after the window has become main.
/// After the command is pressed, the result is confirmed using its source's strategy
/// (see `groupSwitchReached`); the HUD gets the confirmed group's name for any source.
@MainActor
func pressGuardedSafariTabGroupCommand(
    _ direction: SwipeDirection,
    in window: AXUIElement,
    allowPicker: Bool = true,
    isSessionActive: @escaping @MainActor () -> Bool,
    completion: @escaping @MainActor (GuardedTabGroupAttempt) -> Void
) {
    guard isSessionActive() else {
        completion(.unavailable("Session is no longer active."))
        return
    }
    // AX reads of a background window work: check the edge before raising the window.
    if let resolved = resolveGroupsWithoutRaising(in: window) {
        let target = adjacentGroupIndex(in: direction, currentIndex: resolved.state.selectedIndex,
                                        groupCount: resolved.state.names.count)
        guard target != nil || leavesForUngroupedTabs(direction, from: resolved.state) else {
            completion(.boundary)
            return
        }
        makeSafariWindowMain(window) { failure in
            guard isSessionActive() else { return }
            if let failure {
                completion(.unavailable(failure))
                return
            }
            guard groupStateStillValid(resolved, origin: resolved.state.selectedIndex, in: window) else {
                completion(.unavailable("Named groups changed while raising the window."))
                return
            }
            guard let target else {
                pressAndConfirmUngrouped(in: window, resolved: resolved,
                                         isSessionActive: isSessionActive, completion: completion)
                return
            }
            pressAndConfirm(direction, in: window, resolved: resolved, origin: resolved.state.selectedIndex,
                            target: target, isSessionActive: isSessionActive, completion: completion)
        }
        return
    }
    guard allowPicker else {
        completion(.unavailable("\(describeUnresolvedGroups(in: window)) \(noGroupSourceHint)"))
        return
    }
    // Source 3: the picker menu is read only in the main window.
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
            case .notInNamedGroup(let names):
                // Safari lists the ungrouped tabs right before the first named group:
                // "next" goes to the first group, "previous" is the edge (no wrapping).
                // The reverse step is `leavesForUngroupedTabs`.
                guard direction == .next, !names.isEmpty else {
                    completion(.boundary)
                    return
                }
                let resolved = ResolvedGroups(state: SafariNamedGroupState(names: names, selectedIndex: 0), source: .picker)
                pressAndConfirm(direction, in: window, resolved: resolved, origin: nil, target: 0,
                                isSessionActive: isSessionActive, completion: completion)
            case .read(let state):
                let resolved = ResolvedGroups(state: state, source: .picker)
                guard let target = adjacentGroupIndex(in: direction, currentIndex: state.selectedIndex,
                                                      groupCount: state.names.count) else {
                    if leavesForUngroupedTabs(direction, from: state) {
                        pressAndConfirmUngrouped(in: window, resolved: resolved,
                                                 isSessionActive: isSessionActive, completion: completion)
                    } else {
                        completion(.boundary)
                    }
                    return
                }
                pressAndConfirm(direction, in: window, resolved: resolved, origin: state.selectedIndex,
                                target: target, isSessionActive: isSessionActive, completion: completion)
            }
        }
    }
}

/// HUD label for the ungrouped tabs: Safari's picker names them after the tab count or a tab.
let ungroupedTabsLabel = "Ungrouped Tabs"

/// Safari lists the ungrouped tabs right before the first named group, so "previous"
/// from the first group goes there. Every other step past the edge of the list is blocked.
private func leavesForUngroupedTabs(_ direction: SwipeDirection, from state: SafariNamedGroupState) -> Bool {
    direction == .previous && state.selectedIndex == 0 && !state.names.isEmpty
}

/// Check right before pressing: the state that was read must not differ from the real one.
/// `origin` is the current group, or nil for the ungrouped tabs.
@MainActor
private func groupStateStillValid(_ resolved: ResolvedGroups, origin: Int?, in window: AXUIElement) -> Bool {
    switch resolved.source {
    case .sidebar:
        guard let fresh = namedSafariGroups(in: window) else { return false }
        return fresh.names == resolved.state.names && fresh.selectedIndex == origin
    case .titleCache:
        let match = matchGroup(title: safariWindowTitle(window) ?? "", names: resolved.state.names)
        return match == origin
    case .picker:
        // The menu just gave an authoritative answer; the title, if recognized, must not contradict it.
        guard let match = matchGroup(title: safariWindowTitle(window) ?? "", names: resolved.state.names) else { return true }
        return match == origin
    }
}

/// Confirmation strategy by source.
/// - Sidebar: the order hasn't changed and the target row is selected.
/// - Cache + title and Picker: the window title points to the target group among the source's names.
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
    origin: Int?,
    target: Int,
    isSessionActive: @escaping @MainActor () -> Bool,
    completion: @escaping @MainActor (GuardedTabGroupAttempt) -> Void
) {
    let result = pressSafariTabGroupMenuCommand(direction, in: window, shouldPress: {
        isSessionActive() && groupStateStillValid(resolved, origin: origin, in: window) && isSessionActive()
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

    // Starting from the ungrouped tabs, an unmatched title is the starting point, not a sign of leaving the groups.
    let titleBased = resolved.source != .sidebar && origin != nil

    @MainActor func verify(_ remaining: Int, unmatchedPolls: Int) {
        guard isSessionActive() else { return }
        if groupSwitchReached(resolved, target: target, in: window) {
            completion(.confirmed(resolved.state.names[target]))
            return
        }
        // The title matched no name in two polls in a row: Safari most likely left
        // the group list for the ungrouped tabs (first/last group). Go back with the opposite command.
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
            completion(.unconfirmed(unconfirmedReason(resolved, origin: origin, target: target, in: window)))
        }
    }

    /// Once per gesture, no loop: presses the opposite command in the same window.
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

/// "Previous" from the first named group into the ungrouped tabs. They have no name in the list,
/// so the switch is confirmed when the window title matches no named group in two polls in a row.
@MainActor
private func pressAndConfirmUngrouped(
    in window: AXUIElement,
    resolved: ResolvedGroups,
    isSessionActive: @escaping @MainActor () -> Bool,
    completion: @escaping @MainActor (GuardedTabGroupAttempt) -> Void
) {
    let result = pressSafariTabGroupMenuCommand(.previous, in: window, shouldPress: {
        isSessionActive() && groupStateStillValid(resolved, origin: 0, in: window) && isSessionActive()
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

    @MainActor func verify(_ remaining: Int, unmatchedPolls: Int) {
        guard isSessionActive() else { return }
        let matched = matchGroup(title: safariWindowTitle(window) ?? "", names: resolved.state.names) != nil
        let unmatched = matched ? 0 : unmatchedPolls + 1
        if unmatched >= 2 {
            completion(.confirmed(ungroupedTabsLabel))
        } else if remaining > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(90)) {
                verify(remaining - 1, unmatchedPolls: unmatched)
            }
        } else {
            completion(.unconfirmed("Safari accepted AXPress, but the window title still points to a named group."))
        }
    }
    verify(6, unmatchedPolls: 0)
}

/// Unconfirmed outcome. For title-based sources, a title that matches neither the source
/// nor the target group makes the cache suspect: the order or names have changed.
@MainActor
private func unconfirmedReason(_ resolved: ResolvedGroups, origin: Int?, target: Int, in window: AXUIElement) -> String {
    switch resolved.source {
    case .sidebar:
        return "Safari accepted AXPress, but the expected row never became selected."
    case .titleCache, .picker:
        let outcome = pressOutcome(title: safariWindowTitle(window), names: resolved.state.names,
                                   origin: origin, target: target)
        SafariGroupOrderStore.apply(outcome)
        if outcome == .inconsistent {
            return "Safari accepted AXPress, but the window title matches no expected group; the group order cache was marked stale."
        }
        return "Safari accepted AXPress, but the window title did not change to the target group."
    }
}
