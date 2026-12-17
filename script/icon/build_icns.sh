#!/bin/bash
# Regenerates Resources/AppIcon.icns from make_icon.swift.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/../.." && pwd)"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
swift "$here/make_icon.swift" "$tmp/icon_1024.png" >/dev/null
set_dir="$tmp/AppIcon.iconset"; mkdir "$set_dir"
for s in 16 32 128 256 512; do
    sips -z $s $s "$tmp/icon_1024.png" --out "$set_dir/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    sips -z $d $d "$tmp/icon_1024.png" --out "$set_dir/icon_${s}x${s}@2x.png" >/dev/null
done
mkdir -p "$root/Resources"
iconutil -c icns "$set_dir" -o "$root/Resources/AppIcon.icns"
cp "$tmp/icon_1024.png" "$root/Resources/AppIcon-1024.png"
echo "Wrote $root/Resources/AppIcon.icns"
