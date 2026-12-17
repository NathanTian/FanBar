import SwiftUI
import ServiceManagement
import FanCore

enum Page { case main, settings }

@MainActor
final class Store: ObservableObject {
    @Published var page = Page.main
    @Published var temps = Temps()
    @Published var fans: [FanReading] = []
    @Published var groups: [SensorGroup] = []
    @Published var stats = SystemStats()
    @Published var watts: Double?
    @Published var topCPU: [AppUsage] = []
    @Published var topMemory: [AppUsage] = []
    @Published var config = FanConfig()
    @Published var daemonOnline = false
    @Published var lastError: String?
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    @Published var launchError: String?

    /// 面板打开时才采集明细，关着的时候只更新菜单栏需要的数据。
    var panelVisible = false { didSet { if panelVisible && !oldValue { refresh() } } }
    var onUpdate: () -> Void = {}

    private let sensors = Sensors()
    private let system = SystemMonitor()
    private let processes = ProcessMonitor()
    private let queue = DispatchQueue(label: "fanbar.monitor", qos: .utility)
    private var sampling = false
    private(set) var timer: Timer?
    private var pushTask: Task<Void, Never>?
    private let requests = DispatchQueue(label: "fanbar.requests")
    private var polling = false
    @Published var sync = ConfigSync()
    @Published private(set) var detectedFanCount: Int?
    @Published private(set) var checkedService = false

    var automaticConfirmed: Bool {
        guard let n = detectedFanCount, n > 0, fans.count == n,
              fans.allSatisfy({ $0.manual == false }) else { return false }
        return !sync.pending && sync.status?.state == .automatic
    }

    init() {
        UserDefaults.standard.register(defaults: Module.defaults)
        refresh()
        let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    var menuTitle: String {
        switch UserDefaults.standard.integer(forKey: "bar") {
        case 1: return stats.cpu.map { String(format: "%.0f%%", $0 * 100) } ?? "--"
        case 2: return fans.first.map { String(format: "%.0f", $0.actual) } ?? "--"
        case 3: return ""
        default: return temps.cpu.map { String(format: "%.0f°", $0) } ?? "--"
        }
    }

    func refresh() {
        temps = sensors.temps()
        detectedFanCount = sensors.detectedFanCount
        fans = sensors.fans()
        if panelVisible {
            if Module.sensors.isOn { groups = sensors.detail() }
            if Module.power.isOn { watts = SMC.shared.readFloat("PSTR") }
            if !polling && !sync.pending && detectedFanCount != 0 {
                polling = true
                request(FanRequest(cmd: "status"), revision: sync.revision)
            }
        }
        sample()
        onUpdate()
    }

    private func sample() {
        guard !sampling else { return }
        sampling = true
        let visible = panelVisible
        let wantCPU = visible && Module.topCPU.isOn, wantMemory = visible && Module.topMemory.isOn
        let (system, processes) = (system, processes)
        queue.async {
            var s = SystemStats()
            s.cpu = system.cpuUsage()
            if visible {
                if Module.usage.isOn { system.fillMemory(&s) }
                if Module.network.isOn { system.fillNetwork(&s) }
                if Module.disk.isOn { system.fillDisk(&s) }
                if Module.power.isOn { system.fillBattery(&s) }
            }
            let list = wantCPU || wantMemory ? processes.sample() : []
            let cpu = wantCPU ? processes.top(list) { $0.cpu > $1.cpu } : []
            let mem = wantMemory ? processes.top(list) { $0.memory > $1.memory } : []
            DispatchQueue.main.async {
                self.stats = s
                if wantCPU { self.topCPU = cpu }
                if wantMemory { self.topMemory = mem }
                self.sampling = false
                self.onUpdate()
            }
        }
    }

    private func request(_ request: FanRequest, revision: Int) {
        requests.async { [weak self] in
            let reply = DaemonClient.send(request)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if request.cmd == "status" { self.polling = false }
                guard self.sync.receive(reply, revision: revision) else { return }
                self.checkedService = true
                self.daemonOnline = reply != nil
                self.lastError = reply?.lastError
                if let reply {
                    self.config = reply.config
                    self.fans = self.sensors.fans()
                }
            }
        }
    }

    func push() {
        pushTask?.cancel()
        let draft = config
        let revision = sync.edit(draft)
        pushTask = Task {
            if draft.mode != .auto {
                try? await Task.sleep(for: .milliseconds(300))
            }
            guard !Task.isCancelled else { return }
            request(FanRequest(cmd: "set", config: draft), revision: revision)
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        launchError = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch { launchError = "开机自启设置失败：\(error.localizedDescription)" }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}
