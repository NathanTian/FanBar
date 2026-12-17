import Foundation
import IOKit

/// AppleSMC 的最小封装：读不需要 root，写需要 root。
public final class SMC {
    public static let shared = SMC()

    private struct KeyInfo { var dataSize: UInt32 = 0; var dataType: UInt32 = 0; var dataAttributes: UInt8 = 0 }
    private struct Vers { var major: UInt8 = 0, minor: UInt8 = 0, build: UInt8 = 0, reserved: UInt8 = 0, release: UInt16 = 0 }
    private struct PLimit { var version: UInt16 = 0, length: UInt16 = 0, cpu: UInt32 = 0, gpu: UInt32 = 0, mem: UInt32 = 0 }
    private typealias Bytes32 = (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                                 UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8)
    private struct Param {
        var key: UInt32 = 0
        var vers = Vers()
        var pLimit = PLimit()
        var keyInfo = KeyInfo()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: Bytes32 = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    }

    private enum Cmd { static let readBytes: UInt8 = 5, writeBytes: UInt8 = 6, keyAtIndex: UInt8 = 8, keyInfo: UInt8 = 9 }

    private var conn: io_connect_t = 0
    private let lock = NSLock()

    public private(set) var isOpen = false

    private init() {
        let svc = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard svc != 0 else { return }
        isOpen = IOServiceOpen(svc, mach_task_self_, 0, &conn) == KERN_SUCCESS
        IOObjectRelease(svc)
    }

    private static func fourCC(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private func call(_ input: Param) -> Param? {
        var i = input
        var o = Param()
        var size = MemoryLayout<Param>.size
        let r = IOConnectCallStructMethod(conn, 2, &i, MemoryLayout<Param>.size, &o, &size)
        return (r == KERN_SUCCESS && o.result == 0) ? o : nil
    }

    private func info(_ key: String) -> KeyInfo? {
        var p = Param(); p.key = Self.fourCC(key); p.data8 = Cmd.keyInfo
        return call(p)?.keyInfo
    }

    public func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        lock.lock(); defer { lock.unlock() }
        guard isOpen, let ki = info(key) else { return nil }
        var p = Param(); p.key = Self.fourCC(key); p.keyInfo.dataSize = ki.dataSize; p.data8 = Cmd.readBytes
        guard var o = call(p) else { return nil }
        let bytes = withUnsafeBytes(of: &o.bytes) { Array($0.prefix(Int(ki.dataSize))) }
        var t = ki.dataType.bigEndian
        let type = withUnsafeBytes(of: &t) { String(decoding: $0, as: UTF8.self) }
        return (type, bytes)
    }

    public func readFloat(_ key: String) -> Double? {
        guard let (t, b) = read(key), t == "flt ", b.count == 4 else { return nil }
        return Double(Float(bitPattern: UInt32(b[0]) | UInt32(b[1]) << 8 | UInt32(b[2]) << 16 | UInt32(b[3]) << 24))
    }

    public func readUInt8(_ key: String) -> UInt8? {
        guard let (_, b) = read(key), b.count == 1 else { return nil }
        return b[0]
    }

    public func allKeys() -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard isOpen else { return [] }
        var cp = Param(); cp.key = Self.fourCC("#KEY"); cp.data8 = Cmd.keyInfo
        guard let ki = call(cp)?.keyInfo else { return [] }
        var rp = Param(); rp.key = cp.key; rp.keyInfo.dataSize = ki.dataSize; rp.data8 = Cmd.readBytes
        guard var ro = call(rp) else { return [] }
        let count = withUnsafeBytes(of: &ro.bytes) { Array($0.prefix(4)) }.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        var keys: [String] = []
        for idx in 0..<count {
            var p = Param(); p.data8 = Cmd.keyAtIndex; p.data32 = idx
            guard let o = call(p) else { continue }
            var k = o.key.bigEndian
            keys.append(withUnsafeBytes(of: &k) { String(decoding: $0, as: UTF8.self) })
        }
        return keys
    }

    @discardableResult
    private func write(_ key: String, _ data: [UInt8]) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard isOpen, let ki = info(key), Int(ki.dataSize) == data.count else { return false }
        var p = Param(); p.key = Self.fourCC(key); p.keyInfo.dataSize = ki.dataSize; p.data8 = Cmd.writeBytes
        withUnsafeMutableBytes(of: &p.bytes) { for (i, b) in data.enumerated() { $0[i] = b } }
        return call(p) != nil
    }

    @discardableResult
    public func writeFloat(_ key: String, _ value: Double) -> Bool {
        let bits = Float(value).bitPattern
        return write(key, [UInt8(bits & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 24 & 0xFF)])
    }

    @discardableResult
    public func writeUInt8(_ key: String, _ value: UInt8) -> Bool { write(key, [value]) }
}
