import Foundation
import CryptoKit
import AppKit
import Combine

// ---------------------------------------------------------------------------
// 进程内官方方式上传引擎（与 TransferEngine 下载引擎镜像，互不干扰）
//
// 链路：precreate → superfile2（分片，multipart）→ create → （需要时）
//      filemanager move 归位 → list 校验。token 只从 LocalStore 读，
//      绝不写进代码、状态文件或日志。
//
// 路由策略——主流程 = 官方 API 全盘直传，兜底 = /apps/bdpan 中转 + move
// （见 UploadRunner.run）。设计前提（用户明确）：百度开放平台 API 可以
// 全盘上传，skill 的 API 只能上传 /apps 目录。所以：
//   1. 默认主流程：直接用官方 API（precreate → superfile2 → create）
//      上传到用户选的目标目录 destDir，全盘，不先走 /apps/bdpan 中转，
//      不先 move 归位。这是正常路径（precreate 的 path 就是
//      destDir/<文件名>，superfile2 / create 都用这条路径）。
//   2. 兜底回退：只有在直接上传返回无权访问类错误（precreate errno 非 0，
//      文案含 no access / 无权 / 31064）时，才自动回退到先传
//      /apps/bdpan/<文件名> 再用 xpan move 归位。回退是兜底，不是主流程。
//      回退时重新 precreate 拿新的 uploadid；分片 MD5 可复用已算好的
//      block_list，不用重算；已传的分片不能复用，因为 uploadid 变了，
//      从头传 staging；回退事实记在状态文件 route 字段里，任务仍在
//      进行中，errorMessage 不写成失败，UI 上不显示失败。
//   3. 回退路径走完 create 后，用已有 XpanClient.moveTo(stagingPath,
//      destDir) 归位；归位失败才标 failed，报错“上传成功但归位失败：
//      <原因>”，绝不假成功。
//   4. 其他非无权错误（网络、token、大小等）不回退，按分片重试 3 次后 failed。
//   5. UploadStateFile.route 记录当前走的是 direct 还是 staging，默认值
//      和首次启动都是 direct；断点续传 / retry 时按记录的 route 继续，
//      不每次 retry 都重新试 direct（避免重复浪费）。
//
// ⚠️ 未经真机验证（首次真机联调必确认）：
//   - 全盘直传是否通：按设计前提，百度开放平台 API 可以全盘上传，
//     direct 应为正常路径；首次联调确认直接上传到用户目标目录是否
//     成功、是否报无权访问（31064）。
//   - 回退是否通：若直传报无权，确认 /apps/bdpan 中转 + move 归位
//     这条兜底链路是否通；若 move 也无权，任务会以“上传成功但归位
//     失败”结束，文件留在 /apps/bdpan/ 里。
//   - precreate 返回的 block_list 语义：本文件按“仍需上传的分片序号”
//     理解（非空时优先用它算剩余分片）；若真机上它另有含义（如全部
//     分片），断点恢复会多传/少传，需以真机为准调整 attemptUpload。
//   - superfile2 的 30 秒超时在 URLSession 上是否对上传体生效、
//     filename=partseq 是否被服务端接受、成功体是否带 errno 字段，
//     均以真机为准。
//
// 其他约定（与任务书一致）：
// - 分块：默认 4MB（可配，UserDefaults key 见 UploadEngine）；MD5 用
//   CryptoKit Insecure.MD5，按 chunk 流式读文件算，不一次读入大文件。
// - 并发：默认单文件 4 并发分片，同时 2 个文件（maxConcurrentFiles）。
// - 失败：每分片最多 3 次尝试，失败原因要具体（含分片号与最后一次错误）。
// - 断点：~/Library/Application Support/Nimbus/Transfers/UploadStates/
//   下的 <SHA256(源绝对路径)前16位>.json，存已完成分片索引、totalBytes、
//   uploadId、route 等，绝不存 token；uploadId 一致才复用已完成分片，
//   否则以服务端剩余列表为准。不在源文件旁边写侧文件。
// - 完成：校验目标目录下文件存在且大小一致，不对即 failed，绝不假成功。
// - 失败态：保留 errorMessage 与状态文件，retry() 从已完成分片继续
//   （重新 precreate 拿 uploadId，服务端返回剩余分片时优先用服务端列表）。
// - 取消：只删本地状态文件，不删远端 staging 文件（见 finishUpload 注释）。
// - 0 字节文件：走 precreate + create（空 block_list），失败如实报错。
// - 暂停/取消靠 Task 取消；进度经 SpeedTracker 算速度/ETA，事件流回主线程。
// - 测试：init 可注入 URLSession / 各上传闭包，全程可用假数据，
//   不需要真实百度账号或 token。
// ---------------------------------------------------------------------------

