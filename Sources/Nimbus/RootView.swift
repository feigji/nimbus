import SwiftUI

struct RootView: View {
    @EnvironmentObject var state: AppState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            BackgroundView(pal: state.pal, dark: state.dark, glass: state.glassLevel)

            switch state.screen {
            case .checking:
                CheckingView()
            case .fatal:
                FatalView()
            case .login:
                LoginView()
            case .main:
                MainView()
            }

            ModalsOverlay()
        }
        .frame(minWidth: 980, idealWidth: 1180, minHeight: 640, idealHeight: 760)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 品牌
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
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

            navGroup("概览", items: [(.dash, "仪表盘", "square.grid.2x2.fill")])
            navGroup("功能", items: [
                (.files, "文件", "folder.fill"),
                (.tasks, "传输", "arrow.up.arrow.down"),
                (.transfer, "转存", "tray.and.arrow.down.fill"),
                (.recycle, "回收站", "trash"),
            ])
            navGroup("系统", items: [
                (.settings, "设置", "gearshape.fill"),
                (.perf, "性能", "chart.bar.fill"),
                (.about, "关于", "info.circle"),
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
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(state.pal.segBg))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(state.pal.stroke, lineWidth: 1))
        }
        .padding(EdgeInsets(top: 18, leading: 14, bottom: 16, trailing: 14))
        .background(state.pal.sidebar)
        .overlay(Rectangle().fill(state.pal.stroke).frame(width: 1), alignment: .trailing)
    }

    @ViewBuilder
    private func navGroup(_ title: String, items: [(Page, String, String)]) -> some View {
        Text(title)
            .font(.system(size: 11))
            .tracking(1)
            .foregroundColor(state.pal.faint)
            .padding(EdgeInsets(top: 12, leading: 10, bottom: 6, trailing: 0))
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            let (pg, name, icon) = item
            let on = state.page == pg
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
                }
                .foregroundColor(on ? .white : state.pal.text.opacity(0.82))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(on
                              ? LinearGradient(colors: [Palette.rgba(47, 123, 255), Palette.rgba(31, 107, 255)],
                                               startPoint: .leading, endPoint: .trailing)
                              : LinearGradient(colors: [Color.clear, Color.clear],
                                               startPoint: .leading, endPoint: .trailing))
                )
                .shadow(color: on ? Palette.rgba(31, 107, 255).opacity(0.35) : .clear, radius: 9, y: 3)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 2)
        }
    }
}

struct TopBarView: View {
    @EnvironmentObject var state: AppState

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
        case .dash: return "仪表盘"
        case .tasks: return "传输"
        case .transfer: return "转存"
        case .recycle: return "回收站"
        case .settings: return "设置"
        case .perf: return "性能"
        case .about: return "关于"
        case .files: return "文件"
        }
    }

    /// 面包屑段：(显示名, 路径)。点 Nimbus 回仪表盘；文件页每级可点回。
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
                .background(RoundedRectangle(cornerRadius: 10).fill(state.pal.segBg))

                HStack(spacing: 2) {
                    segIcon("list.bullet", on: !state.fGrid) { state.fGrid = false }
                    segIcon("square.grid.2x2", on: state.fGrid) { state.fGrid = true }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 10).fill(state.pal.segBg))
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
    }

    private func arrowButton(_ icon: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(enabled ? state.pal.text.opacity(0.75) : state.pal.text.opacity(0.28))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func segIcon(_ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundColor(on ? state.pal.text : state.pal.muted)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? state.pal.segOn : Color.clear))
        }
        .buttonStyle(.plain)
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

struct LoginView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 17, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Palette.rgba(74, 144, 255), Palette.rgba(37, 99, 235)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 58, height: 58)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 28))
                        .foregroundColor(.white)
                }
                .padding(.top, 56)
                Text("Nimbus")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundColor(state.pal.text)
                    .padding(.top, 10)
                Text("登录你的百度网盘后，即可转存、分享与管理文件。")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 0) {
                    Text(NOTICE_SUMMARY)
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.text)
                        .lineSpacing(4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cardStyle(state.pal)
                    Toggle("我已阅读并同意安全须知", isOn: $state.noticeChecked)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.text)
                        .padding(.top, 14)

                    HStack(spacing: 12) {
                        PrimaryButton(title: "打开授权页面",
                                      enabled: state.noticeChecked && state.busy == nil) {
                            state.setConfirmed()
                            state.send(.loginScript, "正在获取授权链接")
                        }
                        if state.authURL != nil {
                            PrimaryButton(title: "我已授权，完成登录", enabled: state.busy == nil) {
                                state.send(.loginScript, "正在领取授权")
                            }
                            GhostButton(title: "重新打开授权页面") {
                                if let u = state.authURL { state.openURL(u) }
                            }
                        }
                    }
                    .padding(.top, 14)

                    if let label = state.busy {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(label)
                                .font(.system(size: 13))
                                .foregroundColor(state.pal.muted)
                        }
                        .padding(.top, 12)
                    }
                    if !state.loginMsg.isEmpty {
                        Text(state.loginMsg)
                            .font(.system(size: 13.5))
                            .foregroundColor(state.pal.gold)
                            .padding(.top, 12)
                    }
                }
                .frame(maxWidth: 600)
                .padding(.top, 18)
                .padding(.bottom, 40)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
        }
    }
}
