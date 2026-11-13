#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PWD/.build/ModuleCache"
configuration="${1:-release}"
swift build --disable-sandbox -c "$configuration" --cache-path .build/cache
binary_path=$(swift build --disable-sandbox -c "$configuration" --show-bin-path --cache-path .build/cache)
app="$PWD/dist/Tally Book.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary_path/TallyBook" "$app/Contents/MacOS/TallyBook"
cp "$binary_path/tallybook-mcp" "$app/Contents/MacOS/tallybook-mcp"
cp "$binary_path/tallybook-mcp" dist/tallybook-mcp
cp Resources/TallyBook.iconset/icon_512x512.png "$app/Contents/Resources/TallyBookBrand.png"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp docs/ThirdPartyNotices.txt "$app/Contents/Resources/ThirdPartyNotices.txt"
if [[ -f Resources/TallyBook.icns ]]; then cp Resources/TallyBook.icns "$app/Contents/Resources/TallyBook.icns"; fi
chmod 755 "$app/Contents/MacOS/TallyBook" "$app/Contents/MacOS/tallybook-mcp" dist/tallybook-mcp

# Sign with the stable local identity when it exists. An ad-hoc signature
# (`--sign -`) changes the app's code hash on every rebuild, which invalidates
# the Keychain ACL on the vault key and makes macOS ask for the login password
# after each build. Run scripts/signing-setup.sh once to create the identity.
#
# The second pair is the identity this app used while it was still called Hearth.
# It is honoured so a rename does not force a re-sign mid-session; re-run
# scripts/signing-setup.sh to move to the Tally Book identity and drop this.
identity=""
keychain=""
candidates=(
    "Tally Book Local Signing|$HOME/Library/Application Support/TallyBook/Signing/tallybook-signing.keychain-db"
    "Hearth Local Signing|$HOME/Library/Application Support/Hearth/Signing/hearth-signing.keychain-db"
)
for candidate in "${candidates[@]}"; do
    candidate_keychain="${candidate#*|}"
    if [[ -f "$candidate_keychain" ]]; then identity="${candidate%%|*}"; keychain="$candidate_keychain"; break; fi
done
original_keychains=("${(@f)$(security list-keychains -d user | sed -e 's/^[[:space:]]*//' -e 's/"//g')}")
stable_signing=0
if [[ -n "$keychain" ]] \
    && security unlock-keychain -p "" "$keychain" 2>/dev/null \
    && security find-identity -v -p codesigning "$keychain" 2>/dev/null | grep -q "$identity"; then
    signing=(--force --sign "$identity" --timestamp=none)
    stable_signing=1
    # codesign only searches the keychain search list, so lend it ours for the
    # signatures and put the list back exactly as it was.
    security list-keychains -d user -s "$keychain" "${original_keychains[@]}"
else
    signing=(--force --sign -)
    print -u2 "warning: signing ad-hoc. macOS may ask for your login password to unlock the vault after this build."
    print -u2 "warning: run scripts/signing-setup.sh once to sign every build with a stable identity."
fi
codesign "${signing[@]}" "$app/Contents/MacOS/tallybook-mcp"
codesign "${signing[@]}" "$app"
if (( stable_signing )); then
    security list-keychains -d user -s "${original_keychains[@]}"
    security lock-keychain "$keychain"
fi
print "Built $app"
