import Foundation
import CoreFoundation
import AppKit
import Combine

// ---------------------------------------------------------------------------
// 进程内官方方式下载引擎（v0.3.0 新增，与 bdpan CLI 引擎并存，互不干扰）
//
// 链路：XpanClient.filemetas(fsids:dlink:) 取 dlink → 拼 &access_token=<token>
//      → 多连接 Range 请求（期望 206）分块下载。
// 独立于 AppState.send() 的串行 Job 队列：引擎自带 TaskGroup + URLSession，
// AppState / 任何 View 文件均未改动，接线时由 UI 层持有 TransferEngine 并
// 把 tasks 绑定到传输页任务卡（文件名/大小/速度/剩余时间/百分比/暂停/取消）。
//
// 约定（与任务书一致）：
// - 分块：>=15MB 用设置里的下载分片大小（1/2/4/8MB，默认 4MB）；
//   10–15MB 用 1MB；5–10MB 用 512KB；<5MB 用 256KB。
// - 动态块队列：worker 空闲即领下一块，不均分。
// - 下载默认：单文件 4 并发，同时 1 个文件（maxConcurrentFiles）。
//   实测（2026-11-30）：CloudDrive 4 并发与 Nimbus 12 并发速度相同，
//   并发再多速度反而下降（管子已被占满，多路只剩开销和互相挤占），
//   所以默认改保守值 4，用户可在设置里改（2/4/8/12/16，最高 16）。
// - 失败：每块最多 3 次尝试，第 2/3 次先重新调 filemetas 换链再试。
// - v0.5.18 流式取数：整块一个请求（回到 v0.5.1 的做法），用 URLSession.bytes
//   边到边写：256KB 一攒即写盘、即报进度（0.25 秒节流），进度顺滑、速度
//   也回到整块单请求的水平。v0.5.2 的 1MB 子块串行多请求虽然顺滑，但
//   请求数变 4 倍、每工人手里同时只传 1MB，吞吐掉了下来（实测只剩 ~10MB/s）。
//   60 秒无数据看门狗 + 请求空闲超时 60 秒双保险，停滞即换链重试。
// - 断点：~/Library/Application Support/Nimbus/Transfers/DownloadStates/
//   下的 <SHA256(目标绝对路径)前16位>.json，存已完成块索引、totalBytes、
//   原始 dlink（不含 token，绝不存 access_token）。不在用户文件旁边写侧文件。
// - 写入：按偏移 FileHandle seek + write，不预分配文件。
// - 完成：校验文件大小，不对即 failed，保留部分文件与状态文件。
// - 失败态：保留 errorMessage、部分文件与状态文件，retry() 从已完成块继续。
// - 保存位置：引擎绝不自动弹框；UI 层每次调用 promptSaveLocation(defaultName:)
//   让用户选（用户要求每次下载都弹保存框，默认目录 ~/Downloads）。
// - 正文预览：fetchTextPreview(fsId:) 只 Range 取文件开头 256KB 解码显示，
//   不走 bdpan、不下载整个文件；解码链 UTF-8 → GB18030 → latin1，
//   含 NUL 字节视为二进制、抛“非文本文件，无法预览正文”。
// - 测试：init 可注入 URLSession / linkFetcher / tokenReader，全程可用假数据，
//   不需要真实百度账号或 token。
// ---------------------------------------------------------------------------

// MARK: - 任务模型

enum DownloadStatus: String, Codable, Sendable, CaseIterable {
    case active      // 下载中（含排队等空闲槽位）
    case paused      // 已暂停（保留部分文件与状态文件，可 resume）
    case failed      // 失败（保留 errorMessage、部分文件与状态文件，可 retry）
    case done        // 已完成（大小校验通过）
    case cancelled   // 已取消（部分文件与状态文件已删，不可续传）

    var text: String {
        switch self {
        case .active: return "下载中"
        case .paused: return "已暂停"
        case .failed: return "下载失败"
        case .done: return "已完成"
        case .cancelled: return "已取消"
        }
    }
}

/// 任务方向：下载蓝徽章 / 上传绿徽章（v7 任务卡）。当前引擎只建下载任务，
/// 上传走 bdpan 子进程（Engine.bdUpload），不在此列表里；字段为以后接上传任务预留。
enum DownloadDirection: String, Codable, Sendable {
    case download
    case upload
}

struct DownloadTask: Identifiable, Equatable, Sendable {
    var id: UUID = UUID()
    var name: String
    var remotePath: String
    var fsId: Int64
    var totalBytes: UInt64
    var doneBytes: UInt64 = 0
    var status: DownloadStatus = .active
    var direction: DownloadDirection = .download
    var speedBytesPerSec: Double = 0
    var etaSeconds: Double? = nil
    var errorMessage: String? = nil
    var retryCount: Int = 0
    var saveURL: URL?
    var chunkSize: Int
    var parallelism: Int
    /// 已完成块索引（内存快照；断点续传以状态文件为准，见 DownloadStateFile）。
    var completedChunks: Set<Int> = []
    /// 原始 dlink（不含 token），仅内存持有，不进状态文件以外的任何持久化。
    var dlink: String? = nil
    var createdAt: Date = Date()

    init(id: UUID = UUID(), name: String, remotePath: String, fsId: Int64,
         totalBytes: UInt64, saveURL: URL? = nil,
         parallelism: Int = TransferEngine.defaultParallelism,
         largeChunkSize: Int = TransferEngine.defaultLargeChunkSize) {
        self.id = id
        self.name = name
        self.remotePath = remotePath
        self.fsId = fsId
        self.totalBytes = totalBytes
        self.saveURL = saveURL
        self.chunkSize = Self.chunkSize(for: totalBytes, largeChunkSize: largeChunkSize)
        self.parallelism = max(1, parallelism)
    }

