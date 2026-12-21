#!/bin/bash
# Run after script/build_and_run.sh --build-only. Only test copies are replaced.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "$PWD/.build/smoke.XXXXXXXX")
trap 'if [[ -n "${server:-}" ]]; then kill "$server" || true; wait "$server" 2>/dev/null || true; fi; rm -rf "$work"' EXIT
mkdir "$work"/{server,stage,client}
swiftc -swift-version 6 -F dist/safari3000.app/Contents/Frameworks -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    Tests/UpdateSmoke/main.swift Sources/SafariProbe/AppUpdates.swift -o "$work/safari3000"
swift -e 'import CryptoKit; import Foundation
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString())
print(key.publicKey.rawRepresentation.base64EncodedString())' > "$work/keys"
python3 -u -m http.server 0 --bind 127.0.0.1 --directory "$work/server" > "$work/http.log" 2>&1 &
server=$!
for i in {1..50}; do grep -q 'Serving HTTP' "$work/http.log" && break; sleep .1; done
port=$(awk '/Serving HTTP/{print $6; exit}' "$work/http.log")
[[ "$port" =~ ^[0-9]+$ ]]
url="http://127.0.0.1:$port"
source script/sign_sparkle.sh
source script/signing_identity.sh
identity=-
if [[ "${CODESIGN_IDENTITY:-}" == release ]]; then identity=$(resolve_signing_identity "$PWD"); fi
for folder in client stage; do
    app="$work/$folder/safari3000.app"
    ditto dist/safari3000.app "$app"
    install -m755 "$work/safari3000" "$app/Contents/MacOS/safari3000"
    plist="$app/Contents/Info.plist"
    version=0.9.0
    if [[ "$folder" == stage ]]; then version=0.9.1; fi
    plutil -replace CFBundleIdentifier -string "com.gdaniil.safari3000.smoke.$port" "$plist"
    plutil -replace CFBundleVersion -string "$version" "$plist"
    plutil -replace CFBundleShortVersionString -string "$version" "$plist"
    plutil -replace SUEnableAutomaticChecks -bool false "$plist"
    plutil -replace SUPublicEDKey -string "$(tail -1 "$work/keys")" "$plist"
    plutil -replace SUFeedURL -string "$url/appcast.xml" "$plist"
    signer=$identity
    if [[ "$folder" == client && "${FROM_ADHOC:-0}" == 1 ]]; then signer=-; fi
    sign_sparkle "$app" "$signer" --timestamp=none
    codesign --force --timestamp=none --sign "$signer" "$app"
done
dmg="$work/server/safari3000-0.9.1.dmg"
hdiutil create -quiet -fs HFS+ -srcfolder "$work/stage" "$dmg"
SPARKLE_PRIVATE_KEY=$(head -1 "$work/keys") PYTHONDONTWRITEBYTECODE=1 python3 - "$dmg" "$url" "com.gdaniil.safari3000.smoke.$port" <<'PY'
from script.appcast import publish
from pathlib import Path
import sys
archive = Path(sys.argv[1])
publish(archive, "Smoke test <&>", sys.argv[2] + "/" + archive.name, sys.argv[3])
PY
open -n --stdout "$work/log" --stderr "$work/errors" "$work/client/safari3000.app"
for i in {1..60}; do
    if [[ -f "$work/client/restarted" ]]; then
        cat "$work/log"
        echo "Updated and relaunched $(cat "$work/client/restarted")"
        exit 0
    fi
    if grep -Eq 'failed|disabled|current' "$work/log"; then break; fi
    sleep 1
done
cat "$work/log" "$work/errors" "$work/http.log"
exit 1
