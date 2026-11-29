import Foundation
import Network
import AppKit
import Combine

// ---------------------------------------------------------------------------
// 流媒体播放（一期，v0.5.0）：本地中转 + IINA 播放
//
// 总体做法（见《流媒体播放技术方案》草稿 v1）：不直接把百度直链丢给
// IINA（单路、没缓存、过期就断），也不挂盘；Nimbus 里起一个只给本机用
// 的小服务（127.0.0.1 随机端口），IINA 连它，Nimbus 在后面负责取数据：
// 多路并行取数（复用下载引擎的分块逻辑）+ 磁盘缓存 + 按播放位置预取 +
// 直链过期自动换链。用户那边什么都不用装，IINA 本来就装了。
//
// 模块：
// - StreamCache：磁盘缓存（StreamCache/<fs_id>.bin + .json 状态），
//   默认上限 2GB，满了删最旧的，正在播的不删；启动/开播/手动清理时兜底。
// - StreamSession（actor）：一个视频一次播放的所有状态——分块队列、
//   取数 worker（4 并发，保守值：实测 4 并发与 12 并发速度相同，再多
//   反而慢）、播放点优先 + 向后预取、直链过期重取、缓存文件读写。
// - StreamServer：NWListener 只绑 127.0.0.1；实现 HTTP GET/HEAD +
//   Range（206/200/416），按 1MB 切片边等边发，内存只留几 MB 缓冲。
// - StreamPlaybackManager（@MainActor）：AppState 持有，全 App 唯一；
//   管服务起停、会话列表（传输页“正在播放”用）、打开 IINA。
//
// 约束：纯 Swift + 系统框架，不引第三方；macOS 13 可用 API；
// 数据只写 ~/Library/Application Support/Nimbus/StreamCache/；
// token 只拼串、不进日志；服务随 Nimbus 退出而停。
// ---------------------------------------------------------------------------

// MARK: - 磁盘缓存

enum StreamCache {
    /// 播放分块大小：与下载大文件分片一致（4MB）。
    static let chunkSize = 4 * 1024 * 1024
    /// 默认缓存上限 2GB（设置里可改 1/2/4GB）。
    static let maxBytesDefault: UInt64 = 2 * 1024 * 1024 * 1024

    static func dir() -> URL { LocalStore.streamCacheDir() }

    static func cacheFileURL(fsId: Int64) -> URL {
        dir().appendingPathComponent("\(fsId).bin")
    }

    static func stateFileURL(fsId: Int64) -> URL {
        dir().appendingPathComponent("\(fsId).json")
    }

    struct StateFile: Codable {
        var fsId: Int64
        var totalBytes: UInt64
        var chunkSize: Int
        var completed: [Int]
    }

    /// 读缓存状态：fsId / 大小 / 分块对不上就视为无缓存（从头取）。
    static func loadState(fsId: Int64, totalBytes: UInt64) -> Set<Int>? {
        guard let data = try? Data(contentsOf: stateFileURL(fsId: fsId)),
              let state = try? JSONDecoder().decode(StateFile.self, from: data),
              state.fsId == fsId, state.totalBytes == totalBytes,
              state.chunkSize == chunkSize else { return nil }
        return Set(state.completed)
    }

