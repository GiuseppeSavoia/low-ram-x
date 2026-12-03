#!/bin/zsh
# Compila MiniX e crea build/MiniX.app
set -euo pipefail
cd "$(dirname "$0")"
APP=build/MiniX.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp icon/MiniX.icns "$APP/Contents/Resources/"
swiftc -O -swift-version 5 -target arm64-apple-macos13.0 \
  -framework AppKit -framework WebKit \
  Sources/main.swift -o "$APP/Contents/MacOS/MiniX"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MiniX</string>
  <key>CFBundleIdentifier</key><string>local.minix</string>
  <key>CFBundleIconFile</key><string>MiniX</string>
  <key>CFBundleName</key><string>MiniX</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
echo "OK: $PWD/$APP"
