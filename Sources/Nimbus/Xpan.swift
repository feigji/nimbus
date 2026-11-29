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

    /// 确保根目录及各子目录存在（启动与首次写盘前调用）。
    static func ensureDataDirs() {
        let fm = FileManager.default
        for dir in [appSupportDir(), cacheDir(), logsDir(),
                    transferStatesDir(.download), transferStatesDir(.upload)] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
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

final class XpanClient {
    private let token: String
    private let session: URLSession
    /// superfile2 专用短超时会话（每分片 30 秒），与上面 60/120 秒的同步
    /// 会话分开，不改现有 session。调用方也可注入自带 URLProtocol 的会话
    /// （测试用），注入时直接用注入的会话，不再自建。
    private let uploadSession: URLSession
    private let calls: Counter

    init(token: String, calls: Counter, uploadSession: URLSession? = nil) {
        self.token = token
        self.calls = calls
        // ephemeral 会话：不落盘任何缓存/cookie（Nimbus 不在系统缓存目录
        // 留文件；access_token 走 query 参数，不依赖 cookie）。
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: cfg)
        if let uploadSession {
            self.uploadSession = uploadSession
        } else {
            let upCfg = URLSessionConfiguration.ephemeral
            upCfg.urlCache = nil
            upCfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            upCfg.timeoutIntervalForRequest = 30
            upCfg.timeoutIntervalForResource = 30
            self.uploadSession = URLSession(configuration: upCfg)
        }
    }

    private func makeURL(_ path: String, _ params: [(String, String)]) -> String {
        var q = "access_token=\(urlEncode(token))"
        for (k, v) in params {
            q += "&\(k)=\(urlEncode(v))"
        }
        return "\(XPAN_BASE)\(path)?\(q)"
    }

    private func check(_ v: Any) throws -> Any {
        if let errno = jnum(jval(v, "errno"))?.int64Value, errno != 0 {
            let msg = (jval(v, "errmsg") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "接口返回错误"
            throw Fail("\(msg)（errno \(errno)）")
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
        guard let url = URL(string: makeURL(path, params)) else {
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

    /// 返回 (total, used) 字节
    func quota() throws -> (UInt64, UInt64) {
        let v = try get("/nas", [("method", "quota")])
        return (ju64(jval(v, "total")), ju64(jval(v, "used")))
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
    // superfile2 例外：本身就是 async，用独立的 30 秒上传会话。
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
    ///   - rtype: 1=上传文件（默认）。
    /// - Returns: uploadId / returnType / 服务端仍需上传的分片序号。
    ///   returnType==2 为秒传命中。errno 非 0 时 check() 抛 Fail（文案含 errno）。
    func precreate(path: String, size: UInt64, blockList: [String], rtype: Int = 1) throws -> PrecreateResult {
        let v = try postForm("/file", [("method", "precreate")], [
            ("path", path),
            ("size", String(size)),
            ("autoinit", "1"),
            ("block_list", Self.jsonStringArray(blockList)),
            ("rtype", String(rtype)),
        ])
        let uploadId = (jval(v, "uploadid") as? String).flatMap { $0.isEmpty ? nil : $0 }
        let returnType = Int(ji64(jval(v, "return_type")))
        var remaining: [Int] = []
        if let arr = jarr(jval(v, "block_list")) {
            for it in arr {
                if let n = jnum(it) { remaining.append(n.intValue) }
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
    func createFile(path: String, size: UInt64, blockList: [String], rtype: Int = 1) throws {
        _ = try postForm("/file", [("method", "create")], [
            ("path", path),
            ("size", String(size)),
            ("block_list", Self.jsonStringArray(blockList)),
            ("rtype", String(rtype)),
            ("isdir", "0"),
        ])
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
    /// - 每个分片 30 秒超时（独立 uploadSession + 每次请求 timeoutInterval=30，
    ///   不改现有 60/120 秒会话）；超时抛 URLError，由调用方按分片重试。
    /// - 成功判定：HTTP 2xx 且返回 JSON 里 errno 缺失或为 0；非 2xx 或
    ///   errno!=0 抛 Fail。成功体通常还带 md5/path，本接口不校验 md5。
    /// - URL 里含 access_token：绝不打印、绝不写日志（本函数无任何日志）。
    func superfile2(path: String, uploadId: String, partseq: Int, data: Data) async throws {
        let urlString = "https://d.pcs.baidu.com/rest/2.0/pcs/superfile2"
            + "?method=upload&type=tmpfile"
            + "&path=\(urlEncode(path))"
            + "&uploadid=\(urlEncode(uploadId))"
            + "&partseq=\(partseq)"
            + "&access_token=\(urlEncode(token))"
        guard let url = URL(string: urlString) else {
            throw Fail("分片 \(partseq) 上传地址无效")
        }
        let boundary = "NimbusBoundary-\(UUID().uuidString)"
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.multipartBody(boundary: boundary, filename: "\(partseq)", data: data)
        let (respData, resp) = try await uploadSession.data(for: req)
        guard let http = resp as? HTTPURLResponse else {
            throw Fail("分片 \(partseq) 上传无响应")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw Fail("分片 \(partseq) 上传失败（HTTP \(http.statusCode)）")
        }
        if let parsed = try? JSONSerialization.jsonObject(with: respData),
           let errno = jnum(jval(parsed, "errno"))?.int64Value, errno != 0 {
            let msg = (jval(parsed, "errmsg") as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? "分片上传失败"
            throw Fail("\(msg)（errno \(errno)）")
        }
    }

    /// multipart/form-data 请求体：单字段 file，filename 为调用方传入的值。
    /// boundary 由调用方生成（UUID，不会出现在分片数据里）；每段之间用 CRLF。
    private static func multipartBody(boundary: String, filename: String, data: Data) -> Data {
        var body = Data()
        body.append(Data("--\(boundary)\r\n".utf8))
        body.append(Data("Content-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\n".utf8))
        body.append(Data("Content-Type: application/octet-stream\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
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
        try filemanager("move", [["path": path, "dest": destDir, "newname": baseName(path)]])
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

    func recycleList() throws -> [FileEntry] {
        let v = try get("/file", [("method", "listrecycle")])
        return XpanClient.parseItems(v)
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
        let items = try recycleList()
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
                let name = (jval(it, "server_filename") as? String)
                    ?? (jval(it, "filename") as? String) ?? ""
                let path = (jval(it, "path") as? String)
                    ?? (jval(it, "absolute_path") as? String) ?? ""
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
