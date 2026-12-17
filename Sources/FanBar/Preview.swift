#if PREVIEW
import AppKit
import FanCore

/// 只在制作截图时编译：swift build -Xswiftc -DPREVIEW。
/// 显示的是示例数据，依次停在各界面并打印窗口编号，不会改动风扇设置。
extension AppDelegate {
    func preview() {
        let d = UserDefaults.standard
        let steps: [(String, () -> Void)] = [
            ("dark", { d.set(2, forKey: "theme"); self.show(.main) }),
            ("settings", { self.store.page = .settings }),
            ("light", { d.set(1, forKey: "theme"); self.show(.main) }),
        ]
        func run(_ i: Int) {
            guard i < steps.count else { d.removeObject(forKey: "theme"); NSApp.terminate(nil); return }
            steps[i].1()
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.store.loadSample(steps[i].0 == "dark" ? .curve : .auto)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    print(steps[i].0, self.panel.windowNumber); fflush(stdout)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { run(i + 1) }
                }
            }
        }
        store.timer?.invalidate()
        d.set(false, forKey: Module.sensors.key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { run(0) }
    }
}

extension Store {
    func loadSample(_ mode: FanMode) {
        config.mode = mode
        let gb: UInt64 = 1 << 30
        func app(_ path: String, _ cpu: Double, _ mem: Double) -> AppUsage {
            AppUsage(id: path, name: ProcessMonitor.name(path), cpu: cpu, memory: UInt64(mem * Double(gb)), icon: path.hasSuffix(".app") ? NSWorkspace.shared.icon(forFile: path) : nil)
        }
        let apps = [app("/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app", 42.6, 2.31), app("/System/Applications/Music.app", 12.4, 0.64),
                    app("/usr/local/bin/node", 9.8, 0.87), app("/System/Applications/Notes.app", 4.1, 0.42),
                    app("/System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer", 1.7, 0.29)]
        daemonOnline = true
        lastError = nil
        temps = Temps(cpu: 62, gpu: 55, battery: 31)
        for i in fans.indices {
            fans[i].actual = fans[i].min + (fans[i].max - fans[i].min) * 0.25
            fans[i].manual = config.mode != .auto
        }
        config.curve = FanConfig.balanced
        confirmSample(mode)
        stats = SystemStats(cpu: 0.18, memoryUsed: UInt64(9.4 * Double(gb)), memoryTotal: 16 * gb)
        topCPU = apps
        topMemory = apps.sorted { $0.memory > $1.memory }
    }

    private func confirmSample(_ mode: FanMode) {
        sync = ConfigSync()
        sync.receive(DaemonStatus(config: config, controlling: mode != .auto, lastError: nil,
                                  state: mode == .auto ? .automatic : .manual), revision: 0)
    }
}
#endif
