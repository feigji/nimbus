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
//     理解（非空时优先用它算剩余分片；OpenList/rclone 都是按 []int 序号
//     用，见 XpanClient.precreate 的解析注释）。XpanClient.precreate
//     只认 JSON 数字：jnum 会把非数字字符串映成 0，若服务端返回 MD5
//     字符串会坍缩成 {0}、误跳过其他分片，正是 31363 的成因之一，
//     故非数字元素直接丢弃、丢完按“未知”处理（全量上传），绝不少传。
//   - superfile2 的成功判定：PCS 接口用 error_code，不只 errno（bypy
//     只读 error_code，OpenList 两者都查）；且校验返回的 md5（bypy
//     _upload_slice_act 逐片比对），不一致即按分片失败重试，不记完成。
//     两处都只查 errno / 不校验 md5 时，坏片会被记为已完成，进度到
//     100% 后合并报 31363。见 XpanClient.superfile2。
//   - 跨 uploadId 的分片复用是否被服务端接受未经真机验证：若合并因此
//     失败，会走 31363 恢复轮（重新 precreate + 只补传缺失分片），
//     第二轮仍失败才清断点，不死循环（见 attemptUpload 的 recoveryUsed）。
//   - 31363（block miss，HTTP 403）的根因（2026-11-29 真机复现后定位）：
//     旧版 create 根本没传 uploadid——分片是按 precreate 返回的 uploadId
//     存下的，合并时 create 不带该 id，服务端找不到分片就报 block miss，
//     哪怕四个诊断数字全对。已修：XpanClient.createFile 现强制要求
//     uploadId（见 Xpan.swift 注释，核对 alist driver.go Put step.3）；
//     阶段续传只重试合并时传旧 uploadId。上一轮的 error_code/md5 校验
//     只能拦住“坏片记完成”，拦不住“create 没带 uploadid”，所以没解决问题。
//     恢复轮逻辑保留（uploadId 过期等仍可能报 31363，见 isBlockMissError）。
//   - precreate 现照 alist 首次上传带 content-md5（整文件 MD5）与
//     slice-md5（前 256KB 的 MD5），服务端可据此秒传（returnType==2）；
//     31363 恢复轮重新 precreate 时不带（alist 恢复时传 ""）。
//   - rtype：precreate 与 create 都传 1 且保持一致；alist precreate 用 3，
//     但 3 的文档含义本次未能核实（百度文档页取不到），不盲目跟。
//     precreate 用 1 已在真机上成功返回 uploadid 与剩余分片列表。
//
// 阶段与重试（100% 后失败 / 重试从头开始的修复）：
// - 失败信息带阶段名：预创建失败 / 分片 N 上传失败 / 合并失败 /
//   上传成功但归位失败 / 校验失败 + 原文 errno，不再只说“上传失败”。
// - 状态文件记两个阶段标记：allChunksUploaded（分片全部传完）、created
//   （合并已成功）。合并/归位/校验阶段失败后重试不再重传分片：
//   分片全传完时直接用旧 uploadId 重试合并，合并已成功时直接重试归位/
//   校验；只有分片阶段失败才重传未完成的分片。旧 uploadId 失效导致
//   合并失败时清掉阶段标记，下次重试走正常 precreate 路径。
// - 31363（block miss）例外：阶段续传里只重试合并再报 31363 时，不抛错，
//   直接落到正常路径；正常路径里第一轮 create 报 31363 时，同一次
//   attempt 内自动恢复一轮（重新 precreate + 只补传缺失分片 + 再合并），
//   第二轮再报才失败并清掉本地断点（下次重试从头传）。31363 不是无权
//   错误，不触发 staging 回退。
//
// 其他约定（与任务书一致）：
// - 分块：按文件大小自动定（照 baidunetgo blockSizeFor：<8GB → 4MB、
//   8–32GB → 16MB、≥32GB → 64MB），不再由设置指定；MD5 用
//   CryptoKit Insecure.MD5，按 chunk 流式读文件算，不一次读入大文件。
// - 并发：默认单文件 4 并发分片，同时 2 个文件（maxConcurrentFiles）。
// - 失败：每分片最多 5 次尝试（baidunetgo sendPart 同款），重试前停一下
//   （第 attempt 次重试停 attempt 秒），失败原因要具体（含分片号与最后一次错误）。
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