// MARK: - 断点状态文件（统一数据目录 Transfers/UploadStates/ 下的哈希 JSON）

/// 只存恢复上传需要的字段：路径、大小、分片、uploadId、已完成分片、路由。
/// 绝不存 access_token。route 取值 "direct" / "staging"（见文件头）。
/// 文件名 = SHA256("upload:" + 源绝对路径) 前 16 位 hex + .json
/// （见 LocalStore.transferStateFileURL）。旧版在源文件旁边的
/// `<文件名>.nimbus-uploading` 只在 load() 恢复时读一次并导入新位置
/// 后删除，不全盘扫描。
struct UploadStateFile: Codable, Sendable {
    var version: Int = 1
    var localPath: String
    var stagingPath: String
    var destDir: String
    var totalBytes: UInt64
    var chunkSize: Int
    var uploadId: String?
    var completedChunks: [Int]
    var route: String = UploadStateFile.routeDirect

    static let routeDirect = "direct"
    static let routeStaging = "staging"

    static func stateFileURL(for localURL: URL) -> URL {
        LocalStore.transferStateFileURL(kind: .upload, key: "upload:\(localURL.path)")
    }

    /// 旧版侧文件路径（仅用于一次性导入与删除，不再新建）。
    static func legacyStateFileURL(for localURL: URL) -> URL {
        localURL.appendingPathExtension("nimbus-uploading")
    }

    static func load(for localURL: URL) -> UploadStateFile? {
        let url = stateFileURL(for: localURL)
        if let data = try? Data(contentsOf: url),
           let state = try? JSONDecoder().decode(UploadStateFile.self, from: data) {
            return state
        }
        // 旧版导入：对应任务恢复时按旧路径读一次，导入新位置后删旧文件。
        let legacy = legacyStateFileURL(for: localURL)
        guard let data = try? Data(contentsOf: legacy),
              let state = try? JSONDecoder().decode(UploadStateFile.self, from: data) else {
            return nil
        }
        save(state, for: url)
        try? FileManager.default.removeItem(at: legacy)
        return state
    }

    static func save(_ state: UploadStateFile, for stateURL: URL) {
        try? FileManager.default.createDirectory(
            at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: stateURL, options: [.atomic])
    }

    static func delete(for localURL: URL) {
        try? FileManager.default.removeItem(at: stateFileURL(for: localURL))
        try? FileManager.default.removeItem(at: legacyStateFileURL(for: localURL))
    }
}

// MARK: - 分片队列与本地文件读取（actor，多 worker 安全）

/// 动态分片队列 + 状态文件持久化（actor 保证多 worker 安全）。
/// worker 空闲即调 next() 领下一片，不均分；每完成一片就写一次状态文件。
/// 注意：uploadId 换了，已完成分片即失效——队列只在同一次 precreate 的
/// uploadId 下复用 completed，换 uploadId 时调用方重建队列。
actor UploadChunkQueue {
    let totalBytes: UInt64
    let chunkSize: Int
    let ranges: [Range<UInt64>]
    let uploadId: String
    let route: String
    let localPath: String
    let stagingPath: String
    let destDir: String
    let stateURL: URL
    private var nextIndex = 0
    private var claimed: Set<Int> = []
    private var completed: Set<Int>
    private var retries = 0
    private var doneBytes: UInt64

    init(totalBytes: UInt64, chunkSize: Int, ranges: [Range<UInt64>],
         completed: Set<Int>, uploadId: String, route: String,
         localPath: String, stagingPath: String, destDir: String, stateURL: URL) {
        self.totalBytes = totalBytes
        self.chunkSize = chunkSize
        self.ranges = ranges
        self.completed = completed
        self.uploadId = uploadId
        self.route = route
        self.localPath = localPath
        self.stagingPath = stagingPath
        self.destDir = destDir
        self.stateURL = stateURL
        self.doneBytes = completed.reduce(0) {
            $0 + UInt64(ranges[$1].upperBound - ranges[$1].lowerBound)
        }
    }

    /// 领下一片（跳过已完成与已被领走的）；无片可领返回 nil，worker 随即退出。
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

    /// 标记一片完成，写状态文件，返回（累计已传字节，全部已完成分片索引）。
    func complete(_ idx: Int) -> (doneBytes: UInt64, completed: [Int]) {
        completed.insert(idx)
        doneBytes += UInt64(ranges[idx].upperBound - ranges[idx].lowerBound)
        persist()
        return (doneBytes, completed.sorted())
    }

    func noteRetry() { retries += 1 }
    func retryCount() -> Int { retries }

    private func persist() {
        let state = UploadStateFile(
            version: 1, localPath: localPath, stagingPath: stagingPath, destDir: destDir,
            totalBytes: totalBytes, chunkSize: chunkSize, uploadId: uploadId,
            completedChunks: completed.sorted(), route: route)
        UploadStateFile.save(state, for: stateURL)
    }
}

