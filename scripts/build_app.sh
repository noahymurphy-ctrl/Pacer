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
    <!-- Without these four keys TCC never shows a prompt: EventKit's
         requestFullAccessTo*() fails immediately and the Agenda/Tasks widgets
         stay empty with calAccess/remAccess false. The Full* variants cover
         the modern API; the plain ones are the pre-Sonoma fallback. -->
    <key>NSCalendarsFullAccessUsageDescription</key><string>Pacer shows today's schedule on your desktop Agenda widget.</string>
    <key>NSRemindersFullAccessUsageDescription</key><string>Pacer shows your open reminders on the Tasks widget and checks them off when you click them.</string>
    <key>NSCalendarsUsageDescription</key><string>Pacer shows today's schedule on your desktop Agenda widget.</string>
    <key>NSRemindersUsageDescription</key><string>Pacer shows your open reminders on the Tasks widget and checks them off when you click them.</string>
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
# The appex MUST come from xcodebuild, not `swift build`. The widgets declare an
# AppIntent (CompleteReminderIntent), and only Xcode runs
# appintentsmetadataprocessor to emit Contents/Resources/Metadata.appintents.
# Without that bundle the extension process dies the instant chronod calls
# getTimelines, and every widget renders black with no data.
xcodebuild -project WidgetProj/PacerWidgets.xcodeproj -scheme PacerWidgets \
    -configuration Release -derivedDataPath WidgetProj/build \
    -quiet CODE_SIGNING_ALLOWED=NO

BUILT_APPEX="WidgetProj/build/Build/Products/Release/PacerWidgets.appex"
if [ ! -d "$BUILT_APPEX/Contents/Resources/Metadata.appintents" ]; then
    echo "error: $BUILT_APPEX is missing Metadata.appintents — widgets would render black" >&2
    exit 1
fi

APPEX="$APP/Contents/PlugIns/PacerWidgets.appex"
mkdir -p "$APP/Contents/PlugIns"
cp -R "$BUILT_APPEX" "$APPEX"
rm -rf "$APPEX/Contents/_CodeSignature"

# Entitlements: shared app group; the appex must also be sandboxed.
# We sign with --options runtime. Under the hardened runtime, EventKit requests
# for a resource we don't hold the matching entitlement for are denied outright:
# requestFullAccessToEvents() returns immediately with "Access request result: 2"
# and the user never sees a prompt. Usage strings in Info.plist are necessary but
# not sufficient. Note: AMFI's entitlement parser rejects XML comments, so this
# explanation has to live out here rather than inside the plist.
cat > /tmp/pacer-app.entitlements <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.application-groups</key>
    <array><string>$GROUP</string></array>
    <key>com.apple.security.personal-information.calendars</key><true/>
    <key>com.apple.security.personal-information.reminders</key><true/>
</dict>
</plist>
EOF

# The appex reads the snapshot from the real home directory, which the sandbox
# only permits via the temporary path exception in scripts/widget.entitlements —
# use that file rather than a reduced inline copy.

# Prefer a stable Apple Development identity so grants survive rebuilds.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/{print $2; exit}')
SIGN=${IDENTITY:--}
codesign --force --options runtime --entitlements scripts/widget.entitlements --sign "$SIGN" "$APPEX"
codesign --force --options runtime --entitlements /tmp/pacer-app.entitlements --sign "$SIGN" "$APP"
echo "Signed with: ${IDENTITY:-ad-hoc}"
echo "Built $APP"
