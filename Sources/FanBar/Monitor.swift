import AppKit
import FanCore
import IOKit.ps

/// 面板上可以单独开关的内容，顺序就是显示顺序。
enum Module: String, CaseIterable, Identifiable {
    case temps, usage, control, fans, topCPU, topMemory, network, disk, power, sensors
    var id: String { rawValue }
    var title: String {
        switch self {
        case .temps: return "温度概览"
        case .usage: return "CPU 与内存占用"
        case .control: return "风扇控制"
        case .fans: return "风扇转速"
        case .topCPU: return "CPU 占用 Top 5"
        case .topMemory: return "内存占用 Top 5"
        case .network: return "网速"
        case .disk: return "磁盘空间"
        case .power: return "电池与功耗"
        case .sensors: return "传感器明细"
        }
    }
    var key: String { "show." + rawValue }
    var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    /// 网速、磁盘、电池默认关闭，免得面板太长。
    static var defaults: [String: Any] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.key, ![.network, .disk, .power].contains($0)) })
    }
}

struct AppUsage: Identifiable {
    var id: String          // App 或可执行文件的路径
    var name: String
    var cpu: Double         // 100 = 占满一个核心
    var memory: UInt64
    var icon: NSImage?

    var isApp: Bool { id.hasSuffix(".app") }
    /// 没有自带图标的程序：系统进程用齿轮，其余（node、python 等命令行程序）用终端。
    var symbol: String {
        let system = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/", "/Library/Apple/"]
        return system.contains(where: id.hasPrefix) || !id.hasPrefix("/") ? "gearshape.fill" : "terminal.fill"
    }
}

struct SystemStats {
    var cpu: Double?                     // 0...1
    var memoryUsed: UInt64 = 0
    var memoryTotal: UInt64 = ProcessInfo.processInfo.physicalMemory
    var swapUsed: UInt64 = 0
    var down: Double?, up: Double?       // 字节/秒
    var diskFree: Int64 = 0, diskTotal: Int64 = 0
    var battery: Int?
    var charging = false
}

/// 系统占用采集。占用率和网速靠两次采样的差值计算，所以只在同一个串行队列上使用。
final class SystemMonitor: @unchecked Sendable {
    private var lastTicks: (busy: UInt64, total: UInt64)?
    private var lastNet: (time: TimeInterval, rx: UInt64, tx: UInt64)?

    func cpuUsage() -> Double? {
        var count: natural_t = 0, infoCount: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info else { return nil }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        var busy: UInt64 = 0, total: UInt64 = 0
        for i in 0..<Int(count) {
            for state in 0..<Int(CPU_STATE_MAX) {
                let t = UInt64(UInt32(bitPattern: info[i * Int(CPU_STATE_MAX) + state]))
                total += t
                if state != Int(CPU_STATE_IDLE) { busy += t }
            }
        }
        defer { lastTicks = (busy, total) }
        guard let last = lastTicks, total > last.total, busy >= last.busy else { return nil }
        return Double(busy - last.busy) / Double(total - last.total)
    }

    func fillMemory(_ s: inout SystemStats) {
        var vm = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let r = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { host_statistics64(host, HOST_VM_INFO64, $0, &n) }
        }
        if r == KERN_SUCCESS {
            // 与「活动监视器」的「已使用内存」口径一致：App 内存 + 联动 + 已压缩
            let app = UInt64(vm.internal_page_count) - min(UInt64(vm.purgeable_count), UInt64(vm.internal_page_count))
            s.memoryUsed = (app + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * UInt64(getpagesize())
        }
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { s.swapUsed = swap.xsu_used }
    }

