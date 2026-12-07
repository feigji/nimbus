import Foundation

// 后台引擎：所有耗时操作（bdpan 子进程、xpan HTTP）都在引擎串行队列里跑，
// UI 线程只发 Job、收 JobResult，永不阻塞。（移植自 Rust 版 engine.rs）

// ---------------------------------------------------------------------------
// bdpan 定位
// ---------------------------------------------------------------------------

struct BdPan {
    var bin: String
    var loginScript: String?
}

/// 定位顺序：.app 包内 Resources/Nimbus (bdpan) → 可执行文件同目录 → ~/.local/bin/bdpan
/// 注意：bdpan CLI 自身的登录配置在 ~/.config/bdpan/，那是第三方 CLI
/// 自有的目录，不属于 Nimbus。Nimbus 不重定向它的 HOME/XDG，也不去
/// 动它——Nimbus 自己写的文件只在 ~/Library/Application Support/Nimbus/ 下。
/// 包内二进制叫 Nimbus (bdpan)（v0.5.35：活动监视器里搜 Nimbus 就能找到它）；
/// Resources 里另有一个同名符号链接 bdpan 指向它——login.sh 是从 PATH 里
/// 找 bdpan 的，runLoginScript 会把 Resources 放进 PATH，链接不断登录路。
func locateBdpan() -> BdPan? {
    let fm = FileManager.default
    var candidates: [(String, String?)] = []
    let exe = Bundle.main.executablePath ?? ""
    if !exe.isEmpty {
        let dir = (exe as NSString).deletingLastPathComponent
        let resources = (dir as NSString).appendingPathComponent("../Resources")
        candidates.append((
            (resources as NSString).appendingPathComponent("Nimbus (bdpan)"),
            (resources as NSString).appendingPathComponent("scripts/login.sh")
        ))
        candidates.append(((dir as NSString).appendingPathComponent("Nimbus (bdpan)"), nil))
    }
    let home = fm.homeDirectoryForCurrentUser.path
    candidates.append(((home as NSString).appendingPathComponent(".local/bin/bdpan"), nil))
    for (bin, script) in candidates {
        if fm.fileExists(atPath: bin) {
            let s = script.flatMap { fm.fileExists(atPath: $0) ? $0 : nil }
            return BdPan(bin: bin, loginScript: s)
        }
    }
    return nil
}

// ---------------------------------------------------------------------------
// 任务定义
// ---------------------------------------------------------------------------

enum Job {
    // 登录态检查：bdpan OAuth 的登录态（login.sh 授权的那个登录）。
    // 注意：有 token 时也不改走 xUinfo，原因见 execute(.whoami) 的注释
    // （uinfo 字段映射 + 退出登录语义），保留 bdpan 子进程。
    case whoami
    // 兜底容量（bdpan quota）。有 token 时 refreshQuota() 优先走 xQuota；
    // 本 Job 只在无 token（refreshQuota 的 else 分支）或 xQuota 失败后才发，
    // 是 xpan 失败时的 bdpan 兜底——Engine 内不要把它再转回 withXpan，
    // 否则兜底会在 xpan 刚失败时又调一次 xpan，bdpan 兜底就永远走不到了。
    case quotaBd
    // bdpan OAuth 登录流程：开放 API 没有“弹浏览器走 OAuth”的等价物，
    // token 是用户在设置页粘贴的；登录必须走 bdpan 子进程（login.sh）。
    case loginScript
    // 退出登录：开放 API 没有退出登录接口，只能走 bdpan logout。
    case logout
    // 转存：开放 API 没有“分享链接转存”接口，只能走 bdpan transfer。
    case transferList(url: String, pwd: String, sourceDir: String)
    case transferGo(url: String, pwd: String, fsids: [String]?, names: [String], dest: String)
    // bdpan 区浏览。仅无 token 时发（loadDir() 有 token 时走 xList）；
    // 无 token 用户的 fallback，必须保留。
    case lsBd(dir: String, target: ListTarget)
    // 分享：开放平台的创建分享接口是付费接口，不走它；走 bdpan share。
    // （全盘文件先由 doShare 用进程内 xpan copy 到中转区，再 bdpan share。）
    case share(fullPath: String, period: Int64)
    // bdpan 区文件正文（bdpan get-content）。全盘文件不走这里：
    // FilesView.readContent 只对 /apps/bdpan/ 路径发本 Job，其余走
    // AppState.readContentFullDisk → TransferEngine.fetchTextPreview（进程内）。
    case getContent(fsid: String)
    // xpan
    case xList(dir: String, target: ListTarget)
    case xSearch(key: String)
    case xUinfo
    case xQuota
    case xRename(path: String, newName: String)
    case xMove(path: String, dest: String)
    case xMoveMulti(paths: [String], dest: String) // 多选移动：一次 Job 内逐个移，避免撞 send() 串行队列
    case xCopy(paths: [String], dest: String)
    case xMkdir(path: String)
    case xDelete(paths: [String])
    // 无 token 时用 bdpan rm 删除 bdpan 区文件。仅无 token 时发
    //（FilesView 删除确认里 hasToken 时走 xDelete）；无 token 用户的 fallback，必须保留。
    case bdRm(relPaths: [String])
    /// 上传旧兜底：bdpan upload <本地路径> <网盘路径>（skill 文档命令），一次 Job 传多个文件，
    /// 逐个跑子进程；上传不走 JSON 信封，按进程退出码判结果。
    /// 现 uploadFiles() 走进程内 UploadEngine（官方 precreate→superfile2→create），
    /// 本 Job 已无调用方；保留实现作兜底，不再由此入口调用。
    case bdUpload(files: [(local: URL, remote: String)])
    case xRecycleList
    case xRecycleRestore(fsids: [String])
    case xRecycleDelete(fsids: [String])
    case xRecycleClear
    // token 管理
    case saveToken(token: String)
    case clearToken
}

