import SwiftUI
import AppKit

/// 弹窗层：只有弹窗卡片本身，0.2 秒淡入 + 窗体轻微上浮（照设计稿与 Rust 版动画手感）
/// v0.5.15：点空白处关弹窗回来了——主窗口加弹窗总共就两个窗口，点弹窗
/// 外面的空白处就关掉最上面那个（× 也还能关）。接住点按的是一层完全看不
/// 见的点按层：不压暗、不模糊、不留任何可见的东西，只接点按。
/// v0.5.12 的教训：当时 Color.clear 遮罩的 onTapGesture 总被文件列表自己
/// 的空白点按（clearSelection）抢走，点了没反应。所以这版两处一起改：
/// （1）这层用黑 0.001（肉眼与全清无异，但它是真实画出来的颜色，命中
/// 测试一定能接住点按，不像 Color.clear 那样可能被当作“没有内容”跳过）；
/// （2）FilesView 两处空白点按在弹窗打开时直接让路（见 AppState.anyModalOpen）。
/// v0.5.13 拿掉的是可见的遮罩层，这层只接点按、什么也不显示，不算铺回来。
struct ModalsOverlay: View {
    @EnvironmentObject var state: AppState

    private var anyOpen: Bool {
        state.shareModal.open || state.picker.open || state.contentModal.open
            || state.newFolderOpen || state.detailModal.open || state.noticeOpen
            || state.renameBuf != nil || state.deleteArmed || state.presetEditor.open
    }

    var body: some View {
        ZStack {
            if anyOpen {
                // 点按层（v0.5.15）：盖满整个窗口，只接弹窗外的点按、关最上面
                // 一个弹窗；黑 0.001，视觉上就是一层清，不压暗、不模糊，
                // 不留雾。必须画在 8 个弹窗卡片下面，卡片上的点按不受影响。
                Color.black.opacity(0.001)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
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
                if state.presetEditor.open {
                    PresetEditorModalView()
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
                if state.renameBuf != nil {
                    RenameModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
                if state.deleteArmed {
                    DeleteModalView()
                        .transition(.opacity.combined(with: .offset(y: -14)))
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: state.shareModal.open)
        .animation(.easeOut(duration: 0.2), value: state.picker.open)
        .animation(.easeOut(duration: 0.2), value: state.presetEditor.open)
        .animation(.easeOut(duration: 0.2), value: state.contentModal.open)
        .animation(.easeOut(duration: 0.2), value: state.newFolderOpen)
        .animation(.easeOut(duration: 0.2), value: state.detailModal.open)
        .animation(.easeOut(duration: 0.2), value: state.noticeOpen)
        .animation(.easeOut(duration: 0.2), value: state.renameBuf != nil)
        .animation(.easeOut(duration: 0.2), value: state.deleteArmed)
    }

    /// 关最上面一个弹窗（v0.5.15 从 v0.5.12 恢复：点空白处关弹窗走这里）。
    /// 顺序与各弹窗 × 的关闭动作一致，一次只关一个。
    private func closeTop() {
        if state.renameBuf != nil {
            state.renameBuf = nil
        } else if state.deleteArmed {
            state.deleteArmed = false
        } else if state.noticeOpen {
            state.noticeOpen = false
        } else if state.detailModal.open {
            state.detailModal.open = false
        } else if state.newFolderOpen {
            state.newFolderOpen = false
        } else if state.contentModal.open {
            state.contentModal.open = false
        } else if state.picker.open {
            state.picker.open = false
        } else if state.presetEditor.open {
            // 选路径弹窗叠在编辑框上面时先关选路径的，再关编辑框
            //（closeTop 一次只关一个，顺序与打开的层叠一致）。
            state.presetEditor.open = false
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
        let inner = VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .padding(22)
        .frame(width: width)
        if #available(macOS 26, *) {
            // v0.5.16：弹窗透明度整个拿掉——苹果的玻璃没有不透明度参数，
            // v0.5.12 的两层玻璃交叉淡变本是绕路，结果两层没尺寸的玻璃胀满
            // 整窗、弹窗一开整窗上雾，点空白处也关不掉。现在回到 5.9/5.11
            // 的做法：一层原生玻璃直接画在 inner（卡片内容）上，透明主题
            // 用 .clear、浅色/深色用 .regular，玻璃只在卡片里、只有主窗口
            // 加弹窗两个窗口；圆角 22、阴影不变。
            // .glassEffect 是 macOS 26 才有的 API，部署目标 macOS 13，
            // 必须用 #available 守门；低于 macOS 26 回退到 v0.5.8 手调玻璃。
            inner
                .glassEffect(state.theme == .transparent ? Glass.clear : Glass.regular,
                             in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.10), radius: 12, y: 6)
        } else {
            // macOS 26 以下的回退（v0.5.8 手调玻璃）——白底 12% 平铺 +
            // 顶部亮面，自身模糊 20px（thinMaterial，约 22px）、饱和 100%
            // 只作用在模糊层上；1px 半透明亮边（上边最亮、往下渐暗）+
            // 顶部亮线，阴影很轻。macOS 26 上永远走上面的原生玻璃。
            inner
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                        LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.0)],
                                       startPoint: .top, endPoint: .center)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                )
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(.thinMaterial)
                        .saturation(1.0)
                )
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.85), Color.white.opacity(0.45), Color.white.opacity(0.30)],
                            startPoint: .top, endPoint: .bottom),
                        lineWidth: 1))
                .shadow(color: .black.opacity(0.10), radius: 12, y: 6)
        }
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
                    // 错误文案在 Engine 侧已截成一行；这里再限 3 行兜底，
                    // 防止未来某路长错误把弹窗撑爆（不再出现帮助文本 dump）。
                    .lineLimit(3)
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
// 改名小弹窗：居中 modal（标题“修改文件名”+ 输入框 + 取消/确定），
// 不再用底部浮层（用户要求）。确定后走原来的 xRename 逻辑；删除确认
// 也已改成居中弹窗（DeleteModalView，下方），不再用底部浮层。
// 输入框打开时默认选中主名部分（不含扩展名）。
// ---------------------------------------------------------------------------

