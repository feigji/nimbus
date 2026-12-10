import SwiftUI
import WebKit

struct RootView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            BackgroundView(pal: state.pal, dark: state.dark, transparency: state.windowTransparency, transparent: state.theme == .transparent)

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
        // 红绿灯修复（任务 7）：WindowAccessor 挂在 RootView 最外层，不随
        // 登录/主界面切换而卸载；它的 NSView 一进窗口就配好真窗口，
        // 配置逻辑见 NimbusApp.swift 的 configureNimbusWindow。
        .background(WindowAccessorView())
        .frame(minWidth: 980, idealWidth: 1180, minHeight: 640, idealHeight: 760)
        // 窗口圆角：窗口是 .hiddenTitleBar（见 NimbusApp.swift），系统
        // 标题栏条仍在顶部（约 12pt 框圆角，顶上那条带子是它；无边框方案
        // 试过三版，红绿灯位置/灰滑杆/红绿灯不显示轮番出问题，2026-11-30
        // 用户决定用回系统标题栏）。内容背景（BackgroundView / 侧边栏）
        // 是方形铺满窗口的，在最外层裁成 28pt 连续圆角（2026-11-30 用户
        // 反馈圆角还是小：之前这里只裁 17pt，NimbusApp 里 contentView
        // 的 layer 设了 28pt 也没用——SwiftUI 内容先被 clipShape 裁到
        // 17pt，窗口实际露出来的就是 17pt；两处必须改成同一个数）。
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
                    case .search: SearchView()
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
                (.search, "搜索", "magnifyingglass", nil),
                (.transfer, "转存", "tray.and.arrow.down.fill", nil),
                (.tasks, "传输", "arrow.up.arrow.down", transferBadge > 0 ? transferBadge : nil),
                (.recycle, "回收站", "trash", nil),
            ])
            navGroup("系统", items: [
                (.perf, "性能", "chart.bar.fill", nil),
                (.settings, "设置", "gearshape.fill", nil),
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
        // 顶部留空给系统红绿灯：.hiddenTitleBar 后红绿灯仍由系统画在
        // 左上角（约 12~24pt 高、12~76pt 宽），内容顶到窗口边缘；
        // 品牌行顶到 18pt 会压住红绿灯，照设计稿侧边栏的 traffic 行
        // （设计稿里红绿灯占一行）留 36pt，品牌行落到红绿灯下方。
        .padding(EdgeInsets(top: 36, leading: 14, bottom: 16, trailing: 14))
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
        case .search: return "搜索"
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

/// 两步登录页（v0.5.40，按网页演示逐字照做）：
/// 登录页就是窗口本身——不透明纯色底铺满整个窗口（含标题栏区域，盖住
/// 顶部那条紫蓝渐变带），不嵌套小框、无渐变带、无副标题、无步骤文字。
/// 第一步只一个“打开授权页面”按钮；点后按钮隐藏，只一行带转圈的
/// 等待文字 + 一行小灰字“我已授权 · 重新打开授权页面”；授权成功
/// （轮询自动识别）绿勾“授权成功，正在进入下一步…”1.3 秒后切第二步。
/// 第二步只填 Token：标签“百度 Token”、输入框、“如何获取 Token？”
/// （弹窗向导）、“完成，进入 Nimbus”；空 Token 点完成显示灰字提示
/// （不是红字）；保存成功绿勾“Token 已保存，正在进入…”1.3 秒后进主界面。
/// 两步面板切换 0.3s 淡入上移。
struct LoginView: View {
    @EnvironmentObject var state: AppState
    /// 空 Token 点完成时显示的灰字提示；一输入就消失。
    @State private var showEmptyTokenHint = false
    /// “如何获取 Token？”向导弹窗是否打开。
    @State private var wizardOpen = false

    var body: some View {
        ZStack {
            // 不透明背景铺满整个窗口（含标题栏区域）：浅色纯白、深色
            // 43,40,51，不跟窗口透明度走——登录页本身盖住顶部那条
            // 透桌面壁纸的紫蓝渐变带。
            (state.dark ? Palette.rgba(43, 40, 51) : Palette.rgba(255, 255, 255))
                .ignoresSafeArea()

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

                // 两步面板切换：0.3s 淡入上移。
                Group {
                    if state.loginStep == .auth {
                        authStep
                    } else {
                        tokenStep
                    }
                }
                .transition(.opacity.combined(with: .offset(y: 12)))
                .animation(.easeOut(duration: 0.3), value: state.loginStep)
                .padding(.top, 28)

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 24)

            // “如何获取 Token？”向导弹窗（单个居中弹窗，不嵌套）。
            if wizardOpen {
                TokenWizardModal(isOpen: $wizardOpen)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        }
        .animation(.easeOut(duration: 0.3), value: wizardOpen)
    }

    // -- 第一步：浏览器授权 -----------------------------------------------
    private var authStep: some View {
        VStack(spacing: 0) {
            if state.loginAuthed {
                // 已授权成功态：绿勾 + 提示，1.3 秒后切第二步（AppState 里定时）。
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(state.pal.green)
                    Text("授权成功，正在进入下一步…")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.text)
                }
            } else if state.authPollActive {
                // 轮询中：只一行带转圈的等待文字 + 一行小灰字手动兜底。
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在等待你在浏览器中完成授权…")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                HStack(spacing: 6) {
                    Button("我已授权") {
                        state.stopAuthPoll()
                        state.sendForce(.loginScript, "正在领取授权")
                    }
                    .buttonStyle(.plain)
                    Text("·")
                        .foregroundColor(state.pal.faint)
                    Button("重新打开授权页面") {
                        if let u = state.authURL {
                            state.openURL(u)
                            state.startAuthPoll()
                        }
                    }
                    .buttonStyle(.plain)
                }
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
                .padding(.top, 12)
            } else if let label = state.busy {
                // 正在取授权链接（短暂）：转圈 + 忙碌文案，按钮先藏起来。
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(label)
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
            } else {
                // 初始：只一个按钮。
                PrimaryButton(title: "打开授权页面") {
                    state.setConfirmed()
                    state.send(.loginScript, "正在获取授权链接")
                }
            }

            // 登录失败 / 超时等提示：灰字，不用原来那句金色。
            if !state.loginMsg.isEmpty && !state.loginAuthed {
                Text(state.loginMsg)
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 12)
            }
        }
    }

    // -- 第二步：粘贴 Token ------------------------------------------------
    private var tokenStep: some View {
        VStack(spacing: 0) {
            if state.loginTokenSaved {
                // 保存成功态：绿勾 + 提示，1.3 秒后进主界面（AppState 里定时）。
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(state.pal.green)
                    Text("Token 已保存，正在进入…")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.text)
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text("百度 Token")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(state.pal.text)
                    SecureField("粘贴从百度开放平台获取的 access_token", text: $state.tokenInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                        .padding(.top, 8)
                        .onChange(of: state.tokenInput) { _ in
                            showEmptyTokenHint = false
                            state.loginTokenError = ""
                        }
                    Button("如何获取 Token？") { wizardOpen = true }
                        .buttonStyle(.plain)
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.accent)
                        .padding(.top, 10)
                }
                .frame(maxWidth: 360)

                PrimaryButton(title: "完成，进入 Nimbus", enabled: state.busy == nil) {
                    let token = state.tokenInput.trimmingCharacters(in: .whitespacesAndNewlines)
                    if token.isEmpty {
                        showEmptyTokenHint = true
                    } else {
                        showEmptyTokenHint = false
                        state.send(.saveToken(token: token), "正在校验令牌")
                    }
                }
                .padding(.top, 20)

                if showEmptyTokenHint {
                    Text("请先粘贴百度 Token")
                        .font(.system(size: 13))
                        .foregroundColor(Palette.rgba(110, 110, 115))
                        .padding(.top, 10)
                } else if !state.loginTokenError.isEmpty {
                    Text(state.loginTokenError)
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                        .multilineTextAlignment(.center)
                        .padding(.top, 10)
                }
            }
        }
    }
}