    // -- 分块规则（任务书） --
    /// 大文件（>=15MB）分片用设置里的下载分片大小（默认 4MB）；
    /// 其余仍按文件大小分档。
    static func chunkSize(for totalBytes: UInt64,
                          largeChunkSize: Int = TransferEngine.defaultLargeChunkSize) -> Int {
        let mb: UInt64 = 1024 * 1024
        switch totalBytes {
        case 0..<5 * mb: return 256 * 1024
        case 5 * mb..<10 * mb: return 512 * 1024
        case 10 * mb..<15 * mb: return 1024 * 1024
        default: return max(1 * 1024 * 1024, largeChunkSize)
        }
    }

    static func chunkRanges(totalBytes: UInt64, chunkSize: Int) -> [Range<UInt64>] {
        guard totalBytes > 0, chunkSize > 0 else { return [] }
        var out: [Range<UInt64>] = []
        var start: UInt64 = 0
        let step = UInt64(chunkSize)
        while start < totalBytes {
            let end = min(start + step, totalBytes)
            out.append(start..<end)
            start = end
        }
        return out
    }

    var totalChunks: Int {
        guard totalBytes > 0, chunkSize > 0 else { return 0 }
        return Int((totalBytes + UInt64(chunkSize) - 1) / UInt64(chunkSize))
    }

    // -- 供传输页任务卡直接用的派生字段（对应设计稿 v7 任务卡） --
    /// 0...1
    var progress: Double {
        if totalBytes == 0 { return status == .done ? 1 : 0 }
        return min(1, Double(doneBytes) / Double(totalBytes))
    }

    var percentText: String { "\(Int(progress * 100))%" }
    var formattedSize: String { fmtSize(totalBytes) }
    var formattedDoneSize: String { fmtSize(doneBytes) }
    var formattedSpeed: String {
        speedBytesPerSec <= 0 ? "—" : "\(fmtSize(UInt64(speedBytesPerSec)))/s"
    }

    var formattedETA: String {
        guard let eta = etaSeconds, eta.isFinite, eta > 0 else { return "—" }
        return "剩余 \(fmtDuration(eta))"
    }

    var statusText: String { status.text }
}

/// 秒 → "45秒" / "3分20秒" / "2小时5分"（传输页剩余时间用）。
func fmtDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "—" }
    let s = Int(seconds.rounded())
    if s < 60 { return "\(s)秒" }
    if s < 3600 { return "\(s / 60)分\(s % 60)秒" }
    return "\(s / 3600)小时\((s % 3600) / 60)分"
}

// MARK: - 断点状态文件（统一数据目录 Transfers/DownloadStates/ 下的哈希 JSON）

/// 只存：已完成块索引、totalBytes、原始 dlink。绝不存 access_token。
/// 文件名 = SHA256("download:" + 目标绝对路径) 前 16 位 hex + .json
/// （见 LocalStore.transferStateFileURL）。旧版在目标文件旁边的
/// `<文件名>.nimbus-downloading` 只在 load() 恢复时读一次并导入新位置
/// 后删除，不全盘扫描。
struct DownloadStateFile: Codable, Sendable {
    var version: Int = 1
    var fsId: Int64
    var totalBytes: UInt64
    var chunkSize: Int
    var dlink: String
    var completedChunks: [Int]
    var updatedAt: Date = Date()

    static func stateFileURL(for saveURL: URL) -> URL {
        LocalStore.transferStateFileURL(kind: .download, key: "download:\(saveURL.path)")
    }

    /// 旧版侧文件路径（仅用于一次性导入与删除，不再新建）。
    static func legacyStateFileURL(for saveURL: URL) -> URL {
        saveURL.appendingPathExtension("nimbus-downloading")
    }

    static func load(for saveURL: URL) -> DownloadStateFile? {
        let url = stateFileURL(for: saveURL)
        if let data = try? Data(contentsOf: url),
           let state = try? JSONDecoder().decode(DownloadStateFile.self, from: data) {
            return state
        }
        // 旧版导入：对应任务恢复时按旧路径读一次，导入新位置后删旧文件。
        let legacy = legacyStateFileURL(for: saveURL)
        guard let data = try? Data(contentsOf: legacy),
              let state = try? JSONDecoder().decode(DownloadStateFile.self, from: data) else {
            return nil
        }
        save(state, for: url)
        try? FileManager.default.removeItem(at: legacy)
        return state
    }

    static func save(_ state: DownloadStateFile, for stateURL: URL) {
        try? FileManager.default.createDirectory(
            at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateURL, options: [.atomic])
    }

    static func delete(for saveURL: URL) {
        try? FileManager.default.removeItem(at: stateFileURL(for: saveURL))
        try? FileManager.default.removeItem(at: legacyStateFileURL(for: saveURL))
    }
}

// MARK: - 内部事件与共享件（runner 在后台 Task 里跑，通过事件流回主线程）

enum DownloadOutcome: Sendable {
    case done(totalBytes: UInt64)
    case failed(message: String, retryCount: Int)
    case cancelled
}

enum DownloadRunnerEvent: Sendable {
    case progress(doneBytes: UInt64, speedBytesPerSec: Double, etaSeconds: Double?,
                  retryCount: Int, completedChunks: [Int])
    case finished(DownloadOutcome)
}

/// AsyncStream.Continuation 的线程安全持有盒（NSLock 保护；runner 在 detached
/// Task 里 yield，消费端在 @MainActor 的 Task 里读）。
final class DownloadEventBox: @unchecked Sendable {
    private let lock = NSLock()
    private var _continuation: AsyncStream<DownloadRunnerEvent>.Continuation?

    var continuation: AsyncStream<DownloadRunnerEvent>.Continuation? {
        get { lock.lock(); defer { lock.unlock() }; return _continuation }
        set { lock.lock(); defer { lock.unlock() }; _continuation = newValue }
    }

