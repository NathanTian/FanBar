import SwiftUI
import FanCore

struct MainView: View {
    @EnvironmentObject var store: Store
    let maxHeight: CGFloat

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                Text("FanBar").font(.title3.bold())
                Spacer()
                Glyph("gearshape", "设置  ⌘,") { store.page = .settings }
                Glyph("power", "退出  ⌘Q") { NSApp.terminate(nil) }
            }
            FitScroll(limit: maxHeight - 37) {
                VStack(spacing: 9) {
                    ForEach(Module.allCases.filter(\.isOn)) { section($0) }
                    if !Module.allCases.contains(where: \.isOn) {
                        Text("没有显示任何内容，可在设置里打开。").font(.callout).foregroundStyle(.secondary).padding(.vertical, 20)
                    }
                }
            }
        }
    }

    @ViewBuilder private func section(_ m: Module) -> some View {
        switch m {
        case .temps: Card { TempRow() }
        case .usage: Card { UsageRow(stats: store.stats) }
        case .control: Card(title: m.title) { FanControls() }
        case .fans: Card(title: m.title) {
            if store.fans.isEmpty { Text(store.detectedFanCount == 0 ? "无风扇" : "暂时无法读取转速").font(.caption) }
            ForEach(store.fans) { FanRow(fan: $0) }
        }
        case .topCPU: Card(title: m.title) { TopList(items: store.topCPU, value: \.cpu) { String(format: "%.1f%%", $0.cpu) } }
        case .topMemory: Card(title: m.title) { TopList(items: store.topMemory, value: { Double($0.memory) }) { memory($0.memory) } }
        case .network:
            Card {
                Pair(("下载", store.stats.down.map(speed) ?? "--"), ("上传", store.stats.up.map(speed) ?? "--"))
            }
        case .disk:
            Card(title: m.title) {
                let s = store.stats
                HStack {
                    Text("可用 " + s.diskFree.formatted(.byteCount(style: .file)))
                    Spacer()
                    Text("共 " + s.diskTotal.formatted(.byteCount(style: .file))).foregroundStyle(.secondary)
                }.font(.callout).monospacedDigit()
                Bar(value: s.diskTotal > 0 ? 1 - Double(s.diskFree) / Double(s.diskTotal) : 0)
            }
        case .power:
            Card {
                Pair((store.stats.charging ? "电池（充电中）" : "电池", store.stats.battery.map { "\($0)%" } ?? "--"),
                     ("整机功耗", store.watts.map { String(format: "%.1f W", $0) } ?? "--"))
            }
        case .sensors: Card(title: m.title) { DetailTemps() }
        }
    }
}

func memory(_ b: UInt64) -> String {
    let mb = Double(b) / 1_048_576
    return mb >= 1024 ? String(format: "%.2f GB", mb / 1024) : String(format: "%.0f MB", mb)
}

func speed(_ b: Double) -> String {
    b >= 1_000_000 ? String(format: "%.1f MB/s", b / 1_000_000) : String(format: "%.0f KB/s", b / 1000)
}

func heat(_ v: Double?) -> Color {
    guard let v else { return .primary }
    return v >= 85 ? .red : v >= 70 ? .orange : .primary
}

struct Pair: View {
    let items: [(String, String)]
    init(_ items: (String, String)...) { self.items = items }
    var body: some View {
        HStack {
            ForEach(items, id: \.0) { name, value in
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.caption).foregroundStyle(.secondary)
                    Text(value).font(.title3.weight(.semibold)).monospacedDigit()
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct UsageRow: View {
    let stats: SystemStats
    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            item("CPU 占用", stats.cpu.map { String(format: "%.0f%%", $0 * 100) } ?? "--", stats.cpu ?? 0, nil)
            item("内存占用", memory(stats.memoryUsed), Double(stats.memoryUsed) / Double(max(stats.memoryTotal, 1)),
                 stats.swapUsed > 0 ? "交换 " + memory(stats.swapUsed) : nil)
        }
    }
    private func item(_ name: String, _ value: String, _ part: Double, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(name)
                Spacer()
                if let note { Text(note).monospacedDigit() }
            }.font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Bar(value: part)
        }.frame(maxWidth: .infinity)
    }
}