enum JobResult {
    case whoami(Result<Any, String>)
    case quotaBd(Result<Any, String>)
    case loginScript(Result<String, String>)
    case logout(Result<Any, String>)
    case transferList(Result<Any, String>)
    case transferGo(Result<(Int, String), String>)
    case lsBd(ListTarget, Result<Any, String>)
    case share(Result<(link: String, pwd: String), String>)
    case getContent(Result<Any, String>)
    case xList(ListTarget, Result<[FileEntry], String>)
    case xSearch(Result<[FileEntry], String>)
    case xUinfo(Result<Any, String>)
    case xQuota(Result<(UInt64, UInt64), String>)
    /// 通用文件操作结果：tag ∈ rename/move/copy/mkdir/delete/upload/restore/recycle_delete/recycle_clear
    case fileOp(String, Result<String, String>)
    case xRecycleList(Result<RecycleListOutcome, String>)
    case tokenCheck(Result<Any, String>) // SaveToken 的校验结果（uinfo）
    case tokenCleared
}

/// 回收站列表结果：解析出的条目 + 原样诊断（见 XpanClient.recycleList）。
struct RecycleListOutcome: Sendable {
    var items: [FileEntry]
    var diag: String
}

// ---------------------------------------------------------------------------
// 引擎本体（在串行后台队列上同步执行）
// ---------------------------------------------------------------------------

final class Engine {
    let bd: BdPan
    let sid: String
    var confirmed = false
    let bdCalls = Counter()
    let apiCalls = Counter()
    /// 转存进入“等百度落盘”阶段时的通知（v0.5.34）：doTransfer 在后台
    /// 引擎队列里调，调用方自行跳回主线程更新 UI。
    var onTransferWaiting: (() -> Void)?

    init(bd: BdPan, sid: String) {
        self.bd = bd
        self.sid = sid
    }

    private func commonArgs(scene: String) -> [String] {
        var v: [String] = [
            "--json",
            "--no-check-update",
            "--agentname", "muse-gui",
            "--session-input", scene,
            "--session-id", sid,
            "--auth-flow", "cli",
            "--skill-name", "baidu-drive",
            "--skill-version", "1.7.8",
        ]
        if confirmed { v.append("--auth-confirmed") }
        return v
    }

