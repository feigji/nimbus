import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var state: AppState

    /// 首页卡片统一间距：第一行、第二行共用这同一个常量。
    /// v0.4.5 缝不一致的根因（不是 GeometryReader 量错宽）：
    /// GeometryReader 是本 VStack 的直接子视图，和快捷行 HStack 拿到的是
    /// 同一个内容宽，(w-16)*11/20 + (w-16)*9/20 + 16 = w，格子本身正好
    /// 铺满；但两卡的宽度 .frame 是在 .cardStyle 之后、在 HStack 里加的，
    /// 背景在 cardStyle 那一步就按内容理想宽定死了——账号卡内部没有
    /// Spacer / GeometryReader / maxWidth 这类贪婪子视图，内容理想宽只有
    /// 约 210pt，背景就只有约 246pt 宽，被居中放在约 405pt 的格子里，
    /// 左右各空约 80pt 透明，看起来缝大了约 80pt、整行右端也没占满
    /// （同高度 168 那个“frame 写在 cardStyle 后面背景不跟长”的 bug，
    /// 只不过这次发生在宽度轴）。修法：两卡内部先 .frame(maxWidth:
    /// .infinity) 再 .cardStyle（同快捷卡 QuickCardView 已有的写法），
    /// 背景一定铺满格子；格子宽仍由 GeometryReader 按 11:9 量，
    /// layoutPriority 只能决定抢空间的先后、做不了 11:9 定比，
    /// Grid 的列宽由内容定、也做不了定比，所以 GeometryReader 保留。
    private let cardGap: CGFloat = 16

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "首页")

                // 第一行比例 11:9（容量窄 55%、账号宽 45%，用户明确要求）：
                // 断点不再与快捷行三等分重合，以用户比例为准，不强求对齐。
                // 总高 204 = 内容 168 + 上下各 18 内边距
                //（见两卡的 .frame(maxWidth:.infinity, minHeight:168, maxHeight:168)）。
                GeometryReader { geo in
                    HStack(alignment: .top, spacing: cardGap) {
                        storageCard
                            .frame(width: (geo.size.width - cardGap) * 11 / 20)
                        accountCard
                            .frame(width: (geo.size.width - cardGap) * 9 / 20)
                    }
                }
                .frame(height: 204)

                Text("快速访问")
                    .font(.system(size: 11))
                    .tracking(1)
                    .foregroundColor(state.pal.faint)
                    .padding(EdgeInsets(top: 20, leading: 2, bottom: 10, trailing: 0))

                HStack(alignment: .top, spacing: cardGap) {
                    quickCard(page: .files, icon: "folder.fill", title: "文件", desc: "浏览和管理网盘文件")
                    quickCard(page: .tasks, icon: "arrow.up.arrow.down", title: "传输", desc: "下载与上传任务")
                    quickCard(page: .transfer, icon: "tray.and.arrow.down.fill", title: "转存", desc: "把分享链接存进网盘")
                }

                Text("最近动态")
                    .font(.system(size: 11))
                    .tracking(1)
                    .foregroundColor(state.pal.faint)
                    .padding(EdgeInsets(top: 20, leading: 2, bottom: 10, trailing: 0))

                VStack(spacing: 4) {
                    if state.activity.isEmpty {
                        Text("本次打开还没有操作记录，去文件页逛逛吧。")
                            .font(.system(size: 13.5))
                            .foregroundColor(state.pal.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ForEach(Array(state.activity.enumerated()), id: \.offset) { _, act in
                            HStack(spacing: 13) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(state.pal.tile)
                                        .frame(width: 30, height: 30)
                                    Image(systemName: "doc.fill")
                                        .font(.system(size: 14))
                                        .foregroundColor(state.pal.accent)
                                }
                                Text(act.text)
                                    .font(.system(size: 13.5))
                                    .foregroundColor(state.pal.text)
                                    .lineLimit(1)
                                Spacer()
                                Text(act.when)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(state.pal.faint)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .cardStyle(state.pal, padding: 20)
            }
            // 各页整体往上提：内容区顶部内边距 22→10（左右 24、下边 24 不变）。
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
        }
        // 首页动态刷新：每 30 秒轮换刷 quota / 账号；切走页面即停。
        // 文件操作成功后不等定时器，由 AppState 在列表回来后立即刷（见 applyList）。
        .task {
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard state.screen == .main, state.busy == nil else { continue }
                tick += 1
                if tick % 2 == 1 {
                    state.refreshQuota()
                } else {
                    state.send(.whoami, "正在刷新账号")
                }
            }
        }
    }

    private var storageCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("总存储空间")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                Spacer()
                if state.isSvip {
                    Text("SVIP")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(state.pal.gold)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Palette.rgba(255, 190, 60, 41)))
                }
            }
            if let (total, used) = state.storageNumbers() {
                let (num, unit) = fmtSizeParts(used)
                let (tnum, tunit) = fmtSizeParts(total)
                // 卡内纵向占满：标题/大数字/进度条/已用信息四组之间用 Spacer 撑开，
                // 不用固定 .padding(.top)——否则内容只占上面约 120pt、下面空一大截；
                // 卡高固定 168，三个 Spacer 平分剩余空间，间隔均匀。
                Spacer()
                HStack(alignment: .lastTextBaseline, spacing: 6) {
                    Text(num)
                        .font(.system(size: 38, weight: .bold))
                        .foregroundColor(state.pal.text)
                    Text(unit)
                        .font(.system(size: 16))
                        .foregroundColor(state.pal.text)
                    Text("共 \(tnum) \(tunit)")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                Spacer()
                let pct = total > 0 ? Double(used) / Double(total) : 0
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.rgba(255, 255, 255, 30))
                        Capsule()
                            .fill(LinearGradient(
                                colors: [Palette.rgba(87, 182, 255), Palette.rgba(47, 123, 255)],
                                startPoint: .leading, endPoint: .trailing))
                            .frame(width: geo.size.width * CGFloat(min(max(pct, 0), 1)))
                    }
                }
                .frame(height: 8)
                Spacer()
                Text(String(format: "已用 %.1f%% · 还剩 %@", pct * 100, fmtSize(total >= used ? total - used : 0)))
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
            } else if let err = state.quotaError {
                // 两种来源都失败：显示具体失败原因 + 重新读取，不再无限“容量读取中…”。
                Text("容量读取失败")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(state.pal.danger)
                    .padding(.top, 12)
                Text(err)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.muted)
                    .lineLimit(3)
                    .padding(.top, 6)
                // 失败态也纵向占满：Spacer 把按钮推到底部，不留空。
                Spacer()
                SmallButton(title: "重新读取", enabled: state.busy == nil) {
                    state.quotaError = nil
                    state.refreshQuota()
                }
            } else {
                Text("容量读取中…")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 12)
                // 加载态也纵向占满：Spacer 把按钮推到底部，不留空。
                Spacer()
                SmallButton(title: "重新读取", enabled: state.busy == nil) {
                    state.refreshQuota()
                }
            }
        }
        // 两张卡片等高（照设计稿 .grid2 align-items:stretch + .card height:100%）。
        // 高度根因（实测截图量过：存储卡背景高约 117pt、账号卡约 130pt，
        // 明明都写了 height 168）：VStack 横向会撑满、纵向只按内容高——
        // .frame(height:168) 写在 .cardStyle 后面时，背景在 frame 之前就按
        // 内容高定死了，frame 多出来的高度是透明的。所以定高必须写在
        // .cardStyle 前面，让背景包住定高的框；这里写 168，cardStyle 再加
        // 上下各 18pt 内边距，卡片总高 204pt（2026-11-29 用户反馈卡片太矮、
        // 页面空，168 太矮，改高到 204，接近黄金比例观感）。
        // 宽度同理（v0.4.5 缝大的根因，见文件头 cardGap 注释）：
        // maxWidth:.infinity 也必须写在 .cardStyle 前面，让背景铺满外层
        // 按 11:9 分到的格子；只写定高时，背景宽由内容理想宽决定。
        .frame(maxWidth: .infinity, minHeight: 168, maxHeight: 168, alignment: .topLeading)
        .cardStyle(state.pal)
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("账号信息")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
            // 与容量卡同法：标题/账号名/会员行/徽章行四组之间用 Spacer 撑满
            // 168 高，分布方式与容量卡一致，不再顶部堆叠、下面留空。
            Spacer()
            let disp = !state.username.isEmpty ? state.username
                : (!state.apiName.isEmpty ? state.apiName : "—")
            Text(disp)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(state.pal.text)
            Spacer()
            Text(state.isSvip ? "百度网盘 SVIP" : "百度网盘账号")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
            Spacer()
            HStack(spacing: 8) {
                Text("bdpan 已授权")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(state.pal.accent)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(state.pal.accentSoft))
                Text(state.hasToken ? "全盘 API 已连接" : "全盘 API 未授权")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(state.hasToken ? state.pal.green : state.pal.gold)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Palette.rgba(46, 204, 113, 30)))
            }
        }
        // 与容量卡片等高（定高 + maxWidth 都写在 .cardStyle 前面，
        // 见 storageCard 注释），背景铺满外层按 11:9 分到的格子。
        .frame(maxWidth: .infinity, minHeight: 168, maxHeight: 168, alignment: .topLeading)
        .cardStyle(state.pal)
    }

    private func quickCard(page: Page, icon: String, title: String, desc: String) -> some View {
        QuickCardView(page: page, icon: icon, title: title, desc: desc)
    }
}

