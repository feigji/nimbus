import Foundation
import Network
import AppKit
import Combine

// ---------------------------------------------------------------------------
// 流媒体播放（v0.5.25）：本地中转 + IINA 播放
//
// v0.5.25 真机问题（2026-12-06）：0.5.24 打开、小拖好了，远跳只有
// 3–4MB/s（CloudDrive 同文件走 IINA 约 20MB/s）。每次请求服务器都
// 要准备几秒才开始流，下载 16 路 × 8MB 能到 30–40MB/s，播放 16 路
// × 1MB 只能到 3–4MB/s。改法：播放分块 1MB → 8MB，跟下载一样大；
// 预取窗口仍约 64MB（8 块）、往回保留仍 16MB（2 块）。取法不动——
// 一块一次请求、流式边到边写、256KB 一片提前给 IINA。代价：拖进度
// 后新位置那块从块开头取起，块前不需要的数据先流过，首帧可能慢一点。
//
// v0.5.24 真机问题（2026-12-06）：播放只有几百 KB/s，IINA 显示
// 缓冲 4% / 161KB/s。根因是取数还是 v0.5.2 的老办法——1MB 拆 4 个
// 256KB 子块逐个 data(for:) 拉，每子块都是一次新请求，服务器每次
// 都要准备；16 路下每子块平均 25 秒。跟下载 v0.5.18 同款改法：一块
// 一次 URLSession.bytes(for:) 请求、流式边到边写（256KB 一攒），
// 15 秒无数据看门狗断流换链；块大小、并发、预取、切片提早给 IINA
// 都不动。
//
// v0.5.2 真机问题（2026-11-30）与改法：
// 1. 单视频：一次只播一个，开新视频自动关旧的（取代最多 2 个）。
// 2. 关视频（IINA 没关）30 多秒才消失：serve 等整块的 waitForRange 最长
//    60 秒才退出，连接断了也发现不了。改成 0.2 秒轮询等数据 + 查连接
//    状态，断开 200ms 内发现；宽限由 8 秒改成 5 秒。
// 3. 播着卡、取数一卡一卡：旧版一整块 data(for:) 等整块到手才写进度，
//    300 秒超时能把 worker 钉死几分钟（6GB 视频播两分钟就卡，缓存才
//    几百 MB）。改成分块内再切 256KB 子块逐个拉，每子块 15 秒无响应即
//    超时换链重试，边到边写盘、边到边给 IINA（256KB 切片），进度按
//    64KB 级别推进；被领走很久没进展的块可被别的 worker 抢走。
// 4. 传输页播视频没速度：会话记取数速度，1 秒刷新显示；不加进度条
//    （滑动窗口播放，线性进度条没意义）。
//
// 总体做法：不直接把百度直链丢给 IINA（单路、没缓存、过期就断），
// Nimbus 里起一个只给本机用的小服务（127.0.0.1 随机端口），IINA 连它，
// Nimbus 在后面负责取数据：多路并行取数 + 磁盘缓存 + 按播放位置预取 +
// 直链过期自动换链。
//
// v0.5.0 真机问题（2026-11-30）与 v0.5.1 改法：
// 1. 拖进度慢（10 秒到几十秒，小拖也慢）：旧版 4MB 一块，等整块下完才
//    给 IINA，且 worker 还在取旧播放点的预取。改成 1MB 分块 + 拖动时
//    立即优先取新播放点那块，有 256KB-1MB 就先给 IINA；小范围探头
//    （文件头/片尾 moov）不再把预取窗口带跑。
// 2. 开头 10 秒、播着转圈：旧版取数固定 4 路（实测下载 8/12 路明显更
//    快），预取只有 32MB。改成取数并发跟随下载设置，开头并行取头、
//    尾、第一块，预取窗口加大到约 64MB。
// 3. 关了 IINA 窗口还在缓存、占着 2 路名额：旧版只靠手动点“停止”。
//    改成数本地服务的活跃连接：IINA 关窗断开后 8 秒没人连就自动停播
//    并释放名额；IINA 整个退出时也全停。
// 4. 缓存超上限（设置显示 6.70GB，上限 2GB）：旧版是整文件 .bin，
//    写到片尾那块时稀疏文件逻辑大小直接跳到整片大小，按文件大小
//    算上限永远算不准。改成分块文件（每块一个文件），上限按实际已
//    下载字节算；单个文件用滑动窗口，只留播放点附近，远的块先删。
// 5. 红字提示：文件页不再用红色大字报“正在准备播放”和“播满 2 个”；
//    播满时 IINA 按钮变灰加悬停提示，不加按钮转圈（点后已有加载弹窗）。
//
// 模块：
// - StreamCache：磁盘缓存（StreamCache/<fsId>/000123.chunk + <fsId>.json
//   元数据），上限按实际下载字节算；旧版 <fsId>.bin 单文件缓存首次遇到
//   即删（只是缓存，可安全丢弃）。
// - StreamSession（actor）：一次播放的所有状态——分块队列、取数 worker
//   （并发跟随下载设置）、播放点优先 + 向后预取、直链过期重取、缓存读写。
// - StreamServer：NWListener 只绑 127.0.0.1；实现 HTTP GET/HEAD +
//   Range（206/200/416），按 256KB 切片边等边发；数活跃连接供自动停播用。
// - StreamPlaybackManager（@MainActor）：AppState 持有，全 App 唯一；
//   管服务起停、会话列表（传输页“正在播放”用）、打开 IINA、自动停播。
//
// 约束：纯 Swift + 系统框架，不引第三方；macOS 13 可用 API；
// 数据只写 ~/Library/Application Support/Nimbus/StreamCache/；
// token 只拼串、不进日志；服务随 Nimbus 退出而停。
// ---------------------------------------------------------------------------