    /// 运行子进程并收集 stdout/stderr（双通道并发读，避免管道写满死锁）
    private func runProcess(_ exe: String, _ args: [String],
                            extraEnv: [String: String] = [:]) -> (stdout: String, stderr: String, ok: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        if !extraEnv.isEmpty {
            var env = ProcessInfo.processInfo.environment
            for (k, v) in extraEnv { env[k] = v }
            p.environment = env
        }
        let outPipe = Pipe()
        let errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        do {
            try p.run()
        } catch {
            return ("", error.localizedDescription, false)
        }
        var outData = Data()
        var errData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.wait()
        p.waitUntilExit()
        return (
            String(data: outData, encoding: .utf8) ?? "",
            String(data: errData, encoding: .utf8) ?? "",
            true
        )
    }

    /// bdpan 失败时常把 cobra 的 Usage/Flags/Global Flags 帮助全文打到 stderr；
    /// runJSON 在 stdout 不是 JSON 时会把 stderr 原样当错误返回，弹窗就会 dump
    /// 几十行帮助文本。修法：只留第一行实质错误（去空行、去 "Error: " 前缀、
    /// 限长 300 字），截完为空给默认短提示。注意：只用于非 JSON 的 stderr/stdout
    /// 兜底分支，JSON 信封里的 error 字段原样返回，不误伤正常 JSON 错误消息。
    private static func shortBdpanError(_ text: String) -> String {
        var s = text
        // 从帮助段开头截断（cobra 用法说明从 "Usage:" 起，后面还跟 Flags/Global Flags）
        for marker in ["\nUsage:", "\nFlags:", "\nGlobal Flags:"] {
            if let r = s.range(of: marker) { s = String(s[..<r.lowerBound]) }
        }
        if s.hasPrefix("Usage:") { s = "" } // 整段就是帮助文本，没有实质错误行
        let first = s.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { !$0.isEmpty } ?? ""
        var line = first
        if let rest = line.dropPrefix("Error: ") { line = rest }
        if line.isEmpty { return "bdpan 未返回有效的错误信息，请稍后重试" }
        if line.count > 300 { line = String(line.prefix(300)) + "…" }
        return line
    }

    /// 运行 bdpan 并解析 JSON 输出（信封 {code,data,error} / 裸对象 / 数组统一处理）
    func runJSON(scene: String, args: [String]) -> Result<Any, String> {
        bdCalls.inc()
        let (rawOut, rawErr, ok) = runProcess(bd.bin, args + commonArgs(scene: scene))
        guard ok else { return .failure("无法运行 bdpan：\(rawErr)") }
        let stdout = rawOut.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = stdout.data(using: .utf8),
              let v = try? JSONSerialization.jsonObject(with: data) else {
            let err = rawErr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !err.isEmpty { return .failure(Self.shortBdpanError(err)) }
            if !stdout.isEmpty { return .failure(Self.shortBdpanError(stdout)) }
            return .failure("bdpan 没有返回任何内容")
        }
        if let code = jnum(jval(v, "code"))?.int64Value {
            if code != 0 {
                let msg = (jval(v, "error") as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (jptr(v, "/data/message") as? String)
                    ?? "bdpan 返回错误"
                return .failure(msg)
            }
        } else if let err = jval(v, "error") as? String, !err.isEmpty {
            return .failure(err)
        }
        return .success(v)
    }

    private func runLoginScript() -> Result<String, String> {
        guard let script = bd.loginScript else {
            return .failure("未找到随包的 login.sh，无法发起授权")
        }
        let binDir = (bd.bin as NSString).deletingLastPathComponent
        let oldPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let (stdout, stderr, ok) = runProcess(
            "/bin/bash", [script, "--confirmed"],
            extraEnv: ["PATH": "\(binDir):\(oldPath)"])
        guard ok else { return .failure("无法运行登录脚本：\(stderr)") }
        if stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !err.isEmpty { return .failure(err) }
            return .failure("登录脚本没有返回内容")
        }
        return .success(stdout)
    }

    private func xpan() -> Result<XpanClient, String> {
        if let t = LocalStore.loadToken() {
            return .success(XpanClient(token: t, calls: apiCalls))
        }
        return .failure("尚未授权全盘 API（请到设置页粘贴 access_token）")
    }

    private func withXpan<T>(_ body: (XpanClient) throws -> T) -> Result<T, String> {
        switch xpan() {
        case .failure(let e): return .failure(e)
        case .success(let x):
            do { return .success(try body(x)) }
            catch { return .failure(errString(error)) }
        }
    }

