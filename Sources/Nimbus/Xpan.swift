import Foundation
import CryptoKit

// 自研全盘 API 客户端：百度网盘开放平台 xpan REST 接口（移植自 Rust 版 xpan.rs，
// 调用方式与 Muse 连接器 custom.baidu-netdisk 的 baidu.py 一致：
// 基址 https://pan.baidu.com/rest/2.0/xpan，access_token 走 query 参数）。
//
// token 由用户在设置页粘贴，保存在 ~/Library/Application Support/Nimbus/token.txt
// （权限 0600），不硬编码、不随包分发。

let XPAN_BASE = "https://pan.baidu.com/rest/2.0/xpan"
let BDPAN_ZONE = "/apps/bdpan"
let SHARE_RELAY_DIR = "/apps/bdpan/分享中转"

// ---------------------------------------------------------------------------
// 本地目录与 token 存取
//
// Nimbus 自己写的所有文件只放在一个根目录下：
//   ~/Library/Application Support/Nimbus/
//     settings.json            应用设置
//     token.txt                全盘 API 令牌（0600）
//     Cache/                   应用缓存（原 ~/Library/Caches/BdPan/）
//     Logs/startup.log         启动日志（原 ~/Library/Logs/BdPan/startup.log）
//     Transfers/DownloadStates/  下载断点状态 JSON（按目标路径哈希命名）
//     Transfers/UploadStates/    上传断点状态 JSON（按源路径哈希命名）
//     Transfers/UploadTmp/       superfile2 流式上传的临时 multipart 文件
//                                （每分片一个，用完即删；启动时清理残留 .tmp）
// 除用户自己选的下载目标文件外，不在其他任何地方写文件；不在用户文件
// 旁边生成 .nimbus-downloading / .nimbus-uploading 侧文件。
// 其余文件一律通过 LocalStore 取路径，禁止硬编码旧路径。
// 注意：bdpan CLI 自身的配置在 ~/.config/bdpan/，那是第三方 CLI 自有
// 目录，不属于 Nimbus，不重定向它的 HOME/XDG，也不去动它。
// ---------------------------------------------------------------------------

/// 传输断点状态的种类：下载 / 上传各一个子目录。
enum TransferStateKind: String {
    case download
    case upload
}

