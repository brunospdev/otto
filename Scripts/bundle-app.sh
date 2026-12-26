#!/usr/bin/env bash
set -euo pipefail
umask 022

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

APP_NAME="Otto"
BUNDLE_ID="io.github.brunospdev.otto"
APP_VERSION="1.0.0"
DO_INSTALL=1

while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-install)
            DO_INSTALL=0
            shift
            ;;
        --version)
            APP_VERSION="$2"
            shift 2
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 1
            ;;
    esac
done

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

ICON_WORK="$(mktemp -d)"
trap 'rm -rf "$ICON_WORK"' EXIT

echo "==> Building ${APP_NAME} (Release)..."
swift build -c release --product "$APP_NAME"
BIN_PATH="$(swift build -c release --show-bin-path)/${APP_NAME}"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod 755 "$MACOS_DIR/$APP_NAME"

echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$ICON_WORK/AppIcon.iconset"
mkdir -p "$ICONSET_DIR"

swift - "$ICONSET_DIR" <<'SWIFT_ICON'
import AppKit
import CoreGraphics
import Foundation

let outDir = CommandLine.arguments[1]
let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    let s = CGFloat(px)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { continue }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let pad = s * 0.08
    let cardRect = CGRect(x: pad, y: pad, width: s - pad * 2, height: s - pad * 2)
    let radius = cardRect.width * 0.225

    // Pure neutral dark charcoal squircle (#2A2A2C -> #1E1E20)
    let bgPath = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
    bgPath.addClip()

    let colors = [
        NSColor(srgbRed: 0x2B / 255.0, green: 0x2B / 255.0, blue: 0x2D / 255.0, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0x1E / 255.0, green: 0x1E / 255.0, blue: 0x20 / 255.0, alpha: 1.0).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
        cg.drawLinearGradient(
            grad,
            start: CGPoint(x: s * 0.5, y: s - pad),
            end: CGPoint(x: s * 0.5, y: pad),
            options: []
        )
    }

    // Subtle 1px outer border
    NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.14).setStroke()
    bgPath.lineWidth = max(1.0, s * 0.016)
    bgPath.stroke()

    let center = NSPoint(x: s * 0.5, y: s * 0.5)
    let ringR = s * 0.27
    let strokeW = max(1.6, s * 0.088)

    // Neutral gauge track (#525255)
    let track = NSBezierPath()
    track.appendArc(withCenter: center, radius: ringR, startAngle: 0, endAngle: 360)
    track.lineWidth = strokeW
    NSColor(srgbRed: 0x52 / 255.0, green: 0x52 / 255.0, blue: 0x55 / 255.0, alpha: 1.0).setStroke()
    track.stroke()

    // Cyan active arc (#0FB8CE)
    let arc = NSBezierPath()
    arc.appendArc(withCenter: center, radius: ringR, startAngle: 90, endAngle: -10, clockwise: true)
    arc.lineWidth = strokeW
    arc.lineCapStyle = .round
    NSColor(srgbRed: 0x0F / 255.0, green: 0xB8 / 255.0, blue: 0xCE / 255.0, alpha: 1.0).setStroke()
    arc.stroke()

    // Subtle orange indicator dot (#F57E14)
    let dotAngle: CGFloat = -48.0 * .pi / 180.0
    let dotCenter = NSPoint(
        x: center.x + cos(dotAngle) * ringR,
        y: center.y + sin(dotAngle) * ringR
    )
    let dotR = max(1.2, s * 0.056)
    let dotRect = NSRect(x: dotCenter.x - dotR, y: dotCenter.y - dotR, width: dotR * 2, height: dotR * 2)
    NSColor(srgbRed: 0xF5 / 255.0, green: 0x7E / 255.0, blue: 0x14 / 255.0, alpha: 1.0).setFill()
    NSBezierPath(ovalIn: dotRect).fill()

    NSGraphicsContext.restoreGraphicsState()

    if let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: "\(outDir)/\(filename)"))
    }
}
SWIFT_ICON

iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>pt-BR</string>
    </array>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>MIT License</string>
</dict>
</plist>
PLIST

printf "APPL????" > "$CONTENTS_DIR/PkgInfo"

echo "==> Signing ${APP_NAME}.app with Hardened Runtime (ad-hoc)..."
codesign --force --deep --options runtime --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

if [[ "$DO_INSTALL" -eq 0 ]]; then
    echo "==> Built and verified (no-install): ${APP_BUNDLE}"
    exit 0
fi

if [[ -w "/Applications" ]]; then
    TARGET_DIR="/Applications"
else
    TARGET_DIR="$HOME/Applications"
    mkdir -p "$TARGET_DIR"
fi

INSTALLED_APP="${TARGET_DIR}/${APP_NAME}.app"
echo "==> Installing to ${INSTALLED_APP}..."
pkill -x "$APP_NAME" 2>/dev/null || true
rm -rf "$INSTALLED_APP"
cp -R "$APP_BUNDLE" "$INSTALLED_APP"
codesign --verify --deep --strict "$INSTALLED_APP"

echo "==> Installed and verified: ${INSTALLED_APP}"
