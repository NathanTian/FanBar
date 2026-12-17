import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    let maxHeight: CGFloat
    @State var tab: Int
    init(maxHeight: CGFloat, tab: Int = 0) { self.maxHeight = maxHeight; _tab = State(initialValue: tab) }
    @AppStorage("bar") var bar = 0
    @AppStorage("theme") var theme = 0
    @AppStorage("accent") var accent = Palette.jade.rawValue
    @AppStorage("surface") var surface = 0
    @AppStorage("tint") var tint = 0

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Glyph("chevron.left", "返回") { store.page = .main }
                Text("设置").font(.title3.bold())
                Spacer()
            }
            Picker("", selection: $tab) {
                Text("显示内容").tag(0)
                Text("外观").tag(1)
                Text("通用").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            FitScroll(limit: maxHeight - 130) {
                VStack(alignment: .leading, spacing: 13) {
                    switch tab {
                    case 1: appearance
                    case 2: general
                    default: ForEach(Module.allCases) { ModuleToggle(module: $0) }
                    }
                }
                .toggleStyle(AlignedToggle()).controlSize(.small).padding(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            }.id(tab)
            Divider()
            HStack {
                Image(systemName: "fan.fill").foregroundStyle(Color.accentColor)
                Text("FanBar").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("退出 FanBar") { NSApp.terminate(nil) }.buttonStyle(.plain).font(.caption)
            }
        }
    }

    @ViewBuilder var appearance: some View {
        Picker("主题", selection: $theme) {
            Text("自动").tag(0)
            Text("浅色").tag(1)
            Text("深色").tag(2)
        }.pickerStyle(.segmented)
        Picker("窗口材质", selection: $surface) {
            if #available(macOS 26.0, *) { Text("液态玻璃").tag(0) } else { Text("系统材质").tag(0) }
            Text("磨砂").tag(1)
            Text("纯色").tag(2)
        }
        Picker("背景色", selection: $tint) {
            ForEach(Array(["默认", "淡青", "暖杏", "雾蓝", "浅紫"].enumerated()), id: \.offset) { i, t in Text(t).tag(i) }
        }
        Divider()
        Text("强调色").font(.headline)
        HStack(spacing: 12) {
            ForEach(Palette.allCases, id: \.rawValue) { p in
                Button { accent = p.rawValue } label: {
                    Circle().fill(p.color).frame(width: 30, height: 30).overlay {
                        if accent == p.rawValue { Image(systemName: "checkmark").bold().foregroundStyle(.white) }
                    }
                }.buttonStyle(.plain).help(p.rawValue).accessibilityLabel(p.rawValue)
            }
        }
    }

    @ViewBuilder var general: some View {
        Toggle("登录时启动", isOn: Binding(get: { store.launchAtLogin }, set: { store.setLaunchAtLogin($0) }))
        if let e = store.launchError { Text(e).font(.caption).foregroundStyle(.orange) }
        Picker("菜单栏显示", selection: $bar) {
            Text("CPU 温度").tag(0)
            Text("CPU 占用").tag(1)
            Text("风扇转速").tag(2)
            Text("仅图标").tag(3)
        }
    }
}

private struct ModuleToggle: View {
    let module: Module
    @AppStorage var on: Bool
    init(module: Module) {
        self.module = module
        _on = AppStorage(wrappedValue: Module.defaults[module.key] as? Bool ?? true, module.key)
    }
    var body: some View { Toggle(module.title, isOn: $on) }
}
