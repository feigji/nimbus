import SwiftUI
import AppKit

struct RootView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            BackgroundView(pal: state.pal, dark: state.dark, glass: state.glassLevel)

            // 进主页面的过渡：登录页淡出 + 主界面淡入上浮（.45s），不要刷一下直接切。
            // Checking → Login → Main 都走同一套过渡；macOS 13 可用 API，
            // 只用 .opacity + .offset 的旧 AnyTransition 组合，不用 macOS 14 的新 Transition。
            Group {
                switch state.screen {
                case .checking:
                    CheckingView()
                        .transition(.opacity.combined(with: .offset(y: 12)))
                case .fatal:
                    FatalView()
                        .transition(.opacity.combined(with: .offset(y: 12)))
                case .login:
                    LoginView()
                        .transition(.opacity.combined(with: .offset(y: 12)))
                case .main:
                    MainView()
                        .transition(.opacity.combined(with: .offset(y: 12)))
                }
            }
            .animation(.easeOut(duration: 0.45), value: state.screen)

            ModalsOverlay()
        }
        // 红绿灯挂在最外层 overlay（所有页面都有，登录页也不例外）：
        // 见下面 TrafficLightsOverlay。
        .overlay(alignment: .topLeading) { TrafficLightsOverlay() }
        // 红绿灯修复（任务 7）：WindowAccessor 挂在 RootView 最外层，不随
        // 登录/主界面切换而卸载；它的 NSView 一进窗口就配好真窗口，
        // 配置逻辑见 NimbusApp.swift 的 configureNimbusWindow。
        .background(WindowAccessorView())
        .frame(minWidth: 980, idealWidth: 1180, minHeight: 640, idealHeight: 760)
        // 窗口圆角：窗口已无标题栏（configureNimbusWindow 删 .titled，
        // 见 NimbusApp.swift），没有系统标题栏条可盖圆角；内容背景
        // （BackgroundView / 侧边栏）是方形铺满窗口的，在最外层裁成
        // 28pt 连续圆角（2026-11-30 用户反馈圆角还是小：之前这里只裁
        // 17pt，NimbusApp 里 contentView 的 layer 设了 28pt 也没用——
        // SwiftUI 内容先被 clipShape 裁到 17pt，窗口实际露出来的就是
        // 17pt；两处必须改成同一个数）。
        // 弹窗居中于窗口，最宽 560pt、最小窗口 980×640 时离四角最近也
        // 有约 65pt（含 30pt 阴影），28pt 只裁四角 28pt 区域，不会裁到
        // 弹窗；窗口阴影由系统画在窗框外，也不受影响。红绿灯在左上约
        // (12~76, 12~28)，圆角圆心 (28,28)，红绿灯离圆心 < 28pt，
        // 不在圆角裁切区内，不会被裁掉。
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .preferredColorScheme(
            state.theme == .dark ? .dark : (state.theme == .light ? .light : nil)
        )
        .onAppear { state.systemDark = (colorScheme == .dark) }
        .onChange(of: colorScheme) { newValue in
            state.systemDark = (newValue == .dark)
        }
    }
}

/// 红绿灯（2026-11-30 v0.4.15）：改用 SwiftUI 自己画。
/// 之前走 AppKit 子视图（standardWindowButton + 自绘圆装进容器挂在
/// contentView 上）先后出了两个问题：v0.4.12 位置算错跑左下角，
/// v0.4.14 干脆不显示（系统按钮在无标题栏窗口里可能被隐藏或根本不创建，
/// 子视图层级也可能被 SwiftUI 内容盖住）。overlay 挂在 RootView 最外层，
/// 一定在内容上面，不依赖系统按钮、不依赖坐标原点。
/// 三个 12pt 圆（红/黄/绿），悬停显示 ×/−/+；点按关/最小化/缩放。
/// 圆之间 8pt 间距，整体 offset 到左上 (12, 8)；overlay 本身只占
/// 52×12 的框，框外点按会落到下面的拖拽手柄上。
struct TrafficLightsOverlay: View {
    @State private var hovered: Int? = nil

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<3) { kind in
                ZStack {
                    Circle().fill(TrafficLightAction.color(kind))
                    Circle()
                        .fill(LinearGradient(
                            colors: [.white.opacity(0.22), .clear],
                            startPoint: .top, endPoint: .center))
                    if hovered == kind {
                        Text(TrafficLightAction.glyph(kind))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(.black.opacity(0.55))
                    }
                }
                .frame(width: 12, height: 12)
                .onHover { hovered = $0 ? kind : nil }
                .onTapGesture { TrafficLightAction.perform(kind) }
            }
        }
        .offset(x: 12, y: 8)
    }
}