    func yield(_ event: DownloadRunnerEvent) {
        lock.lock(); let cont = _continuation; lock.unlock()
        cont?.yield(event)
    }

    func finish() {
        lock.lock(); let cont = _continuation; lock.unlock()
        cont?.finish()
    }
}

/// 动态块队列 + 当前 dlink + 重试计数 + 状态文件持久化（actor 保证多 worker 安全）。
/// worker 空闲即调 next() 领下一块，不均分；每完成一块就写一次状态文件。
actor DownloadChunkQueue {
    let totalBytes: UInt64
    let chunkSize: Int
    let ranges: [Range<UInt64>]
    let fsId: Int64
    let stateURL: URL
    private var nextIndex = 0
    private var claimed: Set<Int> = []
    private var completed: Set<Int>
    private var dlink: String
    private var retries = 0
    private var doneBytes: UInt64

    init(totalBytes: UInt64, chunkSize: Int, ranges: [Range<UInt64>],
         completed: Set<Int>, fsId: Int64, dlink: String, stateURL: URL) {
        self.totalBytes = totalBytes
        self.chunkSize = chunkSize
        self.ranges = ranges
        self.completed = completed
        self.fsId = fsId
        self.dlink = dlink
        self.stateURL = stateURL
        self.doneBytes = completed.reduce(0) {
            $0 + UInt64(ranges[$1].upperBound - ranges[$1].lowerBound)
        }
    }

    /// 领下一块（跳过已完成与已被领走的）；无块可领返回 nil，worker 随即退出。
    func next() -> Int? {
        while nextIndex < ranges.count {
            let idx = nextIndex
            nextIndex += 1
            if completed.contains(idx) || claimed.contains(idx) { continue }
            claimed.insert(idx)
            return idx
        }
        return nil
    }

    /// 标记一块完成，写状态文件，返回（累计已下字节，全部已完成块索引）。
    func complete(_ idx: Int) -> (doneBytes: UInt64, completed: [Int]) {
        completed.insert(idx)
        doneBytes += UInt64(ranges[idx].upperBound - ranges[idx].lowerBound)
        persist()
        return (doneBytes, completed.sorted())
    }

    /// 已完成块的累计字节（进行中分片的已到字节不计，由 worker 另算）。
    func completedBytes() -> UInt64 { doneBytes }

    /// 已完成块索引（节流进度事件用：不传会把 UI 里的已完成集合清掉）。
    func completedIndices() -> [Int] { completed.sorted() }

    func noteRetry() { retries += 1 }
    func retryCount() -> Int { retries }
    func currentDlink() -> String { dlink }

    func setDlink(_ value: String) {
        dlink = value
        persist()
    }

    /// 大小校验失败时调用：已完成集合不可信，清空后保留状态文件，等 retry() 全量重下。
    func clearCompleted() {
        completed = []
        claimed = []
        doneBytes = 0
        persist()
    }

    private func persist() {
        let state = DownloadStateFile(
            version: 1, fsId: fsId, totalBytes: totalBytes, chunkSize: chunkSize,
            dlink: dlink, completedChunks: completed.sorted(), updatedAt: Date())
        DownloadStateFile.save(state, for: stateURL)
    }
}

/// 按偏移写文件的 actor：多个 worker 并发调 write，actor 串行化 seek + write。
/// 不预分配文件（只在不存在时建空文件）。
actor ChunkWriter {
    private let url: URL
    private var handle: FileHandle?

    init(url: URL) { self.url = url }

    func open() throws {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil) else {
                throw Fail("无法创建目标文件")
            }
        }
        handle = try FileHandle(forWritingTo: url)
    }

    func write(_ data: Data, at offset: UInt64) throws {
        guard let handle else { throw Fail("目标文件未打开") }
        try handle.seek(toOffset: offset)
        handle.write(data)
    }

    func close() {
        try? handle?.close()
        handle = nil
    }
}

/// 速度统计：最近 3 秒滑动窗口；窗口不足 0.5 秒时退化为自开始的平均速度。
actor SpeedTracker {
    private let startDate = Date()
    private var samples: [(date: Date, bytes: UInt64)] = []

    func note(bytes: UInt64, doneBytes: UInt64, totalBytes: UInt64) -> (speed: Double, eta: Double?) {
        let now = Date()
        samples.append((now, bytes))
        samples.removeAll { now.timeIntervalSince($0.date) > 3 }
        let windowBytes = samples.reduce(0) { $0 + $1.bytes }
        let windowSpan = now.timeIntervalSince(samples.first?.date ?? now)
        let speed: Double
        if windowSpan >= 0.5 {
            speed = Double(windowBytes) / windowSpan
        } else {
            speed = Double(doneBytes) / max(now.timeIntervalSince(startDate), 0.1)
        }
        let eta: Double? = speed > 0 && totalBytes > doneBytes
            ? Double(totalBytes - doneBytes) / speed : nil
        return (speed, eta)
    }
}

/// 线程安全的心跳时间戳（流式下载看门狗用）：记录最近一次收到数据的时刻。
/// 流任务每收到 64KB 或每写盘一次打点一次，看门狗每 5 秒查一次；锁保护，
/// 跨任务组子任务共享。v0.5.18 新增。
private final class IdleHeartbeat: @unchecked Sendable {
    private let lock = NSLock()
    private var _last = Date()

    var last: Date {
        lock.lock(); defer { lock.unlock() }
        return _last
    }

    func mark() {
        lock.lock(); _last = Date(); lock.unlock()
    }
}

// MARK: - 下载执行器（与 @MainActor 的 TransferEngine 解耦，可独立测试）