/// “如何获取 Token？”向导弹窗（v0.5.40，单个居中弹窗，不嵌套）：
/// 660×390 横向长方形，圆角 18，遮罩 rgba(28,28,30,0.32) 盖满窗口；
/// 文字居中 17px、行高 1.7，内容最大宽 460px；右上角 ×、点遮罩或
/// Esc 关闭（不改主页面）；出现 0.3s 淡入 + 轻微上移缩放，消失同样
/// 平滑；步骤切换 0.3s 淡入 + 轻微右移；步骤靠右侧垂直居中的圆形
/// 箭头“›”切换（48×48；第一步可点，第二步未填 AppKey 时灰色点不动，
/// 第三步隐藏）。第三步只有一只蓝色按钮“请点此授权”，授权链接只在
/// 内部生成、不展示给用户；点后在内嵌网页（WKWebView）里打开授权链接，
/// 用户登录授权后软件直接从网址读到 Access Token、填进弹窗，再点
/// “下一步”关闭弹窗、Token 自动填入主页面并保存、直接进主界面。
struct TokenWizardModal: View {
    @EnvironmentObject var state: AppState
    @Binding var isOpen: Bool
    @State private var step = 1
    @State private var appKey = ""
    @State private var token = ""
    @State private var waiting = false
    @State private var webOpen = false

