import Foundation

/// CPU 温度：所有 CPU 核心温度的平均值。
///
/// 苹果没有公开的温度接口，公开的 thermalState 只有四个档位，给不出度数，所以从 SMC 读。
///
/// 试过另一条路（IOHIDEventSystem 里的「PMU tdie」），那是电源管理单元的温度，
/// 在 M3 上满载时比 CPU 核心低十几度，不能当 CPU 温度用。
final class TemperatureSensor {
    /// CPU 核心温度的 key 都以它们开头。按前缀认，不按芯片型号列 key：
    /// 同一代芯片的 key 都不一定相同，列表总会漏，每出一代新芯片还得再补
    private static let cpuKeyPrefixes = ["Tp", "Te"]
    /// 传感器可能报出 0 或负数这类无效值，超出这个范围的不参与平均
    private static let plausibleRange = 1.0...150.0

    private let smc: SMC
    private let cpuKeys: [SMC.FloatKey]

    /// 这台机器上找不到 CPU 温度时返回 nil
    init?() {
        guard let smc = SMC() else { return nil }
        let keys = smc.floatKeys(withPrefixes: Self.cpuKeyPrefixes)
        guard !keys.isEmpty else { return nil }
        self.smc = smc
        self.cpuKeys = keys
    }

    /// 当前的平均摄氏度
    func cpuAverage() -> Double? {
        let values = cpuKeys.compactMap(smc.read).filter(Self.plausibleRange.contains)
        guard !values.isEmpty else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}
