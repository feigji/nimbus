import SwiftUI
import AppKit

/// 弹窗层：遮罩淡入 + 窗体轻微上浮，0.2 秒缓动（照设计稿与 Rust 版动画手感）
struct ModalsOverlay: View {
    @EnvironmentObject var state: AppState

    private var anyOpen: Bool {
        state.shareModal.open || state.picker.open || state.contentModal.open
            || state.newFolderOpen || state.detailModal.open || state.noticeOpen
    }

    var body: some View {
        ZStack {
            if anyOpen {
                Color(red: 5 / 255, green: 4 / 255, blue: 10 / 255)
                    .opacity(0.55)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { closeTop() }

                if state.shareModal.open {
                    ShareModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
                if state.picker.open {
                    PickerModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
                if state.contentModal.open {
                    ContentModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
                if state.newFolderOpen {
                    NewFolderModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
                if state.detailModal.open {
                    DetailModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
                if state.noticeOpen {
                    NoticeModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: state.shareModal.open)
        .animation(.easeOut(duration: 0.2), value: state.picker.open)
        .animation(.easeOut(duration: 0.2), value: state.contentModal.open)
        .animation(.easeOut(duration: 0.2), value: state.newFolderOpen)
        .animation(.easeOut(duration: 0.2), value: state.detailModal.open)
        .animation(.easeOut(duration: 0.2), value: state.noticeOpen)
    }

    private func closeTop() {
        if state.noticeOpen {
            state.noticeOpen = false
        } else if state.detailModal.open {
            state.detailModal.open = false
        } else if state.newFolderOpen {
            state.newFolderOpen = false
        } else if state.contentModal.open {
            state.contentModal.open = false
        } else if state.picker.open {
            state.picker.open = false
        } else if state.shareModal.open {
            state.shareModal.open = false
        }
    }
}

private struct ModalCard<Content: View>: View {
    @EnvironmentObject var state: AppState
    let width: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(22)
        .frame(width: width)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(state.pal.modal))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(state.pal.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 18)
    }
}

private struct ModalHeader: View {
    @EnvironmentObject var state: AppState
    let title: String
    var subtitle: String = ""
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 9) {
            Text(title)
                .font(.system(size: 16.5, weight: .bold))
                .foregroundColor(state.pal.text)
            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                    .lineLimit(1)
            }
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(state.pal.muted)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

// ---------------------------------------------------------------------------
// 分享弹窗（点生成才请求接口）
// ---------------------------------------------------------------------------

struct ShareModalView: View {
    @EnvironmentObject var state: AppState

    private var periodSel: Binding<Int> {
        let opts: [Int64] = [7, 30, 0]
        return Binding(
            get: { opts.firstIndex(of: state.shareModal.period) ?? 0 },
            set: { state.shareModal.period = opts[$0] }
        )
    }

    private var pwdSel: Binding<Int> {
        Binding(
            get: { state.shareModal.customPwd ? 1 : 0 },
            set: { state.shareModal.customPwd = ($0 == 1) }
        )
    }

    var body: some View {
        ModalCard(width: 400) {
            ModalHeader(title: "分享", subtitle: state.shareModal.name) {
                state.shareModal.open = false
            }
            Text("有效期")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
                .padding(.top, 16)
            SegControl(labels: ["7 天", "30 天", "永久"], selection: periodSel)
                .padding(.top, 6)
            Text("提取码")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
                .padding(.top, 14)
            SegControl(labels: ["自动生成", "自定义"], selection: pwdSel)
                .padding(.top, 6)
            PrimaryButton(title: "生成分享链接", enabled: state.busy == nil) {
                state.shareModal.result = nil
                state.shareModal.msg = ""
                state.send(.share(fullPath: state.shareModal.path,
                                  period: state.shareModal.period), "正在生成分享")
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 18)

            if state.busy != nil && state.shareModal.result == nil {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在生成…")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 10)
            }

            if let res = state.shareModal.result {
                VStack(alignment: .leading, spacing: 8) {
                    Text(res.link)
                        .font(.system(size: 12.5))
                        .foregroundColor(Palette.rgba(141, 188, 255))
                        .textSelection(.enabled)
                    HStack {
                        if !res.pwd.isEmpty {
                            Text("提取码 \(res.pwd)")
                                .font(.system(size: 13))
                                .foregroundColor(state.pal.muted)
                        }
                        Spacer()
                        SmallButton(title: "复制链接") {
                            let text = res.pwd.isEmpty ? res.link : "\(res.link) 提取码：\(res.pwd)"
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                        }
                    }
                    // 分享结果展开：内容第二行比第一行晚 0.08 秒入场
                    .animation(.easeOut(duration: 0.24).delay(0.08),
                               value: state.shareModal.result != nil)
                }
                .padding(13)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(state.pal.accentSoft))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Palette.rgba(47, 123, 255, 64), lineWidth: 1))
                .padding(.top, 14)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .animation(.easeOut(duration: 0.28), value: state.shareModal.result != nil)
            }

            if !state.shareModal.msg.isEmpty {
                Text(state.shareModal.msg)
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.danger)
                    .padding(.top, 10)
            }

            Text("点生成时才请求接口：全盘文件会先复制一份到 bdpan 区中转再分享，原文件位置不变。")
                .font(.system(size: 12))
                .foregroundColor(state.pal.faint)
                .padding(.top, 12)
        }
    }
}

// ---------------------------------------------------------------------------
// 文件夹选择弹窗（移动 / 转存目的地）
// ---------------------------------------------------------------------------

struct PickerModalView: View {
    @EnvironmentObject var state: AppState