/// 在后台 Task 里跑的实际下载逻辑；只通过事件盒向引擎汇报进度与结果，
/// 不直接碰任何 @MainActor 状态，因此 pause/cancel 只需取消其 Task。
struct DownloadRunner: @unchecked Sendable {
    let session: URLSession
    let linkFetcher: @Sendable (Int64) async throws -> String
    let tokenReader: @Sendable () -> String?

    private static let maxChunkRetries = 3

    /// 绝不把含 token 的 URL 写入日志：本函数只拼串，不打印。
    private func authenticatedURL(rawDlink: String) -> String {
        guard let token = tokenReader(), !token.isEmpty else { return rawDlink }
        let sep = rawDlink.contains("?") ? "&" : "?"
        return rawDlink + sep + "access_token=" + urlEncode(token)
    }

    func run(snapshot: DownloadTask, events: DownloadEventBox) async {
        if Task.isCancelled {
            events.yield(.finished(.cancelled))
            return
        }
        guard let saveURL = snapshot.saveURL else {
            events.yield(.finished(.failed(message: "没有保存位置", retryCount: snapshot.retryCount)))
            return
        }
        var queue: DownloadChunkQueue? = nil
        do {
            try Task.checkCancellation()
            let total = snapshot.totalBytes

            // 0 字节文件：直接建空文件即完成。
            if total == 0 {
                if !FileManager.default.fileExists(atPath: saveURL.path) {
                    FileManager.default.createFile(atPath: saveURL.path, contents: nil)
                }
                DownloadStateFile.delete(for: saveURL)
                events.yield(.finished(.done(totalBytes: 0)))
                return
            }

            let ranges = DownloadTask.chunkRanges(totalBytes: total, chunkSize: snapshot.chunkSize)

            // -- 断点续传：读状态文件，校验一致性 --
            var completed = Set<Int>()
            var storedDlink: String? = nil
            if let state = DownloadStateFile.load(for: saveURL),
               state.fsId == snapshot.fsId, state.totalBytes == total,
               state.chunkSize == snapshot.chunkSize {
                completed = Set(state.completedChunks).filter { $0 >= 0 && $0 < ranges.count }
                storedDlink = state.dlink.isEmpty ? nil : state.dlink
            }
            let fm = FileManager.default
            if !fm.fileExists(atPath: saveURL.path) {
                completed = []
            } else if let size = (try? fm.attributesOfItem(atPath: saveURL.path))?[.size] as? NSNumber {
                let sizeValue = size.uint64Value
                let need = completed.map { ranges[$0].upperBound }.max() ?? 0
                if sizeValue < need || sizeValue > total {
                    // 文件与状态对不上（被外部改过/删过）：状态不可信，从头下。
                    completed = []
                }
            }

            // -- 取链：优先 fresh，失败时用状态文件里的旧链兜底（旧链本身不含 token，
            //    请求时再拼当前 token，所以 token 换过也能用） --
            var rawDlink: String? = try? await linkFetcher(snapshot.fsId)
            if rawDlink == nil { rawDlink = storedDlink }
            guard let firstLink = rawDlink, !firstLink.isEmpty else {
                throw Fail("未取到下载链接")
            }

            queue = DownloadChunkQueue(
                totalBytes: total, chunkSize: snapshot.chunkSize, ranges: ranges,
                completed: completed, fsId: snapshot.fsId, dlink: firstLink,
                stateURL: DownloadStateFile.stateFileURL(for: saveURL))
            guard let queue else { throw Fail("内部错误：分块队列未创建") }

            let writer = ChunkWriter(url: saveURL)
            try await writer.open()
            let tracker = SpeedTracker()
            do {
                let remaining = ranges.count - completed.count
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for _ in 0..<min(max(1, snapshot.parallelism), max(remaining, 1)) {
                        group.addTask {
                            try await self.downloadWorker(
                                queue: queue, writer: writer, tracker: tracker,
                                ranges: ranges, snapshot: snapshot, events: events)
                        }
                    }
                    try await group.waitForAll()
                }
                await writer.close()
            } catch {
                await writer.close()
                throw error
            }

            // -- 完成：校验大小 --
            let finalSize = (try? fm.attributesOfItem(atPath: saveURL.path))?[.size] as? NSNumber
            guard finalSize?.uint64Value == total else {
                await queue.clearCompleted()
                throw Fail("下载完成但大小校验失败（实际 \(finalSize?.uint64Value ?? 0) 字节，期望 \(total) 字节），已保留部分文件，点重试将重新下载")
            }
            DownloadStateFile.delete(for: saveURL)
            events.yield(.finished(.done(totalBytes: total)))
        } catch is CancellationError {
            events.yield(.finished(.cancelled))
        } catch {
            let rc = await queue?.retryCount() ?? snapshot.retryCount
            events.yield(.finished(.failed(message: errString(error), retryCount: rc)))
        }
    }

    /// v0.5.18：整块一个请求 + 流式写盘——回到 v0.5.1 的“一个分片一个
    /// 请求”（整块 Range 一次拉完），但不等整块到手：用 URLSession.bytes
    /// 边到边写，256KB 一攒即写盘、即报进度（0.25 秒节流），进度顺滑
    /// 如 v0.5.2、速度回到 v0.5.1。v0.5.2 的 1MB 子块串行多请求虽然
    /// 顺滑，但请求数变 4 倍、每工人手里同时只传 1MB，吞吐掉了下来。
    /// 60 秒无数据看门狗（心跳任务）+ 请求空闲超时 60 秒双保险，停滞
    /// 即换链重试；整块收满才算成功，否则重试。
    private func downloadWorker(queue: DownloadChunkQueue, writer: ChunkWriter,
                                tracker: SpeedTracker, ranges: [Range<UInt64>],
                                snapshot: DownloadTask, events: DownloadEventBox) async throws {
        while let idx = await queue.next() {
            try Task.checkCancellation()
            let range = ranges[idx]
            let expected = UInt64(range.upperBound - range.lowerBound)
            var lastError: Error? = nil
            var succeeded = false
            for attempt in 0..<Self.maxChunkRetries {
                if Task.isCancelled { throw CancellationError() }
                if attempt > 0 {
                    // 先换链（重新调 filemetas）再试。
                    await queue.noteRetry()
                    if let fresh = try? await linkFetcher(snapshot.fsId) {
                        await queue.setDlink(fresh)
                    }
                }
                do {
                    let raw = await queue.currentDlink()
                    guard let url = URL(string: authenticatedURL(rawDlink: raw)) else {
                        throw Fail("下载链接无效")
                    }
                    var req = URLRequest(url: url)
                    req.setValue("bytes=\(range.lowerBound)-\(range.upperBound - 1)",
                                 forHTTPHeaderField: "Range")
                    // 空闲超时 60 秒：无数据到达即失败（看门狗之外的第二道防线）。
                    req.timeoutInterval = 60
                    let (bytes, resp) = try await session.bytes(for: req)
                    guard let http = resp as? HTTPURLResponse else {
                        throw Fail("下载无响应")
                    }
                    // 206 是正常分块响应；200 仅在整文件只有一块时接受（服务端
                    // 忽略 Range 返回全文，此时流就是整个文件，与本块等长）。
                    guard http.statusCode == 206
                        || (http.statusCode == 200 && ranges.count == 1)
                    else {
                        throw Fail("分块 \(idx) 请求失败（HTTP \(http.statusCode)）")
                    }
                    // -- 一个请求内流式取数：字节边到边写，256KB 一攒 --
                    let heartbeat = IdleHeartbeat()
                    let written = try await withThrowingTaskGroup(of: UInt64.self) { group in
                        group.addTask {
                            var buffer = [UInt8]()
                            buffer.reserveCapacity(256 * 1024)
                            var offset = range.lowerBound
                            var chunkWritten: UInt64 = 0
                            var pendingBytes: UInt64 = 0
                            var lastYield = Date.distantPast
                            var sinceHeartbeat: UInt64 = 0
                            for try await byte in bytes {
                                try Task.checkCancellation()
                                buffer.append(byte)
                                sinceHeartbeat += 1
                                if sinceHeartbeat >= 64 * 1024 {
                                    heartbeat.mark()
                                    sinceHeartbeat = 0
                                }
                                if buffer.count >= 256 * 1024 {
                                    let data = Data(buffer)
                                    try await writer.write(data, at: offset)
                                    offset += UInt64(data.count)
                                    chunkWritten += UInt64(data.count)
                                    pendingBytes += UInt64(data.count)
                                    buffer.removeAll(keepingCapacity: true)
                                    heartbeat.mark()
                                    // 节流报进度：每 0.25 秒报一次（含本块已写字节），不然
                                    // 256KB 一报、30MB/s 就是每秒 120 次主线程事件，界面抖。
                                    let now = Date()
                                    if now.timeIntervalSince(lastYield) >= 0.25 {
                                        lastYield = now
                                        let base = await queue.completedBytes()
                                        let doneList = await queue.completedIndices()
                                        let (speed, eta) = await tracker.note(
                                            bytes: pendingBytes, doneBytes: base + chunkWritten,
                                            totalBytes: snapshot.totalBytes)
                                        pendingBytes = 0
                                        let rc = await queue.retryCount()
                                        events.yield(.progress(doneBytes: base + chunkWritten, speedBytesPerSec: speed,
                                                               etaSeconds: eta, retryCount: rc, completedChunks: doneList))
                                    }
                                }
                            }
                            // 尾巴：不足 256KB 的剩余字节也写盘。
                            if !buffer.isEmpty {
                                let data = Data(buffer)
                                try await writer.write(data, at: offset)
                                chunkWritten += UInt64(data.count)
                                pendingBytes += UInt64(data.count)
                            }
                            return chunkWritten
                        }
                        group.addTask { () -> UInt64 in
                            // 看门狗：60 秒无数据（无 64KB 心跳、无写盘）即判停滞，
                            // 抛错后外层换链重试；流完成时随组退出。
                            while true {
                                try await Task.sleep(for: .seconds(5))
                                try Task.checkCancellation()
                                if Date().timeIntervalSince(heartbeat.last) > 60 {
                                    throw Fail("分块 \(idx) 60 秒无数据，换链重试")
                                }
                            }
                        }
                        let first = try await group.next()
                        group.cancelAll()
                        return first ?? 0
                    }
                    // 长度校验：整块必须收满，否则当失败换链重试。
                    guard written == expected else {
                        throw Fail("分块 \(idx) 长度不符（收到 \(written) 字节，期望 \(expected) 字节）")
                    }
                    succeeded = true
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    lastError = error
                    continue
                }
            }
            guard succeeded else {
                throw lastError ?? Fail("分块 \(idx) 下载失败")
            }
            try Task.checkCancellation()
            let (done, completed) = await queue.complete(idx)
            let (speed, eta) = await tracker.note(
                bytes: 0, doneBytes: done, totalBytes: snapshot.totalBytes)
            let rc = await queue.retryCount()
            events.yield(.progress(doneBytes: done, speedBytesPerSec: speed, etaSeconds: eta,
                                   retryCount: rc, completedChunks: completed))
        }
    }

}