struct TopList: View {
    let items: [AppUsage]
    let value: (AppUsage) -> Double
    let label: (AppUsage) -> String
    var body: some View {
        let top = max(items.map(value).max() ?? 0, 0.0001)
        if items.isEmpty { Text("正在读取…").font(.caption).foregroundStyle(.secondary) }
        ForEach(items) { a in
            HStack(spacing: 8) {
                if let i = a.icon {
                    Image(nsImage: i).resizable().frame(width: 18, height: 18)
                } else {
                    Image(systemName: a.symbol).font(.system(size: 8.5)).foregroundStyle(.white)
                        .frame(width: 15, height: 15)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .frame(width: 18, height: 18)
                }
                Text(a.name).font(.callout).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Bar(value: value(a) / top).frame(width: 60)
                Text(label(a)).font(.callout).monospacedDigit().lineLimit(1).frame(width: 66, alignment: .trailing)
            }.help(a.name + "\n同一 App 的进程合并计算；CPU 100% = 占满一个核心")
        }
    }
}

struct FanControls: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if store.detectedFanCount == 0 {
            note("此机型没有风扇，可使用系统监控。")
        } else if store.daemonOnline {
            ModePicker()
            switch store.config.mode {
            case .auto: EmptyView()
            case .fixed: FixedControl()
            case .curve: CurveControl()
            }
            if store.sync.pending {
                note("正在应用设置…")
            } else if store.sync.status?.state == nil {
                warning("后台服务版本较旧，无法确认控制状态。请更新后台服务。")
                installButton("拷贝升级命令")
            } else if store.automaticConfirmed {
                note("已确认由系统自动控制风扇")
            } else if store.sync.status?.state != .manual || store.config.mode == .auto {
                warning("尚未确认风扇控制状态")
            }
            if let e = store.lastError { warning(e) }
        } else if store.detectedFanCount == nil {
            warning("暂时无法读取风扇，请稍后重试。")
        } else if !store.checkedService {
            note("正在连接后台服务…")
        } else {
            warning("后台未连接。请检查服务是否运行，首次使用请用管理员账户安装。")
            installButton("拷贝安装命令")
        }
        if !store.sync.pending && store.sync.unconfirmedEdit != nil {
            warning(store.daemonOnline ? "上次设置未生效，已重新显示后台配置。" : "上次设置尚未确认，正在等待重连。")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    private func warning(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.orange)
    }

    private func installButton(_ title: String) -> some View {
        Button(title) {
            let script = Bundle.main.bundlePath + "/Contents/Resources/install.sh"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("sudo '" + script.replacingOccurrences(of: "'", with: "'\\''") + "'", forType: .string)
        }.controlSize(.small)
    }
}

struct DetailTemps: View {
    @EnvironmentObject var store: Store
    var body: some View {
        ForEach(store.groups) { g in
            VStack(alignment: .leading, spacing: 4) {
                Text(g.name).font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), alignment: .leading, spacing: 6) {
                    ForEach(g.items) { it in
                        HStack(spacing: 4) {
                            Text(it.label).font(.system(size: 10)).foregroundStyle(.secondary)
                            Text(String(format: "%.0f°", it.value)).font(.caption.weight(.medium)).monospacedDigit()
                                .foregroundStyle(heat(it.value))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

struct TempRow: View {
    @EnvironmentObject var store: Store
    var body: some View {
        HStack {
            item("CPU", store.temps.cpu)
            item("GPU", store.temps.gpu)
            item("电池", store.temps.battery)
        }
    }
    private func item(_ name: String, _ v: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(v.map { String(format: "%.0f°C", $0) } ?? "--")
                .font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(heat(v))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct FanRow: View {
    let fan: FanReading
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("风扇 \(fan.id + 1)").font(.callout)
                if fan.manual == nil { Text("模式未知").font(.caption2).foregroundStyle(.orange) }
                if fan.manual == true { Text("手动").font(.caption2).padding(.horizontal, 6).background(Color.accentColor.opacity(0.2), in: Capsule()) }
                Spacer()
                Text(String(format: "%.0f rpm", fan.actual)).monospacedDigit().font(.callout)
            }
            Bar(value: fan.max > fan.min ? (fan.actual - fan.min) / (fan.max - fan.min) : 0)
        }
    }
}

struct ModePicker: View {
    @EnvironmentObject var store: Store
    var body: some View {
        Picker("", selection: Binding(get: { store.config.mode }, set: { store.config.mode = $0; store.push() })) {
            Text("自动").tag(FanMode.auto)
            Text("固定").tag(FanMode.fixed)
            Text("曲线").tag(FanMode.curve)
        }
        .pickerStyle(.segmented).labelsHidden()
    }
}

struct FixedControl: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text("转速").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(Int(store.config.fixedPercent))%").monospacedDigit()
            }
            Slider(value: Binding(get: { store.config.fixedPercent }, set: { store.config.fixedPercent = $0; store.push() }), in: 0...100, step: 5)
        }
    }
}