    /// 本次打开选中的目标文件夹（照设计稿 pSel；Models.swift 不在改动清单内，
    /// 故存在弹窗内部 @State，不动 PickerState 结构）。
    /// 打开时由调用方设好的 picker.cur 初始化：转存“更改”时是当前 tDest，
    /// 移动/复制时是 "/"。未显式选中过时确认用所在位置（见 confirm）。
    @State private var selectedPath: String?
    /// 待执行的单击（选中）：文件夹单击后等 0.25 秒再选中，
    /// 其间来了双击就取消——避免双击进入时先闪一下选中态。
    @State private var pendingSelect: DispatchWorkItem?
    /// 最近一次双击的时间（与转存行同理，防手势触发顺序颠倒导致误选中）。
    @State private var lastPickerDoubleTap = Date.distantPast

    var body: some View {
        ModalCard(width: 440) {
            ModalHeader(title: state.picker.forMove
                        ? (state.picker.forCopy ? "复制到…" : "移动到…")
                        : "选择存入位置") {
                state.picker.open = false
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("所在位置：")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                    Text(state.picker.cur)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(state.pal.text)
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    Text("已选中：")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                    Text(selectedPath ?? state.picker.cur)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(state.pal.accent)
                        .lineLimit(1)
                }
                Text("单击 = 选中 · 双击 = 进入该文件夹")
                    .font(.system(size: 12))
                    .foregroundColor(state.pal.faint)
            }
            .padding(.top, 10)
            HStack(spacing: 8) {
                SmallButton(title: "上级", enabled: state.picker.cur != "/") {
                    if state.picker.cur != "/" {
                        state.picker.navDirection = -1
                        // parentPath 已验证："/apps/bdpan"→"/apps"、"/apps"→"/"、"/"→"/"，
                        // 从 bdpan 区回上级不会进死胡同。
                        state.picker.cur = parentPath(state.picker.cur)
                        state.picker.loaded = false
                        state.loadDir(.picker)
                    }
                }
                SmallButton(title: "根目录") {
                    state.picker.navDirection = -1
                    state.picker.cur = "/"
                    state.picker.loaded = false
                    state.loadDir(.picker)
                }
                SmallButton(title: "bdpan 区") {
                    state.picker.navDirection = -1
                    state.picker.cur = BDPAN_ZONE
                    state.picker.loaded = false
                    state.loadDir(.picker)
                }
            }
            .padding(.top, 8)

            if !state.picker.loaded {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载目录…")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 14)
            }
            ScrollView {
                VStack(spacing: 0) {
                    if state.picker.loaded && state.picker.dirs.isEmpty {
                        Text("（空文件夹，可以直接存到这里）")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.faint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    }
                    ForEach(state.picker.dirs) { d in
                        // 单击 = 选中（高亮 .sel 样式，所在位置不变），
                        // 双击 = 进入下一层（同时把该文件夹记为已选中，照设计稿）。
                        let sel = (selectedPath ?? state.picker.cur) == d.path
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 17))
                                .foregroundColor(state.pal.folder)
                            Text(d.name)
                                .font(.system(size: 14))
                                .foregroundColor(state.pal.text)
                            Spacer()
                            Text("›")
                                .font(.system(size: 13))
                                .foregroundColor(state.pal.faint)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 40)
                        .contentShape(Rectangle())
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(sel ? Palette.rgba(47, 123, 255, 41) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(sel ? Palette.rgba(47, 123, 255, 166) : Color.clear,
                                              lineWidth: 1.5)
                        )
                        .onTapGesture {
                            pendingSelect?.cancel()
                            let work = DispatchWorkItem {
                                if Date().timeIntervalSince(self.lastPickerDoubleTap) > 0.3 {
                                    self.selectedPath = d.path
                                }
                            }
                            pendingSelect = work
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
                        }
                        .onTapGesture(count: 2) {
                            pendingSelect?.cancel()
                            pendingSelect = nil
                            lastPickerDoubleTap = Date()
                            selectedPath = d.path
                            state.picker.navDirection = 1
                            state.picker.cur = d.path
                            state.picker.loaded = false
                            state.loadDir(.picker)
                        }
                    }
                }
                // 切目录方向滑动：进下一层从右入、回上一级从左入（v7 pickInF/pickInB，.24s）
                .id(state.picker.cur)
                .transition(.asymmetric(
                    insertion: .move(edge: state.picker.navDirection >= 0 ? .trailing : .leading)
                        .combined(with: .opacity),
                    removal: .move(edge: state.picker.navDirection >= 0 ? .leading : .trailing)
                        .combined(with: .opacity)))
                .animation(.easeOut(duration: 0.24), value: state.picker.cur)
            }
            .frame(maxHeight: 260)
            .padding(.top, 6)

            if !state.picker.msg.isEmpty {
                Text(state.picker.msg)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.danger)
                    .padding(.top, 6)
            }

            HStack(spacing: 12) {
                PrimaryButton(title: state.picker.forMove
                              ? (state.picker.forCopy ? "复制到这里" : "移动到这里")
                              : "存到这里") {
                    confirm()
                }
                GhostButton(title: "取消") {
                    state.picker.open = false
                }
            }
            .padding(.top, 14)
        }
        .onAppear {
            // 弹窗每次打开都是新实例（@State 随之重置），用调用方设好的 cur 初始化已选中。
            if selectedPath == nil {
                selectedPath = state.picker.cur
            }
        }
    }

    private func confirm() {
        // 已选中优先，未显式选中过则用所在位置（照设计稿 target = pSel || pBrowse）。
        let dest = selectedPath ?? state.picker.cur
        state.picker.open = false
        if state.picker.forCopy {
            let paths = state.selectedEntries().map { $0.path }
            if !paths.isEmpty {
                state.send(.xCopy(paths: paths, dest: dest), "正在复制")
            }
        } else if state.picker.forMove {
            let paths = state.selectedEntries()
                .map { $0.path }
                .filter { dest != parentPath($0) }
            if paths.count == 1 {
                state.send(.xMove(path: paths[0], dest: dest), "正在移动")
            } else if paths.count > 1 {
                state.send(.xMoveMulti(paths: paths, dest: dest), "正在移动")
            }
        } else {
            // 改位置成功后不显示任何常驻提示（设计稿注释）。
            state.tDest = dest
        }
    }
}

