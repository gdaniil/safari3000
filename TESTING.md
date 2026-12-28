# Testing

Local environment: macOS and Safari 27.3. `swift build` succeeded and `swift test` passed 4 tests. From the Codex process, AX access and a passive scroll stream could not be obtained. From the user's Terminal, AX access to Safari is confirmed. With the window active, both group navigation commands are available. `--step next` returned `AXPress=0`, and the user visually confirmed that the group changed. The group picker button's metadata did not change. Physical scenarios still need to be tested.

## Phase 0. Build and diagnostics

From the project root:

```sh
swift build
swift test
.build/debug/safari-probe ax --inspect-front
```

The build and tests should finish without errors. For AX, open Safari with the vertical tab list visible and activate it within five seconds of starting the command. If the tool reports missing access, grant the terminal access to Safari only, as described in [README.md](README.md). Save the output and match roles, labels and frames against the visible window; don't take the presence of an element as proof that switching works. Repeat with the sidebar closed and with bookmarks open. To check a specific point, run `.build/debug/safari-probe ax --hit-test` and move the pointer over the tab list within three seconds. Repeat over the page, the toolbar and bookmarks. Don't share the output without checking it for personal data.

## Phase 0. Physical trackpad and Safari

1. Open Safari with at least two tab groups and the vertical tab list; note the group order and the natural scrolling setting. Make sure the diagnostic terminal has the required macOS permissions.
2. Run `.build/debug/safari-probe scroll 15`, go back to Safari, and within 15 seconds swipe horizontally with two fingers in both directions over the tab list, then vertically; repeat over the page. Note the pointer position, the physical direction and the event fields, including phases and momentum. Don't include page contents in the report.
3. Switch groups by hand in both directions with Safari's own commands. If `--inspect-front` confirms that navigation in the chosen direction is available, separately test `.build/debug/safari-probe ax --step next` or `--step previous`, activating the target Safari window within five seconds. Compare picker snapshots and note which group Safari actually showed after the command. An AX success code confirms the action was accepted; a visible group change confirms the switch. Check tab list focus and the list's edges. Repeat the AX snapshot before and after; note whether the active group name and the tab list frame can be determined reliably. Explore the available actions and commands without assuming they exist.
4. Move and resize the window and the tab list, hide the tab list, open bookmarks and observe again. Note separately whether the tab list can be told apart from page elements. Public scroll events alone don't prove the exact number of fingers or the device type.

For each step, record the actual output: success, failure or unable to test. Gesture switching, region limits and name detection count as confirmed only after a separate observation; a single AX dump or event stream doesn't prove it.

## Passive recognizer check

Run `.build/debug/safari-probe observe 20`, switch to Safari and give the tool a second to update its geometry. Over a visible tab row, swipe once left, once right and once vertically. Then swipe horizontally once over the web page. With the current recognition order, expect two recognitions with opposite signs, both over the tabs. Repeat with the tab list closed or with bookmarks open, expecting zero recognitions. Separately check how Safari handles vertical scrolling and navigation during this series. Don't change more than one setting per run.

