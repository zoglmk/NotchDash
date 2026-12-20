import Foundation
import IOKit

/// 读取 SMC（系统管理控制器）里的数值。温度等硬件读数都在这里，按四个字符的 key 存放。
///
/// 打开连接和收发用的是公开的 IOKit 函数，不需要任何权限；但 key 的含义和数据格式
/// 苹果没有公开，所以读不到时一律返回空，由调用方决定怎么显示。
///
/// **不是**线程安全的。
final class SMC {
    /// 一个浮点类型的 key
    struct FloatKey {
        fileprivate let code: UInt32
    }

    private static let userClientSelector: UInt32 = 2
    private static let keyCountKey = "#KEY"
    private static let floatType = "flt "
    private static let floatSize: UInt32 = 4

    private let connection: io_connect_t

    /// 没有 SMC（例如虚拟机）或打不开时返回 nil
    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
        self.connection = connection
    }

    deinit {
        IOServiceClose(connection)
    }

    /// 列出名字以任一前缀开头的浮点 key
    func floatKeys(withPrefixes prefixes: [String]) -> [FloatKey] {
        (0..<keyCount()).compactMap { index in
            guard let code = send(Packet(.keyAtIndex, index: index))?.key,
                  prefixes.contains(where: Self.name(of: code).hasPrefix),
                  let info = send(Packet(.keyInfo, key: code)),
                  info.dataSize == Self.floatSize, Self.name(of: info.dataType) == Self.floatType
            else { return nil }
            return FloatKey(code: code)
        }
    }

    func read(_ key: FloatKey) -> Double? {
        guard let reply = send(Packet(.readValue, key: key.code, dataSize: Self.floatSize)) else { return nil }
        return Double(Float(bitPattern: reply.payload))
    }

    private func keyCount() -> UInt32 {
        let code = Self.keyCountKey.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        // 数量是按大端存的，和浮点值相反
        return send(Packet(.readValue, key: code, dataSize: 4))?.payload.byteSwapped ?? 0
    }

    private static func name(of code: UInt32) -> String {
        String(decoding: withUnsafeBytes(of: code.bigEndian, Array.init), as: UTF8.self)
    }

    private func send(_ request: Packet) -> Packet? {
        var reply = Packet()
        var replySize = Packet.size
        let status = IOConnectCallStructMethod(connection, Self.userClientSelector,
                                               request.bytes, Packet.size, &reply.bytes, &replySize)
        return status == KERN_SUCCESS && reply.isSuccess ? reply : nil
    }

    /// 和 SMC 收发的 80 字节数据块。按固定位置读写，不用结构体映射，
    /// 免得依赖 Swift 的内存对齐
    private struct Packet {
        enum Command: UInt8 {
            case readValue = 5, keyAtIndex = 8, keyInfo = 9
        }
        private enum Offset {
            static let key = 0, dataSize = 28, dataType = 32, result = 40, command = 42, index = 44, payload = 48
        }
        static let size = 80

        var bytes = [UInt8](repeating: 0, count: size)

        init() {}
        init(_ command: Command, key: UInt32 = 0, index: UInt32 = 0, dataSize: UInt32 = 0) {
            bytes[Offset.command] = command.rawValue
            store(key, at: Offset.key)
            store(index, at: Offset.index)
            store(dataSize, at: Offset.dataSize)
        }

        var key: UInt32 { load(at: Offset.key) }
        var dataSize: UInt32 { load(at: Offset.dataSize) }
        var dataType: UInt32 { load(at: Offset.dataType) }
        /// 数据区的前四个字节，这里用到的值都是四字节
        var payload: UInt32 { load(at: Offset.payload) }
        var isSuccess: Bool { bytes[Offset.result] == 0 }

        private func load(at offset: Int) -> UInt32 {
            bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
        }
        private mutating func store(_ value: UInt32, at offset: Int) {
            bytes.withUnsafeMutableBytes { $0.storeBytes(of: value, toByteOffset: offset, as: UInt32.self) }
        }
    }
}
