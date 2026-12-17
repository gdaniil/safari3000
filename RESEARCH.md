# safari3000 research notes

## Local environment

- macOS 27.3, build 26C62.
- Safari 27.3, per the installed app's `CFBundleShortVersionString`.
- Xcode 27.3, Swift 6.4.4, arm64.
- During the first check from the Codex process, Safari wasn't running. `AXIsProcessTrusted()` and `CGPreflightListenEventAccess()` returned `false` for the checking process. Permissions depend on which process launches the tool.

## What was checked

- `swift build` and the four recognizer tests in `swift test` passed in the project directory.
- `safari-probe ax` exited with a message that Accessibility permission is missing.
- `safari-probe scroll 1` failed to create a passive event tap. No events from a physical trackpad have been received yet.

On macOS 27.3, AX access to Safari for this tool is set up under **System & App Protection Override**. The trust check uses a per-app permission for `com.apple.Safari`. From Terminal in the user session, access to Safari's tree is confirmed. [Permission changes in macOS 27.3](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)

## First snapshot from the user's Terminal

- Safari returned the menu items `Go To Previous Tab Group` and `Go To Next Tab Group`. Both expose the `AXPress` action and key codes 126 and 125 respectively. This snapshot shows no shortcut modifiers.
- In the first snapshot both items had `AXEnabled=false`. In the second, taken with `--inspect-front` while Safari was active, both showed `AXEnabled=true` and the mask `AXMenuItemCmdModifiers=1`. Then `--step next` returned `AXPress=0`, and the user confirmed that the group in Safari actually changed. `--step previous` hasn't been tested yet.

## Vertical tabs in the active Safari window

- Under `AXSplitGroup` there is an `AXOpaqueProviderGroup` with `AXIdentifier` `TabBar?isSeparate=false`. Its child `AXRadioButton` elements with identifier `TabBarTab?…` are laid out vertically. The container's horizontal bounds match the tab list in this window.
- The container itself spans the window's height and overlaps `AXToolbar`. When determining the swipe region, the toolbar has to be excluded, and the visible area needs checking after scrolling, resizing and switching to other sidebar modes.
- `AXToolbar` contains an `AXMenuButton` with `AXIdentifier` `TabGroupPickerButton?TabGroup=`. During a confirmed switch, all of the button's fields stayed the same. The title, value and `TabGroup` suffix are empty, and the description stayed `Tab Group picker`. The name needs another source in Safari's UI. When the picker menu was opened by hand, AX showed the names in menu order and one `AXMenuItemMarkChar=✓` on the ungrouped tabs item `16 Tabs`. `AXSelected` was false on every row. With the menu closed, the check found no unambiguous AX menu through the picker itself. The installed Safari's AppleScript dictionary also has no Tab Group type and no active group property. An automatic HUD still needs a confirmed name source.

## Passive swipe region check

The `observe` command checks a conservative region based on the current window: the intersection of the container and the window, limited to the vertical range of the available rows, with the toolbar excluded. Unrecognized UI is skipped. This region limit needs testing on a trackpad, including empty space in the tab list, bookmarks mode and window resizing. `observe` only counts gestures. The experimental `swipe-once` tests one switch through AXPress after a recognized gesture. During the test, pick a named group with neighbors, since the command's behavior at the ends of the list isn't confirmed yet.

The first manual run found the region and got 364 phase samples. The old check, based on scroll event coordinates, classified 0 starts inside and 10 outside the region. Nothing was recognized. The next build records the pointer position at the gesture's begin phase and counts hits separately by event coordinates and by the whole container frame. This separates a coordinate source problem from a region that's too narrow. In the second manual run both sources gave the same result: two starts over the tabs and one outside. Two horizontal gestures with opposite signs were recognized, and the gesture over the web page was skipped. The sign sequence was `positive X, negative X`. This report didn't label the finger direction for each event. A run with natural scrolling turned off is still needed.

In the first `swipe-once` run, one start inside the region was recorded, 15 phase samples with negative X and one `previous` recognition. The menu command was accepted (`AXPress accepted`). The user confirmed swiping right to left and seeing the previous group, higher in the list. Based on this early run, negative X was temporarily mapped to next. Later separate labeled runs gave the opposite mapping. In the next run with the same physical direction, positive X was recorded in all 12 phase samples, and the recognizer chose `previous`. In a separate calibration, right to left summed to +52 normalized X and left to right to −62. The raw AppKit and Quartz sums matched in both runs, and the inversion flag was set in every sample. For the new pilot, positive X is set as next and negative X as previous. Repeatability still needs confirming, and natural scrolling turned off still needs testing. In the last measurement, 31.0 ms passed from gesture start to recognition and 21.2 ms from recognition to the AX response. This is the time to the API result, not to a confirmed group change.

## Manual check of named group edges and Safari's sidebar

