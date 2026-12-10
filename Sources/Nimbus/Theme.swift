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
    /// 窗口透明度 0...0.6（设置页滑杆，默认 0 = 纯白实底）：背景不透明度
    /// = 1 − 透明度 / 0.6，0% 时全实、60% 时全透、桌面清晰地透上来。
    /// v0.5.15：浅色、深色主题的背景改成一块纯色平铺，不再是渐变加柔光——
    /// 用户 2026-12-02 19:30 问“纯白为什么还感觉有点透”：0% 时画的根本
    /// 不是纯白，是浅灰渐变（240,241,247 → 228,230,238 → 216,218,228）
    /// 加三团蓝紫青柔光，盖在 isOpaque=false 的窗口上，看着就是发灰、发透。
    /// 现在浅色是纯白 255，深色是它原来的中间调 43,40,51；渐变和柔光
    /// 的代码整个拿掉（它们就是雾的来源）。透明主题不变（整窗全透）。
    /// v0.5.13 已拿掉 VisualEffectView，仍不铺；v0.5.14 的淡到零保留。
    var transparency: Double = 0
    /// 透明主题（2026-11-30）：整窗纯透明，像系统标题栏那条一样——
    /// 毛玻璃、渐变、柔光全关，桌面和后面的窗口直接透上来，字和控件
    /// 落在上面。之前留着 NSVisualEffectView 的模糊，糊出来的是一片
    /// 白，看着就是不透；标题栏那条之所以透，就是它下面没有这层模糊。
    /// 深色/浅色主题 v0.5.13 起也不铺毛玻璃了。
    var transparent: Bool = false

    var body: some View {
        // 背景实度 = 1 - 透明度 / 0.6：0% 透明时为 1（全实），60% 透明时为 0
        // （只剩透明窗口底，桌面清晰透上来，中间不再多一层雾）。
        // 不铺 VisualEffectView：它把透进来的桌面糊掉，是整页起雾的根因之一。
        let solid = 1.0 - transparency / 0.6
        // 纯色平铺：浅色纯白 255，深色中间调 43,40,51（原来渐变的中段）。
        (dark ? Palette.rgba(43, 40, 51) : Palette.rgba(255, 255, 255))
            .opacity(transparent ? 0 : solid)
            .ignoresSafeArea()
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

// MARK: - Linear 聚光灯描边（v0.5.41）
// 卡片本身不动（无上浮、无放大、无外阴影），1px 描边跟随鼠标发光。
// 网格内所有卡片共享一个 SpotlightState（鼠标位置以网格坐标计），
// 每张卡片按自己的 frame 换算成本地坐标画光晕，邻近卡片的边缘会一起
// 发光（联动）。鼠标离开网格后描边淡出。深色用高透明度、浅色用低透明度。

/// 聚光灯共享状态：一组卡片网格共用一个实例（@StateObject 建在网格处）。
final class SpotlightState: ObservableObject {
    /// 鼠标在网格坐标系里的位置；鼠标不在网格内时为 nil。
    @Published var mouse: CGPoint? = nil
    /// 鼠标是否在网格内（控制描边光晕整体淡入淡出）。
    @Published var isInside: Bool = false
    /// 本网格专用的坐标空间名（多组网格并存时互不干扰）。
    let spaceName: String = "spotlight-\(UUID().uuidString)"
}

extension View {
    /// 网格容器：挂在卡片行的 HStack 上，追踪鼠标位置并写进共享 state。
    /// 必须和 spotlightBorder 配对使用（同一 state 实例）。
    func spotlightGrid(_ state: SpotlightState) -> some View {
        self
            .coordinateSpace(name: state.spaceName)
            .background(Color.clear)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let location):
                    state.mouse = location
                    state.isInside = true
                case .ended:
                    state.mouse = nil
                    state.isInside = false
                @unknown default:
                    break
                }
            }
    }
}

/// 聚光灯描边 ViewModifier：1px 边框上的径向光晕（跟鼠标）+ 卡片内部微弱反光（仅悬停本卡时）。
/// 必须是 struct + @ObservedObject——函数式写法里 GeometryReader 闭包捕获的 state 不会被订阅，
/// 鼠标移动时光晕不会更新；只有 ViewModifier 持有 @ObservedObject 才会随 state 变化重绘。
/// accent：光晕强调色（统一用 pal.accent 蓝色）；dark：深色用高透明度，浅色用低透明度。
/// cornerRadius：与卡片圆角一致（大卡 22，分段小卡 9）。
struct SpotlightBorderModifier: ViewModifier {
    @ObservedObject var state: SpotlightState
    var accent: Color
    var dark: Bool
    var cornerRadius: CGFloat = 22

