import SwiftUI

/// 转存页 v0.5.21（按演示页 zhuan-cun-xin-liu-cheng 的定稿逻辑，逐字照做）：
/// - 步骤顺序：① 粘贴链接 → ② 选择文件 → ③ 存入位置；一开始只显示
///   步骤 1，链接识别出来、分享加载完，步骤 2、3 才滑出来（v0.5.20 把
///   顺序放反了、又一开始全摊开，不对）。
/// - 粘贴链接自动识别提取码、自动加载分享内容，没有“浏览”按钮；
///   链接框右端 × 一键清空整页（链接、提取码、列表、勾选、存入位置全回初始）。
/// - 勾选框与行分开点：点框只勾选，点文件夹名进目录、点文件名勾选，
///   0.25 秒延迟的老 hack 拿掉；面包屑回上级；实时“已选 N 项，共 X GB”。
/// - 存入位置一开始只有“手动选择”这一行，不存任何文件夹、没有根文件夹
///   那一行、也不自带任何常用位置（v0.5.20 自带的音乐、视频拿掉，老设置
///   里残留的也一并清掉）；点“手动选择”就是打开文件夹选择，让用户自己
///   选存到哪里。其他位置只由用户在右上角齿轮“管理存储位置”里建，加完
///   才出现在列表里，手动选择永远在最下面。默认不选中任何文件夹。
///   行整行可点（.contentShape + 悬停提亮），点按只改 tDest 一个值，
///   勾号、高亮全由它派生；管理面板改成草稿表单，点保存才写回
///   （v0.5.20 直接绑数组，敲字就丢焦点）。
/// - 一个通栏大转存按钮（v0.5.23）：“开始转存（N 项，共 X GB）”，没选
///   显示“开始转存（整包）”，高 52pt；结果只有一行字
///   （成功“已存入 N 个文件”+ OK，失败“转存失败”+ Clear，点按即整页清空），
///   没有任务卡、没有历史。失败一律中性灰，绝不用红字。
/// - 标题下面没有副标题小字（v0.5.21 拿掉）。
/// - v0.5.22 修两处（用户 2026-12-02 23:31 实测）：① 文件勾选框点不上——
///   勾选框是 20×20 的裸 Button，没有自己的点按区，旁边文件夹名按钮的
///   label 里有个 Spacer、把整行剩下的宽度都占了，行本身又挂着
///   .contentShape(Rectangle())，点按容易被隔壁按钮的展开区吃掉（与
///   v0.5.21 修存入位置行是同一类毛病）。修法与存入位置行同款：勾选框
///   单独成 Button、30×30 点按区 + 自己带 .contentShape、悬停有反馈；
///   文件名按钮自己也带 .contentShape；行外层的 .contentShape 拿掉，
///   不再替整行重划命中区。点按路径验过：Button → toggleSelection →
///   tSelected（@Published Set<String>）→ 行选中态 + 表头计数。
///   ② 进文件夹、回上级没有动画还卡：原因有二——行上的动画挂在
///   state.tItems.count 上，新旧目录项数一样时（比如 2 项进 2 项）根本
///   不触发；bdpan 子进程其实一直在后台 engineQueue 跑、没堵主线程，
///   卡的感觉来自“点了没反馈、列表突然一换”。修法：列表容器按目录
///   .id() 换掉，进/出带方向的滑入滑出（进子目录从右入、回上级从左入，
///   0.3s easeInOut）；目录加载时旧列表留在原地微淡 + 表头转小圈，
///   新列表回来才滑过去。③ 底下“转存整包 / 全选 / 清空勾选”那排按钮
///   整个删掉（演示页根本没有）：全选改成文件列表头“共 N 项”旁边一个
///   “全选”，点一下全选、再点一下取消全选；转存只留步骤 3 存入位置那
///   里的大按钮（没选显示“开始转存（整包）”，选了显示“开始转存
///   （N 项，共 X GB）”，v0.5.23 改的文案，逻辑不变）；清页面只用链接框右边的 ×。④ 版式放宽松（用户 23:32）：
///   存入位置卡片与行按演示页的上下结构重排——行够高够宽，名字在上、
///   路径在下、图标在左放大，行距、卡片内边距都加大；新建 / 编辑常用位置
///   当时按演示页弹一个大框（v0.5.22 的做法），v0.5.23 已改成在管理面板
///   里原地展开卡片（弹窗不对、还会叠弹窗，见上面 v0.5.23 一条）；
///   整页各块间距、输入框、文件行、按钮都同步放大。
/// - v0.5.23（用户 2026-12-03 实测）：① 新建 / 编辑常用位置不再弹
///   弹窗大框——v0.5.22 的 PresetEditorModalView 整个拿掉，管理面板里点
///   “新建常用位置”在原地展开一张卡片（0.3s 滑入淡入），第一行名字、
///   第二行路径、第三行图标一排点选，底部取消 / 保存；编辑已有位置也
///   用同一张卡片，草稿还在 AppState.presetEditor，点保存才写回。
///   ② 路径行的“选择…”不再叠第二个弹窗：卡片已经在页面里、不再是弹窗，
///   点“选择…”只开文件夹选择器（PickerModalView，forPreset 模式）这
///   一个浮层，选完只填草稿路径、不改存入位置；不用 NSOpenPanel——它只
///   能选本机路径，存入位置是百度网盘路径，选本机路径存下来转存必失败。
///   ③ 转存按钮按演示页改成一个通栏大按钮：“开始转存（N 项，共 X GB）”，
///   没选显示“开始转存（整包）”，高 52pt、通栏；原来右下角那个小按钮拿掉。
/// - 文件图标与文件页同一套 FileGlyph（苹果原生 Finder 图标），按钮全部用
///   苹果原生样式（.borderedProminent / .bordered / .plain），不用
///   Theme.swift 的手绘按钮壳；展开、结果行都有淡入淡出，不生硬。
/// - 转存本身仍只走 bdpan 子进程（开放 API 没有分享链接转存接口，见
///   Engine.doTransfer）：先落 bdpan 区再归位，界面上只显示一行结果。
struct TransferView: View {
    @EnvironmentObject var state: AppState

