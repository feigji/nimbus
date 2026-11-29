import Foundation
import AppKit

let NOTICE_SUMMARY = """
安全须知（摘要）
1. 本应用通过百度官方工具 bdpan 操作你的百度网盘，授权后仅能访问网盘中「我的应用数据 / bdpan」文件夹。
2. 授权信息等同于账号钥匙，请勿在聊天、截图或公开场合泄露，也不要把应用目录中的配置文件发给任何人。
3. 在公共或他人设备上使用后，请在「设置」页退出登录，清除本地授权。
确认即表示你已阅读并同意以上安全须知。
"""

/// 启动日志（落盘取证用）：~/Library/Logs/BdPan/startup.log
func bootLog(_ msg: String) {
    let dir = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/BdPan", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let secs = Int(Date().timeIntervalSince1970)
    let line = "[\(secs)] \(msg)\n"
    let path = dir.appendingPathComponent("startup.log")
    if let h = try? FileHandle(forWritingTo: path) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8) ?? Data())
        try? h.close()
    } else {
        try? line.write(to: path, atomically: true, encoding: .utf8)
    }
}

@MainActor
final class AppState: ObservableObject {
    // 屏幕与引擎
    @Published var screen: Screen = .checking
    @Published var fatalMsg = ""
    @Published var busy: String? = nil
    private var engine: Engine?
    private let engineQueue = DispatchQueue(label: "nimbus.engine", qos: .userInitiated)
    let bootTime = Date()
    private var checkingGeneration = 0

    // 外观
    @Published var theme: ThemeSel = .dark
    @Published var systemDark = true
    var dark: Bool {
        switch theme {
        case .dark: return true
        case .light: return false
        case .system: return systemDark
        }
    }
    var pal: Palette { dark ? Palette.dark : Palette.light }

    // 账号
    @Published var whoami: Any? = nil
    @Published var quotaBd: Any? = nil
    @Published var xQuota: (UInt64, UInt64)? = nil
    @Published var xUinfo: Any? = nil
    @Published var hasToken = false

    // 登录页
    @Published var noticeChecked = false
    @Published var authURL: String? = nil
    @Published var loginMsg = ""

    @Published var page: Page = .dash
    @Published var activity: [(text: String, when: String)] = []

    // 文件页
    @Published var fCur = "/"
    @Published var fBack: [String] = []
    @Published var fFwd: [String] = []
    @Published var fItems: [FileEntry] = []
    @Published var fLoaded = false
    @Published var fSearching = false
    @Published var fSearch = ""
    @Published var fGrid = true
    @Published var fChip: Int64 = -1 // -1 全部；否则 classify 码
    @Published var fSelected: String? = nil // path
    @Published var fMsg = ""
    @Published var renameBuf: String? = nil
    @Published var deleteArmed = false

    @Published var shareModal = ShareModalState()
    @Published var picker = PickerState()
    @Published var contentModal = ContentModalState()

    // 转存页
    @Published var tURL = ""
    @Published var tPwd = ""
    @Published var tSourceDir = ""
    @Published var tItems: [ShareItem] = []
    @Published var tSelected: Set<String> = []
    @Published var tResult = ""
    @Published var tDest = BDPAN_ZONE

    // 回收站
    @Published var rItems: [FileEntry] = []
    @Published var rLoaded = false
    @Published var rMsg = ""
    @Published var rClearArmed = false

    // 设置
    @Published var defaultPeriod: Int64 = 7
    @Published var tokenInput = ""
    @Published var tokenMsg = ""
    @Published var cacheSize: UInt64 = 0
    @Published var logoutArmed = false

    // 性能
    @Published var perfCPU: Double = 0
    @Published var perfMemMB: Double = 0
    @Published var perfCPUHist: [Double] = []
    @Published var perfMemHist: [Double] = []
    @Published var tick = Date()

    var bdCalls: UInt64 { engine?.bdCalls.get() ?? 0 }
    var apiCalls: UInt64 { engine?.apiCalls.get() ?? 0 }

    // -----------------------------------------------------------------------
    // 初始化
    // -----------------------------------------------------------------------