enum TrafficLightAction {
    static func color(_ kind: Int) -> Color {
        switch kind {
        case 0: return Color(red: 1.0, green: 0.373, blue: 0.341)
        case 1: return Color(red: 0.996, green: 0.737, blue: 0.180)
        default: return Color(red: 0.157, green: 0.784, blue: 0.251)
        }
    }

    static func glyph(_ kind: Int) -> String {
        switch kind {
        case 0: return "×"
        case 1: return "−"
        default: return "+"
        }
    }

    static func perform(_ kind: Int) {
        // NSApp 本身就是全局的 NSApplication 实例，没有 .shared，
        // 直接用 NSApp.keyWindow（v0.4.15 run 53 编译错误就是这里
        // 写了 NSApp.shared）。
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
        switch kind {
        case 0: window.close()
        case 1: window.miniaturize(nil)
        default: window.zoom(nil)
        }
    }
}

// ---------------------------------------------------------------------------
// 主界面：侧边栏 + 顶栏 + 页面
// ---------------------------------------------------------------------------

struct MainView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: 216)
            VStack(spacing: 0) {
                TopBarView()
                Group {
                    switch state.page {
                    case .dash: DashboardView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    case .files: FilesView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    case .tasks: TasksView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    case .transfer: TransferView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    case .recycle: RecycleView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    case .settings: SettingsView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    case .perf: PerfView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    case .about: AboutView()
                        .transition(.opacity.combined(with: .offset(y: 10)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // 切页动画 pageIn：.24s，opacity 0→1 + translateY 10px→0
                .animation(.easeOut(duration: 0.24), value: state.page)
            }
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var state: AppState
    /// 当前悬停的导航项，nil = 无悬停。
    @State private var hoveredPage: Page? = nil

    /// 传输角标（任务 10）：进行中 + 已暂停的下载与上传任务总数，0 时不显示。
    private var transferBadge: Int {
        state.transferEngine.activeTasks.count + state.uploadEngine.activeTasks.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部拖拽手柄（无边框窗口用）：28pt 高、通栏宽的透明视图，
            // 点空白处拖动窗口；红绿灯按钮在它上面（AppKit 层），点灯不受影响。
            // 这里顶栏留白从 36pt 改成 8pt：28（手柄）+ 8 = 原来的 36，
            // 品牌行位置不变。
            DragHandleView().frame(height: 28)
            // 品牌
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Palette.rgba(74, 144, 255), Palette.rgba(37, 99, 235)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 34, height: 34)
                        .shadow(color: Palette.rgba(37, 99, 235).opacity(0.45), radius: 8, y: 3)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 17))
                        .foregroundColor(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Nimbus")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(state.pal.text)
                    Text("for 百度网盘")
                        .font(.system(size: 11))
                        .foregroundColor(state.pal.faint)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 8)

            navGroup("概览", items: [(.dash, "首页", "square.grid.2x2.fill", nil)])
            navGroup("功能", items: [
                (.files, "文件", "folder.fill", nil),
                (.tasks, "传输", "arrow.up.arrow.down", transferBadge > 0 ? transferBadge : nil),
                (.transfer, "转存", "tray.and.arrow.down.fill", nil),
                (.recycle, "回收站", "trash", nil),
            ])
            navGroup("系统", items: [
                (.settings, "设置", "gearshape.fill", nil),
                (.perf, "性能", "chart.bar.fill", nil),
                (.about, "关于", "info.circle", nil),
            ])

            Spacer()

            // 底部引擎状态卡
            VStack(alignment: .leading, spacing: 3) {
                Text("bdpan 引擎")
                    .font(.system(size: 12))
                    .foregroundColor(state.pal.muted)
                HStack(spacing: 4) {
                    Text("状态")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.text)
                    Text(state.whoamiAuthed ? "已连接" : "未登录")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(state.whoamiAuthed ? state.pal.green : state.pal.gold)
                    Text("· v3.9.0")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(state.pal.segBg))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(state.pal.stroke, lineWidth: 1))
        }
        // 顶部留空给红绿灯：红绿灯由 TrafficLightsOverlay 画在
        // 左上角（约 8~20pt 高、12~64pt 宽），内容顶到窗口边缘；
        // 品牌行顶到 18pt 会压住红绿灯，照设计稿侧边栏的 traffic 行
        // （设计稿里红绿灯占一行）留 36pt，品牌行落到红绿灯下方。
        // 顶部 28pt 是拖拽手柄（DragHandleView，与顶栏同款）：无边框后
        // 标题栏没了，侧边栏顶上这块空白也要能拖窗口；手柄是 VStack
        // 的直接子项（不是 background），在侧边栏底色前面，能收到点击。
        .padding(EdgeInsets(top: 8, leading: 14, bottom: 16, trailing: 14))
        .background(state.pal.sidebar)
        .overlay(Rectangle().fill(state.pal.stroke).frame(width: 1), alignment: .trailing)
    }

    @ViewBuilder
    private func navGroup(_ title: String, items: [(Page, String, String, Int?)]) -> some View {
        Text(title)
            .font(.system(size: 11))
            .tracking(1)
            .foregroundColor(state.pal.faint)
            .padding(EdgeInsets(top: 12, leading: 10, bottom: 6, trailing: 0))
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            let (pg, name, icon, badge) = item
            let on = state.page == pg
            let hovered = hoveredPage == pg
            Button {
                state.gotoPage(pg)
            } label: {
                HStack(spacing: 11) {
                    Image(systemName: icon)
                        .font(.system(size: 15))
                        .frame(width: 17)
                    Text(name)
                        .font(.system(size: 14))
                    Spacer()
                    // 传输角标：柔和蓝（accentSoft 底 + accent 字，不用红色）；
                    // 激活态是蓝色渐变底，角标改白字 + 白 22% 底，保证对比度。
                    if let badge {
                        Text("\(badge)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(on ? .white : state.pal.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(on
                                ? Color.white.opacity(0.22) : state.pal.accentSoft))
                    }
                }
                .foregroundColor(on ? .white : state.pal.text.opacity(0.82))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(on
                              ? LinearGradient(colors: [Palette.rgba(47, 123, 255), Palette.rgba(31, 107, 255)],
                                               startPoint: .leading, endPoint: .trailing)
                              // 激活态悬停不换底色（只在渐变上叠一层白 7% 提亮）；
                              // 未激活态悬停用 hoverBg 提亮。
                              : LinearGradient(colors: [hovered ? state.pal.hoverBg : Color.clear,
                                                        hovered ? state.pal.hoverBg : Color.clear],
                                               startPoint: .leading, endPoint: .trailing))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(on && hovered ? 0.07 : 0))
                )
                .shadow(color: on ? Palette.rgba(31, 107, 255).opacity(0.35) : .clear, radius: 9, y: 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoveredPage = $0 ? pg : nil }
            .hoverLift(hovered)
            .padding(.bottom, 2)
        }
    }
}