    /// 常用位置管理面板是否展开。
    @State private var showDestManager = false
    /// 新建 / 编辑常用位置的卡片是否展开（v0.5.23）：卡片在管理面板里原地
    /// 展开，不再是弹窗；草稿在 AppState.presetEditor，点保存才写回。
    @State private var showPresetEditor = false
    /// 上一次自动加载过的链接：避免同一条链接反复触发；清空链接后重置。
    @State private var lastAutoLoadedURL = ""
    /// 待执行的自动加载（防抖 0.6 秒）：边打字边触发会反复重载。
    @State private var pendingAutoLoad: DispatchWorkItem?
    /// 悬停在哪个存入位置行上（行 id = 路径；手动选择是 "manual"）：
    /// 行要有看得见的悬停反馈，点下去才知道点到了（v0.5.20 的行没有任何
    /// 悬停反馈，看着像点不动）。
    @State private var hoveredDestRow: String? = nil
    /// 文件列表当前展示的目录（v0.5.22）：目录切换的动画挂在这里——新列表
    /// 回来后才 withAnimation 改 displayedDir，列表容器按它 .id() 换掉，
    /// 滑入/滑出才有地方挂。直接拿 tSourceDir 当 id 会在点进文件夹的瞬间
    /// （新列表还没回来）就把旧列表换掉，动画和加载态都乱掉。
    @State private var displayedDir = ""
    /// 目录切换方向：进子目录 +1（新列表从右滑入），回上级 -1（从左滑入）。
    @State private var dirNavDirection = 1
    /// 悬停在哪个文件行的勾选框上（fsId）：勾选框要有看得见的悬停反馈，
    /// 点下去才知道点到了（v0.5.21 存入位置行同款修法）。
    @State private var hoveredCheckbox: String? = nil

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