enum LocalStore {
    static func appSupportDir() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Nimbus", isDirectory: true)
    }

    static func cacheDir() -> URL {
        appSupportDir().appendingPathComponent("Cache", isDirectory: true)
    }

    static func logsDir() -> URL {
        appSupportDir().appendingPathComponent("Logs", isDirectory: true)
    }

    static func transferStatesDir(_ kind: TransferStateKind) -> URL {
        let sub = kind == .download ? "DownloadStates" : "UploadStates"
        return appSupportDir()
            .appendingPathComponent("Transfers", isDirectory: true)
            .appendingPathComponent(sub, isDirectory: true)
    }

    /// superfile2 流式上传的临时文件目录：
    /// Transfers/UploadTmp/<uuid>-<partseq>.tmp（见 XpanClient.superfile2）。
    static func uploadTmpDir() -> URL {
        appSupportDir()
            .appendingPathComponent("Transfers", isDirectory: true)
            .appendingPathComponent("UploadTmp", isDirectory: true)
    }

    /// 旧流媒体播放缓存目录（v0.5.26 播放功能已移除）：只剩首次启动
    /// 的一次性清理用（removeStreamCacheDir），启动时不再新建它。
    static func streamCacheDir() -> URL {
        appSupportDir().appendingPathComponent("StreamCache", isDirectory: true)
    }

    /// v0.5.26 一次性清理：删掉旧的播放缓存目录（只是缓存，可达 GB 级）；
    /// 其他数据目录不动。目录不存在时什么都不做，失败也忽略。
    static func removeStreamCacheDir() {
        try? FileManager.default.removeItem(at: streamCacheDir())
    }

    /// PanSou 搜索服务目录（v0.5.28）：子进程的工作目录，
    /// 也是它的缓存根目录（CACHE_PATH 指向下面的 cache/）。
    static func panSouDir() -> URL {
        appSupportDir().appendingPathComponent("PanSou", isDirectory: true)
    }

    /// PanSou 的搜索缓存（CACHE_PATH）：服务端的 bbolt 缓存，
    /// 慢的来源补进来的结果存在这里，刷新时靠它出更多结果。
    static func panSouCacheDir() -> URL {
        panSouDir().appendingPathComponent("cache", isDirectory: true)
    }

    /// PanSou 子进程的 stdout/stderr 日志（设置里“查看日志”打开这个）。
    static func panSouLogURL() -> URL {
        logsDir().appendingPathComponent("pansou.log")
    }

    /// PanSou 搜索缓存大小（设置页“搜索”一节显示用）。
    static func panSouCacheSize() -> UInt64 { dirSize(panSouCacheDir()) }

    /// 清除 PanSou 搜索缓存（设置里“清除搜索缓存”）：
    /// 只删 cache/ 下的内容，不删目录本身；跑着的服务不用停，
    /// bbolt 下次读不到就重新建。日志不动。
    static func clearPanSouCache() {
        let fm = FileManager.default
        let dir = panSouCacheDir()
        guard let entries = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil) else { return }
        for e in entries { try? fm.removeItem(at: e) }
    }

    /// 确保根目录及各子目录存在（启动与首次写盘前调用）。
    /// 顺带清理 UploadTmp 下残留的 .tmp：启动时不可能有正在进行的上传，
    /// 残留只会是上次崩溃/被杀时没删掉的临时分片文件。
    static func ensureDataDirs() {
        let fm = FileManager.default
        for dir in [appSupportDir(), cacheDir(), logsDir(),
                    transferStatesDir(.download), transferStatesDir(.upload),
                    uploadTmpDir(), panSouDir(), panSouCacheDir()] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        if let entries = try? fm.contentsOfDirectory(
            at: uploadTmpDir(), includingPropertiesForKeys: nil) {
            for e in entries where e.pathExtension == "tmp" {
                try? fm.removeItem(at: e)
            }
        }
    }

    /// 传输状态文件名：对 key 做 SHA256，取前 16 位 hex + .json。
    /// key 本身是稳定标识（下载取目标绝对路径，上传取源绝对路径）；
    /// fsId / 文件大小 / mtime 不进文件名，存在 JSON 内容里，load 时
    /// 再校验（对不上就视为无断点，从头开始），所以同路径换文件也不会
    /// 误用旧断点。
    static func transferStateFileURL(kind: TransferStateKind, key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return transferStatesDir(kind)
            .appendingPathComponent(String(hex.prefix(16)) + ".json")
    }

    static func tokenPath() -> URL {
        appSupportDir().appendingPathComponent("token.txt")
    }

    /// 数据目录总大小：Cache + Logs + Transfers 三项合计（设置页显示用）。
    static func dataSize() -> UInt64 {
        dirSize(cacheDir()) + dirSize(logsDir())
            + dirSize(appSupportDir().appendingPathComponent("Transfers", isDirectory: true))
    }

    /// 清理缓存与日志：删 Cache/ 与 Logs/ 下的全部内容，不删目录本身，
    /// 不删 token.txt 与 settings.json。传输状态文件不在这里删，
    /// 见 removeOrphanedTransferStates(keeping:)。
    static func clearCacheAndLogs() {
        let fm = FileManager.default
        for dir in [cacheDir(), logsDir()] {
            guard let entries = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil) else { continue }
            for e in entries { try? fm.removeItem(at: e) }
        }
    }

    /// 删“已完成任务遗留”的传输状态文件：只保留 keeping 里的文件
    /// （进行中 / 已暂停 / 失败任务的状态文件），其余 .json 一律删除。
    /// 正常情况下 done/cancelled 的任务在结束时已删状态文件，这里是
    /// 兜底清理（例如任务从列表移除后留下的孤儿文件）。
    static func removeOrphanedTransferStates(keeping: Set<URL>) {
        let fm = FileManager.default
        for kind in [TransferStateKind.download, .upload] {
            let dir = transferStatesDir(kind)
            guard let entries = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil) else { continue }
            for e in entries where e.pathExtension == "json" && !keeping.contains(e) {
                try? fm.removeItem(at: e)
            }
        }
    }

    /// 一次性迁移（启动时调一次，失败静默）：把旧位置的数据搬到新根目录。
    /// 旧位置：~/Library/Application Support/BdPan/（token.txt、settings.json）、
    /// ~/Library/Caches/BdPan/（缓存内容）、~/Library/Logs/BdPan/startup.log。
    /// 目标已存在时不覆盖；搬完后旧目录为空就删掉，删不掉也不报错。
    /// 下载/上传断点侧文件（.nimbus-downloading / .nimbus-uploading）不在
    /// 这里搬——不全盘扫描用户目录，只在对应任务恢复时由状态文件的
    /// load() 按旧路径读一次并导入新位置后删除。
    static func migrateLegacyData() {
        ensureDataDirs()
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let legacySupport = home.appendingPathComponent(
            "Library/Application Support/BdPan", isDirectory: true)
        let legacyCache = home.appendingPathComponent(
            "Library/Caches/BdPan", isDirectory: true)
        let legacyLogs = home.appendingPathComponent(
            "Library/Logs/BdPan", isDirectory: true)

        func moveFileIfNeeded(_ src: URL, to dst: URL) {
            guard fm.fileExists(atPath: src.path),
                  !fm.fileExists(atPath: dst.path) else { return }
            if (try? fm.moveItem(at: src, to: dst)) == nil {
                // 跨卷等 move 失败时退化为复制 + 删除源文件。
                if (try? fm.copyItem(at: src, to: dst)) != nil {
                    try? fm.removeItem(at: src)
                }
            }
        }
        moveFileIfNeeded(legacySupport.appendingPathComponent("token.txt"),
                         to: tokenPath())
        moveFileIfNeeded(legacySupport.appendingPathComponent("settings.json"),
                         to: appSupportDir().appendingPathComponent("settings.json"))
        moveFileIfNeeded(legacyLogs.appendingPathComponent("startup.log"),
                         to: logsDir().appendingPathComponent("startup.log"))
        if let entries = try? fm.contentsOfDirectory(
            at: legacyCache, includingPropertiesForKeys: nil) {
            for e in entries {
                let dst = cacheDir().appendingPathComponent(e.lastPathComponent)
                if !fm.fileExists(atPath: dst.path) {
                    try? fm.moveItem(at: e, to: dst)
                }
            }
        }
        for dir in [legacySupport, legacyCache, legacyLogs] {
            if let entries = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil), entries.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }
    }

    static func loadToken() -> String? {
        guard let raw = try? String(contentsOf: tokenPath(), encoding: .utf8) else { return nil }
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func saveToken(_ token: String) throws {
        let dir = appSupportDir()
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw Fail("无法创建配置目录：\(error.localizedDescription)")
        }
        let path = tokenPath()
        do {
            try token.trimmingCharacters(in: .whitespacesAndNewlines)
                .write(to: path, atomically: true, encoding: .utf8)
        } catch {
            throw Fail("无法保存令牌：\(error.localizedDescription)")
        }
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600], ofItemAtPath: path.path)
    }

    static func clearToken() {
        try? FileManager.default.removeItem(at: tokenPath())
    }

    /// 递归计算目录大小（字节）
    static func dirSize(_ url: URL) -> UInt64 {
        var total: UInt64 = 0
        var stack: [URL] = [url]
        let fm = FileManager.default
        while let p = stack.popLast() {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: p.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let entries = try? fm.contentsOfDirectory(
                    at: p, includingPropertiesForKeys: nil) {
                    stack.append(contentsOf: entries)
                }
            } else if let attrs = try? fm.attributesOfItem(atPath: p.path),
                      let size = attrs[.size] as? NSNumber {
                total += size.uint64Value
            }
        }
        return total
    }
}

// ---------------------------------------------------------------------------
// xpan 客户端（在引擎后台队列里使用，阻塞式）
// ---------------------------------------------------------------------------