// MARK: - 磁盘缓存（分块文件：每块一个文件，没有整文件预分配）

enum StreamCache {
    /// 播放分块大小：8MB——跟下载分块一样大，每次请求服务器准备的
    /// 几秒成本摊到 8MB 上，远跳后的取数速度才上得去（v0.5.25；1MB 时
    /// 只有 3–4MB/s）。256KB 切片照样提前给 IINA，首帧不吃亏。
    static let chunkSize = 8 * 1024 * 1024
    /// 默认缓存上限 2GB（设置里可改 1/2/4GB）。
    static let maxBytesDefault: UInt64 = 2 * 1024 * 1024 * 1024

    static func dir() -> URL { LocalStore.streamCacheDir() }

    /// 某文件的分块目录：StreamCache/<fsId>/。
    static func chunkDir(fsId: Int64) -> URL {
        dir().appendingPathComponent("\(fsId)", isDirectory: true)
    }

    static func chunkFileURL(fsId: Int64, index: Int) -> URL {
        chunkDir(fsId: fsId)
            .appendingPathComponent(String(format: "%06d.chunk", index))
    }

    /// 元数据：StreamCache/<fsId>.json（只记 fsId/总大小/分块大小；
    /// 哪些块已下好以 chunk 文件存在为准，不另存索引）。
    static func metaFileURL(fsId: Int64) -> URL {
        dir().appendingPathComponent("\(fsId).json")
    }

    /// v0.5.0 旧版单文件缓存：StreamCache/<fsId>.bin（稀疏文件，逻辑大小
    /// 会跳到整片大小，上限算不准；v0.5.1 不再用，首次遇到即删）。
    static func legacyBinURL(fsId: Int64) -> URL {
        dir().appendingPathComponent("\(fsId).bin")
    }

    struct MetaFile: Codable {
        var fsId: Int64
        var totalBytes: UInt64
        var chunkSize: Int
    }

    /// 读元数据：fsId / 大小 / 分块对不上就视为无缓存（从头取）。
    static func loadMeta(fsId: Int64, totalBytes: UInt64) -> MetaFile? {
        guard let data = try? Data(contentsOf: metaFileURL(fsId: fsId)),
              let meta = try? JSONDecoder().decode(MetaFile.self, from: data),
              meta.fsId == fsId, meta.totalBytes == totalBytes,
              meta.chunkSize == chunkSize else { return nil }
        return meta
    }

    static func saveMeta(fsId: Int64, totalBytes: UInt64) {
        try? FileManager.default.createDirectory(
            at: dir(), withIntermediateDirectories: true)
        let meta = MetaFile(fsId: fsId, totalBytes: totalBytes, chunkSize: chunkSize)
        guard let data = try? JSONEncoder().encode(meta) else { return }
        try? data.write(to: metaFileURL(fsId: fsId), options: [.atomic])
    }

