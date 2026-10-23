#!/bin/bash
# 打一个可分发的压缩包
#   ./release.sh
# 版本号在 build.sh 里改，这里不用传
set -euo pipefail
cd "$(dirname "$0")"

if [ $# -gt 0 ]; then
  echo "❌ 不再接受版本号参数，请改 build.sh 里的 VERSION" >&2
  exit 1
fi

OUT="dist"
APP_NAME="NotchDash"

# 打包完就清掉构建产物，理由同 install.sh：留着会让 Spotlight 搜出
# 两个同名 App，分不清哪个是装好在跑的那份。
# 用 trap 是为了中途失败也能清掉；存绝对路径是因为下面会 cd 进 dist，
# 要是在那里失败退出，相对路径就指错地方了。
BUILT_APP="$PWD/build/$APP_NAME.app"
trap 'rm -rf "$BUILT_APP"' EXIT

echo "① 构建"
./build.sh
# 从构建结果里读版本号：压缩包名和应用里显示的版本就不会对不上
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" \
          "$BUILT_APP/Contents/Info.plist")
echo "   版本 v$VERSION"

echo "② 打包"
rm -rf "$OUT"
mkdir -p "$OUT"
# 用 ditto 而不是 zip：能保住 .app 的符号链接和扩展属性
ditto -c -k --sequesterRsrc --keepParent \
      "build/$APP_NAME.app" "$OUT/$APP_NAME-$VERSION.zip"

cd "$OUT"
shasum -a 256 "$APP_NAME-$VERSION.zip" > "$APP_NAME-$VERSION.zip.sha256"
cd ..

SIZE=$(du -h "$OUT/$APP_NAME-$VERSION.zip" | cut -f1)
echo
echo "✅ $OUT/$APP_NAME-$VERSION.zip  ($SIZE)"
echo "   $(cat "$OUT/$APP_NAME-$VERSION.zip.sha256")"
echo
cat <<NOTE
下一步：把 zip 和 sha256 一起传到 GitHub Release。

⚠️ 这个包没有 Apple 签名和公证，别人下载后会被 Gatekeeper 拦下。
   Release 说明里必须写上解除隔离的命令，否则对方只会看到
   「已损坏，无法打开」这种误导性的提示：

     xattr -dr com.apple.quarantine /Applications/NotchDash.app

   要彻底免掉这一步，得有 Apple 开发者账号（99 美元/年）做签名和公证。
NOTE
