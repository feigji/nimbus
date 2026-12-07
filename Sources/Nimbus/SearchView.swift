import SwiftUI
import AppKit

/// 资源搜索页（v0.5.28）：PanSou 搜索服务的原生界面。
/// 布局照演示页：搜索行 → 类型筛选片 → 结果卡片 → 底下状态行。
/// 状态：空闲 / 启动中 / 搜索中 / 有结果 / 没搜到 / 出错（灰字，绝不用红字）。
struct SearchView: View {
    @EnvironmentObject var state: AppState

    /// 网盘类型筛选片：显示名 + 对应的 PanSou 类型（nil = 全部；
    /// "others" = 下面 listedTypes 之外的所有类型）。纯客户端筛选，不发新请求。
    private let typeChips: [(label: String, type: String?)] = [
        ("全部", nil), ("百度", "baidu"), ("阿里云盘", "aliyun"), ("夸克", "quark"),
        ("天翼", "tianyi"), ("UC", "uc"), ("115", "115"), ("迅雷", "xunlei"),
        ("123网盘", "123"), ("其他", "others"),
    ]
    private let listedTypes: Set<String> = ["baidu", "aliyun", "quark", "tianyi", "uc", "115", "xunlei", "123"]
    private let exampleKeywords = ["流浪地球2", "周杰伦演唱会", "Python 教程"]

    /// 搜索页的状态存在 AppState 里（sKeyword、sResults……），不在这儿的
    /// @State——切到别的页面再回来，视图重建也不会丢；进行中的搜索也一样，
    /// 任务句柄存在 AppState 里，回来结果能写回。只留两个真正瞬时的界面
    /// 状态：复制按钮的“已复制 ✓”反馈、筛选片的悬停。
    @State private var copiedURL: String? = nil
    @State private var hoveredChip: String? = nil

    private var engine: PanSouEngine { state.panSouEngine }

    /// 当前筛选下可见的结果（卡片里一条可见链接都没有的整张藏掉）。
    private var filteredResults: [PanSouSearchResult] {
        state.sResults.filter { r in r.links.contains { linkVisible($0) } }
    }
    private var shownResults: [PanSouSearchResult] {
        Array(filteredResults.prefix(state.sVisibleCount))
    }
    private var tgText: String {
        switch engine.tgReachable {
        case true: return "正常"
        case false: return "不可达"
        case nil: return "未知"
        }
    }

    /// 引擎启动失败时的文案（启动失败只在还没搜过时当错误显示；
    /// 搜过之后进程死了不翻旧结果，下次搜索会自动重拉）。
    private var engineFailureMessage: String? {
        if case .failed(let msg) = engine.status { return msg }
        return nil
    }