    static func saveState(fsId: Int64, totalBytes: UInt64, completed: Set<Int>) {
        try? FileManager.default.createDirectory(
            at: dir(), withIntermediateDirectories: true)
        let state = StateFile(fsId: fsId, totalBytes: totalBytes,
                              chunkSize: chunkSize, completed: completed.sorted())
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateFileURL(fsId: fsId), options: [.atomic])
    }

    static func delete(fsId: Int64) {
        try? FileManager.default.removeItem(at: cacheFileURL(fsId: fsId))
        try? FileManager.default.removeItem(at: stateFileURL(fsId: fsId))
    }

    /// 删全部缓存（except 里的 fsId 正在播，不删）。
    static func clearAll(except: Set<Int64> = []) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir(), includingPropertiesForKeys: nil) else { return }
        for e in entries {
            if e.pathExtension == "bin" || e.pathExtension == "json" {
                let id = Int64(e.deletingPathExtension().lastPathComponent) ?? 0
                if except.contains(id) { continue }
                try? fm.removeItem(at: e)
            }
        }
    }

    /// 缓存总大小（.bin 文件合计）。
    static func totalSize() -> UInt64 {
        LocalStore.streamCacheSize()
    }

    /// 兜底清理：.bin 合计超过上限时，按修改时间从旧到新删，直到不超；
    /// except 里的 fsId（正在播）永远不删。启动、开播、每次写块后都调，
    /// 目录一般只有几个文件，开销可忽略。
    static func enforceCap(limit: UInt64, except: Set<Int64> = []) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir(), includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        var bins: [(url: URL, fsId: Int64, size: UInt64, mtime: Date)] = []
        var total: UInt64 = 0
        for e in entries where e.pathExtension == "bin" {
            guard let values = try? e.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let size = values.fileSize, size >= 0 else { continue }
            let id = Int64(e.deletingPathExtension().lastPathComponent) ?? 0
            bins.append((e, id, UInt64(size), values.contentModificationDate ?? .distantPast))
            total += UInt64(size)
        }
        guard total > limit else { return }
        bins.sort { $0.mtime < $1.mtime }
        for b in bins {
            if total <= limit { break }
            if except.contains(b.fsId) { continue }
            try? fm.removeItem(at: b.url)
            try? fm.removeItem(at: stateFileURL(fsId: b.fsId))
            total = total > b.size ? total - b.size : 0
        }
    }
}

// MARK: - 单次播放会话（actor：分块队列 + 取数 + 缓存读写）

/// 等一块缓存的最长等待（60 秒；放文件级常量是因为 Self 不能写在默认参数里）。
private let streamWaitTimeout: TimeInterval = 60

