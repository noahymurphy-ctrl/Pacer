#!/bin/zsh
# Builds Pacer.app (with the PacerWidgets appex) from the Swift package.
set -e
cd "$(dirname "$0")/.."

swift build -c release

APP="Pacer.app"
GROUP="22SKPDH8A3.com.noahmurphy.pacer"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Pacer "$APP/Contents/MacOS/Pacer"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>Pacer</string>
    <key>CFBundleIdentifier</key><string>com.noahmurphy.pacer</string>
    <key>CFBundleName</key><string>Pacer</string>
    <key>CFBundleDisplayName</key><string>Pacer</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>ATSApplicationFontsPath</key><string>Fonts</string>
    <key>NSHumanReadableCopyright</key><string>© 2026 Pacer. All rights reserved.</string>
</dict>
</plist>
PLIST

if [ -f "Resources/AppIcon.icns" ]; then
    cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
fi
if [ -d "Resources/Fonts" ]; then
    mkdir -p "$APP/Contents/Resources/Fonts"
    cp Resources/Fonts/*.ttf "$APP/Contents/Resources/Fonts/"
fi

# ---------------------------------------------------------------- widgets appex
APPEX="$APP/Contents/PlugIns/PacerWidgets.appex"
mkdir -p "$APPEX/Contents/MacOS"
cp .build/release/PacerWidgets "$APPEX/Contents/MacOS/PacerWidgets"

cat > "$APPEX/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>PacerWidgets</string>
    <key>CFBundleIdentifier</key><string>com.noahmurphy.pacer.widgets</string>
    <key>CFBundleName</key><string>PacerWidgets</string>
    <key>CFBundleDisplayName</key><string>Pacer Widgets</string>
    <key>CFBundlePackageType</key><string>XPC!</string>
    <key>CFBundleShortVersionString</key><string>2.0</string>
    <key>CFBundleVersion</key><string>2</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.widgetkit-extension</string>
    </dict>
</dict>
</plist>
PLIST

# Entitlements: shared app group; the appex must also be sandboxed.
cat > /tmp/pacer-app.entitlements <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.application-groups</key>
    <array><string>$GROUP</string></array>
</dict>
</plist>
EOF

cat > /tmp/pacer-widget.entitlements <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.app-sandbox</key><true/>
    <key>com.apple.security.application-groups</key>
    <array><string>$GROUP</string></array>
</dict>
</plist>
EOF

# Prefer a stable Apple Development identity so grants survive rebuilds.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}')
SIGN=${IDENTITY:--}
codesign --force --options runtime --entitlements /tmp/pacer-widget.entitlements --sign "$SIGN" "$APPEX"
codesign --force --options runtime --entitlements /tmp/pacer-app.entitlements --sign "$SIGN" "$APP"
echo "Signed with: ${IDENTITY:-ad-hoc}"
echo "Built $APP"
