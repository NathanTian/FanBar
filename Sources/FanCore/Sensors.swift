import Foundation

public struct Temps {
    public var cpu: Double?
    public var gpu: Double?
    public var battery: Double?
    public init(cpu: Double? = nil, gpu: Double? = nil, battery: Double? = nil) {
        self.cpu = cpu; self.gpu = gpu; self.battery = battery
    }
    public var hottest: Double? { [cpu, gpu].compactMap { $0 }.max() }

    public func value(for s: TempSource) -> Double? {
        switch s { case .cpu: return cpu; case .gpu: return gpu; case .hottest: return hottest }
    }
}

public struct FanReading: Identifiable {
    public var id: Int
    public var actual: Double
    public var min: Double
    public var max: Double
    public var target: Double
    public var manual: Bool?
}

public struct SensorItem: Identifiable {
    public var id: String { label }
    public var label: String
    public var value: Double
}

public struct SensorGroup: Identifiable {
    public var id: String { name }
    public var name: String
    public var items: [SensorItem]
}

public final class Sensors {
    /// 分组与键名参照社区(Stats 等)的 M1 系列传感器对照表；机器上不存在的键会自动略去。
    private static let spec: [(name: String, keys: [(label: String, key: String)])] = [
        ("CPU 性能核", ["Tp01", "Tp05", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0X", "Tp0b"].enumerated().map { ("P\($0.offset + 1)", $0.element) }),
        ("CPU 能效核", ["Tp09", "Tp0T"].enumerated().map { ("E\($0.offset + 1)", $0.element) }),
        ("GPU", ["Tg05", "Tg0D", "Tg0L", "Tg0T"].enumerated().map { ("G\($0.offset + 1)", $0.element) }),
        ("电池", ["TB1T", "TB2T"].enumerated().map { ("B\($0.offset + 1)", $0.element) }),
        ("其他", [("SSD", "TH0x"), ("无线", "TW0P"), ("掌托", "Ts0P")]),
    ]
    private let detailSpec: [(name: String, keys: [(label: String, key: String)])]

    private let cpuKeys: [String]
    private let gpuKeys: [String]
    private let batKeys: [String]
    public var detectedFanCount: Int? { SMC.shared.readUInt8("FNum").map(Int.init) }
    public var fanCount: Int { detectedFanCount ?? 0 }

    public init() {
        let smc = SMC.shared
        var cpu: [String] = [], gpu: [String] = [], bat: [String] = []
        for k in smc.allKeys() where k.hasPrefix("T") {
            if k.hasPrefix("TC") || k.hasPrefix("Tp") { cpu.append(k) }
            else if k.hasPrefix("Tg") { gpu.append(k) }
            else if k.hasPrefix("TB") { bat.append(k) }
        }
        cpuKeys = cpu; gpuKeys = gpu; batKeys = bat
        detailSpec = Self.spec.map { g in (g.name, g.keys.filter { smc.readFloat($0.key) != nil }) }.filter { !$0.keys.isEmpty }
    }

    // 保留每个测点的标识。某个热点掉线时，同组其他低温读数不能替代它。
    public func thermalReadings() -> [String: Double] {
        var values = [String: Double]()
        for key in cpuKeys + gpuKeys {
            if let t = SMC.shared.readFloat(key), t > 5, t < 130 { values[key] = t }
        }
        return values
    }

    private func maxOf(_ keys: [String]) -> Double? {
        keys.compactMap { SMC.shared.readFloat($0) }.filter { $0 > 5 && $0 < 130 }.max()
    }

    public func temps() -> Temps { Temps(cpu: maxOf(cpuKeys), gpu: maxOf(gpuKeys), battery: maxOf(batKeys)) }

    public func detail() -> [SensorGroup] {
        detailSpec.map { g in
            SensorGroup(name: g.name, items: g.keys.compactMap { k in
                SMC.shared.readFloat(k.key).map { SensorItem(label: k.label, value: $0) }
            })
        }
    }

    public func manualMode(_ id: Int) -> Bool? {
        guard let value = SMC.shared.readUInt8("F\(id)Md"), value <= 1 else { return nil }
        return value == 1
    }

    public func fans() -> [FanReading] {
        let smc = SMC.shared
        return (0..<fanCount).compactMap { i in
            guard let ac = smc.readFloat("F\(i)Ac"), let mn = smc.readFloat("F\(i)Mn"), let mx = smc.readFloat("F\(i)Mx") else { return nil }
            return FanReading(id: i, actual: ac, min: mn, max: mx,
                              target: smc.readFloat("F\(i)Tg") ?? 0,
                              manual: manualMode(i))
        }
    }
}