struct RenameModalView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ModalCard(width: 380) {
            ModalHeader(title: "修改文件名", subtitle: state.selectedEntry()?.name ?? "") {
                state.renameBuf = nil
            }
            RenameTextField(
                text: Binding(
                    get: { state.renameBuf ?? "" },
                    set: { state.renameBuf = $0 }
                ),
                onCommit: { confirm() },
                onCancel: { state.renameBuf = nil }
            )
            .frame(height: 22)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(state.pal.inputStroke, lineWidth: 1))
            .padding(.top, 16)
            HStack(spacing: 12) {
                PrimaryButton(title: "确定") { confirm() }
                GhostButton(title: "取消") { state.renameBuf = nil }
            }
            .padding(.top, 16)
        }
    }

    private func confirm() {
        guard let entry = state.selectedEntry() else {
            state.renameBuf = nil
            return
        }
        let newName = (state.renameBuf ?? "").trimmingCharacters(in: .whitespaces)
        if !newName.isEmpty && newName != entry.name {
            if state.hasToken {
                state.send(.xRename(path: entry.path, newName: newName), "正在修改")
            } else {
                state.fMsg = "修改需要全盘 API 授权（设置页）。"
                state.renameBuf = nil
            }
        } else {
            state.renameBuf = nil
        }
    }
}

// ---------------------------------------------------------------------------
// 删除确认弹窗：居中 modal，和重命名弹窗同一套 ModalCard 样式（2026-11-29：
// 原来是 FilesView 底部的 DeleteConfirmPanel 横条浮层，改成居中弹窗，
// 旧浮层已删）。标题单选“删除文件”/多选“删除 N 个项目”，正文显示文件名
//（多选列前 3 个名字，超出显示“等 N 个项目”）；确认走原有删除链路
//（xDelete / bdRm，逻辑原样搬过来，不改），Esc/取消关闭。
// ---------------------------------------------------------------------------

struct DeleteModalView: View {
    @EnvironmentObject var state: AppState

    /// 当前选中的待删项（以列表里真实可见的选中为准）。
    private var entries: [FileEntry] { state.selectedEntries() }

