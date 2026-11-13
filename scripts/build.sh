#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
configuration="${1:-release}"
swift build --disable-sandbox -c "$configuration" --cache-path .build/cache
binary_path=$(swift build --disable-sandbox -c "$configuration" --show-bin-path --cache-path .build/cache)
# Sign with the stable local identity when it exists. An ad-hoc signature
# (`--sign -`) changes the app's code hash on every rebuild, which invalidates
# the Keychain ACL on the vault key and makes macOS ask for the login password
# after each build. Run scripts/signing-setup.sh once to create the identity.
#
# The second pair is the identity this app used while it was still called Hearth.
# Keep this identity across renames: rotating it invalidates existing vault ACLs.
identity=""
keychain=""
candidates=(
    "Tally Book Local Signing|$HOME/Library/Application Support/TallyBook/Signing/tallybook-signing.keychain-db"
    "Hearth Local Signing|$HOME/Library/Application Support/Hearth/Signing/hearth-signing.keychain-db"
)
original_keychains=("${(@f)$(security list-keychains -d user | sed -e 's/^[[:space:]]*//' -e 's/"//g')}")
cleanup() {
    if [[ -n "$keychain" ]]; then
        security list-keychains -d user -s "${original_keychains[@]}" || true
        security lock-keychain "$keychain" || true
    fi
    [[ -z "${stage:-}" ]] || rm -rf "$stage"
}
trap cleanup EXIT
for candidate in "${candidates[@]}"; do
    candidate_keychain="${candidate#*|}"
    candidate_identity="${candidate%%|*}"
    if [[ -f "$candidate_keychain" ]] \
        && security unlock-keychain -p "" "$candidate_keychain" 2>/dev/null; then
        if security find-identity -v -p codesigning "$candidate_keychain" 2>/dev/null | grep -Fq "$candidate_identity"; then
            identity="$candidate_identity"
            keychain="$candidate_keychain"
            break
        fi
        security lock-keychain "$candidate_keychain" || true
    fi
done
if [[ -z "$identity" ]]; then
    print -u2 "No usable stable signing identity. Existing app was not replaced."
    print -u2 "Run scripts/signing-setup.sh with access to your signing keychain, then rebuild."
    exit 1
fi
signing=(--force --sign "$identity" --timestamp=none)
security list-keychains -d user -s "$keychain" "${original_keychains[@]}"
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.tallybook-build.XXXXXX")
app="$stage/Tally Book.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_path/TallyBook" "$app/Contents/MacOS/TallyBook"
cp "$binary_path/tallybook-mcp" "$app/Contents/MacOS/tallybook-mcp"
cp Resources/TallyBook.iconset/icon_512x512.png "$app/Contents/Resources/TallyBookBrand.png"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp docs/ThirdPartyNotices.txt "$app/Contents/Resources/ThirdPartyNotices.txt"
if [[ -f Resources/TallyBook.icns ]]; then cp Resources/TallyBook.icns "$app/Contents/Resources/TallyBook.icns"; fi
chmod 755 "$app/Contents/MacOS/TallyBook" "$app/Contents/MacOS/tallybook-mcp"

codesign "${signing[@]}" "$app/Contents/MacOS/tallybook-mcp"
codesign "${signing[@]}" "$app"
codesign --verify --deep --strict "$app"
# Only publish a fully signed, verified bundle. A failed build keeps the old app.
rm -rf "$PWD/dist/Tally Book.app"
mv "$app" "$PWD/dist/Tally Book.app"
cp "$PWD/dist/Tally Book.app/Contents/MacOS/tallybook-mcp" dist/tallybook-mcp
print "Built $PWD/dist/Tally Book.app with $identity"