    /// 分享复合流程：全盘文件先用进程内 xpan copy 到中转区，再 bdpan share。
    /// share 本身只能走 bdpan 子进程（开放平台创建分享是付费接口）。
    private func doShare(fullPath: String, period: Int64) -> Result<(link: String, pwd: String), String> {
        let rel: String
        if let r = fullPath.dropPrefix("/apps/bdpan/") {
            rel = r
        } else if fullPath == BDPAN_ZONE {
            return .failure("不能分享 bdpan 区根目录本身")
        } else {
            switch withXpan({ x in
                try x.createDir(SHARE_RELAY_DIR)
                try x.copyTo(fullPath, SHARE_RELAY_DIR)
            }) {
            case .failure(let e): return .failure(e)
            case .success: break
            }
            rel = "分享中转/\(baseName(fullPath))"
        }
        let v: Any
        switch runJSON(scene: "生成分享", args: ["share", rel, "--period", String(period)]) {
        case .failure(let e): return .failure(shareErrorMessage(e, fullPath: fullPath))
        case .success(let val): v = val
        }
        var link = jstr(v, "link")
        if link.isEmpty { link = jptr(v, "/data/link") as? String ?? "" }
        var pwd = jstr(v, "pwd")
        if pwd.isEmpty { pwd = jptr(v, "/data/pwd") as? String ?? "" }
        if link.isEmpty {
            return .failure("没有取到分享链接，请稍后重试。")
        }
        return .success((link, pwd))
    }

    /// errno 20013 的处理（照官方 baidu-drive skill 的 share 处置流程）：
    /// 20013 = 权限不足，当前应用无接口权限（go-bdpan 错误码表；skill 要求 share
    /// 报 20013 时先用 ls 确认分享路径是否已被删除，路径仍在就是服务端授权问题，
    /// 保留错误 ID 反馈排查）。本次报错发生在 bdpan 启动时的根目录初始化
    /// （mkdir check → file list），在 share 参数生效之前；且 doShare 在调 bdpan
    /// 前已用 xpan 建好中转目录并复制成功，中转目录缺失不是原因——根因在 bdpan
    /// 闭源 CLI 自身的接口授权与百度服务端，Nimbus 侧修不了，只能按 skill 流程
    /// 诊断后给一行可操作的中文提示，不把原始报错直接甩给用户。
    /// - 分享文件还在 → 服务端授权问题，提示稍后重试或向百度反馈；
    /// - 分享文件已不在 → 提示文件已被删或移走，重新选文件。
    private func shareErrorMessage(_ e: String, fullPath: String) -> String {
        guard e.contains("20013") else { return e }
        // bdpan 实际分享的路径：bdpan 区文件是 fullPath 本身，全盘文件是中转区里的副本
        let sharedDir = fullPath.hasPrefix(BDPAN_ZONE + "/") ? parentPath(fullPath) : SHARE_RELAY_DIR
        if case .success(let x) = xpan(),
           let items = try? x.list(sharedDir),
           !items.contains(where: { $0.name == baseName(fullPath) }) {
            return "分享失败：文件已被删除或移走，请重新选择文件再分享。"
        }
        return "分享失败：百度服务端拒绝了请求（errno 20013，应用无分享接口权限），请稍后重试，或向百度反馈排查授权问题。"
    }

