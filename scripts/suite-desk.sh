#!/bin/zsh
# Builds Suite Desk, the stand-in app for the task suite's multi-step tasks, as an app bundle:
#   scripts/suite-desk.sh            -> .build/Suite Desk.app
# Then run the suite with CHIRKUT_SUITE_DESK pointing at it (see TaskSuiteRunner.swift).
# Development only: never shipped, signed ad hoc.
set -euo pipefail
cd "${0:A:h}/.."
swift build -q --product suite-desk
bin="$(swift build --show-bin-path)/suite-desk"
app=".build/Suite Desk.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/suite-desk"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>app.chirkut.SuiteDesk</string>
  <key>CFBundleName</key><string>Suite Desk</string>
  <key>CFBundleDisplayName</key><string>Suite Desk</string>
  <key>CFBundleExecutable</key><string>suite-desk</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict></plist>
PLIST
codesign -s - --force "$app" >/dev/null 2>&1
echo "$PWD/$app"
