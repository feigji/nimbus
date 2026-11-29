import SwiftUI

struct RecycleView: View {
    @EnvironmentObject var state: AppState

    private var busy: Bool { state.busy != nil }
    /// 正在退场的行：先播 0.3 秒淡出 + 右移 + 高度收拢，播完再发请求
    @State private var exiting: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("回收站")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(state.pal.text)
                Spacer()
                SmallIconButton(systemImage: "arrow.clockwise", help: "刷新") {
                    state.refreshRecycle()
                }
                if state.rClearArmed {
                    DangerButton(title: "确认清空？", enabled: !busy, compact: true) {
                        // 清空也用 sendForce：普通 send 在 busy 时会被静默丢掉，
                        // 用户点了没反应、也没有任何提示（恢复/彻底删除同理）。
                        state.sendForce(.xRecycleClear, "正在清空回收站")
                    }
                    SmallButton(title: "取消") { state.rClearArmed = false }
                } else {
                    DangerButton(title: "清空回收站",
                                 enabled: state.hasToken && !busy && !state.rItems.isEmpty,
                                 compact: true) {
                        state.rClearArmed = true
                    }
                }
            }
            .padding(.bottom, 14)

            if !state.hasToken {
                Text("回收站需要全盘 API 授权后才能使用，请到设置页粘贴 access_token。")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.gold)
                Spacer()
            } else {
                if !state.rLoaded {
                    // 加载中：旧版这里什么都不画，请求被 busy 丢掉时页面
                    // 就是一片空白、用户分不清是在加载还是没数据。
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载回收站…")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                    }
                    .padding(.bottom, 8)
                }
                if !state.rMsg.isEmpty {
                    // 失败原文（含 errno，见 XpanClient.check）：成功时 AppState
                    // 已清掉 rMsg，这里只剩失败/操作失败两种可能，不会和空态混淆。
                    Text(state.rMsg)
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                        .padding(.bottom, 8)
                }
                if state.rLoaded && !state.rItems.isEmpty && state.rMsg.isEmpty {
                    // 成功带数据的凭证：接口已返回、共 N 项——加载成功/失败/
                    // 空三种状态各有各的文案，不再只凭“有没有行”判断。
                    Text("共 \(state.rItems.count) 项")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                        .padding(.bottom, 8)
                }
                if !state.rDiag.isEmpty {
                    // 原样诊断（见 AppState.rDiag）：接口到底返回了什么、几点查的，
                    // 直接摊在界面上——再有“没数据”先看这行，不用猜。
                    Text(state.rDiag)
                        .font(.system(size: 12))
                        .foregroundColor(state.pal.faint)
                        .padding(.bottom, 8)
                }
                if state.rLoaded && state.rItems.isEmpty && state.rMsg.isEmpty {
                    // 回收站空态：与文件页同一套居中样式（2026-11-29 用户反馈）。
                    VStack(spacing: 10) {
                        Image(systemName: "folder")
                            .font(.system(size: 56, weight: .light))
                            .foregroundColor(state.pal.faint)
                        Text("No Files")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(state.pal.text)
                        Text("The recycle bin is empty")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 380)
                    .transition(.opacity)
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(state.rItems) { it in
                            HStack(spacing: 13) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(state.pal.tile)
                                        .frame(width: 36, height: 36)
                                    FileGlyph(entry: it, size: 18)
                                }
                                Text(it.name)
                                    .font(.system(size: 14))
                                    .foregroundColor(state.pal.text)
                                    .lineLimit(1)
                                Spacer()
                                Text(it.isDir ? "—" : fmtSize(it.size))
                                    .font(.system(size: 12.5))
                                    .foregroundColor(state.pal.faint)
                                if !it.path.isEmpty {
                                    Text("原位置 \(it.path)")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(state.pal.faint)
                                        .lineLimit(1)
                                        .frame(maxWidth: 260, alignment: .trailing)
                                }
                                SmallButton(title: "恢复", enabled: !busy) {
                                    exitThen(it) {
                                        // 用 sendForce：恢复/彻底删除正撞上列表加载
                                        // （busy 非空）时，普通 send 会被静默丢掉。
                                        state.sendForce(.xRecycleRestore(fsids: [it.fsid]), "正在恢复")
                                    }
                                }
                                DangerButton(title: "彻底删除", enabled: !busy, compact: true) {
                                    exitThen(it) {
                                        state.sendForce(.xRecycleDelete(fsids: [it.fsid]), "正在彻底删除")
                                    }
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 11)
                            // 退场：淡出 + 右移 18px + 高度收拢（v6，.3s）
                            .opacity(exiting.contains(it.id) ? 0 : 1)
                            .offset(x: exiting.contains(it.id) ? 18 : 0)
                            .frame(height: exiting.contains(it.id) ? 0 : nil)
                            .clipped()
                        }
                    }
                    .animation(.easeOut(duration: 0.3), value: exiting)
                }
                Text("回收站走全盘 API，与百度网盘官方回收站同一份数据。")
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.faint)
                    .padding(.top, 8)
            }
        }
        .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
        .animation(.easeOut(duration: 0.35), value: state.rItems.isEmpty)
        .onAppear {
            // 每次进入回收站页都重新拉取（不要只拉一次）。
            // gotoPage(.recycle) 已发过一次；onAppear 是直接改 state.page
            // 进来的兜底。busy 还是“正在加载回收站”说明 gotoPage 那次
            // 请求正在跑，不再重复发（旧版两边各发一次，同样的请求跑两遍）。
            if state.hasToken && state.busy != "正在加载回收站" {
                state.refreshRecycle()
            }
        }
    }

    /// 先播退场动画，0.3 秒后再发请求（列表回来后行才真正移除）
    private func exitThen(_ item: FileEntry, action: @escaping () -> Void) {
        guard !exiting.contains(item.id) else { return }
        exiting.insert(item.id)
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            exiting.remove(item.id)
            action()
        }
    }
}