// ---------------------------------------------------------------------------
// 正文弹窗
// ---------------------------------------------------------------------------

struct ContentModalView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ModalCard(width: 560) {
            ModalHeader(title: "正文 · \(state.contentModal.title)") {
                state.contentModal.open = false
            }
            if let text = state.contentModal.text {
                ScrollView {
                    Text(text)
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 380)
                .padding(.top, 12)
                // 详情内容入场：比弹窗本体晚 0.06 秒，.22 秒淡入 + 上移 4px
                .transition(.opacity.combined(with: .offset(y: 4)))
                .animation(.easeOut(duration: 0.22).delay(0.06),
                           value: state.contentModal.text != nil)
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取正文…")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 14)
            }
        }
    }
}

// ---------------------------------------------------------------------------
// 安全须知弹窗（登录页底部小字“安全须知”点开看全文，不阻断登录流程）
// ---------------------------------------------------------------------------

struct NoticeModalView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ModalCard(width: 480) {
            ModalHeader(title: "安全须知") {
                state.noticeOpen = false
            }
            Text(NOTICE_SUMMARY)
                .font(.system(size: 14))
                .foregroundColor(state.pal.text)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
            HStack {
                Spacer()
                PrimaryButton(title: "知道了") {
                    state.noticeOpen = false
                }
            }
            .padding(.top, 16)
        }
    }
}

