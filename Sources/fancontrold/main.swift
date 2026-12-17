import Foundation
import FanCore
import IOKit
import IOKit.pwr_mgt

// 以 root 运行的风扇控制守护进程。
// 负责：持久化配置、每 2 秒按配置写 SMC（所以睡眠唤醒/系统抢回控制后会自动重新接管）、退出时交还系统。

let queue = DispatchQueue(label: "fancontrold")
let sensors = Sensors()
let tickInterval = 2.0
let controller = FanController(sensors)
var config = loadConfig()
var sleeping = false
var saveError: String?

func loadConfig() -> FanConfig {
    guard let d = FileManager.default.contents(atPath: Paths.configFile),
          let c = try? JSONDecoder().decode(FanConfig.self, from: d) else { return FanConfig() }
    return c
}

func saveConfig(_ proposed: FanConfig) throws {
    try FileManager.default.createDirectory(atPath: Paths.configDir, withIntermediateDirectories: true)
    try JSONEncoder().encode(proposed).write(to: URL(fileURLWithPath: Paths.configFile), options: .atomic)
}

func tick() {
    if !sleeping { controller.tick(config) }
}

@discardableResult
func releaseBeforeStopping() -> Bool {
    for _ in 0..<5 {
        if controller.release() { return true }
        usleep(100_000)
    }
    fputs("未能确认所有风扇已恢复自动模式\n", stderr)
    return false
}

func status() -> DaemonStatus {
    DaemonStatus(config: config, controlling: controller.state == .manual,
                 lastError: controller.error ?? saveError, state: controller.state)
}

func handle(_ line: Data) -> Data {
    if let req = try? JSONDecoder().decode(FanRequest.self, from: line), req.cmd == "set", let c = req.config {
        do {
            try saveConfig(c)
            config = c
            saveError = nil
        } catch {
            // 保存失败也必须允许用户立即停止手动控制。
            if c.mode == .auto { config = c }
            saveError = "设置保存失败，请检查磁盘。重启后可能仍使用旧设置。"
        }
        tick()
    }
    var out = (try? JSONEncoder().encode(status())) ?? Data()
    out.append(10)
    return out
}

func openListener() -> Int32 {
    unlink(Paths.socket)
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
        for (i, b) in Paths.socket.utf8.enumerated() where i < buf.count - 1 { buf[i] = b }
    }
    let oldMask = umask(0o117)   // 套接字从创建起就不对其他用户开放
    let bound = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    umask(oldMask)
    // 只有 root 和管理员组(admin)能下发指令；转速始终被限制在 SMC 报告的 min...max 内
    guard bound == 0, chown(Paths.socket, 0, 80) == 0, chmod(Paths.socket, 0o660) == 0, listen(fd, 8) == 0 else {
        perror("bind/listen"); exit(1)
    }

    return fd
}

func serve(_ fd: Int32) {
    while true {
        let c = accept(fd, nil, nil)
        if c < 0 { continue }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while !data.contains(10), data.count < 65536 {
            let n = read(c, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
        }
        let reply = queue.sync { handle(data) }
        _ = reply.withUnsafeBytes { write(c, $0.baseAddress, reply.count) }
        close(c)
    }
}

signal(SIGPIPE, SIG_IGN)

// 安装脚本用的命令，不启动控制循环，也不修改本机配置。除 --release 外都只读。
func fail(_ message: String) -> Never {
    fputs(message + "\n", stderr)
    exit(1)
}

switch Array(CommandLine.arguments.dropFirst()) {
case ["--check-hardware"]:
    guard let n = sensors.detectedFanCount else { fail("无法读取风扇数量，请稍后重试。") }
    guard n > 0 else { fail("此机型没有风扇，仅支持系统监控。") }
    let fans = sensors.fans()
    guard fans.count == n, fans.allSatisfy(\.usable),
          sensors.thermalReadings().keys.contains(where: { $0.hasPrefix("Tp") || $0.hasPrefix("TC") })
    else { fail("风扇或 CPU 温度读数不完整，暂不安装。") }
    print("硬件检查通过，检测到 \(n) 个风扇。")
    exit(0)
case ["--release"]:
    // 安装和卸载时，在旧服务停止后调用。旧服务退出时可能没真正交还，所以这里重新写一次。
    guard geteuid() == 0 else { fail("交还风扇需要 root 运行") }
    guard releaseBeforeStopping() else { fail("未确认风扇已交还系统，请稍后重试。") }
    usleep(1_500_000)   // 等迟到的手动指令落定后再核对一次
    guard releaseBeforeStopping(), (0..<controller.count).allSatisfy({ sensors.manualMode($0) == false })
    else { fail("未确认风扇已交还系统，请稍后重试。") }
    exit(0)
case ["--check-service"]:
    guard let st = DaemonClient.send(FanRequest(cmd: "status")),
          let state = st.state, state != .unconfirmed else { exit(1) }
    if let warning = st.lastError { fputs(warning + "\n", stderr) }
    exit(0)
case []: break
default: fail("未知参数")
}

guard geteuid() == 0 else { fail("fancontrold 需要 root 运行") }
guard SMC.shared.isOpen, controller.count > 0 else { fail("打不开 SMC 或没有风扇") }
// 持有独占锁直至退出，第二个服务不得覆盖第一个服务的套接字。
let lockFD = open("/var/run/com.nathan.fancontrold.lock", O_CREAT | O_RDWR, 0o600)
guard lockFD >= 0, flock(lockFD, LOCK_EX | LOCK_NB) == 0 else { fail("后台服务已在运行或无法获取锁") }

controller.release()       // 上次若异常退出，风扇可能还停在手动

var signalSources: [DispatchSourceSignal] = []
for sig in [SIGTERM, SIGINT] {
    signal(sig, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: sig, queue: queue)
    src.setEventHandler { releaseBeforeStopping(); exit(0) }
    src.resume()
    signalSources.append(src)
}


// 睡眠前交还系统控制，唤醒后按设置重新接管。回调跑在 queue 上，和其它状态访问串行。
var rootPort: io_connect_t = 0
var notifyPort: IONotificationPortRef?
var notifier: io_object_t = 0
func powerCallback(_ refcon: UnsafeMutableRawPointer?, _ service: io_service_t, _ type: UInt32, _ arg: UnsafeMutableRawPointer?) {
    switch type {
    case 0xe0000270:   // kIOMessageCanSystemSleep
        IOAllowPowerChange(rootPort, Int(bitPattern: arg))
    case 0xe0000280:   // kIOMessageSystemWillSleep
        sleeping = true
        releaseBeforeStopping()
        IOAllowPowerChange(rootPort, Int(bitPattern: arg))
    case 0xe0000300:   // kIOMessageSystemHasPoweredOn
        sleeping = false
        tick()
    default: break
    }
}
rootPort = IORegisterForSystemPower(nil, &notifyPort, powerCallback, &notifier)
guard rootPort != 0, let powerPort = notifyPort else { fail("无法监听睡眠事件，取消风扇接管。") }
IONotificationPortSetDispatchQueue(powerPort, queue)

let listener = openListener()
let timer = DispatchSource.makeTimerSource(queue: queue)
timer.schedule(deadline: .now(), repeating: tickInterval)
timer.setEventHandler { tick() }
timer.resume()

Thread.detachNewThread { serve(listener) }
dispatchMain()