/// precreate 返回：uploadId 为本次上传会话 id；returnType==2 表示秒传命中
/// （文件已在目标路径，无需传片与 create）；blockList 为服务端仍需上传的
/// 分片序号（也可能为空——空时调用方按本地状态文件恢复，不代表无需上传）。
struct PrecreateResult: Sendable {
    var uploadId: String?
    var returnType: Int
    var blockList: [Int]
}

/// superfile2 上传进度回调注册表：URLSession 的 didSendBodyData 只在
/// 建会话时绑定的 delegate 上回调，所以共享上传会话建的时候就挂这个
/// delegate；每次 superfile2 按任务 id 登记回调，完成即注销。回调在
/// delegate 队列上跑，只做查表 + 调闭包，不碰 actor、不进日志。
/// （baidunetgo 同款：分片上传用 counting reader，每 Read 一次就报进度；
///  这里用系统原生的 didSendBodyData，效果一样——进度按字节流推进，
///  不再等整片传完才跳一下。）
final class PcsUploadProgressDelegate: NSObject, URLSessionTaskDelegate {
    static let shared = PcsUploadProgressDelegate()
    private let lock = NSLock()
    private var handlers: [Int: @Sendable (Int64, Int64) -> Void] = [:]

    func register(taskId: Int, handler: @Sendable @escaping (Int64, Int64) -> Void) {
        lock.lock(); handlers[taskId] = handler; lock.unlock()
    }

    func unregister(taskId: Int) {
        lock.lock(); handlers[taskId] = nil; lock.unlock()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        lock.lock(); let h = handlers[task.taskIdentifier]; lock.unlock()
        h?(totalBytesSent, totalBytesExpectedToSend)
    }
}

/// URLSessionTask 的线程安全持有盒：取消时从别的 Task 里 cancel 它。
private final class UploadTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _task: URLSessionTask?
    var task: URLSessionTask? {
        get { lock.lock(); defer { lock.unlock() }; return _task }
        set { lock.lock(); defer { lock.unlock() }; _task = newValue }
    }
}

final class XpanClient {
    private let token: String
    private let session: URLSession
    /// superfile2 专用上传会话，与上面 60/120 秒的同步会话分开。
    /// 调用方可注入自带 URLProtocol 的会话（测试用），注入时直接用注入的
    /// 会话，不再自建；不注入时用进程内共享的上传会话（见 sharedUploadSession）。
    private let uploadSession: URLSession
    private let calls: Counter

    /// 进程内共享的普通会话：ephemeral，不落盘任何缓存/cookie（Nimbus
    /// 不在系统缓存目录留文件；access_token 走 query 参数，不依赖 cookie）。
    /// 之前每次 new XpanClient 都新建一个 URLSession（defaultUploader 每分片
    /// new 一个客户端，3GB/4MB=768 个分片就是 768 个会话，从不 invalidate），
    /// 每个会话自带连接池与缓存，是内存与句柄泄漏的根因之一；现在全进程
    /// 共用这两个会话，随进程结束而释放，不再逐个新建。
    private static let sharedSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    /// 进程内共享的上传会话：与 sharedSession 同为 ephemeral、无缓存。
    /// timeoutIntervalForResource 放宽到 600 秒（自适应超时的上限，见
    /// uploadTimeout(forByteCount:)）；每请求的 timeoutInterval 由
    /// superfile2 按分片大小算出后覆盖本配置的 request 超时。
    private static let sharedUploadSession: URLSession = {
        let upCfg = URLSessionConfiguration.ephemeral
        upCfg.urlCache = nil
        upCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        upCfg.timeoutIntervalForRequest = 600
        upCfg.timeoutIntervalForResource = 600
        return URLSession(configuration: upCfg,
                          delegate: PcsUploadProgressDelegate.shared, delegateQueue: nil)
    }()

    init(token: String, calls: Counter, uploadSession: URLSession? = nil) {
        self.token = token
        self.calls = calls
        self.session = Self.sharedSession
        self.uploadSession = uploadSession ?? Self.sharedUploadSession
    }

    private func makeURL(_ path: String, _ params: [(String, String)]) -> String {
        var q = "access_token=\(urlEncode(token))"
        for (k, v) in params {
            q += "&\(k)=\(urlEncode(v))"
        }
        return "\(XPAN_BASE)\(path)?\(q)"
    }

