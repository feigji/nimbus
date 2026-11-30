import SwiftUI

/// 传输页（v7 page-tasks）：绑定 TransferEngine.tasks，分 进行中 / 已完成 / 记录（已取消）三组。
/// 任务卡：文件名、下载蓝/上传绿徽章、已下/总量、进度条、速度、剩余时间、百分比、
/// 暂停/继续、取消；失败态显示失败原因 + 手动重试（保留已下部分续传）。
struct TasksView: View {
    @EnvironmentObject var state: AppState

    private var engine: TransferEngine { state.transferEngine }
    private var uploadEngine: UploadEngine { state.uploadEngine }

    /// 双引擎合并任务列表，按创建时间排序（与单引擎时的追加顺序一致）。
    private var allTasks: [DownloadTask] {
        (engine.tasks + uploadEngine.tasks).sorted { $0.createdAt < $1.createdAt }
    }

    /// 进行中：active / paused / failed（失败可重试，留在进行中组）
    private var activeTasks: [DownloadTask] {
        allTasks.filter { $0.status == .active || $0.status == .paused || $0.status == .failed }
    }

    private var doneTasks: [DownloadTask] {
        allTasks.filter { $0.status == .done }
    }

    private var recordTasks: [DownloadTask] {
        allTasks.filter { $0.status == .cancelled }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "传输")

                // 正在播放（流媒体一期）：本地中转 + IINA 在播的视频；
                // 有在播的才出现，播完点“停止”收掉服务（缓存保留，重播秒开）。
                if !state.streamPlayer.playing.isEmpty {
                    Text("正在播放")
                        .font(.system(size: 11))
                        .tracking(1)
                        .foregroundColor(state.pal.faint)
                        .padding(EdgeInsets(top: 2, leading: 2, bottom: 10, trailing: 0))
                    ForEach(state.streamPlayer.playing) { info in
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(state.pal.tile)
                                        .frame(width: 36, height: 36)
                                    Image(systemName: "play.fill")
                                        .font(.system(size: 14))
                                        .foregroundColor(state.pal.accent)
                                }
                                Text(info.name)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(state.pal.text)
                                    .lineLimit(1)
                                Spacer()
                                Text("已缓存 \(fmtSize(info.cachedBytes)) / \(fmtSize(info.totalBytes))")
                                    .font(.system(size: 12.5))
                                    .foregroundColor(state.pal.faint)
                                    .monospacedDigit()
                                // v0.5.2：显示取数速度（传输页原来没有速度，
                                // 只能看 IINA 转圈时的速度）。不加进度条——
                                // 滑动窗口播放，线性进度条没意义（用户定）。
                                if info.speedBytesPerSec > 0 {
                                    Text("\(fmtSize(UInt64(info.speedBytesPerSec)))/s")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(state.pal.muted)
                                        .monospacedDigit()
                                }
                                SmallButton(title: "停止") {
                                    state.streamPlayer.stop(id: info.id)
                                }
                            }
                            if info.failed, let msg = info.errorMessage, !msg.isEmpty {
                                Text(msg)
                                    .font(.system(size: 12.5))
                                    .foregroundColor(state.pal.danger)
                                    .padding(.top, 8)
                            }
                        }
                        .cardStyle(state.pal, padding: 16)
                        .padding(.bottom, 16)
                    }
                }

                Text("进行中")
                    .font(.system(size: 11))
                    .tracking(1)
                    .foregroundColor(state.pal.faint)
                    .padding(EdgeInsets(top: 2, leading: 2, bottom: 10, trailing: 0))

                if activeTasks.isEmpty {
                    Text("暂无进行中的任务")
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.muted)
                        .padding(EdgeInsets(top: 4, leading: 4, bottom: 22, trailing: 0))
                        .transition(.opacity)
                } else {
                    ForEach(Array(activeTasks.enumerated()), id: \.element.id) { i, task in
                        TaskCard(task: task)
                            .transition(.opacity.combined(with: .offset(y: 6)))
                            .animation(.easeOut(duration: 0.32).delay(Double(i) * 0.03),
                                       value: allTasks)
                    }
                }

                Text("已完成")
                    .font(.system(size: 11))
                    .tracking(1)
                    .foregroundColor(state.pal.faint)
                    .padding(EdgeInsets(top: 8, leading: 2, bottom: 10, trailing: 0))
                if doneTasks.isEmpty {
                    Text("还没有已完成的任务")
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.muted)
                        .padding(EdgeInsets(top: 4, leading: 4, bottom: 22, trailing: 0))
                        .transition(.opacity)
                } else {
                    ForEach(Array(doneTasks.enumerated()), id: \.element.id) { i, task in
                        DoneTaskCard(task: task)
                            .transition(.opacity.combined(with: .offset(y: 6)))
                            .animation(.easeOut(duration: 0.32).delay(Double(i) * 0.03),
                                       value: allTasks)
                    }
                }

                // 记录标题：高度展开 + 淡入 + 轻微下移落定（v7 #records-head）
                if !recordTasks.isEmpty {
                    Text("记录")
                        .font(.system(size: 11))
                        .tracking(1)
                        .foregroundColor(state.pal.faint)
                        .frame(height: 36, alignment: .bottom)
                        .padding(EdgeInsets(top: 8, leading: 2, bottom: 10, trailing: 0))
                        .transition(.opacity.combined(with: .offset(y: -5)))
                    ForEach(Array(recordTasks.enumerated()), id: \.element.id) { i, task in
                        RecordTaskCard(task: task)
                            .transition(.opacity.combined(with: .offset(y: 6)))
                            .animation(.easeOut(duration: 0.32).delay(Double(i) * 0.03),
                                       value: allTasks)
                    }
                }
            }
            // 各页整体往上提：内容区顶部内边距 22→10（左右 24、下边 24 不变）。
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
        }
        .animation(.easeOut(duration: 0.3), value: allTasks.isEmpty)
        .animation(.easeOut(duration: 0.3), value: recordTasks.isEmpty)
    }
}

