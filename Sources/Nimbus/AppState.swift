import Foundation
import AppKit
import Combine
import Darwin // 性能采样用 Mach task_info（进程内取数，不起 ps 子进程）

/// 转存结果行（v0.5.20）：一行文字 + 右边一个点按即清空的按钮。
/// success 带转存成功的文件数；failure 带原因（v0.5.34 起：之前原因直接
/// 丢掉、页面只写“转存失败”，查不出是哪一步出的错，现在把原因写出来）。
enum TransferOutcome: Equatable {
    case none, transferring, success(count: Int), failure(String)
}

/// 一次 transferList 发往哪里（v0.5.33）：搜索树某节点，还是转存树某目录
/// （"" = 转存页根目录）。结果里不带发往哪里的信息，AppState 靠它分流。
enum ShareListDest: Equatable {
    case search(key: String)
    case transfer(dir: String)
}

let NOTICE_SUMMARY = """
安全须知（摘要）
1. 本应用通过百度官方工具 bdpan 操作你的百度网盘，授权后仅能访问网盘中「我的应用数据 / bdpan」文件夹。
2. 授权信息等同于账号钥匙，请勿在聊天、截图或公开场合泄露，也不要把应用目录中的配置文件发给任何人。
3. 在公共或他人设备上使用后，请在「设置」页退出登录，清除本地授权。
确认即表示你已阅读并同意以上安全须知。
"""