    /// 分享已加载（步骤 2、3 的出现条件）：列表回来了——有文件，
    /// 或是空目录 / 浏览失败的消息。加载中（两项都空）时页面只有步骤 1。
    private var shareLoaded: Bool {
        !state.tItems.isEmpty || !state.tListMsg.isEmpty
    }

    /// 手动选择是否选中：tDest 不为空、且不是任何常用预设的路径
    /// （也就是用户用文件夹选择器现选的位置）。tDest 为空时默认不选中
    /// 任何文件夹，手动选择行也不带勾号。
    private var isManualSelected: Bool { !state.tDest.isEmpty && selectedPreset == nil }

    /// 手动选择行的副标题：选中时显示当前存入位置，未选中时显示“选择文件夹…”。
    private var manualSub: String {
        if isManualSelected {
            return state.tDest == BDPAN_ZONE ? "我的应用数据 / bdpan" : state.tDest
        }
        return "选择文件夹…"
    }

    /// 正在加载新一层目录（v0.5.22）：bdpan 子进程在后台 engineQueue 跑，
    /// 主线程没堵——之前“卡”的感觉来自点了没反馈、列表突然一换。加载时
    /// 旧列表留在原地（只微微变淡）+ 表头转个小圈，新列表回来才滑过去。
    /// busy 的标签就是 send 时传的 "正在读取分享内容"（转存中的
    /// "正在转存…" 不算，避免转存时表头误转）。
    private var listLoading: Bool { state.busy == "正在读取分享内容" }

    /// 当前列表是不是全选了（全选按钮的文案与动作都由它派生）。
    private var allSelected: Bool {
        !state.tItems.isEmpty && state.tItems.allSatisfy { state.tSelected.contains($0.fsId) }
    }

    /// 一键全选 / 取消全选（v0.5.22）：放在文件列表头“共 N 项”旁边，
    /// 点一下全选、再点一下取消全选。底下那排“全选 / 清空勾选”删掉了，
    /// 清页面只用链接框右边的 ×。

    /// 选一个存入位置：唯一入口，点按只改 tDest 这一个值，
    /// 选中态（勾号、高亮）全由 tDest 派生，不另存一份选中状态。
    private func selectDestination(_ path: String) {
        state.tDest = path
    }