    /// 授权链接只在内部生成，不展示给用户。
    private var authURL: URL? {
        let key = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        return URL(string: "https://openapi.baidu.com/oauth/2.0/authorize?response_type=token&client_id=\(key)&redirect_uri=oob&scope=basic,netdisk")
    }

    /// 右侧箭头是否可点：第一步可点，第二步须先填 AppKey，第三步隐藏。
    private var arrowEnabled: Bool {
        if step == 1 { return true }
        if step == 2 { return !appKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return false
    }

    private func close() {
        isOpen = false
    }

    /// 箭头：第一步 → 第二步；第二步（AppKey 已填）→ 第三步。
    private func nextStep() {
        if step == 1 {
            step = 2
        } else if step == 2 {
            guard arrowEnabled else { return }
            step = 3
        }
    }

    /// 第三步“下一步”：关闭弹窗，Token 自动填入主页面第二步输入框
    /// 并保存、直接进主界面；用户不再回页面粘贴。
    private func finish() {
        let t = token
        close()
        state.tokenInput = t
        state.send(.saveToken(token: t), "正在校验令牌")
    }

    var body: some View {
        ZStack {
            // 遮罩：盖满窗口，点它关闭（不改主页面）。
            Color(.sRGB, red: 28 / 255, green: 28 / 255, blue: 30 / 255, opacity: 0.32)
                .ignoresSafeArea()
                .onTapGesture { close() }

            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(state.pal.modal)
                    .shadow(color: .black.opacity(0.25), radius: 24, y: 8)

                // 步骤内容：居中，最大宽 460；切换 0.3s 淡入 + 轻微右移。
                Group {
                    if step == 1 { stepOne }
                    else if step == 2 { stepTwo }
                    else { stepThree }
                }
                .frame(maxWidth: 460)
                .transition(.opacity.combined(with: .offset(x: -12)))
                .animation(.easeOut(duration: 0.3), value: step)
            }
            .frame(width: 660, height: 390)
            // 右上角关闭 ×。
            .overlay(alignment: .topTrailing) {
                Button(action: close) {
                    Text("×")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(state.pal.muted)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(14)
            }
            // 右侧垂直居中圆形箭头“›”（第三步隐藏）。
            .overlay(alignment: .trailing) {
                if step < 3 {
                    Button(action: nextStep) {
                        Text("›")
                            .font(.system(size: 26, weight: .medium))
                            .foregroundColor(.white)
                            .frame(width: 48, height: 48)
                            .background(Circle().fill(arrowEnabled ? state.pal.accent : Palette.rgba(142, 142, 147)))
                    }
                    .buttonStyle(.plain)
                    .disabled(!arrowEnabled)
                    .padding(.trailing, 18)
                }
            }
        }
        .onExitCommand { close() }
        .sheet(isPresented: $webOpen, onDismiss: { if token.isEmpty { waiting = false } }) {
            if let url = authURL {
                AuthWebSheet(url: url) { t in
                    token = t
                    waiting = false
                    webOpen = false
                }
            }
        }
    }

    // -- 向导第一步 ---------------------------------------------------------
    private var stepOne: some View {
        HStack(spacing: 0) {
            Button("打开百度网盘开放平台") {
                if let u = URL(string: "https://pan.baidu.com/union/console/applist") {
                    NSWorkspace.shared.open(u)
                }
            }
            .buttonStyle(.plain)
            .foregroundColor(state.pal.accent)
            Text("，登录后创建一个应用。")
                .foregroundColor(state.pal.text)
        }
        .font(.system(size: 17))
        .lineSpacing(8)
        .multilineTextAlignment(.center)
    }

    // -- 向导第二步 ---------------------------------------------------------
    private var stepTwo: some View {
        VStack(spacing: 0) {
            Text("在应用里找到 AppKey，填入下面这个框里。")
                .font(.system(size: 17))
                .foregroundColor(state.pal.text)
                .multilineTextAlignment(.center)
                .lineSpacing(8)
            VStack(alignment: .leading, spacing: 0) {
                Text("AppKey")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(state.pal.text)
                TextField("把 AppKey 粘贴到这里", text: $appKey)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                    .padding(.top, 8)
            }
            .frame(maxWidth: 360)
            .padding(.top, 20)
        }
    }

    // -- 向导第三步 ---------------------------------------------------------
    private var stepThree: some View {
        VStack(spacing: 0) {
            if !token.isEmpty {
                // 已拿到 Token：只读框 + 提示 + 全宽“下一步”。
                VStack(alignment: .leading, spacing: 0) {
                    Text("Access Token")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(state.pal.text)
                    TextField("", text: .constant(token))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .disabled(true)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                        .padding(.top, 8)
                }
                .frame(maxWidth: 360)
                Text("已自动获取，不用再手动复制。")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 14)
                Button(action: finish) {
                    Text("下一步")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(LinearGradient(
                            colors: [Palette.rgba(74, 144, 255), Palette.rgba(37, 99, 235)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 360)
                .padding(.top, 16)
            } else if waiting {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在等待授权完成…")
                        .font(.system(size: 15))
                        .foregroundColor(state.pal.muted)
                }
            } else {
                Button("请点此授权") {
                    waiting = true
                    webOpen = true
                }
                .buttonStyle(.plain)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .padding(.horizontal, 28)
                .padding(.vertical, 12)
                .background(LinearGradient(
                    colors: [Palette.rgba(74, 144, 255), Palette.rgba(37, 99, 235)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
            }
        }
    }
}

/// 内嵌授权网页（WKWebView，macOS 自带 WebKit，无额外依赖）：
/// 打开百度 OAuth 授权链接，用户在里面登录并点授权；软件监听网址
/// 变化，授权完成后直接从网址里读到 Access Token（在 #access_token=
/// 后面），不用用户再去地址栏复制。登录态（Cookie）存在系统默认数据
/// 区，下次打开不用重登。
struct AuthWebSheet: View {
    @EnvironmentObject var state: AppState
    let url: URL
    var onToken: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("百度授权")
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(.plain)
                    .foregroundColor(state.pal.accent)
            }
            .padding(16)
            AuthWebView(url: url, onToken: onToken)
        }
        .frame(width: 560, height: 700)
    }
}

struct AuthWebView: NSViewRepresentable {
    let url: URL
    var onToken: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onToken: onToken)
    }

