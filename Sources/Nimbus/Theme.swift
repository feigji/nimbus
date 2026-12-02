import SwiftUI
import AppKit
import UniformTypeIdentifiers

// 调色板：数值照搬 Rust 版 dark_palette()/light_palette()（RGBA 未预乘）
struct Palette {
    var bgBase: Color
    var glowBlue: Color
    var glowPurple: Color
    var glowTeal: Color
    var sidebar: Color
    var card: Color
    var cardHover: Color
    var tile: Color
    var stroke: Color
    var text: Color
    var muted: Color
    var faint: Color
    var accent: Color
    var accentSoft: Color
    var danger: Color
    var dangerBg: Color
    var dangerStroke: Color
    var inputBg: Color
    var inputStroke: Color
    var segBg: Color
    var segOn: Color
    /// 悬停背景（行 / 导航项 / 芯片未选中态）：深色白 7%，浅色深灰 8%，
    /// 照设计稿 .frow:hover / .nav-item:hover 的提亮幅度。
    var hoverBg: Color
    var green: Color
    var gold: Color
    var modal: Color
    var folder: Color

    static func rgba(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 255) -> Color {
        Color(.sRGB, red: r / 255, green: g / 255, blue: b / 255, opacity: a / 255)
    }

    /// 文件选中态（访达风轻量样式，用户要求去掉很粗的蓝色边框）：
    /// 淡蓝填充（约 10%）+ 1pt 淡蓝描边（约 35%）+ 轻微阴影，
    /// 不再用 2pt 纯 accent 粗边框。网格与列表两种模式共用。
    static let selFill = rgba(47, 123, 255, 26)
    static let selStroke = rgba(47, 123, 255, 90)

    static let dark = Palette(
        bgBase: rgba(38, 35, 46),
        glowBlue: rgba(64, 120, 220),
        glowPurple: rgba(150, 70, 160),
        glowTeal: rgba(50, 160, 140),
        sidebar: rgba(20, 18, 26, 115),
        card: rgba(16, 15, 22, 140),
        cardHover: rgba(30, 29, 40, 165),
        tile: rgba(70, 110, 190, 60),
        stroke: rgba(255, 255, 255, 18),
        text: rgba(242, 242, 245),
        muted: rgba(255, 255, 255, 128),
        faint: rgba(255, 255, 255, 97),
        accent: rgba(47, 123, 255),
        accentSoft: rgba(47, 123, 255, 46),
        danger: rgba(255, 107, 98),
        dangerBg: rgba(255, 69, 58, 38),
        dangerStroke: rgba(255, 69, 58, 89),
        inputBg: rgba(12, 11, 18, 153),
        inputStroke: rgba(255, 255, 255, 26),
        segBg: rgba(255, 255, 255, 18),
        segOn: rgba(255, 255, 255, 41),
        hoverBg: rgba(255, 255, 255, 18),
        green: rgba(94, 234, 160),
        gold: rgba(255, 207, 107),
        modal: rgba(30, 28, 40, 245),
        folder: rgba(63, 157, 255)
    )

    static let light = Palette(
        bgBase: rgba(228, 230, 238),
        glowBlue: rgba(140, 180, 255),
        glowPurple: rgba(210, 160, 230),
        glowTeal: rgba(150, 220, 200),
        sidebar: rgba(255, 255, 255, 120),
        card: rgba(255, 255, 255, 150),
        cardHover: rgba(255, 255, 255, 190),
        tile: rgba(70, 110, 190, 40),
        stroke: rgba(30, 30, 60, 26),
        text: rgba(28, 28, 36),
        muted: rgba(28, 28, 36, 140),
        faint: rgba(28, 28, 36, 105),
        accent: rgba(47, 123, 255),
        accentSoft: rgba(47, 123, 255, 36),
        danger: rgba(214, 48, 39),
        dangerBg: rgba(255, 69, 58, 26),
        dangerStroke: rgba(255, 69, 58, 70),
        inputBg: rgba(255, 255, 255, 170),
        inputStroke: rgba(30, 30, 60, 36),
        segBg: rgba(30, 30, 60, 16),
        segOn: rgba(255, 255, 255, 200),
        hoverBg: rgba(30, 30, 60, 20),
        green: rgba(24, 150, 80),
        gold: rgba(176, 124, 16),
        modal: rgba(250, 250, 252, 248),
        folder: rgba(47, 123, 255)
    )

