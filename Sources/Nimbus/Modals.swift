import SwiftUI
import AppKit

/// 弹窗层：遮罩淡入 + 窗体轻微上浮，0.2 秒缓动（照设计稿与 Rust 版动画手感）
struct ModalsOverlay: View {
    @EnvironmentObject var state: AppState

    private var anyOpen: Bool {
        state.shareModal.open || state.picker.open || state.contentModal.open
            || state.newFolderOpen || state.detailModal.open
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
            }
        }
        .animation(.easeOut(duration: 0.2), value: state.shareModal.open)
        .animation(.easeOut(duration: 0.2), value: state.picker.open)
        .animation(.easeOut(duration: 0.2), value: state.contentModal.open)
        .animation(.easeOut(duration: 0.2), value: state.newFolderOpen)
        .animation(.easeOut(duration: 0.2), value: state.detailModal.open)
    }

    private func closeTop() {
        if state.detailModal.open {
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
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(state.pal.modal))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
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
            if state.shareModal.customPwd {
                Text("bdpan 引擎的提取码由百度自动生成，暂不支持自定义，将按自动生成处理。")
                    .font(.system(size: 12))
                    .foregroundColor(state.pal.faint)
                    .padding(.top, 8)
            }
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
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(state.pal.accentSoft))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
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

    var body: some View {
        ModalCard(width: 440) {
            ModalHeader(title: state.picker.forMove
                        ? (state.picker.forCopy ? "复制到…" : "移动到…")
                        : "选择存入位置") {
                state.picker.open = false
            }
            HStack(spacing: 6) {
                Text("当前：")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                Text(state.picker.cur)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .lineLimit(1)
            }
            .padding(.top, 10)
            HStack(spacing: 8) {
                SmallButton(title: "上级") {
                    if state.picker.cur != "/" {
                        state.picker.navDirection = -1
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
                        Text("（没有子文件夹）")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.faint)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8)
                    }
                    ForEach(state.picker.dirs) { d in
                        Button {
                            state.picker.navDirection = 1
                            state.picker.cur = d.path
                            state.picker.loaded = false
                            state.loadDir(.picker)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 17))
                                    .foregroundColor(state.pal.folder)
                                Text(d.name)
                                    .font(.system(size: 14))
                                    .foregroundColor(state.pal.text)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 40)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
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
                              : "就存这里") {
                    confirm()
                }
                GhostButton(title: "取消") {
                    state.picker.open = false
                }
            }
            .padding(.top, 14)
        }
    }

    private func confirm() {
        let dest = state.picker.cur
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
            state.tDest = dest
            state.tResult = "存入位置已更新。"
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
// 新建文件夹弹窗（空白处右键菜单入口；v7 input-modal）
// ---------------------------------------------------------------------------

struct NewFolderModalView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ModalCard(width: 360) {
            ModalHeader(title: "新建文件夹") {
                state.newFolderOpen = false
            }
            Text("在「\(state.fCur)」下创建")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
                .padding(.top, 14)
            TextField("文件夹名称", text: $state.newFolderName)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 10).fill(state.pal.inputBg))
                .overlay(RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                .padding(.top, 10)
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
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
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
