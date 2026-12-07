import Foundation
import AppKit
import Combine
import Darwin

/// PanSou 搜索服务（fish2018/pansou）的子进程管理：启动、健康检查、
/// 闲置回收、异常退出重拉、CPU/内存采样。HTTP 接口本身在 PanSouClient。
///
/// - 只在搜索页第一次用时启动，不开机就跑；闲置约 10 分钟自动停掉。
/// - 只绑 127.0.0.1 随机端口，不对外；不设 AUTH（回环本机访问）。
/// - 工作目录与缓存都在 ~/Library/Application Support/Nimbus/PanSou/，
///   日志写 Logs/pansou.log（随设置里“清理缓存与日志”一起清）。
/// - 插件清单与频道按上游 docker-compose 的默认值（PanSou/VERSION 钉住的版本那份）。

@MainActor
final class PanSouEngine: ObservableObject {
    enum Status: Equatable {
        case notStarted
        case starting
        case running
        case stopped
        case failed(String)
    }

    /// 上游 docker-compose.yml（PanSou/VERSION 钉住的版本）里的 ENABLED_PLUGINS，
    /// 原样照抄，共 71 个；不设这个变量时 PanSou 一个插件都不启用、只剩 TG 搜索。
    /// 注意：v2.0 tag 那份只有 55 个、跟用户定下来的 70 个那份不一样，
    /// 所以 PanSou/VERSION 钉的是 2026-12-06 的 HEAD 提交，不是 v2.0。
    static let enabledPlugins = "dyyjpro,duoduo,djgou,feikuai,gaoqing888,hdmoli,haitunsou,hunhepan,ikantv,jutoushe,kkv,dy4k,libvio,lingjisp,lou1,melost,meitizy,miosou,nyaa,ouge,panlian,pansearch,qqpd,quark4k,quarksoo,quarktv,sousou,thepiratebay,ting77,wanou,weibo,xb6v,xiaokupan,xiaozhang,xiaoyu,yingso,yulinshufa,yunso,yunsou,zlxapp,zxzj,rrbt,quarkres,diduan,huban,labi,muou,shandian,zhizhen,clxiong,cyg,jsnoteclub,duanjuw,dyyj,nsgame,cldi,clmao,susu,u3c3,5266ys,dygang,leso,btbtlb,aipan,sopanya,hjzhencai,pan365,buerchen,erxiaopan,488run,woniu"
    static let enabledPluginNames: [String] = enabledPlugins.split(separator: ",").map(String.init)
    /// 上游 docker-compose 默认频道有约 150 个，国内 TG 大多不通；
    /// 先只开默认那一个，有代理再说。
    static let defaultChannels = "tgsearchers7"
    /// 健康检查最长等 15 秒；闲置 10 分钟停掉；用量每 5 秒采一次。
    private static let healthTimeout: TimeInterval = 15
    private static let idleTimeout: TimeInterval = 600
    private static let usageInterval: TimeInterval = 5

    @Published private(set) var status: Status = .notStarted
    @Published private(set) var port: Int?
    @Published private(set) var pid: Int32?
    @Published private(set) var cpuPercent: Double = 0
    @Published private(set) var memMB: Double = 0
    @Published private(set) var searchCalls: Int = 0
    @Published private(set) var startedAt: Date?
    @Published private(set) var pluginCount: Int = 0
    @Published private(set) var tgReachable: Bool?
    @Published private(set) var tgReason: String = ""
    @Published private(set) var version: String = ""
    @Published private(set) var lastError: String = ""
    @Published private(set) var client: PanSouClient?

    /// 设置里的代理（AppState.panSouProxy 同步进来）：只在启动时进环境变量，
    /// 改了要下次启动才生效。
    var proxy: String = ""

    var isRunning: Bool { if case .running = status { return true }; return false }
    var uptime: TimeInterval? { startedAt.map { Date().timeIntervalSince($0) } }

    /// 子进程句柄与日志句柄：只在主执行器上读写，但 deinit 里也要发 SIGTERM
    /// 做兜底（deinit 不在主执行器上），故用 nonisolated(unsafe)。
    nonisolated(unsafe) private var process: Process?
    nonisolated(unsafe) private var logHandle: FileHandle?
    private var usageTimer: Timer?
    private var lastActivity = Date()
    private var stopping = false
    private var willTerminateObserver: NSObjectProtocol?