    /// 透明主题·深底（2026-11-30）：整窗一整块纯透明玻璃，像系统标题栏
    /// 那条一样——下面没有毛玻璃，桌面和后面的窗口直接透上来，字和控件
    /// 落在上面。v0.4.16/17 的毛玻璃（NSVisualEffectView 的模糊）把后面
    /// 的东西都糊成一片白，用户看起来就是不透；侧边栏/卡片的底也全清
    /// 零，只留描边和悬停/选中态做反馈。弹窗（modal）保持几乎不透，
    /// 字多的地方不能透。
    static let transparentDark = Palette(
        bgBase: rgba(38, 35, 46),
        glowBlue: rgba(64, 120, 220),
        glowPurple: rgba(150, 70, 160),
        glowTeal: rgba(50, 160, 140),
        sidebar: rgba(20, 18, 26, 0),
        card: rgba(16, 15, 22, 0),
        cardHover: rgba(30, 29, 40, 45),
        tile: rgba(70, 110, 190, 60),
        stroke: rgba(255, 255, 255, 22),
        text: rgba(242, 242, 245),
        muted: rgba(255, 255, 255, 128),
        faint: rgba(255, 255, 255, 97),
        accent: rgba(47, 123, 255),
        accentSoft: rgba(47, 123, 255, 46),
        danger: rgba(255, 107, 98),
        dangerBg: rgba(255, 69, 58, 30),
        dangerStroke: rgba(255, 69, 58, 89),
        inputBg: rgba(12, 11, 18, 0),
        inputStroke: rgba(255, 255, 255, 30),
        segBg: rgba(255, 255, 255, 0),
        segOn: rgba(255, 255, 255, 36),
        hoverBg: rgba(255, 255, 255, 16),
        green: rgba(94, 234, 160),
        gold: rgba(255, 207, 107),
        modal: rgba(30, 28, 40, 245),
        folder: rgba(63, 157, 255)
    )

    /// 透明主题·浅底（2026-11-30）：字是深色的（跟系统浅色走），
    /// 侧边栏/卡片/输入框的底全清零，其余同 transparentDark。
    static let transparentLight = Palette(
        bgBase: rgba(228, 230, 238),
        glowBlue: rgba(140, 180, 255),
        glowPurple: rgba(210, 160, 230),
        glowTeal: rgba(150, 220, 200),
        sidebar: rgba(255, 255, 255, 0),
        card: rgba(255, 255, 255, 0),
        cardHover: rgba(255, 255, 255, 45),
        tile: rgba(70, 110, 190, 40),
        stroke: rgba(30, 30, 60, 32),
        text: rgba(28, 28, 36),
        muted: rgba(28, 28, 36, 140),
        faint: rgba(28, 28, 36, 105),
        accent: rgba(47, 123, 255),
        accentSoft: rgba(47, 123, 255, 36),
        danger: rgba(214, 48, 39),
        dangerBg: rgba(255, 69, 58, 20),
        dangerStroke: rgba(255, 69, 58, 70),
        inputBg: rgba(255, 255, 255, 0),
        inputStroke: rgba(30, 30, 60, 42),
        segBg: rgba(30, 30, 60, 0),
        segOn: rgba(255, 255, 255, 120),
        hoverBg: rgba(30, 30, 60, 16),
        green: rgba(24, 150, 80),
        gold: rgba(176, 124, 16),
        modal: rgba(250, 250, 252, 248),
        folder: rgba(47, 123, 255)
    )
}