struct TopBarView: View {
    @EnvironmentObject var state: AppState
    /// 当前悬停的顶栏小控件（"arrow:<图标>" / "seg:<图标>"），nil = 无悬停。
    @State private var hoveredControl: String? = nil

    private var onFiles: Bool { state.page == .files }
    private var canBack: Bool { onFiles && !state.fBack.isEmpty }
    private var canFwd: Bool { onFiles && !state.fFwd.isEmpty }
    private var canUp: Bool {
        guard onFiles else { return false }
        let floor = state.tokenMode() ? "/" : BDPAN_ZONE
        return state.fCur != floor
    }

    private var crumbLabel: String {
        if state.page == .files {
            if state.fSearching { return "搜索结果" }
            if state.fCur == "/" { return "全部文件" }
            return baseName(state.fCur)
        }
        switch state.page {
        case .dash: return "首页"
        case .tasks: return "传输"
        case .transfer: return "转存"
        case .recycle: return "回收站"
        case .settings: return "设置"
        case .perf: return "性能"
        case .about: return "关于"
        case .files: return "文件"
        }
    }

    /// 面包屑段：(显示名, 路径)。点 Nimbus 回首页；文件页每级可点回。
    private var crumbSegments: [(label: String, path: String)] {
        guard state.page == .files, !state.fSearching else { return [] }
        if state.fCur == "/" { return [("全部文件", "/")] }
        var segs: [(String, String)] = []
        var acc = ""
        if state.tokenMode() {
            segs.append(("全部文件", "/"))
            for part in state.fCur.split(separator: "/") {
                acc += "/\(part)"
                segs.append((String(part), acc))
            }
        } else {
            segs.append(("我的应用数据 / bdpan", BDPAN_ZONE))
            let rest = state.fCur.dropPrefix(BDPAN_ZONE) ?? ""
            acc = BDPAN_ZONE
            for part in rest.split(separator: "/") {
                acc += "/\(part)"
                segs.append((String(part), acc))
            }
        }
        return segs
    }