    func makeNSView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.navigationDelegate = context.coordinator
        context.coordinator.attach(webView: webView)
        webView.load(URLRequest(url: url))
        return webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let onToken: (String) -> Void
        private weak var webView: WKWebView?
        private var observation: NSKeyValueObservation?
        private var timer: Timer?
        private var found = false

        init(onToken: @escaping (String) -> Void) {
            self.onToken = onToken
        }

        deinit {
            observation?.invalidate()
            timer?.invalidate()
        }

        func attach(webView: WKWebView) {
            self.webView = webView
            // KVO 监听网址变化（含 # 后面的 fragment 变化）。
            observation = webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                self?.check()
            }
            // 兜底轮询：每 0.5 秒看一次网址，防止个别跳转不触发上面两路。
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                self?.check()
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            check()
        }

        private func check() {
            guard !found, let s = webView?.url?.absoluteString,
                  let token = Self.extractAccessToken(from: s) else { return }
            found = true
            observation?.invalidate()
            timer?.invalidate()
            onToken(token)
        }

        /// 从网址里取 access_token（在 #access_token= 或 ?access_token= 后面，
        /// 到下一个 & 为止）。百度隐式授权（response_type=token）把它放在
        /// # 后面，浏览器不会把它发给服务器，但 WKWebView 能直接读到完整网址。
        static func extractAccessToken(from urlString: String) -> String? {
            guard let range = urlString.range(of: "access_token=") else { return nil }
            let rest = urlString[range.upperBound...]
            let end = rest.firstIndex(of: "&") ?? rest.endIndex
            let raw = String(rest[..<end])
            let token = raw.removingPercentEncoding ?? raw
            return token.isEmpty ? nil : token
        }
    }
}