    var body: some View {
        // 状态行钉在页面底部（v0.5.29）：之前它在 ScrollView 里跟在结果区后面，
        // 没结果时就飘在页面中间；现在滚动区只放上面三块，状态行固定在底下。
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top, spacing: 12) {
                        PageTitle(title: "搜索")
                        Spacer()
                        SmallIconButton(systemImage: "arrow.clockwise", help: "刷新",
                                        enabled: state.sHasSearched && !state.sKeyword.trimmingCharacters(in: .whitespaces).isEmpty && !state.sIsSearching) { refresh() }
                            .padding(.top, 6)
                    }
                    searchRow
                        .padding(.top, 16)
                    chipsRow
                        .padding(.top, 12)
                    resultsArea
                        .padding(.top, 16)
                }
                .padding(EdgeInsets(top: 18, leading: 30, bottom: 32, trailing: 30))
            }
            footerLine
                .padding(.horizontal, 30)
                .padding(.vertical, 12)
        }
        .onAppear {
            Task { @MainActor in
                _ = await engine.ensureStarted()
            }
        }
    }

    // ------------------------------------------------------------------
    // 搜索行 / 筛选片
    // ------------------------------------------------------------------

    private var searchRow: some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.muted)
                TextField("搜电影、剧集、资料、软件…", text: $state.sKeyword)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .onSubmit { doSearch() }
                if !state.sKeyword.isEmpty {
                    Button { clearAll() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(state.pal.faint)
                    }
                    .buttonStyle(.plain)
                    .help("清空")
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(state.pal.inputBg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(state.pal.inputStroke, lineWidth: 1))
            Button("搜索") { doSearch() }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(state.sKeyword.trimmingCharacters(in: .whitespaces).isEmpty || state.sIsSearching)
        }
    }

    private var chipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(typeChips.enumerated()), id: \.offset) { _, chip in
                    let on = state.sSelectedType == chip.type
                    let hovered = hoveredChip == chip.label
                    Button {
                        state.sSelectedType = chip.type
                        state.sVisibleCount = 30
                    } label: {
                        Text(chip.label)
                            .font(.system(size: 13))
                            .foregroundColor(on ? .white : state.pal.muted)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(on ? state.pal.accent
                                : (hovered ? state.pal.hoverBg : state.pal.segBg)))
                    }
                    .buttonStyle(.plain)
                    .onHover { hoveredChip = $0 ? chip.label : nil }
                }
            }
        }
    }

    // ------------------------------------------------------------------
    // 结果区：启动中 / 搜索中 / 出错 / 空闲 / 没搜到 / 有结果
    // ------------------------------------------------------------------

    @ViewBuilder
    private var resultsArea: some View {
        if state.sIsSearching {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 4) {
                    Text("正在搜索…")
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.muted)
                    Text("慢的来源会陆续补进缓存，可点刷新查看")
                        .font(.system(size: 12.5))
                        .foregroundColor(state.pal.faint)
                }
            }
            .padding(.vertical, 8)
        } else if engine.status == .starting {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在启动搜索服务…")
                    .font(.system(size: 13.5))
                    .foregroundColor(state.pal.muted)
            }
            .padding(.vertical, 8)
        } else if let err = state.sErrorMessage {
            errorBox(err)
        } else if !state.sHasSearched {
            if let msg = engineFailureMessage {
                errorBox(msg)
            } else {
                emptyView
            }
        } else if filteredResults.isEmpty {
            Text("没搜到，换个关键词试试")
                .font(.system(size: 14))
                .foregroundColor(state.pal.muted)
                .frame(maxWidth: .infinity, minHeight: 200)
        } else {
            LazyVStack(spacing: 12) {
                ForEach(shownResults) { result in
                    resultCard(result)
                }
                if filteredResults.count > state.sVisibleCount {
                    Button("显示更多（还剩 \(filteredResults.count - state.sVisibleCount) 条）") {
                        state.sVisibleCount = filteredResults.count
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .padding(.top, 4)
                }
            }
        }
    }

    /// 出错只有一行灰字 + 重试 / 查看日志，绝不用红字。没输关键词时重试只拉起服务；
    /// 输了关键词就重新搜一次。查看日志打开 Logs/pansou.log（跟设置里那个按钮一样）。
    private func errorBox(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.system(size: 13.5))
                .foregroundColor(state.pal.muted)
            HStack(spacing: 8) {
                Button("重试") {
                    if state.sKeyword.trimmingCharacters(in: .whitespaces).isEmpty {
                        Task { @MainActor in _ = await engine.ensureStarted() }
                    } else {
                        doSearch()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("查看日志") {
                    NSWorkspace.shared.open(LocalStore.panSouLogURL())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 8)
    }

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 56, weight: .light))
                .foregroundColor(state.pal.faint)
            Text("搜点什么")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(state.pal.text)
            Text("比如一部电影、一本书、一个软件的名字")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
            HStack(spacing: 8) {
                ForEach(exampleKeywords, id: \.self) { ex in
                    Button(ex) {
                        state.sKeyword = ex
                        doSearch()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, minHeight: 320)
    }

    // ------------------------------------------------------------------
    // 结果卡片 / 链接行
    // ------------------------------------------------------------------

    private func resultCard(_ result: PanSouSearchResult) -> some View {
        // 展开只认百度链接（v0.5.33，演示页同款）：卡片里没有看得见的百度链接
        // （比如只有夸克）就不给展开箭头，但标题前面留一个跟箭头等宽的空位，
        // 标题才跟有箭头的卡对齐（演示页 .chev-spacer 同款，已实测）。
        // 卡片上不显示文件个数——PanSou 的 /api/search 本来就不给这个数，
        // 个数只能从展开后加载到的列表里数出来，不要为它去调接口。
        // 版式（v0.5.38，真机确认过）：标题行（小三角在标题左边）
        // → 展开的树（紧贴标题下面，是卡片的主要内容）→ 间隔
        // → 简介 → 来源·时间 → 链接行。标题是主要信息，简介、来源、
        // 时间是次要信息、用小字。简介跟标题/树的距离固定 16。
        // 标题、简介、来源·时间左对齐：标题文字在 30（小三角框 20 +
        // 间距 10），简介和来源·时间也从 30 开始；链接行整行在最下面。
        // 小三角每级往右移 36：标题三角在 0、一级三角在 36、二级 72、
        // 三级 108（树整体往右 24，只加在搜索卡的 searchTreeSection 里，
        // 转存页的树没动）；标题文字到一级名字是 60（30→90，一级到二级
        // 还是 36），这个宽度差是树里的行带了文件夹图标、用户已确认过。
        // ShareTreeView 的 indent 仍是 36，搜索页和转存页同一棵树。
        let baiduLink = result.links.first { $0.type == "baidu" && linkVisible($0) }
        let treeKey = baiduLink.map { state.searchTreeKey(url: $0.url, dir: "") }
        let expanded = treeKey.map { state.sTreeExpanded.contains($0) } ?? false
        let hasSnippet = !result.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                if let link = baiduLink, let key = treeKey {
                    Button {
                        state.toggleSearchTree(url: link.url, pwd: link.password, dir: "")
                    } label: {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(state.pal.muted)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(expanded ? "收起文件列表" : "展开文件列表")
                } else {
                    // 没有百度链接就不给箭头，但留一个等宽空位，标题才跟有箭头的卡对齐。
                    Spacer().frame(width: 20)
                }
                Text(result.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .lineLimit(2)
            }
            if let link = baiduLink, let key = treeKey, expanded {
                searchTreeSection(link: link, key: key)
            }
            if hasSnippet {
                Text(result.content)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.muted)
                    .lineLimit(2)
                    .padding(.top, 16)
                    .padding(.leading, 30)
            }
            Text(metaLine(result))
                .font(.system(size: 12))
                .foregroundColor(state.pal.faint)
                .padding(.top, hasSnippet ? 6 : 16)
                .padding(.leading, 30)
            Divider().padding(.top, 10).padding(.leading, 30)
            ForEach(result.links.filter { linkVisible($0) }) { link in
                linkRow(link)
                    .padding(.leading, 30)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle(state.pal, padding: 16)
    }

    /// 卡片里展开的那棵树（v0.5.33）：只做展示、不勾选；点开哪层才去查哪层，
    /// 查过就缓存；死链点开展示一句灰字“链接已失效。”，绝不用红字。
    private func searchTreeSection(link: PanSouLink, key: String) -> some View {
        Group {
            if state.sTreeLoading.contains(key) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在读取…")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.top, 10)
                .padding(.leading, 36)
            } else if let err = state.sTreeError[key] {
                Text(err)
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 10)
                    .padding(.leading, 36)
            } else if let kids = state.sTreeChildren[key] {
                if kids.isEmpty {
                    Text("这个目录是空的。")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                        .padding(.top, 10)
                        .padding(.leading, 36)
                } else {
                    ShareTreeView(
                        rootItems: kids,
                        childrenOf: { dir in state.sTreeChildren[state.searchTreeKey(url: link.url, dir: dir)] },
                        isExpanded: { dir in state.sTreeExpanded.contains(state.searchTreeKey(url: link.url, dir: dir)) },
                        isLoading: { dir in state.sTreeLoading.contains(state.searchTreeKey(url: link.url, dir: dir)) },
                        errorText: { dir in state.sTreeError[state.searchTreeKey(url: link.url, dir: dir)] },
                        checkStateOf: nil,
                        onToggleExpand: { item in state.toggleSearchTree(url: link.url, pwd: link.password, dir: item.path) },
                        onToggleCheck: nil
                    )
                    .padding(.top, 6)
                    .padding(.leading, 24)
                }
            }
        }
    }

    private func metaLine(_ r: PanSouSearchResult) -> String {
        let d = fmtPanSouDate(r.datetime)
        return d.isEmpty ? "来源 \(r.sourceLabel)" : "来源 \(r.sourceLabel) · \(d)"
    }

    private func linkRow(_ link: PanSouLink) -> some View {
        let dead = state.sDeadLinks.contains(link.url)
        let copied = copiedURL == link.url
        return HStack(spacing: 10) {
            Text(panSouTypeName(link.type))
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(state.pal.accent)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(state.pal.accentSoft))
            Text(link.url)
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
                .lineLimit(1)
                .truncationMode(.middle)
            if !link.password.isEmpty {
                Text("提取码：\(link.password)")
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.faint)
            }
            if dead {
                Text("已失效")
                    .font(.system(size: 12))
                    .foregroundColor(state.pal.faint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(state.pal.segBg))
            }
            Spacer()
            if link.type == "baidu" {
                Button("转存") {
                    state.handoffSearchTransfer(url: link.url, pwd: link.password)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(dead)
            }
            Button(copied ? "已复制 ✓" : "复制链接") { copyLink(link) }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(dead)
        }
        .padding(.top, 10)
        .opacity(dead ? 0.55 : 1)
    }

    // ------------------------------------------------------------------
    // 底下状态行
    // ------------------------------------------------------------------

    private var footerLine: some View {
        HStack(spacing: 6) {
            if engine.pluginCount > 0 {
                Text("已启用 \(engine.pluginCount) 个插件")
                Text("·")
                Text("TG：\(tgText)")
            } else {
                Text("搜索服务未启动")
            }
            Spacer()
            if state.sHasSearched {
                Text("共 \(filteredResults.count) 条结果")
            }
        }
        .font(.system(size: 12.5))
        .foregroundColor(state.pal.faint)
    }

    // ------------------------------------------------------------------
    // 动作
    // ------------------------------------------------------------------

    private func doSearch(forceRefresh: Bool = false) {
        let kw = state.sKeyword.trimmingCharacters(in: .whitespaces)
        guard !kw.isEmpty else { return }
        state.sSearchTask?.cancel()
        state.sErrorMessage = nil
        state.sHasSearched = true
        state.sIsSearching = true
        state.sSearchTask = Task { @MainActor in
            do {
                let data = try await engine.search(keyword: kw, forceRefresh: forceRefresh)
                guard !Task.isCancelled else { return }
                state.sResults = data.results
                state.sVisibleCount = 30
                state.sDeadLinks = []
                state.clearSearchTree()
                state.sIsSearching = false
                // 链接有效性在后台验，不挡着先看结果；死的变灰标“已失效”。
                await checkLinks(for: data.results)
            } catch {
                guard !Task.isCancelled else { return }
                state.sIsSearching = false
                state.sResults = []
                state.clearSearchTree()
                if case PanSouError.serviceUnavailable = error, !engine.lastError.isEmpty {
                    // 服务没起来：显示引擎记下的真正原因（启动超时 / 进程秒退 / 端口问题…），
                    // 而不是“搜索服务启动失败”那句通用兜底。
                    state.sErrorMessage = engine.lastError
                } else {
                    state.sErrorMessage = (error as? LocalizedError)?.errorDescription ?? "搜索失败，请重试"
                }
            }
        }
    }

    /// 刷新：重新搜一次（refresh=false）。PanSou 服务端收到新请求时，
    /// 慢的来源会把缓存里补进来的结果带上，所以刷新能看到更多。
    private func refresh() {
        guard state.sHasSearched, !state.sKeyword.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        doSearch(forceRefresh: false)
    }

    /// × 清空：关键词和结果一起清回空闲状态。
    private func clearAll() {
        state.sSearchTask?.cancel()
        state.sSearchTask = nil
        state.sKeyword = ""
        state.sResults = []
        state.clearSearchTree()
        state.sHasSearched = false
        state.sIsSearching = false
        state.sErrorMessage = nil
        state.sDeadLinks = []
        state.sVisibleCount = 30
    }

    private func copyLink(_ link: PanSouLink) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(link.url, forType: .string)
        copiedURL = link.url
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedURL == link.url { copiedURL = nil }
        }
    }

    /// 链接有效性在后台验：一次最多 256 条（服务端上限），只把确认死掉的
    /// （state == "bad"）标出来；验失败就当没验过，不挡结果。
    private func checkLinks(for results: [PanSouSearchResult]) async {
        var items: [PanSouCheckItem] = []
        for r in results {
            for l in r.links {
                items.append(PanSouCheckItem(diskType: l.type, url: l.url, password: l.password))
                if items.count >= 256 { break }
            }
            if items.count >= 256 { break }
        }
        guard !items.isEmpty else { return }
        do {
            let states = try await engine.checkLinks(items)
            var dead: Set<String> = []
            for (url, st) in states where st == "bad" { dead.insert(url) }
            state.sDeadLinks = dead
        } catch {
            // 验链接失败不挡结果：只当没验过，不标失效。
        }
    }

    private func linkVisible(_ link: PanSouLink) -> Bool {
        guard let t = state.sSelectedType else { return true }
        if t == "others" { return !listedTypes.contains(link.type) }
        return link.type == t
    }
}