    @ViewBuilder
    private var crumbView: some View {
        HStack(spacing: 8) {
            Button { state.gotoPage(.dash) } label: {
                Text("Nimbus")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
            }
            .buttonStyle(.plain)
            Text("›")
                .font(.system(size: 14))
                .foregroundColor(state.pal.faint)
            if state.page == .files && !state.fSearching {
                ForEach(Array(crumbSegments.enumerated()), id: \.offset) { idx, seg in
                    let last = idx == crumbSegments.count - 1
                    if idx > 0 {
                        Text("›")
                            .font(.system(size: 14))
                            .foregroundColor(state.pal.faint)
                    }
                    if last {
                        Text(seg.label)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(state.pal.text)
                            .lineLimit(1)
                    } else {
                        Button { state.navigateTo(seg.path) } label: {
                            Text(seg.label)
                                .font(.system(size: 14))
                                .foregroundColor(state.pal.muted)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                Text(crumbLabel)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(state.pal.text)
            }
        }
    }

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 4) {
                arrowButton("chevron.left", enabled: canBack) { state.navBack() }
                arrowButton("chevron.right", enabled: canFwd) { state.navFwd() }
                arrowButton("chevron.up", enabled: canUp) { state.navUp() }
            }
            crumbView
            Spacer()
            if let label = state.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(label)
                        .font(.system(size: 12.5))
                        .foregroundColor(state.pal.muted)
                }
            }
            if onFiles {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.faint)
                    TextField("搜索文件", text: $state.fSearch)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .frame(width: 150)
                        .onSubmit {
                            let key = state.fSearch.trimmingCharacters(in: .whitespaces)
                            if !key.isEmpty && state.tokenMode() {
                                state.fLoaded = false
                                state.send(.xSearch(key: key), "正在搜索")
                            }
                        }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(state.pal.segBg))

                HStack(spacing: 2) {
                    segIcon("list.bullet", on: !state.fGrid) { state.fGrid = false }
                    segIcon("square.grid.2x2", on: state.fGrid) { state.fGrid = true }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(state.pal.segBg))
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        // 顶部拖拽手柄：28pt 高、通栏宽的透明视图贴在顶栏顶部作背景
        //（见 NimbusApp.DragHandleView），点空白处拖动窗口；顶栏的
        // 前进/后退/搜索/切换控件在它上面，点控件不受影响。
        // isMovableByWindowBackground 已关，只有这里能拖顶栏，
        // 三指滑动/滚动不再被当成拖窗口。
        .background(DragHandleView().frame(height: 28), alignment: .top)
    }

    private func arrowButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        let hovered = hoveredControl == "arrow:\(icon)"
        return Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(enabled ? state.pal.text.opacity(0.75) : state.pal.text.opacity(0.28))
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(hovered && enabled ? state.pal.hoverBg : Color.clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hoveredControl = $0 ? "arrow:\(icon)" : nil }
        .animation(.easeOut(duration: 0.18), value: hovered)
    }

    private func segIcon(_ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        let hovered = hoveredControl == "seg:\(icon)"
        return Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(on ? state.pal.text : state.pal.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(on ? state.pal.segOn : (hovered ? state.pal.hoverBg : Color.clear)))
        }
        .buttonStyle(.plain)
        .onHover { hoveredControl = $0 ? "seg:\(icon)" : nil }
        .animation(.easeOut(duration: 0.18), value: hovered)
    }
}

