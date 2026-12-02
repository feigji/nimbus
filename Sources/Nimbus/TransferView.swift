import SwiftUI

/// 转存页 v0.5.20 重写（按演示页 zhuan-cun-xin-liu-cheng 的定稿逻辑）：
/// - 粘贴链接自动识别提取码、自动加载分享内容，没有“浏览”按钮；
///   链接框右端 × 一键清空整页（链接、提取码、列表、勾选、存入位置全回初始）。
/// - 勾选框与行分开点：点框只勾选，点文件夹名进目录、点文件名勾选，
///   0.25 秒延迟的老 hack 拿掉；面包屑回上级；实时“已选 N 项，共 X GB”。
/// - 存入位置是常用预设（音乐/视频，右上角齿轮管理：新建、改名、改路径、
///   换图标，存在 settings.json），最下面永远是手动选择。
/// - 一个大转存按钮：选了文件就转存选中，没选就转存整包；结果只有一行字
///   （成功“已存入 N 个文件”+ OK，失败“转存失败”+ Clear，点按即整页清空），
///   没有任务卡、没有历史。失败一律中性灰，绝不用红字。
/// - 文件图标与文件页同一套 FileGlyph（苹果原生 Finder 图标），按钮全部用
///   苹果原生样式（.borderedProminent / .bordered / .plain），不用
///   Theme.swift 的手绘按钮壳；展开、结果行都有淡入淡出，不生硬。
/// - 转存本身仍只走 bdpan 子进程（开放 API 没有分享链接转存接口，见
///   Engine.doTransfer）：先落 bdpan 区再归位，界面上只显示一行结果。
struct TransferView: View {
    @EnvironmentObject var state: AppState

    /// 常用位置管理面板是否展开。
    @State private var showDestManager = false
    /// 上一次自动加载过的链接：避免同一条链接反复触发；清空链接后重置。
    @State private var lastAutoLoadedURL = ""
    /// 待执行的自动加载（防抖 0.6 秒）：边打字边触发会反复重载。
    @State private var pendingAutoLoad: DispatchWorkItem?

    /// 常用位置可选的图标（SF Symbol，由用户在管理面板里挑）。
    private let destIconChoices = ["music.note", "film", "tv", "folder",
                                   "photo", "book", "gamecontroller", "arrow.down.circle"]

    private var busy: Bool { state.busy != nil }
    private var urlText: String { state.tURL.trimmingCharacters(in: .whitespaces) }
    private var hasSelection: Bool { !state.tSelected.isEmpty }

    /// 已选文件总大小（只计当前列表里被勾选的项，文件夹大小为 0）。
    private var selectedSize: UInt64 {
        state.tItems.filter { state.tSelected.contains($0.fsId) }
            .reduce(0) { $0 + $1.size }
    }

    /// 当前存入位置是不是某个常用预设（按路径匹配）；否则就是手动选择。
    private var selectedPreset: DestPreset? {
        state.tDestPresets.first { $0.path == state.tDest }
    }

    private var transferTitle: String {
        hasSelection ? "转存选中（\(state.tSelected.count)）" : "转存整包"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "转存", sub: "粘贴别人分享的链接，挑好文件，一键存进你的网盘")

