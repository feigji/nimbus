import SwiftUI

struct DashboardView: View {
    @EnvironmentObject var state: AppState

    private var greeting: String {
        let h = nowHourBeijing()
        if h < 6 { return "夜深了" }
        if h < 12 { return "上午好" }
        if h < 14 { return "中午好" }
        if h < 19 { return "下午好" }
        return "晚上好"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "仪表盘", sub: "\(greeting)，怡晨 · 网盘一切正常")

                HStack(alignment: .top, spacing: 16) {
                    storageCard
                        .frame(maxWidth: .infinity)
                    accountCard
                        .frame(width: 300)
                }

                Text("快速访问")
                    .font(.system(size: 11))
                    .tracking(1)
                    .foregroundColor(state.pal.faint)
                    .padding(EdgeInsets(top: 20, leading: 2, bottom: 10, trailing: 0))

                HStack(spacing: 16) {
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
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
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
                .cardStyle(state.pal, padding: 16)
            }
            .padding(EdgeInsets(top: 22, leading: 24, bottom: 24, trailing: 24))
        }
        // 仪表盘动态刷新：每 30 秒轮换刷 quota / 账号；切走页面即停。
        // 文件操作成功后不等定时器，由 AppState 在列表回来后立即刷（见 applyList）。
        .task {
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard state.screen == .main, state.busy == nil else { continue }
                tick += 1
                if tick % 2 == 1 {
                    state.send(.quotaBd, "正在刷新容量")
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
                .padding(.top, 10)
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
                .padding(.top, 14)
                Text(String(format: "已用 %.1f%% · 还剩 %@", pct * 100, fmtSize(total >= used ? total - used : 0)))
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 10)
            } else {
                Text("容量读取中…")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 12)
                SmallButton(title: "重新读取") {
                    state.send(.quotaBd, "正在查询容量")
                }
                .padding(.top, 8)
            }
        }
        .cardStyle(state.pal)
    }

    private var accountCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("账号信息")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
            let disp = !state.username.isEmpty ? state.username
                : (!state.apiName.isEmpty ? state.apiName : "—")
            Text(disp)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(state.pal.text)
                .padding(.top, 10)
            Text(state.isSvip ? "百度网盘 SVIP" : "百度网盘账号")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
                .padding(.top, 2)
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
            .padding(.top, 12)
        }
        .cardStyle(state.pal)
    }

    private func quickCard(page: Page, icon: String, title: String, desc: String) -> some View {
        Button {
            state.page = page
            if page == .files && !state.fLoaded {
                state.refreshFiles()
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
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
            .cardStyle(state.pal, padding: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
