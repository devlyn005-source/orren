#!/bin/zsh
# Builds app/build/Orren.app for Apple silicon and Intel. Needs Apple's free Command Line Tools.
set -e
cd "${0:a:h}"
OUT=build/Orren.app; ID=orren.desktop.companion; FLAGS=(-D SHARED); ARCHS=(arm64 x86_64)
A="$OUT/Contents"
rm -rf "$OUT"; mkdir -p $A/MacOS $A/Resources
T=$(mktemp -d)
for a in $ARCHS; do swiftc -O -swift-version 5 $FLAGS -target $a-apple-macos14 move/*.swift -o $T/$a & done; wait
lipo -create $T/*(N) -output $A/MacOS/Orren
cp ../model/orren_app.usdz $A/Resources/orren.usdz
cp ../sounds/listen.wav ../sounds/done.wav $A/Resources/
[ -f Orren.icns ] && cp Orren.icns $A/Resources/
cat > $A/Info.plist <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Orren</string>
<key>CFBundleIdentifier</key><string>local.orren.desktop</string>
<key>CFBundleExecutable</key><string>Orren</string>
<key>CFBundleIconFile</key><string>Orren</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.5.1</string>
<key>CFBundleVersion</key><string>9</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSCalendarsFullAccessUsageDescription</key><string>Orren shows your next events on his ledge. They stay on this Mac.</string>
<key>NSRemindersFullAccessUsageDescription</key><string>Orren shows reminders on his ledge when they are due. They stay on this Mac.</string>
<key>NSAudioCaptureUsageDescription</key><string>Orren listens for the beat of your music so he can dance to it. Nothing is recorded or sent anywhere.</string>
<key>NSDesktopFolderUsageDescription</key><string>Orren is holding something for you that is kept on your desktop.</string>
<key>NSDocumentsFolderUsageDescription</key><string>Orren is holding something for you that is kept in Documents.</string>
<key>NSDownloadsFolderUsageDescription</key><string>Orren is holding something for you that is kept in Downloads.</string>
<key>NSMicrophoneUsageDescription</key><string>Orren listens only while you hold a conversation with him by tapping the microphone button.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Orren turns what you say into text so he can answer. This happens on your Mac when possible.</string>
</dict></plist>
P
sed -i '' "s/local.orren.desktop/$ID/" $A/Info.plist
codesign --force --sign - "$OUT"
echo built