    /// xpan 接口用 errno，PCS 接口（superfile2 / create 的 31363 等）
    /// 用 error_code——两者都认，任一非 0 即抛错。只认 errno 会漏掉
    /// PCS 侧的 error_code 错误（bypy 的 _get_json_errorcode 只读
    /// error_code；OpenList 的 uploadSlice 两者都查）。
    private func check(_ v: Any) throws -> Any {
        var code: Int64 = 0
        if let e = jnum(jval(v, "errno"))?.int64Value { code = e }
        if code == 0, let ec = jnum(jval(v, "error_code"))?.int64Value { code = ec }
        if code != 0 {
            let msg = (jval(v, "errmsg") as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (jval(v, "error_msg") as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "接口返回错误"
            throw Fail("\(msg)（errno \(code)）")
        }
        return v
    }

    private func sendSync(_ req: URLRequest) throws -> Any {
        var outcome: Result<Any, Fail>!
        let sem = DispatchSemaphore(value: 0)
        let task = session.dataTask(with: req) { data, _, err in
            defer { sem.signal() }
            if let err = err {
                outcome = .failure(Fail("网络请求失败：\(err.localizedDescription)"))
                return
            }
            guard let data = data else {
                outcome = .failure(Fail("网络请求失败：没有响应数据"))
                return
            }
            let text = String(data: data, encoding: .utf8) ?? ""
            guard let parsed = try? JSONSerialization.jsonObject(with: data) else {
                outcome = .failure(Fail("接口返回无法解析：\(String(text.prefix(200)))"))
                return
            }
            outcome = .success(parsed)
        }
        task.resume()
        sem.wait()
        return try check(outcome.get())
    }

    private func get(_ path: String, _ params: [(String, String)]) throws -> Any {
        calls.inc()
        // 绝对地址：以 https:// 开头的 path 不再拼 XPAN_BASE，直接用它
        // （容量主路 GET https://pan.baidu.com/api/quota 就走这里）。
        let urlString: String
        if path.hasPrefix("https://") {
            var q = "access_token=\(urlEncode(token))"
            for (k, v) in params {
                q += "&\(k)=\(urlEncode(v))"
            }
            urlString = path.contains("?") ? "\(path)&\(q)" : "\(path)?\(q)"
        } else {
            urlString = makeURL(path, params)
        }
        guard let url = URL(string: urlString) else {
            throw Fail("接口地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        return try sendSync(req)
    }

    private func postForm(_ path: String, _ params: [(String, String)],
                          _ form: [(String, String)]) throws -> Any {
        calls.inc()
        guard let url = URL(string: makeURL(path, params)) else {
            throw Fail("接口地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let body = form.map { "\(urlEncode($0.0))=\(urlEncode($0.1))" }.joined(separator: "&")
        req.httpBody = body.data(using: .utf8)
        return try sendSync(req)
    }

    // ---- 账号 ----

    func uinfo() throws -> Any {
        try get("/nas", [("method", "uinfo")])
    }

    /// 返回 (total, used) 字节。
    /// 主路 GET https://pan.baidu.com/api/quota（只带 access_token 查询参数），
    /// 顶层解析 total/used——核对依据：alist/OpenList 的
    /// drivers/baidu_netdisk/util.go:739-757 的 quota() 就是这么调的
    /// （QuotaResp{errno, request_id, total, used}），根本不用
    /// /xpan/nas?method=quota；后者回 errno 2 Param error。
    /// 主路失败时回退 /xpan/nas?method=quota（同样解析顶层 total/used）；
    /// 两路都失败时把两路的失败原文都带上（写清接口名与 errno），
    /// 调用方 AppState 再拼进 quotaError 展示。
    func quota() throws -> (UInt64, UInt64) {
        do {
            let v = try get("https://pan.baidu.com/api/quota", [])
            let total = ju64(jval(v, "total"))
            let used = ju64(jval(v, "used"))
            guard total > 0 else {
                throw Fail("pan.baidu.com/api/quota 返回 total 缺失/为 0")
            }
            return (total, used)
        } catch let mainErr {
            do {
                let v = try get("/nas", [("method", "quota")])
                let total = ju64(jval(v, "total"))
                let used = ju64(jval(v, "used"))
                guard total > 0 else {
                    throw Fail("xpan/nas?method=quota 返回 total 缺失/为 0")
                }
                return (total, used)
            } catch let fallbackErr {
                throw Fail("全盘 API 容量查询失败：主路 pan.baidu.com/api/quota（\(errString(mainErr))），"
                    + "回退路 xpan/nas?method=quota（\(errString(fallbackErr))）")
            }
        }
    }

    // ---- 文件 ----

    func list(_ dir: String) throws -> [FileEntry] {
        let v = try get("/file", [
            ("method", "list"),
            ("dir", dir),
            ("order", "name"),
            ("limit", "1000"),
        ])
        return XpanClient.parseItems(v)
    }

    func search(_ key: String) throws -> [FileEntry] {
        let v = try get("/file", [
            ("method", "search"),
            ("key", key),
            ("recursion", "1"),
        ])
        return XpanClient.parseItems(v)
    }

    /// 取下载链接（filemetas，dlink=1）：返回 [fs_id: dlink]。
    /// 接口：GET /xpan/file?method=filemetas&fsids=[fsid,...]&dlink=1
    /// （基址 XPAN_BASE = https://pan.baidu.com/rest/2.0/xpan）。
    /// 返回体可能是 {"list": [{fs_id, dlink, ...}]} 或 {"info": [...] }，两者都兼容。
    /// 注意：
    /// - 返回的 dlink 本身不含 access_token，调用方发 Range 请求时再拼
    ///   `&access_token=<token>`；token 只从 LocalStore 读取，绝不写入日志。
    /// - 同步风格（复用已有的 get/sendSync），调用方须在后台队列/Task.detached
    ///   里调用，不要在主线程直接调。
    func filemetas(fsids: [Int64], dlink: Bool = true) throws -> [Int64: String] {
        guard !fsids.isEmpty else { return [:] }
        let fsidsJson = "[" + fsids.map(String.init).joined(separator: ",") + "]"
        let v = try get("/file", [
            ("method", "filemetas"),
            ("fsids", fsidsJson),
            ("dlink", dlink ? "1" : "0"),
        ])
        var out: [Int64: String] = [:]
        let items = jarr(jval(v, "list")) ?? jarr(jval(v, "info")) ?? []
        for it in items {
            let id = ji64(jval(it, "fs_id"))
            guard id != 0 else { continue }
            if let link = jval(it, "dlink") as? String, !link.isEmpty {
                out[id] = link
            }
        }
        return out
    }

    // ---- 上传（官方方式：precreate → superfile2 → create） ----
    //
    // 约束（与 filemetas 一致）：同步风格，token 从 LocalStore 读，不进日志；
    // 调用方须在后台队列 / Task.detached 里调用，不要在主线程直接调。
    // superfile2 例外：本身就是 async，用独立的上传会话（进程内共享，
    // 见 sharedUploadSession），超时按分片大小自适应（见 uploadTimeout）。
    //
    // 注意：设计前提（用户明确）——百度开放平台 API 可以全盘上传，
    // skill 的 API 只能上传 /apps 目录。所以主流程是直接用本接口上传到
    // 用户选的目标目录（全盘直传）；只有直接上传报无权访问（errno 31064
    // 一类）时，UploadRunner 才兜底回退到 /apps/bdpan 中转再 move 归位
    // （见 UploadEngine.swift 文件头注释；主次关系与回退逻辑未经真机验证）。

    private static func jsonStringArray(_ values: [String]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: values)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    /// 预创建上传：POST /file?method=precreate。
    /// - Parameters:
    ///   - path: 目标全盘路径（主流程为用户选的目标目录 destDir/<文件名>；
    ///     兜底回退时为 /apps/bdpan/<文件名>）。
    ///   - size: 文件总字节数。
    ///   - blockList: 全部 chunk 的 MD5（hex 小写），按分片顺序。
    ///   - rtype: 1=上传文件（默认）。与 createFile 保持一致（都传 1）。
    ///     alist/OpenList 的 baidu_netdisk driver.go 里 precreate 用 rtype 3
    ///     （drivers/baidu_netdisk/driver.go:754），但 3 在百度开放平台文档里
    ///     的确切含义本次未能核实（pan.baidu.com/union/doc 域名被屏蔽，取不到
    ///     文档原文）；Nimbus 用 rtype 1 调 precreate 已在真机上成功返回
    ///     uploadid 与剩余分片列表，不盲目改成未经核实的 3。
    ///   - contentMD5: 整文件 MD5（hex）；sliceMD5: 前 256KB 的 MD5。
    ///     照 alist Put 的做法（driver.go:538/761-769）：首次 precreate
    ///     才带这两个字段，服务端可据此秒传（returnType==2）；31363 恢复轮
    ///     重新 precreate 时不带（alist 恢复时传 ""，driver.go:681）。
    ///     两个都为空时不发这两个字段，与旧行为一致。
    /// - Returns: uploadId / returnType / 服务端仍需上传的分片序号。
    ///   returnType==2 为秒传命中。errno 非 0 时 check() 抛 Fail（文案含 errno）。
    func precreate(path: String, size: UInt64, blockList: [String], rtype: Int = 1,
                   contentMD5: String = "", sliceMD5: String = "") throws -> PrecreateResult {
        var form: [(String, String)] = [
            ("path", path),
            ("size", String(size)),
            ("autoinit", "1"),
            ("block_list", Self.jsonStringArray(blockList)),
            ("rtype", String(rtype)),
        ]
        if !contentMD5.isEmpty, !sliceMD5.isEmpty {
            form.append(("content-md5", contentMD5))
            form.append(("slice-md5", sliceMD5))
        }
        let v = try postForm("/file", [("method", "precreate")], form)
        let uploadId = (jval(v, "uploadid") as? String).flatMap { $0.isEmpty ? nil : $0 }
        let returnType = Int(ji64(jval(v, "return_type")))
        var remaining: [Int] = []
        if let arr = jarr(jval(v, "block_list")) {
            for it in arr {
                // 只认 JSON 数字：服务端返回的是分片序号（OpenList/rclone：
                // precreate 的 block_list 是 []int，调用方按序号算偏移）。
                // 不要用 jnum——它会把非数字字符串映成 0；若服务端某天
                // 返回 MD5 字符串，全部会坍缩成 {0}，调用方会误以为除
                // 0 号外的分片都已传完、只传 1 片就去合并，正是 31363
                // block miss 的成因。非数字元素直接丢弃，丢完后列表为空
                // 时调用方按“未知”处理（本地断点或全量上传），绝不少传。
                if let n = it as? NSNumber { remaining.append(n.intValue) }
            }
        }
        return PrecreateResult(uploadId: uploadId, returnType: returnType, blockList: remaining)
    }

    /// 取上传 host 列表：GET /file?method=locateupload。
    /// best-effort：返回体形态不固定，尽力解析 host 字段；任何失败（网络、
    /// errno、解析）都返回空数组，不抛错，调用方忽略即可。
    func locateUpload() throws -> [String] {
        guard let v = try? get("/file", [("method", "locateupload")]) else { return [] }
        var hosts: [String] = []
        // 兼容几种返回形态：{"list":[{"host":...}]} / {"host":[...]} / {"hosts":[...]}
        if let list = jarr(jval(v, "list")) {
            for it in list {
                if let h = jval(it, "host") as? String, !h.isEmpty { hosts.append(h) }
            }
        }
        if hosts.isEmpty, let arr = jarr(jval(v, "host")) ?? jarr(jval(v, "hosts")) {
            for it in arr {
                if let h = it as? String, !h.isEmpty { hosts.append(h) }
            }
        }
        var seen = Set<String>()
        return hosts.filter { seen.insert($0).inserted }
    }

    /// 合并分片创建文件：POST /file?method=create。
    /// 0 字节文件走 precreate + 本接口（空 block_list），不调 superfile2。
    /// - Parameter uploadId: precreate 返回的本次上传会话 id，**必须传**。
    ///   根因（31363 仍失败）：旧版 create 只发 path/size/block_list/rtype/
    ///   isdir，根本没传 uploadid；服务端收不到会话 id，就找不到 superfile2
    ///   按该 uploadid 存下的分片，合并时报 block miss（errno 31363），
    ///   哪怕分片全部传完、四个诊断数字全部一致。
    ///   核对（alist/OpenList baidu_netdisk driver.go，Put step.3，约 714 行）：
    ///   `d.create(path, streamSize, 0, precreateResp.Uploadid, blockListStr,
    ///   &newFile, mtime, ctime)`——create 的第 4 个参数就是 precreate 返回
    ///   的 Uploadid；go-bdpan SDK 的 CreateFileReq 也是
    ///   NewCreateFileReq(path, size, isdir, uploadid, blockList)。
    ///   阶段续传只重试合并时，传的必须是旧 uploadId（分片是在它名下传的），
    ///   不能传新 precreate 的 id、也不能不传。
    ///   rtype 与 precreate 保持一致（都传 1）。
    func createFile(path: String, uploadId: String, size: UInt64, blockList: [String], rtype: Int = 1) throws {
        _ = try postForm("/file", [("method", "create")], [
            ("path", path),
            ("size", String(size)),
            ("uploadid", uploadId),
            ("block_list", Self.jsonStringArray(blockList)),
            ("rtype", String(rtype)),
            ("isdir", "0"),
        ])
    }

    /// 自适应分片超时（秒）：按 128KB/s 估算上行耗时，
    /// timeout = clamp(分片字节 / 128KB, 最小 60 秒, 最大 600 秒)。
    /// 4MB 分片约 32 秒→取下限 60 秒；32MB 分片约 256 秒。之前写死 30 秒，
    /// 上行稍慢的 3GB 大文件分片必超时、重试 3 次仍失败，改后按分片大小算。
    static func uploadTimeout(forByteCount byteCount: Int) -> TimeInterval {
        guard byteCount > 0 else { return 60 }
        return min(600, max(60, Double(byteCount) / 131_072.0))
    }

    /// 上传一个分片：POST https://d.pcs.baidu.com/rest/2.0/pcs/superfile2
    /// ?method=upload&type=tmpfile&path=<urlEncode>&uploadid=<>&partseq=<>
    /// &access_token=<token>，multipart/form-data 单字段 file。
    ///
    /// multipart 格式（每分片一个请求）：
    ///   --<boundary>\r\n
    ///   Content-Disposition: form-data; name="file"; filename="<partseq>"\r\n
    ///   Content-Type: application/octet-stream\r\n
    ///   \r\n
    ///   <分片原始字节>\r\n
    ///   --<boundary>--\r\n
    /// 注意：
    /// - filename 直接用 partseq 数字（无扩展名），与百度 PCS superfile2 约定一致。
    /// - 流式上传：multipart 体先分段写到 LocalStore 数据目录下的临时文件
    ///   （Transfers/UploadTmp/<uuid>-<partseq>.tmp：header、分片 Data、footer
    ///   各写一次），再用 uploadSession.upload(for:fromFile:) 流式上传，
    ///   成功/失败都删临时文件。之前是 multipartBody 把整片 Data 再复制一
    ///   份拼进一个 Data 当 httpBody，4 并发 × 大分片 + URLSession 持有 =
    ///   几百 MB；现在内存里不再有第二份分片（multipartBody 已删除）。
    /// - 超时自适应（见 uploadTimeout）：每请求 timeoutInterval 按分片大小
    ///   算出（60~600 秒），uploadSession 的 timeoutIntervalForResource
    ///   也是 600 秒；超时抛 URLError，由调用方按分片重试。
    /// - 成功判定：HTTP 2xx 且返回 JSON 里 errno 与 error_code 都缺失或为 0。
    ///   PCS 接口用 error_code（bypy 的 _get_json_errorcode 只读 error_code，
    ///   OpenList 的 uploadSlice 两者都查）；只查 errno 会把带 error_code 的
    ///   200 响应误判为成功，分片实际没存下、进度却到 100%，合并时报 31363。
    ///   另校验返回的 md5（bypy _upload_slice_act 逐片比对服务端返回的 md5
    ///   与本地分片 MD5，不一致即重传该片）：md5 字段存在且非空时必须与本地
    ///   分片 MD5 一致，否则按分片失败处理（调用方重试该片）；字段缺失时不卡。
    /// - 失败文案带全上下文：分片号、HTTP 状态（拿不到响应时写“无响应/超时”）、
    ///   errno/error_code（有的话）、分片大小、所用超时秒数；已传进度由调用方
    ///   UploadEngine 的进度事件写，这里不重复。
    /// - URL 里含 access_token：绝不打印、绝不写日志（本函数无任何日志）。
    /// - Parameter onProgress: 每发一批字节回调（已发字节，总字节）：
    ///   调用方据此报上传进度，进度按字节流推进，不再等整片传完才跳。
    ///   为 nil 时走原来的 upload(for:fromFile:)（无进度回调）。
    func superfile2(path: String, uploadId: String, partseq: Int, data: Data,
                    onProgress: (@Sendable (Int64, Int64) -> Void)? = nil) async throws {
        let timeout = Self.uploadTimeout(forByteCount: data.count)
        let sizeText = fmtSize(UInt64(data.count))
        func fail(_ httpDesc: String, _ reason: String) -> Fail {
            Fail("分片 \(partseq) 上传失败（\(httpDesc)/超时 \(Int(timeout)) 秒，\(sizeText)）：\(reason)")
        }
        let urlString = "https://d.pcs.baidu.com/rest/2.0/pcs/superfile2"
            + "?method=upload&type=tmpfile"
            + "&path=\(urlEncode(path))"
            + "&uploadid=\(urlEncode(uploadId))"
            + "&partseq=\(partseq)"
            + "&access_token=\(urlEncode(token))"
        guard let url = URL(string: urlString) else {
            throw fail("无响应/超时", "上传地址无效")
        }
        let boundary = "NimbusBoundary-\(UUID().uuidString)"
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        // multipart 体写临时文件：分段写，不再把整片拷进一个 Data。
        let tmpDir = LocalStore.uploadTmpDir()
        do {
            try FileManager.default.createDirectory(
                at: tmpDir, withIntermediateDirectories: true)
        } catch {
            throw fail("无响应/超时", "无法创建上传临时目录：\(errString(error))")
        }
        let tmpURL = tmpDir.appendingPathComponent("\(UUID().uuidString)-\(partseq).tmp")
        guard FileManager.default.createFile(atPath: tmpURL.path, contents: nil) else {
            throw fail("无响应/超时", "无法创建上传临时文件")
        }
        do {
            let handle = try FileHandle(forWritingTo: tmpURL)
            defer { try? handle.close() }
            try handle.write(contentsOf: Data("--\(boundary)\r\n".utf8))
            try handle.write(contentsOf: Data(
                "Content-Disposition: form-data; name=\"file\"; filename=\"\(partseq)\"\r\n".utf8))
            try handle.write(contentsOf: Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
            try handle.write(contentsOf: data)
            try handle.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
        } catch let f as Fail {
            try? FileManager.default.removeItem(at: tmpURL)
            throw f
        } catch {
            try? FileManager.default.removeItem(at: tmpURL)
            throw fail("无响应/超时", "写入上传临时文件失败：\(errString(error))")
        }
        // 流式上传：URLSession 直接从临时文件读，不再把请求体驻留内存。
        // 成功/失败都删临时文件（defer 在函数返回/抛错时执行）。
        defer { try? FileManager.default.removeItem(at: tmpURL) }
        let respData: Data
        let resp: URLResponse
        do {
            if let onProgress {
                (respData, resp) = try await uploadWithProgress(
                    req: req, file: tmpURL, onProgress: onProgress)
            } else {
                (respData, resp) = try await uploadSession.upload(for: req, fromFile: tmpURL)
            }
        } catch {
            // 超时 / 断网等：URLSession 抛 URLError，无 HTTP 响应。
            throw fail("无响应/超时", errString(error))
        }
        guard let http = resp as? HTTPURLResponse else {
            throw fail("无响应/超时", "无 HTTP 响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: respData, encoding: .utf8) ?? ""
            let detail = body.isEmpty
                ? "服务端返回 HTTP \(http.statusCode)"
                : "服务端返回 HTTP \(http.statusCode)：\(String(body.prefix(200)))"
            throw fail("HTTP \(http.statusCode)", detail)
        }
        if let parsed = try? JSONSerialization.jsonObject(with: respData) {
            // PCS 接口用 error_code，也可能用 errno：两者都查（见本函数
            // 文档注释）。任一非 0 即失败，绝不能记为已完成。
            var code: Int64 = 0
            if let e = jnum(jval(parsed, "errno"))?.int64Value { code = e }
            if code == 0, let ec = jnum(jval(parsed, "error_code"))?.int64Value { code = ec }
            if code != 0 {
                let msg = (jval(parsed, "error_msg") as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (jval(parsed, "errmsg") as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? "分片上传失败"
                throw fail("HTTP \(http.statusCode)", "\(msg)（errno \(code)）")
            }
            // 服务端返回的分片 MD5：存在且非空时必须与本地分片一致，
            // 否则该片实际没存下——按分片失败处理，调用方重试该片，
            // 不能记为已完成（否则进度到 100% 后合并报 31363）。
            if let serverMD5 = jval(parsed, "md5") as? String, !serverMD5.isEmpty {
                let localMD5 = Insecure.MD5.hash(data: data)
                    .map { String(format: "%02x", $0) }.joined()
                if serverMD5.lowercased() != localMD5 {
                    throw fail("HTTP \(http.statusCode)",
                               "分片 \(partseq) MD5 不一致（本地 \(localMD5)，服务端 \(serverMD5)），疑似分片未存下，将重试该分片")
                }
            }
        }
    }

    /// 带进度的流式上传：uploadTask + delegate 的 didSendBodyData 報进度。
    /// 用 continuation 桥回 async；外层 Task 取消时 cancel 底下的任务；
    /// 完成/失败都注销回调。注入的测试会话若没挂 delegate，进度回调
    /// 不触发，但上传本身照常走完（只是没进度）。
    private func uploadWithProgress(req: URLRequest, file: URL,
                                    onProgress: @Sendable @escaping (Int64, Int64) -> Void
    ) async throws -> (Data, URLResponse) {
        let box = UploadTaskBox()
        return try await withTaskCancellationHandler(operation: {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, URLResponse), Error>) in
                // taskRef 先声明：完成回调里要按任务 id 注销回调，不能在
                // let task = ... { ... task ... } 里自引（编译不过）。
                var taskRef: URLSessionTask?
                let task = uploadSession.uploadTask(with: req, fromFile: file) { data, resp, error in
                    if let t = taskRef {
                        PcsUploadProgressDelegate.shared.unregister(taskId: t.taskIdentifier)
                    }
                    if let error {
                        cont.resume(throwing: error)
                        return
                    }
                    guard let data, let resp else {
                        cont.resume(throwing: Fail("上传无响应"))
                        return
                    }
                    cont.resume(returning: (data, resp))
                }
                taskRef = task
                box.task = task
                PcsUploadProgressDelegate.shared.register(taskId: task.taskIdentifier, handler: onProgress)
                task.resume()
            }
        }, onCancel: {
            box.task?.cancel()
        })
    }

    func createDir(_ path: String) throws {
        do {
            _ = try postForm("/file", [("method", "create")], [
                ("path", path),
                ("isdir", "1"),
                ("rtype", "0"),
            ])
        } catch {
            if let f = error as? Fail, f.description.contains("-8") { return } // 已存在
            throw error
        }
    }

    /// filemanager：opera = move / copy / rename / delete
    /// filelist 形如 [{"path":..,"dest":..,"newname":..}] 或删除时为 ["/path", ...]
    func filemanager(_ opera: String, _ filelist: [Any]) throws {
        let data = try JSONSerialization.data(withJSONObject: filelist)
        let filelistStr = String(data: data, encoding: .utf8) ?? "[]"
        _ = try postForm("/file", [
            ("method", "filemanager"),
            ("opera", opera),
        ], [
            ("async", "0"),
            ("filelist", filelistStr),
            ("ondup", "newcopy"),
        ])
    }

    func rename(_ path: String, _ newName: String) throws {
        try filemanager("rename", [["path": path, "newname": newName]])
    }

    func moveTo(_ path: String, _ destDir: String) throws {
        try moveToAs(path, destDir, baseName(path))
    }

    /// 带指定目标文件名的 move（filemanager move 的 newname 字段）。
    /// 用于归位时目标已存在同名文件：调用方先算出不冲突的新名再移。
    func moveToAs(_ path: String, _ destDir: String, _ newName: String) throws {
        try filemanager("move", [["path": path, "dest": destDir, "newname": newName]])
    }

    /// 归位专用：把 src 移到 destDir，同名时自动改名不报错。
    /// 背景：转存归位报 errno 12——百度 filemanager 的 12 是目标同名冲突
    /// （同名文件已在目标目录；ondup=newcopy 只对部分操作生效，move 撞名
    /// 时仍报 12）。修法照百度网盘客户端的做法：目标已存在同名文件时，
    /// 在扩展名前加“ (1)”/“ (2)”…后缀（`名 (1).rar`、`名 (1)`），直到不冲突
    /// 再移；返回实际落盘的文件名，调用方按它报成功文案。
    /// destDir 列表读不到时不猜测，直接原样移（失败原文照常上抛）。
    /// - Returns: 实际移过去的文件名。
    func moveToUnique(_ path: String, _ destDir: String) throws -> String {
        let name = baseName(path)
        guard let items = try? list(destDir) else {
            try moveTo(path, destDir)
            return name
        }
        let existing = Set(items.map { $0.name })
        guard existing.contains(name) else {
            try moveTo(path, destDir)
            return name
        }
        let (stem, ext) = splitNameExt(name)
        var i = 1
        while true {
            let cand = ext.isEmpty ? "\(stem) (\(i))" : "\(stem) (\(i)).\(ext)"
            if !existing.contains(cand) {
                try moveToAs(path, destDir, cand)
                return cand
            }
            i += 1
        }
    }

    func copyTo(_ path: String, _ destDir: String) throws {
        try filemanager("copy", [["path": path, "dest": destDir, "newname": baseName(path)]])
    }

    func deletePaths(_ paths: [String]) throws {
        try filemanager("delete", paths.map { $0 as Any })
    }

    // ---- 回收站 ----
    // 接口（百度网盘开放平台 xpan/file）：
    //   列表  GET  method=listrecycle
    //   还原  POST method=restore，表单 fsidlist=[fsid,...]
    //   彻底删除 POST method=delete，表单 fsidlist=[fsid,...]
    //   清空 = 先列表取全部 fsid，再 delete

    /// 返回（解析出的条目，诊断文案）：诊断只含接口返回的键名与条数，
    /// 不含 token、不含文件名/路径——供回收站页直接展示，省得再猜是
    /// “没请求”“请求失败”还是“服务器真说 0 条”（2026-11-29 用户反馈
    /// 回收站多次修不好：请求/解析/触发链路已逐段查过无错，剩下的可能
    /// 只能是服务端对这个 token 返回空，必须把原样返回摊在界面上）。
    func recycleList() throws -> (items: [FileEntry], diag: String) {
        // 接口已核对（2026-11-29）：GET https://pan.baidu.com/rest/2.0/xpan/file
        // ?method=listrecycle&start=0&limit=1000，返回 {"errno":0,"list":[...]}，
        // 每项含 fs_id/path/server_filename/size/server_mtime/server_ctime/isdir
        // 及 remaining_time——与 holys/baidu-pcs 的 ListRecycleResponse
        // （List []*File `json:"list"`）及 Ruby baidu-sdk 的 listrecycle
        // （GET /file，method=listrecycle，start/limit）一致；"list" 键没错，
        // errno 由 get→check 校验，非 0 即抛 Fail（含 errno），不会静默吞错。
        let v = try get("/file", [("method", "listrecycle"),
                                  ("start", "0"), ("limit", "1000")])
        let items = XpanClient.parseItems(v)
        let keys = (jdict(v)?.keys.sorted() ?? []).joined(separator: ",")
        let listCount = jarr(jval(v, "list"))?.count ?? -1
        var diag = "接口返回 errno 0 · 返回键：\(keys.isEmpty ? "（无）" : keys) · list 含 \(listCount) 项"
        if let first = jarr(jval(v, "list"))?.first {
            let fkeys = (jdict(first)?.keys.sorted() ?? []).joined(separator: ",")
            diag += " · 首项字段：\(fkeys)"
        }
        if !items.isEmpty { return (items, diag) }
        // xpan 说 0 项：再探 PCS 同源接口（同 token、同账号回收站的另一路
        // 读法，pcs.baidu.com/rest/2.0/pcs/file 也认 access_token）：有
        // 结果就用它；探路失败只记进诊断，不抛错、不覆盖 xpan 的结果。
        // （2026-11-30 实测：xpan errno 0、list 0 项，客户端链路已查无错，
        // 只能是服务端对这个 token 这样回，必须换一路读法交叉验证。）
        do {
            let pv = try get("https://pcs.baidu.com/rest/2.0/pcs/file",
                             [("method", "listrecycle"),
                              ("start", "0"), ("limit", "1000")])
            let pitems = XpanClient.parseItems(pv)
            diag += " · PCS 备用：list 含 \(jarr(jval(pv, "list"))?.count ?? -1) 项"
            if !pitems.isEmpty { return (pitems, diag) }
        } catch {
            diag += " · PCS 备用失败：\(errString(error))"
        }
        return (items, diag)
    }

    private static func fsidlist(_ fsids: [String]) -> String {
        let arr: [Any] = fsids.map { s in
            if let n = Int64(s) { return NSNumber(value: n) }
            return s as Any
        }
        let data = (try? JSONSerialization.data(withJSONObject: arr)) ?? Data()
        return String(data: data, encoding: .utf8) ?? "[]"
    }

    func recycleRestore(_ fsids: [String]) throws {
        _ = try postForm("/file", [("method", "restore")], [
            ("fsidlist", XpanClient.fsidlist(fsids)),
        ])
    }

    func recycleDelete(_ fsids: [String]) throws {
        if fsids.isEmpty { return }
        _ = try postForm("/file", [("method", "delete")], [
            ("fsidlist", XpanClient.fsidlist(fsids)),
        ])
    }

    func recycleClear() throws {
        let items = try recycleList().items
        try recycleDelete(items.map { $0.fsid })
    }

    static func parseItems(_ v: Any) -> [FileEntry] {
        var out: [FileEntry] = []
        if let list = jarr(jval(v, "list")) {
            for it in list {
                let fsid: String
                if let n = jnum(jval(it, "fs_id")) {
                    fsid = n.stringValue
                } else if let s = jval(it, "fs_id") as? String {
                    fsid = s
                } else {
                    fsid = ""
                }
                // 文件名：listrecycle 的项未必带 server_filename（PCS 的
                // File 结构只有 path/size/fs_id/isdir 等字段），没名字时
                // 用 path 的末段兜底，否则整行名字空白、看起来像没数据。
                // path 先算：name 的兜底要用到它。
                let path = (jval(it, "path") as? String)
                    ?? (jval(it, "absolute_path") as? String) ?? ""
                var name = (jval(it, "server_filename") as? String)
                    ?? (jval(it, "filename") as? String) ?? ""
                if name.isEmpty { name = baseName(path) }
                out.append(FileEntry(
                    fsid: fsid,
                    name: name,
                    path: path,
                    isDir: ji64(jval(it, "isdir")) == 1,
                    size: ju64(jval(it, "size")),
                    mtime: ji64(jval(it, "server_mtime")),
                    ctime: ji64(jval(it, "server_ctime")),
                    category: ji64(jval(it, "category"))
                ))
            }
        }
        // 文件夹排前面，再按名
        out.sort {
            if $0.isDir != $1.isDir { return $0.isDir && !$1.isDir }
            return $0.name.lowercased() < $1.name.lowercased()
        }
        return out
    }
}
