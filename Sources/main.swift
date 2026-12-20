import AppKit
import ApplicationServices
import SwiftUI

// ── 命令行模式：不启动界面，处理完直接退出 ──
let args = CommandLine.arguments
if args.contains("--statusline-tee") {
    StatuslineTee.run()
    exit(0)
}
if args.contains("--probe-oauth") {
    Probe.runOAuthOnly()
    exit(0)
}
if args.contains("--probe") {
    Probe.run()
    exit(0)
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)   // 纯后台 App，不进 Dock、不抢焦点

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NotchWindow?
    private let model = AppModel()
    /// 最近一次用到的刘海宽度。投屏镜像时系统报告没有刘海，靠它保持和本机同样的形状
    private var notchWidth = NotchGeometry.defaultNotchWidth
    /// 面板当前所在的屏幕有没有刘海
    private var hasNotch = false
    private var presentationObserver: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 只允许跑一个实例。构建目录和 /Applications 下各有一份时，
        // 很容易不小心开出两个，两块面板叠在一起还都在抢刘海的位置。
        let mine = Bundle.main.bundleIdentifier
        let others = NSWorkspace.shared.runningApplications.filter {
            $0.bundleIdentifier == mine && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
        }
        if !others.isEmpty {
            FileHandle.standardError.write("NotchDash 已在运行\n".data(using: .utf8)!)
            NSApp.terminate(nil)
            return
        }

        guard rebuildWindow() else {
            FileHandle.standardError.write("找不到可用屏幕，退出\n".data(using: .utf8)!)
            NSApp.terminate(nil)
            return
        }

        // 分辨率/缩放变化、插拔外接显示器、合盖开盖都会发这个通知，
        // 刘海尺寸随之改变，必须重新量一次并重建窗口
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.rebuildWindow() }
        }

        // 有 App 隐藏菜单栏（自绘全屏的放映、播放器）时，系统的这组选项会跟着变
        presentationObserver = NSApp.observe(\.currentSystemPresentationOptions) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.updateVisibility() }
            }
        }

        startRefreshing()

        // 调试用：NOTCHDASH_DEMO=expanded 启动即展开
        if let demo = ProcessInfo.processInfo.environment["NOTCHDASH_DEMO"] {
            model.isExpanded = (demo == "expanded")
            model.stateLocked = true   // 锁死，免得鼠标悬停打乱截图
        }

        // 自检用：--snapshot <路径> 让 App 把自己的界面渲染成 PNG 后退出。
        // 走的是 App 自身的绘制缓冲，不需要屏幕录制权限。
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"),
           i + 1 < CommandLine.arguments.count {
            let path = CommandLine.arguments[i + 1]
            // 自定义数据源要跑 shell 命令（可能带网络请求），给够时间再截
            let delay = ProcessInfo.processInfo.environment["NOTCHDASH_SNAPSHOT_DELAY"]
                .flatMap(Double.init) ?? 2.0
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.writeSnapshot(to: path)
                NSApp.terminate(nil)
            }
        }
    }

    /// 把窗口内容渲染成 PNG，底下垫一层灰色方便看清黑色面板的轮廓
    private func writeSnapshot(to path: String) {
        guard let view = window?.contentView else { return }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        view.cacheDisplay(in: bounds, to: rep)

        let canvas = NSImage(size: bounds.size)
        canvas.lockFocus()
        NSColor(calibratedWhite: 0.42, alpha: 1).setFill()
        bounds.fill()
        rep.draw(in: bounds)
        canvas.unlockFocus()

        // 顺带把实际布局数值打出来，比对着图片目测靠谱
        let gutter: CGFloat = 8, topRadius: CGFloat = 10, edgeInset: CGFloat = 7
        // 刘海宽度按当前屏实测。原先硬编码 185，在这台机器上恰好是对的，
        // 换一个机型就不对了。注意这里算的是面板总宽（形状的包络），
        // 肉眼看到的黑色主体要再减去两侧反向圆角，即 总宽 - 2 * topRadius
        let notchW = NotchGeometry()?.notchWidth ?? 0
        let screenW = NotchGeometry()?.screen.frame.width ?? 0
        let leftWing = model.combinedWidth + gutter + topRadius + edgeInset
        FileHandle.standardError.write("""
        布局实测（单位：点）
          收起态内容宽 \(String(format: "%.1f", model.combinedWidth))   左翼 \(String(format: "%.1f", leftWing))
          文字到黑色边缘：应是 edgeInset = \(edgeInset)
          文字到刘海：应是 gutter = \(gutter)
          面板总宽：left \(String(format: "%.1f", leftWing + notchW + topRadius))   below \(String(format: "%.1f", notchW + topRadius * 2))
          （黑色主体 = 总宽 - 2 * topRadius；开了自动排布时以实际挑中的那个为准）
          当前页 \(model.carouselPage)/\(model.carouselPageCount)   配置排布 \(model.collapsedLayout)
          各页实测宽 \(model.combinedWidths.sorted { $0.key < $1.key }.map { "\($0.key):\(String(format: "%.1f", $0.value))" }.joined(separator: " "))
          各页预算宽 \((0..<model.carouselPageCount).map { "\($0):\(String(format: "%.1f", model.estimatedWidth(forPage: $0)))" }.joined(separator: " "))
          靠左/正下方取用 \(String(format: "%.1f", model.combinedWidth))
          展开态：底部行实测 \(String(format: "%.1f", model.statsRowWidth))   面板宽 \(String(format: "%.1f", model.expandedWidth(screenWidth: screenW)))   窗口宽 \(String(format: "%.1f", min(screenW, 760)))

        """.data(using: .utf8)!)

        guard let tiff = canvas.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
        FileHandle.standardError.write("snapshot -> \(path)\n".data(using: .utf8)!)
    }

    /// 重新测量屏幕并重建窗口。屏幕参数变了就得重来一遍。
    @discardableResult
    private func rebuildWindow() -> Bool {
        guard let geo = NotchGeometry(fallbackNotchWidth: notchWidth) else { return false }
        notchWidth = geo.notchWidth
        hasNotch = geo.hasNotch
        // 换上的新视图收不到旧视图的「鼠标移出」，不主动收起的话会一直停在展开态
        collapse()

        // 窗口固定为展开态所需的最大尺寸；实际黑色区域由 SwiftUI 内部控制，
        // 这样展开/收起时不需要 resize 窗口，动画不会抖。
        let winWidth = min(geo.screen.frame.width, 760)
        let winHeight = geo.notchHeight + 240
        let frame = geo.windowFrame(width: winWidth, height: winHeight)

        let hosting = NSHostingView(rootView: NotchView(model: model, geo: geo))
        // 菜单挂在视图上供 NotchWindow.rightMouseDown 取用；
        // 界面上那个 ⋯ 按钮走 onShowMenu 回调，两条路弹的是同一个菜单。
        hosting.menu = buildMenu()
        model.showRemaining = config.showRemaining
        model.collapsedLayout = config.collapsedLayout
        model.redUp = config.redUp
        model.carousel = config.carousel
        model.hasAnyQuotaSource = ClaudeUsageProvider.isInstalled || CodexUsageProvider.isInstalled
        model.onShowMenu = { [weak self] in self?.showMenuAtMouse() }

        if let win = window {
            win.contentView = hosting
            win.setFrame(frame, display: true)
        } else {
            let win = NotchWindow(contentRect: frame)
            win.contentView = hosting
            win.setFrame(frame, display: true)
            window = win
        }
        updateVisibility()
        return true
    }

    /// 没有刘海的屏幕上，有 App 全屏时面板让开，退出全屏再显示。
    ///
    /// 有刘海时不用管：全屏内容从刘海下方开始，面板挡不到东西。没有刘海（投屏镜像、
    /// 合盖外接）时全屏内容一直顶到屏幕上沿，面板会盖在幻灯片或视频上。
    ///
    /// 全屏有两种，得分开处理：系统全屏是独立的桌面空间，由窗口属性决定进不进去，
    /// 实测它不会反映在 currentSystemPresentationOptions 里；自绘全屏只是隐藏菜单栏
    /// 再铺满窗口，没有新空间，只能靠这组选项发现。
    private func updateVisibility() {
        guard let window else { return }
        window.showsOverFullScreen = hasNotch
        let isMenuBarHidden = !NSApp.currentSystemPresentationOptions
            .isDisjoint(with: [.hideMenuBar, .autoHideMenuBar])
        if isMenuBarHidden && !hasNotch {
            collapse()
            window.orderOut(nil)
        } else if !window.isVisible {
            window.orderFrontRegardless()
        }
    }

    /// 收起面板。截图自检时状态是锁死的，不动它
    private func collapse() {
        guard !model.stateLocked else { return }
        model.isExpanded = false
    }

    /// 在鼠标当前位置弹菜单。
    /// 不用 becomesKey 的方式，避免点一下就把你正在打字的窗口焦点抢走。
    private func showMenuAtMouse() {
        guard let win = window, let view = win.contentView, let menu = view.menu else { return }
        let inWindow = win.convertPoint(fromScreen: NSEvent.mouseLocation)
        menu.popUp(positioning: nil, at: view.convert(inWindow, from: nil), in: view)
    }

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        let items: [(String, Selector, String)] = [
            (model.showRemaining ? "改为显示已用" : "改为显示剩余", #selector(menuToggleMode), "t"),


            ("立即刷新", #selector(menuRefresh), "r"),
            ("打开配置文件", #selector(menuOpenConfig), ","),
            ("复制诊断信息", #selector(menuCopyDiagnostics), "d"),
        ]
        for (title, action, key) in items {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = self
            menu.addItem(item)
        }
        // 轮播
        let carouselItem = NSMenuItem(title: "轮播", action: nil, keyEquivalent: "")
        let cSub = NSMenu()
        let toggle = NSMenuItem(title: "轮流显示额度与行情",
                                action: #selector(menuToggleCarousel), keyEquivalent: "p")
        toggle.target = self
        toggle.state = config.carousel ? .on : .off
        cSub.addItem(toggle)
        cSub.addItem(.separator())
        for (title, sec) in [("5 秒", 5.0), ("10 秒", 10.0), ("20 秒", 20.0), ("30 秒", 30.0)] {
            let it = NSMenuItem(title: title, action: #selector(menuSetCarouselInterval(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = sec
            it.state = abs(config.carouselInterval - sec) < 0.5 ? .on : .off
            it.isEnabled = config.carousel
            cSub.addItem(it)
        }
        carouselItem.submenu = cSub
        menu.addItem(carouselItem)

        // 行情
        let stocksItem = NSMenuItem(title: "行情", action: nil, keyEquivalent: "")
        stocksItem.submenu = buildStocksMenu()
        menu.addItem(stocksItem)

        // 收起态排布
        let layoutItem = NSMenuItem(title: "收起态排布", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (key, title) in [("left", "全部靠左"),
                             ("below", "刘海正下方（不占菜单栏）")] {
            let it = NSMenuItem(title: title, action: #selector(menuSetLayout(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = key
            it.state = model.collapsedLayout == key ? .on : .off
            sub.addItem(it)
        }
        layoutItem.submenu = sub
        menu.addItem(layoutItem)

        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 NotchDash", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    /// 切换剩余/已用，并写回配置文件，下次启动仍然生效
    @objc private func menuToggleMode() {
        model.showRemaining.toggle()
        config.showRemaining = model.showRemaining
        writeConfig(["show_remaining": model.showRemaining])
        // 菜单标题要跟着变
        window?.contentView?.menu = buildMenu()
    }

    /// 行情子菜单：常用标的直接勾选，个股走「添加代码」
    private func buildStocksMenu() -> NSMenu {
        let menu = NSMenu()
        // 关掉行情时，下面选标的的几项要置灰；不关掉自动判断的话系统会把它们重新点亮
        menu.autoenablesItems = false
        let isOn = config.stocks.enabled
        let chosen = Set(config.stocks.items.map(\.code))

        let visibility = NSMenuItem(title: "显示行情", action: #selector(menuToggleStocksVisibility), keyEquivalent: "")
        visibility.target = self
        visibility.state = isOn ? .on : .off
        menu.addItem(visibility)
        menu.addItem(.separator())

        for preset in StockPresets.all {
            let it = NSMenuItem(title: preset.label, action: #selector(menuToggleStock(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = preset.code
            it.state = chosen.contains(preset.code) ? .on : .off
            it.isEnabled = isOn
            menu.addItem(it)
        }

        // 用户自己添加的（不在预设里的）也列出来，方便取消
        let extras = config.stocks.items.filter { StockPresets.label(for: $0.code) == nil }
        if !extras.isEmpty {
            menu.addItem(.separator())
            for e in extras {
                let it = NSMenuItem(title: "\(e.label)（\(e.code)）",
                                    action: #selector(menuToggleStock(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = e.code
                it.state = .on
                it.isEnabled = isOn
                menu.addItem(it)
            }
        }

        menu.addItem(.separator())
        let add = NSMenuItem(title: "添加代码…", action: #selector(menuAddStock), keyEquivalent: "")
        add.target = self
        add.isEnabled = isOn
        menu.addItem(add)

        menu.addItem(.separator())
        let freq = NSMenuItem(title: "刷新频率", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, sec) in [("10 秒", 10.0), ("30 秒", 30.0), ("1 分钟", 60.0), ("5 分钟", 300.0)] {
            let it = NSMenuItem(title: title, action: #selector(menuSetStockInterval(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = sec
            it.state = abs(config.stocks.interval - sec) < 0.5 ? .on : .off
            sub.addItem(it)
        }
        freq.submenu = sub
        menu.addItem(freq)

        // 涨跌配色：A 股习惯红涨，美股习惯绿涨，看哪边市场就选哪个
        let colorItem = NSMenuItem(title: "涨跌配色", action: nil, keyEquivalent: "")
        let colorSub = NSMenu()
        for (title, red) in [("红涨绿跌（A 股）", true), ("绿涨红跌（美股）", false)] {
            let it = NSMenuItem(title: title, action: #selector(menuSetRedUp(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = red
            it.state = config.redUp == red ? .on : .off
            colorSub.addItem(it)
        }
        colorItem.submenu = colorSub
        menu.addItem(colorItem)
        return menu
    }

    /// 切换涨跌配色。同时改 model 而不是等下一轮 refreshQuotas 同步，
    /// 否则点完最多要等 20 秒才看到颜色变化，像是没生效。
    @objc private func menuSetRedUp(_ sender: NSMenuItem) {
        guard let red = sender.representedObject as? Bool, red != config.redUp else { return }
        config.redUp = red
        model.redUp = red
        writeConfig(["red_up": red])
        window?.contentView?.menu = buildMenu()
    }

    /// 开关整个行情显示，已选的标的不动
    @objc private func menuToggleStocksVisibility() {
        config.stocks.enabled.toggle()
        saveStocks()
    }

    @objc private func menuToggleStock(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        if let idx = config.stocks.items.firstIndex(where: { $0.code == code }) {
            config.stocks.items.remove(at: idx)
        } else {
            let label = StockPresets.label(for: code)
                ?? stockProvider.lookupName(code) ?? code
            config.stocks.items.append(StockItem(label: label, code: code))
        }
        saveStocks()
    }

    @objc private func menuSetStockInterval(_ sender: NSMenuItem) {
        guard let sec = sender.representedObject as? Double else { return }
        config.stocks.interval = sec
        saveStocks()
    }

    /// 弹窗输入一个代码，名称自动向接口查
    @objc private func menuAddStock() {
        let alert = NSAlert()
        alert.messageText = "添加行情代码"
        alert.informativeText = "个股直接填代码，如 sh600519（贵州茅台）、sz000001（平安银行）。\n名称会自动获取。"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "例如 sh600519"
        alert.accessoryView = field
        alert.addButton(withTitle: "添加")
        alert.addButton(withTitle: "取消")

        // 面板是非激活窗口，不先激活的话输入框敲不进字
        NSApp.activate(ignoringOtherApps: true)
        alert.window.makeFirstResponder(field)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        let code = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty, !config.stocks.items.contains(where: { $0.code == code }) else { return }

        guard let name = stockProvider.lookupName(code) else {
            let fail = NSAlert()
            fail.messageText = "查不到这个代码"
            fail.informativeText = "「\(code)」没有返回行情数据，检查一下写法。\nA 股要带市场前缀：sh600519 / sz000001。"
            fail.runModal()
            return
        }
        config.stocks.items.append(StockItem(label: name, code: code))
        saveStocks()
    }

    /// 写回配置并立即刷新
    private func saveStocks() {
        writeConfig(["stocks": [
            "enabled": config.stocks.enabled,
            "interval": config.stocks.interval,
            "items": config.stocks.items.map { ["label": $0.label, "code": $0.code] },
        ]])
        refreshQuotas()
        window?.contentView?.menu = buildMenu()
    }


    /// 设置收起态排布，并写回配置
    @objc private func menuSetLayout(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        model.collapsedLayout = key
        config.collapsedLayout = key
        writeConfig(["collapsed_layout": key])
        window?.contentView?.menu = buildMenu()
    }

    /// 往配置文件里合并若干键，保留其他内容
    private func writeConfig(_ patch: [String: Any]) {
        var obj: [String: Any] = [:]
        if let data = try? Data(contentsOf: Config.url),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            obj = existing
        }
        for (k, v) in patch { obj[k] = v }
        try? FileManager.default.createDirectory(at: Config.url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(withJSONObject: obj,
                                                  options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: Config.url)
        }
    }

    @objc private func menuSetCarouselInterval(_ sender: NSMenuItem) {
        guard let sec = sender.representedObject as? Double else { return }
        config.carouselInterval = sec
        writeConfig(["carousel_interval": sec])
        startCarousel()
        window?.contentView?.menu = buildMenu()
    }

    @objc private func menuToggleCarousel() {
        config.carousel.toggle()
        writeConfig(["carousel": config.carousel])
        startCarousel()
        // 关掉轮播后页数回到 1，立刻把行情页的宽度丢掉，否则黑条要等到
        // 下一轮刷新才缩回去，中间那二十秒会一直保持着行情页撑出来的宽度
        model.pruneWidths()
        window?.contentView?.menu = buildMenu()
    }

    @objc private func menuRefresh() {
        config = Config.load()
        refreshSystem()
        refreshQuotas()
    }

    @objc private func menuOpenConfig() {
        let url = Config.url
        if !FileManager.default.fileExists(atPath: url.path) {
            // 第一次打开时生成一份带注释说明的模板
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            let template = """
            {
              "oauth_fallback": true,
              "custom_sources": [
                { "label": "负载", "command": "sysctl -n vm.loadavg | awk '{print $2}'", "interval": 20 }
              ]
            }
            """
            try? template.write(to: url, atomically: true, encoding: .utf8)
        }
        NSWorkspace.shared.open(url)
    }

    @objc private func menuCopyDiagnostics() {
        var lines = ["NotchDash 诊断", "时间: \(Date())"]
        for q in model.quotas {
            lines.append("\(q.name): 来源=\(q.source) 短窗口=\(q.primary?.usedPercent.description ?? "-") "
                         + "长窗口=\(q.secondary?.usedPercent.description ?? "-") "
                         + "更新=\(q.staleText ?? "-") 错误=\(q.error ?? "无")")
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }

    // MARK: - 数据刷新

    private let sysProvider = SystemStatsProvider()
    private let claudeProvider = ClaudeUsageProvider()
    private let codexProvider = CodexUsageProvider()
    private let oauthProvider = OAuthUsageProvider()
    private let customProvider = CustomSourceProvider()
    private let stockProvider = StockProvider()
    private var config = Config.load()
    private var fastTimer: Timer?
    private var slowTimer: Timer?
    private var carouselTimer: Timer?
    /// 串行队列：保证 SystemStatsProvider 的差分状态不会被并发访问
    private let collectQueue = DispatchQueue(label: "app.notchdash.NotchDash.collect", qos: .utility)
    /// 菜单栏探测单独一条队列。全量扫描要一秒多，挤在上面那条队列里
    /// 会把 CPU / 网速的采样一起堵住，差分间隔就不准了。

    private func startRefreshing() {
        refreshSystem()
        refreshQuotas()
        startCarousel()

        // 系统状态变化快，2 秒一次；CPU/网速本来就要靠两次采样求差
        fastTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSystem() }
        }
        // 额度是读本地文件，20 秒一次足够，也不会拖慢机器
        slowTimer = Timer.scheduledTimer(withTimeInterval: 20.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.config = Config.load()   // 改了配置文件不用重启
                self?.refreshQuotas()
            }
        }
    }

    /// 收起态轮播：在「额度」和「行情」之间来回翻
    private func startCarousel() {
        carouselTimer?.invalidate()
        carouselTimer = nil
        model.carousel = config.carousel
        guard config.carousel else {
            model.carouselPage = 0
            return
        }
        let interval = max(config.carouselInterval, 2)
        carouselTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // 没有行情数据就只剩一页，别翻成空白
                let pages = self.model.carouselPageCount
                guard pages > 1 else {
                    self.model.carouselPage = 0
                    return
                }
                self.model.carouselPage = self.model.nextCarouselPage()
            }
        }
    }

    private func refreshSystem() {
        let sys = sysProvider
        // 采集要读 mach/IOKit，挪到后台串行队列，既不卡界面也不会并发打架
        collectQueue.async { [weak self] in
            let s = sys.sample()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.model.stats = s }
            }
        }
    }

    /// 把当前运行状态写到 ~/.notchdash/status.json。
    /// App 是 GUI 进程看不到 stdout，出问题时读这个文件最直接。
    private func writeStatus() {
        let obj: [String: Any] = [
            "configured_layout": model.collapsedLayout,
            "collapsed_content_width": model.combinedWidth,
            "updated_at": ISO8601DateFormatter().string(from: Date()),
            "carousel_enabled": model.carousel,
            "carousel_page": model.carouselPage,
            "custom_item_count": model.custom.count,
            "carousel_timer_running": carouselTimer != nil,
        ]
        let url = Config.url.deletingLastPathComponent().appendingPathComponent("status.json")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        if let d = try? JSONSerialization.data(withJSONObject: obj,
                                               options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: url)
        }
    }

    /// 调试用：NOTCHDASH_FAKE="35,25" 把两个额度的**剩余**百分比写死，
    /// 用来验收配色阈值，不用干等真实额度掉下来。
    private func fakeQuotas() -> [Quota]? {
        guard let raw = ProcessInfo.processInfo.environment["NOTCHDASH_FAKE"] else { return nil }
        let parts = raw.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2 else { return nil }
        return [("claude", "Claude Code", "CC", parts[0]), ("codex", "Codex", "Codex", parts[1])]
            .map { id, name, short, remaining in
                Quota(id: id, name: name, short: short, plan: "demo",
                      primary: UsageWindow(usedPercent: 100 - remaining, windowMinutes: 300,
                                           resetsAt: Date().addingTimeInterval(3600)),
                      secondary: nil, updatedAt: Date(), source: "假数据", error: nil)
            }
    }

    private func refreshQuotas() {
        if let fake = fakeQuotas() {
            model.quotas = fake
            return
        }
        let claude = claudeProvider, codex = codexProvider
        let oauth = oauthProvider, custom = customProvider, stocks = stockProvider
        let cfg = config
        collectQueue.async { [weak self] in
            // 主通道：纯本地读文件，零风险。没装的那个直接不采，
            // 它的「未找到 ~/.codex/sessions」对没装的人是噪音，不是信息
            var list: [Quota] = []
            if ClaudeUsageProvider.isInstalled { list.append(claude.fetch()) }
            if CodexUsageProvider.isInstalled { list.append(codex.fetch()) }

            // 兜底：本地这份缺失或已过期时，才去问官方 API。
            // 拿不到就保留本地那份（哪怕是旧的），也比显示空白强。
            if cfg.oauthFallback {
                for i in list.indices where list[i].error != nil || list[i].isStale {
                    let fb = list[i].id == "claude" ? oauth.fetchClaude() : oauth.fetchCodex()
                    if let fb { list[i] = fb }
                }
            }

            // 行情在前、自定义命令在后，各自保持配置里的顺序
            let quotes = stocks.fetch(cfg.stocks)
            let customValues = custom.fetch(cfg.customSources)
            var items: [DisplayItem] = []
            for item in cfg.stocks.items {
                if let v = quotes[item.label] {
                    items.append(DisplayItem(id: items.count, label: item.label, value: v))
                }
            }
            for src in cfg.customSources {
                if let v = customValues[src.label] {
                    items.append(DisplayItem(id: items.count, label: src.label, value: v))
                }
            }
            let snapshot = list
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.model.quotas = snapshot
                    self?.model.custom = items
                    self?.model.showRemaining = cfg.showRemaining
                    // 每轮都记一次状态，方便从外面看到实时情况
                    self?.writeStatus()
                    self?.model.collapsedLayout = cfg.collapsedLayout
                    self?.model.redUp = cfg.redUp
                    // 行情标的增减后页数会变，丢掉已经不存在的那些页宽
                    self?.model.pruneWidths()
                    // 数据到位后，当前页要是空的就立刻跳走，不必干等一个轮播间隔
                    self?.model.skipEmptyPageIfNeeded()
                }
            }
        }
    }
}

// 顶层代码确实运行在主线程上，这里是准确的断言而不是绕过检查
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.run()