// ---------------------------------------------------------------------------
// 进行中任务卡
// ---------------------------------------------------------------------------

struct TaskCard: View {
    @EnvironmentObject var state: AppState
    let task: DownloadTask

    private var engine: TransferEngine { state.transferEngine }
    private var uploadEngine: UploadEngine { state.uploadEngine }
    /// 上传任务走上传引擎，下载任务走下载引擎；所有按钮操作都经此分发，
    /// 不要直接调 engine / uploadEngine（调错引擎会静默无操作——
    /// 另一引擎的 tasks 里没有这个 id，firstIndex 查不到即直接返回）。
    private var isUpload: Bool { task.direction == .upload }
    private func pauseTask() { isUpload ? uploadEngine.pause(id: task.id) : engine.pause(id: task.id) }
    private func resumeTask() { isUpload ? uploadEngine.resume(id: task.id) : engine.resume(id: task.id) }
    private func retryTask() { isUpload ? uploadEngine.retry(id: task.id) : engine.retry(id: task.id) }
    private func cancelTask() { isUpload ? uploadEngine.cancel(id: task.id) : engine.cancel(id: task.id) }

    private var isFailed: Bool { task.status == .failed }
    private var isPaused: Bool { task.status == .paused }
    /// active 但未占槽位 = 排队中（速度 0）；按方向查对应引擎的运行槽位。
    private var isQueued: Bool {
        task.status == .active
            && !(isUpload ? uploadEngine.isRunning(id: task.id) : engine.isRunning(id: task.id))
    }

    private var statusText: String {
        if isFailed { return isUpload ? "上传失败" : "下载失败" }
        if isPaused { return "已暂停" }
        if isQueued { return "排队等待" }
        if isUpload { return "上传中" }
        return task.statusText
    }

    private var barColors: [Color] {
        if isFailed { return [Palette.rgba(255, 107, 98), Palette.rgba(224, 62, 52)] }
        if isPaused { return [Palette.rgba(160, 160, 175), Palette.rgba(120, 120, 135)] }
        if task.direction == .upload {
            return [Palette.rgba(61, 220, 132), Palette.rgba(31, 174, 95)]
        }
        return [Palette.rgba(87, 182, 255), Palette.rgba(47, 123, 255)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(state.pal.tile)
                        .frame(width: 36, height: 36)
                    FileGlyph(entry: FileEntry(name: task.name, path: task.remotePath),
                              size: 18)
                }
                Text(task.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .lineLimit(1)
                DirectionBadge(direction: task.direction)
                Spacer()
                Text("\(task.formattedDoneSize) / \(task.formattedSize)")
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.faint)
                    .monospacedDigit()
            }

            // 进度条 9px（宽动画 .3s）
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.rgba(255, 255, 255, 30))
                    Capsule()
                        .fill(LinearGradient(colors: barColors,
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * CGFloat(task.progress))
                }
            }
            .frame(height: 9)
            .padding(.top, 12)
            .animation(.easeOut(duration: 0.3), value: task.progress)

            HStack(spacing: 14) {
                Text(statusText)
                    .font(.system(size: 12.5))
                    .foregroundColor(isFailed ? state.pal.danger : state.pal.muted)
                Text(isPaused || isQueued ? "—" : task.formattedSpeed)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.accent)
                    .monospacedDigit()
                Text(isPaused || isQueued ? "—" : task.formattedETA)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.muted)
                    .monospacedDigit()
                Spacer()
                Text(task.percentText)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .monospacedDigit()
                HStack(spacing: 8) {
                    if isFailed {
                        SmallButton(title: "重试") { retryTask() }
                    } else if isPaused {
                        SmallButton(title: "继续") { resumeTask() }
                    } else {
                        SmallButton(title: "暂停") { pauseTask() }
                    }
                    SmallButton(title: "取消") { cancelTask() }
                }
            }
            .padding(.top, 10)

            // 失败态：只显示失败原因（报错提示）；重试按钮在上方。
            if isFailed, let msg = task.errorMessage, !msg.isEmpty {
                Text(msg)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.danger)
                    .padding(.top, 8)
            }
        }
        .cardStyle(state.pal, padding: 16)
        .padding(.bottom, 16)
    }
}