/// 按 range 读本地文件的 actor：多 worker 并发调 readChunk，actor 串行化
/// FileHandle 的 seek + read（FileHandle 本身不是线程安全的，不能并发用）。
actor UploadChunkReader {
    private let url: URL
    private var handle: FileHandle?

    init(url: URL) { self.url = url }

    func open() throws {
        guard handle == nil else { return }
        guard let h = try? FileHandle(forReadingFrom: url) else {
            throw Fail("无法打开本地文件")
        }
        handle = h
    }

    func readChunk(range: Range<UInt64>) throws -> Data {
        guard let handle else { throw Fail("本地文件未打开") }
        try handle.seek(toOffset: range.lowerBound)
        let count = Int(range.upperBound - range.lowerBound)
        guard let data = try handle.read(upToCount: count) else {
            throw Fail("读取本地文件失败")
        }
        return data
    }

    func close() {
        try? handle?.close()
        handle = nil
    }
}

// MARK: - 上传执行器（与 @MainActor 的 UploadEngine 解耦，可独立测试）

/// 在后台 Task 里跑的实际上传逻辑；只通过事件盒向引擎汇报进度与结果，
/// 不直接碰任何 @MainActor 状态，因此 pause/cancel 只需取消其 Task。
/// 复用 TransferEngine.swift 的 DownloadTask / DownloadEventBox /
/// DownloadRunnerEvent / DownloadOutcome / SpeedTracker。
struct UploadRunner: @unchecked Sendable {
    let tokenReader: @Sendable () -> String?
    let precreate: @Sendable (String, UInt64, [String], Int) async throws -> PrecreateResult
    let locateUpload: @Sendable () async throws -> [String]
    let createFile: @Sendable (String, UInt64, [String], Int) async throws -> Void
    let uploader: @Sendable (String, String, Int, Data) async throws -> Void
    let moveTo: @Sendable (String, String) async throws -> Void
    let listDir: @Sendable (String) async throws -> [FileEntry]

    private static let maxChunkRetries = 3

    // MARK: MD5（CryptoKit Insecure.MD5；流式分段，不一次读入大文件）

    static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 按 chunkSize 流式读文件，返回每片 MD5（与 precreate 的 block_list 对应）。
    /// 同步读（调用方在 Task.detached 后台线程里跑，不阻塞主线程）；大文件
    /// 也只占一片内存。totalBytes==0 返回 []。
    static func chunkMD5s(localURL: URL, chunkSize: Int, totalBytes: UInt64) throws -> [String] {
        guard chunkSize > 0 else { throw Fail("分片大小无效") }
        guard totalBytes > 0 else { return [] }
        guard let handle = try? FileHandle(forReadingFrom: localURL) else {
            throw Fail("无法打开本地文件")
        }
        defer { try? handle.close() }
        var out: [String] = []
        out.reserveCapacity(Int((totalBytes + UInt64(chunkSize) - 1) / UInt64(chunkSize)))
        var remaining = totalBytes
        while remaining > 0 {
            try Task.checkCancellation()
            let n = min(UInt64(chunkSize), remaining)
            guard let data = try handle.read(upToCount: Int(n)), !data.isEmpty else {
                throw Fail("读取本地文件失败（分片 \(out.count)）")
            }
            out.append(md5Hex(data))
            remaining -= UInt64(data.count)
        }
        return out
    }

