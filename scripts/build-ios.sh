#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
SDK=$(xcrun --sdk iphonesimulator --show-sdk-path)
export SDKROOT="$SDK"
OUT="$PWD/.build/ios"
mkdir -p "$OUT/CSQLCipher" "$OUT/TallyBook.app"
cat > "$OUT/CSQLCipher/module.modulemap" <<MAP
module CSQLCipher { header "$PWD/Sources/CSQLCipher/include/sqlite3.h" header "$PWD/Sources/CSQLCipher/include/bridge.h" export * }
MAP
xcrun clang -target arm64-apple-ios18.0-simulator -isysroot "$SDK" -O2 -DNDEBUG -DSQLITE_HAS_CODEC -DSQLCIPHER_CRYPTO_CC -DSQLITE_TEMP_STORE=2 -DSQLITE_THREADSAFE=1 -DSQLITE_ENABLE_FTS5 -DSQLITE_ENABLE_JSON1 -c Sources/CSQLCipher/sqlite3.c -o "$OUT/sqlcipher.o"
xcrun clang -target arm64-apple-ios18.0-simulator -isysroot "$SDK" -I Sources/CSQLCipher/include -c Sources/CSQLCipher/bridge.c -o "$OUT/bridge.o"
xcrun swiftc -sdk "$SDK" -target arm64-apple-ios18.0-simulator -swift-version 5 -I "$OUT/CSQLCipher" -emit-module -emit-library -static -module-name FinanceCore Sources/FinanceCore/*.swift "$OUT/sqlcipher.o" "$OUT/bridge.o" -o "$OUT/libFinanceCore.a" -emit-module-path "$OUT/FinanceCore.swiftmodule"
xcrun swiftc -sdk "$SDK" -target arm64-apple-ios18.0-simulator -swift-version 5 -parse-as-library -I "$OUT" -I "$OUT/CSQLCipher" -L "$OUT" -lFinanceCore -framework Security -framework CoreFoundation -framework PDFKit -framework Vision iOS/*.swift Sources/TallyBookApp/Views/CheckInPanels.swift -o "$OUT/TallyBook.app/TallyBook"
cat > "$OUT/TallyBook.app/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>xyz.tallybook.mobile</string><key>CFBundleName</key><string>Tally Book</string><key>CFBundleExecutable</key><string>TallyBook</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>9</string><key>CFBundleShortVersionString</key><string>1.4.0</string><key>MinimumOSVersion</key><string>18.0</string><key>UIDeviceFamily</key><array><integer>1</integer></array><key>UILaunchScreen</key><dict/><key>NSFaceIDUsageDescription</key><string>Unlock your local financial ledger.</string></dict></plist>
PLIST
xcrun actool iOS/Assets.xcassets --compile "$OUT/TallyBook.app" --app-icon AppIcon \
    --platform iphonesimulator --minimum-deployment-target 18.0 --target-device iphone \
    --output-partial-info-plist "$OUT/asset-info.plist"
/usr/libexec/PlistBuddy -c "Merge '$OUT/asset-info.plist'" "$OUT/TallyBook.app/Info.plist"
codesign --force --sign - "$OUT/TallyBook.app"
