#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

echo "Building Conduit (Release, dead-stripped, ultra-lean)..."
APP_DIR="build/Conduit.app"
rm -rf "$APP_DIR" "build/DirectLinkResolver.app"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

ARCH=$(uname -m)
swiftc -O \
    -Xlinker -dead_strip \
    -target "${ARCH}-apple-macos14.0" \
    Sources/DirectLinkResolver/*.swift \
    -framework WebKit \
    -framework AppKit \
    -framework SwiftUI \
    -o "$APP_DIR/Contents/MacOS/Conduit"

strip -rSTx "$APP_DIR/Contents/MacOS/Conduit"
chmod +x "$APP_DIR/Contents/MacOS/Conduit"

cat > "$APP_DIR/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Conduit</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>Conduit</string>
    <key>CFBundleIdentifier</key>
    <string>com.conduit.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Conduit</string>
    <key>CFBundleDisplayName</key>
    <string>Conduit</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.4</string>
    <key>CFBundleVersion</key>
    <string>4</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

if [ -d "assets/Conduit.icon" ]; then
    if xcrun --find actool >/dev/null 2>&1; then
        echo "Compiling the Light, Dark, Clear, and Tinted app icon variants..."
        PARTIAL_PLIST="$(mktemp "${APP_DIR}/icon-partial.XXXXXX")"
        xcrun actool "assets/Conduit.icon" \
            --compile "$APP_DIR/Contents/Resources" \
            --platform macosx \
            --minimum-deployment-target 14.0 \
            --app-icon Conduit \
            --enable-on-demand-resources NO \
            --development-region en \
            --target-device mac \
            --output-partial-info-plist "$PARTIAL_PLIST" \
            --output-format human-readable-text
        python3 - "$PARTIAL_PLIST" "$APP_DIR/Contents/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    additions = plistlib.load(f)
with open(sys.argv[2], "rb") as f:
    info = plistlib.load(f)
info.update(additions)
with open(sys.argv[2], "wb") as f:
    plistlib.dump(info, f)
PY
        rm -f "$PARTIAL_PLIST"
    elif [ "${CI:-}" = "true" ]; then
        echo "Error: Xcode with actool is required to build the dynamic app icon." >&2
        exit 1
    elif [ -f "/Applications/Conduit.app/Contents/Resources/Assets.car" ]; then
        echo "Preserving CI-compiled dynamic icon (Assets.car) from /Applications/Conduit.app..."
        cp "/Applications/Conduit.app/Contents/Resources/Assets.car" "$APP_DIR/Contents/Resources/Assets.car"
        if [ -f "/Applications/Conduit.app/Contents/Resources/Conduit.icns" ]; then
            cp "/Applications/Conduit.app/Contents/Resources/Conduit.icns" "$APP_DIR/Contents/Resources/Conduit.icns"
            /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile Conduit" "$APP_DIR/Contents/Info.plist"
        fi
    else
        echo "Warning: actool is unavailable; using the legacy static icon for this local build." >&2
    fi
fi

# actool emits the compact legacy ICNS fallback alongside Assets.car. Copy the
# larger precompiled icon only when the asset catalog could not provide one.
if [ ! -f "$APP_DIR/Contents/Resources/Conduit.icns" ] && [ -f "AppIcon.icns" ]; then
    cp "AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
echo "Built macOS app bundle at: $(pwd)/$APP_DIR"

if [ -z "${CI:-}" ]; then
    echo "🚀 Installing cleanly to /Applications/Conduit.app..."
    rm -rf "/Applications/Conduit.app"
    cp -R "$APP_DIR" "/Applications/Conduit.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Conduit.app" 2>/dev/null || true
    echo "✨ Installed to /Applications/Conduit.app"
fi