// ---------------------------------------------------------------------------
// 背景：系统毛玻璃 + 深紫灰渐变 + 三团柔光（照设计稿）
// ---------------------------------------------------------------------------

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct BackgroundView: View {
    let pal: Palette
    let dark: Bool
    /// 窗口透明度 0...0.6（设置页滑杆，默认 0 = 纯白实底）：渐变和柔光都随
    /// 透明度淡到零——0% 时全实、桌面一点也透不进来；60% 时渐变和柔光
    /// 全淡没了，只剩透明窗口底，桌面清晰地透上来，中间不再多一层雾。
    /// v0.5.14 更正：原来渐变只收到 40% 就停了（1 减透明度），半透白底
    /// 加柔光蒙在清晰桌面上，整页还是像蒙了一层雾；用户 2026-12-02 19:12
    /// 说：外层主窗口加弹窗总共就两个窗口，雾是夹在中间多出来的一个窗口，
    /// 得去掉。滑杆保留（0–60%，默认 0%），只改淡到零。
    /// v0.5.13 已拿掉 VisualEffectView，仍不铺。
    var transparency: Double = 0
    /// 透明主题（2026-11-30）：整窗纯透明，像系统标题栏那条一样——
    /// 毛玻璃、渐变、柔光全关，桌面和后面的窗口直接透上来，字和控件
    /// 落在上面。之前留着 NSVisualEffectView 的模糊，糊出来的是一片
    /// 白，看着就是不透；标题栏那条之所以透，就是它下面没有这层模糊。
    /// 深色/浅色主题 v0.5.13 起也不铺毛玻璃了。
    var transparent: Bool = false

    var body: some View {
        // 背景实度 = 1 - 透明度 / 0.6：0% 透明时为 1（全实），60% 透明时为 0
        // （渐变、柔光全淡没，不再留一层半透白雾）。
        // 不铺 VisualEffectView：它把透进来的桌面糊掉，是整页起雾的根因之一。
        let solid = 1.0 - transparency / 0.6
        ZStack {
            LinearGradient(
                colors: dark
                    ? [Palette.rgba(58, 53, 66), Palette.rgba(43, 40, 51), Palette.rgba(35, 32, 40)]
                    : [Palette.rgba(240, 241, 247), Palette.rgba(228, 230, 238), Palette.rgba(216, 218, 228)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .opacity(transparent ? 0 : solid)
            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height
                // 透明主题下柔光全关，整窗只剩毛玻璃。
                let glowScale = transparent ? 0.0 : 1.0
                ZStack {
                    glow(color: pal.glowBlue, opacity: (dark ? 0.20 : 0.35) * solid * glowScale)
                        .frame(width: 560, height: 400)
                        .position(x: w * 0.78, y: h * 0.30)
                    glow(color: pal.glowPurple, opacity: (dark ? 0.14 : 0.30) * solid * glowScale)
                        .frame(width: 500, height: 370)
                        .position(x: w * 0.55, y: h * 0.85)
                    glow(color: pal.glowTeal, opacity: (dark ? 0.10 : 0.28) * solid * glowScale)
                        .frame(width: 400, height: 300)
                        .position(x: w * 0.30, y: h * 0.60)
                }
            }
        }
        .ignoresSafeArea()
    }

    private func glow(color: Color, opacity: Double) -> some View {
        RadialGradient(
            colors: [color.opacity(opacity), color.opacity(0)],
            center: .center,
            startRadius: 0,
            endRadius: 260
        )
    }
}

// ---------------------------------------------------------------------------
// 通用控件（照设计稿样式）
// ---------------------------------------------------------------------------

struct CardStyle: ViewModifier {
    let pal: Palette
    var padding: CGFloat = 18
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(pal.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(pal.stroke, lineWidth: 1)
            )
    }
}

extension View {
    func cardStyle(_ pal: Palette, padding: CGFloat = 18) -> some View {
        modifier(CardStyle(pal: pal, padding: padding))
    }

    /// 悬停上浮：照设计稿 .fcard:hover / .quick:hover（上浮 2px + 阴影），
    /// macOS 13 可用（调用方用 @State + onHover 传 hovered 进来）。
    func hoverLift(_ hovered: Bool) -> some View {
        offset(y: hovered ? -2 : 0)
            .shadow(color: .black.opacity(hovered ? 0.25 : 0), radius: 11, y: hovered ? 4 : 0)
            .animation(.easeOut(duration: 0.18), value: hovered)
    }
}