    /// 转存复合流程：bdpan transfer 落 bdpan 区 → 需要时用全盘 API move 归位。
    /// 转存本身只能走 bdpan 子进程（开放 API 没有分享链接转存接口）；归位那步
    /// 已走进程内 xpan moveTo，有 token 才归位，无 token 时留在 bdpan 区并提示。
    /// 成功返回（实际存入的文件数，说明文字）：v0.5.20 转存页只显示一行
    /// “已存入 N 个文件”，个数从这里来——选了哪些就数哪些，整包就数根目录列出的。
    private func doTransfer(url: String, pwd: String, fsids: [String]?,
                            names: [String], dest: String) -> Result<(Int, String), String> {
        var names = names
        // 整包且不知道文件名时，先 list 根目录拿名字（归位要用）
        if fsids == nil && names.isEmpty {
            var args: [String] = ["transfer", "list", url]
            if !pwd.isEmpty { args += ["-p", pwd] }
            if case .success(let v) = runJSON(scene: "浏览分享", args: args),
               let items = jarr(jval(v, "items")) {
                names = items.map { jstr($0, "name") }.filter { !$0.isEmpty }
            }
        }
        if let ids = fsids {
            var args: [String] = ["transfer", "select", url]
            if !pwd.isEmpty { args += ["-p", pwd] }
            for id in ids { args += ["--fsid", id] }
            if case .failure(let e) = runJSON(scene: "转存文件", args: args) {
                return .failure(e)
            }
        } else {
            var args: [String] = ["transfer", url]
            if !pwd.isEmpty { args += ["-p", pwd] }
            if case .failure(let e) = runJSON(scene: "转存文件", args: args) {
                return .failure(e)
            }
        }
        if dest.isEmpty || dest == BDPAN_ZONE {
            return .success((names.count, "转存成功，已存入我的应用数据 / bdpan"))
        }
        // 归位
        let xp: XpanClient
        switch xpan() {
        case .failure:
            return .success((names.count, "转存成功（文件在 bdpan 区）。归位到 \(dest) 需要全盘 API 授权，请到设置页完成授权后在文件页手动移动。"))
        case .success(let x):
            xp = x
        }
        // 等百度转存真的落进 bdpan 区再归位（v0.5.34）：bdpan transfer /
        // transfer select 只返回 status=submitted（任务已提交，还没完成）；
        // 不等就直接移会撞上“源文件还没到”，归位失败、文件几分钟后才出现在
        // bdpan 区。等的时候转存页显示正在等百度转存完成。
        if !names.isEmpty, let reason = waitForTransferLanding(xp: xp, names: names) {
            return .failure(reason)
        }
        var moved = 0
        var renamed: [String] = []
        for name in names {
            let src = joinPath(BDPAN_ZONE, name)
            do {
                // 目标同名时自动改名（加“ (1)”后缀，照百度网盘客户端的做法），
                // 不再直接报 errno 12 失败；返回实际落盘名，成功文案按它写。
                let landed = try xp.moveToUnique(src, dest)
                if landed != name { renamed.append("\(name) → \(landed)") }
            } catch {
                // errno 12 的第二种可能：转存落盘时 bdpan 区里根本没有这个
                // 名字的文件——转存可能因重名在落盘时改了名，或该文件已被
                // 移走。先在目标目录查：已在目标里就当成功（之前某次归位
                // 已移过去）；再在 bdpan 区按主名模糊找实际落盘的文件，
                // 找到就用真名再移一次；都找不到才按原文报错，并说明
                // 是源文件缺失还是目标冲突。
                if errString(error).contains("12") {
                    if let landed = Self.resolveTransferMove(xp: xp, name: name, dest: dest) {
                        if landed != name { renamed.append("\(name) → \(landed)") }
                        moved += 1
                        continue
                    }
                }
                return .failure("转存已完成，但归位「\(name)」失败：\(errString(error))")
            }
            moved += 1
        }
        var msg = "转存成功，\(moved) 个文件已存入 \(dest)"
        if !renamed.isEmpty {
            msg += "（目标同名已自动改名：\(renamed.joined(separator: "、"))）"
        }
        return .success((moved, msg))
    }

    /// 等待转存落盘（v0.5.34）：每 3 秒查一次 bdpan 区，直到 names 里的每个
    /// 名字都出现且稳定（文件：大小连续两次一样；文件夹：子项数连续两次
    /// 一样），返回 nil；15 分钟还没齐，返回超时原因。list 某次失败不直接
    /// 报错——当作还没到，继续等，超时再报。转存可能因重名落在“名 (1)”
    /// 这种名字下，匹配时也认这种改名形态（与 resolveTransferMove 同款判定）。
    /// 注意：调用方在引擎串行队列里跑，Thread.sleep 不会卡 UI。
    private func waitForTransferLanding(xp: XpanClient, names: [String]) -> String? {
        let deadline = Date().addingTimeInterval(15 * 60)
        var previous: [String: UInt64] = [:]
        var notified = false
        while true {
            var current: [String: UInt64] = [:]
            var allPresent = true
            if let zoneItems = try? xp.list(BDPAN_ZONE) {
                for name in names {
                    guard let item = zoneItems.first(where: { $0.name == name })
                        ?? renamedLanding(in: zoneItems, for: name) else {
                        allPresent = false
                        break
                    }
                    if item.isDir {
                        current[name] = UInt64((try? xp.list(item.path))?.count ?? 0)
                    } else {
                        current[name] = item.size
                    }
                }
            } else {
                allPresent = false
            }
            if allPresent && !current.isEmpty && current == previous { return nil }
            previous = current
            if Date() >= deadline {
                return "百度转存超时（15 分钟），文件还没落进 bdpan 区，请稍后在文件页查看或手动移动"
            }
            if !notified {
                notified = true
                onTransferWaiting?()
            }
            Thread.sleep(forTimeInterval: 3)
        }
    }

