#!/bin/bash
# NotchDash 构建脚本：只用 Command Line Tools，不需要完整 Xcode
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="NotchDash"
# 版本号只在这里改。release.sh 打包时从构建出的 Info.plist 里读，不另写一份
VERSION="0.2.7"
# 支持的最低系统。编译参数和 Info.plist 都用它：不传给编译器的话，它会按本机系统来，
# 打出的程序在系统更旧的机器上打不开
MIN_MACOS="13.0"
# 要编译的架构，默认只编译本机的。release.sh 会传 "arm64 x86_64" 打通用版
ARCHS="${ARCHS:-$(uname -m)}"
BUILD_DIR="build"
APP="$BUILD_DIR/$APP_NAME.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# 收集所有源文件（Providers 子目录可能为空，用 find 避免 glob 报错）
SOURCES=$(find Sources -name "*.swift" | sort | tr '\n' ' ')
echo "编译源文件: $(echo $SOURCES | wc -w | tr -d ' ') 个"

SLICES=$(mktemp -d)
trap 'rm -rf "$SLICES"' EXIT

# 各架构同时编译，再合成一个文件
pids=()
for arch in $ARCHS; do
  swiftc -swift-version 5 -O -target "$arch-apple-macos$MIN_MACOS" \
    -framework AppKit -framework SwiftUI -framework IOKit \
    -o "$SLICES/$arch" \
    $SOURCES &
  pids+=($!)
done
for pid in "${pids[@]}"; do wait "$pid"; done
lipo -create "$SLICES"/* -output "$APP/Contents/MacOS/$APP_NAME"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>app.notchdash.NotchDash</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>9</string>
  <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
  <!-- 纯后台 App：不进 Dock、不抢焦点 -->
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# 图标和状态栏转发脚本。必须在签名之前拷进去，否则签名不覆盖后加的文件。
# 脚本随应用一起发，只下载了 dmg、没有源码的人也能用本地通道
cp Resources/AppIcon.icns scripts/statusline.sh "$APP/Contents/Resources/"

# 本地临时签名，避免每次运行被 Gatekeeper 拦
codesign --force --deep --sign - "$APP" 2>/dev/null || echo "⚠️  签名跳过（不影响本地运行）"

echo "✅ 构建完成: $APP"