/// 启动日志（落盘取证用）：~/Library/Application Support/Nimbus/Logs/startup.log
/// Nimbus 自己写的所有文件都在该根目录下，见 LocalStore。
func bootLog(_ msg: String) {
    let dir = LocalStore.logsDir()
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

/// 登录页两步（v0.5.40）：auth = 浏览器授权，token = 粘贴 Token。
enum LoginStep { case auth, token }

@MainActor
final class AppState: ObservableObject {
    /// 诊断用的时分秒格式（回收站 rDiag 的“查询于 HH:mm:ss”）。
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // 屏幕与引擎
    @Published var screen: Screen = .checking
    @Published var fatalMsg = ""
    @Published var busy: String? = nil
    private var engine: Engine?
    private let engineQueue = DispatchQueue(label: "nimbus.engine", qos: .userInitiated)
    /// 正在等结果的那次 transferList 发往哪里（v0.5.33）。send 一次只跑
    /// 一个任务（busy 门控），handle 在主线程同步消费、用完即清，不会串到
    /// 别的请求上；为 nil 时走转存页根目录的老路（tItems）。
    private var pendingListDest: ShareListDest?
    /// 点展开时正忙、先排队的分享列表请求；handle() 尾巴上 busy 空了就发下一个。
    private var queuedListReqs: [(dest: ShareListDest, url: String, pwd: String, dir: String)] = []
    let bootTime = Date()
    private var checkingGeneration = 0

    // 外观
    @Published var theme: ThemeSel = .dark
    @Published var systemDark = true
    var dark: Bool {
        switch theme {
        case .dark: return true
        case .light: return false
        // 透明主题跟随系统定深浅（字是白是黑看系统），透不透看调色板：
        // 桌面壁纸深浅不定，跟系统走最不容易把字淹没。
        case .transparent: return systemDark
        }
    }
    /// 透明主题用透明调色板（卡片/侧边栏半透明，桌面靠毛玻璃透上来），
    /// 其余主题用原来的深/浅调色板。
    var pal: Palette {
        if theme == .transparent {
            return dark ? Palette.transparentDark : Palette.transparentLight
        }
        return dark ? Palette.dark : Palette.light
    }

    // 账号
    @Published var whoami: Any? = nil
    @Published var quotaBd: Any? = nil
    @Published var xQuota: (UInt64, UInt64)? = nil
    /// 容量查询失败原因（两种来源都失败时才有值；成功即清掉）。
    /// Dashboard 据此显示具体错误 + “重新读取”，不再无限显示“容量读取中…”。
    @Published var quotaError: String? = nil
    /// 最近一次全盘 API quota 的失败原文（仅作兜底失败时的合并提示用，不直接展示）。
    private var lastXQuotaError: String? = nil
    /// 容量重试是否已排队：refreshQuota 在 busy 时被丢掉后 2 秒重试一次，
    /// 防止“忙时丢请求、之后再也没人补发”导致容量一直读不出来；
    /// 该标志保证同一时间最多一个重试在排队。
    private var quotaRetryPending = false
    @Published var xUinfo: Any? = nil
    @Published var hasToken = false

    // 登录页
    /// 安全须知弹窗是否打开（登录页底部小字“安全须知”点开看全文，不阻断登录）。
    @Published var noticeOpen = false
    @Published var authURL: String? = nil
    @Published var loginMsg = ""
    /// 授权轮询是否在跑：打开浏览器后每 2 秒 whoami 一次，最多 5 分钟。
    /// LoginView 据此显示稳定的“正在等待授权…”行，不被 busy 标签闪烁打扰。
    var authPollActive = false
    /// 轮询代次：start/stop 时 +1，旧循环下一次醒来发现代次变了就退出，
    /// 保证同一时间最多一个轮询循环在跑。
    private var authPollGeneration = 0
    /// 登录页当前步（v0.5.40 两步登录）：auth = 浏览器授权，token = 粘贴 Token。
    @Published var loginStep: LoginStep = .auth
    /// 第一步授权成功态：绿勾 + “授权成功，正在进入下一步…”（1.3 秒后切第二步）。
    @Published var loginAuthed = false
    /// 第二步 Token 保存成功态：绿勾 + “Token 已保存，正在进入…”（1.3 秒后进主界面）。
    @Published var loginTokenSaved = false
    /// 第二步 Token 校验失败文案（灰字显示在登录页；设置页仍用 tokenMsg）。
    @Published var loginTokenError = ""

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
    @Published var fSelected: Set<String> = [] // 选中路径集合（单选 / Shift 区间多选）
    @Published var fAnchor: String? = nil // Shift 区间锚点（路径）
    /// 文件页进/出目录方向：+1 进下一层（从右滑入），-1 回上一级（从左滑入）
    @Published var fNavDir = 1
    @Published var fMsg = ""
    @Published var renameBuf: String? = nil
    @Published var deleteArmed = false

    // 新建文件夹弹窗
    @Published var newFolderOpen = false
    @Published var newFolderName = ""
    // 详情弹窗（v7 detail-modal：单选详情 / 多选汇总）
    @Published var detailModal = DetailModalState()

    @Published var shareModal = ShareModalState()
    @Published var picker = PickerState()
    @Published var contentModal = ContentModalState()

    /// 是否有任何弹窗打开（8 个弹窗共用，与 ModalsOverlay.anyOpen 同一套
    /// 判定）。v0.5.15：文件列表的空白点按在弹窗打开时要让路——点空白处
    /// 该关弹窗，不该清选中；见 FilesView 两处 onTapGesture 的守卫。
    var anyModalOpen: Bool {
        shareModal.open || picker.open || contentModal.open
            || newFolderOpen || detailModal.open || noticeOpen
            || renameBuf != nil || deleteArmed
    }
    // 转存页
    @Published var tURL = ""
    @Published var tPwd = ""
    @Published var tItems: [ShareItem] = []
    @Published var tSelected: Set<String> = []
    /// 转存树（v0.5.33）：根目录仍是 tItems；子目录按需加载、缓存在这里，
    /// key = 分享内目录 path（"" = 根目录）。展开、加载中、加载失败都在这里，
    /// 切到别的页面再回来、树的状态不丢（跟搜索页 v0.5.32 那套规矩一样）。
    @Published var tTreeChildren: [String: [ShareItem]] = [:]
    @Published var tTreeExpanded: Set<String> = []
    @Published var tTreeLoading: Set<String> = []
    @Published var tTreeError: [String: String] = [:]
    /// 上一次自动加载过的链接：避免同一条链接反复触发（原来在
    /// TransferView 的 @State，v0.5.33 挪到这里——交接也要写它，
    /// 不然交接后转存页的防抖认不出这条链接已经加载过、会重复发一次）。
    var tLastAutoLoadedURL = ""
    /// 转存结果行（v0.5.20）：成功只一行“已存入 N 个文件”+ OK，失败只一行
    /// “转存失败：原因”+ Clear，都由用户点按清空整页；转存中显示“正在转存…”。
    /// 没有任务卡、没有进度条、没有历史。失败一律中性灰，绝不用红字。
    @Published var tOutcome: TransferOutcome = .none
    /// 转存是否已进入“等百度落盘”阶段（v0.5.34）：Engine 的 onTransferWaiting
    /// 回调置起，job 结束（成功/失败）或整页清空时清掉；转存页据此把
    /// “正在转存…”换成“正在等百度转存完成…”。
    @Published var tTransferWaiting = false
    /// 分享列表状态行（目录空 / 浏览失败）：中性灰小字，显示在文件树位置。
    @Published var tListMsg = ""
    /// 存入位置常用预设（settings.json 的 destPresets；v0.5.21 起不自带
    /// 默认值，用户没建过就是空数组，存入位置一开始只有“手动选择”）。
    @Published var tDestPresets: [DestPreset] = []
    /// 当前存入位置：空 = 默认不选中任何文件夹（v0.5.21）；用户点了常用
    /// 预设或用手动选择挑了文件夹后才有值。空着转存时文件先落 bdpan 区，
    /// 见 Engine.doTransfer（dest 为空与 bdpan 区同等处理）。
    @Published var tDest = ""
    /// 新建 / 编辑常用位置的草稿（v0.5.23，见 Models.PresetEditorState）：
    /// 点“新建常用位置”在管理面板里原地展开一张卡片（不是弹窗），草稿只
    /// 在点保存时写回 tDestPresets。卡片开合是 TransferView 的本地状态。
    @Published var presetEditor = PresetEditorState()

    // 搜索页（v0.5.32）：搜索页的状态存在这里而不是 SearchView 的 @State，
    // 跟转存页（tURL/tItems）一个规矩——切到别的页面再回来，关键词、
    // 结果、筛选、报错都还在，不会清空。搜一半切走再回来也一样：进行中
    // 的那次搜索由 sSearchTask 接着跑完、结果写回来，不会重搜一次。
    @Published var sKeyword = ""
    @Published var sSelectedType: String? = nil // nil = 全部
    @Published var sResults: [PanSouSearchResult] = []
    @Published var sIsSearching = false
    @Published var sHasSearched = false
    @Published var sErrorMessage: String? = nil
    @Published var sVisibleCount = 30
    @Published var sDeadLinks: Set<String> = []
    @Published var sSearchTask: Task<Void, Never>? = nil
    /// 搜索页展开树（v0.5.33）：只做展示、不勾选。key = 链接 URL + "\n" +
    /// 分享内目录 path；children 是已加载到的子项（缓存，收起再展开不重查），
    /// loading 是正在加载的目录，error 是加载失败的文案（死链是“链接已失效。”，
    /// 灰字），expanded 是已展开的目录。卡片上不显示文件个数——PanSou 的
    /// /api/search 本来就不给这个数，个数只能从展开后加载到的列表里数出来。
    @Published var sTreeChildren: [String: [ShareItem]] = [:]
    @Published var sTreeLoading: Set<String> = []
    @Published var sTreeError: [String: String] = [:]
    @Published var sTreeExpanded: Set<String> = []

    // 回收站
    @Published var rItems: [FileEntry] = []
    @Published var rLoaded = false
    @Published var rMsg = ""
    /// 回收站最近一次查询的原样诊断（接口返回的键名与条数 + 查询时间，
    /// 见 XpanClient.recycleList）：直接显示在回收站页上，省得再猜是
    /// “没请求”“请求失败”还是“服务器真说 0 条”。
    @Published var rDiag = ""
    @Published var rClearArmed = false

    // 设置
    @Published var defaultPeriod: Int64 = 7
    @Published var tokenInput = ""
    @Published var tokenMsg = ""
    /// 数据目录总大小（Cache + Logs + Transfers，设置页显示用）。
    @Published var dataSize: UInt64 = 0
    @Published var logoutArmed = false
    /// 窗口透明度 0...0.6（默认 0 = 纯白实底，0.6 = 很透），存 settings.json 的 windowTransparency。
    /// v0.5.12 替代旧“毛玻璃程度”（glassLevel 0.3...1.0）：背景不透明度约等于 1 减透明度，
    /// 0% 时关掉透桌面的毛玻璃层、背景真正实底；60% 时背景只剩约 40% 不透明，超出老滑杆范围。
    @Published var windowTransparency: Double = 0
    /// 记住窗口位置（UserDefaults "rememberWindowPosition"，默认开）
    @Published var rememberWindowPosition: Bool = true

    // 性能
    @Published var perfCPU: Double = 0
    @Published var perfMemMB: Double = 0
    /// 全部进程内存合计（MB）：主进程 phys_footprint + 全部子进程 RSS，
    /// 共享内存不重复计。子进程明细见 sampleChildrenMemory 的注释。
    @Published var perfTotalMemMB: Double = 0
    /// 活着的 bdpan 子进程内存（MB）；没有 bdpan 子进程时为 nil。
    @Published var bdpanChildMemMB: Double? = nil
    @Published var perfCPUHist: [Double] = []
    @Published var perfMemHist: [Double] = []
    @Published var tick = Date()

    /// 传输引擎（下载）：全 App 唯一实例，文件页 / 传输页 / 性能页共用。
    /// 不走 send() 串行队列，引擎自带 TaskGroup + URLSession。
    let transferEngine = TransferEngine()
    /// 上传引擎（官方上传方式）：与 transferEngine 镜像，全 App 唯一实例。
    /// 待 UploadEngine.swift 落地后联调（见 uploadFiles 的注释）。
    let uploadEngine = UploadEngine()
    /// PanSou 搜索服务引擎（v0.5.28）：全 App 唯一实例，搜索页 / 性能页共用。
    /// 只在搜索页第一次用时启动子进程，不开机就跑；闲置约 10 分钟自动停掉。
    let panSouEngine = PanSouEngine()
    /// 搜索代理（v0.5.28，设置里“搜索”一节填）：只在 PanSou 子进程启动时
    /// 进环境变量，改了要下次启动才生效；空着就是不走代理。
    @Published var panSouProxy: String = ""
    /// 上传设置：单文件同时上传的分片数（1...8，默认 4）。
    /// 分片大小不再手动设，按文件自动定（见 UploadEngine.blockSize，
    /// 照 baidunetgo：<8GB → 4MB、8–32GB → 16MB、≥32GB → 64MB）。
    @Published var uploadParallelism: Int = 4
    /// 下载设置：单文件并发（2/4/8/12/16，默认 4——实测 4 与 12 速度相同，
    /// 再多反而慢）、大文件分片 MB（1/2/4/8，默认 4）。
    @Published var downloadParallelism: Int = 4
    @Published var downloadChunkSizeMB: Int = 4
    /// 已进入 done 的上传任务 id（上传完成检测用，避免同一任务重复触发首页刷新）。
    private var seenUploadDoneIds: Set<UUID> = []
    private var cancellables = Set<AnyCancellable>()
    /// 文件操作成功后待刷新的首页（下一轮文件列表回来后立即刷，不等 30 秒定时器）
    private var dashRefreshPending = false
    private var accountRefreshPending = false

    var bdCalls: UInt64 { engine?.bdCalls.get() ?? 0 }
    var apiCalls: UInt64 { engine?.apiCalls.get() ?? 0 }

    // -----------------------------------------------------------------------
    // 初始化
    // -----------------------------------------------------------------------

    init() {
        // 一次性迁移先行：旧位置的 token/settings/缓存/日志搬到新根目录，
        // 再写启动日志、读设置（两者都已指向新位置）。
        LocalStore.migrateLegacyData()
        bootLog("process start")
        loadSettings()
        // 搜索代理同步进 PanSou 引擎（saveSettings 里每次存设置时也会同步一次）。
        panSouEngine.proxy = panSouProxy
        // PanSou 引擎的状态变化要能刷新所有订阅 AppState 的视图（搜索页 / 性能页）。
        panSouEngine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        rememberWindowPosition = UserDefaults.standard.object(forKey: "rememberWindowPosition") as? Bool ?? true
        // 传输引擎的任务变化要能刷新所有订阅 AppState 的视图（传输页任务卡等）。
        transferEngine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        // 上传引擎同理：任务变化转发给 AppState，传输页 / 性能页随之刷新。
        uploadEngine.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &cancellables)
        // 上传任务完成时也触发现有首页刷新机制（与文件操作成功后一致）：
        // 检测到任务首次进入 done 即置 dashRefreshPending 并刷新文件列表，
        // 列表回来后 applyList 按现有逻辑刷 quota，不另起定时器。
        // 注意：$tasks 在任务变化后才发出（objectWillChange 在变化前发出，
        // 故不能用它做完成检测）；若上传完成时 send() 正忙，refreshFiles
        // 的请求会被丢弃，但 dashRefreshPending 仍保留，下次列表回来时
        // 仍会刷 quota。
        uploadEngine.$tasks.sink { [weak self] tasks in
            // 经 Task 回主线程：Combine 的 sink 闭包不保证带 @MainActor 隔离，
            // 在严格并发下直接碰 self 的 @MainActor 状态可能编译失败。
            Task { @MainActor [weak self] in
                guard let self else { return }
                let doneIds = Set(tasks.filter { $0.status == .done }.map { $0.id })
                let newlyDone = doneIds.subtracting(self.seenUploadDoneIds)
                self.seenUploadDoneIds = doneIds
                if !newlyDone.isEmpty {
                    self.dashRefreshPending = true
                    self.refreshFiles()
                }
            }
        }.store(in: &cancellables)
        hasToken = LocalStore.loadToken() != nil
        fCur = hasToken ? "/" : BDPAN_ZONE
        LocalStore.ensureDataDirs()
        // v0.5.26：流媒体播放已移除——首次启动删掉旧的播放缓存目录
        // （StreamCache/，只是缓存，可达 GB 级）；其他数据目录不动。
        LocalStore.removeStreamCacheDir()
        dataSize = LocalStore.dataSize()
        startPerfSampler()
        if let bd = locateBdpan() {
            let now = Int(Date().timeIntervalSince1970)
            let sid = "gui-\(now)-\(String(ProcessInfo.processInfo.processIdentifier, radix: 16))"
            let eng = Engine(bd: bd, sid: sid)
            eng.onTransferWaiting = { [weak self] in
                Task { @MainActor [weak self] in self?.tTransferWaiting = true }
            }
            engine = eng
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
                self.loginStep = .auth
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
        windowTransparency = 0
        guard let raw = try? String(contentsOf: settingsPath(), encoding: .utf8),
              let data = raw.data(using: .utf8),
              let v = try? JSONSerialization.jsonObject(with: data) else { return }
        switch jval(v, "theme") as? String {
        case "light": theme = .light
        case "transparent": theme = .transparent
        // "system" 是已去掉的旧选项，老 settings.json 里有它时回落到深色。
        default: break
        }
        if let p = jnum(jval(v, "period"))?.int64Value, [Int64(0), 1, 7, 30].contains(p) {
            defaultPeriod = p
        }
        // 窗口透明度（新键；老 settings.json 没有时，看有没有旧 "glass" 键，
        // 有则按旧公式一次性换算：透明度 = 1 - 0.9*(0.55+0.45*glass)，夹到 0...0.6；
        // 旧默认 0.65 换算后约 0.24。两个键都在时新键优先。）
        if let t = jnum(jval(v, "windowTransparency"))?.doubleValue, t >= 0, t <= 0.6 {
            windowTransparency = t
        } else if let g = jnum(jval(v, "glass"))?.doubleValue, g >= 0.3, g <= 1.0 {
            windowTransparency = min(max(1 - 0.9 * (0.55 + 0.45 * g), 0), 0.6)
        }
        // 上传设置（新键；老 settings.json 没有时保持默认值 4）。
        if let p = jnum(jval(v, "uploadParallelism"))?.intValue {
            uploadParallelism = min(max(p, 1), 8)
        }
        // 下载设置（新键；老 settings.json 没有时保持默认值 4/4）。
        if let p = jnum(jval(v, "downloadParallelism"))?.intValue, [2, 4, 8, 12, 16].contains(p) {
            downloadParallelism = p
        }
        if let c = jnum(jval(v, "downloadChunkSizeMB"))?.intValue, [1, 2, 4, 8].contains(c) {
            downloadChunkSizeMB = c
        }
        // 搜索代理（v0.5.28 新键；老 settings.json 没有时保持空 = 不走代理）。
        panSouProxy = jstr(v, "panSouProxy")
        // 转存常用存入位置（v0.5.20 新键，v0.5.21 改成不自带默认值）：
        // 没有这个键就是用户还没建过，存入位置一开始只有“手动选择”；
        // 有但为空数组就是用户全删光了，同样不补默认。
        // v0.5.21 一次性迁移：v0.5.20 自带的音乐/视频是写死的默认值，
        // 不是用户建的——加载时把与之名字、路径、图标完全一致的去掉，
        // 用户自己建的位置（名字或路径不同）不受影响。
        if let arr = jarr(jval(v, "destPresets")) {
            var loaded: [DestPreset] = []
            for it in arr {
                let name = jstr(it, "name"), path = jstr(it, "path")
                guard !name.isEmpty, !path.isEmpty else { continue }
                let id = jstr(it, "id")
                let icon = jstr(it, "icon")
                loaded.append(DestPreset(id: id.isEmpty ? UUID().uuidString : id,
                                         name: name, path: path,
                                         icon: icon.isEmpty ? "folder" : icon))
            }
            let shipped: [(String, String, String)] = [
                ("音乐", "/我的资源/音乐", "music.note"),
                ("视频", "/我的资源/视频", "film"),
            ]
            tDestPresets = loaded.filter { p in
                !shipped.contains { $0 == (p.name, p.path, p.icon) }
            }
        }
    }

    func saveSettings() {
        let t: String
        switch theme {
        case .dark: t = "dark"
        case .light: t = "light"
        case .transparent: t = "transparent"
        }
        let v: [String: Any] = ["theme": t, "period": NSNumber(value: defaultPeriod),
                                "windowTransparency": NSNumber(value: windowTransparency),
                                "uploadParallelism": NSNumber(value: uploadParallelism),
                                "downloadParallelism": NSNumber(value: downloadParallelism),
                                "downloadChunkSizeMB": NSNumber(value: downloadChunkSizeMB),
                                "panSouProxy": panSouProxy,
                                "destPresets": tDestPresets.map {
                                    ["id": $0.id, "name": $0.name, "path": $0.path, "icon": $0.icon]
                                }]
        guard let data = try? JSONSerialization.data(withJSONObject: v),
              let s = String(data: data, encoding: .utf8) else { return }
        try? FileManager.default.createDirectory(
            at: LocalStore.appSupportDir(), withIntermediateDirectories: true)
        try? s.write(to: settingsPath(), atomically: true, encoding: .utf8)
        // 代理同步进 PanSou 引擎：只在子进程下次启动时生效，跑着的进程不变。
        panSouEngine.proxy = panSouProxy
    }

    func saveRememberWindowPosition() {
        UserDefaults.standard.set(rememberWindowPosition, forKey: "rememberWindowPosition")
    }

    // -----------------------------------------------------------------------
    // 性能采样：每 1.2 秒进程内用 Mach task_info 读本进程 CPU% 与内存，
    // 不再每 1.2 秒起一个 ps 子进程（与 Rust 版的 ps 做法比：少一次
    // fork/exec + 管道往返；采样间隔与发布字段名不变，PerfView 不用改）。
    // 口径说明（用户 2026-11-29 反馈：性能页 200+MB，活动监视器才 100+MB）：
    // - 内存：TASK_VM_INFO 的 phys_footprint（物理占用），与活动监视器
    //   “内存”列同一口径。旧版用 TASK_BASIC_INFO 的 resident_size（常驻
    //   内存），把 dyld 共享缓存、各 framework 的共享页全额算进本进程；
    //   phys_footprint 把共享内存按份摊/不重复计，只算本进程真正独占的
    //   部分。SwiftUI 应用共享库多，resident_size 比 phys_footprint
    //   大一倍左右是正常的——口径不同，不是漏报，也不是内存泄漏。
    //   峰值（perfMemHist 的最大值、曲线上沿）与本值同口径，都是
    //   phys_footprint。
    // - CPU：TASK_BASIC_INFO 里的 user_time + system_time 是本进程累计
    //   消耗的 CPU 秒数（task_vm_info 里没有时间字段，所以 CPU 仍从
    //   BASIC 取），两次采样差值 / 墙钟间隔 × 100 = 1.2 秒区间平均
    //   %CPU；ps 的 %CPU 是衰减平均值，口径不同——稳态下两者一致，
    //   CPU 突增/突降后的 1~2 个采样内会有差异。多线程时可超过
    //   100%（与 ps 一致：按单核折算，不除以核数）。
    // -----------------------------------------------------------------------

    /// 进程内采样：Mach task_info，一次取 CPU 累计秒数（TASK_BASIC_INFO）
    /// 与物理占用内存（TASK_VM_INFO 的 phys_footprint，与活动监视器同口径）。
    /// 失败（正常情况下不会）返回 nil，调用方跳过本次采样、保留上次显示值。
    /// nonisolated：纯 Mach 系统调用，不碰任何 actor 状态；调用方是 Timer
    /// 闭包（同步 nonisolated 上下文），否则 Swift 6 语言模式下报错。
    nonisolated private static func sampleProcessUsage() -> (cpuTotal: Double, memBytes: UInt64)? {
        // CPU 时间：task_vm_info 里没有累计时间字段，从 BASIC 取。
        var basic = task_basic_info_data_t()
        var basicCount = mach_msg_type_number_t(
            MemoryLayout<task_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let krBasic = withUnsafeMutablePointer(to: &basic) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(basicCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_BASIC_INFO), $0, &basicCount)
            }
        }
        guard krBasic == KERN_SUCCESS else { return nil }
        // 内存：phys_footprint（物理占用），与活动监视器“内存”列同一口径；
        // 不要用 resident_size——它把共享页全额计入，会比活动监视器大一倍左右。
        var vm = task_vm_info_data_t()
        var vmCount = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let krVM = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &vmCount)
            }
        }
        guard krVM == KERN_SUCCESS else { return nil }
        let cpu = Double(basic.user_time.seconds) + Double(basic.user_time.microseconds) / 1_000_000
            + Double(basic.system_time.seconds) + Double(basic.system_time.microseconds) / 1_000_000
        return (cpu, UInt64(vm.phys_footprint))
    }

    /// 全部子进程内存：用 libproc 在进程内枚举全部后代进程（不另起 ps 子进程），
    /// 逐个读 RSS（proc_pidinfo PROC_PIDTASKINFO）加起来。递归枚举，不只看
    /// 直接子进程——login.sh（bash）下面还会再起一个 bdpan，只看直接子进程
    /// 会漏掉它；PanSou、bdpan、bash 等所有后代都在内，一个不漏。
    /// 注意口径：子进程读不到 phys_footprint——task_for_pid 要
    /// task_for_pid-allow 权限，ad-hoc 签名没有（PanSouEngine 的 ps 采样
    /// 注释里也写了这点）——所以子进程这部分是 RSS，不是 phys_footprint。
    /// Go 写的子进程（bdpan、PanSou）几乎不共享系统库，RSS 与 phys_footprint
    /// 只差几 MB；总数 = 主进程 phys_footprint + 各子进程 RSS，共享内存
    /// 不重复计。返回（全部子进程 RSS 字节数，活着的 bdpan 子进程 RSS 字节
    /// 数，没有时 nil）。
    nonisolated private static func sampleChildrenMemory() -> (totalBytes: UInt64, bdpanBytes: UInt64?) {
        var total: UInt64 = 0
        var bdpan: UInt64? = nil
        var queue: [pid_t] = [getpid()]
        var seen: Set<pid_t> = [getpid()]
        var index = 0
        // 防御上限：后代进程数异常多时不无限枚举。
        while index < queue.count && seen.count < 512 {
            let pid = queue[index]
            index += 1
            var children = [pid_t](repeating: 0, count: 64)
            let count = children.withUnsafeMutableBufferPointer { buf in
                proc_listchildpids(pid, buf.baseAddress,
                                   Int32(buf.count * MemoryLayout<pid_t>.size))
            }
            guard count > 0 else { continue }
            for i in 0..<Int(count) {
                let child = children[i]
                guard !seen.contains(child) else { continue }
                seen.insert(child)
                queue.append(child)
                var info = proc_taskinfo()
                let got = proc_pidinfo(child, PROC_PIDTASKINFO, 0, &info,
                                       Int32(MemoryLayout<proc_taskinfo>.size))
                guard got == MemoryLayout<proc_taskinfo>.size else { continue }
                total += info.pti_resident_size
                var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
                let pathLen = pathBuf.withUnsafeMutableBufferPointer { buf in
                    proc_pidpath(child, buf.baseAddress, UInt32(buf.count))
                }
                if pathLen > 0 {
                    let last = (String(cString: pathBuf) as NSString).lastPathComponent
                    if last == "Nimbus (bdpan)" || last == "bdpan" {
                        bdpan = (bdpan ?? 0) + info.pti_resident_size
                    }
                }
            }
        }
        return (total, bdpan)
    }

    private func startPerfSampler() {
        // 上次采样的累计 CPU 秒数与时刻（只活在 Timer 闭包里，主线程串行访问）。
        var lastCPU: Double?
        var lastAt: Date?
        Timer.scheduledTimer(withTimeInterval: 1.2, repeats: true) { [weak self] _ in
            // Mach 调用是廉价系统调用，直接在定时器线程做；只把发布跳回主线程。
            guard let sample = Self.sampleProcessUsage() else { return }
            let children = Self.sampleChildrenMemory()
            let now = Date()
            var cpu: Double?
            if let prev = lastCPU, let prevAt = lastAt {
                let dt = now.timeIntervalSince(prevAt)
                if dt > 0 { cpu = max(0, (sample.cpuTotal - prev) / dt * 100) }
            }
            lastCPU = sample.cpuTotal
            lastAt = now
            let memMB = Double(sample.memBytes) / 1_048_576.0
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                // 首个采样没有“上次”可算差值，CPU 保持上次显示值（初始为 0），只更新内存。
                if let cpu { self.perfCPU = cpu }
                self.perfMemMB = memMB
                self.perfTotalMemMB = memMB + Double(children.totalBytes) / 1_048_576.0
                self.bdpanChildMemMB = children.bdpanBytes.map { Double($0) / 1_048_576.0 }
                if let cpu {
                    self.perfCPUHist.append(cpu)
                    if self.perfCPUHist.count > 40 { self.perfCPUHist.removeFirst() }
                }
                self.perfMemHist.append(memMB)
                if self.perfMemHist.count > 40 { self.perfMemHist.removeFirst() }
                self.tick = Date()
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
                    // 已认证：停掉授权轮询（若在跑）。
                    stopAuthPoll()
                    if screen == .login {
                        if hasToken {
                            // 已认证且已有 Token：直接进主界面。
                            screen = .main
                            loginMsg = ""
                            loginAuthed = false
                            refreshQuota()
                            sendForce(.xUinfo, "正在连接全盘 API")
                            refreshFiles()
                        } else if loginStep == .auth {
                            // 已认证但无 Token：显示成功态，1.3 秒后进第二步填 Token。
                            loginMsg = ""
                            loginAuthed = true
                            Task { @MainActor [weak self] in
                                try? await Task.sleep(nanoseconds: 1_300_000_000)
                                guard let self = self, self.screen == .login, self.loginAuthed else { return }
                                self.loginAuthed = false
                                self.loginStep = .token
                            }
                        }
                        // 已在第二步：什么都不做，留在第二步等 Token。
                    } else if screen == .checking {
                        if hasToken {
                            screen = .main
                            loginMsg = ""
                            refreshQuota()
                            sendForce(.xUinfo, "正在连接全盘 API")
                            refreshFiles()
                        } else {
                            // 启动检查：已认证但无 Token，落在登录第二步（不进主界面）。
                            screen = .login
                            loginStep = .token
                            loginMsg = ""
                        }
                    }
                    // 已在主界面（刷新 whoami）：什么都不做，留在主界面。
                } else {
                    // 未认证：回到登录第一步。
                    if screen != .login {
                        screen = .login
                    }
                    loginStep = .auth
                    loginAuthed = false
                }
            case .failure(let e):
                if screen == .checking {
                    screen = .login
                    loginStep = .auth
                }
                // 轮询中不刷失败文案：还没授权时 whoami 本来就可能失败，
                // 每 2 秒弹一次错误会刷屏；只在非轮询时提示。
                if !authPollActive {
                    loginMsg = "检查登录状态失败：\(e)"
                }
            }
        case .quotaBd(let r):
            switch r {
            case .success(let v):
                quotaBd = v
                quotaError = nil
                // 先取再清：下面解析失败时要把全盘 API 的失败原文拼进提示里。
                let xe = lastXQuotaError
                lastXQuotaError = nil
                // bdpan quota 成功不等于容量能显示：storageNumbers() 从
                // quotaBd 里按 total_bytes → total 的顺序解析（见 storageNumbers
                // 注释）；解析不到（返回形态与预期不符）时如实报出来，不再静默。
                if storageNumbers() == nil {
                    if let xe {
                        quotaError = "全盘 API 容量查询失败：\(xe)；bdpan 容量数据无法解析（data 里没有 total_bytes/total 字段）"
                    } else {
                        quotaError = "bdpan 容量数据无法解析（data 里没有 total_bytes/total 字段）"
                    }
                }
                if accountRefreshPending {
                    accountRefreshPending = false
                    send(.whoami, "正在刷新账号")
                }
            case .failure(let e):
                // bdpan 是全盘 API quota 的兜底：只有两边都没拿到数时才报出来。
                // （xQuota 成功时 storageNumbers 已有值，这里不打扰用户。）
                if storageNumbers() == nil {
                    if let xe = lastXQuotaError {
                        quotaError = "全盘 API 容量查询失败：\(xe)；bdpan 容量查询失败：\(e)"
                    } else {
                        quotaError = "容量查询失败：\(e)"
                    }
                }
                lastXQuotaError = nil
                if accountRefreshPending {
                    accountRefreshPending = false
                    send(.whoami, "正在刷新账号")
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
                quotaError = nil
                lastXQuotaError = nil
                logoutArmed = false
                authURL = nil
                stopAuthPoll()
                loginStep = .auth
                loginAuthed = false
                loginTokenSaved = false
                loginTokenError = ""
                screen = .checking
                armCheckingTimeout()
                send(.whoami, "正在检查登录状态")
            case .failure(let e):
                logoutArmed = false
                tokenMsg = "退出登录失败：\(e)"
            }
        case .transferList(let r):
            // 发往哪里看 pendingListDest（v0.5.33）：搜索树节点 / 转存树子目录
            // 的结果写进各自的缓存，不碰转存页的 tItems；为 nil 才是根目录老路。
            if let dest = pendingListDest {
                pendingListDest = nil
                switch dest {
                case .search(let key):
                    sTreeLoading.remove(key)
                    switch r {
                    case .success(let v):
                        sTreeChildren[key] = parseShareItems(v)
                        sTreeError.removeValue(forKey: key)
                    case .failure(let e):
                        sTreeError[key] = isDeadShareLink(e) ? "链接已失效。" : "浏览失败，请检查链接和提取码后重试。"
                    }
                case .transfer(let dir):
                    tTreeLoading.remove(dir)
                    if dir.isEmpty {
                        applyTransferRoot(r)
                    } else {
                        switch r {
                        case .success(let v):
                            tTreeChildren[dir] = parseShareItems(v)
                            tTreeError.removeValue(forKey: dir)
                        case .failure(let e):
                            tTreeError[dir] = isDeadShareLink(e) ? "链接已失效。" : "浏览失败，请检查链接和提取码后重试。"
                        }
                    }
                }
            } else {
                applyTransferRoot(r)
            }
        case .transferGo(let r):
            switch r {
            case .success(let (count, msg)):
                logActivity("转存：\(msg)")
                // 转存成功后清空输入与列表（存入位置 tDest 保留），避免旧链接被重复转存。
                tURL = ""
                tPwd = ""
                tItems = []
                tSelected = []
                clearTransferTree()
                tListMsg = ""
                tOutcome = .success(count: count)
                tTransferWaiting = false
                fLoaded = false
                // 转存改了网盘内容：下次文件列表回来后立即刷首页，不等 30 秒定时器。
                dashRefreshPending = true
                accountRefreshPending = true
            case .failure(let e):
                tOutcome = .failure(e)
                tTransferWaiting = false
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
            switch r {
            case .success(let q):
                xQuota = q
                quotaError = nil
                lastXQuotaError = nil
                if accountRefreshPending {
                    accountRefreshPending = false
                    send(.whoami, "正在刷新账号")
                }
            case .failure(let e):
                lastXQuotaError = e
                if quotaBd == nil {
                    // 全盘 API quota 失败 → bdpan 兜底一次。
                    // quotaBd 成功/失败分支会接手 accountRefreshPending，
                    // 这里不再另发 whoami（send 有 busy 守卫，会被丢掉）。
                    send(.quotaBd, "正在查询容量")
                } else {
                    // bdpan 已有数：容量照常显示，不报全盘 API 的错。
                    // 但 bdpan 的数若解析不出来（storageNumbers 仍为 nil），
                    // 首页会一直“容量读取中…”：这时如实报全盘 API 的失败
                    // 与 bdpan 解析失败的字段原因，不再静默。
                    if storageNumbers() == nil {
                        quotaError = "全盘 API 容量查询失败：\(e)；bdpan 容量数据无法解析（data 里没有 total_bytes/total 字段）"
                    }
                    if accountRefreshPending {
                        accountRefreshPending = false
                        send(.whoami, "正在刷新账号")
                    }
                }
            }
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
                case "rename", "move", "copy", "mkdir", "delete", "upload":
                    fMsg = msg
                    renameBuf = nil
                    deleteArmed = false
                    clearSelection()
                    // 文件变了：列表回来后立即刷首页 quota/账号，不等定时器。
                    dashRefreshPending = true
                    accountRefreshPending = true
                    refreshFiles()
                case "restore", "recycle_delete", "recycle_clear":
                    rMsg = msg
                    rClearArmed = false
                    rLoaded = false
                    // 恢复/删除/清空后的重载必须用 sendForce：普通 send 的
                    // busy 守卫会在正忙时把这次请求丢掉，列表就停在旧数据
                    // （进入页面时已是 sendForce，这里保持一致）。
                    sendForce(.xRecycleList, "正在加载回收站")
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
            case .success(let out):
                rItems = out.items
                // 根因之一（2026-11-29 回收站无数据）：旧版成功时不清 rMsg，
                // 失败时不清 rItems——一次失败的文案/一次成功后的旧数据会
                // 一直残留，页面无法反映最新一次请求的结果，“失败”和“空”
                // 在界面上长一个样；成功必须清错、失败必须清旧数据。
                rMsg = ""
                rDiag = "\(out.diag) · 查询于 \(Self.clock.string(from: Date()))"
                rLoaded = true
            case .failure(let e):
                rItems = []
                rMsg = "回收站加载失败：\(e)"
                rDiag = "请求失败：\(e) · 查询于 \(Self.clock.string(from: Date()))"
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
                if screen == .login {
                    // 登录页保存成功：显示成功态，1.3 秒后进主界面。
                    loginTokenError = ""
                    loginTokenSaved = true
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 1_300_000_000)
                        guard let self = self, self.screen == .login, self.loginTokenSaved else { return }
                        self.loginTokenSaved = false
                        self.screen = .main
                        self.refreshQuota()
                        self.refreshFiles()
                    }
                } else {
                    refreshFiles()
                    send(.xQuota, "正在查询容量")
                }
            case .failure(let e):
                if screen == .login {
                    loginTokenError = "授权校验失败：\(e)"
                } else {
                    tokenMsg = "授权校验失败：\(e)"
                }
            }
        case .tokenCleared:
            hasToken = false
            xUinfo = nil
            xQuota = nil
            quotaError = nil
            lastXQuotaError = nil
            tokenMsg = "已清除全盘 API 授权。"
            fCur = BDPAN_ZONE
            fBack = []
            fFwd = []
            refreshFiles()
        }
        // 尾巴：不管刚才处理的是哪个任务，busy 空了就把排队的分享列表
        // 请求发下一个（点展开时正忙排的队，都在这里消化掉）。
        flushListQueue()
    }

    private func applyList(_ target: ListTarget, _ items: [FileEntry]) {
        switch target {
        case .files:
            fItems = items
            fLoaded = true
            fMsg = ""
            // 文件操作刚成功：列表已回，立即刷首页 quota（不等 30 秒定时器）。
            if dashRefreshPending {
                dashRefreshPending = false
                refreshQuota()
            }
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
            // v0.5.40：不再写那句金色“已打开授权页面…”——登录页的等待行
            // 已经在显示状态，再写一行就是用户说的杂乱小字；只清掉旧文案。
            loginMsg = ""
            // 浏览器授权成功后自动识别：开始轮询 whoami，不再等用户手动点确认。
            startAuthPoll()
            return
        }
        let msg = (jptr(v, "/data/message") as? String)
            ?? (jval(v, "error") as? String)
            ?? "尚未完成授权，请在浏览器授权后重试。"
        loginMsg = msg
    }

    /// 授权轮询：打开浏览器后每 2 秒 whoami 一次，最多 5 分钟（150 次）。
    /// 轮询用 sendForce（绕过 send 的 busy 守卫），但每次发之前先看 busy：
    /// 上一次 whoami 还没跑完就跳过这轮，不在串行引擎队列里积压请求。
    /// 轮到 whoami 成功且已认证时，handle 会停掉轮询并切到主界面；
    /// 5 分钟仍未认证则停掉并提示手动确认。旧循环靠代次退出，不会重叠。
    func startAuthPoll() {
        authPollGeneration += 1
        let gen = authPollGeneration
        authPollActive = true
        Task { @MainActor [weak self] in
            for _ in 0..<150 {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self = self, self.authPollGeneration == gen else { return }
                guard self.screen == .login, self.authURL != nil else {
                    self.authPollActive = false
                    return
                }
                if self.busy == nil {
                    self.sendForce(.whoami, "正在检测授权状态")
                }
            }
            guard let self = self, self.authPollGeneration == gen else { return }
            self.authPollActive = false
            if self.screen == .login {
                self.loginMsg = "未检测到授权，可重新打开授权页面或点「我已授权」手动确认。"
            }
        }
    }

    /// 停掉授权轮询（认证成功、退出登录、手动确认时调；代次 +1 让旧循环退出）。
    func stopAuthPoll() {
        authPollGeneration += 1
        authPollActive = false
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
        // picker 加载走 sendForce：send() 的 busy 守卫会在正忙时把请求直接丢掉，
        // 而调用方已把 picker.loaded 置 false、cur 改成新目录，丢了就一直停在
        // “正在加载目录…”、要点好几下才进得去；sendForce 只进串行 engineQueue
        // 排队、不并行（回收站 gotoPage 同款做法），文件列表仍走 send。
        let force = target == .picker
        if tokenMode() {
            let job = Job.xList(dir: cur, target: target)
            if force { sendForce(job, "正在加载文件列表") } else { send(job, "正在加载文件列表") }
        } else {
            var rel = cur.dropPrefix(BDPAN_ZONE) ?? ""
            while rel.hasPrefix("/") { rel.removeFirst() }
            let job = Job.lsBd(dir: rel, target: target)
            if force { sendForce(job, "正在加载文件列表") } else { send(job, "正在加载文件列表") }
        }
    }

    func navigateTo(_ path: String) {
        if path == fCur { return }
        let old = fCur
        fCur = path
        fNavDir = 1
        fBack.append(old)
        fFwd = []
        clearSelection()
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
        fNavDir = -1
        clearSelection()
        fLoaded = false
        fSearching = false
        loadDir(.files)
    }

    func navFwd() {
        guard let p = fFwd.popLast() else { return }
        fBack.append(fCur)
        fCur = p
        fNavDir = 1
        clearSelection()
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
            fNavDir = -1 // 上层 = 回退方向
        }
    }

    func refreshFiles() {
        fLoaded = false
        fSearching = false
        loadDir(.files)
    }

    /// 容量刷新：有全盘 API token 时优先走全盘 API quota
    ///（主路 GET https://pan.baidu.com/api/quota，顶层 total/used；
    /// 失败时 XpanClient.quota() 内部回退 /xpan/nas?method=quota，
    /// 再失败 handle(.xQuota) 才 fallback 到 bdpan quota；无 token 时直接走 bdpan）。
    /// send() 有 busy 守卫：正忙时这次请求会被直接丢掉（首页 30 秒定时器、
    /// 切回首页、文件操作后刷新都可能撞上忙时），旧版丢了就丢了、不补发，
    /// 容量可能一直停在“读取中”。现在忙时 2 秒后重试一次（只排一个重试），
    /// 仍忙就等下一次定时器/手动“重新读取”，不无限排队。
    func refreshQuota() {
        if busy != nil {
            guard !quotaRetryPending else { return }
            quotaRetryPending = true
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard let self else { return }
                self.quotaRetryPending = false
                if self.storageNumbers() == nil {
                    self.refreshQuota()
                }
            }
            return
        }
        if hasToken {
            send(.xQuota, "正在查询容量")
        } else {
            send(.quotaBd, "正在查询容量")
        }
    }

    /// 转存页整页清空（v0.5.20）：链接、提取码、列表、勾选、浏览目录、
    /// 列表状态与结果行全清，存入位置回到初始（不选中任何文件夹）。
    /// 链接框里的 ×、结果行的 OK / Clear 共用这一个入口。
    func clearTransferPage() {
        tURL = ""
        tPwd = ""
        tItems = []
        tSelected = []
        clearTransferTree()
        tListMsg = ""
        tOutcome = .none
        tTransferWaiting = false
        tDest = ""
        tLastAutoLoadedURL = ""
    }

    /// 转存树子目录的缓存全清（新链接进来、转存成功后，旧的子目录列表都作废）。
    func clearTransferTree() {
        tTreeChildren = [:]
        tTreeExpanded = []
        tTreeLoading = []
        tTreeError = [:]
    }

    /// 搜索页展开树全清（新一次搜索回来、旧的结果没了，旧的树也作废）。
    func clearSearchTree() {
        sTreeChildren = [:]
        sTreeLoading = []
        sTreeError = [:]
        sTreeExpanded = []
    }

    /// 分享列表 JSON 里的 items → [ShareItem]（搜索树 / 转存树共用）。
    private func parseShareItems(_ v: Any) -> [ShareItem] {
        var items: [ShareItem] = []
        if let arr = jarr(jval(v, "items")) {
            for it in arr {
                items.append(ShareItem(
                    fsId: jstr(it, "fs_id"),
                    name: jstr(it, "name"),
                    isDir: jbool(jval(it, "is_dir")),
                    size: ju64(jval(it, "size")),
                    path: jstr(it, "path")
                ))
            }
        }
        return items
    }

    /// 转存页根目录那次 transferList 的老路（v0.5.32 原样）：新链接一加载，
    /// 旧的转存结果行就清掉（成功/失败的 OK/Clear 行不留着）；子目录缓存
    /// 也一起清掉——新分享的子目录跟旧的不是一回事。
    private func applyTransferRoot(_ r: Result<Any, String>) {
        tOutcome = .none
        switch r {
        case .success(let v):
            tItems = parseShareItems(v)
            tSelected = []
            clearTransferTree()
            tListMsg = tItems.isEmpty ? "这个目录是空的。" : ""
        case .failure(let e):
            tItems = []
            tSelected = []
            clearTransferTree()
            tListMsg = isDeadShareLink(e) ? "链接已失效。" : "浏览失败，请检查链接和提取码后重试。"
        }
    }

    /// 分享链接是不是已经没了：bdpan 报 errno=13000（分享记录不存在，
    /// 2026-12-07 用真机链接实测过）或 errno=13004（已过期 / 已取消 / 不存在，
    /// 见 baidu-drive skill 的错误码表）时，链接本身已经失效、不是提取码错了
    /// （提取码错是 errno=13003）。只看错误串里有没有这两个码。
    private func isDeadShareLink(_ error: String) -> Bool {
        error.contains("errno=13000") || error.contains("errno=13004")
    }

    /// 搜索页“转存”交接（v0.5.28）：把百度链接 + 提取码填进转存页，
    /// 直接发 transferList（就是 TransferView 自动加载发的那一条），
    /// 再切到转存页。正忙就先排队、handle 尾巴上发，不再靠转存页的
    /// onChange(busy) 重试兜底。
    func handoffSearchTransfer(url: String, pwd: String) {
        clearTransferPage()
        tURL = url
        tPwd = pwd
        tLastAutoLoadedURL = url
        requestShareList(dest: .transfer(dir: ""), url: url, pwd: pwd, dir: "")
        gotoPage(.transfer)
    }

    // ------------------------------------------------------------------
    // 分享列表：搜索树 + 转存树共用 transferList（v0.5.33）
    // ------------------------------------------------------------------

    /// 搜索树节点的缓存 key：链接 URL + 分享内目录 path。
    func searchTreeKey(url: String, dir: String) -> String { url + "\n" + dir }

    /// 发一次 transferList（搜索树节点或转存树目录）。正忙就先排队，
    /// handle() 尾巴上 busy 空了发下一个；同一目标已在排队或正在等结果
    /// 就不重复发。busy 文案按发往哪里分三档：根目录那档转存页表头认
    /// （"正在读取分享内容" 时转小圈），子目录和搜索树只在节点行下
    /// 显示“正在读取…”、不牵动转存页表头。
    func requestShareList(dest: ShareListDest, url: String, pwd: String, dir: String) {
        if pendingListDest == dest || queuedListReqs.contains(where: { $0.dest == dest }) { return }
        if busy == nil {
            pendingListDest = dest
            send(.transferList(url: url, pwd: pwd, sourceDir: dir), listBusyLabel(for: dest))
        } else {
            queuedListReqs.append((dest: dest, url: url, pwd: pwd, dir: dir))
        }
    }

    private func listBusyLabel(for dest: ShareListDest) -> String {
        switch dest {
        case .search: return "正在读取分享"
        case .transfer(let dir): return dir.isEmpty ? "正在读取分享内容" : "正在读取分享目录"
        }
    }

    /// 排队的分享列表请求发下一个（handle() 尾巴上调，busy 空了才发）。
    private func flushListQueue() {
        guard busy == nil, let req = queuedListReqs.first else { return }
        queuedListReqs.removeFirst()
        pendingListDest = req.dest
        send(.transferList(url: req.url, pwd: req.pwd, sourceDir: req.dir), listBusyLabel(for: req.dest))
    }

    /// 搜索树点开 / 收起一层：第一次点开才发一次 transferList 查那层，
    /// 查过就记住、收起再展开不重查；正忙就先排队。
    func toggleSearchTree(url: String, pwd: String, dir: String) {
        let key = searchTreeKey(url: url, dir: dir)
        if sTreeExpanded.contains(key) { sTreeExpanded.remove(key); return }
        sTreeExpanded.insert(key)
        if sTreeChildren[key] != nil || sTreeError[key] != nil || sTreeLoading.contains(key) { return }
        sTreeLoading.insert(key)
        requestShareList(dest: .search(key: key), url: url, pwd: pwd, dir: dir)
    }

    /// 转存树点开 / 收起一层子目录：根目录（""）由自动加载 / 交接负责，
    /// 这里只管子目录；第一次点开才发一次 transferList，查过就缓存。
    func toggleTransferDir(url: String, pwd: String, dir: String) {
        guard !dir.isEmpty else { return }
        if tTreeExpanded.contains(dir) { tTreeExpanded.remove(dir); return }
        tTreeExpanded.insert(dir)
        if tTreeChildren[dir] != nil || tTreeError[dir] != nil || tTreeLoading.contains(dir) { return }
        tTreeLoading.insert(dir)
        requestShareList(dest: .transfer(dir: dir), url: url, pwd: pwd, dir: dir)
    }

    // ------------------------------------------------------------------
    // 转存树三态勾选（v0.5.33）：tSelected 里永远只留最上层勾住的项
    // ------------------------------------------------------------------

    /// 分享内目录的父目录（path 是 bdpan 回来的分享内路径，根目录 "" 没有父目录）。
    func parentDir(of path: String) -> String {
        guard let idx = path.lastIndex(of: "/"), idx != path.startIndex else { return "" }
        return String(path[..<idx])
    }

    /// 转存树里某目录的已加载子项（"" = 根目录 tItems）。
    func transferChildren(of dir: String) -> [ShareItem] {
        dir.isEmpty ? tItems : (tTreeChildren[dir] ?? [])
    }

    /// 在已加载的转存树里找 path 对应的那一项（根目录 "" 没有对应项）。
    func transferNode(for path: String) -> ShareItem? {
        if path.isEmpty { return nil }
        if let it = tItems.first(where: { $0.path == path }) { return it }
        for kids in tTreeChildren.values {
            if let it = kids.first(where: { $0.path == path }) { return it }
        }
        return nil
    }

    /// 某目录下面已加载的全部子孙（递归；只认已加载的——没展开过的目录
    /// 下面没有已加载项，勾文件夹时它们本来就被文件夹 fsId 盖住了）。
    private func allLoadedDescendants(of dir: String) -> [ShareItem] {
        var out: [ShareItem] = []
        var stack = [dir]
        while let d = stack.popLast() {
            for kid in transferChildren(of: d) {
                out.append(kid)
                if kid.isDir { stack.append(kid.path) }
            }
        }
        return out
    }

    /// 盖住 item 的最近祖先文件夹（它的 fsId 在 tSelected 里）：有它在，
    /// item 这一整枝在界面上都是全勾。没有返回 nil。
    func coveringAncestor(of item: ShareItem) -> ShareItem? {
        var dir = parentDir(of: item.path)
        while !dir.isEmpty {
            if let folder = transferNode(for: dir), tSelected.contains(folder.fsId) { return folder }
            dir = parentDir(of: dir)
        }
        return nil
    }

    /// 某一行的三态：自己或任一祖先被勾住就是全勾；文件夹里已加载子项
    /// 全勾就是全勾、只勾一部分就是半勾、一个没勾就是不勾。
    func transferCheckState(_ item: ShareItem) -> CheckState {
        if tSelected.contains(item.fsId) { return .checked }
        if coveringAncestor(of: item) != nil { return .checked }
        guard item.isDir else { return .unchecked }
        let kids = transferChildren(of: item.path)
        if kids.isEmpty { return .unchecked }
        let states = kids.map { transferCheckState($0) }
        if states.allSatisfy({ $0 == .checked }) { return .checked }
        if states.contains(where: { $0 != .unchecked }) { return .half }
        return .unchecked
    }

    /// 切换一行的勾选：
    /// - 勾文件夹：插文件夹 fsId、清掉下面已加载子项的 fsId，再往上归一；
    /// - 取消文件夹：清文件夹 fsId + 下面已加载子项的 fsId；
    /// - 勾文件：插自己，再往上归一（某层子项全勾了就改勾这一层）；
    /// - 取消文件：清自己；如果它是被祖先盖住的，拆开祖先那一整勾
    ///   （祖先取消，路径上每层的其他子项逐个勾上，自己不勾）。
    func toggleTransferSelection(_ item: ShareItem) {
        if tSelected.contains(item.fsId) {
            tSelected.remove(item.fsId)
            if item.isDir {
                for kid in allLoadedDescendants(of: item.path) { tSelected.remove(kid.fsId) }
            }
            return
        }
        if coveringAncestor(of: item) != nil {
            splitCoveringAncestor(of: item)
            return
        }
        tSelected.insert(item.fsId)
        if item.isDir {
            for kid in allLoadedDescendants(of: item.path) { tSelected.remove(kid.fsId) }
        }
        normalizeAncestors(of: item.path)
    }

    /// 把盖住 item 的最近祖先那一整勾拆开：祖先取消，路径上每一层的
    /// 其他子项逐个勾上，item 自己不勾（子树也不勾）。
    private func splitCoveringAncestor(of item: ShareItem) {
        guard let ancestor = coveringAncestor(of: item) else { return }
        var path: [ShareItem] = []
        var cur: ShareItem? = item
        while let c = cur, c.path != ancestor.path {
            path.insert(c, at: 0)
            cur = transferNode(for: parentDir(of: c.path))
        }
        tSelected.remove(ancestor.fsId)
        var parentPath = ancestor.path
        for node in path {
            for sib in transferChildren(of: parentPath) where sib.path != node.path {
                tSelected.insert(sib.fsId)
            }
            parentPath = node.path
        }
    }

    /// 往上归一：某层已加载子项全勾了，就把子项 fsId 清掉、改勾这一层；
    /// 只勾一部分就不动；到根目录为止。
    private func normalizeAncestors(of path: String) {
        var dir = parentDir(of: path)
        while !dir.isEmpty {
            guard let folder = transferNode(for: dir) else { break }
            if tSelected.contains(folder.fsId) { break }
            let kids = transferChildren(of: dir)
            if kids.isEmpty { break }
            guard kids.allSatisfy({ tSelected.contains($0.fsId) }) else { break }
            for k in kids { tSelected.remove(k.fsId) }
            tSelected.insert(folder.fsId)
            dir = parentDir(of: dir)
        }
    }

    /// 根目录是不是全选了（一键全选的文案与动作都由它派生）。
    var transferAllRootSelected: Bool {
        !tItems.isEmpty && tItems.allSatisfy { tSelected.contains($0.fsId) }
    }

    /// 一键全选 / 取消全选（文件列表头“共 N 项”旁边）：全选只勾根目录那几项，
    /// 下面已加载的子项就被盖住、不用再留着；取消全选清掉全部勾选。
    func toggleTransferSelectAll() {
        guard !tItems.isEmpty else { return }
        if transferAllRootSelected {
            tSelected.removeAll()
        } else {
            for it in tItems { tSelected.insert(it.fsId) }
            for kids in tTreeChildren.values {
                for k in kids { tSelected.remove(k.fsId) }
            }
        }
    }

    /// 转存时要传的名字：tSelected 里的 fsId 在已加载树里对应的名字
    /// （最上层勾住的那几项；找不到的跳过——正常走不到）。
    func topLevelSelectedNames() -> [String] {
        var names: [String] = []
        let all = tItems + tTreeChildren.values.flatMap { $0 }
        for fsid in tSelected {
            if let it = all.first(where: { $0.fsId == fsid }) { names.append(it.name) }
        }
        return names
    }

    /// 选中条目（按当前列表顺序）：详情弹窗 / 检查栏用
    func selectedEntries() -> [FileEntry] {
        let items = filteredItems()
        return items.filter { fSelected.contains($0.path) }
    }

    func selectedEntry() -> FileEntry? {
        selectedEntries().first
    }

    /// 单击单选；Shift + 已有锚点时取锚点到当前项的区间（照 v7 onItemClick）
    func selectItem(_ entry: FileEntry, shift: Bool) {
        let items = filteredItems()
        guard let idx = items.firstIndex(of: entry) else { return }
        if shift, let anchor = fAnchor,
           let aIdx = items.firstIndex(where: { $0.path == anchor }) {
            let lo = min(aIdx, idx), hi = max(aIdx, idx)
            fSelected = Set(items[lo...hi].map { $0.path })
        } else {
            fSelected = [entry.path]
            fAnchor = entry.path
        }
        renameBuf = nil
        deleteArmed = false
    }

    func clearSelection() {
        fSelected.removeAll()
        fAnchor = nil
    }

    /// 玻璃操作条 / 右键菜单：下载选中文件。
    /// 每个文件先弹 NSSavePanel 让用户选保存位置（默认 ~/Downloads 或设置里的下载目录），
    /// 取消即停；选好后进传输引擎并跳到传输页。文件夹跳过（不能整文件夹下载）。
    /// 选框是 sheet（见 TransferEngine.promptSaveLocation）：同步返回改成
    /// completion 回调，多文件时逐个链式弹框（前一个选完/取消后再弹下一个），
    /// 不在循环里一次全弹。
    func downloadSelected() {
        let entries = selectedEntries().filter { !$0.isDir }
        if entries.isEmpty {
            fMsg = selectedEntries().isEmpty ? "请先选一个文件。" : "文件夹不能直接下载，请进入文件夹后选择文件。"
            return
        }
        var started = 0
        func promptNext(_ idx: Int) {
            guard idx < entries.count else {
                if started > 0 {
                    fMsg = ""
                    logActivity("开始下载 \(started) 个文件")
                    gotoPage(.tasks)
                }
                return
            }
            let e = entries[idx]
            transferEngine.promptSaveLocation(defaultName: e.name) { url in
                guard let url else { return } // 取消即停，不再弹下一个
                self.transferEngine.start(entry: e, saveURL: url,
                                          parallelism: self.downloadParallelism,
                                          largeChunkSize: self.downloadChunkSizeMB * 1024 * 1024)
                started += 1
                promptNext(idx + 1)
            }
        }
        promptNext(0)
    }

    /// 空白处右键：上传文件。正式用 NSOpenPanel 选本地文件（多选），
    /// 走进程内官方上传引擎 UploadEngine（不再走 bdpan 子进程
    /// Engine.bdUpload；其 Job/执行代码保留在 Engine.swift 作兜底，
    /// 不再由此入口调用）。每个文件调 uploadEngine.start，
    /// destDir 直接用当前目录 fCur（全盘模式与 bdpan 区模式相同，
    /// 引擎先试直接上传到目标目录，无权时自动回退到 /apps/bdpan/
    /// 中转再归位（未经真机验证））；上传进传输页
    /// 任务列表，完成后经 uploadEngine tasks 变化触发首页刷新。
    /// 面板取消则什么都不做。不做假演示任务。
    /// 弹出方式：旧版用 panel.runModal()——同步阻塞主线程，界面先冻住
    /// 再“刷一下”弹出选择器，很突兀。改成 beginSheetModal：以 sheet
    /// 形式贴在 Nimbus 窗口上滑入滑出（系统自带动效），不阻塞主线程，
    /// 选完后在 completion 里再启动上传；找不到主窗口时才回退 runModal。
    func uploadFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "选择要上传到「\(fCur)」的文件"
        guard let window = NSApp.windows.first(where: { $0.title == "Nimbus" }) else {
            guard panel.runModal() == .OK else { return }
            startUploads(urls: panel.urls)
            return
        }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK else { return }
            self.startUploads(urls: panel.urls)
        }
    }

    /// 选完文件后真正启动上传（uploadFiles 的 sheet 回调与 runModal
    /// 回退共用）：建任务、记动态、切到传输页。
    private func startUploads(urls: [URL]) {
        guard !urls.isEmpty else { return }
        for url in urls {
            uploadEngine.start(localURL: url, destDir: fCur,
                               parallelism: uploadParallelism)
        }
        logActivity("开始上传 \(urls.count) 个文件")
        gotoPage(.tasks)
    }

    /// 新建文件夹弹窗确认：全盘 API createDir（需要 token；无 token 时提示去授权）
    func confirmNewFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            fMsg = "文件夹名不能为空。"
            return
        }
        newFolderOpen = false
        newFolderName = ""
        if hasToken {
            send(.xMkdir(path: joinPath(fCur, name)), "正在新建文件夹")
        } else {
            fMsg = "新建文件夹需要全盘 API 授权（设置页）。"
        }
    }

    /// 全盘文件读正文（问题 C 接线）：先弹正文弹窗显示“正在读取正文…”（text = nil），
    /// 再调传输引擎的 fetchTextPreview(fsId:) 取文本；成功填文本，失败填错误原文。
    /// 注意：fetchTextPreview 由另一组在 TransferEngine.swift 上加，
    /// 签名 func fetchTextPreview(fsId: Int64) async throws -> String，本方法只负责接线。
    func readContentFullDisk(entry: FileEntry) {
        contentModal.open = true
        contentModal.title = entry.name
        contentModal.text = nil
        guard let fsId = Int64(entry.fsid), fsId != 0 else {
            contentModal.text = "读取正文失败：缺少文件 id"
            return
        }
        Task { [weak self] in
            guard let self else { return }
            do {
                let text = try await self.transferEngine.fetchTextPreview(fsId: fsId)
                self.contentModal.text = text
            } catch {
                self.contentModal.text = "读取正文失败：\(errString(error))"
            }
        }
    }

    /// 打开选位置弹窗：移动 / 复制共用
    func openPickerForMove() {
        picker.open = true
        picker.forMove = true
        picker.forCopy = false
        picker.navDirection = 1
        picker.cur = "/"
        picker.loaded = false
        loadDir(.picker)
    }

    func openPickerForCopy() {
        picker.open = true
        picker.forMove = true
        picker.forCopy = true
        picker.navDirection = 1
        picker.cur = "/"
        picker.loaded = false
        loadDir(.picker)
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

    /// 回收站重载（gotoPage / RecycleView.onAppear / 刷新按钮共用）：
    /// 先把 rLoaded 置 false、清掉旧 rMsg 再发请求——旧版只发请求不重置
    /// 状态，重进页面时仍显示上次结果、没有“正在加载”态；若上次是失败，
    /// 旧错文案还会一直挂在页上（见 handle(.xRecycleList) 注释）。
    /// 旧数据 rItems 保留到新结果回来，加载时不闪空态。
    func refreshRecycle() {
        guard hasToken else { return }
        rLoaded = false
        rMsg = ""
        rDiag = ""
        sendForce(.xRecycleList, "正在加载回收站")
    }

    /// 侧边栏切页（带 Rust 版的联动触发）
    func gotoPage(_ pg: Page) {
        page = pg
        switch pg {
        case .recycle:
            // 每次进入回收站都重新拉取（不要只拉一次：删/恢复后回来要看到最新数据）。
            // 用 sendForce：send 的 busy 守卫会在正忙时把这次请求丢掉，而
            // 回收站页没有任何重试——用户切进来正好撞上首页 quota/whoami
            // 在跑时，页面就一直空白、无转圈、无报错（“回收站还是没读到”
            // 的根因）。引擎队列本身是串行的，sendForce 只排队、不并行。
            refreshRecycle()
        case .files:
            if !fLoaded { refreshFiles() }
        case .dash:
            if storageNumbers() == nil {
                refreshQuota()
            }
        default:
            break
        }
    }

    /// bdpan quota 的返回是 JSON 信封 {"code":0,"data":{…}}（Engine.commonArgs
    /// 给 bdpan 加了 --json）。data 里的字段名按 baidu-drive skill 文档
    /// v1.7.7（要求 bdpan 3.8.9+，用户是 3.9.0）是 total_bytes / used_bytes /
    /// free_bytes / usage_percent 及 total_display 等，**不是** total / used——
    /// 旧版只读 /data/total 与 /data/used，永远解析不到，这就是“bdpan 也
    /// 没有可用容量数据”的根因。按顺序尝试：data.total_bytes → data.total →
    /// 顶层 total_bytes → 顶层 total（used 同理），兼容两种字段名。
    func storageNumbers() -> (UInt64, UInt64)? {
        if let q = xQuota { return q }
        guard let q = quotaBd else { return nil }
        func pick(_ paths: [String]) -> UInt64? {
            for p in paths {
                if jnum(jptr(q, p)) != nil {
                    let v = ju64(jptr(q, p))
                    if v > 0 { return v }
                }
            }
            return nil
        }
        guard let total = pick(["/data/total_bytes", "/data/total",
                                "/total_bytes", "/total"]) else { return nil }
        let used = pick(["/data/used_bytes", "/data/used",
                         "/used_bytes", "/used"]) ?? 0
        return (total, used)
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