    var body: some View {
        ModalCard(width: 380) {
            ModalHeader(
                title: entries.count > 1 ? "删除 \(entries.count) 个项目" : "删除文件"
            ) {
                state.deleteArmed = false
            }
            deleteBody
                .padding(.top, 14)
            HStack(spacing: 12) {
                DangerButton(title: "删除", enabled: state.busy == nil && !entries.isEmpty) {
                    confirm()
                }
                GhostButton(title: "取消") { state.deleteArmed = false }
                    // Esc 触发取消（macOS 13 可用；再加下面的 onExitCommand 兜底）。
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 16)
        }
        // Esc 关闭兜底（macOS 13 可用）。
        .onExitCommand { state.deleteArmed = false }
    }

    /// 正文：单选显示文件名；多选列前 3 个名字，超出显示“等 N 个项目”。
    @ViewBuilder
    private var deleteBody: some View {
        if entries.count == 1, let name = entries.first?.name {
            Text("确认删除「\(name)」？")
                .font(.system(size: 14))
                .foregroundColor(state.pal.text)
        } else if entries.count > 1 {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(entries.prefix(3)), id: \.id) { e in
                    Text("「\(e.name)」")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.text)
                        .lineLimit(1)
                }
                if entries.count > 3 {
                    Text("等 \(entries.count) 个项目")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("没有选中任何文件。")
                .font(.system(size: 14))
                .foregroundColor(state.pal.muted)
        }
    }

    /// 确认删除：原 DeleteConfirmPanel 的链路原样搬过来，不改删除逻辑本身。
    private func confirm() {
        let paths = entries.map { $0.path }
        guard !paths.isEmpty else {
            state.deleteArmed = false
            return
        }
        if state.hasToken {
            state.send(.xDelete(paths: paths), "正在删除")
        } else {
            let rels = paths.compactMap { $0.dropPrefix("/apps/bdpan/") }
            if !rels.isEmpty {
                state.send(.bdRm(relPaths: rels), "正在删除")
            }
        }
        state.deleteArmed = false
    }
}