    // MARK: 无权访问判定（回退触发条件）

    /// precreate 报错是否属于“直接上传无权访问”（可回退到 staging）：
    /// Fail 文案来自 XpanClient.check()，形如 "…（errno 31064）"，故认
    /// 31064 / no access / 无权三种信号。注意：目前只有 precreate 阶段的
    /// 该错误触发回退；superfile2 / createFile 阶段的同类错误按普通失败
    /// 处理（未验证：若真机上 direct 的 precreate 能过、superfile2 才报
    /// 31064，需把判定点也扩到 uploadWorker / createFile 处）。
    static func isNoAccessError(_ error: Error) -> Bool {
        let msg = errString(error)
        if msg.contains("31064") { return true }
        if msg.localizedCaseInsensitiveContains("no access") { return true }
        if msg.contains("无权") { return true }
        return false
    }

    // MARK: 主流程：官方 API 全盘直传；无权时兜底回退 staging

    func run(snapshot: DownloadTask, stagingPath: String, destDir: String,
             localURL: URL, chunkSize: Int, parallelism: Int,
             events: DownloadEventBox) async {
        if Task.isCancelled {
            events.yield(.finished(.cancelled))
            return
        }
        do {
            try Task.checkCancellation()
            // 守门：无 token 直接失败。token 只用于守门，真正发请求时各默认
            // 闭包在 Task.detached 内重新读 token，不经手明文传递、不进日志。
            guard let token = tokenReader(), !token.isEmpty else {
                throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
            }
            _ = token
            let total = snapshot.totalBytes
            let fm = FileManager.default
            guard fm.fileExists(atPath: localURL.path) else {
                throw Fail("本地文件不存在：\(localURL.lastPathComponent)")
            }
            // 全部 chunk MD5（block_list），流式读，不进内存大文件。
            // 回退时复用同一份 blockList，不用重算。
            let blockList = try Self.chunkMD5s(
                localURL: localURL, chunkSize: chunkSize, totalBytes: total)

            // 断点续传：按状态文件记录的 route 继续；无记录（首次启动）
            // 默认 direct（主流程）。route 不合法的值一律按 direct 处理。
            var route = UploadStateFile.routeDirect
            if let state = UploadStateFile.load(for: localURL),
               state.localPath == localURL.path,
               state.stagingPath == stagingPath,
               state.destDir == destDir,
               state.totalBytes == total,
               state.chunkSize == chunkSize {
                route = state.route == UploadStateFile.routeStaging
                    ? UploadStateFile.routeStaging : UploadStateFile.routeDirect
            }

            do {
                try await attemptUpload(
                    route: route, snapshot: snapshot, stagingPath: stagingPath,
                    destDir: destDir, localURL: localURL, chunkSize: chunkSize,
                    parallelism: parallelism, blockList: blockList, events: events)
            } catch {
                // 直接上传无权 → 回退 staging，任务不标失败。
                // 已传的分片不能复用（uploadid 变了），从头传 staging；
                // 回退事实记在状态文件 route 字段里（UI 上不显示失败）。
                if route == UploadStateFile.routeDirect, Self.isNoAccessError(error) {
                    // 直接上传无权，已回退到 /apps/bdpan 中转（UI 上不显示失败）。
                    route = UploadStateFile.routeStaging
                    // 注意：save 的第二个参数是状态文件路径，不是源文件路径；
                    // 旧代码误传 localURL 会把 JSON 写到用户源文件上，已修正。
                    UploadStateFile.save(UploadStateFile(
                        version: 1, localPath: localURL.path, stagingPath: stagingPath,
                        destDir: destDir, totalBytes: total, chunkSize: chunkSize,
                        uploadId: nil, completedChunks: [], route: route),
                        for: UploadStateFile.stateFileURL(for: localURL))
                    try await attemptUpload(
                        route: route, snapshot: snapshot, stagingPath: stagingPath,
                        destDir: destDir, localURL: localURL, chunkSize: chunkSize,
                        parallelism: parallelism, blockList: blockList, events: events)
                } else {
                    throw error
                }
            }

            // 归位（仅 staging 路由）：destDir 已是 staging 父目录时跳过。
            // 归位失败抛“上传成功但归位失败”，绝不标记 done。
            if route == UploadStateFile.routeStaging, parentPath(stagingPath) != destDir {
                do {
                    try await moveTo(stagingPath, destDir)
                } catch {
                    throw Fail("上传成功但归位失败：\(errString(error))")
                }
            }

            // 完成校验：目标目录下文件存在且大小一致，否则 failed，绝不假成功。
            let destPath = joinPath(destDir, snapshot.name)
            try await verifyRemoteFile(destDir: destDir, destPath: destPath, totalBytes: total)

            UploadStateFile.delete(for: localURL)
            events.yield(.finished(.done(totalBytes: total)))
        } catch is CancellationError {
            events.yield(.finished(.cancelled))
        } catch {
            events.yield(.finished(.failed(
                message: errString(error), retryCount: snapshot.retryCount)))
        }
    }