    func body(content: Content) -> some View {
        content.overlay(
            GeometryReader { proxy in
                let size = proxy.size
                let frame = proxy.frame(in: .named(state.spaceName))
                let mouse = state.mouse ?? CGPoint(x: -10000, y: -10000)
                let local = CGPoint(x: mouse.x - frame.minX, y: mouse.y - frame.minY)
                let cx: CGFloat = size.width > 0 ? local.x / size.width : -10
                let cy: CGFloat = size.height > 0 ? local.y / size.height : -10
                let center = UnitPoint(x: cx, y: cy)
                let hoveringThis = local.x >= 0 && local.x <= size.width && local.y >= 0 && local.y <= size.height
                // 深色：描边 0.95→0.28、内反光 0.14；浅色：描边 0.55→0.18、内反光 0.07（白卡上看得见、不刺眼）。
                let b0: Double = dark ? 0.95 : 0.55
                let b1: Double = dark ? 0.28 : 0.18
                let inner: Double = dark ? 0.14 : 0.07
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            RadialGradient(
                                gradient: Gradient(stops: [
                                    .init(color: accent.opacity(inner), location: 0),
                                    .init(color: .clear, location: 0.68)
                                ]),
                                center: center,
                                startRadius: 0,
                                endRadius: 220
                            )
                        )
                        .opacity(hoveringThis ? 1 : 0)
                        .animation(.easeOut(duration: 0.22), value: hoveringThis)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            RadialGradient(
                                gradient: Gradient(stops: [
                                    .init(color: accent.opacity(b0), location: 0),
                                    .init(color: accent.opacity(b1), location: 0.42),
                                    .init(color: .clear, location: 0.7)
                                ]),
                                center: center,
                                startRadius: 0,
                                endRadius: 240
                            ),
                            lineWidth: 1
                        )
                        .opacity(state.isInside ? 1 : 0)
                        .animation(.easeOut(duration: 0.22), value: state.isInside)
                }
            }
        )
    }
}

extension View {
    /// 聚光灯描边（见 SpotlightBorderModifier）。
    func spotlightBorder(_ state: SpotlightState, accent: Color, dark: Bool, cornerRadius: CGFloat = 22) -> some View {
        modifier(SpotlightBorderModifier(state: state, accent: accent, dark: dark, cornerRadius: cornerRadius))
    }
}

/// 条件聚光灯描边（v0.5.42）：enabled 时挂 Linear 描边，不启用时原样返回。
/// 只给 SegControl 用——微浮模式不要两种悬停叠加。
struct ConditionalSpotlightBorder: ViewModifier {
    var enabled: Bool
    @ObservedObject var state: SpotlightState
    var accent: Color
    var dark: Bool
    func body(content: Content) -> some View {
        if enabled {
            content.spotlightBorder(state, accent: accent, dark: dark, cornerRadius: 9)
        } else {
            content
        }
    }
}