// ---------------------------------------------------------------------------
// 检查 / 致命错误 / 登录
// ---------------------------------------------------------------------------

struct CheckingView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 220)
            Text("Nimbus")
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(state.pal.text)
            ProgressView()
                .padding(.top, 16)
            Text("正在检查登录状态…")
                .font(.system(size: 14))
                .foregroundColor(state.pal.muted)
                .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FatalView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            Spacer().frame(height: 200)
            Text("Nimbus")
                .font(.system(size: 26, weight: .bold))
                .foregroundColor(state.pal.text)
            Text(state.fatalMsg)
                .font(.system(size: 14))
                .foregroundColor(state.pal.danger)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
                .padding(.horizontal, 60)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 苹果风格的简洁登录页：logo + 一行副标题 + 居中胶囊大按钮。
/// 大段安全须知卡片和“我已阅读”勾选框已删掉——视觉重心不再是一段文字；
/// 底部只留一行小字灰色说明，“安全须知”四个字可点，点开弹窗看全文，
/// 不阻断登录流程。NOTICE_SUMMARY 文本仍在 AppState.swift 里，只是不铺在页上。
struct LoginView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            Spacer()

            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Palette.rgba(74, 144, 255), Palette.rgba(37, 99, 235)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 58, height: 58)
                    .shadow(color: Palette.rgba(37, 99, 235).opacity(0.45), radius: 16, y: 6)
                Image(systemName: "cloud.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.white)
            }
            Text("Nimbus")
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(state.pal.text)
                .padding(.top, 12)
            Text("登录你的百度网盘后，即可转存、分享与管理文件。")
                .font(.system(size: 14))
                .foregroundColor(state.pal.muted)
                .padding(.top, 4)

            // 主按钮默认可用、居中，不再被勾选框置灰。
            PrimaryButton(title: "打开授权页面", enabled: state.busy == nil) {
                state.setConfirmed()
                state.send(.loginScript, "正在获取授权链接")
            }
            .padding(.top, 28)

            // 轮询中：稳定的等待行（不用 busy 标签，busy 每 3 秒一闪一灭会抖）。
            if state.authPollActive {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("已打开授权页面，正在等待你在浏览器中完成授权…")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 14)
            } else if let label = state.busy {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(label)
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 14)
            }

            // 手动兜底：浏览器授权后一般由轮询自动识别；轮询超时或没识别到时，
            // 用这个次要按钮手动确认。“重新打开”会重开浏览器并重启 5 分钟轮询。
            if state.authURL != nil {
                HStack(spacing: 12) {
                    GhostButton(title: "我已授权") {
                        state.stopAuthPoll()
                        state.sendForce(.loginScript, "正在领取授权")
                    }
                    GhostButton(title: "重新打开授权页面") {
                        if let u = state.authURL {
                            state.openURL(u)
                            state.startAuthPoll()
                        }
                    }
                }
                .padding(.top, 14)
            }

            if !state.loginMsg.isEmpty {
                Text(state.loginMsg)
                    .font(.system(size: 13.5))
                    .foregroundColor(state.pal.gold)
                    .padding(.top, 12)
            }

            Spacer()

            // 底部一行小字灰色说明；“安全须知”可点开弹窗看全文。
            HStack(spacing: 0) {
                Text("登录即表示你同意")
                    .foregroundColor(state.pal.muted)
                Button("安全须知") {
                    state.noticeOpen = true
                }
                .buttonStyle(.plain)
                .foregroundColor(state.pal.accent)
                .underline()
            }
            .font(.system(size: 12.5))
            .padding(.bottom, 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 24)
    }
}
