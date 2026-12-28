# safari3000

**Swipe between Safari tab groups.** safari3000 is a small background app for macOS. Swipe horizontally with two fingers over Safari's vertical tab list to move to the next or previous tab group.

- **Swipe right to left** to open the next tab group.
- **Swipe left to right** to open the previous tab group.
- Stops at the first and last named group, so a swipe never drops you into the profile's ungrouped tabs.
- Works in any Safari window. The window under the pointer when the swipe starts is the one that switches.
- Works with the **Show Sidebar** panel closed. You don't need to keep the sidebar open.
- Shows the name of the new group next to the cursor once Safari confirms the switch.
- Collapses the vertical tab column to icons and expands it again with a keyboard shortcut (**⌃⌥⌘T** by default).
- Sends the video on the current page to AirPlay (**⌃⌥⌘A** by default), even when the site's player has no AirPlay button.

## Requirements

- macOS 14 or later. Tested on macOS 27.3 with Safari 27.3.
- Safari with **vertical tabs** and at least two named tab groups.
- A trackpad.

## Install

1. Download `safari3000-VERSION.dmg` from the [Releases](https://github.com/gdaniil/safari3000/releases) page. To check the download, put `SHA256SUMS` from the same release next to it and run `shasum -a 256 -c SHA256SUMS`.
2. Double-click the DMG. The window shows **safari3000.app** and an **Applications** shortcut.
3. Drag **safari3000.app** onto **Applications**.
4. Eject the disk image and delete the DMG.
5. Open **safari3000** from `/Applications`. It runs in the background, with no Dock icon and nothing in the menu bar. Open it again from Applications or Spotlight to bring up Settings.

### "safari3000" Not Opened

Releases signed with a Developer ID and notarized by Apple open normally. Releases that aren't, the current builds included, are blocked on first launch with this message:

> Apple could not verify "safari3000" is free of malware that may harm your Mac or compromise your privacy.

Click **Done**, not **Move to Bin**. Then do **one** of the following.

**Option A: Terminal (fastest).** Run this once after you copy the app into Applications:

```bash
xattr -dr com.apple.quarantine /Applications/safari3000.app
```

What this command does:

- When you download a file, macOS tags it with a `com.apple.quarantine` attribute. Gatekeeper checks apps that carry this tag before their first launch, and that check produces the message above.
- `xattr -d` removes that tag, and `-r` removes it from every file inside the app bundle. Only `/Applications/safari3000.app` is affected.
- The command doesn't turn off Gatekeeper or any other macOS protection, and it doesn't change system settings or other apps. Every other app on your Mac is still checked as before.
- It doesn't modify the app itself: its code and code signature stay the same.
- It doesn't need `sudo` or an administrator password. If you install a new version later, the new download gets the tag again, so run the command again after each update.

Only run this command on a copy of safari3000 you downloaded from this repository's Releases page. If you want to be sure, check it against `SHA256SUMS` first.

**Option B: System Settings.** Try to open the app once so macOS blocks it. Then open **System Settings → Privacy & Security**, scroll down to the message about **safari3000**, click **Open Anyway** and confirm. On macOS 15 and later, right-clicking the app and choosing **Open** no longer skips this check.

## First launch

On first launch, and whenever a permission is missing, safari3000 opens a setup window. It explains both permissions the app needs. Each one has a button that opens the right page in System Settings. The window updates by itself as you grant them. When both are granted, click **Done** to start.

The permissions and their status are also listed in **Settings**.

### Permissions

| Permission | Why safari3000 needs it | Where to grant it |
| --- | --- | --- |
| **Safari control** | To read Safari's tab list and tab groups and to switch groups | **System Settings → Privacy & Security → System & App Protection Override**: click **+**, add `/Applications/safari3000.app`, then pick Safari in **Choose Apps** |
| **Input Monitoring** | To see trackpad swipes over Safari's tab list. safari3000 only watches scroll events; it doesn't block or change them | **System Settings → Privacy & Security → Input Monitoring**: turn on **safari3000** |

AirPlay Video needs two more, asked only when you use it; see [AirPlay Video](#airplay-video).

Collapsing the tab column can also need **Accessibility** for safari3000, because it may drag the column divider with simulated mouse events.

On macOS versions before 27.3, Safari control is granted under **Accessibility** or **Device Control and Data Access**, depending on the version. See [macOS 27.3 release notes](https://developer.apple.com/documentation/macos-release-notes/macos-27_3-release-notes).

After you grant a permission, choose **Resume** in Settings or restart the app if swipes don't work yet.

## Settings

Open **safari3000** again from Applications or Spotlight to show Settings. **General** contains:

- the current status and a **Pause / Resume** button;
- an **Updates** section with the installed version, manual checks and a switch for daily checks;
- **Show tab group name next to cursor** (on by default);
- a short list of the permissions and their status;
- a **Quit safari3000** button.

**Shortcuts** groups Safari actions by function. Click a field and press a key with ⌃, ⌥ or ⌘. Press Esc to cancel.

| Action | Default |
| --- | --- |
| AirPlay video | ⌃⌥⌘A |
| Collapse or expand the tab column | ⌃⌥⌘T |
| Show or hide the sidebar | ⇧⌘L |
| Next / previous tab group | ⇧⌘↓ / ⇧⌘↑ |
| Next / previous tab | ⌃Tab / ⌃⇧Tab |
| New window / private window | ⌘N / ⇧⌘N |
| Go back / forward | ⌘[ / ⌘] |
| Hard refresh (reload from origin) | ⌥⌘R |
| Copy page link | Unassigned |
| Show history / downloads | ⌘Y / ⌥⌘L |

Safari handles its own defaults. Custom shortcuts work only when Safari is active and leave the original Safari commands available. Use the reset arrow to return to the default or the × to clear Copy Page Link. Group shortcuts follow Safari’s native group order. Copy Page Link writes the focused window’s address to the clipboard.

## AirPlay Video

Start the video, then press **⌃⌥⌘A**. safari3000 asks Safari for the AirPlay device list and puts an **AirPlay** button over the video for 10 seconds. If the list doesn't appear by itself, click the button: WebKit opens the list only during a real click.

Set up once:

1. **Safari → Settings → Advanced:** turn on **Show features for web developers**.
2. **Safari → Settings → Developer:** turn on **Allow JavaScript from Apple Events**.
3. Allow safari3000 to control Safari when macOS asks, or later under **System Settings → Privacy & Security → Automation**.

The Safari setting applies to every app you allow to control Safari: any of them can then run scripts on your web pages. Turn it off if you stop using this shortcut.

It can't work everywhere:

- **Streams with no address of their own** (Media Source Extensions without an HLS fallback) can't play over AirPlay. safari3000 warns you. Use **Screen Mirroring** instead.
- **Players embedded from another site** can't be reached. safari3000 opens the player in a new tab; press play there, then the shortcut again. Some players refuse to run on their own.
- **Protected (DRM) video** may refuse AirPlay.

## Expand tabs on hover

Enable **Settings → General → Expand tabs on hover** (off by default). Hover over the collapsed vertical strip for 100 ms to expand Safari’s native tab bar to the remembered width. The page resizes with it. Move outside the expanded bar for 100 ms to restore its original width.

A bar that was already open stays open. Manually resizing the bar or using the toggle shortcut takes precedence over hover. Hover uses Safari’s Accessibility divider directly and never moves the pointer.

## Collapse the tab column

Safari 27.3 has no command to hide the vertical tab column: **View → Always Show Tab Bar** is disabled in that layout, and ⇧⌘L only toggles the sidebar. safari3000 instead shrinks the column to its narrowest width (icons only) and widens it again.

- Press **⌃⌥⌘T**. It acts on the focused Safari window.
- To change the shortcut, click the field in **Settings → Shortcuts** and press a new one. It needs at least one of ⌃, ⌥ or ⌘. The shortcut is only active while Safari is in front, so other apps can still use it.
- If the column is wider than 120 pt, safari3000 remembers its width and collapses it. Otherwise it expands it back to the remembered width (240 pt by default).
- If it can't resize the column, you hear the system alert sound.

## How it works

Safari's own **Go To Next / Previous Tab Group** commands continue past the last named group into the profile's ungrouped tabs. To stop at the edges, safari3000 needs the ordered list of named groups and the current group before it switches. For the window where the swipe started, it tries three sources in turn:

1. **Sidebar.** If **Show Sidebar** is open and its tab groups section is expanded, safari3000 reads the list and the selected group from it. Each read also refreshes a saved copy of the group order.
2. **Saved order and window title.** If the sidebar is closed, safari3000 finds the current group from the window title, which starts with the group name, and takes the order from the saved copy. If the title matches no saved name, or the saved order is out of date, it moves on to source 3.
3. **Tab group picker.** safari3000 brings the window to the front, opens the tab group picker in the toolbar, reads the menu items and the checkmark, and closes the menu right away. It is used only when the sidebar is closed and no saved order is available.

After switching, safari3000 checks that Safari actually landed on the target group: the selected sidebar row for source 1, the window title for sources 2 and 3. If the title shows neither the old nor the target group, it treats the saved order as out of date and reads it again next time.

The first swipe with the sidebar closed may briefly flash the picker menu. After that, while the saved order is current, swipes switch without it. The saved order is shared across all Safari windows and profiles.

## Update and uninstall

**Update from 0.9.0 onward.** Open Settings → Updates and choose **Check for Updates**. Expand **What’s New** to read the release notes. Choose **Update** to download and prepare the new version, then **Restart and Update**. Once prepared, the update can also install when you quit. Sparkle verifies the signed feed and disk image. The app checks GitHub Releases daily while running unless you disable automatic checks. Allow notifications to hear about a new version while the app runs in the background.

**First update from 0.8.1 or earlier, or manual recovery.** Quit safari3000 from Settings, download the new DMG and drag the app into Applications, replacing the old one. If you install a build that isn't notarized, run the [quarantine command](#safari3000-not-opened) again. macOS may ask for the permissions again after an update. If it does, remove the old safari3000 entries in Privacy & Security and add the app again.

**Uninstall:** quit safari3000 and move `/Applications/safari3000.app` to the Bin. You can also remove its entries from **Privacy & Security**.

## Build from source

You need Swift 6 and the Xcode command line tools.

```bash
./script/build_and_run.sh
```

This builds `dist/safari3000.app` and opens it. Options:

- `--build-only` builds without opening the app.
- `--verify` opens the app and checks that the process started.
- `--release` builds a universal (arm64 and x86_64) app without opening it. Set `APP_VERSION` to choose its version.

For development the script chooses a local signing identity. It uses, in order: the `CODESIGN_IDENTITY` environment variable; a `.signing-identity` file in the repository root holding a certificate name or SHA-1 (this file is git-ignored); or the only Apple Development certificate in your keychain. If it finds none, it signs ad hoc and warns you. macOS may then ask for permissions after each rebuild.

A locally built app isn't downloaded, so it has no quarantine tag and Gatekeeper doesn't block it. It still needs the [permissions](#permissions), granted to `dist/safari3000.app`.

### Tests

```bash
swift build
swift test
```

### Diagnostic tool

The package also builds `safari-probe`, a command line tool for checking how Safari exposes its tabs and groups. Run `.build/debug/safari-probe --help` for the full list. Run it from Terminal, and give Terminal the same permissions as the app. Most commands wait five seconds so you can switch to Safari.

| Command | What it does |
| --- | --- |
| `ax --inspect-front` | Prints Safari's menu commands and accessibility tree. Read-only. |
| `ax --inspect-group-state` | Shows which group source works for the focused window, the number of groups and the current position. Add `--allow-picker` to try the picker too. Doesn't switch groups. |
| `ax --step next` / `--step previous` | Sends one Next / Previous Tab Group command. |
| `ax --inspect-splitter` / `--toggle-tab-bar` | Reads the tab column width / collapses or expands it once. |
| `scroll 15` | Records scroll events for 15 seconds. |
| `observe 20` | For 20 seconds, reports swipes recognized over the tab list. Doesn't switch groups. |
| `swipe-once 20` | Waits up to 20 seconds for one swipe, switches once and exits. |
| `swipe-guarded 20` | Like the app: switches named groups only and stops at the edges. |

[TESTING.md](TESTING.md) has manual test scenarios and a release checklist. [RESEARCH.md](RESEARCH.md) has notes on Safari's accessibility structure.

## Releases

A release includes a DMG, `safari3000-VERSION.dmg`, with `safari3000.app` and an **Applications** shortcut inside, plus `SHA256SUMS` and a signed `appcast.xml` for Sparkle.

To build a local DMG without publishing a feed:

```bash
APP_VERSION=1.2.0 ./script/build_and_run.sh --release
./script/package_release.sh 1.2.0 dist/safari3000.app dist/release --internal
```

`--internal` signs with your local certificate, or ad hoc if there is none, and doesn't notarize. Gatekeeper blocks these builds on other Macs (see ["safari3000" Not Opened](#safari3000-not-opened)).

For a public release, use `--developer-id 'Developer ID Application: …' --notary-profile PROFILE` instead. The script then signs the app with the hardened runtime, signs the DMG, sends it to Apple for notarization and staples the ticket. Create the profile once with `xcrun notarytool store-credentials PROFILE`. Check the result on a clean Mac with the checklist in [TESTING.md](TESTING.md).

### GitHub Actions

- **Swift CI** builds and tests the package on every push.
- **Release** runs when you push a `vX.Y.Z` tag, or when you start it by hand. It tests, builds, packages the DMG and publishes a GitHub release. If these repository secrets are set, the release is signed with a Developer ID and notarized: `DEVELOPER_ID_CERT_P12_BASE64`, `DEVELOPER_ID_CERT_PASSWORD`, `DEVELOPER_ID_IDENTITY`, `NOTARY_APPLE_ID`, `NOTARY_TEAM_ID`, `NOTARY_PASSWORD`. Otherwise the workflow requires the self-signed release certificate described below. If the certificate is missing or does not match, publication stops.


### Stable release identity

For releases without Developer ID, the workflow imports the encrypted PKCS#12 from `RELEASE_CERT_P12_BASE64` using `RELEASE_CERT_PASSWORD` in a temporary keychain. It signs the embedded Sparkle components and app, then verifies the bundle identifier and leaf certificate against `Resources/ReleaseSigningIdentity.txt`. Only the public fingerprint belongs in Git. Keep an encrypted backup of the certificate and private key. Reissuing the certificate changes the identity even if its name stays the same.

For local release builds with the release key in Keychain, set `export CODESIGN_IDENTITY=release` before **both** the build and packaging commands above. Ordinary development builds keep their local signing settings.

Changing from ad hoc signing can require granting permissions again. Later builds share a stable code identity, but permission retention depends on macOS and must be tested separately. The self-signed certificate does not provide Apple notarization. Users do not need to install or trust the certificate.

### Signing updates

Push a new, increasing `vX.Y.Z` tag. The Release workflow signs the final DMG and generates a signed feed using the repository Actions secret `SPARKLE_PRIVATE_KEY`. It includes the existing release body or the GitHub-generated notes at build time. Editing the release text later does not modify the signed feed. Publish all three assets together. The app reads [the latest stable feed](https://github.com/gdaniil/safari3000/releases/latest/download/appcast.xml). Before the first release with this asset, online checks will fail.

The matching public key is in `Resources/SparklePublicKey.txt`. The original private key is in the maintainer’s macOS Keychain under the Sparkle account `com.gdaniil.safari3000`. Keep an encrypted backup. Never commit the private key or replace the pair without planning a migration for existing installations. Sparkle signatures are independent of Apple code signing. With ad hoc builds, macOS may require Safari Control and Input Monitoring again after updating.
