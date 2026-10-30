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
codesign --force --sign - "$app/Contents/MacOS/hearth-mcp"
codesign --force --sign - "$app"
print "Built $app"