                linkRow
                destCard
                breadcrumbRow
                fileTree
                transferButtons
                resultLine
            }
            // 各页整体往上提：内容区顶部内边距 22→10（左右 24、下边 24 不变）。
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
            .onChange(of: state.tURL) { _ in scheduleAutoLoad() }
            .onChange(of: busy) { _ in if !busy { tryAutoLoad() } }
        }
    }

    // ------------------------------------------------------------------
    // 链接行：链接框（右端 × 整页清空）+ 提取码框
    // ------------------------------------------------------------------

    private var linkRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "link")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                TextField("https://pan.baidu.com/s/…（粘贴分享链接）", text: $state.tURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                if !state.tURL.isEmpty {
                    Button {
                        clearPage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15))
                            .foregroundColor(state.pal.faint)
                    }
                    .buttonStyle(.plain)
                    .help("清空，重新选链接")
                }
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
        }
    }

    /// 链接变化后防抖 0.6 秒再试自动加载：粘贴后 0.6 秒就加载出来，
    /// 手打链接时不会每敲一个字都重载一次。
    private func scheduleAutoLoad() {
        pendingAutoLoad?.cancel()
        if state.tURL.isEmpty {
            lastAutoLoadedURL = ""
            return
        }
        let work = DispatchWorkItem { self.tryAutoLoad() }
        pendingAutoLoad = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// 链接完整就自动加载（只认这一次，同一条不重复发；正忙时不发，
    /// 等忙完由 busy 的 onChange 再试一次）。
    private func tryAutoLoad() {
        guard !busy else { return }
        guard !urlText.isEmpty, let parsed = parseShareLink(state.tURL) else { return }
        guard parsed.url != lastAutoLoadedURL else { return }
        lastAutoLoadedURL = parsed.url
        if let pwd = parsed.pwd { state.tPwd = pwd }
        if state.tURL != parsed.url { state.tURL = parsed.url }
        state.tSourceDir = ""
        state.tOutcome = .none
        state.tListMsg = ""
        state.send(.transferList(
            url: parsed.url,
            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
            sourceDir: ""), "正在读取分享内容")
    }

    /// 从粘贴的文本里抠出分享链接和提取码：链接是第一个 pan.baidu.com 的
    /// 地址（去掉末尾标点），提取码来自 ?pwd=xxxx 或“提取码：xxxx”/“密码：xxxx”。
    /// 没找到链接返回 nil（不自动加载）；没找到提取码时 pwd 为 nil（保留已填的）。
    private func parseShareLink(_ raw: String) -> (url: String, pwd: String?)? {
        guard let range = raw.range(
            of: #"https?://(?:pan|yun)\.baidu\.com/[^\s，。；、）)】]+"#,
            options: .regularExpression) else { return nil }
        var url = String(raw[range])
        while let last = url.last, "，。；、）)】".contains(last) { url.removeLast() }
        // 链接里的 id 至少 8 位才算完整（手打时半截链接不触发加载）。
        guard let sRange = url.range(of: "/s/"),
              url[sRange.upperBound...].count >= 8 else { return nil }
        var pwd: String?
        if let m = url.range(of: #"pwd=([A-Za-z0-9]{4})"#, options: .regularExpression) {
            pwd = String(url[m]).replacingOccurrences(of: "pwd=", with: "")
            // pwd 拆出来走 -p 参数，链接本身去掉 query 更干净。
            if let q = url.firstIndex(of: "?") { url = String(url[..<q]) }
        }
        if pwd == nil {
            for pattern in [#"提取码[:：]\s*([A-Za-z0-9]{4})"#,
                            #"密码[:：]\s*([A-Za-z0-9]{4})"#] {
                if let m = raw.range(of: pattern, options: .regularExpression) {
                    let hit = String(raw[m])
                    pwd = hit.components(separatedBy: CharacterSet(charactersIn: ":：")).last?
                        .trimmingCharacters(in: .whitespaces)
                    break
                }
            }
        }
        return (url, pwd)
    }

    // ------------------------------------------------------------------
    // 存入位置：常用预设 + 永远在最下面的手动选择 + 右上角齿轮管理
    // ------------------------------------------------------------------

    private var destCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("存入位置")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showDestManager.toggle() }
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.muted)
                }
                .buttonStyle(.plain)
                .help("管理存储位置")
            }
            .padding(.horizontal, 15)
            .padding(.top, 12)

            ForEach(state.tDestPresets) { preset in
                destRow(icon: preset.icon, name: preset.name, sub: preset.path,
                        selected: selectedPreset?.id == preset.id) {
                    state.tDest = preset.path
                }
            }
            destRow(icon: "folder", name: "手动选择",
                    sub: selectedPreset == nil
                        ? (state.tDest == BDPAN_ZONE ? "我的应用数据 / bdpan" : state.tDest)
                        : "选择文件夹…",
                    selected: selectedPreset == nil) {
                openDestPicker()
            }

            if !state.hasToken {
                Text("未授权全盘 API：转存先落在 bdpan 区，选中的常用位置需授权后才能归位。")
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.faint)
                    .padding(.horizontal, 15)
                    .padding(.top, 8)
            }

            if showDestManager {
                destManagerPanel
            }
        }
        .padding(.bottom, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(state.pal.inputBg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(state.pal.inputStroke, lineWidth: 1))
        .padding(.top, 12)
    }

    private func destRow(icon: String, name: String, sub: String,
                         selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundColor(state.pal.accent)
                    .frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 14, weight: selected ? .semibold : .regular))
                        .foregroundColor(state.pal.text)
                    Text(sub)
                        .font(.system(size: 12.5))
                        .foregroundColor(state.pal.faint)
                        .lineLimit(1)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(state.pal.accent)
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(selected ? state.pal.accentSoft : Color.clear))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .padding(.top, 6)
    }

    /// 手动选择：打开文件夹选择弹窗（forMove=false 时确认后只改 tDest，
    /// 见 Modals.swift PickerModalView.confirm）；无 token 时弹窗里只
    /// 能看到 bdpan 区，上面那行灰字已经说明了。
    private func openDestPicker() {
        state.picker.forMove = false
        state.picker.forCopy = false
        state.picker.navDirection = 1
        // 从当前存入位置打开选择器（不要每次重置到 "/"）。
        state.picker.cur = state.tDest
        state.picker.loaded = false
        state.picker.open = true
        state.loadDir(.picker)
    }

    /// 常用位置管理面板：改名、改路径、换图标、删、加；改动即写 settings.json。
    private var destManagerPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider().padding(.horizontal, 15)
            Text("管理存储位置")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(state.pal.text)
                .padding(.horizontal, 15)
            ForEach($state.tDestPresets) { $preset in
                HStack(spacing: 10) {
                    Menu {
                        ForEach(destIconChoices, id: \.self) { icon in
                            Button {
                                $preset.icon.wrappedValue = icon
                                state.saveSettings()
                            } label: {
                                Label(icon, systemImage: icon)
                            }
                        }
                    } label: {
                        Image(systemName: $preset.icon.wrappedValue)
                            .font(.system(size: 15))
                            .foregroundColor(state.pal.accent)
                            .frame(width: 28, height: 28)
                    }
                    .menuStyle(.borderlessButton)
                    .help("换个图标")
                    TextField("名字", text: $preset.name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                        .frame(width: 90)
                    TextField("文件夹路径，如 /我的资源/音乐", text: $preset.path)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5))
                    Button {
                        state.tDestPresets.removeAll { $0.id == $preset.wrappedValue.id }
                        state.saveSettings()
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                    }
                    .buttonStyle(.plain)
                    .help("删除这个位置")
                }
                .padding(.horizontal, 15)
            }
            Button("添加位置") {
                state.tDestPresets.append(
                    DestPreset(name: "新位置", path: "/我的资源/", icon: "folder"))
                state.saveSettings()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.horizontal, 15)
        }
        .padding(.bottom, 4)
        .onChange(of: state.tDestPresets) { _ in state.saveSettings() }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // ------------------------------------------------------------------
    // 面包屑：只在子目录里出现
    // ------------------------------------------------------------------

    private var breadcrumbRow: some View {
        Group {
            if !state.tSourceDir.isEmpty {
                HStack(spacing: 10) {
                    Button("‹ 返回上级") { goParent() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Text("当前目录：\(state.tSourceDir)")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 12)
            }
        }
    }

    private func goParent() {
        guard !busy else { return }
        let parent: String
        if let idx = state.tSourceDir.lastIndex(of: "/"),
           idx != state.tSourceDir.startIndex {
            parent = String(state.tSourceDir[..<idx])
        } else {
            parent = ""
        }
        state.tSourceDir = parent
        state.send(.transferList(
            url: urlText,
            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
            sourceDir: parent), "正在读取分享内容")
    }

    // ------------------------------------------------------------------
    // 文件树：识别出链接后从下面滑出来；行依次淡入
    // ------------------------------------------------------------------

    private var fileTree: some View {
        Group {
            if !state.tItems.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text("共 \(state.tItems.count) 项")
                        Spacer()
                        Text(hasSelection
                             ? "已选 \(state.tSelected.count) 项，共 \(fmtSize(selectedSize))"
                             : "勾选后点转存")
                    }
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.faint)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    Divider()
                    ForEach(Array(state.tItems.enumerated()), id: \.element.id) { idx, item in
                        fileRow(item)
                            .transition(.opacity.combined(with: .offset(y: 7)))
                            .animation(.easeOut(duration: 0.3).delay(Double(idx) * 0.025),
                                       value: state.tItems.count)
                    }
                }
                .cardStyle(state.pal, padding: 10)
                .padding(.top, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if !state.tListMsg.isEmpty {
                Text(state.tListMsg)
                    .font(.system(size: 13.5))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 12)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: state.tItems.isEmpty)
    }

    /// 一行：左边的勾选框单独可点（只勾选，不进目录），右边的名字单独可点
    /// （文件夹进下一层，文件勾选）。图标与文件页同一套 FileGlyph。
    private func fileRow(_ item: ShareItem) -> some View {
        let selected = state.tSelected.contains(item.fsId)
        return HStack(spacing: 13) {
            Button { toggleSelection(item) } label: {
                AnimatedCheckmark(on: selected, accent: state.pal.accent)
            }
            .buttonStyle(.plain)

            Button {
                if item.isDir { enterDir(item) } else { toggleSelection(item) }
            } label: {
                HStack(spacing: 13) {
                    // 原生 Finder 图标：与文件页列表同款（36×36 透明占位框，图标 18pt 居中）。
                    FileGlyph(entry: FileEntry(fsid: item.fsId, name: item.name,
                                               path: item.path, isDir: item.isDir,
                                               size: item.size), size: 18)
                        .frame(width: 36, height: 36)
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
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? state.pal.accentSoft : Color.clear)
        )
    }

    /// 切换一行的勾选。只认当前列表里的 fsId：列表换了之后，
    /// 旧的点按不能再往新列表的 tSelected 里插旧 fsId。
    private func toggleSelection(_ item: ShareItem) {
        guard state.tItems.contains(where: { $0.fsId == item.fsId }) else { return }
        if state.tSelected.contains(item.fsId) {
            state.tSelected.remove(item.fsId)
        } else {
            state.tSelected.insert(item.fsId)
        }
    }

    /// 点文件夹名 = 进下一层（不再等双击）。
    private func enterDir(_ item: ShareItem) {
        guard item.isDir, !busy else { return }
        state.tSourceDir = item.path
        state.send(.transferList(
            url: urlText,
            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
            sourceDir: item.path), "正在读取分享内容")
    }

    // ------------------------------------------------------------------
    // 转存按钮：一个大按钮（选了就转存选中，没选就转存整包）+ 全选/清空勾选
    // ------------------------------------------------------------------

    private var transferButtons: some View {
        HStack(spacing: 12) {
            Button(transferTitle) { startTransfer() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(busy || urlText.isEmpty)
            if !state.tItems.isEmpty {
                Button("全选") {
                    for it in state.tItems { state.tSelected.insert(it.fsId) }
                }
                .buttonStyle(.bordered)
                Button("清空勾选") {
                    state.tSelected.removeAll()
                }
                .buttonStyle(.bordered)
            }
            Spacer()
        }
        .padding(.top, 16)
    }

    private func startTransfer() {
        guard !busy, !urlText.isEmpty else { return }
        let url = urlText
        let pwd = state.tPwd.trimmingCharacters(in: .whitespaces)
        state.tOutcome = .transferring
        if hasSelection {
            let fsids = Array(state.tSelected)
            let names = state.tItems
                .filter { state.tSelected.contains($0.fsId) }
                .map { $0.name }
            state.send(.transferGo(url: url, pwd: pwd, fsids: fsids,
                                   names: names, dest: state.tDest), "正在转存…")
        } else {
            // 整包：根目录时把名字带上；子目录里不带名字（doTransfer 自己
            // 列分享根目录的名字，照旧——转的是整包，不是当前子目录）。
            let names: [String] = state.tSourceDir.isEmpty
                ? state.tItems.map { $0.name }
                : []
            state.send(.transferGo(url: url, pwd: pwd, fsids: nil,
                                   names: names, dest: state.tDest), "正在转存…")
        }
    }

    // ------------------------------------------------------------------
    // 结果行：只有一行字 + 右边一个按钮，点按即整页清空；淡入淡出
    // ------------------------------------------------------------------

    private var resultLine: some View {
        Group {
            switch state.tOutcome {
            case .none:
                EmptyView()
            case .transferring:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在转存…")
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.muted)
                    Spacer()
                }
                .padding(.top, 12)
                .transition(.opacity)
            case .success(let count):
                HStack(spacing: 12) {
                    Text("已存入 \(count) 个文件")
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.green)
                    Spacer()
                    Button("OK") { clearPage() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.top, 12)
                .transition(.opacity)
            case .failure:
                HStack(spacing: 12) {
                    Text("转存失败")
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.muted)
                    Spacer()
                    Button("Clear") { clearPage() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.top, 12)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: state.tOutcome)
    }

    /// 整页清空（链接框 ×、结果行 OK / Clear 共用）：链接、提取码、列表、
    /// 勾选、存入位置全回初始，重新选链接。
    private func clearPage() {
        pendingAutoLoad?.cancel()
        pendingAutoLoad = nil
        lastAutoLoadedURL = ""
        state.clearTransferPage()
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