    // MARK: 单条路由的完整上传：precreate → 分片上传 → create

    /// 一条路由（direct 或 staging）的完整上传。
    /// 秒传命中（returnType==2）时直接返回，不调 superfile2 / createFile，
    /// 文件已在该路由的目标路径；归位与校验仍由 run() 在外层做。
    /// - Throws: precreate / 分片 / createFile 的错误；direct 路由的无权
    ///   错误由调用方 run() 识别后回退 staging。
    private func attemptUpload(route: String, snapshot: DownloadTask, stagingPath: String,
                               destDir: String, localURL: URL, chunkSize: Int,
                               parallelism: Int, blockList: [String],
                               events: DownloadEventBox) async throws {
        try Task.checkCancellation()
        let remotePath = route == UploadStateFile.routeStaging
            ? stagingPath : joinPath(destDir, snapshot.name)
        let total = snapshot.totalBytes

        // precreate（同步 XpanClient 由默认闭包放 Task.detached 里跑）。
        let pre = try await precreate(remotePath, total, blockList, 1)
        if pre.returnType == 2 {
            // 秒传命中：文件已在目标路径，无需传片与 create。
            events.yield(.progress(doneBytes: total, speedBytesPerSec: 0, etaSeconds: 0,
                                   retryCount: snapshot.retryCount,
                                   completedChunks: Array(0..<blockList.count)))
            return
        }
        guard let uploadId = pre.uploadId, !uploadId.isEmpty else {
            throw Fail("预创建上传失败：未返回 uploadid")
        }

        // locateUpload 尽力而为：拿上传 host 列表（失败忽略，不影响上传）。
        _ = try? await locateUpload()

        // 断点恢复：服务端剩余列表优先；否则 uploadId 一致时用本地状态文件。
        // pre.blockList 非空时按“仍需上传的分片序号”理解（未验证，见文件头）；
        // 为空时不代表无需上传，按本地状态恢复，uploadId 对不上则全量上传。
        let ranges = DownloadTask.chunkRanges(totalBytes: total, chunkSize: chunkSize)
        var completed = Set<Int>()
        if !pre.blockList.isEmpty {
            let remaining = Set(pre.blockList).filter { $0 >= 0 && $0 < ranges.count }
            completed = Set(0..<ranges.count).subtracting(remaining)
        } else if let state = UploadStateFile.load(for: localURL),
                  state.uploadId == uploadId, state.route == route,
                  state.totalBytes == total, state.chunkSize == chunkSize {
            completed = Set(state.completedChunks).filter { $0 >= 0 && $0 < ranges.count }
        }

        let queue = UploadChunkQueue(
            totalBytes: total, chunkSize: chunkSize, ranges: ranges,
            completed: completed, uploadId: uploadId, route: route,
            localPath: localURL.path, stagingPath: stagingPath, destDir: destDir,
            stateURL: UploadStateFile.stateFileURL(for: localURL))
        let tracker = SpeedTracker()

        // 有剩余分片才起 worker；0 字节文件（ranges 为空）或服务端/本地都
        // 认为已传完时直接 create。
        let remainingCount = ranges.count - completed.count
        if !ranges.isEmpty, remainingCount > 0 {
            let reader = UploadChunkReader(url: localURL)
            try await reader.open()
            do {
                try await withThrowingTaskGroup(of: Void.self) { group in
                    for _ in 0..<min(max(1, parallelism), max(remainingCount, 1)) {
                        group.addTask {
                            try await self.uploadWorker(
                                queue: queue, reader: reader, tracker: tracker,
                                ranges: ranges, remotePath: remotePath, uploadId: uploadId,
                                snapshot: snapshot, events: events)
                        }
                    }
                    try await group.waitForAll()
                }
                await reader.close()
            } catch {
                await reader.close()
                throw error
            }
        }

        try await createFile(remotePath, total, blockList, 1)
    }

