# NotchDash

在 MacBook 刘海下方显示 Claude Code / Codex 的额度、系统状态和股票指数。

[English](README.en.md)

## 效果

收起时只在刘海旁显示关键数字，和刘海的黑色连成一片：

![收起态](docs/screenshot-collapsed.png)

鼠标移上去展开完整面板：

![展开态](docs/screenshot-expanded.png)

## 功能

- **额度**：Claude Code 与 Codex 的剩余或已用百分比、重置倒计时，按状态变色。额度耗尽时改为显示恢复时间
- **系统状态**：CPU、内存、实时网速、CPU 温度
- **股票指数**：A 股、港股、美股，按涨跌上色，红涨绿跌和绿涨红跌都支持，也可以整个关掉
- **轮播**：收起态可在额度与行情之间轮换，面板宽度保持不变
- **自定义数据源**：显示任意 shell 命令的输出

没装 Claude Code 或 Codex 也能用，只拿它看指数就行。

## 安装

### 下载发布版

1. 从 [Releases](https://github.com/zoglmk/NotchDash/releases) 下载 dmg，双击打开，把 NotchDash 拖进「应用程序」
2. 打开「终端」，粘贴下面这行并回车，然后就能正常打开了

```bash
xattr -dr com.apple.quarantine /Applications/NotchDash.app
```

跳过第 2 步的话，系统会提示「已损坏，无法打开」。文件并没有损坏，原因见[常见问题](#提示已损坏无法打开)。以后每次下载新版都要再运行一次。

Apple 芯片和 Intel 的 Mac 都能用，需要 macOS 13 或更高版本。

### 从源码构建

只需要 Command Line Tools，不必安装完整 Xcode。

```bash
xcode-select --install          # 若尚未安装
git clone https://github.com/zoglmk/NotchDash.git
cd NotchDash
./install.sh                    # 构建并安装到 /Applications
./install.sh --autostart        # 同时注册开机自启
```

从源码构建的版本不会被 Gatekeeper 拦截。

### 打开之后

不需要任何配置，额度、系统状态和股票指数会直接显示出来。首次读取额度时系统可能弹出钥匙串授权窗口，点「允许」即可，程序用它读取 Claude Code 已有的登录态来查额度，不保存也不转发。

其余选项都在右键菜单里：股票指数、轮播、涨跌配色、收起态排布、显示模式。想调得更细，或者不希望联网读凭据，见[配置与进阶](docs/configuration.md)。

## 常见问题

### 提示「已损坏，无法打开」

本项目未做 Apple 签名和公证（需要每年 99 美元的开发者账号），从网络下载的版本会被 Gatekeeper 拦截。文件本身没有损坏。

运行[安装步骤](#下载发布版)里的那行命令即可，它的作用是去掉系统给下载文件加的隔离标记。

不想用命令行也可以走系统设置：双击应用，在提示框中点「完成」，打开「系统设置」→「隐私与安全性」，向下滚动到「安全性」一节，点击「仍要打开」，再次确认。

macOS 15 起，右键点击图标选「打开」的老办法已失效。

### Claude Code 显示「等待刷新状态栏」

两条通道都没取到数据。在「终端」里运行下面这行看失败原因：

```bash
/Applications/NotchDash.app/Contents/MacOS/NotchDash --probe-oauth
```

通常是钥匙串授权被拒绝或登录态已过期，重新登录 Claude Code 即可。如果关掉了 `oauth_fallback`，则必须配置 statusline，见[配置与进阶](docs/configuration.md)。

刚打开 Claude Code 还没发过消息时也会这样，发一条就有了。

### 面板遮挡菜单栏图标

菜单栏图标从右向左排，右侧排满后会跳过刘海在左侧继续排，所以左侧也可能和面板打架。在 `⋯` 菜单的「收起态排布」里切换：

| 排布 | 说明 |
|---|---|
| 全部靠左（默认） | 面板只向刘海左侧伸出，不占用右侧 |
| 刘海正下方 | 完全不占菜单栏那一行，但会遮住窗口顶部约 21pt |

左侧被图标占满时切到正下方即可，那个位置不会和任何图标冲突。

### 如何退出

在面板上右键，或展开后点右上角 `⋯`，选「退出 NotchDash」。也可以执行 `pkill -f NotchDash`。

## 卸载

**下载 dmg 安装的**：在面板上右键，选「退出 NotchDash」，再到「应用程序」里把 NotchDash 拖进废纸篓。如果按[配置与进阶](docs/configuration.md)改过 Claude Code 的状态栏，先把 `~/.claude/settings.json` 里的 `command` 改回原来的值，否则终端里的状态栏会失效。

**从源码安装的**：在项目目录里运行下面的脚本。它会停止进程、移除应用和开机自启，并还原 `~/.claude/settings.json` 中的状态栏配置。

```bash
./uninstall.sh
```

两种方式都会保留配置与缓存。以后不再用的话，可以一并删掉：

```bash
rm -rf ~/.notchdash
```

## 更多

- [配置与进阶](docs/configuration.md)：配置字段、股票代码、statusline 通道、数据来源与隐私、调试命令
- 要求 macOS 13 或更高版本，无刘海的机型也能用，面板显示在屏幕顶部居中

## 许可

MIT