/// 改名输入框：NSTextField 封装。SwiftUI TextField 在 macOS 13 上没有
/// 选区 API，默认选中主名（不含扩展名）只能用 AppKit 这一层做：
/// 打开后聚焦并把选区设到主名长度，方便直接改名；回车确定、Esc 取消。
private struct RenameTextField: NSViewRepresentable {
    @Binding var text: String
    var onCommit: () -> Void
    var onCancel: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let tf = NSTextField()
        tf.delegate = context.coordinator
        tf.isBordered = false
        tf.backgroundColor = .clear
        tf.font = .systemFont(ofSize: 14)
        tf.focusRingType = .none
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        if nsView.stringValue != text { nsView.stringValue = text }
        // 只在第一次出现时选一次主名（didSelect 守门，避免每次刷新重选）。
        if !context.coordinator.didSelect {
            context.coordinator.didSelect = true
            DispatchQueue.main.async {
                nsView.window?.makeFirstResponder(nsView)
                let name = nsView.stringValue as NSString
                let extLen = (nsView.stringValue as NSString).pathExtension.count
                let stemLen = extLen > 0 ? name.length - extLen - 1 : name.length
                nsView.currentEditor()?.selectedRange = NSRange(location: 0, length: max(stemLen, 0))
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onCommit: onCommit, onCancel: onCancel)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var onCommit: () -> Void
        var onCancel: () -> Void
        var didSelect = false

        init(text: Binding<String>, onCommit: @escaping () -> Void, onCancel: @escaping () -> Void) {
            self.text = text
            self.onCommit = onCommit
            self.onCancel = onCancel
        }

        func controlTextDidChange(_ obj: Notification) {
            if let tf = obj.object as? NSTextField { text.wrappedValue = tf.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onCommit()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                onCancel()
                return true
            }
            return false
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
    /// 最近一次点按的时间与路径：单击/双击不用两个手势区分——SwiftUI 的
    /// onTapGesture(count: 1) + onTapGesture(count: 2) 并存时，单击要等
    /// 约 0.25 秒看后面有没有第二下来排除双击，高亮总慢半拍，看着就卡。
    /// 改成一个手势 + 时间戳：第一次点立即高亮，0.3 秒内再点同一项才算
    /// 双击进入；双击进入本来就要把该文件夹记为已选中，闪一下无妨。
    @State private var lastPickerTapPath = ""
    @State private var lastPickerTapTime = Date.distantPast

    /// 面包屑：当前目录写成“根目录 > apps > CloudDrive”，根目录显示为“根目录”。
    private var breadcrumb: String {
        let parts = state.picker.cur.split(separator: "/").map(String.init)
        return (["根目录"] + parts).joined(separator: " > ")
    }

    var body: some View {
        ModalCard(width: 440) {
            ModalHeader(title: state.picker.forPreset ? "选择文件夹"
                        : (state.picker.forMove
                        ? (state.picker.forCopy ? "复制" : "移动")
                        : "选择存入位置")) {
                state.picker.open = false
            }
            // 标题下一行小字只写当前目录面包屑，不写“所在位置/已选中”等多余行。
            Text(breadcrumb)
                .font(.system(size: 12.5))
                .foregroundColor(state.pal.muted)
                .lineLimit(1)
                .padding(.top, 10)
            // 只有一个“上级”按钮（根目录/bdpan 区快捷按钮已去掉）。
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
                                .font(.system(size: 14))
                                .foregroundColor(state.pal.folder)
                            Text(d.name)
                                .font(.system(size: 12.5))
                                .foregroundColor(state.pal.text)
                            Spacer()
                            Text("›")
                                .font(.system(size: 12))
                                .foregroundColor(state.pal.faint)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 34)
                        .contentShape(Rectangle())
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(sel ? Palette.selFill : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(sel ? Palette.selStroke : Color.clear,
                                              lineWidth: 1)
                        )
                        // 选中态平滑过渡：淡蓝填充/描边随 sel 渐变（0.2s easeOut），
                        // 不再瞬切；只跟 sel 走，与外层按 picker.cur 的 0.24s
                        // 切目录滑动过渡互不干扰（FilesView 同款做法）。
                        .animation(.easeOut(duration: 0.2), value: sel)
                        .onTapGesture {
                            let now = Date()
                            if d.path == lastPickerTapPath,
                               now.timeIntervalSince(lastPickerTapTime) < 0.3 {
                                // 双击：进入下一层（同时记为已选中）。
                                lastPickerTapPath = ""
                                lastPickerTapTime = .distantPast
                                selectedPath = d.path
                                state.picker.navDirection = 1
                                state.picker.cur = d.path
                                state.picker.loaded = false
                                state.loadDir(.picker)
                            } else {
                                // 单击：立即高亮，不等任何判定。
                                lastPickerTapPath = d.path
                                lastPickerTapTime = now
                                withAnimation(.easeOut(duration: 0.15)) {
                                    self.selectedPath = d.path
                                }
                            }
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
                PrimaryButton(title: state.picker.forPreset ? "选这个文件夹"
                              : (state.picker.forMove
                              ? (state.picker.forCopy ? "复制到这里" : "移动到这里")
                              : "存到这里")) {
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
        if state.picker.forPreset {
            // 给常用位置选路径：只写进编辑框的草稿，编辑框还开着、
            // 存入位置 tDest 不动；下次打开选路径默认不再是这模式。
            state.presetEditor.path = dest
            state.picker.forPreset = false
        } else if state.picker.forCopy {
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
// 新建 / 编辑常用位置弹窗（v0.5.22）：演示页的做法——管理面板里点
// “新建常用位置”弹一个大框，第一行名字、第二行选路径、第三行选图标，
// 底部取消 / 保存；编辑已有位置也用同一个框。不要之前那种把图标、名字、
// 路径挤在一行的内联小表单。草稿存在 AppState.presetEditor，点保存才
// 写回 tDestPresets 并存 settings.json；路径行的“选择…”打开文件夹
// 选择器（PickerState.forPreset），选完只填草稿的路径。
// ---------------------------------------------------------------------------

struct PresetEditorModalView: View {
    @EnvironmentObject var state: AppState

    /// 常用位置可选的图标（SF Symbol，与演示页的图标选择一致）。
    private let iconChoices = ["music.note", "film", "tv", "folder",
                               "photo", "book", "gamecontroller", "arrow.down.circle"]

    private var canSave: Bool {
        !state.presetEditor.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !state.presetEditor.path.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        ModalCard(width: 480) {
            ModalHeader(title: state.presetEditor.isAdding ? "新建常用位置" : "编辑常用位置") {
                state.presetEditor.open = false
            }
            VStack(alignment: .leading, spacing: 18) {
                // 第一行：名字。
                VStack(alignment: .leading, spacing: 8) {
                    Text("名字")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(state.pal.muted)
                    TextField("如 电影", text: $state.presetEditor.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                }
                // 第二行：路径（可手填，点“选择…”打开文件夹选择器现选）。
                VStack(alignment: .leading, spacing: 8) {
                    Text("路径")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(state.pal.muted)
                    HStack(spacing: 10) {
                        TextField("/我的资源/Movie", text: $state.presetEditor.path)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                        Button("选择…") { openPathPicker() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                // 第三行：图标（排成一行，点选）。
                VStack(alignment: .leading, spacing: 8) {
                    Text("图标")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(state.pal.muted)
                    HStack(spacing: 10) {
                        ForEach(iconChoices, id: \.self) { icon in
                            Button {
                                state.presetEditor.icon = icon
                            } label: {
                                Image(systemName: icon)
                                    .font(.system(size: 18))
                                    .foregroundColor(state.presetEditor.icon == icon
                                                   ? state.pal.accent : state.pal.muted)
                                    .frame(width: 42, height: 42)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(state.presetEditor.icon == icon
                                                  ? state.pal.accentSoft : state.pal.inputBg))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(state.presetEditor.icon == icon
                                                          ? state.pal.accent : state.pal.inputStroke,
                                                          lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                // 最下面：取消 / 保存。
                HStack(spacing: 10) {
                    Spacer()
                    GhostButton(title: "取消") {
                        state.presetEditor.open = false
                    }
                    PrimaryButton(title: "保存", enabled: canSave) {
                        savePreset()
                    }
                }
            }
            .padding(.top, 16)
        }
    }

    /// 路径行的“选择…”：打开文件夹选择器（forPreset 模式），选完只填
    /// 草稿的路径，编辑框还开着；从草稿路径所在位置打开，没填过就从根目录。
    private func openPathPicker() {
        state.picker.forPreset = true
        state.picker.forMove = false
        state.picker.forCopy = false
        state.picker.navDirection = 1
        state.picker.cur = state.presetEditor.path.isEmpty ? "/" : state.presetEditor.path
        state.picker.loaded = false
        state.picker.open = true
        state.loadDir(.picker)
    }

    /// 保存：新加的写进列表并选中它（演示页就是这么做的）；改的那条如果
    /// 正被选中，存入位置跟着走新路径；随后写 settings.json、关弹窗。
    private func savePreset() {
        let name = state.presetEditor.name.trimmingCharacters(in: .whitespaces)
        let path = state.presetEditor.path.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !path.isEmpty else { return }
        if state.presetEditor.isAdding {
            let preset = DestPreset(name: name, path: path, icon: state.presetEditor.icon)
            state.tDestPresets.append(preset)
            state.tDest = path
        } else if let id = state.presetEditor.editingID,
                  let idx = state.tDestPresets.firstIndex(where: { $0.id == id }) {
            let wasSelected = state.tDest == state.tDestPresets[idx].path
            state.tDestPresets[idx].name = name
            state.tDestPresets[idx].path = path
            state.tDestPresets[idx].icon = state.presetEditor.icon
            if wasSelected { state.tDest = path }
        }
        state.saveSettings()
        state.presetEditor.open = false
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
                // 详情顶部图标：去掉原来 100pt 高的宽灰渐变横条（又宽又不协调），
                // 改成和文件网格同款的原生 Finder 图标（FileGlyph 已是 NSWorkspace
                // 系统图标），居中显示，64pt 适中（参考 Finder 预览里的图标大小）。
                FileGlyph(entry: it, size: 64)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 18)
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