    /// 单个 worker：空闲即从队列领下一片，3 次重试，失败原因要具体
    /// （含分片号与最后一次错误原文）；成功后写进度事件。
    private func uploadWorker(queue: UploadChunkQueue, reader: UploadChunkReader,
                              tracker: SpeedTracker, ranges: [Range<UInt64>],
                              remotePath: String, uploadId: String,
                              snapshot: DownloadTask, events: DownloadEventBox) async throws {
        while let idx = await queue.next() {
            try Task.checkCancellation()
            let range = ranges[idx]
            let expected = Int(range.upperBound - range.lowerBound)
            var lastError: Error? = nil
            var uploaded = false
            for _ in 0..<Self.maxChunkRetries {
                if Task.isCancelled { throw CancellationError() }
                do {
                    let data = try await reader.readChunk(range: range)
                    guard data.count == expected else {
                        throw Fail("分片 \(idx) 读取长度不符（读到 \(data.count) 字节，期望 \(expected) 字节）")
                    }
                    try await uploader(remotePath, uploadId, idx, data)
                    uploaded = true
                    break
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    if Task.isCancelled { throw CancellationError() }
                    lastError = error
                    await queue.noteRetry()
                    continue
                }
            }
            guard uploaded else {
                if let lastError {
                    throw Fail("分片 \(idx) 上传失败（已重试 \(Self.maxChunkRetries) 次）：\(errString(lastError))")
                }
                throw Fail("分片 \(idx) 上传失败")
            }
            try Task.checkCancellation()
            let (done, completed) = await queue.complete(idx)
            let (speed, eta) = await tracker.note(
                bytes: UInt64(range.upperBound - range.lowerBound),
                doneBytes: done, totalBytes: snapshot.totalBytes)
            let rc = await queue.retryCount()
            events.yield(.progress(doneBytes: done, speedBytesPerSec: speed, etaSeconds: eta,
                                   retryCount: rc, completedChunks: completed))
        }
    }

    /// 完成校验：目标目录下文件存在且大小一致。list 本身失败也按失败处理。
    private func verifyRemoteFile(destDir: String, destPath: String, totalBytes: UInt64) async throws {
        let items = try await listDir(destDir)
        guard let found = items.first(where: {
            $0.path == destPath || ($0.name == baseName(destPath) && !$0.isDir)
        }) else {
            throw Fail("上传完成但校验失败：目标目录下找不到文件（\(destPath)）")
        }
        guard found.size == totalBytes else {
            throw Fail("上传完成但校验失败：远端大小 \(found.size) 字节与本地 \(totalBytes) 字节不一致")
        }
    }
}

// MARK: - 引擎（@MainActor，UI 层持有并绑定 tasks）

/// 官方方式上传引擎，API 镜像 TransferEngine。
/// 任务复用 DownloadTask（direction 固定 .upload；saveURL 复用为本地文件
/// URL，remotePath 为最终远端目标路径 destDir/<文件名>，fsId 无意义恒为 0）。
/// stagingPath 不存在任务字段里，由 launchRunner 从 BDPAN_ZONE + 文件名算出。
@MainActor
final class UploadEngine: ObservableObject {
    /// 默认：单文件 4 并发分片。
    static let defaultParallelism = 4
    /// 默认：同时 2 个文件。
    static let defaultMaxConcurrentFiles = 2
    /// 默认分片 4MB。
    static let defaultChunkSize = 4 * 1024 * 1024
    static let uploadParallelismDefaultsKey = "uploadParallelism"
    static let uploadChunkSizeDefaultsKey = "uploadChunkSizeMB"

    @Published private(set) var tasks: [DownloadTask] = []

    /// 同时上传的文件数（默认 2；超出排队，状态仍为 active、速度为 0）。
    var maxConcurrentFiles: Int = defaultMaxConcurrentFiles