- Both edge named groups were tested in Safari. On the first, `Go To Previous Tab Group` stayed available, and on the last, `Go To Next Tab Group` was available. Both commands moved the window to the profile's ungrouped tabs. `AXEnabled` alone doesn't protect the edge of the named list.
- The window title showed the named group as a prefix. On the ungrouped tabs it shows the profile name, so the title alone isn't enough to tell these cases apart.
- Safari's sidebar, opened with a separate `SidebarButton`, is different from the vertical tab list `TabBar`. In the open sidebar, under `AXScrollArea`, there is an `AXOutline` with `AXIdentifier=LibraryView`. The named groups are rows after the expanded profile section and before a separate iCloud Tabs section. The current named row is marked `selected`. The ungrouped tabs are on a separate row outside the named groups section.
- After the manual check, the original group and sidebar view were restored. The new `--inspect-sidebar` checks whether the section's links to its child rows and the active group selection are reachable from the tool's process through public AX.

In the user's Terminal, `--inspect-sidebar` confirmed `AXSelectedRows count=1`, five child rows in the expanded section and exactly one `AXSelected=true` among them. The rows have no `AXValue` attribute. The new `swipe-guarded` checks the name and order from targeted AX metadata of the rows and their children. It uses the native menu command only when a named neighbor is known, then checks the expected selected row. A live repeat run confirmed the chain: a physical swipe gave `next`, Safari selected the next row, and the tool printed its actual name.

The first live `swipe-guarded` run confirmed recognizing `next` but didn't send AXPress because of the region recheck. This log didn't isolate the exact cause. Now the start still checks for a hit in the visible list, and right before the action it checks the current window, the size and position of the native tab container, and that the starting point falls inside that container. Rows shifting during live scrolling don't affect this second check. On failure, the prototype shows a specific reason.

## Background app

The continuous mode now lives in the app: one switch in progress at a time, state read from Safari before the action and confirmed after it. If the group is unknown or Safari's sidebar is closed, the action is skipped. The HUD is shown only for a confirmed name. The observer listens to events passively. Still to test on a trackpad: continuous switching, both edges, no focus loss and the HUD in full screen, plus sleep, wake and granting permissions again for the app's signature.

## What needs testing in Safari

1. Compare the AX structure of the active window with vertical tabs, a hidden sidebar, bookmarks and the reading list. Find a stable marker for the list and make sure its bounds match the visible scrollable area. The AX tool prints candidates; they need to be checked by hand.
2. Find the group navigation commands and compare their actual behavior with the group order in the sidebar. Check both edges, ungrouped tabs, focus in the web page and in the address bar. Then test calling `AXPress` on a confirmed command, or selecting a group directly through AX. The prototype can test one explicit `AXPress` on a found and available command with `--step`. The forward command is confirmed. The full list order, edge behavior and focus in different window elements still need testing.
3. Find which element lets the tool read the active group in the same window and tell it apart from the profile. The check must also work after a manual switch. If AX only gives a label, test ambiguous labels and window changes.
4. Record a scroll trace from a physical trackpad. Compare phases, deltas and momentum for horizontal, vertical and diagonal movement. Check the direction with Natural Scrolling both on and off. The public scroll stream has no confirmed marker for the exact number of fingers or a unique device type.
5. Check in real Safari that a recognized swipe doesn't navigate page history. The prototype observes events passively. Active intervention should only be explored if a reproducible conflict appears.

Switching, list identification and reading the active group count as verified after a reproducible demonstration in local Safari. A cache of the list position makes sense once a reliable recognition method is found.

## Working with Show Sidebar closed

The user confirmed that the local `.app` started responding to swipes after Safari control and Input Monitoring were granted. The full test matrix for the HUD, focus and edges hasn't been completed yet.

In Safari 27, the vertical tab strip can stay visible after the separate **Show Sidebar** is closed. The prototype already recognized swipes there and triggered the native switch. Full support for a closed sidebar needs the current named group's identity and the current group order from Safari. The open picker exposes the order and the checkmark; the closed one didn't expose its menu through the tested AX path. The window title may contain the group name or the profile name, and the native commands at the edges go to the ungrouped tabs. None of these signals is enough on its own. The next technical step is to look for an AX source of the order that's available with the sidebar closed. Any cache experiment needs testing for renames, deletions and reordering from another window and through sync before the edges rely on it.

### Implementation without the sidebar (needs testing in live Safari)

A chain of sources was added: the sidebar, a cached order with the window title, and the picker menu (see the README). Not yet tested live: the window title format for a named group and for ungrouped tabs, how `AXPress` behaves on the picker button (whether the call returns while the menu is open), menu availability through `AXShownMenuUIElement`, whether the menu accepts `AXCancel`, and the menu's items (the ungrouped tabs entry, the "New …" commands). The item filtering heuristic and the cache rules are described in `Sources/GestureCore/GroupIdentity.swift` and covered by unit tests on synthetic data.