// ---------------------------------------------------------------------------
// 新建文件夹弹窗（空白处右键菜单入口；v7 input-modal）
// ---------------------------------------------------------------------------

struct NewFolderModalView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ModalCard(width: 360) {
            ModalHeader(title: "新建文件夹") {
                state.newFolderOpen = false
            }
            TextField("文件夹名称", text: $state.newFolderName)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                .padding(.top, 14)
            HStack(spacing: 10) {
                GhostButton(title: "取消") {
                    state.newFolderOpen = false
                }
                .frame(maxWidth: .infinity)
                PrimaryButton(title: "创建",
                              enabled: !state.newFolderName.trimmingCharacters(in: .whitespaces).isEmpty) {
                    state.confirmNewFolder()
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.top, 18)
        }
    }
}

// ---------------------------------------------------------------------------
// 详情弹窗（v7 detail-modal：单选详情 / 多选汇总；内容延迟入场）
// ---------------------------------------------------------------------------

struct DetailModalView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ModalCard(width: 400) {
            ModalHeader(title: "详情") {
                state.detailModal.open = false
            }
            detailBody
                .transition(.opacity.combined(with: .offset(y: 4)))
                .animation(.easeOut(duration: 0.22).delay(0.06),
                           value: state.detailModal.open)
        }
    }

    @ViewBuilder
    private var detailBody: some View {
        let entries = state.selectedEntries()
        if entries.count == 1, let it = entries.first {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Palette.rgba(90, 140, 220, 71), Palette.rgba(40, 60, 110, 56)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 100)
                    FileGlyph(entry: it, size: 46)
                }
                .padding(.top, 14)
                Text(it.name)
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .padding(.top, 12)
                Text(kindLabel(name: it.name, category: it.category, isDir: it.isDir))
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 3)
                VStack(spacing: 0) {
                    KVRow(key: "类型", value: kindLabel(name: it.name, category: it.category, isDir: it.isDir))
                    KVRow(key: "大小", value: it.isDir ? "—" : fmtSize(it.size))
                    KVRow(key: "修改时间", value: fmtTime(it.mtime))
                    KVRow(key: "创建时间", value: fmtTime(it.ctime))
                    KVRow(key: "路径", value: it.path)
                    KVRow(key: "数据来源", value: state.hasToken ? "全盘 API" : "bdpan 区")
                }
                .padding(.top, 6)
            }
        } else if entries.count > 1 {
            let dirs = entries.filter { $0.isDir }.count
            let files = entries.count - dirs
            let total = entries.filter { !$0.isDir }.reduce(0) { $0 + $1.size }
            VStack(alignment: .leading, spacing: 0) {
                Text("已选 \(entries.count) 项")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .padding(.top, 14)
                Text("多选汇总")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 3)
                VStack(spacing: 0) {
                    KVRow(key: "文件夹", value: "\(dirs) 个")
                    KVRow(key: "文件", value: "\(files) 个")
                    KVRow(key: "文件总大小", value: files > 0 ? fmtSize(total) : "—")
                    KVRow(key: "所在路径", value: state.fCur)
                    KVRow(key: "数据来源", value: state.hasToken ? "全盘 API" : "bdpan 区")
                }
                .padding(.top, 6)
            }
        } else {
            Text("没有选中任何文件。")
                .font(.system(size: 14))
                .foregroundColor(state.pal.muted)
                .padding(.top, 14)
        }
    }
}