/// v0.5.10：设置页按钮的原生 Liquid Glass（.clear）——只给设置页用，
/// 用 glass: true 打开；默认 false，其他页（弹窗、任务页等）一字不动。
/// 注意：.glassEffect 是 macOS 26 才有的 API，部署目标 macOS 13，
/// 必须用 #available 守门；低于 macOS 26 时不铺玻璃、走原来的底。
/// 玻璃用 .clear.interactive()：最透的那个变体 + 按压反馈，弹窗与
/// 操作条同款；按钮是胶囊就用 Capsule，分段选择器用圆角 11 的矩形。
private extension View {
    @ViewBuilder func settingsGlass<S: Shape>(_ on: Bool, in shape: S) -> some View {
        if on {
            if #available(macOS 26, *) {
                self.glassEffect(.clear.interactive(), in: shape)
            } else {
                self
            }
        } else {
            self
        }
    }
}

struct PrimaryButton: View {
    @EnvironmentObject var state: AppState
    let title: String
    var enabled: Bool = true
    /// v0.5.10：true = 设置页专用——本体换成原生 Liquid Glass（.clear），
    /// 不铺蓝渐变底、不加蓝阴影；字改跟主题走（深色近白、浅色深色），
    /// 不然白字落在透明玻璃上、浅色底下看不清。默认 false，其他页不动。
    var glass: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(glass ? state.pal.text : .white)
                .padding(.horizontal, 22)
                .padding(.vertical, 11)
                .background(
                    Group {
                        if !glass {
                            LinearGradient(
                                colors: [Palette.rgba(47, 123, 255), Palette.rgba(31, 107, 255)],
                                startPoint: .leading, endPoint: .trailing
                            )
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
                .shadow(color: glass ? .clear : Palette.rgba(31, 107, 255).opacity(enabled ? 0.35 : 0), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

struct GhostButton: View {
    @EnvironmentObject var state: AppState
    let title: String
    var enabled: Bool = true
    /// v0.5.10：true = 设置页专用——本体换成原生 Liquid Glass（.clear），
    /// 不铺白底。默认 false，其他页不动。
    var glass: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(state.pal.text.opacity(0.85))
                .padding(.horizontal, 22)
                .padding(.vertical, 11)
                .background(
                    Group {
                        if !glass {
                            RoundedRectangle(cornerRadius: 999, style: .continuous).fill(Palette.rgba(255, 255, 255, state.dark ? 20 : 90))
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

struct DangerButton: View {
    @EnvironmentObject var state: AppState
    let title: String
    var enabled: Bool = true
    var compact: Bool = false
    /// v0.5.10：true = 设置页专用——本体换成原生 Liquid Glass（.clear），
    /// 不铺红底、不描红边；红字保留，危险操作仍一眼认得出。
    /// 默认 false，其他页不动。
    var glass: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: compact ? 12.5 : 14, weight: .semibold))
                .foregroundColor(Palette.rgba(255, 107, 98))
                .padding(.horizontal, compact ? 13 : 22)
                .padding(.vertical, compact ? 6 : 11)
                .background(
                    Group {
                        if !glass {
                            RoundedRectangle(cornerRadius: 999, style: .continuous).fill(Palette.rgba(255, 69, 58, 38))
                        }
                    }
                )
                .overlay(
                    Group {
                        if !glass {
                            RoundedRectangle(cornerRadius: 999, style: .continuous)
                                .strokeBorder(Palette.rgba(255, 69, 58, 89), lineWidth: 1)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

struct SmallButton: View {
    @EnvironmentObject var state: AppState
    let title: String
    var enabled: Bool = true
    /// v0.5.10：true = 设置页专用——本体换成原生 Liquid Glass（.clear），
    /// 不铺 segBg 底。默认 false，其他页不动。
    var glass: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(state.pal.text.opacity(0.9))
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(
                    Group {
                        if !glass {
                            RoundedRectangle(cornerRadius: 999, style: .continuous).fill(state.pal.segBg)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }
}

/// 图标版小按钮：与 SmallButton 同款胶囊底（segBg），只放一个图标不放文字。
/// 2026-11-29 用户要求：文件页与回收站页的“刷新”文字按钮改成刷新图标。
struct SmallIconButton: View {
    @EnvironmentObject var state: AppState
    let systemImage: String
    var help: String = ""
    var enabled: Bool = true
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(state.pal.text.opacity(0.9))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                // 平时透明无背景，悬停才显示圆角底（与操作条按钮同一规则，
                // 2026-11-29 用户要求），0.18s 淡入淡出。
                .background(RoundedRectangle(cornerRadius: 999, style: .continuous).fill(hovered ? state.pal.segBg : .clear))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .help(help)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: 0.18), value: hovered)
    }
}

/// 分段选择控件（照设计稿 .seg）
struct SegControl: View {
    @EnvironmentObject var state: AppState
    let labels: [String]
    @Binding var selection: Int
    /// v0.5.10：true = 设置页专用——整个分段条换成原生 Liquid Glass
    /// （.clear），不铺 segBg 底；选中段的 segOn 底保留，用来认选中项。
    /// 默认 false，其他页（分享弹窗等）不动。
    var glass: Bool = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(labels.indices, id: \.self) { i in
                Button {
                    selection = i
                } label: {
                    Text(labels[i])
                        .font(.system(size: 13))
                        .foregroundColor(selection == i ? state.pal.text : state.pal.muted)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(selection == i ? state.pal.segOn : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Group {
                if !glass {
                    RoundedRectangle(cornerRadius: 11, style: .continuous).fill(state.pal.segBg)
                }
            }
        )
        .settingsGlass(glass, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }
}

struct KVRow: View {
    @EnvironmentObject var state: AppState
    let key: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(key)
                .font(.system(size: 13.5))
                .foregroundColor(state.pal.muted)
            Spacer()
            Text(value)
                .font(.system(size: 13.5))
                .foregroundColor(state.pal.text)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 9)
    }
}

struct PageTitle: View {
    @EnvironmentObject var state: AppState
    let title: String
    /// 设计稿里只有转存页有副标题，其余页只有标题；sub 为空时不渲染副标题行。
    let sub: String

    /// 显式 init：带 @EnvironmentObject 的 struct，合成 memberwise init 实测只提供
    /// title:（其余调用点只传 title: 能编，传 sub: 时 CI 报 "extra argument
    /// 'sub' in call"），故显式声明；转存页副标题（设计稿里有）得以保留。
    init(title: String, sub: String = "") {
        self.title = title
        self.sub = sub
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(state.pal.text)
            if !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 18)
    }
}

/// 系统原生文件图标缓存：NSWorkspace 取图标涉及系统查询，同一扩展名只取一次
///（LazyVGrid/LazyVStack 的 cell 会反复创建 FileGlyph，不缓存会重复取图标）。
/// 缓存键按“文件夹 / 扩展名（小写）/ 无扩展名”区分，NSCache 线程安全。
private enum NativeFileIcon {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 256
        return c
    }()

    static func image(for entry: FileEntry) -> NSImage {
        // 文件在网盘上不在本地，只能按扩展名/类型取系统图标，不能按本地路径取。
        let key: String = entry.isDir ? "__folder__"
            : (extOf(entry.name).isEmpty ? "__generic__" : extOf(entry.name))
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let img: NSImage
        if entry.isDir {
            // 文件夹用系统原生蓝色文件夹图标（UTType.folder，macOS 11+，macOS 13 可用）。
            img = NSWorkspace.shared.icon(for: .folder)
        } else if !extOf(entry.name).isEmpty {
            // 按扩展名取系统图标：图片/视频/文档/音频/压缩包等各有系统对应图标，
            // 不是一个通用图标；未知扩展名时系统自动返回通用文档图标。
            img = NSWorkspace.shared.icon(forFileType: extOf(entry.name))
        } else {
            // 无扩展名：取通用数据类型的系统图标（通用文档外观）。
            img = NSWorkspace.shared.icon(for: .data)
        }
        cache.setObject(img, forKey: key as NSString)
        return img
    }
}

/// 文件类型图标：macOS 原生 Finder 图标（NSWorkspace 系统图标），不再用
/// SF Symbol 画在色块上——色块底 + 叠字正是用户说的“长方形周边有大黑边”。
/// 原生图标自带类型外观，尺寸沿用旧档位（网格 24pt、列表 18pt，不改大）。
struct FileGlyph: View {
    let entry: FileEntry
    var size: CGFloat = 36

    var body: some View {
        Image(nsImage: NativeFileIcon.image(for: entry))
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
    }
}
