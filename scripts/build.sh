#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
configuration="${1:-release}"
swift build --disable-sandbox -c "$configuration" --cache-path .build/cache
binary_path=$(swift build --disable-sandbox -c "$configuration" --show-bin-path --cache-path .build/cache)
app="$PWD/dist/Hearth.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_path/Hearth" "$app/Contents/MacOS/Hearth"
cp "$binary_path/hearth-mcp" "$app/Contents/MacOS/hearth-mcp"
cp "$binary_path/hearth-mcp" dist/hearth-mcp
cp Resources/Hearth.iconset/icon_512x512.png "$app/Contents/Resources/HearthBrand.png"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp docs/ThirdPartyNotices.txt "$app/Contents/Resources/ThirdPartyNotices.txt"
if [[ -f Resources/Hearth.icns ]]; then cp Resources/Hearth.icns "$app/Contents/Resources/Hearth.icns"; fi
chmod 755 "$app/Contents/MacOS/Hearth" "$app/Contents/MacOS/hearth-mcp" dist/hearth-mcp

# Sign with the stable local identity when it exists. An ad-hoc signature
# (`--sign -`) changes the app's code hash on every rebuild, which invalidates
# the Keychain ACL on the vault key and makes macOS ask for the login password
# after each build. Run scripts/signing-setup.sh once to create the identity.
identity="Hearth Local Signing"
keychain="$HOME/Library/Application Support/Hearth/Signing/hearth-signing.keychain-db"
original_keychains=("${(@f)$(security list-keychains -d user | sed -e 's/^[[:space:]]*//' -e 's/"//g')}")
stable_signing=0
if [[ -f "$keychain" ]] \
    && security unlock-keychain -p "" "$keychain" 2>/dev/null \
    && security find-identity -v -p codesigning "$keychain" 2>/dev/null | grep -q "$identity"; then
    signing=(--force --sign "$identity" --timestamp=none)
    stable_signing=1
    # codesign only searches the keychain search list, so lend it ours for the
    # two signatures and put the list back exactly as it was.
    security list-keychains -d user -s "$keychain" "${original_keychains[@]}"
else
    signing=(--force --sign -)
    print -u2 "warning: signing ad-hoc. macOS may ask for your login password to unlock the vault after this build."
    print -u2 "warning: run scripts/signing-setup.sh once to sign every build with a stable identity."
fi
codesign "${signing[@]}" "$app/Contents/MacOS/hearth-mcp"
codesign "${signing[@]}" "$app"
if (( stable_signing )); then
    security list-keychains -d user -s "${original_keychains[@]}"
    security lock-keychain "$keychain"
fi
print "Built $app"
