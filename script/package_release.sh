#!/bin/bash
set -euo pipefail

usage() {
  echo 'Usage: package_release.sh VERSION INPUT.app OUTPUT_DIR (--internal | --developer-id IDENTITY [--notary-profile PROFILE])' >&2
  exit 2
}
[[ $# -ge 4 ]] || usage
version=$1; source_app=$2; output=$3; shift 3
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Version must be numeric (for example 1.2.3).' >&2; exit 2; }
mode=$1; shift
identity=; profile=
case "$mode" in
  --internal) [[ $# -eq 0 ]] || usage ;;
  --developer-id) [[ $# -ge 1 ]] || usage; identity=$1; shift
    if [[ $# -gt 0 ]]; then [[ $# -eq 2 && $1 == --notary-profile ]] || usage; profile=$2; fi ;;
  *) usage ;;
esac
[[ -d "$source_app" && "$source_app" == *.app ]] || { echo 'Input must be an existing .app directory.' >&2; exit 1; }
mkdir -p "$output"
output=$(cd "$output" && pwd -P)
dmg="$output/safari3000-$version.dmg"
sums="$output/SHA256SUMS"
[[ ! -e "$dmg" && ! -e "$sums" ]] || { echo 'Output already exists; choose an empty output directory.' >&2; exit 1; }
tmp=$(mktemp -d "${TMPDIR:-/tmp}/safari-spaces-release.XXXXXXXX")
mnt=
cleanup() {
  if [[ -n "$mnt" ]]; then /usr/bin/hdiutil detach "$mnt" -quiet >/dev/null 2>&1 || /usr/bin/hdiutil detach "$mnt" -force -quiet >/dev/null 2>&1 || true; fi
  rm -rf "$tmp"
}
trap cleanup EXIT
app="$tmp/safari3000.app"
/usr/bin/ditto "$source_app" "$app"
plist="$app/Contents/Info.plist"
/usr/bin/plutil -lint "$plist" >/dev/null
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist"; }
[[ $(get CFBundleIdentifier) == com.gdaniil.safari3000 ]] || { echo 'Unexpected bundle identifier.' >&2; exit 1; }
minimum=$(get LSMinimumSystemVersion)
[[ "$minimum" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo 'Invalid minimum macOS version.' >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $version" "$plist"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/sign_sparkle.sh"
if [[ "$mode" == --internal ]]; then
  source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/signing_identity.sh"
  internal_identity=$(resolve_signing_identity "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)")
  sign_sparkle "$app" "$internal_identity" --timestamp=none
  /usr/bin/codesign --force --timestamp=none --sign "$internal_identity" "$app"
  if [[ "${CODESIGN_IDENTITY:-}" == release ]]; then
    verify_release_identity "$app" "$internal_identity"
  fi
else
  [[ "$identity" == 'Developer ID Application:'* ]] || { echo 'Expected a Developer ID Application identity.' >&2; exit 1; }
  sign_sparkle "$app" "$identity" --options runtime --timestamp
  # The hardened runtime blocks Apple events to Safari without this entitlement.
  /usr/bin/codesign --force --options runtime --timestamp \
    --entitlements "$(dirname "${BASH_SOURCE[0]}")/../Resources/safari3000.entitlements" --sign "$identity" "$app"
fi
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
# DMG with the app, an /Applications symlink for drag-to-install and a styled window.
stage="$tmp/dmg-root"
mkdir -p "$stage/.background"
/usr/bin/ditto "$app" "$stage/safari3000.app"
ln -s /Applications "$stage/Applications"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
/bin/cp "$here/dmg/terminal-command.txt" "$stage/Terminal command.txt"
/usr/bin/swift "$here/dmg/make_background.swift" "$tmp/bg.png" 1 >/dev/null
/usr/bin/swift "$here/dmg/make_background.swift" "$tmp/bg@2x.png" 2 >/dev/null
/usr/bin/tiffutil -cathidpicheck "$tmp/bg.png" "$tmp/bg@2x.png" -out "$stage/.background/background.tiff" >/dev/null 2>&1
rw="$tmp/rw.dmg"
/usr/bin/hdiutil create -volname 'safari3000' -srcfolder "$stage" -fs HFS+ -format UDRW -size 64m -ov "$rw" >/dev/null
# Mount where Finder can see it and let Finder write the window layout (.DS_Store).
mnt=$(/usr/bin/hdiutil attach -readwrite -noverify -noautoopen "$rw" | /usr/bin/awk -F'\t' '/\/Volumes\//{print $NF; exit}')
[[ -d "$mnt" ]] || { echo 'Could not mount the writable DMG.' >&2; exit 1; }
volume=$(basename "$mnt")
/usr/bin/osascript - "$volume" <<'APPLESCRIPT'
on run argv
  set volumeName to item 1 of argv
  tell application "Finder"
    tell disk volumeName
      open
      delay 2
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      set the bounds of container window to {200, 120, 860, 718}
      set opts to the icon view options of container window
      set arrangement of opts to not arranged
      set icon size of opts to 100
      set text size of opts to 13
      set background picture of opts to file ".background:background.tiff"
      set position of item "safari3000.app" of container window to {170, 165}
      set position of item "Applications" of container window to {490, 165}
      set position of item "Terminal command.txt" of container window to {330, 470}
      try
        set position of item ".background" of container window to {170, 900}
      end try
      update without registering applications
      delay 1
      close
    end tell
  end tell
end run
APPLESCRIPT
for _ in {1..20}; do [[ -f "$mnt/.DS_Store" ]] && break; sleep 0.5; done
[[ -f "$mnt/.DS_Store" ]] || { echo 'Finder did not save the DMG window layout.' >&2; exit 1; }
/bin/rm -rf "$mnt/.fseventsd"
/bin/chmod -Rf go-w "$mnt" || true
/bin/sync
/usr/bin/hdiutil detach "$mnt" -quiet || /usr/bin/hdiutil detach "$mnt" -force -quiet
mnt=
built="$tmp/release.dmg"
/usr/bin/hdiutil convert "$rw" -format UDZO -imagekey zlib-level=9 -o "$built" >/dev/null
if [[ "$mode" == --developer-id ]]; then
  /usr/bin/codesign --force --timestamp --sign "$identity" "$built"
  /usr/bin/codesign --verify --strict --verbose=2 "$built"
  if [[ -n "$profile" ]]; then
    /usr/bin/xcrun notarytool submit "$built" --keychain-profile "$profile" --wait
    /usr/bin/xcrun stapler staple "$built"
    /usr/bin/xcrun stapler validate "$built"
  fi
fi
# Verify the image and the mounted contents.
/usr/bin/hdiutil verify "$built" >/dev/null
mnt="$tmp/mnt"
mkdir -p "$mnt"
/usr/bin/hdiutil attach -nobrowse -readonly -noverify -mountpoint "$mnt" "$built" >/dev/null
[[ -d "$mnt/safari3000.app" ]] || { echo 'DMG is missing safari3000.app.' >&2; exit 1; }
[[ -L "$mnt/Applications" && $(readlink "$mnt/Applications") == /Applications ]] || { echo 'DMG is missing the Applications symlink.' >&2; exit 1; }
[[ -f "$mnt/.background/background.tiff" && -f "$mnt/.DS_Store" && -f "$mnt/Terminal command.txt" ]] || { echo 'DMG is missing its window layout.' >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict --verbose=2 "$mnt/safari3000.app"
/usr/bin/hdiutil detach "$mnt" -quiet
mnt=
(cd "$tmp" && /usr/bin/shasum -a 256 release.dmg | /usr/bin/sed "s|release.dmg|safari3000-$version.dmg|" > SHA256SUMS)
# Exclusive creation avoids replacing another release if a concurrent process wins.
set -o noclobber
cat "$built" > "$dmg"
if ! cat "$tmp/SHA256SUMS" > "$sums"; then rm -f "$dmg"; exit 1; fi
set +o noclobber
echo "Created $dmg (minimum macOS $minimum; mode $mode)."