    init() {
        bootLog("process start")
        loadSettings()
        hasToken = LocalStore.loadToken() != nil
        fCur = hasToken ? "/" : BDPAN_ZONE
        try? FileManager.default.createDirectory(
            at: LocalStore.cacheDir(), withIntermediateDirectories: true)
        cacheSize = LocalStore.dirSize(LocalStore.cacheDir())
        startPerfSampler()
        if let bd = locateBdpan() {
            let now = Int(Date().timeIntervalSince1970)
            let sid = "gui-\(now)-\(String(ProcessInfo.processInfo.processIdentifier, radix: 16))"
            engine = Engine(bd: bd, sid: sid)
            armCheckingTimeout()
            send(.whoami, "正在检查登录状态")
        } else {
            screen = .fatal
            fatalMsg = "没有找到 bdpan 程序。请确认应用包完整，或先在本机安装 bdpan 到 ~/.local/bin/。"
            bootLog("bdpan engine not found -> fatal page")
        }
        bootLog("app created")
    }

    /// 兜底：检查登录状态超过 8 秒仍无结果，自动转登录页并说明原因
    private func armCheckingTimeout() {
        checkingGeneration += 1
        let gen = checkingGeneration
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self = self, self.checkingGeneration == gen else { return }
            if self.screen == .checking {
                self.screen = .login
                self.loginMsg = "检查登录状态超时（网络较慢或引擎无响应），已跳过自动检查，可直接登录。"
                bootLog("checking timeout after 8s -> login page")
            }
        }
    }

    // -----------------------------------------------------------------------
    // 设置存取（settings.json，与 Rust 版同格式）
    // -----------------------------------------------------------------------

    private func settingsPath() -> URL {
        LocalStore.appSupportDir().appendingPathComponent("settings.json")
    }

    private func loadSettings() {
        theme = .dark
        defaultPeriod = 7
        guard let raw = try? String(contentsOf: settingsPath(), encoding: .utf8),
              let data = raw.data(using: .utf8),
              let v = try? JSONSerialization.jsonObject(with: data) else { return }
        switch jval(v, "theme") as? String {
        case "light": theme = .light
        case "system": theme = .system
        default: break
        }
        if let p = jnum(jval(v, "period"))?.int64Value, [Int64(0), 1, 7, 30].contains(p) {
            defaultPeriod = p
        }
    }

    func saveSettings() {
        let t: String
        switch theme {
        case .dark: t = "dark"
        case .light: t = "light"
        case .system: t = "system"
        }
        let v: [String: Any] = ["theme": t, "period": NSNumber(value: defaultPeriod)]
        guard let data = try? JSONSerialization.data(withJSONObject: v),
              let s = String(data: data, encoding: .utf8) else { return }
        try? FileManager.default.createDirectory(
            at: LocalStore.appSupportDir(), withIntermediateDirectories: true)
        try? s.write(to: settingsPath(), atomically: true, encoding: .utf8)
    }

    // -----------------------------------------------------------------------
    // 性能采样：每秒用 ps 读本进程 CPU% 与 RSS（与 Rust 版一致）
    // -----------------------------------------------------------------------

    private func startPerfSampler() {
        let pid = ProcessInfo.processInfo.processIdentifier
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            DispatchQueue.global(qos: .utility).async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/ps")
                p.arguments = ["-o", "%cpu=,rss=", "-p", String(pid)]
                let pipe = Pipe()
                p.standardOutput = pipe
                guard (try? p.run()) != nil else { return }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                let s = String(data: data, encoding: .utf8) ?? ""
                let parts = s.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                let cpu = parts.first.flatMap { Double($0) } ?? 0
                let rssKB = parts.dropFirst().first.flatMap { Double($0) } ?? 0
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.perfCPU = cpu
                    self.perfMemMB = rssKB / 1024.0
                    self.perfCPUHist.append(cpu)
                    self.perfMemHist.append(rssKB / 1024.0)
                    if self.perfCPUHist.count > 40 { self.perfCPUHist.removeFirst() }
                    if self.perfMemHist.count > 40 { self.perfMemHist.removeFirst() }
                    self.tick = Date()
                }
            }
        }
    }

    // -----------------------------------------------------------------------
    // 任务发送与结果处理（对应 Rust 的 send/send_force/poll_results）
    // -----------------------------------------------------------------------

    func send(_ job: Job, _ label: String) {
        if busy != nil { return }
        dispatch(job, label)
    }

    /// 强制发送（不看 busy，用于登录确认等串行流程）
    func sendForce(_ job: Job, _ label: String) {
        dispatch(job, label)
    }

    private func dispatch(_ job: Job, _ label: String) {
        guard let engine = engine else { return }
        busy = label
        engineQueue.async { [weak self] in
            let result = engine.execute(job)
            Task { @MainActor [weak self] in
                self?.handle(result)
            }
        }
    }

    func setConfirmed() {
        engine?.confirmed = true
    }

    func logActivity(_ text: String) {
        activity.insert((text, fmtTimeShort(Int64(Date().timeIntervalSince1970))), at: 0)
        if activity.count > 8 { activity.removeLast(activity.count - 8) }
    }

    private func handle(_ result: JobResult) {
        busy = nil
        switch result {
        case .whoami(let r):
            switch r {
            case .success(let v):
                let authed = jstr(v, "authenticated") == "true" || jbool(jval(v, "authenticated"))
                whoami = v
                if authed {
                    let first = screen != .main
                    screen = .main
                    loginMsg = ""
                    if first {
                        send(.quotaBd, "正在查询容量")
                        if hasToken {
                            sendForce(.xUinfo, "正在连接全盘 API")
                        }
                        refreshFiles()
                    }
                } else {
                    screen = .login
                }
            case .failure(let e):
                if screen == .checking { screen = .login }
                loginMsg = "检查登录状态失败：\(e)"
            }
        case .quotaBd(let r):
            if case .success(let v) = r {
                quotaBd = v
                if hasToken {
                    send(.xQuota, "正在查询容量")
                }
            }
        case .loginScript(let r):
            switch r {
            case .success(let raw): handleLoginOutput(raw)
            case .failure(let e): loginMsg = "发起授权失败：\(e)"
            }
        case .logout(let r):
            switch r {
            case .success:
                whoami = nil
                quotaBd = nil
                logoutArmed = false
                authURL = nil
                screen = .checking
                armCheckingTimeout()
                send(.whoami, "正在检查登录状态")
            case .failure(let e):
                logoutArmed = false
                tokenMsg = "退出登录失败：\(e)"
            }
        case .transferList(let r):
            switch r {
            case .success(let v):
                tItems = []
                tSelected = []
                if let items = jarr(jval(v, "items")) {
                    for it in items {
                        tItems.append(ShareItem(
                            fsId: jstr(it, "fs_id"),
                            name: jstr(it, "name"),
                            isDir: jbool(jval(it, "is_dir")),
                            size: ju64(jval(it, "size")),
                            path: jstr(it, "path")
                        ))
                    }
                }
                tResult = tItems.isEmpty
                    ? "这个目录是空的。"
                    : "共 \(tItems.count) 项，勾选后点「转存选中」。"
            case .failure(let e):
                tResult = "浏览失败：\(e)"
            }
        case .transferGo(let r):
            switch r {
            case .success(let msg):
                logActivity("转存：\(msg)")
                tResult = msg
                fLoaded = false
            case .failure(let e):
                tResult = "转存失败：\(e)"
            }
        case .lsBd(let target, let r):
            switch r {
            case .success(let v):
                var items: [FileEntry] = []
                if let arr = jarr(v) {
                    for it in arr {
                        let full = jstr(it, "path")
                        let name = jstr(it, "server_filename")
                        items.append(FileEntry(
                            fsid: jstr(it, "fsid"),
                            name: name,
                            path: full.isEmpty ? joinPath(BDPAN_ZONE, name) : full,
                            isDir: jbool(jval(it, "isdir")),
                            size: ju64(jval(it, "size")),
                            mtime: ji64(jval(it, "server_mtime")),
                            ctime: ji64(jval(it, "server_ctime")),
                            category: 0
                        ))
                    }
                }
                items.sort {
                    if $0.isDir != $1.isDir { return $0.isDir && !$1.isDir }
                    return $0.name < $1.name
                }
                applyList(target, items)
            case .failure(let e):
                fMsg = "加载失败：\(e)"
                picker.msg = "加载失败：\(e)"
                picker.loaded = true
                fLoaded = true
            }
        case .xList(let target, let r):
            switch r {
            case .success(let items):
                applyList(target, items)
            case .failure(let e):
                fMsg = "全盘 API 加载失败：\(e)"
                picker.msg = "加载失败：\(e)"
                picker.loaded = true
                fLoaded = true
            }
        case .xSearch(let r):
            switch r {
            case .success(let items):
                fItems = items
                fLoaded = true
                fSearching = true
                fMsg = items.isEmpty ? "没有搜到匹配的文件。" : ""
            case .failure(let e):
                fMsg = "搜索失败：\(e)"
                fLoaded = true
            }
        case .xUinfo(let r):
            switch r {
            case .success(let v): xUinfo = v
            case .failure(let e): tokenMsg = "全盘 API 连接失败：\(e)"
            }
        case .xQuota(let r):
            if case .success(let q) = r { xQuota = q }
        case .share(let r):
            switch r {
            case .success(let res):
                shareModal.result = res
                shareModal.msg = ""
                logActivity("生成分享：\(shareModal.name)")
            case .failure(let e):
                shareModal.msg = "生成失败：\(e)"
            }
        case .getContent(let r):
            switch r {
            case .success(let v):
                let content = jptr(v, "/data/0/content") as? String
                contentModal.text = content
                    ?? "（暂未取到正文：文档可能正在解析，或格式暂不支持直接读取，请稍后再试。）"
            case .failure(let e):
                contentModal.text = "读取正文失败：\(e)"
            }
        case .fileOp(let tag, let r):
            switch r {
            case .success(let msg):
                logActivity(msg)
                switch tag {
                case "rename", "move", "delete":
                    fMsg = msg
                    renameBuf = nil
                    deleteArmed = false
                    fSelected = nil
                    refreshFiles()
                case "restore", "recycle_delete", "recycle_clear":
                    rMsg = msg
                    rClearArmed = false
                    rLoaded = false
                    send(.xRecycleList, "正在加载回收站")
                default: break
                }
            case .failure(let e):
                if ["restore", "recycle_delete", "recycle_clear"].contains(tag) {
                    rMsg = "操作失败：\(e)"
                } else {
                    fMsg = "操作失败：\(e)"
                }
            }
        case .xRecycleList(let r):
            switch r {
            case .success(let items):
                rItems = items
                rLoaded = true
            case .failure(let e):
                rMsg = "回收站加载失败：\(e)"
                rLoaded = true
            }
        case .tokenCheck(let r):
            switch r {
            case .success(let v):
                hasToken = true
                xUinfo = v
                tokenMsg = "全盘 API 授权成功，已连接。"
                tokenInput = ""
                fCur = "/"
                fBack = []
                fFwd = []
                refreshFiles()
                send(.xQuota, "正在查询容量")
            case .failure(let e):
                tokenMsg = "授权校验失败：\(e)"
            }
        case .tokenCleared:
            hasToken = false
            xUinfo = nil
            xQuota = nil
            tokenMsg = "已清除全盘 API 授权。"
            fCur = BDPAN_ZONE
            fBack = []
            fFwd = []
            refreshFiles()
        }
    }

    private func applyList(_ target: ListTarget, _ items: [FileEntry]) {
        switch target {
        case .files:
            fItems = items
            fLoaded = true
            fMsg = ""
        case .picker:
            picker.dirs = items.filter { $0.isDir }
            picker.loaded = true
            picker.msg = ""
        }
    }

    private func handleLoginOutput(_ raw: String) {
        var parsed: Any? = nil
        if let data = raw.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8) {
            parsed = try? JSONSerialization.jsonObject(with: data)
        }
        if parsed == nil, let start = raw.firstIndex(of: "{") {
            let sub = String(raw[start...])
            if let data = sub.data(using: .utf8) {
                parsed = try? JSONSerialization.jsonObject(with: data)
            }
        }
        guard let v = parsed else {
            loginMsg = "登录脚本返回内容无法解析，请重试。"
            return
        }
        let status = jptr(v, "/data/status") as? String ?? ""
        if status == "authenticated" {
            sendForce(.whoami, "正在确认登录状态")
            return
        }
        if let url = jptr(v, "/data/auth_url") as? String, !url.isEmpty {
            authURL = url
            openURL(url)
            loginMsg = "已打开授权页面，请在浏览器中完成授权，然后点下方「我已授权，完成登录」。"
            return
        }
        let msg = (jptr(v, "/data/message") as? String)
            ?? (jval(v, "error") as? String)
            ?? "尚未完成授权，请在浏览器授权后重试。"
        loginMsg = msg
    }

    func openURL(_ s: String) {
        if let u = URL(string: s) {
            NSWorkspace.shared.open(u)
        }
    }

    // -----------------------------------------------------------------------
    // 文件导航（对应 Rust 的 load_dir/navigate_to/nav_back/nav_fwd/nav_up）
    // -----------------------------------------------------------------------

    func tokenMode() -> Bool { hasToken }

    func loadDir(_ target: ListTarget) {
        let cur = target == .picker ? picker.cur : fCur
        if tokenMode() {
            send(.xList(dir: cur, target: target), "正在加载文件列表")
        } else {
            var rel = cur.dropPrefix(BDPAN_ZONE) ?? ""
            while rel.hasPrefix("/") { rel.removeFirst() }
            send(.lsBd(dir: rel, target: target), "正在加载文件列表")
        }
    }

    func navigateTo(_ path: String) {
        if path == fCur { return }
        let old = fCur
        fCur = path
        fBack.append(old)
        fFwd = []
        fSelected = nil
        renameBuf = nil
        deleteArmed = false
        fSearching = false
        fLoaded = false
        loadDir(.files)
    }

    func navBack() {
        guard let p = fBack.popLast() else { return }
        fFwd.append(fCur)
        fCur = p
        fSelected = nil
        fLoaded = false
        fSearching = false
        loadDir(.files)
    }

    func navFwd() {
        guard let p = fFwd.popLast() else { return }
        fBack.append(fCur)
        fCur = p
        fSelected = nil
        fLoaded = false
        fSearching = false
        loadDir(.files)
    }

    func navUp() {
        let floor = tokenMode() ? "/" : BDPAN_ZONE
        if fCur != floor {
            var parent = parentPath(fCur)
            if !tokenMode() && !parent.hasPrefix(BDPAN_ZONE) {
                parent = BDPAN_ZONE
            }
            navigateTo(parent)
        }
    }

    func refreshFiles() {
        fLoaded = false
        fSearching = false
        loadDir(.files)
    }

    func selectedEntry() -> FileEntry? {
        guard let p = fSelected else { return nil }
        return fItems.first { $0.path == p }
    }

    func filteredItems() -> [FileEntry] {
        var items = fItems
        if fChip >= 0 {
            items = items.filter { $0.isDir || classify(name: $0.name, category: $0.category, isDir: false) == fChip }
        }
        if !fSearching && !fSearch.isEmpty {
            let key = fSearch.lowercased()
            items = items.filter { $0.name.lowercased().contains(key) }
        }
        return items
    }

    /// 侧边栏切页（带 Rust 版的联动触发）
    func gotoPage(_ pg: Page) {
        page = pg
        switch pg {
        case .recycle:
            if !rLoaded && hasToken {
                send(.xRecycleList, "正在加载回收站")
            }
        case .files:
            if !fLoaded { refreshFiles() }
        case .dash:
            if quotaBd == nil {
                send(.quotaBd, "正在查询容量")
            }
        default:
            break
        }
    }

    func storageNumbers() -> (UInt64, UInt64)? {
        if let q = xQuota { return q }
        guard let q = quotaBd else { return nil }
        let total = ju64(jptr(q, "/data/total"))
        let used = ju64(jptr(q, "/data/used"))
        return total > 0 ? (total, used) : nil
    }

    var whoamiAuthed: Bool {
        guard let w = whoami else { return false }
        return jstr(w, "authenticated") == "true" || jbool(jval(w, "authenticated"))
    }

    var username: String {
        guard let w = whoami else { return "" }
        return jstr(w, "username")
    }

    var isSvip: Bool {
        guard let w = whoami else { return false }
        return jbool(jval(w, "is_svip"))
    }

    var apiName: String {
        guard let v = xUinfo else { return "" }
        return jval(v, "baidu_name") as? String ?? ""
    }
}
