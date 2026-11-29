#!/bin/sh
# Turns icon-source.png (a full-bleed 1024x1024 square) into AppIcon.icns:
# rounds the corners, adds the standard macOS margin, and renders every size.
set -e
cd "$(dirname "$0")"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/mask.swift" <<'EOF'
import AppKit
let args = CommandLine.arguments
let source = NSImage(contentsOfFile: args[1])!
let size = 1024, inset: CGFloat = 100, radius: CGFloat = 185
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: size, height: size)
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let rect = NSRect(x: inset, y: inset, width: CGFloat(size) - inset * 2, height: CGFloat(size) - inset * 2)
NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
NSGraphicsContext.current?.imageInterpolation = .high
source.draw(in: rect, from: .zero, operation: .copy, fraction: 1)
NSGraphicsContext.current?.flushGraphics()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[2]))
EOF
swiftc -O -o "$TMP/mask" "$TMP/mask.swift"
"$TMP/mask" icon-source.png "$TMP/base.png"

SET="$TMP/AppIcon.iconset"
mkdir "$SET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$TMP/base.png" --out "$SET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d "$TMP/base.png" --out "$SET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$SET" -o AppIcon.icns
cp "$SET/icon_256x256.png" preview.png
echo "Built AppIcon.icns"