    /// 在 bdpan 区里找 name 落盘时被改名的实际条目（“主名 (数字)”形态，
    /// 与 resolveTransferMove 的判定一致）；找不到返回 nil。
    private func renamedLanding(in zoneItems: [FileEntry], for name: String) -> FileEntry? {
        let (stem, ext) = splitNameExt(name)
        return zoneItems.first(where: {
            let (s, e) = splitNameExt($0.name)
            guard e == ext, s.hasPrefix(stem + " ("), s.hasSuffix(")") else { return false }
            let num = s.dropFirst((stem + " (").count).dropLast()
            return !num.isEmpty && num.allSatisfy { $0.isNumber }
        })
    }

    /// 转存归位 errno 12 的兜底诊断（见 doTransfer）：
    /// - 目标目录里已有同名文件 → 当作已归位成功，返回该名；
    /// - bdpan 区没有原名、但有同主名（同名 + 后缀，如“名 (1).rar”）的文件
    ///   → 用真名移过去（moveToUnique 照常处理目标冲突），返回真名；
    /// - 都没有 → nil，调用方按原文报错。
    private static func resolveTransferMove(xp: XpanClient, name: String, dest: String) -> String? {
        if let destItems = try? xp.list(dest),
           destItems.contains(where: { $0.name == name }) {
            return name
        }
        guard let zoneItems = try? xp.list(BDPAN_ZONE) else { return nil }
        if zoneItems.contains(where: { $0.name == name }) { return nil } // 源文件在，原错误另有原因
        let (stem, ext) = splitNameExt(name)
        // 只认“主名 (数字)”这种落盘改名形态，不认其他同前缀文件
        //（如“主名-xxx.rar”可能是另一个文件，不能误移）。
        let cand = zoneItems.first(where: {
            let (s, e) = splitNameExt($0.name)
            guard e == ext, s.hasPrefix(stem + " ("), s.hasSuffix(")") else { return false }
            let num = s.dropFirst((stem + " (").count).dropLast()
            return !num.isEmpty && num.allSatisfy { $0.isNumber }
        })
        guard let actual = cand else { return nil }
        return try? xp.moveToUnique(joinPath(BDPAN_ZONE, actual.name), dest)
    }