struct CurveControl: View {
    @EnvironmentObject var store: Store
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("依据", selection: Binding(get: { store.config.source }, set: { store.config.source = $0; store.push() })) {
                    Text("最高温").tag(TempSource.hottest)
                    Text("CPU").tag(TempSource.cpu)
                    Text("GPU").tag(TempSource.gpu)
                }.pickerStyle(.menu).fixedSize()
                Spacer()
                Menu("预设") {
                    Button("静音") { setCurve(FanConfig.quiet) }
                    Button("平衡") { setCurve(FanConfig.balanced) }
                    Button("强冷") { setCurve(FanConfig.aggressive) }
                }.fixedSize()
            }
            CurveEditor()
            Text("拖动圆点调整；曲线上转速为 0% 时交还系统控制").font(.caption2).foregroundStyle(.secondary)
        }
    }
    private func setCurve(_ c: [CurvePoint]) { store.config.curve = c; store.push() }
}

struct CurveEditor: View {
    @EnvironmentObject var store: Store
    private let tMin = 30.0, tMax = 100.0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let pts = store.config.curve.sorted { $0.temp < $1.temp }
            let x = { (t: Double) in (t - tMin) / (tMax - tMin) * w }
            let y = { (p: Double) in h - p / 100 * h }
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(.primary.opacity(0.05))
                if let cur = store.temps.value(for: store.config.source) {
                    Path { $0.move(to: CGPoint(x: x(cur), y: 0)); $0.addLine(to: CGPoint(x: x(cur), y: h)) }
                        .stroke(.red.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
                Path { p in
                    for (i, pt) in pts.enumerated() {
                        let c = CGPoint(x: x(pt.temp), y: y(pt.percent))
                        i == 0 ? p.move(to: c) : p.addLine(to: c)
                    }
                }.stroke(Color.accentColor, lineWidth: 2)
                ForEach(pts.indices, id: \.self) { i in
                    Circle().fill(Color.accentColor).frame(width: 12, height: 12)
                        .position(x: x(pts[i].temp), y: y(pts[i].percent))
                        .gesture(DragGesture().onChanged { v in
                            let lo = i > 0 ? pts[i - 1].temp + 1 : tMin
                            let hi = i < pts.count - 1 ? pts[i + 1].temp - 1 : tMax
                            var c = pts
                            c[i].temp = min(max((v.location.x / w * (tMax - tMin) + tMin).rounded(), lo), hi)
                            c[i].percent = min(max(((h - v.location.y) / h * 100 / 5).rounded() * 5, 0), 100)
                            store.config.curve = c
                            store.push()
                        })
                }
            }
        }
        .frame(height: 130)
        .overlay(alignment: .bottomLeading) { Text("30°").font(.system(size: 9)).foregroundStyle(.secondary).padding(3) }
        .overlay(alignment: .bottomTrailing) { Text("100°C").font(.system(size: 9)).foregroundStyle(.secondary).padding(3) }
    }
}