Match the finger direction against `Recognized sequence`. The Natural Scrolling inversion correction uses `NSEvent.isDirectionInvertedFromDevice`. The physical mapping needs to be confirmed on a device. [Apple documentation](https://developer.apple.com/documentation/appkit/nsevent/isdirectioninvertedfromdevice)

## Direction calibration

Run `.build/debug/safari-probe calibrate left 20`, go back to Safari, put the pointer on a visible tab row and swipe right to left once. For the other direction, start a separate `calibrate right 20` run and swipe left to right. This mode measures the deltas of one labeled gesture and doesn't switch groups.

## One switch per gesture

In Safari, pick a named group with neighbors on both sides. Run `.build/debug/safari-probe swipe-once 20`, go back to Safari and swipe left once over a tab row. Expect one `next` command attempt. Check which group Safari shows. For `previous`, start a separate run and swipe right. Repeat over the page to check for no result. The build passes the original scroll events through and ends this mode after one attempt or a timeout. An `AXPress` acknowledgement alone doesn't confirm the switch.

## Group name and order

Run `.build/debug/safari-probe ax --inspect-picker`. Within six seconds, switch to Safari and open the group picker menu next to the sidebar button by hand. The command checks whether the open menu is reachable through AX and whether it shows the selected item and the actual group order. Names appear only in local output. Then select a named group and run `.build/debug/safari-probe ax --inspect-picker-closed`. Go back to Safari within five seconds and leave the picker closed. Compare menu availability and marks with the open state.

## Phases 1–3. Acceptance plan

- Phase 1: unit tests for gesture states, direction, diagonals, momentum, edges and repeat triggers; physically test one switch per gesture, vertical scrolling, the page area and Safari navigation, both directions and both natural scrolling settings.
- Phase 2: confirm the actual group name, the HUD position near the cursor and within display bounds, no mouse capture or focus loss, a 1.5 s display time and a single updating HUD during fast switches; test light and dark appearance, Reduce Motion and Reduce Transparency, multiple displays and full screen.
- Phase 3: test restarting Safari and the app, sleep and wake, revoked permissions, resizing and closing the tab list, multiple windows and profiles, creating, renaming, deleting and reordering groups, fast and diagonal gestures, momentum, edge groups and pages with horizontal scrolling.

Measure the latency from reaching the gesture threshold to a confirmed group change; record the number of attempts, the median, p95 and maximum, the conditions and errors. The goal is under 200 ms where achievable; separately test 100 consecutive switches with no wrong result, menu flicker and idle CPU use. These are goals, not results. Keep integration measurements on real Safari and a real trackpad apart from the automated tests.

Apple notes that macOS 27.3 fixes an issue with how allowed apps interact with Safari and WebKit ([release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes)). A [developer forum thread](https://developer.apple.com/forums/thread/860570) describes adding an app by hand when the system prompt doesn't appear. This doesn't confirm that the permission works on a given Mac.

### Calibration and edges

In a labeled physical recording, a left swipe gave a positive value of +52 and a right swipe a negative −62. Required behavior: left goes to the next group (down), right to the previous group (up). The closed group picker didn't expose a menu to inspect.

A manual check in Safari showed that going previous from the first named group, or next from the last, leads to the ungrouped tabs. To stop at the edges, the app needs to check the order and the current position in the named list before sending the command.

### Safari's sidebar

Open Safari's sidebar with the **Show Sidebar** button next to the group picker. The list of current tabs and the list of groups can be shown at the same time. Select a named group and run `.build/debug/safari-probe ax --inspect-sidebar`. Go back to Safari within five seconds with the sidebar open. Check whether the named group rows can be told apart from the ungrouped tabs row and the other sections, and whether the selected row matches the visible group.

### Switch with edge and result checks

Leave **Show Sidebar** open with the named groups section expanded. Select a group in the middle of the list. Run `.build/debug/safari-probe swipe-guarded 20` and swipe right to left over a tab row. Expect `Switched to named group` with the next group's name. Repeat once on the last group, in the same direction. Expect `Blocked at the named group boundary` and the same group still visible in Safari. For the other edge, repeat on the first group with a left to right swipe. This mode makes at most one attempt and checks the selected row after the command.

### Menu bar app check

1. Run `./script/build_and_run.sh --verify`. Make sure nothing appears in the menu bar, then open the app again to show Settings and check its state. Grant the app its permissions as described in the README.
2. Open both Safari areas: vertical tabs and **Show Sidebar** with the groups section expanded. From a middle group, swipe in both directions. Check two consecutive switches without a restart, the name in the HUD, no keyboard focus loss and a display time of about 1.5 seconds.
3. Open two or more Safari windows with vertical tabs and the sidebar open. A swipe over the tab list of an inactive window should bring that window to the front and switch its group; repeat for each window and check that the other window didn't change.
4. Test the first and last named groups separately. A swipe toward a missing neighbor leaves the group as is. A vertical swipe and a horizontal swipe over the web page keep Safari's normal behavior. Test the closed sidebar separately; see "Closed sidebar".
5. Choose **Pause** and check that there is no switch and no HUD. After **Resume**, repeat the positive check. Finish with **Quit safari3000**.

A single CLI run doesn't replace this check of the continuous mode and the HUD.

### Closed sidebar

Setup: at least four named groups, vertical tabs visible, **Show Sidebar** closed. For a clean run, delete the cache with `defaults delete com.gdaniil.safari3000 namedGroupOrder` and restart the app. Before each scenario, it helps to run `.build/debug/safari-probe ax --inspect-group-state` (and with `--allow-picker`) to see which source will be used.

1. **Warm cache.** Open the sidebar in a window once, select a group and close the sidebar. Select a group in the middle of the list and swipe right to left, then left to right. Expect: the picker menu doesn't flash, the group changes in the right direction, the HUD shows the name. `--inspect-group-state` reports `cache + window title`.
2. **Empty cache (picker menu fallback).** Close the sidebar, delete the cache and restart the app. From a middle group, swipe. Expect: the picker menu briefly appears and closes (check that it doesn't stay open and focus isn't lost), the group changes, the HUD shows the name. The next swipe works without the menu. From the profile's ungrouped tabs, a swipe also does nothing.
3. **Both edges.** On the last named group, swipe right to left; on the first, left to right. Expect: the group doesn't change, Safari doesn't go to the ungrouped tabs, no HUD is shown. Repeat with a warm cache and with an empty cache (in the latter case the first swipe reads the menu).
4. **Out-of-date order.** With the sidebar closed, rename a group, and separately reorder the groups, then swipe. Expect: a rename leads to reading the menu; a reorder is either confirmed by the title or gives an unconfirmed result and a cache reset, after which the next swipe reads the menu.
5. **Multiple windows.** Repeat steps 1–3 in an inactive Safari window: the window comes to the front, and only it switches.

### Collapsing the tab column

Setup: **View → Tab Layout → Vertical**, tab column expanded.

1. **Diagnostics.** Run `.build/debug/safari-probe ax --inspect-splitter` and activate Safari. Note the `TabBar` width, whether there is an `AXSplitter`, its `value` and `settable`, and `Mouse event posting allowed`. Repeat with the column collapsed to icons by hand.
2. **One toggle from the CLI.** Run `.build/debug/safari-probe ax --toggle-tab-bar` twice. Expect: first the column collapses to icons, then it returns to its previous width. The output reports the new width.
3. **App.** In Safari, press ⌃⌥⌘T twice. Expect the same, with the cursor staying in place. ⌃⌥⌘T isn't captured in other apps. In Settings → Shortcuts → Panels, verify that the shortcut field is always visible with no enable switch. Change the shortcut, relaunch and test the new combination in Safari, then reset it. Repeat after upgrading from 0.9.0 with the shortcut disabled and verify that the saved combination works.
4. **Swipes on a collapsed column.** With the column collapsed, test switching groups by swiping over the icons.
5. **Failure.** In the Separate or Compact layout, press ⌃⌥⌘T. Expect: the system alert sound, "vertical TabBar not found" as the reason in the app's menu, and no change to the window.

## DMG check

For a `safari3000-VERSION.dmg` built by `./script/package_release.sh` or the **Release** workflow:

1. **Integrity.** Run `shasum -a 256 -c SHA256SUMS` next to the DMG and `hdiutil verify safari3000-VERSION.dmg`. Both should finish without errors.
2. **Mounting.** `hdiutil attach safari3000-VERSION.dmg` or double-click. The volume is named **safari3000** and contains `safari3000.app` and an **Applications** shortcut pointing to `/Applications`.
3. **App signature.** Run `codesign --verify --deep --strict --verbose=2 "/Volumes/safari3000/safari3000.app"` and `lipo -archs` on the binary in `Contents/MacOS`: expect `x86_64 arm64`. The version in `Info.plist` matches `VERSION`.
4. **Gatekeeper for a notarized build.** `spctl -a -vvv -t install safari3000-VERSION.dmg` reports `accepted` and `source=Notarized Developer ID`. Also run `xcrun stapler validate safari3000-VERSION.dmg`. An internal ad hoc build is expected to be rejected: check that **Open Anyway** in **System Settings → Privacy & Security**, or the `xattr` command from the README, lets it launch.
5. **Drag-and-drop install.** On a clean user account or a clean Mac, download the DMG with a browser (so it gets the quarantine attribute), drag the app onto **Applications**, eject the image and launch it from `/Applications`. For a notarized build, the only warning is the standard "downloaded from the internet" one.
6. **First launch.** No menu bar icon appears, the app runs from `/Applications`, and opening it again shows Settings.
7. **Permissions.** Grant permissions to `/Applications/safari3000.app` as described in [README.md](README.md) and test one switch by swiping. For an ad hoc build, repeat after an update and make sure the permissions have to be granted again.
8. **Update and uninstall.** Quit the app, replace it with the new version from the DMG and launch it. Then quit it and move it to the Bin.

## In-app updates

Run `CODESIGN_IDENTITY=- ./script/build_and_run.sh --build-only` and then `Tests/UpdateSmoke/run.sh` in a logged-in macOS session. The smoke test compiles the production update driver with an isolated delegate. It creates a temporary signing key, serves a signed feed and DMG over loopback, and checks that the new app actually launches after installation. No production key or Safari access is needed.

For a real release, install the first updater-enabled build in Applications. Check that the Updates switch persists across restarts. With a newer release available, check the notes, choose Later, check again, cancel a download, then retry and choose Restart and Update. Confirm the new version in Settings and try another check. Verify Safari permissions and a swipe after the restart. With notifications allowed, check that selecting the background reminder opens Settings.

### Release signing

On a Mac with the pinned private key, run the following tests after building the app. Each run uses isolated test bundles and a temporary Sparkle key.

```bash
CODESIGN_IDENTITY=release FROM_ADHOC=1 Tests/UpdateSmoke/run.sh
CODESIGN_IDENTITY=release Tests/UpdateSmoke/run.sh
```

The first run tests migration from ad hoc signing. The second tests a subsequent update with the same certificate. Neither test requests Input Monitoring or verifies privacy permission retention. To verify that separately, grant the first consistently signed build access, update it in place with a second build, and check Safari Control, Input Monitoring, swipes and the tab bar shortcut.


## Safari shortcuts

1. Open General and Shortcuts. Check the defaults against the README and any existing custom tab bar binding. Verify that Esc cancels recording and switching panes stops it.
2. Assign a custom key to Sidebar. Try the same key on Next Tab. Expect a conflict and unchanged assignments. Relaunch and verify persistence.
3. In Safari, verify that both the custom binding and ⇧⌘L toggle the sidebar. Test both directions for groups and tabs with custom bindings. Check that the focused window changes even when the pointer is over a different window.
4. Assign Copy Page Link and verify the full URL including query and fragment. Clear the binding. Reset each other action and verify the native keys still work and the custom keys are released outside Safari.

## AirPlay Video

Needs an AirPlay receiver, **Allow JavaScript from Apple Events** in Safari and Automation permission for safari3000. Start each video before pressing ⌃⌥⌘A.

- A page with a plain MP4 or HLS video: the device list or the AirPlay button appears; the chosen device plays the video. Note whether the list opens without a click.
- A custom player with no AirPlay button: same result.
- An MSE-only player: the warning about the stream appears.
- A player embedded from another site: it opens in a new tab.
- A page with no video: a message and the alert sound.
- With the Safari setting off, then with Automation denied: each shows its own instructions.

Automated checks cover reply parsing only. Nothing here has been run against a real AirPlay receiver yet.