    private let tokenReader: @Sendable () -> String?
    private let precreate: @Sendable (String, UInt64, [String], Int) async throws -> PrecreateResult
    private let locateUpload: @Sendable () async throws -> [String]
    private let createFile: @Sendable (String, UInt64, [String], Int) async throws -> Void
    private let uploader: @Sendable (String, String, Int, Data) async throws -> Void
    private let moveTo: @Sendable (String, String) async throws -> Void
    private let listDir: @Sendable (String) async throws -> [FileEntry]

    private var runners: [UUID: Task<Void, Never>] = [:]
    private var consumers: [UUID: Task<Void, Never>] = [:]
    private var runningIds: Set<UUID> = []

    /// - Parameters:
    ///   - session: 注入用（默认 nil，此时 XpanClient 自建 30 秒上传会话；
    ///     测试可注入带自定义 URLProtocol 的会话，走默认 superfile2）。
    ///   - tokenReader / precreate / locateUpload / createFile / uploader /
    ///     moveTo / listDir: 各步闭包（默认走真实 XpanClient）；测试可注入
    ///     返回假数据的闭包。
    init(session: URLSession? = nil,
         tokenReader: (@Sendable () -> String?)? = nil,
         precreate: (@Sendable (String, UInt64, [String], Int) async throws -> PrecreateResult)? = nil,
         locateUpload: (@Sendable () async throws -> [String])? = nil,
         createFile: (@Sendable (String, UInt64, [String], Int) async throws -> Void)? = nil,
         uploader: (@Sendable (String, String, Int, Data) async throws -> Void)? = nil,
         moveTo: (@Sendable (String, String) async throws -> Void)? = nil,
         listDir: (@Sendable (String) async throws -> [FileEntry])? = nil) {
        self.tokenReader = tokenReader ?? Self.defaultTokenReader
        self.precreate = precreate ?? Self.defaultPrecreate
        self.locateUpload = locateUpload ?? Self.defaultLocateUpload
        self.createFile = createFile ?? Self.defaultCreateFile
        self.moveTo = moveTo ?? Self.defaultMoveTo
        self.listDir = listDir ?? Self.defaultListDir
        self.uploader = uploader ?? Self.defaultUploaderClosure(session: session)
    }

    // -- 默认闭包：真实 XpanClient，同步调用放 Task.detached 里跑 --
    // token 只在闭包内现读现用（LocalStore.loadToken），不经手、不记录。

    nonisolated static func defaultTokenReader() -> String? {
        LocalStore.loadToken()
    }