    /// 已下载的块索引：扫分块目录，chunk 文件存在即完成。
    static func completedChunks(fsId: Int64, count: Int) -> Set<Int> {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: chunkDir(fsId: fsId), includingPropertiesForKeys: nil) else { return [] }
        var out: Set<Int> = []
        for e in entries where e.pathExtension == "chunk" {
            let stem = e.deletingPathExtension().lastPathComponent
            if let idx = Int(stem), idx >= 0, idx < count { out.insert(idx) }
        }
        return out
    }

    /// 某文件实际已下载字节（chunk 文件大小合计；最后块按实际大小）。
    /// 不再按 .bin 逻辑大小算——稀疏文件写到片尾那块时逻辑大小会跳到整片。
    static func downloadedBytes(fsId: Int64) -> UInt64 {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: chunkDir(fsId: fsId), includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: UInt64 = 0
        for e in entries where e.pathExtension == "chunk" {
            if let size = (try? e.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
               size >= 0 { total += UInt64(size) }
        }
        return total
    }

    static func writeChunk(fsId: Int64, index: Int, data: Data) {
        let d = chunkDir(fsId: fsId)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try? data.write(to: chunkFileURL(fsId: fsId, index: index), options: [.atomic])
    }

    static func readChunk(fsId: Int64, index: Int) -> Data? {
        try? Data(contentsOf: chunkFileURL(fsId: fsId, index: index))
    }

    static func deleteChunk(fsId: Int64, index: Int) {
        try? FileManager.default.removeItem(at: chunkFileURL(fsId: fsId, index: index))
    }

    static func delete(fsId: Int64) {
        let fm = FileManager.default
        try? fm.removeItem(at: chunkDir(fsId: fsId))
        try? fm.removeItem(at: metaFileURL(fsId: fsId))
        try? fm.removeItem(at: legacyBinURL(fsId: fsId))
    }

    /// 删全部缓存（except 里的 fsId 正在播，不删）。
    static func clearAll(except: Set<Int64> = []) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir(), includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for e in entries {
            let isDir = (try? e.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            if isDir {
                let id = Int64(e.lastPathComponent) ?? 0
                if except.contains(id) { continue }
                try? fm.removeItem(at: e)
            } else if e.pathExtension == "json" || e.pathExtension == "bin" {
                let id = Int64(e.deletingPathExtension().lastPathComponent) ?? 0
                if except.contains(id) { continue }
                try? fm.removeItem(at: e)
            }
        }
    }

    /// 缓存总大小（分块文件合计 = 实际已下载字节；设置页“播放缓存”显示用）。
    static func totalSize() -> UInt64 {
        LocalStore.streamCacheSize()
    }

    /// 各缓存文件的实际下载字节 + 修改时间（上限清理用）。
    static func inventory() -> [(fsId: Int64, bytes: UInt64, mtime: Date)] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir(), includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]) else { return [] }
        var out: [(Int64, UInt64, Date)] = []
        var seen = Set<Int64>()
        for e in entries {
            let values = try? e.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
            let mtime = values?.contentModificationDate ?? .distantPast
            if values?.isDirectory == true {
                let id = Int64(e.lastPathComponent) ?? 0
                guard id != 0, !seen.contains(id) else { continue }
                seen.insert(id)
                out.append((id, downloadedBytes(fsId: id), mtime))
            } else if e.pathExtension == "bin" {
                // 旧版单文件缓存：没有分块记录，保守按逻辑大小算，
                // 反正它是最旧的，超上限时最先被删。
                let id = Int64(e.deletingPathExtension().lastPathComponent) ?? 0
                guard id != 0, !seen.contains(id) else { continue }
                seen.insert(id)
                let size = (try? e.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                out.append((id, UInt64(max(size, 0)), mtime))
            }
        }
        return out
    }

    /// 兜底清理：实际下载字节合计超过上限时，按修改时间从旧到新删，
    /// 直到不超；except 里的 fsId（正在播）永远不删。
    /// 启动、开播、每次写块后都调，目录一般只有几个文件，开销可忽略。
    static func enforceCap(limit: UInt64, except: Set<Int64> = []) {
        var items = inventory()
        var total = items.reduce(0) { $0 + $1.bytes }
        guard total > limit else { return }
        items.sort { $0.mtime < $1.mtime }
        for item in items {
            if total <= limit { break }
            if except.contains(item.fsId) { continue }
            delete(fsId: item.fsId)
            total = total > item.bytes ? total - item.bytes : 0
        }
    }

    /// 删旧版 v0.5.0 单文件缓存（没有对应分块目录的 .bin）：只是缓存，
    /// 可安全丢弃；启动时调一次，之后不再有旧格式文件。
    static func deleteLegacyCaches() {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir(), includingPropertiesForKeys: nil) else { return }
        for e in entries where e.pathExtension == "bin" {
            let id = Int64(e.deletingPathExtension().lastPathComponent) ?? 0
            if !fm.fileExists(atPath: chunkDir(fsId: id).path) {
                try? fm.removeItem(at: e)
                try? fm.removeItem(at: metaFileURL(fsId: id))
            }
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
    /// 取数并发：跟随下载设置（AppState.downloadParallelism），不再固定 4；
    /// 实测下载 8/12 路比 4 路快得多，流媒体固定 4 路是偏低了。
    let parallelism: Int

    private var dlink: String
    private var completed: Set<Int>
    private var claimed: Set<Int> = []
    /// 领走时间（抢活儿用）：一块被领走超过 20 秒还没完成，别的 worker
    /// 或拖动时的 ensureChunk 可以抢过来重取，不用等原 worker 的 300 秒。
    private var claimedAt: [Int: Date] = [:]
    /// 未完成块的已到字节（分块内子块边到边写盘）：serve 按 256KB 切片等
    /// 数据时，只要覆盖到该片就给 IINA，不用等整块。
    private var partialBytes: [Int: Int] = [:]
    /// 取数速度统计（传输页速度显示用）：累计已取字节 + 3 秒滑动窗口样本。
    private var fetchedTotal: UInt64 = 0
    private var speedSamples: [(Date, UInt64)] = []
    private let sessionStart = Date()
    private var playhead: UInt64 = 0
    private(set) var failed = false
    private(set) var failureMessage: String?
    private var stopped = false
    private var consecutiveFailures = 0
    private var workers: [Task<Void, Never>] = []
    private let session: URLSession
    private let linkFetcher: @Sendable (Int64) async throws -> String
    private let tokenReader: @Sendable () -> String?

    /// 播放点向后预取窗口：8 块 × 8MB ≈ 64MB（1MB 分块时是 64 块）。
    static let prefetchChunks = 8
    /// 播放点往回保留的块数：回拖一点点时直接命中缓存，不用重下；
    /// 2 块 × 8MB = 16MB，跟 1MB 分块时往回留 16 块一样多。
    static let keepBehindChunks = 2
    /// 连续取数失败这么多次才判会话失败（中间成功一次即清零，瞬断能恢复）。
    static let maxConsecutiveFailures = 5
    /// 等一块缓存的最长等待（IINA 播到没下好的位置时等一会儿再断）。
    static let waitTimeout: TimeInterval = streamWaitTimeout

    init(fsId: Int64, name: String, totalBytes: UInt64, dlink: String,
         capBytes: UInt64, parallelism: Int, session: URLSession,
         linkFetcher: @Sendable @escaping (Int64) async throws -> String,
         tokenReader: @Sendable @escaping () -> String?) {
        self.fsId = fsId
        self.name = name
        self.totalBytes = totalBytes
        self.chunkSize = StreamCache.chunkSize
        self.parallelism = max(1, parallelism)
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
        // 元数据对不上（旧版 1MB 分块 / 换过文件）即旧缓存作废：分块文件
        // 只是缓存，直接删了重下；不删的话新 8MB 块会和旧数据混在一起。
        if StreamCache.loadMeta(fsId: fsId, totalBytes: totalBytes) == nil {
            StreamCache.delete(fsId: fsId)
        }
        let fm = FileManager.default
        try? fm.createDirectory(at: StreamCache.chunkDir(fsId: fsId), withIntermediateDirectories: true)
        StreamCache.saveMeta(fsId: fsId, totalBytes: totalBytes)
        self.completed = StreamCache.completedChunks(fsId: fsId, count: computedRanges.count)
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
        for _ in 0..<parallelism {
            workers.append(Task { await self.runWorker() })
        }
        // 开头 + 片尾 moov 并行先取：IINA 打开时先探头尾，头尾到手第一帧才快；
        // 片尾那块只 8MB，不会像旧版那样把缓存文件逻辑大小撑到整片。
        Task { await self.fetchPriority(0) }
        if ranges.count > 1 { Task { await self.fetchPriority(ranges.count - 1) } }
    }

    func stop() {
        stopped = true
        workers.forEach { $0.cancel() }
        workers = []
        persistState()
    }

    func updatePlayhead(_ offset: UInt64) {
        if offset < totalBytes { playhead = offset }
    }

    func cachedBytes() -> UInt64 {
        completed.reduce(0) { $0 + UInt64(ranges[$1].upperBound - ranges[$1].lowerBound) }
    }

    /// 立即优先取某块（拖进度 / 首帧走这里，不等 worker 队列）：
    /// 已完成或已有 worker 在取时直接返回；否则自己取。
    /// serve() 在等数据前先调它，拖动的新位置不用排队等旧预取。
    func ensureChunk(_ idx: Int) async {
        guard !stopped, !failed, idx >= 0, idx < ranges.count else { return }
        guard !completed.contains(idx) else { return }
        if claimed.contains(idx) {
            // 被领走但 10 秒没进展（worker 被慢子块钉住）：抢过来自己取。
            if let at = claimedAt[idx], Date().timeIntervalSince(at) < 10 { return }
            claimed.remove(idx)
        }
        claimed.insert(idx)
        claimedAt[idx] = Date()
        await fetchChunk(idx)
    }

    /// 当前取数速度（字节/秒，3 秒滑动窗口；窗口不足按自开始平均）。
    func currentSpeed() -> Double {
        let now = Date()
        speedSamples.removeAll { now.timeIntervalSince($0.0) > 3 }
        guard let first = speedSamples.first, let last = speedSamples.last else { return 0 }
        let span = last.0.timeIntervalSince(first.0)
        if span >= 0.5 {
            return Double(last.1 - first.1) / span
        }
        let elapsed = max(now.timeIntervalSince(sessionStart), 0.1)
        return Double(fetchedTotal) / elapsed
    }

    /// 指定区间是否已覆盖（含未完成块的已到字节）：serve 轮询等数据用，
    /// 不用等整块，256KB 片到了就给。
    func isCovered(_ range: Range<UInt64>) -> Bool {
        guard !range.isEmpty, !ranges.isEmpty else { return totalBytes == 0 || range.isEmpty }
        let first = Int(range.lowerBound / UInt64(chunkSize))
        let last = Int((range.upperBound - 1) / UInt64(chunkSize))
        guard first >= 0, last < ranges.count, first <= last else { return false }
        for idx in first...last {
            if completed.contains(idx) { continue }
            let chunkStart = UInt64(idx * chunkSize)
            let needStart = max(range.lowerBound, chunkStart)
            let needEnd = min(range.upperBound, ranges[idx].upperBound)
            let need = Int(needEnd - needStart)
            if (partialBytes[idx] ?? 0) < need { return false }
        }
        return true
    }

    private func fetchPriority(_ idx: Int) async {
        await ensureChunk(idx)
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

    /// 从缓存读一片（调用方保证已 waitForRange 通过）：
    /// 256KB 切片最多跨两块，从对应的 chunk 文件里拼出来。
    func readSlice(offset: UInt64, length: Int) -> Data? {
        guard length > 0, offset < totalBytes else { return nil }
        var out = Data()
        out.reserveCapacity(length)
        var remaining = length
        var pos = offset
        while remaining > 0 && pos < totalBytes {
            let idx = Int(pos / UInt64(chunkSize))
            guard completed.contains(idx) || (partialBytes[idx] ?? 0) > 0,
                  let chunk = StreamCache.readChunk(fsId: fsId, index: idx) else { return nil }
            let chunkStart = UInt64(idx * chunkSize)
            let inChunk = Int(pos - chunkStart)
            guard inChunk < chunk.count else { return nil }
            let take = min(remaining, chunk.count - inChunk)
            out.append(chunk[inChunk..<(inChunk + take)])
            pos += UInt64(take)
            remaining -= take
        }
        return out.count == length ? out : nil
    }

    // -- 内部：取数 worker --

    /// 领下一块：播放点起、预取窗口内、未完成未被领走的最小块；
    /// 窗口内没活就返回 nil（worker 睡一会儿再看），不取播放点后面的旧块。
    private func claimNext() -> Int? {
        guard !stopped, !failed, !ranges.isEmpty else { return nil }
        let playheadChunk = Int(playhead / UInt64(chunkSize))
        let end = min(playheadChunk + Self.prefetchChunks, ranges.count)
        for idx in playheadChunk..<end {
            if completed.contains(idx) { continue }
            if !claimed.contains(idx) {
                claimed.insert(idx)
                claimedAt[idx] = Date()
                return idx
            }
            // 被领走超过 20 秒还没完成：原 worker 大概率被慢子块钉住，
            // 抢过来重取（原 worker 的 fetchChunk 退出时 defer 会放标记，
            // 但它若已在取子块，重取的那份写盘是幂等的，不会写坏）。
            if let at = claimedAt[idx], Date().timeIntervalSince(at) > 20 {
                claimedAt[idx] = Date()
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
        // 调用方（claimNext / ensureChunk）已把 idx 记进 claimed；
        // 这里 defer 保证任何出口都释放领走标记，不再每个分支手写。
        defer { claimed.remove(idx); claimedAt[idx] = nil }
        let range = ranges[idx]
        let expected = Int(range.upperBound - range.lowerBound)
        // v0.5.24：跟下载（v0.5.18）同款——一块一次请求、流式边到边写。
        // 旧版 1MB 拆 4 个 256KB 子块逐个 data(for:) 拉：每子块都是一次
        // 新请求，服务器每次都要准备，实测 16 路下每子块平均 25 秒、
        // 播放只有 161KB/s。改成一次 URLSession.bytes(for:) 要整块，
        // 字节流进来攒满 256KB 就写盘（serve 的 256KB 切片照样提前给
        // IINA，首帧/拖动不变）；15 秒无数据看门狗断流换链重试。
        var lastError: Error?
        var gotChunk = false
        for attempt in 0..<3 {
            if Task.isCancelled { return }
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
                // 请求超时 60 秒是第二道防线（下载同款）；15 秒无数据
                // 由下面的看门狗断流，不让一个慢块钉死 worker。
                req.timeoutInterval = 60
                let (bytes, resp) = try await session.bytes(for: req)
                guard let http = resp as? HTTPURLResponse else {
                    throw Fail("播放取数无响应")
                }
                guard http.statusCode == 206
                    || (http.statusCode == 200 && ranges.count == 1)
                else {
                    throw Fail("取数失败（HTTP \(http.statusCode)）")
                }
                // -- 一个请求内流式取数：字节边到边写，256KB 一攒 --
                let heartbeat = StreamIdleHeartbeat()
                let written = try await withThrowingTaskGroup(of: UInt64.self) { group in
                    group.addTask {
                        var buffer = [UInt8]()
                        buffer.reserveCapacity(256 * 1024)
                        var chunkOffset = 0
                        var chunkWritten: UInt64 = 0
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
                                await self.flushStreamed(index: idx, chunkOffset: chunkOffset, data: data)
                                chunkOffset += data.count
                                chunkWritten += UInt64(data.count)
                                buffer.removeAll(keepingCapacity: true)
                                heartbeat.mark()
                            }
                        }
                        // 尾巴：不足 256KB 的剩余字节也写盘。
                        if !buffer.isEmpty {
                            let data = Data(buffer)
                            await self.flushStreamed(index: idx, chunkOffset: chunkOffset, data: data)
                            chunkWritten += UInt64(data.count)
                        }
                        return chunkWritten
                    }
                    group.addTask { () -> UInt64 in
                        // 看门狗：15 秒无数据（无 64KB 心跳、无写盘）即判停滞，
                        // 抛错后外层换链重试；流完成时随组退出。
                        while true {
                            try await Task.sleep(for: .seconds(3))
                            try Task.checkCancellation()
                            if Date().timeIntervalSince(heartbeat.last) > 15 {
                                throw Fail("播放取数 15 秒无数据，换链重试")
                            }
                        }
                    }
                    let first = try await group.next()
                    group.cancelAll()
                    return first ?? 0
                }
                // 长度校验：整块必须收满，否则当失败换链重试。
                guard written == UInt64(expected) else {
                    throw Fail("取数长度不符（收到 \(written) 字节，期望 \(expected) 字节）")
                }
                gotChunk = true
                break
            } catch is CancellationError {
                return
            } catch {
                lastError = error
                if Task.isCancelled { return }
                continue
            }
        }
        guard gotChunk else {
            consecutiveFailures += 1
            if consecutiveFailures >= Self.maxConsecutiveFailures {
                failed = true
                failureMessage = errString(lastError ?? Fail("取数失败"))
            }
            return
        }
        // 落盘校验：读回整块长度不对（写盘失败）时绝不能记完成，
        // 否则 serve 读到空块会直接断流；按取数失败走重试/失败计数。
        guard let fullChunk = readPartialChunk(index: idx, expected: expected) else {
            consecutiveFailures += 1
            if consecutiveFailures >= Self.maxConsecutiveFailures {
                failed = true
                failureMessage = "缓存写入失败"
            }
            return
        }
        _ = fullChunk
        completed.insert(idx)
        partialBytes[idx] = nil
        persistState()
        evictFarChunksIfNeeded()
        // 跨文件上限不用每块都扫全盘（块文件多了是 O(n²)）：
        // 每 8 块查一次（约 64MB），超的那 64MB 以内下次查到就清；启动、
        // 开播、手动清理时 enforceCap 本来就会再兜底。
        if completed.count % 8 == 0 {
            StreamCache.enforceCap(limit: capBytes, except: [fsId])
        }
    }

    /// 流式写盘回调：读数任务每攒满 256KB 调一次（actor 隔离）——写盘
    /// 到块内对应偏移 + 记取数总量/速度样本；serve 按 256KB 切片提前
    /// 给 IINA。重试重取同一块时同偏移覆盖写，幂等，不会写坏。
    private func flushStreamed(index: Int, chunkOffset: Int, data: Data) {
        writePartialChunk(index: index, offset: chunkOffset, data: data)
        fetchedTotal += UInt64(data.count)
        speedSamples.append((Date(), fetchedTotal))
        consecutiveFailures = 0
    }

    /// 把子块写到 chunk 文件的对应偏移（FileHandle seek + write，不预分配）：
    /// 文件不存在时先建空文件；写完记 partialBytes，供 isCovered 判断。
    private func writePartialChunk(index: Int, offset: Int, data: Data) {
        let url = StreamCache.chunkFileURL(fsId: fsId, index: index)
        let fm = FileManager.default
        try? fm.createDirectory(at: StreamCache.chunkDir(fsId: fsId), withIntermediateDirectories: true)
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        do {
            try handle.seek(toOffset: UInt64(offset))
            handle.write(data)
            partialBytes[index] = max(partialBytes[index] ?? 0, offset + data.count)
        } catch { return }
    }

    /// 读回刚写好的整块（完成时用 FileHandle 的内容重建一次，确保落盘
    /// 数据与期望长度一致；读不到时返回 nil，调用方用空 Data 兜底——
    /// completed 标记只认长度，serve 读不到会按缺块处理，不会假成功）。
    private func readPartialChunk(index: Int, expected: Int) -> Data? {
        guard let data = StreamCache.readChunk(fsId: fsId, index: index),
              data.count == expected else { return nil }
        return data
    }

    /// 滑动窗口上限：单个文件已下载字节超上限时，删离播放点最远的块，
    /// 只留播放点附近（往回 16 块 + 往前预取窗口）；当前窗口永远不删。
    /// 分块文件的好处：删块就是删一个小文件，不用重建整文件。
    private func evictFarChunksIfNeeded() {
        let budget = Int(capBytes / UInt64(chunkSize))
        guard budget > 0, completed.count > budget else { return }
        let pc = Int(playhead / UInt64(chunkSize))
        let keepLo = max(0, pc - Self.keepBehindChunks)
        let keepHi = min(ranges.count, pc + Self.prefetchChunks)
        var remaining = completed.count - budget
        // 先删窗口外的（离播放点最远的先删）。
        let outside = completed.filter { $0 < keepLo || $0 >= keepHi }
            .sorted { abs($0 - pc) > abs($1 - pc) }
        for idx in outside where remaining > 0 {
            completed.remove(idx)
            partialBytes[idx] = nil
            StreamCache.deleteChunk(fsId: fsId, index: idx)
            remaining -= 1
        }
        // 窗口本身还超预算时（上限设得很小），再删窗口内最远的。
        if remaining > 0 {
            let inside = completed.filter { $0 >= keepLo && $0 < keepHi }
                .sorted { abs($0 - pc) > abs($1 - pc) }
            for idx in inside where remaining > 0 {
                completed.remove(idx)
                partialBytes[idx] = nil
                StreamCache.deleteChunk(fsId: fsId, index: idx)
                remaining -= 1
            }
        }
        persistState()
    }

    private func persistState() {
        StreamCache.saveMeta(fsId: fsId, totalBytes: totalBytes)
    }

    /// 只拼串，不打印：token 不进日志（与下载引擎同款）。
    private func authenticatedURL(_ rawDlink: String) -> String {
        guard let token = tokenReader(), !token.isEmpty else { return rawDlink }
        let sep = rawDlink.contains("?") ? "&" : "?"
        return rawDlink + sep + "access_token=" + urlEncode(token)
    }
}