actor StreamSession {
    let fsId: Int64
    let name: String
    let totalBytes: UInt64
    let chunkSize: Int
    let ranges: [Range<UInt64>]
    let token: String
    let capBytes: UInt64

    private var dlink: String
    private var completed: Set<Int>
    private var claimed: Set<Int> = []
    private var playhead: UInt64 = 0
    private(set) var failed = false
    private(set) var failureMessage: String?
    private var stopped = false
    private var consecutiveFailures = 0
    private var workers: [Task<Void, Never>] = []
    private var handle: FileHandle?
    private let session: URLSession
    private let linkFetcher: @Sendable (Int64) async throws -> String
    private let tokenReader: @Sendable () -> String?

    /// 取数并发：保守值 4（实测 4 与 12 速度相同，再多反而慢）。
    static let parallelism = 4
    /// 播放点向后预取窗口：8 块 × 4MB ≈ 32MB。
    static let prefetchChunks = 8
    /// 连续取数失败这么多次才判会话失败（中间成功一次即清零，瞬断能恢复）。
    static let maxConsecutiveFailures = 5
    /// 等一块缓存的最长等待（IINA 播到没下好的位置时等一会儿再断）。
    static let waitTimeout: TimeInterval = streamWaitTimeout

    init(fsId: Int64, name: String, totalBytes: UInt64, dlink: String,
         capBytes: UInt64, session: URLSession,
         linkFetcher: @Sendable @escaping (Int64) async throws -> String,
         tokenReader: @Sendable @escaping () -> String?) {
        self.fsId = fsId
        self.name = name
        self.totalBytes = totalBytes
        self.chunkSize = StreamCache.chunkSize
        // 先算局部变量：下面的 filter 闭包用它，不碰 self.ranges——
        // init 末尾 completed 还没赋值时，闭包里引用属性会抓 self，编译不过。
        let computedRanges = DownloadTask.chunkRanges(totalBytes: totalBytes, chunkSize: StreamCache.chunkSize)
        self.ranges = computedRanges
        self.token = UUID().uuidString
        self.dlink = dlink
        self.capBytes = capBytes
        self.session = session
        self.linkFetcher = linkFetcher
        self.tokenReader = tokenReader
        let fm = FileManager.default
        try? fm.createDirectory(at: StreamCache.dir(), withIntermediateDirectories: true)
        let url = StreamCache.cacheFileURL(fsId: fsId)
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        self.handle = try? FileHandle(forUpdating: url)
        var done = StreamCache.loadState(fsId: fsId, totalBytes: totalBytes) ?? []
        // 状态文件若被外部改坏过，索引可能越界：先筛掉非法索引；
        // 缓存文件若被外部截短过，已完成集合里超出文件实际大小的块不可信，去掉。
        done = done.filter { $0 >= 0 && $0 < computedRanges.count }
        if let size = (try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber {
            let sz = size.uint64Value
            done = done.filter { computedRanges[$0].upperBound <= sz }
        }
        self.completed = done
    }

    func streamURL(port: UInt16) -> URL {
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = Int(port)
        components.path = "/\(token)/\(name)"
        return components.url ?? URL(string: "http://127.0.0.1:\(port)/\(token)")!
    }

    func start() {
        guard workers.isEmpty, !stopped, !ranges.isEmpty else { return }
        for _ in 0..<Self.parallelism {
            workers.append(Task { await self.runWorker() })
        }
    }

    func stop() {
        stopped = true
        workers.forEach { $0.cancel() }
        workers = []
        try? handle?.close()
        handle = nil
        persistState()
    }

    func updatePlayhead(_ offset: UInt64) {
        if offset < totalBytes { playhead = offset }
    }

    func cachedBytes() -> UInt64 {
        completed.reduce(0) { $0 + UInt64(ranges[$1].upperBound - ranges[$1].lowerBound) }
    }

    /// 等指定字节区间全部进缓存（超时/失败/停止返回 false）。
    func waitForRange(_ range: Range<UInt64>, timeout: TimeInterval = streamWaitTimeout) async -> Bool {
        if range.isEmpty { return true }
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if isCovered(range) { return true }
            if failed || stopped { return false }
            if Date() > deadline { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// 从缓存文件读一片（调用方保证已 waitForRange 通过；actor 内串行 seek+读）。
    func readSlice(offset: UInt64, length: Int) -> Data? {
        guard let handle else { return nil }
        do {
            try handle.seek(toOffset: offset)
            return try handle.read(upToCount: length)
        } catch { return nil }
    }

    // -- 内部：取数 worker --

    /// 领下一块：播放点起、预取窗口内、未完成未被领走的最小块；
    /// 窗口内没活就返回 nil（worker 睡一会儿再看），不取播放点后面的旧块。
    private func claimNext() -> Int? {
        guard !stopped, !failed, !ranges.isEmpty else { return nil }
        let playheadChunk = Int(playhead / UInt64(chunkSize))
        let end = min(playheadChunk + Self.prefetchChunks, ranges.count)
        for idx in playheadChunk..<end {
            if !completed.contains(idx), !claimed.contains(idx) {
                claimed.insert(idx)
                return idx
            }
        }
        return nil
    }

    private func runWorker() async {
        while !stopped && !failed {
            if Task.isCancelled { return }
            guard let idx = claimNext() else {
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }
            await fetchChunk(idx)
        }
    }

    private func fetchChunk(_ idx: Int) async {
        let range = ranges[idx]
        let expected = Int(range.upperBound - range.lowerBound)
        var lastError: Error?
        for attempt in 0..<3 {
            if Task.isCancelled { claimed.remove(idx); return }
            if attempt > 0 {
                // 先换链（重新调 filemetas）再试：直链过期 403 走这里恢复。
                if let fresh = try? await linkFetcher(fsId) { dlink = fresh }
            }
            do {
                guard let url = URL(string: authenticatedURL(dlink)) else {
                    throw Fail("下载链接无效")
                }
                var req = URLRequest(url: url)
                req.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)",
                             forHTTPHeaderField: "Range")
                let (data, resp) = try await session.data(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw Fail("播放取数无响应")
                }
                // 206 正常；200 仅在整文件只有一块且长度吻合时接受（与下载引擎同款）。
                guard http.statusCode == 206
                    || (http.statusCode == 200 && ranges.count == 1 && data.count == expected)
                else {
                    throw Fail("取数失败（HTTP \(http.statusCode)）")
                }
                guard data.count == expected else {
                    throw Fail("取数长度不符（收到 \(data.count) 字节，期望 \(expected) 字节）")
                }
                try writeChunk(idx, data: data)
                completed.insert(idx)
                claimed.remove(idx)
                consecutiveFailures = 0
                persistState()
                StreamCache.enforceCap(limit: capBytes, except: [fsId])
                return
            } catch is CancellationError {
                claimed.remove(idx)
                return
            } catch {
                lastError = error
                if Task.isCancelled { claimed.remove(idx); return }
                continue
            }
        }
        claimed.remove(idx)
        consecutiveFailures += 1
        if consecutiveFailures >= Self.maxConsecutiveFailures {
            failed = true
            failureMessage = errString(lastError ?? Fail("取数失败"))
        }
    }

    private func writeChunk(_ idx: Int, data: Data) throws {
        guard let handle else { throw Fail("缓存文件未打开") }
        try handle.seek(toOffset: ranges[idx].lowerBound)
        handle.write(data)
    }

    private func persistState() {
        StreamCache.saveState(fsId: fsId, totalBytes: totalBytes, completed: completed)
    }

    private func isCovered(_ range: Range<UInt64>) -> Bool {
        guard !range.isEmpty, !ranges.isEmpty else { return totalBytes == 0 || range.isEmpty }
        let first = Int(range.lowerBound / UInt64(chunkSize))
        let last = Int((range.upperBound - 1) / UInt64(chunkSize))
        guard first >= 0, last < ranges.count, first <= last else { return false }
        for idx in first...last {
            if !completed.contains(idx) { return false }
        }
        return true
    }

    /// 只拼串，不打印：token 不进日志（与下载引擎同款）。
    private func authenticatedURL(_ rawDlink: String) -> String {
        guard let token = tokenReader(), !token.isEmpty else { return rawDlink }
        let sep = rawDlink.contains("?") ? "&" : "?"
        return rawDlink + sep + "access_token=" + urlEncode(token)
    }
}

/// 只恢复一次的盒子：给 NWListener 的 stateUpdateHandler 用，
/// 保证 CheckedContinuation 最多恢复一次（ready/failed 哪个先到算哪个）。
private final class ResumeBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    /// 第一次调用返回 true，之后一律 false。
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

// MARK: - 本地 HTTP 服务（只绑 127.0.0.1）

/// 只给本机 IINA 用的小服务：NWListener 随机空闲端口；实现 GET/HEAD +
/// Range（206/200/416）；按 1MB 切片边等边发，内存只留几 MB 缓冲。
/// 连接回调都在内部串行队列上跑；取数/读缓存走 StreamSession actor。
final class StreamServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nimbus.streamserver")
    private var listener: NWListener?
    private var sessions: [String: StreamSession] = [:]
    private(set) var port: UInt16 = 0
    private var running = false

    /// 启动监听（已在跑时直接返回当前端口）；失败抛错。
    /// resumed 用盒子装（不用捕获的 var）：stateUpdateHandler 在 listener
    /// 的队列上回调，盒子用 NSLock 保证只恢复一次 continuation。
    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            queue.async { [weak self] in
                guard let self else { return }
                if self.running, self.port != 0 {
                    cont.resume(returning: self.port)
                    return
                }
                do {
                    let params = NWParameters.tcp
                    params.allowLocalEndpointReuse = true
                    let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: 0)!)
                    self.listener = listener
                    let resumed = ResumeBox()
                    // stateUpdateHandler 里弱引用 listener：handler 是 listener
                    // 的属性，强引用会和 listener 互相抓着不放、泄漏。
                    listener.stateUpdateHandler = { [weak self, weak listener] state in
                        guard let self, let listener else { return }
                        switch state {
                        case .ready:
                            self.queue.async {
                                self.running = true
                                self.port = listener.port?.rawValue ?? 0
                                if resumed.claim() { cont.resume(returning: self.port) }
                            }
                        case .failed(let error):
                            self.queue.async {
                                if resumed.claim() { cont.resume(throwing: error) }
                            }
                        case .cancelled:
                            break
                        default:
                            break
                        }
                    }
                    listener.newConnectionHandler = { [weak self] conn in
                        self?.handleConnection(conn)
                    }
                    listener.start(queue: self.queue)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }

    func register(token: String, session: StreamSession) {
        queue.async { [weak self] in self?.sessions[token] = session }
    }

    func unregister(token: String) {
        queue.async { [weak self] in self?.sessions[token] = nil }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.listener?.cancel()
            self.listener = nil
            self.sessions = [:]
            self.running = false
            self.port = 0
        }
    }

    // -- 连接处理 --

    private func handleConnection(_ conn: NWConnection) {
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.receiveHeader(conn, buffer: Data())
            case .failed, .cancelled:
                // 终态：先摘掉 handler 再 cancel，避免 handler 强引用
                // conn、conn 强引用 handler 的循环泄漏。
                conn.stateUpdateHandler = nil
                conn.cancel()
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    /// 收请求头（收到 \r\n\r\n 即处理；只读头、不读体，GET/HEAD 无体）。
    private func receiveHeader(_ conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buf = buffer
            if let data, !data.isEmpty { buf.append(data) }
            if let end = buf.range(of: Data("\r\n\r\n".utf8))?.upperBound {
                let header = Data(buf[..<end])
                self.queue.async { self.handleRequest(conn, headerData: header) }
                return
            }
            if isComplete || error != nil { conn.cancel(); return }
            self.receiveHeader(conn, buffer: buf)
        }
    }

    private func handleRequest(_ conn: NWConnection, headerData: Data) {
        guard let text = String(data: headerData, encoding: .utf8)
                ?? String(data: headerData, encoding: .isoLatin1) else {
            sendSimple(conn, status: "400 Bad Request", body: "Bad Request")
            return
        }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendSimple(conn, status: "400 Bad Request", body: "Bad Request")
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendSimple(conn, status: "400 Bad Request", body: "Bad Request")
            return
        }
        let method = String(parts[0])
        let rawPath = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        // 路由：/<token>/<文件名>；token 对不上即 404（不暴露别的会话）。
        let path = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
        let comps = path.split(separator: "/").map(String.init)
        guard let tokenPart = comps.first else {
            sendSimple(conn, status: "404 Not Found", body: "Not Found")
            return
        }
        let token = tokenPart.removingPercentEncoding ?? tokenPart
        guard let session = sessions[token] else {
            sendSimple(conn, status: "404 Not Found", body: "Not Found")
            return
        }
        serve(conn, session: session, method: method, headers: headers)
    }

    /// 解析 Range：只认 bytes=a-b / bytes=a- / bytes=-N；total 为 0 时无效。
    /// 返回 nil 表示 Range 不合法或越界（调用方回 416）。
    static func parseRange(_ value: String, total: UInt64) -> (UInt64, UInt64)? {
        guard total > 0, value.hasPrefix("bytes=") else { return nil }
        let spec = value.dropFirst("bytes=".count)
        let parts = spec.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        if parts[0].isEmpty {
            // 后缀形式 bytes=-N：取最后 N 字节。
            guard let suffix = UInt64(parts[1]), suffix > 0 else { return nil }
            let start = total > suffix ? total - suffix : 0
            return (start, total - 1)
        }
        guard let start = UInt64(parts[0]), start < total else { return nil }
        var end: UInt64
        if parts[1].isEmpty {
            end = total - 1
        } else {
            guard let e = UInt64(parts[1]) else { return nil }
            end = e
        }
        if end >= total { end = total - 1 }
        guard start <= end else { return nil }
        return (start, end)
    }

    static func mime(for name: String) -> String {
        switch extOf(name) {
        case "mp4": return "video/mp4"
        case "mkv": return "video/x-matroska"
        case "mov": return "video/quicktime"
        case "avi": return "video/x-msvideo"
        case "flv": return "video/x-flv"
        case "webm": return "video/webm"
        case "rmvb": return "application/vnd.rn-realmedia"
        default: return "application/octet-stream"
        }
    }

    private func serve(_ conn: NWConnection, session: StreamSession,
                       method: String, headers: [String: String]) {
        guard method == "GET" || method == "HEAD" else {
            sendSimple(conn, status: "405 Method Not Allowed", body: "Method Not Allowed")
            return
        }
        Task {
            let total = await session.totalBytes
            let name = await session.name
            var start: UInt64 = 0
            var end: UInt64 = total == 0 ? 0 : total - 1
            var status = "200 OK"
            if let rangeValue = headers["range"] {
                guard let parsed = Self.parseRange(rangeValue, total: total) else {
                    // Range 不合法或越界：416（带 */total，播放器会重发合法请求）。
                    let text = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(total)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                    _ = await sendText(conn, text)
                    conn.cancel()
                    return
                }
                start = parsed.0
                end = parsed.1
                status = "206 Partial Content"
            }
            if total == 0 {
                let text = "HTTP/1.1 200 OK\r\nContent-Type: \(Self.mime(for: name))\r\nAccept-Ranges: bytes\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                _ = await sendText(conn, text)
                conn.cancel()
                return
            }
            // 播放点变化（拖进度）即更新，取数优先跟上新位置。
            await session.updatePlayhead(start)
            let length = end - start + 1
            var headerText = "HTTP/1.1 \(status)\r\n"
            headerText += "Content-Type: \(Self.mime(for: name))\r\n"
            headerText += "Accept-Ranges: bytes\r\n"
            if status.hasPrefix("206") {
                headerText += "Content-Range: bytes \(start)-\(end)/\(total)\r\n"
            }
            headerText += "Content-Length: \(length)\r\n"
            headerText += "Connection: close\r\n\r\n"
            guard await sendText(conn, headerText) else { conn.cancel(); return }
            if method == "HEAD" { conn.cancel(); return }
            // 按 1MB 切片边等边发：等一片、发一片，内存只留一片。
            var offset = start
            while offset <= end {
                if Task.isCancelled { conn.cancel(); return }
                let sliceLen = Int(min(1_048_576, end - offset + 1))
                let ok = await session.waitForRange(
                    offset..<(offset + UInt64(sliceLen)), timeout: StreamSession.waitTimeout)
                guard ok else { conn.cancel(); return }
                guard let data = await session.readSlice(offset: offset, length: sliceLen) else {
                    conn.cancel()
                    return
                }
                guard await sendData(conn, data) else { conn.cancel(); return }
                offset += UInt64(sliceLen)
            }
            conn.cancel()
        }
    }

    // -- 发送小助手（continuation 包一层 NWConnection.send；失败返回 false） --

    private func sendText(_ conn: NWConnection, _ text: String) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            conn.send(content: Data(text.utf8), completion: .contentProcessed { error in
                cont.resume(returning: error == nil)
            })
        }
    }

    private func sendData(_ conn: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            conn.send(content: data, completion: .contentProcessed { error in
                cont.resume(returning: error == nil)
            })
        }
    }

    private func sendSimple(_ conn: NWConnection, status: String, body: String) {
        let text = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        conn.send(content: Data(text.utf8), completion: .contentProcessed { _ in conn.cancel() })
    }
}