    nonisolated static func defaultPrecreate(path: String, size: UInt64, blockList: [String], rtype: Int) async throws -> PrecreateResult {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        return try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            return try client.precreate(path: path, size: size, blockList: blockList, rtype: rtype)
        }.value
    }

    nonisolated static func defaultLocateUpload() async throws -> [String] {
        guard let token = LocalStore.loadToken(), !token.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            return (try? client.locateUpload()) ?? []
        }.value
    }

    nonisolated static func defaultCreateFile(path: String, size: UInt64, blockList: [String], rtype: Int) async throws {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            try client.createFile(path: path, size: size, blockList: blockList, rtype: rtype)
        }.value
    }

    nonisolated static func defaultUploaderClosure(session: URLSession?) -> @Sendable (String, String, Int, Data) async throws -> Void {
        { path, uploadId, partseq, data in
            try await Self.defaultUploader(
                path: path, uploadId: uploadId, partseq: partseq, data: data, session: session)
        }
    }

    nonisolated static func defaultUploader(path: String, uploadId: String, partseq: Int, data: Data, session: URLSession?) async throws {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter(), uploadSession: session)
            try await client.superfile2(path: path, uploadId: uploadId, partseq: partseq, data: data)
        }.value
    }

    nonisolated static func defaultMoveTo(path: String, destDir: String) async throws {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            try client.moveTo(path, destDir)
        }.value
    }

    nonisolated static func defaultListDir(dir: String) async throws -> [FileEntry] {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        return try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            return try client.list(dir)
        }.value
    }

    // -- 任务管理 --

    func task(id: UUID) -> DownloadTask? {
        tasks.first { $0.id == id }
    }

    /// 该任务是否正占着上传槽位（在跑）。active 但未占槽位 = 排队中（速度 0）。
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

    /// 开始上传。stagingPath 固定为 /apps/bdpan/<文件名>（回退路由用）；
    /// 首选路由仍是直接上传到 destDir（见 UploadRunner.run）。
    /// 同名同目标已有 active/paused/failed 任务时不重复建，直接返回已有 id。
    /// 取不到本地文件大小时建一个 failed 任务并返回其 id。
    @discardableResult
    func start(localURL: URL, destDir: String,
               chunkSize: Int = UploadEngine.defaultChunkSize,
               parallelism: Int = UploadEngine.defaultParallelism) -> UUID {
        let name = localURL.lastPathComponent
        let destPath = joinPath(destDir, name)
        if let existing = tasks.first(where: {
            $0.name == name && $0.remotePath == destPath
            && ($0.status == .active || $0.status == .paused || $0.status == .failed)
        }) {
            return existing.id
        }
        var task = DownloadTask(name: name, remotePath: destPath, fsId: 0,
                                totalBytes: 0, saveURL: localURL,
                                parallelism: parallelism)
        task.direction = .upload
        task.chunkSize = max(1, chunkSize)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path),
              let size = attrs[.size] as? NSNumber else {
            task.status = .failed
            task.errorMessage = "无法读取本地文件大小：\(name)"
            tasks.append(task)
            return task.id
        }
        task.totalBytes = size.uint64Value
        if let state = UploadStateFile.load(for: localURL),
           state.localPath == localURL.path, state.totalBytes == task.totalBytes,
           state.chunkSize == task.chunkSize {
            // 断点续传：进列表即显示已传进度。
            let ranges = DownloadTask.chunkRanges(
                totalBytes: task.totalBytes, chunkSize: task.chunkSize)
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

    /// 暂停：取消 runner，保留状态文件；再 resume() 按记录的 route 从
    /// 已完成分片继续。
    func pause(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              tasks[i].status == .active else { return }
        tasks[i].status = .paused
        tasks[i].speedBytesPerSec = 0
        tasks[i].etaSeconds = nil
        runners[id]?.cancel()
        runningIds.remove(id)
    }

    /// 继续已暂停的任务（按状态文件 route 从已完成分片继续；若无空闲槽位则排队）。
    func resume(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              tasks[i].status == .paused else { return }
        tasks[i].status = .active
        tasks[i].errorMessage = nil
        startNextQueued()
    }

    /// 取消：取消 runner；runner 退出后由 finishUpload 删本地状态文件。
    /// 注意：不删远端 staging 文件（见 finishUpload 注释）。
    func cancel(id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }),
              [.active, .paused, .failed].contains(tasks[i].status) else { return }
        tasks[i].status = .cancelled
        tasks[i].speedBytesPerSec = 0
        tasks[i].etaSeconds = nil
        runners[id]?.cancel()
        runningIds.remove(id)
    }

    /// 重试失败的任务：按状态文件 route 从已完成分片继续（重新 precreate
    /// 拿 uploadId，服务端返回剩余分片时优先用服务端列表），不从头传；
    /// retryCount +1。已取消的任务也可 retry，但状态文件已删，只能从头开始。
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
        guard let localURL = task.saveURL else { return }
        guard runningIds.insert(task.id).inserted else { return }
        let snapshot = task
        let destDir = parentPath(snapshot.remotePath)
        let stagingPath = joinPath(BDPAN_ZONE, snapshot.name)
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
        let runner = UploadRunner(
            tokenReader: tokenReader, precreate: precreate, locateUpload: locateUpload,
            createFile: createFile, uploader: uploader, moveTo: moveTo, listDir: listDir)
        let runnerTask = Task.detached(priority: .userInitiated) {
            await runner.run(snapshot: snapshot, stagingPath: stagingPath, destDir: destDir,
                             localURL: localURL, chunkSize: snapshot.chunkSize,
                             parallelism: snapshot.parallelism, events: box)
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
            finishUpload(id: taskId, outcome: outcome)
        }
    }

    private func finishUpload(id: UUID, outcome: DownloadOutcome) {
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
                UploadStateFile.delete(for: url)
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
                // 只删本地状态文件，不删远端 staging 文件：远端残留可能
                // 是用户其他文件或中转中的文件，误删代价大，留给用户
                // 在网盘里手动清理；且取消时 runner 已退出，无文件句柄竞争。
                UploadStateFile.delete(for: url)
                tasks[i].doneBytes = 0
                tasks[i].completedChunks = []
            }
            // paused：保留状态文件，等 resume/retry。
        }
        startNextQueued()
    }
}
