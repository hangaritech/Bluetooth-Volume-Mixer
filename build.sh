#!/usr/bin/env bash
set -euo pipefail

APP_NAME="Bluetooth Volume Mixer"
BUNDLE_ID="com.local.BluetoothVolumeMixer"
EXECUTABLE="BluetoothVolumeMixer"
APP_DIR="/Applications/${APP_NAME}.app"
PLIST_PATH="$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

echo "Building ${APP_NAME}..."

launchctl bootout "gui/$(id -u)" "$PLIST_PATH" 2>/dev/null || true
pkill -f "${APP_DIR}/Contents/MacOS/${EXECUTABLE}" 2>/dev/null || true

rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.3.1</string>
    <key>CFBundleVersion</key>
    <string>5</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Generate app icon
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"

swift - "$ICONSET" << 'SWIFT'
import Cocoa

let dir = CommandLine.arguments[1]

func renderIcon(size: Int, path: String) {
    let s = CGFloat(size)
    let img = NSImage(size: NSSize(width: s, height: s))
    img.lockFocus()
    let rect = NSRect(x: s * 0.08, y: s * 0.08, width: s * 0.84, height: s * 0.84)
    let pathObj = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    let grad = NSGradient(
        starting: NSColor(calibratedRed: 0.12, green: 0.45, blue: 0.98, alpha: 1.0),
        ending: NSColor(calibratedRed: 0.05, green: 0.22, blue: 0.65, alpha: 1.0)
    )!
    grad.draw(in: pathObj, angle: -90)

    if let sym = NSImage(systemSymbolName: "headphones", accessibilityDescription: nil) {
        let cfg = NSImage.SymbolConfiguration(pointSize: s * 0.44, weight: .semibold)
        let styled = sym.withSymbolConfiguration(cfg)!
        let tint = NSImage(size: styled.size)
        tint.lockFocus()
        NSColor.white.set()
        let symRect = NSRect(origin: .zero, size: styled.size)
        styled.draw(in: symRect)
        symRect.fill(using: .sourceAtop)
        tint.unlockFocus()
        let drawOrigin = NSPoint(x: (s - styled.size.width) / 2, y: (s - styled.size.height) / 2)
        tint.draw(at: drawOrigin, from: .zero, operation: .sourceOver, fraction: 1.0)
    }
    img.unlockFocus()
    if let tiff = img.tiffRepresentation,
       let rep = NSBitmapImageRep(data: tiff),
       let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: path))
    }
}

for sz in [16, 32, 128, 256, 512] {
    renderIcon(size: sz, path: "\(dir)/icon_\(sz)x\(sz).png")
    renderIcon(size: sz * 2, path: "\(dir)/icon_\(sz)x\(sz)@2x.png")
}
SWIFT

iconutil -c icns "$ICONSET" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"

# Compile binary
swiftc -O "${SCRIPT_DIR}/Sources/main.swift" \
    -o "$APP_DIR/Contents/MacOS/${EXECUTABLE}" \
    -framework Cocoa \
    -framework SwiftUI \
    -framework CoreAudio \
    -framework AudioToolbox

codesign --force --deep --sign - "$APP_DIR"

# Keep icon visible next to Wi-Fi (avoid hiding behind MacBook notch)
if ! defaults read "$BUNDLE_ID" "NSStatusItem Preferred Position BTVolumeMixerStatusItem" >/dev/null 2>&1; then
    defaults write "$BUNDLE_ID" "NSStatusItem Preferred Position BTVolumeMixerStatusItem" -float 360
fi

# Install LaunchAgent so it stays in the menu bar on login
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST_PATH" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${BUNDLE_ID}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${APP_DIR}/Contents/MacOS/${EXECUTABLE}</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <false/>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"
echo "Installed and launched ${APP_DIR}."