/// 15 秒无数据看门狗用的心跳：读数任务每收到 64KB 或每写盘一次就
/// 打点；看门狗每 3 秒查一次，超过 15 秒没打点即判停滞。TransferEngine
/// 里同款是 private，流媒体这边自带一个，避免跨文件依赖。
private final class StreamIdleHeartbeat: @unchecked Sendable {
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
/// Range（206/200/416）；按 256KB 切片边等边发，内存只留几 MB 缓冲。
/// 连接回调都在内部串行队列上跑；取数/读缓存走 StreamSession actor。
/// 另数活跃连接：关 IINA 窗口后连接断开，管理器据此自动停播。
final class StreamServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "nimbus.streamserver")
    private var listener: NWListener?
    private var sessions: [String: StreamSession] = [:]
    private(set) var port: UInt16 = 0
    private var running = false

    /// 每个会话 token 当前正在传数据的 GET 连接数（HEAD 不算）。
    private let clientLock = NSLock()
    private var activeClients: [String: Int] = [:]

    /// 某会话当前活跃连接数（管理器每秒轮询，供自动停播判断）。
    func clientCount(token: String) -> Int {
        clientLock.lock()
        defer { clientLock.unlock() }
        return activeClients[token] ?? 0
    }

    private func noteClientConnected(token: String) {
        clientLock.lock()
        activeClients[token, default: 0] += 1
        clientLock.unlock()
    }

    private func noteClientDisconnected(token: String) {
        clientLock.lock()
        if let n = activeClients[token] {
            if n <= 1 { activeClients[token] = nil } else { activeClients[token] = n - 1 }
        }
        clientLock.unlock()
    }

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
        serve(conn, session: session, token: token, method: method, headers: headers)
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
                       token: String, method: String, headers: [String: String]) {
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
            // 后缀请求（bytes=-N）一定是探片尾 moov；小范围请求一般是
            // 探文件头——两者都不移动播放点，否则预取窗口会被探头带跑，
            // 真正要播的位置反而排队等。
            let isSuffix = (headers["range"] ?? "").hasPrefix("bytes=-")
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
            let length = end - start + 1
            let isProbe = isSuffix || length < 1_048_576
            // 只有真正的播放请求才移动播放点（拖进度即更新，取数优先跟上新位置）。
            if !isProbe {
                await session.updatePlayhead(start)
            }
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
            // 拖进度 / 首帧不等 worker 队列：先把请求的第一块优先取下来，
            // 再进循环等后面的片；已完成或已有 worker 在取时直接返回。
            await session.ensureChunk(Int(start / UInt64(StreamCache.chunkSize)))
            // 记活跃连接：defer 保证任何出口都减回来；连接断了计数归零，
            // 管理器每秒轮询到就开始算 5 秒宽限，超时自动停播。
            noteClientConnected(token: token)
            defer { noteClientDisconnected(token: token) }
            // 按 256KB 切片边等边发：等一片、发一片，内存只留一片。
            // 等数据时 0.2 秒轮询一次并查连接状态：IINA 关视频断开连接
            // 后 200ms 内就能发现并退出，不用等整块的 60 秒超时——
            // 这就是 v0.5.1 关视频后 30 多秒才消失的根因。
            var offset = start
            while offset <= end {
                if Task.isCancelled { conn.cancel(); return }
                if case .cancelled = conn.state { conn.cancel(); return }
                if case .failed = conn.state { conn.cancel(); return }
                let sliceLen = Int(min(262_144, end - offset + 1))
                let sliceRange = offset..<(offset + UInt64(sliceLen))
                var waited: TimeInterval = 0
                var covered = await session.isCovered(sliceRange)
                while !covered {
                    if Task.isCancelled { conn.cancel(); return }
                    if case .cancelled = conn.state { conn.cancel(); return }
                    if case .failed = conn.state { conn.cancel(); return }
                    if await session.failed { conn.cancel(); return }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    waited += 0.2
                    if waited > StreamSession.waitTimeout { conn.cancel(); return }
                    covered = await session.isCovered(sliceRange)
                }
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
        var speedBytesPerSec: Double = 0
        var failed = false
        var errorMessage: String?
    }

    /// v0.5.2：一次只播一个（取代最多 2 个）：开新视频自动关旧的，
    /// 不再留两个名额互相抢带宽（实测两个一起播，第二个只有几百 KB/s）。
    static let maxConcurrentStreams = 1
    static let iinaBundleId = "com.colliderli.iina"
    /// IINA 关视频、连接断开后，没人连满这么久就自动停播（秒）。
    /// 5 秒（用户要求）：serve 已改成 0.2 秒轮询查断开，5 秒宽限足够
    /// 覆盖 IINA 拖进度重连；关视频后 5 秒内传输页消失。
    static let autoStopGraceSeconds: TimeInterval = 5

    @Published private(set) var playing: [PlayingInfo] = []

    /// 播放缓存上限（AppState 从设置同步过来；会话创建时快照进会话）。
    var cacheCapBytes: UInt64 = StreamCache.maxBytesDefault
    /// 流媒体取数并发（AppState 从下载设置同步过来；会话创建时快照进会话）。
    var streamParallelism: Int = 4

    private var sessions: [String: StreamSession] = [:]
    private var urls: [String: URL] = [:]
    private var server: StreamServer?
    private var progressTasks: [String: Task<Void, Never>] = [:]
    /// 至少连上过一次本地服务的会话（首帧慢时 IINA 可能几秒后才连，
    /// 没连上过之前不算“断开”，不启动自动停播倒计时）。
    private var seenClient: Set<String> = []
    /// 某会话最后一次“没人连”的开始时刻（自动停播 8 秒宽限用）。
    private var noClientSince: [String: Date] = [:]
    private let urlSession: URLSession

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 300
        cfg.timeoutIntervalForResource = 0
        self.urlSession = URLSession(configuration: cfg)
        // IINA 整个退出时全停（只关窗口走连接断开那条路，这里是另一条）：
        // 通知在主队列回调，里面只建一个 @MainActor Task，不直接碰 self。
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier == Self.iinaBundleId else { return }
            Task { @MainActor [weak self] in self?.stopAll() }
        }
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
        // 单视频：已有在播的另一个视频时，先停掉它再开新的；
        // 同一文件已在播时调用方走 reopen，不会走到这里。
        if let old = playing.first, old.fsId != fsId {
            stop(id: old.id)
        }
        let rawDlink = try await TransferEngine.defaultLinkFetcher(fsId: fsId)
        if server == nil { server = StreamServer() }
        let port = try await server!.start()
        guard port != 0 else { throw Fail("本地播放服务启动失败") }
        let session = StreamSession(
            fsId: fsId, name: entry.name, totalBytes: entry.size, dlink: rawDlink,
            capBytes: cacheCapBytes, parallelism: streamParallelism, session: urlSession,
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
        // 每秒刷新一次缓存进度与失败态（传输页“正在播放”用），
        // 顺带做自动停播判断：连上过、之后 8 秒一直没人连就停掉。
        progressTasks[token] = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let session = self.sessions[token] else { return }
                let cached = await session.cachedBytes()
                let failed = await session.failed
                let msg = await session.failureMessage
                let speed = await session.currentSpeed()
                if let i = self.playing.firstIndex(where: { $0.id == token }) {
                    self.playing[i].cachedBytes = cached
                    self.playing[i].speedBytesPerSec = speed
                    self.playing[i].failed = failed
                    self.playing[i].errorMessage = msg
                }
                let clients = self.server?.clientCount(token: token) ?? 0
                if clients > 0 {
                    self.seenClient.insert(token)
                    self.noClientSince[token] = nil
                } else if self.seenClient.contains(token) {
                    if let since = self.noClientSince[token] {
                        if Date().timeIntervalSince(since) > Self.autoStopGraceSeconds {
                            self.stop(id: token)
                            return
                        }
                    } else {
                        self.noClientSince[token] = Date()
                    }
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
        seenClient.remove(id)
        noClientSince[id] = nil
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
