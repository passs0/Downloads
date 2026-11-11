#!/bin/zsh
set -e

cd "$(dirname "$0")"

echo "Building Conduit (Release)..."
swift build -c release

APP_DIR="build/Conduit.app"
rm -rf "$APP_DIR" "build/DirectLinkResolver.app"
mkdir -p "$APP_DIR/Contents/MacOS"
mkdir -p "$APP_DIR/Contents/Resources"

cp ".build/release/DirectLinkResolver" "$APP_DIR/Contents/MacOS/Conduit"
chmod +x "$APP_DIR/Contents/MacOS/Conduit"

if [ -f "AppIcon.icns" ]; then
    cp "AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

if [ -d "assets/Conduit.icon.xcassets" ] && xcrun actool --version >/dev/null 2>&1; then
    echo "🎨 Compiling dynamic multi-appearance iconstack into Assets.car..."
    xcrun actool "assets/Conduit.icon.xcassets" \
        --compile "$APP_DIR/Contents/Resources" \
        --platform macosx \
        --minimum-deployment-target 14.0 \
        --app-icon Conduit \
        --output-partial-info-plist /tmp/conduit_partial.plist \
        --output-format human-readable-text || true
fi

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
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
EOF

codesign --force --deep --sign - "$APP_DIR"
echo "Built macOS app bundle at: $(pwd)/$APP_DIR"
