#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

echo "Building Downloads (Release, dead-stripped, ultra-lean)..."
APP_DIR="build/Downloads.app"
rm -rf "$APP_DIR" "build/Conduit.app" "build/DirectLinkResolver.app"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

ARCH=$(uname -m)
mkdir -p build/core
swiftc -Osize \
    -whole-module-optimization \
    -parse-as-library \
    -emit-module -emit-module-path build/core/DownloadsCore.swiftmodule \
    -module-name DownloadsCore \
    -c Sources/DownloadsCore/*.swift \
    -target "${ARCH}-apple-macos14.0" \
    -o build/core/DownloadsCore.o

swiftc -Osize \
    -whole-module-optimization \
    -Xlinker -dead_strip \
    -target "${ARCH}-apple-macos14.0" \
    -I build/core \
    build/core/DownloadsCore.o \
    Sources/Downloads/*.swift \
    -framework WebKit \
    -framework AppKit \
    -framework SwiftUI \
    -o "$APP_DIR/Contents/MacOS/Downloads"

strip -rSTx "$APP_DIR/Contents/MacOS/Downloads"
chmod +x "$APP_DIR/Contents/MacOS/Downloads"

cat > "$APP_DIR/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>Downloads</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>Downloads</string>
    <key>CFBundleIdentifier</key>
    <string>com.downloads.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Downloads</string>
    <key>CFBundleDisplayName</key>
    <string>Downloads</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.7.0</string>
    <key>CFBundleVersion</key>
    <string>1.7.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>CFBundleDocumentTypes</key>
    <array>
        <dict>
            <key>CFBundleTypeExtensions</key>
            <array>
                <string>dlc</string>
            </array>
            <key>CFBundleTypeName</key>
            <string>Download Link Container</string>
            <key>CFBundleTypeRole</key>
            <string>Viewer</string>
            <key>LSHandlerRank</key>
            <string>Alternate</string>
        </dict>
    </array>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

if [ -d "assets/Downloads.icon" ]; then
    if xcrun --find actool >/dev/null 2>&1; then
        echo "Compiling the Light, Dark, Clear, and Tinted app icon variants..."
        PARTIAL_PLIST="$(mktemp "${APP_DIR}/icon-partial.XXXXXX")"
        xcrun actool "assets/Downloads.icon" \
            --compile "$APP_DIR/Contents/Resources" \
            --platform macosx \
            --minimum-deployment-target 14.0 \
            --app-icon Downloads \
            --compress-pngs \
            --enable-on-demand-resources NO \
            --development-region en \
            --target-device mac \
            --output-partial-info-plist "$PARTIAL_PLIST" \
            --output-format human-readable-text
        /usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" "$APP_DIR/Contents/Info.plist" 2>/dev/null || true
        /usr/libexec/PlistBuddy -c "Delete :CFBundleIconName" "$APP_DIR/Contents/Info.plist" 2>/dev/null || true
        /usr/libexec/PlistBuddy -c "Merge \"$PARTIAL_PLIST\"" "$APP_DIR/Contents/Info.plist"
        rm -f "$PARTIAL_PLIST"
    elif [ "${CI:-}" = "true" ]; then
        echo "Error: Xcode with actool is required to build the dynamic app icon." >&2
        exit 1
    elif [ -f "/Applications/Downloads.app/Contents/Resources/Assets.car" ]; then
        echo "Preserving CI-compiled dynamic icon (Assets.car) from /Applications/Downloads.app..."
        cp "/Applications/Downloads.app/Contents/Resources/Assets.car" "$APP_DIR/Contents/Resources/Assets.car"
        if [ -f "/Applications/Downloads.app/Contents/Resources/Downloads.icns" ]; then
            cp "/Applications/Downloads.app/Contents/Resources/Downloads.icns" "$APP_DIR/Contents/Resources/Downloads.icns"
            /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile Downloads" "$APP_DIR/Contents/Info.plist"
        fi
    else
        echo "Warning: actool is unavailable; using the legacy static icon for this local build." >&2
    fi
fi

# actool emits the compact legacy ICNS fallback alongside Assets.car. Copy the
# larger precompiled icon only when the asset catalog could not provide one.
if [ ! -f "$APP_DIR/Contents/Resources/Downloads.icns" ] && [ -f "AppIcon.icns" ]; then
    cp "AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
echo "Built macOS app bundle at: $(pwd)/$APP_DIR"

if [ -z "${CI:-}" ]; then
    echo "Installing cleanly to /Applications/Downloads.app..."
    rm -rf "/Applications/Downloads.app"
    cp -R "$APP_DIR" "/Applications/Downloads.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Downloads.app" 2>/dev/null || true
    echo "Installed to /Applications/Downloads.app"
fi
