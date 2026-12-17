import Foundation

/// 生产服务与测试共用相同的控制逻辑。调用方必须串行访问。
public protocol FanHardware: AnyObject {
    var fanCount: Int { get }
    func thermalReadings() -> [String: Double]
    func fans() -> [FanReading]
    func manualMode(_ id: Int) -> Bool?
    func setManual(_ id: Int, _ manual: Bool) -> Bool
    func setTarget(_ id: Int, _ rpm: Double) -> Bool
    /// 两次回读之间的短暂等待。
    func settle()
}

extension Sensors: FanHardware {
    public func setManual(_ id: Int, _ manual: Bool) -> Bool {
        SMC.shared.writeUInt8("F\(id)Md", manual ? 1 : 0)
    }

    public func setTarget(_ id: Int, _ rpm: Double) -> Bool {
        SMC.shared.writeFloat("F\(id)Tg", rpm)
    }

    public func settle() { usleep(20_000) }
}

extension FanReading {
    public var usable: Bool {
        actual.isFinite && actual >= 0 && min.isFinite && max.isFinite &&
        min >= 0 && max > min && manual != nil
    }
}

public final class FanController {
    private let hardware: FanHardware
    public let count: Int
    private var knownKeys = Set<String>()
    private var guardState = OverheatGuard()
    private var targets = [Int: Double]()
    private var needsRelease = true
    /// 发出过手动指令、且尚未确认交还。此时回读到「自动」可能只是旧值，不能当真。
    private var commanded = true
    private var waitingTicks = 0
    private static let settleSteps = 30   // 每步 20 毫秒，最多等 0.6 秒，不能超过客户端 2 秒的超时
    private static let maxWaitingTicks = 3
    public private(set) var state = ControlState.unconfirmed
    public private(set) var error: String?

    public init(_ hardware: FanHardware) {
        self.hardware = hardware
        count = hardware.fanCount
    }

    /// 硬件切换模式有延迟，写入后马上回读可能还是旧值，所以要等一小会儿。
    private func confirm(_ manual: Bool) -> Bool {
        for step in 0...Self.settleSteps {
            if (0..<count).allSatisfy({ hardware.manualMode($0) == manual }) { return true }
            if step < Self.settleSteps { hardware.settle() }
        }
        return false
    }

    /// 即使某一台失败，也必须继续尝试其他风扇。写入后逐台回读。
    @discardableResult
    public func release(_ reason: String? = nil) -> Bool {
        targets.removeAll()
        waitingTicks = 0
        var verified = count > 0 && hardware.fanCount == count
        for id in 0..<count where commanded || hardware.manualMode(id) != false {
            if !hardware.setManual(id, false) { verified = false }
        }
        if !confirm(false) { verified = false }
        needsRelease = !verified
        if verified { commanded = false }
        state = verified ? .automatic : .unconfirmed
        error = verified ? reason : "尚未确认所有风扇已交还系统，将继续重试。"
        return verified
    }

    public func tick(_ config: FanConfig) {
        let readings = hardware.thermalReadings().filter { $0.value > 5 && $0.value < 130 }
        knownKeys.formUnion(readings.keys)
        let cpu = readings.filter { $0.key.hasPrefix("Tp") || $0.key.hasPrefix("TC") }.values.max()
        let gpu = readings.filter { $0.key.hasPrefix("Tg") }.values.max()
        let temps = Temps(cpu: cpu, gpu: gpu)
        let complete = cpu != nil && readings.count == knownKeys.count
        let protected = guardState.update(complete ? temps.hottest : nil)

        // 上次交还未确认，先完成交还，本周期不能再次切手动。
        if needsRelease { release(); return }
        if config.mode == .auto { release(); return }
        guard complete else { release("温度读数缺失，暂停手动控制。"); return }
        guard !protected else {
            release("温度保护中，连续两次低于 85°C 后恢复。")
            return
        }

        var percent = config.fixedPercent
        if config.mode == .curve {
            guard let t = temps.value(for: config.source) else {
                release("所选温度传感器不可用，暂停曲线控制。")
                return
            }
            percent = config.percent(atTemp: t)
            if percent <= 0 { release(); return }
        }
        let fans = hardware.fans()
        guard percent.isFinite, (0...100).contains(percent), fans.count == count,
              Set(fans.map(\.id)) == Set(0..<count), fans.allSatisfy(\.usable) else {
            release("风扇数据或目标值异常，暂停手动控制。")
            return
        }

        for id in 0..<count where hardware.manualMode(id) != true {
            commanded = true
            guard hardware.setManual(id, true) else {
                release("风扇 \(id + 1) 拒绝切换到手动，暂停手动控制。")
                return
            }
        }
        // 还没切换完就留到下个周期再看，连续多次仍不成功才放弃。
        guard confirm(true) else {
            waitingTicks += 1
            if waitingTicks >= Self.maxWaitingTicks {
                release("风扇迟迟没有切换到手动，暂停手动控制。")
            } else {
                state = .unconfirmed
                error = "正在等待风扇切换到手动…"
            }
            return
        }
        waitingTicks = 0

        var nextTargets = [Int: Double]()
        for fan in fans {
            let id = fan.id
            let desired = fan.min + (fan.max - fan.min) * (percent / 100)
            let from = targets[id] ?? fan.actual
            let next = min(max(desired, from - 300), from + 800)
            let rpm = min(max(next, fan.min), fan.max)
            guard hardware.setTarget(id, rpm) else {
                release("风扇 \(id + 1) 转速写入失败，暂停手动控制。")
                return
            }
            nextTargets[id] = rpm
        }
        targets = nextTargets
        state = .manual
        error = nil
    }
}