// MARK: - 播放管理（@MainActor，AppState 持有，全 App 唯一）

@MainActor
final class StreamPlaybackManager: ObservableObject {
    struct PlayingInfo: Identifiable, Equatable {
        var id: String // 会话 token，同时是本地地址路径的一部分
        var fsId: Int64
        var name: String
        var totalBytes: UInt64
        var cachedBytes: UInt64 = 0
        var failed = false
        var errorMessage: String?
    }

    static let maxConcurrentStreams = 2
    static let iinaBundleId = "com.colliderli.iina"

    @Published private(set) var playing: [PlayingInfo] = []

    /// 播放缓存上限（AppState 从设置同步过来；会话创建时快照进会话）。
    var cacheCapBytes: UInt64 = StreamCache.maxBytesDefault

    private var sessions: [String: StreamSession] = [:]
    private var urls: [String: URL] = [:]
    private var server: StreamServer?
    private var progressTasks: [String: Task<Void, Never>] = [:]
    private let urlSession: URLSession

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 0
        self.urlSession = URLSession(configuration: cfg)
    }

    var isIINAInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.iinaBundleId) != nil
    }

    func isPlaying(fsId: Int64) -> Bool {
        playing.contains { $0.fsId == fsId }
    }

    /// 开始播放：取直链 → 起本地服务 → 建会话 → 用 IINA 打开本地地址。
    /// 同一文件已在播时不重复建会话（调用方先调 isPlaying 走 reopen）。
    func play(entry: FileEntry) async throws {
        let fsId = Int64(entry.fsid) ?? 0
        guard fsId != 0 else { throw Fail("缺少文件 id，无法播放") }
        guard entry.size > 0 else { throw Fail("空文件无法播放") }
        guard playing.count < Self.maxConcurrentStreams else {
            throw Fail("同时最多播 2 个视频，请先停掉一个。")
        }
        let rawDlink = try await TransferEngine.defaultLinkFetcher(fsId: fsId)
        if server == nil { server = StreamServer() }
        let port = try await server!.start()
        guard port != 0 else { throw Fail("本地播放服务启动失败") }
        let session = StreamSession(
            fsId: fsId, name: entry.name, totalBytes: entry.size, dlink: rawDlink,
            capBytes: cacheCapBytes, session: urlSession,
            linkFetcher: { fsId in try await TransferEngine.defaultLinkFetcher(fsId: fsId) },
            tokenReader: { TransferEngine.defaultTokenReader() })
        let token = await session.token
        server?.register(token: token, session: session)
        sessions[token] = session
        let url = await session.streamURL(port: port)
        urls[token] = url
        playing.append(PlayingInfo(id: token, fsId: fsId, name: entry.name,
                                   totalBytes: entry.size))
        await session.start()
        openInIINA(url: url)
        // 每秒刷新一次缓存进度与失败态（传输页“正在播放”用）。
        progressTasks[token] = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let session = self.sessions[token] else { return }
                let cached = await session.cachedBytes()
                let failed = await session.failed
                let msg = await session.failureMessage
                if let i = self.playing.firstIndex(where: { $0.id == token }) {
                    self.playing[i].cachedBytes = cached
                    self.playing[i].failed = failed
                    self.playing[i].errorMessage = msg
                }
            }
        }
    }

    /// 同一文件已在播：不再建会话，直接把原本地地址再交给 IINA 打开。
    func reopen(fsId: Int64) {
        guard let info = playing.first(where: { $0.fsId == fsId }),
              let url = urls[info.id] else { return }
        openInIINA(url: url)
    }

    /// 停止一路播放：停取数、注销会话、保留缓存（重播秒开）；没人播了就停服务。
    func stop(id: String) {
        progressTasks[id]?.cancel()
        progressTasks[id] = nil
        if let session = sessions[id] {
            Task { await session.stop() }
        }
        sessions[id] = nil
        urls[id] = nil
        server?.unregister(token: id)
        playing.removeAll { $0.id == id }
        if sessions.isEmpty {
            server?.stop()
            server = nil
        }
    }

    func stopAll() {
        for id in sessions.keys { stop(id: id) }
    }

    private func openInIINA(url: URL) {
        guard let appURL = NSWorkspace.shared.urlForApplication(
            withBundleIdentifier: Self.iinaBundleId) else { return }
        NSWorkspace.shared.open(
            [url], withApplicationAt: appURL,
            configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
}