/// 只存恢复上传需要的字段：路径、大小、分片、uploadId、已完成分片、路由、
/// 阶段标记（allChunksUploaded / created，见文件头“阶段与重试”）。
/// 绝不存 access_token。route 取值 "direct" / "staging"（见文件头）。
/// allChunksUploaded / created 有默认值，旧版状态文件缺这两个键也能解码。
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
    /// 分片是否已全部传完（attemptUpload 在 worker 组成功后置 true）。
    var allChunksUploaded: Bool = false
    /// 合并（createFile）是否已成功（attemptUpload 在 create 成功后置 true）。
    var created: Bool = false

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
/// worker 空闲即调 next() 领下一片，不均分——baidunetgo sendParts 同款抢活
/// 模式：已完成的分片跳过不重传；每完成一片就写一次状态文件。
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

    /// 已完成分片的累计字节（进行中分片的已发字节不计，由 worker 另算）。
    func completedBytes() -> UInt64 { doneBytes }

    /// 已完成分片索引（节流进度事件用：不传会把 UI 里的已完成集合清掉）。
    func completedIndices() -> [Int] { completed.sorted() }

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
    /// precreate 闭包：(path, size, blockList, rtype, contentMD5, sliceMD5)。
    /// contentMD5/sliceMD5 只在首次 precreate 带（秒传用，见 XpanClient.precreate）；
    /// 31363 恢复轮重新 precreate 时传 ""（照 alist）。
    let precreate: @Sendable (String, UInt64, [String], Int, String, String) async throws -> PrecreateResult
    let locateUpload: @Sendable () async throws -> [String]
    /// createFile 闭包：(path, uploadId, size, blockList, rtype)。
    /// uploadId 是 precreate 返回的本次上传会话 id，**必须传**（见文件头
    /// 31363 根因与 XpanClient.createFile 注释）；阶段续传只重试合并时
    /// 传旧 uploadId。
    let createFile: @Sendable (String, String, UInt64, [String], Int) async throws -> Void
    /// uploader 闭包：(path, uploadId, partseq, data, onProgress)。
    /// onProgress 每发一批字节回调（已发，总），供 worker 报流式进度。
    let uploader: @Sendable (String, String, Int, Data, @escaping @Sendable (Int64, Int64) -> Void) async throws -> Void
    let moveTo: @Sendable (String, String) async throws -> Void
    let listDir: @Sendable (String) async throws -> [FileEntry]

    /// 每分片最多 5 次尝试（baidunetgo/BaiduPCS-Go 同款；旧版 3 次）。
    private static let maxChunkRetries = 5

    // MARK: MD5（CryptoKit Insecure.MD5；流式分段，不一次读入大文件）

    static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// 按 chunkSize 流式读文件，返回每片 MD5（与 precreate 的 block_list 对应），
    /// 顺带算整文件 MD5（content-md5）与前 256KB 的 MD5（slice-md5）：
    /// 照 alist Put 的做法（driver.go:440-519），首次 precreate 带这两个字段
    /// 才能秒传；只多一次流式读里的两次 MD5 累加，不多读文件。
    /// 同步读（调用方在 Task.detached 后台线程里跑，不阻塞主线程）；大文件
    /// 也只占一片内存。totalBytes==0 返回空 blockList 与空 MD5
    ///（0 字节文件不走秒传判断，直接 precreate + create）。
    struct ChunkFingerprints {
        var blockList: [String]
        var contentMD5: String
        var sliceMD5: String
    }

    static func chunkFingerprints(localURL: URL, chunkSize: Int, totalBytes: UInt64) throws -> ChunkFingerprints {
        guard chunkSize > 0 else { throw Fail("分片大小无效") }
        guard totalBytes > 0 else { return ChunkFingerprints(blockList: [], contentMD5: "", sliceMD5: "") }
        guard let handle = try? FileHandle(forReadingFrom: localURL) else {
            throw Fail("无法打开本地文件")
        }
        defer { try? handle.close() }
        var out: [String] = []
        out.reserveCapacity(Int((totalBytes + UInt64(chunkSize) - 1) / UInt64(chunkSize)))
        var remaining = totalBytes
        var fileMD5 = Insecure.MD5()
        var sliceMD5 = Insecure.MD5()
        var sliceRemaining = 256 * 1024
        while remaining > 0 {
            try Task.checkCancellation()
            let n = min(UInt64(chunkSize), remaining)
            guard let data = try handle.read(upToCount: Int(n)), !data.isEmpty else {
                throw Fail("读取本地文件失败（分片 \(out.count)）")
            }
            out.append(md5Hex(data))
            fileMD5.update(data: data)
            if sliceRemaining > 0 {
                let take = min(data.count, sliceRemaining)
                sliceMD5.update(data: data.prefix(take))
                sliceRemaining -= take
            }
            remaining -= UInt64(data.count)
        }
        let content = fileMD5.finalize().map { String(format: "%02x", $0) }.joined()
        let slice = sliceMD5.finalize().map { String(format: "%02x", $0) }.joined()
        return ChunkFingerprints(blockList: out, contentMD5: content, sliceMD5: slice)
    }

    /// 旧入口保留：只返回每片 MD5（测试/外部调用兼容）。
    static func chunkMD5s(localURL: URL, chunkSize: Int, totalBytes: UInt64) throws -> [String] {
        try chunkFingerprints(localURL: localURL, chunkSize: chunkSize, totalBytes: totalBytes).blockList
    }

    // MARK: 无权访问判定（回退触发条件）

    /// 报错是否属于“直接上传无权访问”（可回退到 staging）：
    /// Fail 文案来自 XpanClient.check()，形如 "…（errno 31064）"，故认
    /// 31064 / no access / 无权三种信号。run() 对 attemptUpload 任一阶段
    /// 的该错误都回退 staging（预创建/分片/合并的文案都保留 errno，
    /// 见“合并失败：…（errno 31064）”）；回退时已传分片不能复用
    /// （uploadid 变了），从头传 staging。
    static func isNoAccessError(_ error: Error) -> Bool {
        let msg = errString(error)
        if msg.contains("31064") { return true }
        if msg.localizedCaseInsensitiveContains("no access") { return true }
        if msg.contains("无权") { return true }
        return false
    }

    /// 是否属于“合并分片缺失”（errno 31363，block miss，HTTP 403）：
    /// 分片看着都传完了，合并（create）时服务端说有一个或多个分片没存下。
    /// 不是无权错误——绝不能触发 staging 回退（isNoAccessError 不认它，
    /// run() 里再显式排除一次）。
    /// bypy 的处理（bypy.py `_upload_file_slices`）：31363 意味着已传分片
    /// 已过期/失效，正确恢复是删断点、重新 precreate + 重传缺失分片再合并，
    /// 而不是只重试合并（旧 uploadId 下的分片已不可信）。
    static func isBlockMissError(_ error: Error) -> Bool {
        errString(error).contains("31363")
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
            // 全部 chunk MD5（block_list）+ 整文件 MD5（content-md5）+
            // 前 256KB 的 MD5（slice-md5），一次流式读算完，不进内存大文件。
            // 回退时复用同一份指纹，不用重算；秒传字段只在首次 precreate 带。
            let fingerprints = try Self.chunkFingerprints(
                localURL: localURL, chunkSize: chunkSize, totalBytes: total)
            let blockList = fingerprints.blockList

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
                    parallelism: parallelism, blockList: blockList,
                    contentMD5: fingerprints.contentMD5, sliceMD5: fingerprints.sliceMD5,
                    events: events)
            } catch {
                // 直接上传无权（预创建/分片/合并任一阶段文案含 31064 等
                // 信号）→ 回退 staging，任务不标失败。
                // 31363（block miss）不是无权，绝不回退：分片缺失是
                // 合并阶段的问题，回退 staging 也救不了，还会白白重传。
                if route == UploadStateFile.routeDirect, Self.isNoAccessError(error),
                   !Self.isBlockMissError(error) {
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
                        parallelism: parallelism, blockList: blockList,
                        contentMD5: fingerprints.contentMD5, sliceMD5: fingerprints.sliceMD5,
                        events: events)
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
            // 失败带“校验失败”阶段名；校验失败说明合并结果不可信，清掉
            // created 标记，下次重试退回合并阶段重做（不重传分片）。
            let destPath = joinPath(destDir, snapshot.name)
            do {
                try await verifyRemoteFile(destDir: destDir, destPath: destPath, totalBytes: total)
            } catch {
                if let state = UploadStateFile.load(for: localURL), state.created {
                    var s = state
                    s.created = false
                    UploadStateFile.save(s, for: UploadStateFile.stateFileURL(for: localURL))
                }
                throw error
            }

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

    /// 读本地上传状态：按本地路径 + staging + 目标目录 + 总大小 + 分片大小
    /// + 路由校验，**不认 uploadId**——重试时 precreate 可能给新 uploadId，
    /// 只认 uploadId 会导致全量重传（见 attemptUpload）。
    private func savedState(for localURL: URL, stagingPath: String, destDir: String,
                            total: UInt64, chunkSize: Int, route: String) -> UploadStateFile? {
        guard let state = UploadStateFile.load(for: localURL),
              state.localPath == localURL.path,
              state.stagingPath == stagingPath,
              state.destDir == destDir,
              state.totalBytes == total,
              state.chunkSize == chunkSize,
              state.route == route else { return nil }
        return state
    }

    /// 保存阶段标记（allChunksUploaded / created），其他字段沿用传入的状态。
    private func savePhaseState(_ state: UploadStateFile, for localURL: URL) {
        UploadStateFile.save(state, for: UploadStateFile.stateFileURL(for: localURL))
    }

    /// 清掉阶段标记（保留已完成分片）：旧 uploadId 失效、合并失败时用，
    /// 下次重试走正常 precreate 路径，不再跳阶段。
    private func clearPhaseMarkers(for localURL: URL, state: UploadStateFile) {
        var s = state
        s.allChunksUploaded = false
        s.created = false
        savePhaseState(s, for: localURL)
    }

    /// 清掉已完成分片记录（保留路径等字段）：服务端不接受跨 uploadId 的
    /// 分片复用、合并因此失败时用，下次重试重新上传分片，不死循环。
    private func clearCompletedChunks(for localURL: URL, state: UploadStateFile) {
        var s = state
        s.completedChunks = []
        s.allChunksUploaded = false
        s.created = false
        s.uploadId = nil
        savePhaseState(s, for: localURL)
    }

    /// 一条路由（direct 或 staging）的完整上传。
    /// 秒传命中（returnType==2）时直接返回，不调 superfile2 / createFile，
    /// 文件已在该路由的目标路径；归位与校验仍由 run() 在外层做。
    /// 失败带阶段名：预创建失败 / 分片 N 上传失败 / 合并失败（+ 原文 errno）。
    /// 阶段续传（见文件头）：分片全传完时跳过 precreate/分片，用旧 uploadId
    /// 只重试合并；合并已成功时连合并都跳过，直接返回由 run() 做归位/校验。
    /// 只有分片阶段失败才重传未完成的分片。
    /// 例外：阶段续传里合并报 31363（block miss）时不抛错，落到正常路径
    /// 做一次完整恢复（重新 precreate + 只补传缺失分片 + 再合并）；
    /// 正常路径里 create 报 31363 时同一次 attempt 内自动恢复一轮，
    /// 第二轮再报才失败并清掉本地断点（见函数内 recoveryUsed）。
    /// - Throws: precreate / 分片 / createFile 的错误；direct 路由的无权
    ///   错误由调用方 run() 识别后回退 staging；31363 不回退 staging。
    private func attemptUpload(route: String, snapshot: DownloadTask, stagingPath: String,
                               destDir: String, localURL: URL, chunkSize: Int,
                               parallelism: Int, blockList: [String],
                               contentMD5: String, sliceMD5: String,
                               events: DownloadEventBox) async throws {
        try Task.checkCancellation()
        let remotePath = route == UploadStateFile.routeStaging
            ? stagingPath : joinPath(destDir, snapshot.name)
        let total = snapshot.totalBytes
        let ranges = DownloadTask.chunkRanges(totalBytes: total, chunkSize: chunkSize)
        let saved = savedState(for: localURL, stagingPath: stagingPath, destDir: destDir,
                               total: total, chunkSize: chunkSize, route: route)

        // -- 阶段续传：分片已全部传完，直接重试失败的那个阶段，不重传分片 --
        // 前置条件：有旧 uploadId、已完成分片覆盖全部 range、非 0 字节文件。
        // created 已是 true 时连合并都跳过，直接返回，run() 做归位/校验；
        // 否则用旧 uploadId 只重试合并。合并失败分两种：
        //  - 31363（block miss）：只重试合并没有意义——服务端说分片没存下，
        //    旧 uploadId 下的分片已不可信。清掉阶段标记后不抛错，直接落到
        //    下面的正常路径走一次完整恢复（重新 precreate + 只补传缺失分片
        //    + 再合并），而不是失败、等用户再点一次重试。
        //  - 其他合并错误：保持原行为，清标记后抛出。
        // 注意：这里故意不调 precreate——调了就可能拿到新 uploadId，反而
        // 丢掉旧 uploadId 下已传完的分片；秒传（returnType==2）在这条路上
        // 不需要判断：文件若已在目标路径，后面的校验会通过。
        if let saved, saved.allChunksUploaded, let savedUploadId = saved.uploadId,
           !savedUploadId.isEmpty, !ranges.isEmpty,
           Set(saved.completedChunks).filter({ $0 >= 0 && $0 < ranges.count }).count == ranges.count {
            events.yield(.progress(doneBytes: total, speedBytesPerSec: 0, etaSeconds: 0,
                                   retryCount: snapshot.retryCount,
                                   completedChunks: Array(0..<ranges.count)))
            if saved.created {
                return
            }
            var phaseResumeDone = false
            do {
                // 阶段续传只重试合并：分片是在旧 uploadId 名下传的，create
                // 必须带这个旧 uploadId（不带就报 31363，见文件头根因）。
                try await createFile(remotePath, savedUploadId, total, blockList, 1)
                var done = saved
                done.created = true
                savePhaseState(done, for: localURL)
                phaseResumeDone = true
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                clearPhaseMarkers(for: localURL, state: saved)
                if !Self.isBlockMissError(error) {
                    throw Fail("合并失败：\(errString(error))")
                }
                // 31363：不抛错，落到正常路径做完整恢复。
            }
            if phaseResumeDone {
                return
            }
        }

        // -- 正常路径：precreate → 分片上传 → 合并；31363 自动恢复一轮 --
        // precreate 失败带阶段名；direct 路由的无权错误由 run() 识别后回退 staging。
        // （CancellationError 不包阶段名，原样抛出，run() 才能判为取消。）
        // 31363 恢复（bypy 的处理：已传分片过期/失效，删断点、重新 precreate
        // + 重传缺失分片再合并）：第一轮 create 报 31363 时不在同一次
        // attempt 内直接失败，而是再跑一轮（新 uploadId + 服务端剩余列表
        // 只补传缺失分片）；第二轮再报 31363 才失败并清掉本地断点，
        // 下次重试从头传。recoveryUsed 保证最多恢复一轮，不死循环。
        var recoveryUsed = false
        while true {
        let pre: PrecreateResult
        do {
            // 首次 precreate 带 content-md5/slice-md5（秒传用，照 alist）；
            // 31363 恢复轮重新 precreate 时不带（alist 恢复时传 ""）。
            let md5s = recoveryUsed ? ("", "") : (contentMD5, sliceMD5)
            pre = try await precreate(remotePath, total, blockList, 1, md5s.0, md5s.1)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Fail("预创建失败：\(errString(error))")
        }
        if pre.returnType == 2 {
            // 秒传命中：文件已在目标路径，无需传片与 create。
            events.yield(.progress(doneBytes: total, speedBytesPerSec: 0, etaSeconds: 0,
                                   retryCount: snapshot.retryCount,
                                   completedChunks: Array(0..<blockList.count)))
            return
        }
        guard let uploadId = pre.uploadId, !uploadId.isEmpty else {
            throw Fail("预创建失败：未返回 uploadid")
        }

        // locateUpload 尽力而为：拿上传 host 列表（失败忽略，不影响上传）。
        _ = try? await locateUpload()

        // 断点恢复：服务端剩余列表优先；为空时兜底用本地状态文件（按路径+
        // 大小+分片大小+路由，不认 uploadId——重试时 precreate 可能给新
        // uploadId，只认 uploadId 会导致全量重传，这是之前“重试从头开始”
        // 的根因）。每轮重读本地状态：恢复轮里旧断点可能已被清掉，用
        // attempt 入口处那份旧 saved 会误跳过服务端并没有的分片。
        // 跨 uploadId 复用是否被服务端接受未经真机验证（见文件头）：
        // 若合并因此失败，会走下面的 31363 恢复轮重传，不死循环。
        let savedNow = savedState(for: localURL, stagingPath: stagingPath, destDir: destDir,
                                  total: total, chunkSize: chunkSize, route: route)
        var completed = Set<Int>()
        if !pre.blockList.isEmpty {
            let remaining = Set(pre.blockList).filter { $0 >= 0 && $0 < ranges.count }
            completed = Set(0..<ranges.count).subtracting(remaining)
        } else if let savedNow {
            completed = Set(savedNow.completedChunks).filter { $0 >= 0 && $0 < ranges.count }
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

        // 分片全部传完：记阶段标记（即使随后合并失败，重试也可跳阶段）。
        if !ranges.isEmpty {
            savePhaseState(UploadStateFile(
                version: 1, localPath: localURL.path, stagingPath: stagingPath,
                destDir: destDir, totalBytes: total, chunkSize: chunkSize,
                uploadId: uploadId, completedChunks: Array(0..<ranges.count),
                route: route, allChunksUploaded: true), for: localURL)
        }

        do {
            // 合并必须带本次 precreate 返回的 uploadId（不带就报 31363，
            // 见文件头根因与 XpanClient.createFile 注释）。
            try await createFile(remotePath, uploadId, total, blockList, 1)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            if Self.isBlockMissError(error), !recoveryUsed {
                // 第一轮 31363：旧 uploadId 下的分片已不可信。清掉本地断点，
                // 再跑一轮：重新 precreate 拿新 uploadId，按服务端剩余列表
                // 只补传缺失分片，再合并。recoveryUsed 保证只恢复一轮。
                recoveryUsed = true
                if let s = savedState(for: localURL, stagingPath: stagingPath, destDir: destDir,
                                      total: total, chunkSize: chunkSize, route: route) {
                    clearCompletedChunks(for: localURL, state: s)
                }
                continue
            }
            if Self.isBlockMissError(error) {
                // 第二轮仍 31363：按 bypy 的做法清掉本地断点，下次重试从头传；
                // 失败信息带诊断数据（不含 token），让用户下次报错时能直接
                // 定位是哪一步对不上。
                if let s = savedState(for: localURL, stagingPath: stagingPath, destDir: destDir,
                                      total: total, chunkSize: chunkSize, route: route) {
                    clearCompletedChunks(for: localURL, state: s)
                }
                throw Fail("合并失败：服务端说有分片缺失（errno 31363，block miss），已清除本地断点，下次重试将重新上传分片。诊断：目标路径 \(remotePath)，uploadId \(String(uploadId.prefix(8)))…，分片共 \(ranges.count) 个，create 的 block_list \(blockList.count) 个，precreate 返回仍需上传 \(pre.blockList.count) 个")
            }
            throw Fail("合并失败：\(errString(error))")
        }
        // 合并成功：记 created（归位/校验失败后重试可直接跳到归位/校验）。
        if !ranges.isEmpty {
            savePhaseState(UploadStateFile(
                version: 1, localPath: localURL.path, stagingPath: stagingPath,
                destDir: destDir, totalBytes: total, chunkSize: chunkSize,
                uploadId: uploadId, completedChunks: Array(0..<ranges.count),
                route: route, allChunksUploaded: true, created: true), for: localURL)
        }
        return
        } // while true：31363 恢复轮
    }

    /// 上传进度节流盒：delegate 每发一批字节就回调，太密；0.25 秒
    /// 最多转发一次增量（重试时已发字节归零，lastSent 跟着归零）。
    private final class UploadProgressThrottle: @unchecked Sendable {
        private let lock = NSLock()
        private var lastYield = Date.distantPast
        private var lastSent: Int64 = 0

        /// 返回本次应上报的增量字节；太密返回 nil。
        func delta(sent: Int64) -> Int64? {
            lock.lock(); defer { lock.unlock() }
            if sent < lastSent { lastSent = 0 }
            let now = Date()
            guard sent == 0 || now.timeIntervalSince(lastYield) >= 0.25 else { return nil }
            lastYield = now
            let d = sent - lastSent
            lastSent = sent
            return d > 0 ? d : nil
        }
    }

    /// 单个 worker：空闲即从队列领下一片（抢活模式），5 次重试，失败原因要具体
    /// （含分片号与最后一次错误原文）；成功后写进度事件。
    /// 重试前照 baidunetgo sendPart 停一下（第 attempt 次重试停 attempt 秒）。
    /// 内存：分片 Data 只在单次尝试的 do 作用域内持有，uploader 返回后
    /// 即释放，不会让已传分片滞留在 worker 栈上（4 并发 × 大分片不再
    /// 常驻）；chunkMD5s 仍是流式逐片读（见 chunkMD5s），不在此改。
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
            // 流式进度：每发一批字节就回调，节流后报给 UI（done = 已完成
            // 分片 + 本片已发字节），进度按字节流推进，不再等整片传完。
            let throttle = UploadProgressThrottle()
            let onProgress: @Sendable (Int64, Int64) -> Void = { sent, _ in
                guard let delta = throttle.delta(sent: sent) else { return }
                Task {
                    let base = await queue.completedBytes()
                    let doneList = await queue.completedIndices()
                    let (speed, eta) = await tracker.note(
                        bytes: UInt64(delta), doneBytes: base + UInt64(sent),
                        totalBytes: snapshot.totalBytes)
                    let rc = await queue.retryCount()
                    events.yield(.progress(doneBytes: base + UInt64(sent), speedBytesPerSec: speed,
                                           etaSeconds: eta, retryCount: rc, completedChunks: doneList))
                }
            }
            for attempt in 0..<Self.maxChunkRetries {
                if Task.isCancelled { throw CancellationError() }
                if attempt > 0 {
                    // baidunetgo sendPart：重试前停一下（第 attempt 次重试停 attempt 秒），
                    // 不立刻重打；取消时 sleep 直接抛 CancellationError。
                    try await Task.sleep(nanoseconds: UInt64(attempt) * 1_000_000_000)
                }
                do {
                    // data 的作用域就是这个 do 块：上传成功/失败后即释放。
                    let data = try await reader.readChunk(range: range)
                    guard data.count == expected else {
                        throw Fail("分片 \(idx) 读取长度不符（读到 \(data.count) 字节，期望 \(expected) 字节）")
                    }
                    try await uploader(remotePath, uploadId, idx, data, onProgress)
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
    /// 失败带“校验失败”阶段名（+ 原文 errno），不要只说“上传失败”。
    private func verifyRemoteFile(destDir: String, destPath: String, totalBytes: UInt64) async throws {
        let items: [FileEntry]
        do {
            items = try await listDir(destDir)
        } catch {
            throw Fail("校验失败：读取目标目录失败：\(errString(error))")
        }
        guard let found = items.first(where: {
            $0.path == destPath || ($0.name == baseName(destPath) && !$0.isDir)
        }) else {
            throw Fail("校验失败：目标目录下找不到文件（\(destPath)）")
        }
        guard found.size == totalBytes else {
            throw Fail("校验失败：远端大小 \(found.size) 字节与本地 \(totalBytes) 字节不一致")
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
    /// nonisolated：纯常量（Int/String），供 start(...) 默认参数引用；
    /// 否则 Swift 6 语言模式下报错（现为 warning）。
    nonisolated static let defaultParallelism = 4
    /// 默认：同时 2 个文件。
    nonisolated static let defaultMaxConcurrentFiles = 2
    nonisolated static let uploadParallelismDefaultsKey = "uploadParallelism"

    /// 按文件大小自动定分片（照 baidunetgo blockSizeFor 的规则，
    /// 官方 API 上传也用这套，不再由设置指定）：<8GB → 4MB、
    /// 8–32GB → 16MB、≥32GB → 64MB。
    nonisolated static func blockSize(for totalBytes: UInt64) -> Int {
        if totalBytes >= 32 * 1024 * 1024 * 1024 { return 64 * 1024 * 1024 }
        if totalBytes >= 8 * 1024 * 1024 * 1024 { return 16 * 1024 * 1024 }
        return 4 * 1024 * 1024
    }

    @Published private(set) var tasks: [DownloadTask] = []

    /// 同时上传的文件数（默认 2；超出排队，状态仍为 active、速度为 0）。
    var maxConcurrentFiles: Int = defaultMaxConcurrentFiles

    private let tokenReader: @Sendable () -> String?
    private let precreate: @Sendable (String, UInt64, [String], Int, String, String) async throws -> PrecreateResult
    private let locateUpload: @Sendable () async throws -> [String]
    private let createFile: @Sendable (String, String, UInt64, [String], Int) async throws -> Void
    private let uploader: @Sendable (String, String, Int, Data, @escaping @Sendable (Int64, Int64) -> Void) async throws -> Void
    private let moveTo: @Sendable (String, String) async throws -> Void
    private let listDir: @Sendable (String) async throws -> [FileEntry]

    private var runners: [UUID: Task<Void, Never>] = [:]
    private var consumers: [UUID: Task<Void, Never>] = [:]
    private var runningIds: Set<UUID> = []

    /// - Parameters:
    ///   - session: 注入用（默认 nil，此时 XpanClient 用进程内共享的上传
    ///     会话，分片超时按大小自适应；测试可注入带自定义 URLProtocol 的
    ///     会话，走默认 superfile2）。
    ///   - tokenReader / precreate / locateUpload / createFile / uploader /
    ///     moveTo / listDir: 各步闭包（默认走真实 XpanClient）；测试可注入
    ///     返回假数据的闭包。
    init(session: URLSession? = nil,
         tokenReader: (@Sendable () -> String?)? = nil,
         precreate: (@Sendable (String, UInt64, [String], Int, String, String) async throws -> PrecreateResult)? = nil,
         locateUpload: (@Sendable () async throws -> [String])? = nil,
         createFile: (@Sendable (String, String, UInt64, [String], Int) async throws -> Void)? = nil,
         uploader: (@Sendable (String, String, Int, Data, @escaping @Sendable (Int64, Int64) -> Void) async throws -> Void)? = nil,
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

    nonisolated static func defaultPrecreate(path: String, size: UInt64, blockList: [String], rtype: Int,
                                             contentMD5: String = "", sliceMD5: String = "") async throws -> PrecreateResult {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        return try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            return try client.precreate(path: path, size: size, blockList: blockList, rtype: rtype,
                                        contentMD5: contentMD5, sliceMD5: sliceMD5)
        }.value
    }

    nonisolated static func defaultLocateUpload() async throws -> [String] {
        guard let token = LocalStore.loadToken(), !token.isEmpty else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            return (try? client.locateUpload()) ?? []
        }.value
    }

    nonisolated static func defaultCreateFile(path: String, uploadId: String, size: UInt64, blockList: [String], rtype: Int) async throws {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter())
            try client.createFile(path: path, uploadId: uploadId, size: size, blockList: blockList, rtype: rtype)
        }.value
    }

    nonisolated static func defaultUploaderClosure(session: URLSession?) -> @Sendable (String, String, Int, Data, @escaping @Sendable (Int64, Int64) -> Void) async throws -> Void {
        { path, uploadId, partseq, data, onProgress in
            try await Self.defaultUploader(
                path: path, uploadId: uploadId, partseq: partseq, data: data, session: session,
                onProgress: onProgress)
        }
    }

    nonisolated static func defaultUploader(path: String, uploadId: String, partseq: Int, data: Data, session: URLSession?,
                                            onProgress: (@Sendable (Int64, Int64) -> Void)? = nil) async throws {
        guard let token = LocalStore.loadToken(), !token.isEmpty else {
            throw Fail("尚未授权全盘 API（请到设置页粘贴 access_token）")
        }
        try await Task.detached(priority: .userInitiated) {
            let client = XpanClient(token: token, calls: Counter(), uploadSession: session)
            try await client.superfile2(path: path, uploadId: uploadId, partseq: partseq, data: data,
                                        onProgress: onProgress)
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
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path),
              let size = attrs[.size] as? NSNumber else {
            task.status = .failed
            task.errorMessage = "无法读取本地文件大小：\(name)"
            tasks.append(task)
            return task.id
        }
        task.totalBytes = size.uint64Value
        // 分片大小按文件自动定（照 baidunetgo blockSizeFor），不再由设置指定。
        task.chunkSize = Self.blockSize(for: task.totalBytes)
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
