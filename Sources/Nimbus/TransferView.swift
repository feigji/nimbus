import SwiftUI

struct TransferView: View {
    @EnvironmentObject var state: AppState

    /// 待执行的单击（勾选）：文件夹行单击后等 0.25 秒再勾选，
    /// 其间来了双击就取消——避免双击进目录时先误勾选一次。
    @State private var pendingSingleTap: DispatchWorkItem?
    /// 最近一次双击的时间：单击的延迟任务执行前再核对一次，
    /// 防止手势触发顺序颠倒时（双击先跑、单击后跑）误把进目录变成勾选。
    @State private var lastDoubleTap = Date.distantPast

    private var busy: Bool { state.busy != nil }
    private var canBrowse: Bool { !busy && !state.tURL.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "转存", sub: "粘贴别人分享的链接，挑好文件，一键存进你的网盘")

                HStack(spacing: 12) {
                    HStack(spacing: 9) {
                        Image(systemName: "link")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        TextField("https://pan.baidu.com/s/…（粘贴分享链接）", text: $state.tURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(state.pal.inputBg))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(state.pal.inputStroke, lineWidth: 1))

                    TextField("提取码（如有）", text: $state.tPwd)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 12)
                        .frame(width: 170)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(state.pal.inputBg))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(state.pal.inputStroke, lineWidth: 1))

                    PrimaryButton(title: "浏览", enabled: canBrowse) {
                        state.tSourceDir = ""
                        state.send(.transferList(
                            url: state.tURL.trimmingCharacters(in: .whitespaces),
                            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                            sourceDir: ""), "正在读取分享内容")
                    }
                }

                // 存入位置
                HStack(spacing: 12) {
                    Text("存入位置")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.muted)
                    Text(state.tDest == BDPAN_ZONE ? "我的应用数据 / bdpan" : state.tDest)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(state.pal.text)
                    Spacer()
                    Text("转存后直接出现在所选文件夹")
                        .font(.system(size: 12.5))
                        .foregroundColor(state.pal.faint)
                    SmallButton(title: "更改") {
                        if state.hasToken {
                            state.picker.forMove = false
                            state.picker.forCopy = false
                            state.picker.navDirection = 1
                            // 从当前存入位置打开选择器（不要每次重置到 "/"）。
                            state.picker.cur = state.tDest
                            state.picker.loaded = false
                            state.picker.open = true
                            state.loadDir(.picker)
                        } else {
                            state.tResult = "更换存入位置需要全盘 API 授权（设置页）；未授权时只能存入 bdpan 区。"
                        }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(state.pal.inputBg))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                .padding(.top, 12)

                if !state.tSourceDir.isEmpty {
                    HStack(spacing: 10) {
                        SmallButton(title: "‹ 返回上级") {
                            let parent: String
                            if let idx = state.tSourceDir.lastIndex(of: "/"), idx != state.tSourceDir.startIndex {
                                parent = String(state.tSourceDir[..<idx])
                            } else {
                                parent = ""
                            }
                            state.tSourceDir = parent
                            state.send(.transferList(
                                url: state.tURL.trimmingCharacters(in: .whitespaces),
                                pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                                sourceDir: parent), "正在读取分享内容")
                        }
                        Text("当前目录：\(state.tSourceDir)")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                    }
                    .padding(.top, 12)
                }

                if !state.tItems.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(state.tItems.enumerated()), id: \.element.id) { idx, item in
                            // 整行单击 = 勾选（文件和文件夹都能勾），双击文件夹 = 进入下一层。
                            // 勾选框只是行的一部分（不再是单独的 Button），点它同样走整行手势；
                            // AnimatedCheckmark 的描边动画原样保留。
                            HStack(spacing: 13) {
                                AnimatedCheckmark(on: state.tSelected.contains(item.fsId),
                                                  accent: state.pal.accent)

                                if item.isDir {
                                    Text("\(item.name) ›")
                                        .font(.system(size: 14))
                                        .foregroundColor(state.pal.text)
                                    Text("文件夹")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(state.pal.faint)
                                } else {
                                    Text(item.name)
                                        .font(.system(size: 14))
                                        .foregroundColor(state.pal.text)
                                }
                                Spacer()
                                if !item.isDir {
                                    Text(fmtSize(item.size))
                                        .font(.system(size: 12.5))
                                        .foregroundColor(state.pal.faint)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(state.tSelected.contains(item.fsId)
                                          ? state.pal.accentSoft : Color.clear)
                            )
                            .onTapGesture { rowSingleTap(item) }
                            .onTapGesture(count: 2) { rowDoubleTap(item) }
                            .transition(.opacity.combined(with: .offset(y: 7)))
                            .animation(.easeOut(duration: 0.3).delay(Double(idx) * 0.025),
                                       value: state.tItems.count)
                        }
                    }
                    .cardStyle(state.pal, padding: 10)
                    .padding(.top, 12)
                }

                HStack(spacing: 12) {
                    PrimaryButton(title: "转存选中（\(state.tSelected.count)）",
                                  enabled: canBrowse && !state.tSelected.isEmpty) {
                        let fsids = Array(state.tSelected)
                        let names = state.tItems
                            .filter { state.tSelected.contains($0.fsId) }
                            .map { $0.name }
                        state.send(.transferGo(
                            url: state.tURL.trimmingCharacters(in: .whitespaces),
                            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                            fsids: fsids, names: names, dest: state.tDest), "正在转存")
                    }
                    GhostButton(title: "整包转存", enabled: canBrowse) {
                        let names: [String] = state.tSourceDir.isEmpty
                            ? state.tItems.map { $0.name }
                            : []
                        state.send(.transferGo(
                            url: state.tURL.trimmingCharacters(in: .whitespaces),
                            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                            fsids: nil, names: names, dest: state.tDest), "正在转存")
                    }
                    if !state.tItems.isEmpty {
                        SmallButton(title: "全选") {
                            for it in state.tItems { state.tSelected.insert(it.fsId) }
                        }
                        SmallButton(title: "清空勾选") {
                            state.tSelected.removeAll()
                        }
                    }
                    // 清空链接、提取码、列表与勾选，不清存入位置；
                    // 链接和列表都空时禁用（不隐藏，位置固定）。
                    SmallButton(title: "清空",
                                enabled: !state.tURL.trimmingCharacters(in: .whitespaces).isEmpty
                                    || !state.tItems.isEmpty) {
                        state.clearTransferInput()
                    }
                }
                .padding(.top, 16)

                if !state.tResult.isEmpty {
                    Text(state.tResult)
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.green)
                        .padding(.top, 10)
                }
            }
            // 各页整体往上提：内容区顶部内边距 22→10（左右 24、下边 24 不变）。
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
        }
        // 列表换了（浏览新链接 / 进子目录 / 回上级），待执行的延迟点选
        // 一律取消：不让旧列表的单击在新列表里勾选（见 toggleSelection）。
        // ShareItem 不是 Equatable，用 id 列表作 onChange 的比较值。
        .onChange(of: state.tItems.map { $0.id }) { _ in
            pendingSingleTap?.cancel()
            pendingSingleTap = nil
        }
    }

    /// 切换一行的勾选
    /// 只认当前列表里的 fsId：文件夹行的单击是延迟 0.25 秒执行的，
    /// 其间若已双击进子目录、列表换了，旧的延迟任务不能再往新列表的
    /// tSelected 里插旧 fsId——否则计数（转存选中 (N)）比画面上打勾
    /// 的行多（截图里只勾 1 个却显示 3 的根因之一）。
    private func toggleSelection(_ item: ShareItem) {
        guard state.tItems.contains(where: { $0.fsId == item.fsId }) else { return }
        if state.tSelected.contains(item.fsId) {
            state.tSelected.remove(item.fsId)
        } else {
            state.tSelected.insert(item.fsId)
        }
    }

    /// 行单击 = 勾选。文件夹延迟 0.25 秒执行，给双击留出取消窗口；
    /// 文件没有双击动作，直接勾选，不引入可感知的延迟。
    /// 延迟任务执行前再核对两点（见 toggleSelection 注释）：双击是否
    /// 刚发生过；该行是否还在当前列表里。都满足才勾选。
    private func rowSingleTap(_ item: ShareItem) {
        if item.isDir {
            pendingSingleTap?.cancel()
            let work = DispatchWorkItem {
                if Date().timeIntervalSince(self.lastDoubleTap) > 0.3,
                   self.state.tItems.contains(where: { $0.fsId == item.fsId }) {
                    self.toggleSelection(item)
                }
            }
            pendingSingleTap = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
        } else {
            toggleSelection(item)
        }
    }

    /// 行双击 = 文件夹进入下一层（同时取消待执行的单击勾选）。
    private func rowDoubleTap(_ item: ShareItem) {
        guard item.isDir else { return }
        pendingSingleTap?.cancel()
        pendingSingleTap = nil
        lastDoubleTap = Date()
        guard !busy else { return }
        state.tSourceDir = item.path
        state.send(.transferList(
            url: state.tURL.trimmingCharacters(in: .whitespaces),
            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
            sourceDir: item.path), "正在读取分享内容")
    }
}

/// 勾选框：勾号用 trim 描边画出（v7：stroke-dashoffset 23→0，.2s，延迟 .03s）
/// + scale .55→1（.18s）
struct AnimatedCheckmark: View {
    var on: Bool
    var accent: Color
    @State private var progress: CGFloat = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(on ? accent : Color.clear)
                .frame(width: 20, height: 20)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(on ? accent : Color.white.opacity(0.3), lineWidth: 1.5))
            CheckmarkShape()
                .trim(from: 0, to: progress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.6, lineCap: .round,
                                                        lineJoin: .round))
                .frame(width: 12, height: 12)
                .scaleEffect(on ? 1 : 0.55)
        }
        .onAppear { progress = on ? 1 : 0 }
        .onChange(of: on) { v in
            withAnimation(.easeOut(duration: 0.2).delay(0.03)) {
                progress = v ? 1 : 0
            }
        }
        .animation(.easeOut(duration: 0.18), value: on)
    }
}

struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.18,
                           y: rect.minY + rect.height * 0.54))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44,
                              y: rect.minY + rect.height * 0.78))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.84,
                              y: rect.minY + rect.height * 0.22))
        return p
    }
}
