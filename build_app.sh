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

if [ -f "AppIcon.icns" ]; then
    cp "AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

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
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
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

codesign --force --deep --sign - "$APP_DIR"
echo "Built macOS app bundle at: $(pwd)/$APP_DIR"

if [ -z "${CI:-}" ]; then
    echo "🚀 Installing cleanly to /Applications/Conduit.app..."
    rm -rf "/Applications/Conduit.app"
    cp -R "$APP_DIR" "/Applications/Conduit.app"
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/Conduit.app" 2>/dev/null || true
    echo "✨ Installed to /Applications/Conduit.app"
fi
