#!/bin/bash
# NotchDash 安装脚本
#   ./install.sh              构建并安装到 ~/Applications
#   ./install.sh --autostart  再注册开机自启
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="NotchDash"

# 优先装到 /Applications：Launchpad、Spotlight 和 Finder 侧边栏的「应用程序」
# 指的都是这里。~/Applications 虽然不需要权限，但侧边栏默认不显示，容易找不到。
# 传 --user 可强制装到用户目录。
if [ "${1:-}" = "--user" ] || [ ! -w /Applications ]; then
  DEST_DIR="$HOME/Applications"
  mkdir -p "$DEST_DIR"
else
  DEST_DIR="/Applications"
fi
DEST="$DEST_DIR/$APP_NAME.app"
PLIST="$HOME/Library/LaunchAgents/app.notchdash.NotchDash.plist"

# 清掉构建产物：装到 $DEST 之后留着它，Spotlight 会搜出两个同名 App。
# 放在 trap 里而不是脚本末尾，是因为 set -e 下中途任何一步失败都会直接退出，
# 末尾的清理就跑不到了。只跑 build.sh 不装的话产物会保留，不影响单独构建调试。
trap 'rm -rf "build/$APP_NAME.app"' EXIT

echo "① 构建"
./build.sh

echo "② 安装到 $DEST"
mkdir -p "$DEST_DIR"
# 正在运行就先停掉，否则复制会失败
pkill -f "$DEST/Contents/MacOS/$APP_NAME" 2>/dev/null || true
# pkill 只发信号不等退出。旧进程还没死透时就 open，系统会把请求发给这个
# 将死的进程，报 -600（找不到进程）。等它真正退出再往下走，最多等 5 秒。
for _ in $(seq 50); do
  pgrep -f "$DEST/Contents/MacOS/$APP_NAME" >/dev/null || break
  sleep 0.1
done
rm -rf "$DEST"
cp -R "build/$APP_NAME.app" "$DEST"

if [ "${1:-}" = "--autostart" ] || [ "${2:-}" = "--autostart" ]; then
  echo "③ 注册开机自启"
  mkdir -p "$(dirname "$PLIST")"
  cat > "$PLIST" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>app.notchdash.NotchDash</string>
  <key>ProgramArguments</key>
  <array><string>$DEST/Contents/MacOS/$APP_NAME</string></array>
  <key>RunAtLoad</key><true/>
  <!-- 只在异常退出时拉起；从右键菜单正常退出就不再重启 -->
  <key>KeepAlive</key>
  <dict><key>SuccessfulExit</key><false/></dict>
</dict>
</plist>
PLIST_EOF
  launchctl bootout "gui/$UID/app.notchdash.NotchDash" 2>/dev/null || true
  launchctl bootstrap "gui/$UID" "$PLIST"
  echo "   已注册，开机自动启动"
else
  echo "③ 跳过开机自启（要的话加 --autostart）"
  # 进程退出后，系统的应用登记可能还要一会儿才更新，open 仍可能偶发 -600，再试两次
  launched=0
  for _ in 1 2 3; do
    if open "$DEST"; then launched=1; break; fi
    sleep 1
  done
  if [ "$launched" != 1 ]; then
    echo "❌ 已安装到 ${DEST}，但自动启动失败，请手动打开" >&2
    exit 1
  fi
fi

echo
echo "✅ 完成。右键点击刘海下方的面板可以刷新、改配置、退出。"
