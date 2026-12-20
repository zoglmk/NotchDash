import AppKit

/// 刘海几何参数：全部从系统实测读取，不写死任何机型数字
struct NotchGeometry {
    let screen: NSScreen
    /// 刘海宽度（点）
    let notchWidth: CGFloat
    /// 刘海高度（点），等于顶部安全区
    let notchHeight: CGFloat
    /// 是否真的有刘海
    let hasNotch: Bool

    /// 优先挑带刘海的那块屏（内建屏）。接了外接显示器时，主屏可能不是内建屏，
    /// 直接用 NSScreen.main 会把面板画到没有刘海的屏幕上。
    static func preferredScreen() -> NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main
    }

    /// 没量到过真刘海时（例如合盖状态下启动）用的刘海宽度
    static let defaultNotchWidth: CGFloat = 200

    /// fallbackNotchWidth：屏幕没有刘海时拿来画伪刘海的宽度。传入之前在本机刘海上
    /// 量到的值，投屏时面板就和本机上一个样。
    init?(screen: NSScreen? = NotchGeometry.preferredScreen(),
          fallbackNotchWidth: CGFloat = NotchGeometry.defaultNotchWidth) {
        guard let screen else { return nil }
        self.screen = screen

        let top = Simulate.on("no-notch") ? 0 : screen.safeAreaInsets.top
        if top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            // 刘海宽度 = 右侧可用区起点 - 左侧可用区终点
            self.notchWidth = right.minX - left.maxX
            self.notchHeight = top
            self.hasNotch = true
        } else {
            // 无刘海的外接屏/旧机型：退化成菜单栏高度的伪刘海，功能照常可用
            self.notchWidth = fallbackNotchWidth
            // 只量顶部被菜单栏占掉的那一段。不能用两者的高度相减：visibleFrame 还扣掉了
            // 底部的 Dock，那样算出来是菜单栏加 Dock，投屏时面板会变成一大块黑的。
            // 菜单栏自动隐藏时差值为 0，用下限兜底。
            self.notchHeight = max(screen.frame.maxY - screen.visibleFrame.maxY, 24)
            self.hasNotch = false
        }
    }

    /// 给定面板尺寸，算出贴在屏幕顶部正中的窗口 frame（AppKit 坐标，y 向上）
    func windowFrame(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: screen.frame.midX - width / 2,
               y: screen.frame.maxY - height,
               width: width,
               height: height)
    }
}