/// 下载蓝 / 上传绿徽章
struct DirectionBadge: View {
    let direction: DownloadDirection

    var body: some View {
        let isDown = direction == .download
        Text(isDown ? "↓ 下载" : "↑ 上传")
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(isDown ? Palette.rgba(87, 182, 255) : Palette.rgba(61, 220, 132))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(isDown
                ? Palette.rgba(47, 123, 255, 36)
                : Palette.rgba(46, 204, 113, 36)))
    }
}

// ---------------------------------------------------------------------------
// 已完成任务卡
// ---------------------------------------------------------------------------

struct DoneTaskCard: View {
    @EnvironmentObject var state: AppState
    let task: DownloadTask

    private var engine: TransferEngine { state.transferEngine }
    private var uploadEngine: UploadEngine { state.uploadEngine }
    /// 清除只调 removeTask，但也要按方向分发到对应引擎。
    private func removeTask() {
        task.direction == .upload ? uploadEngine.removeTask(id: task.id)
                                  : engine.removeTask(id: task.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(state.pal.tile)
                        .frame(width: 36, height: 36)
                    FileGlyph(entry: FileEntry(name: task.name, path: task.remotePath),
                              size: 18)
                }
                Text(task.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .lineLimit(1)
                DirectionBadge(direction: task.direction)
                Spacer()
                Text(task.formattedSize)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.faint)
                    .monospacedDigit()
                SmallButton(title: "清除") { removeTask() }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.rgba(255, 255, 255, 30))
                    Capsule()
                        .fill(LinearGradient(
                            colors: [Palette.rgba(61, 220, 132), Palette.rgba(46, 204, 113)],
                            startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width)
                }
            }
            .frame(height: 9)
            .padding(.top, 12)
            HStack(spacing: 14) {
                Text("已完成")
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.green)
                Text(fmtTimeShort(Int64(task.createdAt.timeIntervalSince1970)))
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.muted)
                Spacer()
                Text("100%")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .monospacedDigit()
            }
            .padding(.top, 10)
        }
        .cardStyle(state.pal, padding: 16)
        .padding(.bottom, 16)
    }
}

// ---------------------------------------------------------------------------
// 记录（已取消）任务卡
// ---------------------------------------------------------------------------

struct RecordTaskCard: View {
    @EnvironmentObject var state: AppState
    let task: DownloadTask

    private var engine: TransferEngine { state.transferEngine }
    private var uploadEngine: UploadEngine { state.uploadEngine }
    private var isUpload: Bool { task.direction == .upload }
    private func removeTask() {
        isUpload ? uploadEngine.removeTask(id: task.id) : engine.removeTask(id: task.id)
    }
    private func retryTask() {
        isUpload ? uploadEngine.retry(id: task.id) : engine.retry(id: task.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(state.pal.tile)
                        .frame(width: 36, height: 36)
                    FileGlyph(entry: FileEntry(name: task.name, path: task.remotePath),
                              size: 18)
                }
                Text(task.name)
                    .font(.system(size: 14))
                    .foregroundColor(state.pal.text)
                    .lineLimit(1)
                DirectionBadge(direction: task.direction)
                Spacer()
                Text(task.formattedSize)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.faint)
                    .monospacedDigit()
                SmallButton(title: "清除") { removeTask() }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Palette.rgba(255, 255, 255, 30))
                    Capsule()
                        .fill(Palette.rgba(160, 160, 175))
                        .frame(width: geo.size.width * CGFloat(task.progress))
                }
            }
            .frame(height: 9)
            .padding(.top, 12)
            HStack(spacing: 14) {
                Text("已取消")
                    .font(.system(size: 12.5))
                    .foregroundColor(Palette.rgba(255, 122, 112))
                Text(fmtTimeShort(Int64(task.createdAt.timeIntervalSince1970)))
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.muted)
                Text("停在 \(task.percentText)")
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.muted)
                    .monospacedDigit()
                Spacer()
                // 已取消的任务只能从头开始；重试即重新下载 / 重新上传
                SmallButton(title: isUpload ? "重新上传" : "重新下载") { retryTask() }
            }
            .padding(.top, 10)
        }
        .cardStyle(state.pal, padding: 16)
        .padding(.bottom, 16)
        .opacity(0.85)
    }
}
