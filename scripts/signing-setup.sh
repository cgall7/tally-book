#!/bin/zsh
# Creates the stable, self-signed code-signing identity Tally Book's builds use.
#
# Why this exists: scripts/build.sh used to sign ad-hoc (`codesign --sign -`),
# which gives the app a new code hash on every rebuild. macOS binds a Keychain
# item's access control list to the code that created it, so every rebuild made
# the login keychain ask for your password again before the vault key could be
# read. Signing every build with one stable identity fixes that: the code's
# designated requirement stops changing.
#
# The identity lives in its own keychain file, not the login keychain, so
# signing needs no password and never interrupts a build:
#
#   ~/Library/Application Support/TallyBook/Signing/tallybook-signing.keychain-db
#
# This is a local development identity. It is not trusted by anyone else, it
# cannot notarize anything, and it protects nothing on its own — the vault key
# is still guarded by macOS device authentication.
set -euo pipefail

identity="Tally Book Local Signing"
directory="$HOME/Library/Application Support/TallyBook/Signing"
keychain="$directory/tallybook-signing.keychain-db"

if [[ -f "$keychain" ]] && security find-identity -v -p codesigning "$keychain" 2>/dev/null | grep -q "$identity"; then
    print "Signing identity already present: $identity"
    exit 0
fi

umask 077
mkdir -p "$directory"
chmod 700 "$directory"

work=$(mktemp -d "${TMPDIR:-/tmp}/tallybook-signing.XXXXXX")
trap 'rm -rf "$work"' EXIT

print "Creating $identity…"
openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -keyout "$work/key.pem" -out "$work/cert.pem" \
    -subj "/CN=$identity" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" >/dev/null 2>&1
# A non-empty passphrase for the intermediate PKCS#12 file: macOS refuses an
# empty one with "MAC verification failed". It is deleted a few lines later.
openssl pkcs12 -export -legacy -out "$work/identity.p12" \
    -inkey "$work/key.pem" -in "$work/cert.pem" \
    -name "$identity" -passout pass:tallybook >/dev/null 2>&1

# An empty password here is deliberate: the keychain only holds a throwaway
# self-signed identity and must be usable from a non-interactive build.
if [[ -f "$keychain" ]]; then security delete-keychain "$keychain" 2>/dev/null || true; fi
security create-keychain -p "" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "" "$keychain"
security import "$work/identity.p12" -k "$keychain" -P "tallybook" \
    -T /usr/bin/codesign -T /usr/bin/security >/dev/null
# A self-signed certificate is untrusted until you say otherwise, and codesign
# will not use an untrusted identity. This grants trust for this one local
# certificate in your user trust settings; undo with:
#   security find-certificate -p -c "Tally Book Local Signing" <keychain> > cert.pem
#   security remove-trusted-cert cert.pem
security add-trusted-cert -r trustRoot -k "$keychain" "$work/cert.pem"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$keychain" >/dev/null
chmod 600 "$keychain"
security lock-keychain "$keychain"

print "Created $identity in $keychain"
print "scripts/build.sh will use it automatically from now on."
