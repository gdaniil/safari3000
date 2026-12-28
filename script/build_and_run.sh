#!/bin/bash
set -euo pipefail

mode="${1:-run}"
case "$mode" in
    run|--build-only|--release|--debug|--logs|--telemetry|--verify) ;;
    *) printf 'Usage: [APP_VERSION=x.y.z] %s [--build-only|--release|--debug|--logs|--telemetry|--verify]\n' "$0" >&2; exit 64 ;;
esac

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
app_name='safari3000'
app_version="${APP_VERSION:-1.2.0}"
[[ "$app_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { printf 'APP_VERSION must be numeric (for example 1.2.3).\n' >&2; exit 64; }
executable='safari3000'
bundle_id='com.gdaniil.safari3000'
dist_dir="$root_dir/dist"
app_bundle="$dist_dir/$app_name.app"

cd "$root_dir"
if [[ "$mode" != --build-only && "$mode" != --release ]] && /usr/bin/pgrep -x "$executable" >/dev/null; then
    /usr/bin/pkill -TERM -x "$executable" || true
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        if ! /usr/bin/pgrep -x "$executable" >/dev/null; then break; fi
        sleep 0.2
    done
    if /usr/bin/pgrep -x "$executable" >/dev/null; then
        printf 'safari3000 is still running. Quit it before replacing the bundle.\n' >&2
        exit 1
    fi
fi

if [[ "$mode" == --release ]]; then
    swift build -c release --arch arm64 --arch x86_64 --product safari-probe
    build_binary="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/safari-probe"
else
    swift build --product safari-probe
    build_binary="$(swift build --show-bin-path)/safari-probe"
fi
mkdir -p "$dist_dir"
staging="$(mktemp -d "$dist_dir/.build.XXXXXXXX")"
trap 'rm -rf "$staging"' EXIT
new_bundle="$staging/$app_name.app"
mkdir -p "$new_bundle/Contents/MacOS"
install -m 755 "$build_binary" "$new_bundle/Contents/MacOS/$executable"
mkdir -p "$new_bundle/Contents/Resources"
install -m 644 "$root_dir/Resources/AppIcon.icns" "$new_bundle/Contents/Resources/AppIcon.icns"
cat > "$new_bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>$executable</string>
    <key>CFBundleIdentifier</key><string>$bundle_id</string>
    <key>CFBundleName</key><string>$app_name</string>
    <key>CFBundleDisplayName</key><string>$app_name</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$app_version</string>
    <key>CFBundleVersion</key><string>$app_version</string>
    <key>SUFeedURL</key><string>https://github.com/gdaniil/safari3000/releases/latest/download/appcast.xml</string>
    <key>SUEnableAutomaticChecks</key><true/>
    <key>SUScheduledCheckInterval</key><integer>86400</integer>
    <key>SUAllowsAutomaticUpdates</key><false/>
    <key>SURequireFeedBundleIdentifier</key><true/>
    <key>SURequireSignedFeed</key><true/>
    <key>SUVerifyUpdateBeforeExtraction</key><true/>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>LSUIElement</key><true/>
    <key>NSAppleEventsUsageDescription</key><string>safari3000 asks Safari to send the current video to AirPlay.</string>
</dict>
</plist>
PLIST
public_key=$(cat Resources/SparklePublicKey.txt)
[[ "$public_key" =~ ^[A-Za-z0-9+/]{43}=$ ]] || { echo "Invalid Sparkle public key" >&2; exit 1; }
/usr/bin/plutil -insert SUPublicEDKey -string "$public_key" "$new_bundle/Contents/Info.plist"
framework="$new_bundle/Contents/Frameworks/Sparkle.framework"
mkdir -p "$new_bundle/Contents/Frameworks"
/usr/bin/ditto .build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework "$framework"
install -m 644 .build/checkouts/Sparkle/LICENSE "$new_bundle/Contents/Resources/Sparkle-LICENSE.txt"
/usr/bin/plutil -lint "$new_bundle/Contents/Info.plist"
source "$root_dir/script/signing_identity.sh"
sign_identity=$(resolve_signing_identity "$root_dir")
source "$root_dir/script/sign_sparkle.sh"
sign_sparkle "$new_bundle" "$sign_identity" --timestamp=none
/usr/bin/codesign --force --timestamp=none --sign "$sign_identity" "$new_bundle"
if [[ "${CODESIGN_IDENTITY:-}" == release ]]; then
  verify_release_identity "$new_bundle" "$sign_identity"
fi
/usr/bin/codesign --verify --deep --strict "$new_bundle"
if [[ -d "$app_bundle" ]]; then mv "$app_bundle" "$staging/previous.app"; fi
if ! mv "$new_bundle" "$app_bundle"; then
    if [[ -d "$staging/previous.app" ]]; then
        mv "$staging/previous.app" "$app_bundle" || {
            trap - EXIT
            printf 'Previous app remains at %s/previous.app\n' "$staging" >&2
        }
    fi
    exit 1
fi
printf 'Built %s\n' "$app_bundle"
if [[ "$mode" == --build-only || "$mode" == --release ]]; then exit 0; fi

if [[ "$mode" == --debug ]]; then
    exec lldb -- "$app_bundle/Contents/MacOS/$executable"
fi
/usr/bin/open -n "$app_bundle"
case "$mode" in
    --logs) exec /usr/bin/log stream --info --style compact --predicate "process == \"$executable\"" ;;
    --telemetry) exec /usr/bin/log stream --info --style compact --predicate "subsystem == \"$bundle_id\"" ;;
    --verify) sleep 1; /usr/bin/pgrep -x "$executable" ;;
esac
