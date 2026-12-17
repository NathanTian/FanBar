import XCTest
@testable import FanCore

private final class FakeFans: FanHardware {
    var fanCount = 2
    var probes = ["Tp01": 55.0, "Tp02": 60, "Tg01": 50]
    var modes = [false, false]
    var targets = [Double]()
    var missing = Set<Int>()
    var rejectRelease: Int?
    var ignoreRelease: Int?
    var rejectTarget: Int?
    var unreadable: Int?
    var minimum = 2000.0
    /// 模式写入后要经过多少次等待才生效，模拟真实 SMC 的延迟。
    var lag = 0
    private var queued = [(left: Int, id: Int, manual: Bool)]()
    func settle() {
        for i in queued.indices { queued[i].left -= 1 }
        while let first = queued.first, first.left <= 0 {
            modes[first.id] = first.manual
            queued.removeFirst()
        }
    }
    func thermalReadings() -> [String: Double] { probes }
    func fans() -> [FanReading] {
        (0..<fanCount).compactMap { id in
            missing.contains(id) ? nil : FanReading(id: id, actual: 2100, min: minimum, max: 6000,
                                                    target: 2100, manual: manualMode(id))
        }
    }
    func manualMode(_ id: Int) -> Bool? { unreadable == id ? nil : modes[id] }
    func setManual(_ id: Int, _ manual: Bool) -> Bool {
        if !manual && rejectRelease == id { return false }
        if !manual && ignoreRelease == id { return true }
        if lag > 0 { queued.append((lag, id, manual)) } else { modes[id] = manual }
        return true
    }
    func setTarget(_ id: Int, _ rpm: Double) -> Bool {
        targets.append(rpm)
        return id != rejectTarget
    }
}

final class FanControllerTests: XCTestCase {
    private let hw = FakeFans()
    private lazy var loop = FanController(hw)
    private var config = FanConfig()

    override func setUp() {
        config.mode = .fixed
        XCTAssertTrue(loop.release())
    }

    private func expectAuto(file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(loop.state, .automatic, file: file, line: line)
        XCTAssertEqual(hw.modes, [false, false], file: file, line: line)
    }

    func testRampAndBounds() {
        config.fixedPercent = 100
        loop.tick(config)
        XCTAssertEqual(hw.targets, [2900, 2900])
        for _ in 0..<10 { loop.tick(config) }
        XCTAssertEqual(hw.targets.last, 6000)
        config.fixedPercent = 0
        loop.tick(config)
        XCTAssertEqual(hw.targets.last, 5700)
        for _ in 0..<20 { loop.tick(config) }
        XCTAssertEqual(hw.targets.last, 2000)
    }

    func testFailedReleaseRetriedEvenIfUserChangesMode() {
        loop.tick(config)
        hw.rejectRelease = 0
        loop.tick(FanConfig())
        XCTAssertEqual(hw.modes, [true, false])
        XCTAssertEqual(loop.state, .unconfirmed)
        XCTAssertNotNil(loop.error)
        hw.rejectRelease = nil
        loop.tick(config)
        expectAuto()
        loop.tick(config)
        XCTAssertEqual(loop.state, .manual)
    }

    func testSilentFailureOnCurveZero() {
        loop.tick(config)
        hw.ignoreRelease = 1
        config.mode = .curve
        config.curve = [CurvePoint(temp: 30, percent: 0)]
        loop.tick(config)
        XCTAssertEqual(loop.state, .unconfirmed)
        hw.ignoreRelease = nil
        loop.tick(config)
        expectAuto()
    }

    func testNoTemperatureBlocksFixed() {
        hw.probes = [:]
        loop.tick(config)
        expectAuto()
        XCTAssertNotNil(loop.error)
        XCTAssertTrue(hw.targets.isEmpty)
    }

    func testHotCoreLostWhileOtherCoreRemainsCool() {
        hw.probes["Tp01"] = 96
        loop.tick(config)
        expectAuto()
        hw.probes.removeValue(forKey: "Tp01")
        for _ in 0..<3 { loop.tick(config); expectAuto() }
        hw.probes["Tp01"] = 83
        loop.tick(config)
        expectAuto()
        loop.tick(config)
        XCTAssertEqual(loop.state, .manual)
    }

    func testLostGPUAndMissingCurveSource() {
        loop.tick(config)
        hw.probes.removeValue(forKey: "Tg01")
        loop.tick(config)
        expectAuto()
        config.mode = .curve
        config.source = .gpu
        let fresh = FanController(hw)
        fresh.release()
        fresh.tick(config)
        XCTAssertEqual(fresh.state, .automatic)
        XCTAssertNotNil(fresh.error)
    }

    func testFanReadingsMissingOrInvalid() {
        loop.tick(config)
        for missing in [[0], [0, 1]] {
            hw.missing = Set(missing)
            loop.tick(config)
            expectAuto()
            XCTAssertNotNil(loop.error)
        }
        hw.missing = []
        for invalid in [Double.nan, -1, 6001] {
            hw.minimum = invalid
            loop.tick(config)
            expectAuto()
            XCTAssertNotNil(loop.error)
        }
    }

    func testPartialWriteRollsBackBothFansAndDiscardsTargets() {
        hw.rejectTarget = 1
        loop.tick(config)
        expectAuto()
        XCTAssertNotNil(loop.error)
        hw.rejectTarget = nil
        loop.tick(config)
        XCTAssertEqual(hw.targets.last, 2900)
    }

    func testUnknownModeNeverReportedAutomatic() {
        hw.unreadable = 0
        loop.tick(config)
        XCTAssertEqual(loop.state, .unconfirmed)
        XCTAssertNotNil(loop.error)
        hw.unreadable = nil
        loop.tick(FanConfig())
        expectAuto()
    }

    func testSlowModeSwitchStillTakesControl() {
        hw.lag = 5
        loop.tick(config)
        XCTAssertEqual(loop.state, .manual)
        XCTAssertNil(loop.error)
        XCTAssertEqual(hw.targets, [2900, 2900])
        loop.tick(FanConfig())
        expectAuto()
    }

    func testVerySlowSwitchWaitsAcrossTicks() {
        hw.lag = 45
        loop.tick(config)
        XCTAssertEqual(loop.state, .unconfirmed)
        XCTAssertTrue(hw.targets.isEmpty)
        loop.tick(config)
        XCTAssertEqual(loop.state, .manual)
    }

    func testStaleAutomaticReadingIsNotTrusted() {
        hw.lag = 45
        loop.tick(config)                    // 手动指令还在路上，回读仍是自动
        XCTAssertEqual(hw.modes, [false, false])
        loop.tick(FanConfig())               // 此时用户切回自动，必须重新写一次
        for _ in 0..<100 { hw.settle() }
        loop.tick(FanConfig())
        expectAuto()
    }

    func testSwitchNeverHappens() {
        hw.lag = 10_000
        for _ in 0..<3 { loop.tick(config) }
        XCTAssertNotEqual(loop.state, .manual)
        XCTAssertTrue(hw.targets.isEmpty)
    }

    func testStartupAndSleepRelease() {
        hw.modes = [true, true]
        let fresh = FanController(hw)
        fresh.tick(config)
        XCTAssertEqual(hw.modes, [false, false])
        fresh.tick(config)
        XCTAssertEqual(hw.modes, [true, true])
        XCTAssertTrue(fresh.release())
        XCTAssertEqual(hw.modes, [false, false])
    }
}
