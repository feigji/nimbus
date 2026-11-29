import Foundation

// 自研全盘 API 客户端：百度网盘开放平台 xpan REST 接口（移植自 Rust 版 xpan.rs，
// 调用方式与 Muse 连接器 custom.baidu-netdisk 的 baidu.py 一致：
// 基址 https://pan.baidu.com/rest/2.0/xpan，access_token 走 query 参数）。
//
// token 由用户在设置页粘贴，保存在 ~/Library/Application Support/BdPan/token.txt
// （权限 0600），不硬编码、不随包分发。

let XPAN_BASE = "https://pan.baidu.com/rest/2.0/xpan"
let BDPAN_ZONE = "/apps/bdpan"
let SHARE_RELAY_DIR = "/apps/bdpan/分享中转"

// ---------------------------------------------------------------------------
// 本地目录与 token 存取
// ---------------------------------------------------------------------------

enum LocalStore {
    static func appSupportDir() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/BdPan", isDirectory: true)
    }

    static func cacheDir() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/BdPan", isDirectory: true)
    }

    static func tokenPath() -> URL {
        appSupportDir().appendingPathComponent("token.txt")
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

final class XpanClient {
    private let token: String
    private let session: URLSession
    private let calls: Counter

    init(token: String, calls: Counter) {
        self.token = token
        self.calls = calls
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        cfg.timeoutIntervalForResource = 120
        self.session = URLSession(configuration: cfg)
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