    /// 大转存按钮的文案（v0.5.23，演示页原样）：“开始转存（N 项，共 X GB）”，
    /// 没选显示“开始转存（整包）”。按钮通栏、高 52pt，原来右下角那个
    /// 小按钮拿掉。
    private var transferTitle: String {
        hasSelection
            ? "开始转存（\(state.tSelected.count) 项，共 \(fmtSize(selectedSize))）"
            : "开始转存（整包）"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 标题下面没有副标题小字（v0.5.21 拿掉）。
                PageTitle(title: "转存")

                // 步骤 1：粘贴链接。一开始页面只有这一步。
                stepLabel(number: "①", title: "粘贴链接")
                    .padding(.top, 20)
                linkRow

                // 步骤 2、3：链接识别出来、分享加载完才出现（shareLoaded），
                // 之前页面上没有这两块，不是全摊开。
                if shareLoaded {
                    VStack(alignment: .leading, spacing: 0) {
                        stepLabel(number: "②", title: "选择文件")
                            .padding(.top, 24)
                        breadcrumbRow
                        fileTree
                    }
                    .transition(.opacity)

                    VStack(alignment: .leading, spacing: 0) {
                        destCard
                        // 转存按钮（v0.5.23，演示页原样）：一个通栏大按钮，
                        // 高 52pt；选了显示“开始转存（N 项，共 X GB）”，
                        // 没选显示“开始转存（整包）”。原来右下角那个小按钮拿掉。
                        Button(transferTitle) { startTransfer() }
                            .buttonStyle(.borderedProminent)
                            .font(.system(size: 16, weight: .semibold))
                            .controlSize(.large)
                            .disabled(busy || urlText.isEmpty)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .padding(.top, 20)
                    }
                    .transition(.opacity)
                }
                resultLine
            }
            // 整页放宽松（v0.5.22）：内容区内边距加大，各块之间留够位置。
            .padding(EdgeInsets(top: 18, leading: 30, bottom: 32, trailing: 30))
            .animation(.easeInOut(duration: 0.3), value: shareLoaded)
            .onChange(of: state.tURL) { _ in scheduleAutoLoad() }
            .onChange(of: busy) { _ in if !busy { tryAutoLoad() } }
            // 目录切换的动画触发点：新列表的 id 回来后才改 displayedDir，
            // 列表容器按它换掉、带方向滑过去；项数一样时（2 项进 2 项）
            // count 不变，挂在 count 上的动画根本不触发，这就是之前
            // “打开文件夹没有一点动画”的原因。
            .onChange(of: state.tItems.map(\.id)) { _ in
                withAnimation(.easeInOut(duration: 0.3)) {
                    displayedDir = state.tSourceDir
                }
            }
        }
    }

    /// 步骤小标题（演示页的 ①②③）：一节一个，不跟卡片里的标题重复。
    private func stepLabel(number: String, title: String) -> some View {
        Text("\(number) \(title)")
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(state.pal.muted)
    }

    // ------------------------------------------------------------------
    // 链接行：链接框（右端 × 整页清空）+ 提取码框
    // ------------------------------------------------------------------

    private var linkRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "link")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                TextField("https://pan.baidu.com/s/…（粘贴分享链接）", text: $state.tURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                if !state.tURL.isEmpty {
                    Button {
                        clearPage()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(state.pal.faint)
                    }
                    .buttonStyle(.plain)
                    .help("清空，重新选链接")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(state.pal.inputBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(state.pal.inputStroke, lineWidth: 1))

            TextField("提取码（如有）", text: $state.tPwd)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .frame(width: 190)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(state.pal.inputBg))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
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
    // 存入位置：一开始只有“手动选择”这一行 + 用户自建的常用预设
    // （加完才出现）+ 永远在最下面的手动选择 + 右上角齿轮管理
    // ------------------------------------------------------------------

    private var destCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("③ 存入位置")
                    .font(.system(size: 15))
                    .foregroundColor(state.pal.muted)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        showDestManager.toggle()
                    }
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 15))
                        .foregroundColor(state.pal.muted)
                }
                .buttonStyle(.plain)
                .help("管理存储位置")
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)

            // 存入位置一开始只有“手动选择”这一行；常用位置是用户自己建的，
            // 加完才出现在这里，手动选择永远在最下面。
            ForEach(state.tDestPresets) { preset in
                destRow(id: preset.id, icon: preset.icon, name: preset.name, sub: preset.path,
                        selected: selectedPreset?.id == preset.id) {
                    selectDestination(preset.path)
                }
            }
            destRow(id: "manual", icon: "folder", name: "手动选择", sub: manualSub,
                    selected: isManualSelected) {
                openDestPicker()
            }

            if !state.hasToken {
                Text("未授权全盘 API：转存先落在 bdpan 区，选中的常用位置需授权后才能归位。")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.faint)
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
            }

            if showDestManager {
                destManagerPanel
            }
        }
        .padding(.bottom, 20)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(state.pal.inputBg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(state.pal.inputStroke, lineWidth: 1))
        .padding(.top, 16)
    }

    /// 存入位置一行（v0.5.22 按演示页的上下结构重排，不再挤在一行）：
    /// 上下结构——上面一行是图标 + 名字 + 右边勾号，下面一行是路径；
    /// 行够高够宽（上下 14、左右 20），行与行之间隔 10。整行都是点按
    /// 目标——.contentShape(Rectangle()) 让中间空白也算点按区；悬停时
    /// 行底微微提亮，点下去立刻有勾号和高亮。点按只走 selectDestination，
    /// 不直接改别的、不另存选中状态。
    private func destRow(id: String, icon: String, name: String, sub: String,
                         selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Image(systemName: icon)
                        .font(.system(size: 18))
                        .foregroundColor(state.pal.accent)
                        .frame(width: 28)
                    Text(name)
                        .font(.system(size: 15, weight: selected ? .semibold : .regular))
                        .foregroundColor(state.pal.text)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(state.pal.accent)
                    }
                }
                Text(sub)
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.faint)
                    .lineLimit(1)
                    .padding(.leading, 40)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(selected ? state.pal.accentSoft
                              : (hoveredDestRow == id ? state.pal.hoverBg : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredDestRow = $0 ? id : nil }
        .padding(.horizontal, 8)
        .padding(.top, 10)
    }

    /// 手动选择：打开文件夹选择弹窗（forMove=false 时确认后只改 tDest，
    /// 见 Modals.swift PickerModalView.confirm）；没选过位置时从根目录
    /// 打开选（PickerState 默认 cur 就是 "/"），无 token 时弹窗里只
    /// 能看到 bdpan 区，上面那行灰字已经说明了。forPreset 一定要清掉，
    /// 否则上次给常用位置选路径的模式会残留、确认后写错地方。
    private func openDestPicker() {
        state.picker.forPreset = false
        state.picker.forMove = false
        state.picker.forCopy = false
        state.picker.navDirection = 1
        // 没选过位置时 tDest 为空，从根目录打开选择器；选过就从上次的位置打开。
        state.picker.cur = state.tDest.isEmpty ? "/" : state.tDest
        state.picker.loaded = false
        state.picker.open = true
        state.loadDir(.picker)
    }

    /// 常用位置管理面板（v0.5.23）：列表（编辑、删除）+ “新建常用位置”
    /// 按钮。新建 / 编辑在原地展开一张卡片（presetEditorCard，第一行
    /// 名字、第二行路径、第三行图标，底部取消 / 保存），不再弹弹窗；
    /// 草稿在 AppState.presetEditor，点保存才写回 tDestPresets 并存
    /// settings.json；不要内联小表单，之前那版边打字边改设置、输入框
    /// 反复丢焦点，没法正常改名改路径。
    private var destManagerPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider().padding(.horizontal, 20)
            Text("管理存储位置")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(state.pal.text)
                .padding(.horizontal, 20)
            if state.tDestPresets.isEmpty {
                Text("还没有常用位置，点下面“新建常用位置”新建一个。")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.faint)
                    .padding(.horizontal, 20)
            }
            ForEach(state.tDestPresets) { preset in
                HStack(spacing: 12) {
                    Image(systemName: preset.icon)
                        .font(.system(size: 17))
                        .foregroundColor(state.pal.accent)
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(preset.name)
                            .font(.system(size: 14))
                            .foregroundColor(state.pal.text)
                        Text(preset.path)
                            .font(.system(size: 12.5))
                            .foregroundColor(state.pal.faint)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        openPresetEditor(preset)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 14))
                            .foregroundColor(state.pal.muted)
                    }
                    .buttonStyle(.plain)
                    .help("编辑这个位置")
                    Button {
                        deletePreset(preset)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 14))
                            .foregroundColor(state.pal.muted)
                    }
                    .buttonStyle(.plain)
                    .help("删除这个位置")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
            }
            // 新建 / 编辑在原地展开一张卡片（v0.5.23）：点“新建常用位置”
            // 在下面展开 presetEditorCard，第一行名字、第二行选路径、第三行
            // 选图标，底部取消 / 保存；不要弹窗，之前那版弹大框、框里再点
            // “选择…”又叠一个弹窗，两个弹窗重叠了。编辑已有位置也用同一张卡片。
            Button("新建常用位置") {
                state.presetEditor = PresetEditorState(
                    isAdding: true, editingID: nil,
                    name: "", path: "/我的资源/", icon: "folder")
                withAnimation(.easeInOut(duration: 0.3)) { showPresetEditor = true }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.horizontal, 20)

            if showPresetEditor {
                presetEditorCard
            }
        }
        .padding(.bottom, 8)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// 打开编辑卡片（v0.5.23）：把现有值抄进 AppState 的编辑框草稿，
    /// 在管理面板里原地展开卡片编辑；点保存才写回。不要弹窗。
    private func openPresetEditor(_ preset: DestPreset) {
        state.presetEditor = PresetEditorState(
            isAdding: false, editingID: preset.id,
            name: preset.name, path: preset.path, icon: preset.icon)
        withAnimation(.easeInOut(duration: 0.3)) { showPresetEditor = true }
    }

    /// 删一个常用位置：正被选中的被删了，存入位置回到不选任何文件夹。
    /// 如果编辑卡片正开着这一条，一并收起（草稿里那条已经没了）。
    private func deletePreset(_ preset: DestPreset) {
        let wasSelected = selectedPreset?.id == preset.id
        state.tDestPresets.removeAll { $0.id == preset.id }
        if wasSelected { state.tDest = "" }
        if state.presetEditor.editingID == preset.id {
            withAnimation(.easeInOut(duration: 0.25)) { showPresetEditor = false }
        }
        state.saveSettings()
    }

    /// 常用位置可选的图标（SF Symbol，与演示页的图标选择一致）。
    private let presetIconChoices = ["music.note", "film", "tv", "folder",
                                     "photo", "book", "gamecontroller", "arrow.down.circle"]

    private var canSavePreset: Bool {
        !state.presetEditor.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !state.presetEditor.path.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 新建 / 编辑常用位置的卡片（v0.5.23）：在管理面板里原地展开，
    /// 不是弹窗。上下结构——第一行名字、第二行路径（可手填，点“选择…”
    /// 打开文件夹选择器现选）、第三行图标排成一行点选，底部取消 / 保存。
    /// 路径行的“选择…”只开文件夹选择器（PickerModalView，forPreset 模式）
    /// 这一个浮层——卡片本身在页面里不是弹窗，两个弹窗重叠的问题就没了；
    /// 选完只填草稿路径，存入位置 tDest 不动。不用 NSOpenPanel：它只能选
    /// 本机路径，存入位置是百度网盘路径，选了本机路径存下来转存必失败。
    private var presetEditorCard: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(state.presetEditor.isAdding ? "新建常用位置" : "编辑常用位置")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(state.pal.text)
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
                    ForEach(presetIconChoices, id: \.self) { icon in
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
                Button("取消") {
                    withAnimation(.easeInOut(duration: 0.25)) { showPresetEditor = false }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("保存") { savePreset() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(!canSavePreset)
            }
        }
        .cardStyle(state.pal, padding: 18)
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    /// 路径行的“选择…”：打开文件夹选择器（forPreset 模式），选完只填
    /// 草稿的路径，存入位置 tDest 不动；卡片在页面里不是弹窗，文件夹
    /// 选择器是屏幕上唯一一个浮层，不会再有两个弹窗重叠。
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
    /// 正被选中，存入位置跟着走新路径；随后写 settings.json、收起卡片。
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
        withAnimation(.easeInOut(duration: 0.25)) { showPresetEditor = false }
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
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 16)
            }
        }
    }

    private func goParent() {
        guard !busy else { return }
        dirNavDirection = -1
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
                    HStack(spacing: 10) {
                        Text("共 \(state.tItems.count) 项")
                        // 一键全选（v0.5.22）：点一下全选、再点一下取消全选。
                        // 之前在页面底下那排按钮里，跟演示页对不上，拿掉了。
                        Button(allSelected ? "取消全选" : "全选") { toggleSelectAll() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Spacer()
                        if listLoading {
                            ProgressView().controlSize(.small)
                            Text("正在读取…")
                        } else {
                            Text(hasSelection
                                 ? "已选 \(state.tSelected.count) 项，共 \(fmtSize(selectedSize))"
                                 : "勾选后点转存")
                        }
                    }
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.faint)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    Divider()
                    ForEach(Array(state.tItems.enumerated()), id: \.element.id) { idx, item in
                        fileRow(item)
                            .transition(.opacity.combined(with: .offset(y: 7)))
                            .animation(.easeOut(duration: 0.3).delay(Double(idx) * 0.025),
                                       value: state.tItems.count)
                    }
                }
                // 目录切换的动画就挂在这里（v0.5.22）：容器按 displayedDir 换
                // id，进子目录从右滑入、回上级从左滑入；加载时旧列表微淡、
                // 不突然消失也不突然一换。
                .id("tree-\(displayedDir)")
                .transition(.asymmetric(
                    insertion: .move(edge: dirNavDirection > 0 ? .trailing : .leading)
                        .combined(with: .opacity),
                    removal: .move(edge: dirNavDirection > 0 ? .leading : .trailing)
                        .combined(with: .opacity)))
                .opacity(listLoading ? 0.55 : 1)
                .animation(.easeInOut(duration: 0.2), value: listLoading)
                .cardStyle(state.pal, padding: 18)
                .padding(.top, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if !state.tListMsg.isEmpty {
                Text(state.tListMsg)
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 16)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: displayedDir)
    }

    /// 一行（v0.5.22 勾选框修法，与 v0.5.21 存入位置行同款）：勾选框单独
    /// 成 Button、30×30 点按区 + 自己带 .contentShape，悬停有反馈；
    /// 文件名按钮自己也带 .contentShape；行外层的 .contentShape 拿掉——
    /// 它替整行重划命中区，是点按被隔壁按钮吃掉的头号嫌疑。点按路径：
    /// Button → toggleSelection → tSelected（@Published）→ 行选中态
    /// + 表头计数，中间没有别的守卫会拦（busy 时进目录才拦，勾选不拦）。
    private func fileRow(_ item: ShareItem) -> some View {
        let selected = state.tSelected.contains(item.fsId)
        return HStack(spacing: 14) {
            Button { toggleSelection(item) } label: {
                AnimatedCheckmark(on: selected, accent: state.pal.accent)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(hoveredCheckbox == item.fsId ? state.pal.hoverBg : Color.clear))
            }
            .buttonStyle(.plain)
            .onHover { hoveredCheckbox = $0 ? item.fsId : nil }
            .help("勾选")

            Button {
                if item.isDir { enterDir(item) } else { toggleSelection(item) }
            } label: {
                HStack(spacing: 14) {
                    // 原生 Finder 图标：与文件页列表同款（44×44 透明占位框，图标 22pt 居中）。
                    FileGlyph(entry: FileEntry(fsid: item.fsId, name: item.name,
                                               path: item.path, isDir: item.isDir,
                                               size: item.size), size: 22)
                        .frame(width: 44, height: 44)
                    if item.isDir {
                        Text("\(item.name) ›")
                            .font(.system(size: 15))
                            .foregroundColor(state.pal.text)
                        Text("文件夹")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.faint)
                    } else {
                        Text(item.name)
                            .font(.system(size: 15))
                            .foregroundColor(state.pal.text)
                    }
                    Spacer()
                    if !item.isDir {
                        Text(fmtSize(item.size))
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.faint)
                    }
                }
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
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

    /// 一键全选 / 取消全选（文件列表头“共 N 项”旁边的按钮）。
    private func toggleSelectAll() {
        if allSelected {
            state.tSelected.removeAll()
        } else {
            for it in state.tItems { state.tSelected.insert(it.fsId) }
        }
    }

    /// 点文件夹名 = 进下一层（不再等双击）。
    private func enterDir(_ item: ShareItem) {
        guard item.isDir, !busy else { return }
        dirNavDirection = 1
        state.tSourceDir = item.path
        state.send(.transferList(
            url: urlText,
            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
            sourceDir: item.path), "正在读取分享内容")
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
                .padding(.top, 16)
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
                .padding(.top, 16)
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
                .padding(.top, 16)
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
        showPresetEditor = false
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