    /// 上传：逐个跑 `bdpan upload <本地路径> <网盘路径>`（skill 文档命令）。
    /// upload 不是 JSON 信封命令：不用 runJSON，单独跑子进程并按退出码判结果，
    /// 失败时把 stderr 末尾作为原因返回。注意 runProcess 不返回退出码，
    /// 这里复用同样的双通道读法单独实现。
    private func doUpload(_ files: [(local: URL, remote: String)]) -> Result<String, String> {
        if files.isEmpty { return .failure("没有选到文件") }
        var done = 0
        for f in files {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: bd.bin)
            // upload 不走 --json（输出不是 JSON 信封），其余会话参数与其它命令一致。
            p.arguments = ["upload", f.local.path, f.remote] + commonArgs(scene: "上传文件")
                .filter { $0 != "--json" }
            let outPipe = Pipe()
            let errPipe = Pipe()
            p.standardOutput = outPipe
            p.standardError = errPipe
            do {
                try p.run()
            } catch {
                return .failure("无法运行 bdpan：\(error.localizedDescription)")
            }
            var outData = Data()
            var errData = Data()
            let group = DispatchGroup()
            group.enter()
            DispatchQueue.global().async {
                outData = outPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.enter()
            DispatchQueue.global().async {
                errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }
            group.wait()
            p.waitUntilExit()
            guard p.terminationStatus == 0 else {
                let err = (String(data: errData, encoding: .utf8) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let out = (String(data: outData, encoding: .utf8) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let detail = [err, out].first { !$0.isEmpty } ?? "bdpan 上传失败"
                return .failure("上传「\(f.local.lastPathComponent)」失败：\(String(detail.suffix(300)))")
            }
            done += 1
        }
        return .success("已上传 \(done) 个文件")
    }

    // -----------------------------------------------------------------------
    // 任务执行（同步，在引擎队列上调用）
    // -----------------------------------------------------------------------

    func execute(_ job: Job) -> JobResult {
        switch job {
        case .whoami:
            // 精简审计 2026-11-29：有 token 时也不改走 xUinfo，保留 bdpan 子进程。原因：
            // 1) 字段映射未经真机验证：uinfo 返回 baidu_name/netdisk_name/vip_type/uk，
            //    没有 whoami 消费方要的 authenticated/is_svip/username 三个字段。
            //    username 该取 baidu_name 还是 netdisk_name 不确定；is_svip 需由
            //    vip_type==2 推断（0 普通/1 会员/2 超级会员），该映射只来自公开资料，
            //    没在真机上对过同一账号的 bdpan whoami；一旦推断错，Dashboard 的
            //    SVIP 标识和 RootView 的“已连接”判断就跟着错。
            // 2) 退出登录语义会坏：token 不随 bdpan logout 清除（Settings 里是两个
            //    独立操作）。若 whoami 有 token 时走 xUinfo，点“退出登录”后重新检查
            //    登录态仍返回已认证，用户会立刻弹回主界面，退出登录在有 token 时失效。
            //    bdpan 登录才是本应用的主登录门（OAuth 流程、登录页、NOTICE 安全须知
            //    里的“退出登录清除本地授权”都指它），token 只是设置页粘贴的附加授权。
            // 3) 成本极低：whoami 只在启动、退出登录后、Dashboard 30 秒定时器
            //    （与 refreshQuota 交替）与手动刷新账号时发，不是热路径。
            // 将来若要切到 xUinfo，前置条件：退出登录同时清 token（产品决策），
            // 并在真机上对同一账号核对 baidu_name/netdisk_name 与 vip_type 映射。
            return .whoami(runJSON(scene: "检查登录状态", args: ["whoami"]))
        case .quotaBd:
            // bdpan 兜底容量：有 token 时 refreshQuota() 已优先走 xQuota，
            // 本 Job 只在无 token 或 xQuota 失败后才发；不要在 Engine 内转 withXpan，
            // 否则 xQuota 刚失败时兜底又调一次 xpan，bdpan 兜底失效（见 Job 注释）。
            return .quotaBd(runJSON(scene: "查看容量", args: ["quota"]))
        case .loginScript:
            // 登录 OAuth 是 bdpan 的 OAuth 流程（login.sh），开放 API 无等价物。
            return .loginScript(runLoginScript())
        case .logout:
            // 开放 API 无退出登录接口，只能走 bdpan logout。
            return .logout(runJSON(scene: "退出登录", args: ["logout"]))
        case .transferList(let url, let pwd, let sourceDir):
            // 转存是官方开放 API 没有的接口（没有分享链接转存接口），走 bdpan 子进程。
            var args: [String] = ["transfer", "list", url]
            if !pwd.isEmpty { args += ["-p", pwd] }
            if !sourceDir.isEmpty { args += ["--source-dir", sourceDir] }
            return .transferList(runJSON(scene: "浏览分享", args: args))
        case .transferGo(let url, let pwd, let fsids, let names, let dest):
            // 同上：转存本身走 bdpan；转存后的归位已走进程内 xpan moveTo（见 doTransfer）。
            return .transferGo(doTransfer(url: url, pwd: pwd, fsids: fsids, names: names, dest: dest))
        case .lsBd(let dir, let target):
            // 仅无 token 时发（loadDir() 有 token 时走 xList）；无 token fallback，保留。
            let args: [String] = dir.isEmpty ? ["ls"] : ["ls", dir]
            return .lsBd(target, runJSON(scene: "浏览文件", args: args))
        case .share(let fullPath, let period):
            // 分享走 bdpan 子进程：开放平台创建分享是付费接口，不走它。
            // 全盘文件先 copy 到中转区那步已在 doShare 里走进程内 xpan。
            return .share(doShare(fullPath: fullPath, period: period))
        case .getContent(let fsid):
            // bdpan 区文件正文：开放 API 没有“取 bdpan 区文件正文”的等价接口，
            // 且本 Job 只对 /apps/bdpan/ 路径发；全盘文件已走进程内 fetchTextPreview。
            return .getContent(runJSON(scene: "读取正文", args: ["get-content", fsid]))
        case .xList(let dir, let target):
            return .xList(target, withXpan { try $0.list(dir) })
        case .xSearch(let key):
            return .xSearch(withXpan { try $0.search(key) })
        case .xUinfo:
            return .xUinfo(withXpan { try $0.uinfo() })
        case .xQuota:
            return .xQuota(withXpan { try $0.quota() })
        case .xRename(let path, let newName):
            return .fileOp("rename", withXpan { try $0.rename(path, newName) }.map { _ in "已修改" })
        case .xMove(let path, let dest):
            return .fileOp("move", withXpan { try $0.moveTo(path, dest) }.map { _ in "已移动到 \(dest)" })
        case .xMoveMulti(let paths, let dest):
            let r: Result<Void, String> = withXpan { x in
                for p in paths { try x.moveTo(p, dest) }
            }
            return .fileOp("move", r.map { _ in "已移动 \(paths.count) 项到 \(dest)" })
        case .xCopy(let paths, let dest):
            let r: Result<Void, String> = withXpan { x in
                for p in paths { try x.copyTo(p, dest) }
            }
            return .fileOp("copy", r.map { _ in "已复制 \(paths.count) 项到 \(dest)" })
        case .xMkdir(let path):
            return .fileOp("mkdir", withXpan { try $0.createDir(path) }.map { _ in "已新建文件夹" })
        case .bdUpload(let files):
            // 旧兜底（见 Job 注释）：现上传走进程内 UploadEngine，本 Job 已无调用方，保留实现。
            return .fileOp("upload", doUpload(files))
        case .xDelete(let paths):
            return .fileOp("delete", withXpan { try $0.deletePaths(paths) }.map { _ in "已删除（可在回收站恢复）" })
        case .bdRm(let relPaths):
            // 仅无 token 时发（有 token 的删除走 xDelete）；无 token 用户的 fallback，保留。
            // 开放 API 的删除（filemanager delete）需要 token，无 token 时只能走 bdpan rm。
            var args: [String] = ["rm"]
            args += relPaths
            args.append("--force")
            return .fileOp("delete", runJSON(scene: "删除文件", args: args).map { _ in "已删除" })
        case .xRecycleList:
            return .xRecycleList(withXpan { x in
                let r = try x.recycleList()
                return RecycleListOutcome(items: r.items, diag: r.diag)
            })
        case .xRecycleRestore(let fsids):
            return .fileOp("restore", withXpan { try $0.recycleRestore(fsids) }.map { _ in "已恢复" })
        case .xRecycleDelete(let fsids):
            return .fileOp("recycle_delete", withXpan { try $0.recycleDelete(fsids) }.map { _ in "已彻底删除" })
        case .xRecycleClear:
            return .fileOp("recycle_clear", withXpan { try $0.recycleClear() }.map { _ in "回收站已清空" })
        case .saveToken(let token):
            let r: Result<Any, String>
            do {
                try LocalStore.saveToken(token)
                let xp = XpanClient(token: token.trimmingCharacters(in: .whitespacesAndNewlines),
                                    calls: apiCalls)
                r = .success(try xp.uinfo())
            } catch {
                r = .failure(errString(error))
            }
            return .tokenCheck(r)
        case .clearToken:
            LocalStore.clearToken()
            return .tokenCleared
        }
    }
}

/// 允许 String 直接作 Result 的 Failure 类型（错误信息以字符串传递，对应 Rust 版 Result<_, String>）
extension String: @retroactive Error {}

extension String {
    /// 若以 prefix 开头则返回去掉 prefix 的余下部分，否则 nil（对应 Rust strip_prefix）
    func dropPrefix(_ prefix: String) -> String? {
        guard hasPrefix(prefix) else { return nil }
        return String(dropFirst(prefix.count))
    }
}
