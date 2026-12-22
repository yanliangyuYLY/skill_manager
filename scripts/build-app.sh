#!/bin/bash
# Created by a

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DO_INSTALL=0
DO_OPEN=0

usage() {
  echo "Usage: scripts/build-app.sh [--install] [--open]" >&2
  exit 1
}

for arg in "$@"; do
  case "$arg" in
    --install) DO_INSTALL=1 ;;
    --open) DO_OPEN=1 ;;
    -h|--help) usage ;;
    *) usage ;;
  esac
done

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Volumes/open/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Volumes/open/Xcode.app/Contents/Developer"
fi

BUILD_ARGS=(-c release --arch arm64 --arch x86_64)
xcrun swift build "${BUILD_ARGS[@]}"
BIN_DIR="$(xcrun swift build "${BUILD_ARGS[@]}" --show-bin-path)"
BIN="${BIN_DIR}/SkillManager"
if [[ ! -x "$BIN" ]]; then
  echo "找不到 Release 可执行文件：$BIN" >&2
  exit 1
fi

APP="${ROOT}/build/SkillManager.app"
rm -rf "$APP"
mkdir -p "${APP}/Contents/MacOS" "${APP}/Contents/Resources"
cp "$BIN" "${APP}/Contents/MacOS/SkillManager"
chmod +x "${APP}/Contents/MacOS/SkillManager"

cat > "${APP}/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>com.a.SkillManager</string>
	<key>CFBundleName</key>
	<string>SkillManager</string>
	<key>CFBundleDisplayName</key>
	<string>Skill Manager</string>
	<key>CFBundleExecutable</key>
	<string>SkillManager</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>0.7.0</string>
	<key>CFBundleVersion</key>
	<string>7</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSPrincipalClass</key>
	<string>NSApplication</string>
</dict>
</plist>
PLIST

ICON_SRC="${ROOT}/Resources/AppIcon.png"
if [[ ! -f "$ICON_SRC" ]]; then
  echo "找不到应用图标原图：$ICON_SRC" >&2
  exit 1
fi

TMP="$(mktemp -d)"
cleanup() {
  rm -rf "$TMP"
}
trap cleanup EXIT

cat > "${TMP}/GenerateAppIcon.swift" << 'SWIFT'
import AppKit

@main
enum GenerateAppIcon {
    static func main() {
        guard CommandLine.arguments.count >= 3 else {
            FileHandle.standardError.write(Data("用法：GenerateAppIcon <source-image> <iconset-dir>\n".utf8))
            exit(1)
        }
        let sourceURL = URL(fileURLWithPath: CommandLine.arguments[1])
        let iconsetURL = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        do {
            guard let sourceImage = NSImage(contentsOf: sourceURL) else {
                throw NSError(domain: "GenerateAppIcon", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "无法读取图标原图：\(sourceURL.path)",
                ])
            }
            try render(sourceImage: sourceImage, iconset: iconsetURL)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    private static func render(sourceImage: NSImage, iconset: URL) throws {
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        let sizes = [
            ("icon_16x16.png", 16),
            ("icon_16x16@2x.png", 32),
            ("icon_32x32.png", 32),
            ("icon_32x32@2x.png", 64),
            ("icon_128x128.png", 128),
            ("icon_128x128@2x.png", 256),
            ("icon_256x256.png", 256),
            ("icon_256x256@2x.png", 512),
            ("icon_512x512.png", 512),
            ("icon_512x512@2x.png", 1024),
        ]
        for (name, pixels) in sizes {
            let data = try pngData(sourceImage: sourceImage, pixelSize: pixels)
            try data.write(to: iconset.appendingPathComponent(name))
        }
    }

    private static func pngData(sourceImage: NSImage, pixelSize: Int) throws -> Data {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "GenerateAppIcon", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "无法创建 \(pixelSize)px 位图",
            ])
        }
        rep.size = NSSize(width: pixelSize, height: pixelSize)
        NSGraphicsContext.saveGraphicsState()
        let context = NSGraphicsContext(bitmapImageRep: rep)
        context?.imageInterpolation = .high
        NSGraphicsContext.current = context
        drawIcon(sourceImage: sourceImage, in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "GenerateAppIcon", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "无法编码 \(pixelSize)px PNG",
            ])
        }
        return data
    }

    /// 按 macOS 标准图标留白（约 82.4% 主体）与圆角规范裁切原图，并补充柔和投影与细高光边。
    private static func drawIcon(sourceImage: NSImage, in rect: NSRect) {
        let inset = rect.insetBy(dx: rect.width * 0.088, dy: rect.height * 0.088)
        let cornerRadius = inset.width * 0.2237
        let clipPath = NSBezierPath(roundedRect: inset, xRadius: cornerRadius, yRadius: cornerRadius)

        // 先绘制底部柔和阴影
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -rect.height * 0.012)
        shadow.shadowBlurRadius = rect.width * 0.025
        shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.28)
        shadow.set()
        NSColor(calibratedWhite: 1, alpha: 1).setFill()
        clipPath.fill()
        NSGraphicsContext.restoreGraphicsState()

        // 在圆角裁剪区内按 Aspect Fill 居中绘制原图
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()
        let srcSize = sourceImage.size
        let scale = max(inset.width / max(srcSize.width, 1), inset.height / max(srcSize.height, 1))
        let drawWidth = srcSize.width * scale
        let drawHeight = srcSize.height * scale
        let drawRect = NSRect(
            x: inset.midX - drawWidth / 2,
            y: inset.midY - drawHeight / 2,
            width: drawWidth,
            height: drawHeight
        )
        sourceImage.draw(
            in: drawRect,
            from: NSRect(origin: .zero, size: srcSize),
            operation: .sourceOver,
            fraction: 1
        )
        NSGraphicsContext.restoreGraphicsState()

        // 细微半透明内高光描边，提升深浅色 Dock 边缘清晰度
        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()
        NSColor(calibratedWhite: 1, alpha: 0.22).setStroke()
        clipPath.lineWidth = max(1, rect.width * 0.005)
        clipPath.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
}
SWIFT

xcrun swiftc -parse-as-library -framework AppKit -o "${TMP}/GenerateAppIcon" "${TMP}/GenerateAppIcon.swift"
mkdir -p "${TMP}/AppIcon.iconset"
"${TMP}/GenerateAppIcon" "$ICON_SRC" "${TMP}/AppIcon.iconset"
iconutil -c icns "${TMP}/AppIcon.iconset" -o "${APP}/Contents/Resources/AppIcon.icns"
if [[ ! -s "${APP}/Contents/Resources/AppIcon.icns" ]]; then
  echo "AppIcon.icns 没有生成" >&2
  exit 1
fi

# 本地 ad-hoc 签名，不附加 App Sandbox entitlements。
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

if [[ "$DO_INSTALL" -eq 1 ]]; then
  DEST="/Applications/SkillManager.app"
  rm -rf "$DEST"
  ditto "$APP" "$DEST"
  codesign --verify --deep --strict "$DEST"
fi

if [[ "$DO_OPEN" -eq 1 ]]; then
  if [[ "$DO_INSTALL" -eq 1 ]]; then
    open "/Applications/SkillManager.app"
  else
    open "$APP"
  fi
fi

echo "已生成 ${APP}"