// MARK: - 引擎（@MainActor，UI 层持有并绑定 tasks）

@MainActor
final class TransferEngine: ObservableObject {
    /// 下载默认：单文件 4 并发（实测 4 与 12 速度相同，再多反而慢；
    /// 用户可在设置里改 2/4/8/12/16）。
    /// nonisolated：纯常量（Int/String），供 nonisolated 的 DownloadTask.init /
    /// start(...) 默认参数引用；否则 Swift 6 语言模式下报错（现为 warning）。
    nonisolated static let defaultParallelism = 4
    /// 下载默认：大文件分片 4MB（设置里可改 1/2/4/8MB）。
    nonisolated static let defaultLargeChunkSize = 4 * 1024 * 1024
    /// SVIP 默认：同时 1 个文件。
    nonisolated static let defaultMaxConcurrentFiles = 1
    nonisolated static let downloadDirDefaultsKey = "downloadDir"

    @Published private(set) var tasks: [DownloadTask] = []

    /// 同时下载的文件数（默认 1；超出排队，状态仍为 active、速度为 0）。
    var maxConcurrentFiles: Int = defaultMaxConcurrentFiles

    private let session: URLSession
    private let linkFetcher: @Sendable (Int64) async throws -> String
    private let tokenReader: @Sendable () -> String?
    private var runners: [UUID: Task<Void, Never>] = [:]
    private var consumers: [UUID: Task<Void, Never>] = [:]
    private var runningIds: Set<UUID> = []

