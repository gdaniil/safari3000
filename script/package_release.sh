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
if [[ "$mode" == --internal ]]; then
  source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/signing_identity.sh"
  internal_identity=$(resolve_signing_identity "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)")
  /usr/bin/codesign --force --timestamp=none --sign "$internal_identity" "$app"
else
  [[ "$identity" == 'Developer ID Application:'* ]] || { echo 'Expected a Developer ID Application identity.' >&2; exit 1; }
  /usr/bin/codesign --force --options runtime --timestamp --sign "$identity" "$app"
fi
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
# DMG with the app and an /Applications symlink for drag-to-install.
stage="$tmp/dmg-root"
mkdir -p "$stage"
/usr/bin/ditto "$app" "$stage/safari3000.app"
ln -s /Applications "$stage/Applications"
built="$tmp/release.dmg"
/usr/bin/hdiutil create -volname 'safari3000' -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$built" >/dev/null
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
