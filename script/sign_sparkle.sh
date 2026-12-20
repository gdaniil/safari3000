# Sign nested code first so the embedded services and host share a signing identity.
sign_sparkle() {
    local framework="$1/Contents/Frameworks/Sparkle.framework" identity=$2
    shift 2
    local path
    for path in "$framework"/Versions/Current/{XPCServices/*.xpc,Autoupdate,Updater.app} "$framework"; do
        /usr/bin/codesign --force --sign "$identity" "$@" "$path"
    done
}
