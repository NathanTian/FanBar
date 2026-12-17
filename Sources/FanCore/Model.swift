import Foundation

public enum FanMode: String, Sendable, Codable, CaseIterable { case auto, fixed, curve }
public enum TempSource: String, Sendable, Codable, CaseIterable { case cpu, gpu, hottest }

public struct CurvePoint: Sendable, Codable, Equatable {
    public var temp: Double
    public var percent: Double
    public init(temp: Double, percent: Double) { self.temp = temp; self.percent = percent }
}

public struct FanConfig: Sendable, Codable, Equatable {
    public var mode: FanMode = .auto
    public var fixedPercent: Double = 50
    public var source: TempSource = .hottest
    public var curve: [CurvePoint] = FanConfig.balanced
    public init() {}

    public static let quiet = [CurvePoint(temp: 55, percent: 0), CurvePoint(temp: 70, percent: 20), CurvePoint(temp: 80, percent: 50), CurvePoint(temp: 90, percent: 100)]
    public static let balanced = [CurvePoint(temp: 45, percent: 0), CurvePoint(temp: 60, percent: 25), CurvePoint(temp: 70, percent: 50), CurvePoint(temp: 80, percent: 80), CurvePoint(temp: 90, percent: 100)]
    public static let aggressive = [CurvePoint(temp: 40, percent: 20), CurvePoint(temp: 55, percent: 45), CurvePoint(temp: 65, percent: 75), CurvePoint(temp: 75, percent: 100)]

    /// 按温度在折线上线性插值，返回 0...100；低于第一个点取第一个点的值，高于最后一个点取最后一个点的值。
    public func percent(atTemp t: Double) -> Double {
        let pts = curve.sorted { $0.temp < $1.temp }
        guard let first = pts.first, let last = pts.last else { return 0 }
        if t <= first.temp { return first.percent }
        if t >= last.temp { return last.percent }
        for (a, b) in zip(pts, pts.dropFirst()) where t <= b.temp {
            let span = b.temp - a.temp
            return span <= 0 ? b.percent : a.percent + (b.percent - a.percent) * (t - a.temp) / span
        }
        return last.percent
    }
}

/// 过热保护：到 limit 就交还系统，降到 resume 以下才允许重新接管，避免在临界温度附近来回切换。
public struct OverheatGuard {
    public static let limit = 95.0, resume = 85.0
    public private(set) var tripped = false
    public init() {}

    private var coolSamples = 0

    /// 温度缺失也进入保护。连续两个完整的低温样本才允许重新接管。
    public mutating func update(_ temp: Double?) -> Bool {
        guard let t = temp, t.isFinite, t > 5, t < Self.limit else {
            tripped = true
            coolSamples = 0
            return true
        }
        if tripped {
            coolSamples = t < Self.resume ? coolSamples + 1 : 0
            if coolSamples >= 2 { tripped = false }
        }
        return tripped
    }
}

public struct FanRequest: Sendable, Codable {
    public var cmd: String            // "status" | "set"
    public var config: FanConfig?
    public init(cmd: String, config: FanConfig? = nil) { self.cmd = cmd; self.config = config }
}

public enum ControlState: String, Sendable, Codable { case automatic, manual, unconfirmed }

public struct DaemonStatus: Sendable, Codable {
    public var config: FanConfig
    // 旧客户端仍使用 controlling，旧服务缺少 state 时界面提示升级。
    public var controlling: Bool
    public var state: ControlState?
    public var lastError: String?
    public init(config: FanConfig, controlling: Bool, lastError: String?, state: ControlState? = nil) {
        self.config = config; self.controlling = controlling; self.lastError = lastError; self.state = state
    }
}

public enum Paths {
    public static let socket = "/var/run/fancontrol.sock"
    public static let configDir = "/Library/Application Support/FanControl"
    public static let configFile = configDir + "/config.json"
}
