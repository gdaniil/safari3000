# shellcheck shell=bash
# Meant to be loaded with `source`. Picks the identity for codesign.
#
# Order of choice:
#   1. $CODESIGN_IDENTITY ("release", a name, a SHA-1, or "-" for ad hoc);
#   2. a .signing-identity file in the repository root (not committed): one line with a name or SHA-1;
#   3. the only "Apple Development:" certificate in the keychain;
#   4. ad hoc ("-") with a warning.
#
# A stable identity keeps macOS permissions (TCC) across rebuilds:
# with an ad hoc signature, the designated requirement is the cdhash, which changes with every build.

resolve_signing_identity() {
    local root=$1 identity='' source='' available
    # Self-signed identities are absent from find-identity -v. Pin the exact
    # certificate and let codesign fail if its private key is unavailable.
    if [[ "${CODESIGN_IDENTITY:-}" == release ]]; then
        local fingerprint
        fingerprint=$(cat "$root/Resources/ReleaseSigningIdentity.txt") || return 1
        [[ "$fingerprint" =~ ^[0-9A-F]{40}$ ]] || { echo "Invalid release certificate fingerprint" >&2; return 1; }
        printf '%s\n' "$fingerprint"
        return
    fi
    available=$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null || true)

    if [[ -n "${CODESIGN_IDENTITY:-}" ]]; then
        identity=$CODESIGN_IDENTITY; source='CODESIGN_IDENTITY'
    elif [[ -f "$root/.signing-identity" ]]; then
        identity=$(/usr/bin/sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$root/.signing-identity" | /usr/bin/grep -m1 . || true)
        source='.signing-identity'
    else
        local matches
        matches=$(printf '%s\n' "$available" | /usr/bin/grep -E '^ *[0-9]+\) [0-9A-F]{40} "Apple Development: ' || true)
        if [[ -n "$matches" && $(printf '%s\n' "$matches" | /usr/bin/wc -l | /usr/bin/tr -d ' ') == 1 ]]; then
            identity=$(printf '%s\n' "$matches" | /usr/bin/awk '{print $2}'); source='keychain'
        elif [[ -n "$matches" ]]; then
            printf 'warning: several "Apple Development" identities found; put the SHA-1 of one into .signing-identity or set CODESIGN_IDENTITY. Signing ad hoc.\n' >&2
            printf '%s\n' "$matches" >&2
        fi
    fi

    if [[ -n "$identity" && "$identity" != - ]] && ! printf '%s\n' "$available" | /usr/bin/grep -qF -- "$identity"; then
        printf 'warning: signing identity from %s is not in the keychain; signing ad hoc.\n' "$source" >&2
        identity=''
    fi
    if [[ -z "$identity" ]]; then
        printf 'warning: ad hoc signature; macOS permissions will reset after each rebuild.\n' >&2
        identity=-
    fi
    printf '%s\n' "$identity"
}

verify_release_identity() {
    local app=$1 fingerprint=$2
    local expected="identifier \"com.gdaniil.safari3000\" and certificate leaf = H\"$fingerprint\""
    /usr/bin/codesign --verify --strict -R="$expected" "$app"
    local dr
    dr=$(/usr/bin/codesign -d -r- "$app" 2>&1 | /usr/bin/sed -n 's/^designated => //p')
    [[ -n "$dr" && "$dr" != *cdhash* && "$dr" == *"certificate leaf"* ]] || {
        echo 'Missing a stable designated requirement' >&2
        return 1
    }
}