    init() {
        version = Self.readBundledVersion()
        willTerminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.stop() }
        }
    }

    deinit {
        // 应用退出时的兜底：子进程不会随父进程自动死，必须显式杀掉。
        // 正常退出走 willTerminate 观察者，这里只防其他 teardown 路径。
        process?.terminate()
        try? logHandle?.close()
    }

    // ------------------------------------------------------------------
    // 启动 / 健康检查
    // ------------------------------------------------------------------

    /// 确保服务在跑：已跑直接返回 true；正在启动就等那一次启动的结果；
    /// 没跑/停了/失败了就（重）启动。端口冲突这类偶发问题换个端口最多试 2 次。
    func ensureStarted() async -> Bool {
        if isRunning { return true }
        if case .starting = status {
            // 已有一次启动在跑：等它出结果（最多等 35 秒），不等无限期；
            // 取消时直接返回 false，不留挂起的 continuation。
            // 注意：每条返回 false 的路都必须先把 lastError 写成真原因——
            // v0.5.28 真机反馈：搜“周杰伦演唱会”时这里超时返回 false，
            // lastError 还是空的，搜索页只剩一句通用“搜索服务启动失败”。
            let deadline = Date().addingTimeInterval(35)
            while case .starting = status {
                if Date() >= deadline {
                    lastError = "搜索服务启动超时，请重试"
                    return false
                }
                do { try await Task.sleep(nanoseconds: 200_000_000) }
                catch {
                    lastError = "搜索服务启动被取消，请重试"
                    return false
                }
            }
            if !isRunning, lastError.isEmpty { lastError = "搜索服务未启动，请重试" }
            return isRunning
        }
        status = .starting
        lastError = ""
        // v0.5.30 真机反馈：前面两次搜没问题，停一会儿再搜永远报“启动被取消”。
        // 根因是 stopping 是个单向开关——stop() 把它置 true 后没人清掉，
        // 这里 retry 循环开头 `if stopping { break }` 又在 attemptStart()
        // （唯一清它的地方）之前，所以新一轮启动还没开始就直接断了。
        // 在这里清掉：新一轮启动从干净状态开始；启动过程中 stop() 再来，
        // 循环里的 stopping 检查照样能把它拦下来。
        stopping = false
        var ok = false
        for _ in 0..<2 {
            if stopping { break }
            if await attemptStart() { ok = true; break }
        }
        if stopping {
            if lastError.isEmpty { lastError = "搜索服务启动被取消，请重试" }
            status = .stopped
            // 停了就别留着上次的插件数 / TG 状态，底下状态行会误报“71 个 · 正常”。
            pluginCount = 0
            tgReachable = nil
            tgReason = ""
        } else if ok {
            status = .running
        } else {
            if lastError.isEmpty { lastError = "搜索服务启动失败，请重试" }
            status = .failed(lastError)
            client = nil
            // 启动失败也一样：别留着上次成功时的插件数 / TG 状态。
            pluginCount = 0
            tgReachable = nil
            tgReason = ""
        }
        return ok
    }

    /// 启动一次：找端口、起进程、等健康检查。成功返回 true 并接管进程；
    /// 失败返回 false（进程已停掉或正在停，不留孤儿）。
    private func attemptStart() async -> Bool {
        stopping = false
        guard let bin = Self.locateBinary() else {
            lastError = "找不到 PanSou 程序（应用包不完整），请重装"
            return false
        }
        guard let port = Self.pickFreePort() else {
            lastError = "找不到空闲端口"
            return false
        }
        // 工作目录与日志：目录不存在先建；日志超过 2MB 先清掉再续写。
        let fm = FileManager.default
        let dir = LocalStore.panSouDir()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: LocalStore.panSouCacheDir(), withIntermediateDirectories: true)
        try? fm.createDirectory(at: LocalStore.logsDir(), withIntermediateDirectories: true)
        let logURL = LocalStore.panSouLogURL()
        if let size = try? fm.attributesOfItem(atPath: logURL.path)[.size] as? UInt64,
           size > 2 * 1024 * 1024 {
            try? fm.removeItem(at: logURL)
        }
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: logURL) else {
            lastError = "打不开搜索日志文件"
            return false
        }
        try? handle.seekToEnd()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: bin)
        proc.currentDirectoryURL = dir
        proc.environment = buildEnvironment(port: port)
        proc.standardOutput = handle
        proc.standardError = handle
        proc.terminationHandler = { [weak self] p in
            Task { @MainActor [weak self] in
                guard let self, self.process === p, !self.stopping else { return }
                self.handleUnexpectedExit()
            }
        }
        do {
            try proc.run()
        } catch {
            try? handle.close()
            lastError = "搜索服务启动失败：\(error.localizedDescription)"
            return false
        }
        let c = PanSouClient(baseURL: URL(string: "http://127.0.0.1:\(port)")!)
        guard let health = await waitForHealth(client: c, process: proc) else {
            // 进程中途死了或 15 秒没回 200：停掉它，这次失败。
            proc.terminate()
            try? handle.close()
            killAfterDelay(pid: proc.processIdentifier)
            lastError = proc.isRunning ? "搜索服务 15 秒内没响应，请重试"
                : "搜索服务启动后马上退出了，请重试"
            return false
        }
        if stopping {
            // 等健康检查时停掉指令来了：刚起来的进程也停掉，这次启动算失败。
            proc.terminate()
            try? handle.close()
            killAfterDelay(pid: proc.processIdentifier)
            lastError = "搜索服务启动被取消，请重试"
            return false
        }
        process = proc
        logHandle = handle
        self.port = port
        pid = proc.processIdentifier
        client = c
        pluginCount = health.pluginCount
        tgReachable = health.tgReachable
        tgReason = health.tgReason
        startedAt = Date()
        lastActivity = Date()
        startUsageTimer()
        return true
    }

    /// 等健康检查：进程中途死了或 15 秒没回 200 都算失败。
    /// 注意：这里不检查 Task.isCancelled——启动中途取消也让它跑完，
    /// 否则会留一个没人管的孤儿进程在后台。
    private func waitForHealth(client: PanSouClient, process proc: Process) async -> PanSouHealth? {
        let deadline = Date().addingTimeInterval(Self.healthTimeout)
        while Date() < deadline {
            if !proc.isRunning { return nil }
            do {
                return try await client.health()
            } catch {
                // 还没起来，继续等。
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        return nil
    }

    /// 子进程意外退出（非主动停）：状态记失败，下次搜索时自动重拉。
    /// 插件数 / TG 状态一起清掉——服务已经没了，底下状态行再写
    /// “71 个 · 正常”就是过期的假话（v0.5.28 真机反馈：搜失败了，
    /// 底下还写着“已启用 71 个插件 · TG：正常”）。
    private func handleUnexpectedExit() {
        process = nil
        try? logHandle?.close()
        logHandle = nil
        client = nil
        port = nil
        pid = nil
        cpuPercent = 0
        memMB = 0
        startedAt = nil
        pluginCount = 0
        tgReachable = nil
        tgReason = ""
        usageTimer?.invalidate()
        usageTimer = nil
        lastError = "搜索服务意外退出，下次搜索时会自动重启"
        status = .failed(lastError)
    }

    /// 停掉子进程（退出时、闲置超时时）：先 SIGTERM，2 秒后还在就 SIGKILL。
    /// 停完状态回到 .stopped，下次搜索会重新拉起。
    func stop() {
        guard process != nil || isRunning || status == .starting else { return }
        stopping = true
        usageTimer?.invalidate()
        usageTimer = nil
        if let proc = process {
            proc.terminate()
            killAfterDelay(pid: proc.processIdentifier)
        }
        process = nil
        try? logHandle?.close()
        logHandle = nil
        client = nil
        port = nil
        pid = nil
        cpuPercent = 0
        memMB = 0
        startedAt = nil
        // 停了就别留着上次的插件数 / TG 状态，底下状态行会误报“71 个 · 正常”。
        // （0.5.29 只在启动失败那几条路清了这里，闲置自动停这条漏了。）
        pluginCount = 0
        tgReachable = nil
        tgReason = ""
        status = .stopped
    }

    /// 2 秒后进程还在就 SIGKILL（只拿 pid，不抓 Process 对象——
    /// detached 任务里抓非 Sendable 的 Process 编不过）。
    private func killAfterDelay(pid: Int32) {
        Task.detached {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
    }

    // ------------------------------------------------------------------
    // 搜索 / 验链（HTTP 部分在 PanSouClient，这里只负责“服务在跑”）
    // ------------------------------------------------------------------

    /// 搜一次：先确保服务在跑，再调 HTTP；调用次数 +1，顺便记一次活跃
    /// （闲置计时从这里续）。
    func search(keyword: String, forceRefresh: Bool = false) async throws -> PanSouSearchData {
        guard await ensureStarted(), let c = client else {
            throw PanSouError.serviceUnavailable(lastError.isEmpty ? "搜索服务启动失败" : lastError)
        }
        searchCalls += 1
        lastActivity = Date()
        return try await c.search(keyword: keyword, forceRefresh: forceRefresh)
    }

    /// 批量验链接：返回 [url: state]（只有 state == "bad" 的是确认失效）。
    func checkLinks(_ items: [PanSouCheckItem]) async throws -> [String: String] {
        guard await ensureStarted(), let c = client else {
            throw PanSouError.serviceUnavailable(lastError.isEmpty ? "搜索服务启动失败" : lastError)
        }
        lastActivity = Date()
        return try await c.checkLinks(items)
    }

    func noteActivity() { lastActivity = Date() }

    // ------------------------------------------------------------------
    // 用量采样与闲置回收
    // ------------------------------------------------------------------

    private func startUsageTimer() {
        usageTimer?.invalidate()
        usageTimer = Timer.scheduledTimer(withTimeInterval: Self.usageInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.sampleUsage()
                self.checkIdle()
            }
        }
    }

    /// 子进程的 CPU/内存：用 ps 读指定 PID（每 5 秒一次，一个子进程，
    /// 代价可忽略）。不用 Mach task_info——task_for_pid 拿不到
    /// 别的进程的 task 端口（要 task_for_pid-allow 权限，ad-hoc 签名没有），
    /// ps 的 %CPU 是衰减平均值、RSS 是常驻内存，性能页如实标这两个数。
    private func sampleUsage() {
        guard let pid = pid, isRunning else { return }
        Task.detached {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/ps")
            proc.arguments = ["-o", "%cpu=", "-o", "rss=", "-p", "\(pid)"]
            let pipe = Pipe()
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(),
                                 encoding: .utf8) ?? ""
                let fields = text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
                    .map(String.init)
                guard fields.count >= 2,
                      let cpu = Double(fields[0]),
                      let rssKB = Double(fields[1]) else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.pid == pid, self.isRunning else { return }
                    self.cpuPercent = cpu
                    self.memMB = rssKB / 1024.0
                }
            } catch {
                // 采样失败就跳过这一次，保留上次显示值。
            }
        }
    }

    private func checkIdle() {
        guard isRunning else { return }
        if Date().timeIntervalSince(lastActivity) > Self.idleTimeout {
            stop()
        }
    }

    // ------------------------------------------------------------------
    // 环境与路径
    // ------------------------------------------------------------------

    /// 子进程的环境变量：代理只认设置里填的——先清掉从父进程继承来的
    /// 代理变量，再按设置加，避免不明来源的代理让 TG/插件走错路。
    private func buildEnvironment(port: Int) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for k in ["PROXY", "HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY",
                  "http_proxy", "https_proxy", "all_proxy"] {
            env.removeValue(forKey: k)
        }
        env["PORT"] = "\(port)"
        env["CHANNELS"] = Self.defaultChannels
        env["ENABLED_PLUGINS"] = Self.enabledPlugins
        env["CACHE_ENABLED"] = "true"
        env["CACHE_PATH"] = LocalStore.panSouCacheDir().path
        let p = proxy.trimmingCharacters(in: .whitespaces)
        if !p.isEmpty { env["PROXY"] = p }
        return env
    }

    /// 定位顺序：.app 包内 Resources/Nimbus (pansou)（CI 打进去的那个）。
    /// 开发模式下包里没有，就报“找不到程序”，不静默回退到别处。
    static func locateBinary() -> String? {
        let fm = FileManager.default
        if let res = Bundle.main.resourceURL?.appendingPathComponent("Nimbus (pansou)").path,
           fm.fileExists(atPath: res) {
            return res
        }
        return nil
    }

    /// 打包时写进 Resources/PanSou-VERSION 的版本（tag 或提交 SHA，
    /// 见仓库根目录 PanSou/VERSION）；读不到时返回 ""。
    static func readBundledVersion() -> String {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("PanSou-VERSION"),
              let s = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 找一个当前空闲的回环端口：绑 0 号端口让系统挑，读出来再关掉。
    /// 挑完到子进程真正 bind 之间有极小窗口可能被别人抢走——抢走了
    /// 子进程起不来，attemptStart 会换个端口重试一次。
    private static func pickFreePort() -> Int? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return nil }
        var out = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let got = withUnsafeMutablePointer(to: &out) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        guard got == 0 else { return nil }
        let port = Int(UInt16(bigEndian: out.sin_port))
        guard port > 0 else { return nil }
        return port
    }
}