    /// - Parameters:
    ///   - session: 注入用（默认新建一个请求超时 300 秒、不限总时长的会话；
    ///     测试可注入带自定义 URLProtocol 的会话）。
    ///   - linkFetcher: 取原始 dlink 的函数（默认走真实 XpanClient.filemetas）；
    ///     测试可注入返回假链的闭包。
    ///   - tokenReader: 读 token 的函数（默认 LocalStore.loadToken()）；
    ///     测试可注入返回 nil（此时 linkFetcher 返回的链将原样使用）。
    init(session: URLSession? = nil,
         linkFetcher: (@Sendable (Int64) async throws -> String)? = nil,
         tokenReader: (@Sendable () -> String?)? = nil) {
        if let session {
            self.session = session
        } else {
            // ephemeral 会话：下载走 Range 直写目标文件，不落盘系统缓存。
            let cfg = URLSessionConfiguration.ephemeral
            cfg.urlCache = nil
            cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
            cfg.timeoutIntervalForRequest = 300
            cfg.timeoutIntervalForResource = 0
            self.session = URLSession(configuration: cfg)
        }
        self.linkFetcher = linkFetcher ?? Self.defaultLinkFetcher
        self.tokenReader = tokenReader ?? Self.defaultTokenReader
    }

    // -- 真实取链：后台跑同步 XpanClient.filemetas，不阻塞主线程 --
    nonisolated static func defaultLinkFetcher(fsId: Int64) async throws -> String {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        let map = try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            return try client.filemetas(fsids: [fsId])
        }.value
        guard let link = map[fsId], !link.isEmpty else {
            throw Fail("未取到下载链接（fs_id \(fsId)）")
        }
        return link
    }

    nonisolated static func defaultTokenReader() -> String? {
        LocalStore.loadToken()
    }

    /// 拼 token 的 dlink（与 DownloadRunner.authenticatedURL 同逻辑）：
    /// 只拼串，不打印，token 不进日志。
    private nonisolated func authenticatedURL(rawDlink: String) -> String {
        guard let token = tokenReader(), !token.isEmpty else { return rawDlink }
        let sep = rawDlink.contains("?") ? "&" : "?"
        return rawDlink + sep + "access_token=" + urlEncode(token)
    }

    // -- 正文预览（不走 bdpan）：只取文件开头 256KB --

    /// 全盘文件读正文预览（不走 bdpan）：用 linkFetcher 取 filemetas dlink
    /// （复用 authenticatedURL 拼 token，token 不进日志），对 dlink 发
    /// Range 请求只取开头 256KB（bytes=0-262143），按 UTF-8 解码；失败
    /// 则按 GB18030（GBK）/ latin1 兜底；内容含 NUL 字节视为二进制，抛
    /// Fail("非文本文件，无法预览正文")。服务端忽略 Range 返回全文时也只
    /// 取前 256KB；超过 256KB 的文件在末尾加“\n\n（仅显示开头部分）”。
    /// 复用下载会话 session；async，可在后台 Task 里调（nonisolated，
    /// 不跳回 @MainActor）。大文件/二进制文件不整文件读进内存（只读 256KB）。
    nonisolated func fetchTextPreview(fsId: Int64) async throws -> String {
        guard fsId != 0 else {
            throw Fail("缺少 fs_id，无法取下载链接")
        }
        let rawDlink = try await linkFetcher(fsId)
        guard !rawDlink.isEmpty else {
            throw Fail("未取到下载链接")
        }
        guard let url = URL(string: authenticatedURL(rawDlink: rawDlink)) else {
            throw Fail("下载链接无效")
        }
        var req = URLRequest(url: url)
        req.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw Fail("预览请求失败（HTTP \((resp as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        // 206 正常；200（服务端忽略 Range 返回全文）也接受，但只取前 256KB。
        let previewBytes = 256 * 1024
        let totalFromRange: Int? = {
            // Content-Range: "bytes 0-262143/1234567"
            guard let value = http.value(forHTTPHeaderField: "Content-Range"),
                  let slash = value.lastIndex(of: "/") else { return nil }
            return Int(value[value.index(after: slash)...])
        }()
        let truncated = data.count > previewBytes
            || (totalFromRange.map { $0 > previewBytes } ?? false)
        let head = data.prefix(previewBytes)
        // 二进制嗅探：含 NUL 字节视为非文本（latin1 对任意字节都能解码，
        // 不能靠解码失败判断二进制，必须先查 NUL）。
        guard !head.contains(0) else {
            throw Fail("非文本文件，无法预览正文")
        }
        guard let text = Self.decodePreviewText(head) else {
            throw Fail("非文本文件，无法预览正文")
        }
        return truncated ? text + "\n\n（仅显示开头部分）" : text
    }

    /// 预览正文解码链：UTF-8 → GB18030（GBK）→ latin1。
    /// 截断可能切在多字节字符中间：UTF-8 失败时去掉末尾最多 3 字节再试。
    /// latin1 对任意字节都能解码，所以二进制必须由调用方的 NUL 嗅探先拦。
    /// nonisolated：纯文本解码，不碰任何 actor 状态；调用方 fetchTextPreview
    /// 是 nonisolated，CI 曾报 "main actor-isolated static method
    /// 'decodePreviewText' cannot be called from outside of the actor"。
    nonisolated private static func decodePreviewText(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) { return text }
        for drop in 1...3 where data.count > drop {
            if let text = String(data: data.prefix(data.count - drop), encoding: .utf8) {
                return text
            }
        }
        // GB18030 的 NSStringEncoding：CFStringConvertEncodingToNSStringEncoding
        // (0x0632 = kCFStringEncodingGB_18030_2000；该常量在 CFStringEncodingExt.h，
        // Foundation 未导出，CI 报 "cannot find 'kCFStringEncodingGB_18030_2000'
        // in scope"，改传原始值；转换结果即 0x80000632)。
        let gb18030 = String.Encoding(rawValue:
            CFStringConvertEncodingToNSStringEncoding(0x0632))
        if let text = String(data: data, encoding: gb18030) { return text }
        return String(data: data, encoding: .isoLatin1)
    }

    // -- 保存位置 --

    /// 默认下载目录：UserDefaults key "downloadDir"，缺省 ~/Downloads。
    nonisolated static func defaultDownloadDirectory() -> URL {
        if let saved = UserDefaults.standard.string(forKey: downloadDirDefaultsKey),
           !saved.isEmpty {
            return URL(fileURLWithPath: saved, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Downloads", isDirectory: true)
    }

    static func setDefaultDownloadDirectory(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: downloadDirDefaultsKey)
    }

    /// 弹 NSSavePanel 让用户选保存位置（默认目录为默认下载目录）。
    /// 由 UI 层调用（例如用户每次点下载时）；引擎内部绝不自动弹框，
    /// 以保持引擎可测试。用户取消时 completion 传 nil。
    /// 弹出方式：旧版用 panel.runModal()——同步阻塞主线程，界面先冻住
    /// 再“刷一下”弹出选择器，很突兀。改成 beginSheetModal（照
    /// AppState.uploadFiles 的做法）：以 sheet 形式贴在 Nimbus 窗口上
    /// 滑入滑出（系统自带动效），不阻塞主线程，选完后在 completion 里
    /// 回调；找不到主窗口时才回退 runModal。签名从同步返回 URL?
    /// 改成 completion 回调，调用方 AppState.downloadSelected 已同步改
    /// 成链式回调（逐个弹框）。
    func promptSaveLocation(defaultName: String, completion: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = defaultName
        panel.directoryURL = Self.defaultDownloadDirectory()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.message = "选择下载保存位置"
        guard let window = NSApp.windows.first(where: { $0.title == "Nimbus" }) else {
            completion(panel.runModal() == .OK ? panel.url : nil)
            return
        }
        panel.beginSheetModal(for: window) { response in
            completion(response == .OK ? panel.url : nil)
        }
    }

    // -- 任务管理 --

    func task(id: UUID) -> DownloadTask? {
        tasks.first { $0.id == id }
    }

    /// 该任务是否正占着下载槽位（在跑）。active 但未占槽位 = 排队中（速度 0）。
    func isRunning(id: UUID) -> Bool {
        runningIds.contains(id)
    }

    /// 进行中（含已暂停）：传输页「进行中」分组用。
    var activeTasks: [DownloadTask] {
        tasks.filter { $0.status == .active || $0.status == .paused }
    }

    /// 失败的任务（可 retry）。
    var failedTasks: [DownloadTask] {
        tasks.filter { $0.status == .failed }
    }

    /// 已结束：传输页「已完成」/「记录」分组用。
    var completedTasks: [DownloadTask] {
        tasks.filter { $0.status == .done || $0.status == .cancelled }
    }

    /// 开始下载。saveURL 为 nil 时存到默认下载目录下同名文件。
    /// 同一 fsId + 同一保存位置已有 active/paused/failed 任务时不重复建，
    /// 直接返回已有任务的 id。
    @discardableResult
    func start(name: String, remotePath: String, fsId: Int64, totalBytes: UInt64,
               saveURL: URL? = nil, parallelism: Int = TransferEngine.defaultParallelism,
               largeChunkSize: Int = TransferEngine.defaultLargeChunkSize) -> UUID {
        let dest = saveURL ?? Self.defaultDownloadDirectory().appendingPathComponent(name)
        if let existing = tasks.first(where: {
            $0.fsId == fsId && $0.saveURL == dest
            && ($0.status == .active || $0.status == .paused || $0.status == .failed)
        }) {
            return existing.id
        }
        var task = DownloadTask(name: name, remotePath: remotePath, fsId: fsId,
                                totalBytes: totalBytes, saveURL: dest, parallelism: parallelism,
                                largeChunkSize: largeChunkSize)
        if fsId == 0 {
            task.status = .failed
            task.errorMessage = "缺少 fs_id，无法取下载链接"
        } else if let state = DownloadStateFile.load(for: dest),
                  state.fsId == fsId, state.totalBytes == totalBytes,
                  state.chunkSize == task.chunkSize {
            // 断点续传：进列表即显示已下进度。
            let ranges = DownloadTask.chunkRanges(totalBytes: totalBytes, chunkSize: task.chunkSize)
            let done = Set(state.completedChunks).filter { $0 >= 0 && $0 < ranges.count }
            task.completedChunks = done
            task.doneBytes = done.reduce(0) {
                $0 + UInt64(ranges[$1].upperBound - ranges[$1].lowerBound)
            }
        }
        tasks.append(task)
        if task.status == .active {
            startNextQueued()
        }
        return task.id
    }

    /// 从文件列表条目开始下载（FileEntry.fsid 是字符串，转 Int64）。
    @discardableResult
    func start(entry: FileEntry, saveURL: URL? = nil,
               parallelism: Int = TransferEngine.defaultParallelism,
               largeChunkSize: Int = TransferEngine.defaultLargeChunkSize) -> UUID {
        start(name: entry.name, remotePath: entry.path, fsId: Int64(entry.fsid) ?? 0,
              totalBytes: entry.size, saveURL: saveURL, parallelism: parallelism,
              largeChunkSize: largeChunkSize)
    }

    /// 暂停：取消 runner，保留部分文件与状态文件；再 resume() 从已完成块继续。
    func pause(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              tasks[i].status == .active else { return }
        tasks[i].status = .paused
        tasks[i].speedBytesPerSec = 0
        tasks[i].etaSeconds = nil
        runners[id]?.cancel()
        runningIds.remove(id)
    }

    /// 继续已暂停的任务（从已完成块继续；若无空闲槽位则排队）。
    func resume(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              tasks[i].status == .paused else { return }
        tasks[i].status = .active
        tasks[i].errorMessage = nil
        startNextQueued()
    }

    /// 取消：取消 runner；runner 退出后由 finishDownload 删除部分文件与
    /// 状态文件（此时 FileHandle 已关，无竞争），doneBytes 清零。
    func cancel(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              [.active, .paused, .failed].contains(tasks[i].status) else { return }
        tasks[i].status = .cancelled
        tasks[i].speedBytesPerSec = 0
        tasks[i].etaSeconds = nil
        runners[id]?.cancel()
        runningIds.remove(id)
    }

    /// 重试失败的任务：从已完成块继续，不从头下；retryCount +1。
    /// 已取消的任务也可 retry，但文件已删，只能从头开始。
    func retry(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              tasks[i].status == .failed || tasks[i].status == .cancelled else { return }
        if tasks[i].status == .cancelled {
            tasks[i].doneBytes = 0
            tasks[i].completedChunks = []
        }
        tasks[i].retryCount += 1
        tasks[i].status = .active
        tasks[i].errorMessage = nil
        startNextQueued()
    }

    /// 从列表移除已结束（done/failed/cancelled）的任务。进行中的任务不删。
    func removeTask(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              [.done, .failed, .cancelled].contains(tasks[i].status) else { return }
        runners[id]?.cancel()
        runners[id] = nil
        consumers[id]?.cancel()
        consumers[id] = nil
        runningIds.remove(id)
        tasks.remove(at: i)
    }

    // -- 内部：调度与事件处理 --

    private func startNextQueued() {
        guard runningIds.count < maxConcurrentFiles else { return }
        guard let next = tasks.first(where: {
            $0.status == .active && !runningIds.contains($0.id) && $0.saveURL != nil
        }) else { return }
        launchRunner(for: next)
    }

    private func launchRunner(for task: DownloadTask) {
        guard runningIds.insert(task.id).inserted else { return }
        let snapshot = task
        let box = DownloadEventBox()
        let stream = AsyncStream<DownloadRunnerEvent> { cont in
            box.continuation = cont
        }
        let consumer = Task { @MainActor [weak self] in
            for await event in stream {
                guard let self else { break }
                self.applyEvent(event, taskId: snapshot.id)
            }
        }
        consumers[snapshot.id] = consumer
        let runner = DownloadRunner(session: session, linkFetcher: linkFetcher,
                                    tokenReader: tokenReader)
        let runnerTask = Task.detached(priority: .userInitiated) {
            await runner.run(snapshot: snapshot, events: box)
            box.finish()
        }
        runners[snapshot.id] = runnerTask
    }

    private func applyEvent(_ event: DownloadRunnerEvent, taskId: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == taskId }) else { return }
        switch event {
        case .progress(let done, let speed, let eta, let retries, let completed):
            // 迟到事件（暂停/取消后才到的进度）不回写，状态以用户操作为准。
            guard tasks[i].status == .active else { return }
            tasks[i].doneBytes = done
            tasks[i].speedBytesPerSec = speed
            tasks[i].etaSeconds = eta
            tasks[i].retryCount = retries
            tasks[i].completedChunks = Set(completed)
        case .finished(let outcome):
            finishDownload(id: taskId, outcome: outcome)
        }
    }

    private func finishDownload(id: UUID, outcome: DownloadOutcome) {
        runners[id] = nil
        consumers[id] = nil
        runningIds.remove(id)
        guard let i = tasks.firstIndex(where: { $0.id == id }) else {
            startNextQueued()
            return
        }
        switch outcome {
        case .done(let total):
            tasks[i].status = .done
            tasks[i].doneBytes = total
            tasks[i].speedBytesPerSec = 0
            tasks[i].etaSeconds = nil
            tasks[i].errorMessage = nil
            if let url = tasks[i].saveURL {
                DownloadStateFile.delete(for: url)
            }
        case .failed(let message, let retries):
            // 用户已暂停/取消时不覆盖用户操作，只记重试数。
            if tasks[i].status == .active {
                tasks[i].status = .failed
                tasks[i].errorMessage = message
            }
            tasks[i].retryCount = retries
            tasks[i].speedBytesPerSec = 0
            tasks[i].etaSeconds = nil
        case .cancelled:
            tasks[i].speedBytesPerSec = 0
            tasks[i].etaSeconds = nil
            if tasks[i].status == .cancelled, let url = tasks[i].saveURL {
                // runner 已退出、FileHandle 已关，此时删文件无竞争。
                try? FileManager.default.removeItem(at: url)
                DownloadStateFile.delete(for: url)
                tasks[i].doneBytes = 0
                tasks[i].completedChunks = []
            }
            // paused：保留部分文件与状态文件，等 resume/retry。
        }
        startNextQueued()
    }
}