/// 按压回弹 ButtonStyle：点击时轻微缩小到 0.975，松开回弹（0.22 秒）。
/// 只给可点卡片用（快捷卡、分段选项）；不铺任何底色，行为同 .plain。
struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(.easeOut(duration: 0.22), value: configuration.isPressed)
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
    /// v0.5.43：true = 微浮悬停（设置页专用），见 GhostButton。
    var microFloat: Bool = false
    let action: () -> Void

    /// 微浮模式下当前是否悬停。
    @State private var hovered = false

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
                        } else if microFloat && hovered {
                            Capsule().fill(state.pal.hoverBg)
                        }
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
                .overlay(
                    Group {
                        if microFloat {
                            Capsule().strokeBorder(hovered ? state.pal.stroke : Color.clear, lineWidth: 1)
                        }
                    }
                )
                .shadow(color: glass ? .clear : Palette.rgba(31, 107, 255).opacity(enabled ? 0.35 : 0), radius: 10, y: 4)
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .offset(y: (microFloat && hovered) ? -2 : 0)
        .shadow(color: .black.opacity((microFloat && hovered) ? (state.dark ? 0.22 : 0.10) : 0),
                radius: (microFloat && hovered) ? 5 : 0, x: 0, y: (microFloat && hovered) ? 2 : 0)
        .onHover { if microFloat { hovered = enabled && $0 } }
        .animation(.easeOut(duration: 0.22), value: hovered)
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
    /// v0.5.43：true = 微浮悬停（设置页专用）——设置页里默认下载目录、数据目录、
    /// 搜索缓存等行的操作按钮也是小卡片，之前没有悬停动画，补成微浮（2px 上浮 +
    /// 小而紧的淡阴影 + 背景微变 + 边框略深），和 v0.5.42 分段选项那套一致。
    /// 默认 false，其他页不动。
    var microFloat: Bool = false
    let action: () -> Void

    /// 微浮模式下当前是否悬停。
    @State private var hovered = false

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
                        } else if microFloat && hovered {
                            Capsule().fill(state.pal.hoverBg)
                        }
                    }
                )
                .overlay(
                    Group {
                        if microFloat {
                            Capsule().strokeBorder(hovered ? state.pal.stroke : Color.clear, lineWidth: 1)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .offset(y: (microFloat && hovered) ? -2 : 0)
        .shadow(color: .black.opacity((microFloat && hovered) ? (state.dark ? 0.22 : 0.10) : 0),
                radius: (microFloat && hovered) ? 5 : 0, x: 0, y: (microFloat && hovered) ? 2 : 0)
        .onHover { if microFloat { hovered = enabled && $0 } }
        .animation(.easeOut(duration: 0.22), value: hovered)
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
    /// v0.5.43：true = 微浮悬停（设置页专用），见 GhostButton。
    var microFloat: Bool = false
    let action: () -> Void

    /// 微浮模式下当前是否悬停。
    @State private var hovered = false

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
                        } else if microFloat && hovered {
                            Capsule().fill(state.pal.hoverBg)
                        }
                    }
                )
                .overlay(
                    Group {
                        if !glass {
                            RoundedRectangle(cornerRadius: 999, style: .continuous)
                                .strokeBorder(Palette.rgba(255, 69, 58, 89), lineWidth: 1)
                        } else if microFloat {
                            Capsule().strokeBorder(hovered ? state.pal.stroke : Color.clear, lineWidth: 1)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .offset(y: (microFloat && hovered) ? -2 : 0)
        .shadow(color: .black.opacity((microFloat && hovered) ? (state.dark ? 0.22 : 0.10) : 0),
                radius: (microFloat && hovered) ? 5 : 0, x: 0, y: (microFloat && hovered) ? 2 : 0)
        .onHover { if microFloat { hovered = enabled && $0 } }
        .animation(.easeOut(duration: 0.22), value: hovered)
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
    /// v0.5.43：true = 微浮悬停（设置页专用），见 GhostButton。
    var microFloat: Bool = false
    let action: () -> Void

    /// 微浮模式下当前是否悬停。
    @State private var hovered = false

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
                        } else if microFloat && hovered {
                            Capsule().fill(state.pal.hoverBg)
                        }
                    }
                )
                .overlay(
                    Group {
                        if microFloat {
                            Capsule().strokeBorder(hovered ? state.pal.stroke : Color.clear, lineWidth: 1)
                        }
                    }
                )
        }
        .buttonStyle(.plain)
        .settingsGlass(glass, in: Capsule())
        .offset(y: (microFloat && hovered) ? -2 : 0)
        .shadow(color: .black.opacity((microFloat && hovered) ? (state.dark ? 0.22 : 0.10) : 0),
                radius: (microFloat && hovered) ? 5 : 0, x: 0, y: (microFloat && hovered) ? 2 : 0)
        .onHover { if microFloat { hovered = enabled && $0 } }
        .animation(.easeOut(duration: 0.22), value: hovered)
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
    /// v0.5.42：true = 微浮悬停（设置页专用）——小卡片上 Linear 描边太不
    /// 明显（1px 边框、小卡片、浅色下光晕更淡，悬上去看不出悬在哪个选项
    /// 上），改回 2px 上浮 + 小而紧的淡阴影 + 背景微变 + 边框略深；
    /// false = Linear 聚光灯描边（分享弹窗等其他页不动）。
    var microFloat: Bool = false

    /// 分段聚光灯共享状态（v0.5.41 Linear 描边）：各段共用一个，
    /// 鼠标在条内移动时各段的描边一起亮、按各自位置发光（联动）。
    /// 微浮模式不用它（不挂 spotlightGrid / spotlightBorder）。
    @StateObject private var spotlight = SpotlightState()
    /// 微浮模式下当前悬停的段下标（Linear 模式不用）。
    @State private var hoveredIndex: Int? = nil

    var body: some View {
        Group {
            if microFloat {
                segRow
            } else {
                segRow.spotlightGrid(spotlight)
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

    /// 分段条本体（两模式共用）：每段一个按钮，悬停效果按 microFloat 分流。
    private var segRow: some View {
        HStack(spacing: 2) {
            ForEach(labels.indices, id: \.self) { i in
                segButton(i)
            }
        }
    }

    /// 单段按钮：微浮模式 = 2px 上浮 + 小而紧的淡阴影 + 背景微变 + 边框略深
    /// （0.22 秒 easeOut，不弹跳）；Linear 模式 = 聚光灯描边（v0.5.41 原样）。
    /// 按压仍是 PressScaleButtonStyle（0.975），两模式一致。
    @ViewBuilder
    private func segButton(_ i: Int) -> some View {
        let selected = selection == i
        let hovered = microFloat && hoveredIndex == i
        Button {
            selection = i
        } label: {
            Text(labels[i])
                .font(.system(size: 13))
                .foregroundColor(selected ? state.pal.text : state.pal.muted)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(selected ? state.pal.segOn : (hovered ? state.pal.hoverBg : Color.clear))
                )
                .overlay(
                    Group {
                        if microFloat {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(hovered ? state.pal.stroke : Color.clear, lineWidth: 1)
                        }
                    }
                )
                .offset(y: hovered ? -2 : 0)
                .shadow(color: .black.opacity(hovered ? (state.dark ? 0.22 : 0.10) : 0),
                        radius: hovered ? 5 : 0, x: 0, y: hovered ? 2 : 0)
                .onHover { if microFloat { hoveredIndex = $0 ? i : nil } }
                .animation(.easeOut(duration: 0.22), value: hovered)
                .modifier(ConditionalSpotlightBorder(enabled: !microFloat, state: spotlight, accent: state.pal.accent, dark: state.dark))
        }
        .buttonStyle(PressScaleButtonStyle())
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