    /// 只统计 en*（Wi-Fi 和有线）；算上代理的虚拟网卡会重复计数。
    func fillNetwork(_ s: inout SystemStats) {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var len = 0
        guard sysctl(&mib, 6, nil, &len, nil, 0) == 0 else { return }
        var buf = [UInt8](repeating: 0, count: len)
        guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0 else { return }
        var rx: UInt64 = 0, tx: UInt64 = 0
        buf.withUnsafeBytes { raw in
            var off = 0
            while off + MemoryLayout<if_msghdr>.size <= len {
                let h = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr.self)
                if h.ifm_msglen == 0 { break }
                if Int32(h.ifm_type) == RTM_IFINFO2, off + MemoryLayout<if_msghdr2>.size <= len {
                    let h2 = raw.loadUnaligned(fromByteOffset: off, as: if_msghdr2.self)
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    if if_indextoname(UInt32(h2.ifm_index), &name) != nil, String(cString: name).hasPrefix("en") {
                        rx += h2.ifm_data.ifi_ibytes; tx += h2.ifm_data.ifi_obytes
                    }
                }
                off += Int(h.ifm_msglen)
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if let l = lastNet, now > l.time, now - l.time < 10, rx >= l.rx, tx >= l.tx {
            s.down = Double(rx - l.rx) / (now - l.time)
            s.up = Double(tx - l.tx) / (now - l.time)
        }
        lastNet = (now, rx, tx)
    }

    func fillDisk(_ s: inout SystemStats) {
        let v = try? URL(fileURLWithPath: "/System/Volumes/Data").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        s.diskFree = v?.volumeAvailableCapacityForImportantUsage ?? 0
        s.diskTotal = Int64(v?.volumeTotalCapacity ?? 0)
    }

    func fillBattery(_ s: inout SystemStats) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for src in list {
            guard let d = IOPSGetPowerSourceDescription(blob, src)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            s.battery = d[kIOPSCurrentCapacityKey] as? Int
            s.charging = d[kIOPSIsChargingKey] as? Bool ?? false
        }
    }
}

/// 按 App 汇总的进程占用。同样只在采集队列上使用。
final class ProcessMonitor: @unchecked Sendable {
    private var last: [Int32: Double] = [:]
    private var lastTime: TimeInterval = 0
    private var icons: [String: NSImage] = [:]

    /// ps 能读到系统进程，所以不需要 root。首次采样没有差值，先用 ps 自带的平均占用。
    func sample() -> [AppUsage] {
        guard let text = Self.ps() else { return [] }
        let now = ProcessInfo.processInfo.systemUptime
        let dt = now - lastTime
        let usable = lastTime > 0 && dt < 10
        var times: [Int32: Double] = [:]
        var apps: [String: AppUsage] = [:]
        for line in text.split(separator: "\n") {
            let f = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard f.count == 5, let pid = Int32(f[0]), let avg = Double(f[1]), let rss = UInt64(f[2]) else { continue }
            let path = f[4].trimmingCharacters(in: .whitespaces)
            if path == "/bin/ps" { continue }
            let t = Self.seconds(f[3])
            times[pid] = t
            let cpu = usable ? (last[pid].map { max(0, t - $0) / dt * 100 } ?? 0) : avg
            let key = Self.owner(path)
            var a = apps[key] ?? AppUsage(id: key, name: Self.name(key), cpu: 0, memory: 0)
            a.cpu += cpu
            a.memory += Self.footprint(pid) ?? rss * 1024
            apps[key] = a
        }
        last = times; lastTime = now
        return Array(apps.values)
    }

    func top(_ list: [AppUsage], by order: (AppUsage, AppUsage) -> Bool) -> [AppUsage] {
        list.sorted(by: order).prefix(5).map { a in
            var a = a
            if a.isApp, icons[a.id] == nil { icons[a.id] = NSWorkspace.shared.icon(forFile: a.id) }
            a.icon = icons[a.id]
            return a
        }
    }

    private static func ps() -> String? {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Axo", "pid=,pcpu=,rss=,time=,comm="]
        p.environment = ["LC_ALL": "en_US.UTF-8"]
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// "12:34.56"、"1:02:03" 或 "1-02:03:04" => 秒
    static func seconds(_ s: Substring) -> Double {
        let d = s.split(separator: "-")
        let days = d.count == 2 ? Double(d[0]) ?? 0 : 0
        return days * 86400 + (d.last ?? "").split(separator: ":").reduce(0) { $0 * 60 + (Double($1) ?? 0) }
    }

    /// Helper 进程算到最外层的 App 头上。
    static func owner(_ path: String) -> String {
        guard path.hasPrefix("/"), let r = path.range(of: ".app/") else { return path }
        return String(path[..<r.lowerBound]) + ".app"
    }

    static func name(_ key: String) -> String {
        key.hasSuffix(".app") ? FileManager.default.displayName(atPath: key).replacingOccurrences(of: ".app", with: "")
            : (key as NSString).lastPathComponent
    }

    /// 与「活动监视器」相同的内存口径；系统进程读不到时由调用方改用常驻内存。
    private static func footprint(_ pid: Int32) -> UInt64? {
        var u = rusage_info_v4()
        let r = withUnsafeMutablePointer(to: &u) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return r == 0 ? u.ri_phys_footprint : nil
    }
}
