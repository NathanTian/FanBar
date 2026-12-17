import SwiftUI

// 外观沿用 Dayleaf：圆角 23 的玻璃面板、玉绿强调色、淡色内容块。

enum Palette: String, CaseIterable {
    case jade = "青竹", blue = "海蓝", pink = "蔷薇", orange = "橘子", violet = "紫藤", red = "朱砂"
    var color: Color {
        switch self {
        case .jade: return Color(red: 0.02, green: 0.55, blue: 0.45)
        case .blue: return .blue
        case .pink: return .pink
        case .orange: return .orange
        case .violet: return .purple
        case .red: return .red
        }
    }
}

struct Shell: View {
    static let width: CGFloat = 362
    @EnvironmentObject var store: Store
    @AppStorage("theme") var theme = 0
    @AppStorage("accent") var accent = Palette.jade.rawValue
    @AppStorage("surface") var surface = 0
    @AppStorage("tint") var tint = 0
    let maxHeight: CGFloat
    let onHeight: (CGFloat) -> Void
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 23, style: .continuous) }

    var body: some View {
        let hue = Palette(rawValue: accent)?.color ?? .teal
        let layers: [Color] = [.clear, .mint, .orange, .blue, .purple]
        let wash = layers[min(max(tint, 0), layers.count - 1)].opacity(0.115)
        Group {
            switch store.page {
            case .main: MainView(maxHeight: maxHeight - 28)
            case .settings: SettingsView(maxHeight: maxHeight - 28)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if #available(macOS 26.0, *), surface == 0 {
                shape.fill(Color(nsColor: .windowBackgroundColor).opacity(0.64)).overlay(shape.fill(wash))
                    .glassEffect(.regular, in: shape)
            } else if surface == 2 {
                shape.fill(Color(nsColor: .windowBackgroundColor)).overlay(shape.fill(wash))
            } else {
                shape.fill(.regularMaterial).overlay(shape.fill(wash))
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.09), lineWidth: 0.8))
        .background(GeometryReader { g in
            Color.clear.onAppear { onHeight(g.size.height) }.onChange(of: g.size.height) { _, h in onHeight(h) }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .accentColor(hue).tint(hue)
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .modifier(Theme(value: theme))
    }
}

struct Theme: ViewModifier {
    let value: Int
    @ViewBuilder func body(content: Content) -> some View {
        if value == 0 { content } else { content.environment(\.colorScheme, value == 1 ? .light : .dark) }
    }
}

/// 内容不超过 limit 时按实际高度显示，超过才滚动。
struct FitScroll<Content: View>: View {
    let limit: CGFloat
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 100
    var body: some View {
        ScrollView {
            content.background(GeometryReader { g in
                Color.clear.onAppear { height = g.size.height }.onChange(of: g.size.height) { _, h in height = h }
            })
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(height, limit))
    }
}

struct Card<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.accentColor.opacity(0.065), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

struct Bar: View {
    let value: Double       // 0...1
    var color: Color = .accentColor
    var body: some View {
        GeometryReader { g in
            Capsule().fill(.primary.opacity(0.09))
                .overlay(alignment: .leading) {
                    Capsule().fill(color).frame(width: max(5, g.size.width * min(max(value, 0), 1)))
                }
        }.frame(height: 5)
    }
}

struct Glyph: View {
    let symbol: String, help: String
    let action: () -> Void
    init(_ symbol: String, _ help: String, action: @escaping () -> Void) {
        self.symbol = symbol; self.help = help; self.action = action
    }
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14)).frame(width: 27, height: 27).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

struct AlignedToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            Toggle(isOn: configuration.$isOn) { configuration.label }.labelsHidden().toggleStyle(.switch)
        }
    }
}