/// 快速访问卡片：照设计稿 .quick:hover，上浮 -2px + 阴影 + 背景变亮（macOS 13 可用 API）。
private struct QuickCardView: View {
    @EnvironmentObject var state: AppState
    let page: Page
    let icon: String
    let title: String
    let desc: String
    @State private var hover = false

    var body: some View {
        Button {
            state.page = page
            if page == .files && !state.fLoaded {
                state.refreshFiles()
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(state.pal.accentSoft)
                        .frame(width: 42, height: 42)
                    Image(systemName: icon)
                        .font(.system(size: 19))
                        .foregroundColor(state.pal.accent)
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .padding(.top, 10)
                Text(desc)
                    .font(.system(size: 12))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // 三张快捷卡等高：maxHeight:.infinity 写在 .cardStyle 前面，
            // 让三张卡都撑到同行最高那张的高度（同首页两卡的修法），
            // 内容顶部对齐。minHeight 160：卡片太矮页面显空，拉高后总高约 192，
            // 与约 300pt 卡宽的比接近黄金比例。
            .frame(minHeight: 160, maxHeight: .infinity, alignment: .top)
            .cardStyle(state.pal, padding: 16)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.white.opacity(hover ? 0.05 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .offset(y: hover ? -2 : 0)
        .shadow(color: .black.opacity(hover ? 0.28 : 0), radius: hover ? 12 : 0, y: hover ? 6 : 0)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.18), value: hover)
    }
}
