import SwiftUI

struct PerfView: View {
    @EnvironmentObject var state: AppState

    /// 悬停动画（hoverLift，见 Theme.swift：上浮 −2px + 阴影 + .easeOut 0.18）：
    /// 三张统计卡共用一个 id（同一时间只可能悬停一张），KV 卡单独一个 Bool；
    /// 可点击与不可点击的卡片用同一套强度。
    @State private var hoveredStat: Int? = nil
    @State private var hoveredKV = false

    private var engine: TransferEngine { state.transferEngine }

    /// 传输引擎是否正在跑任务（真实状态，非伪造进程数据）
    private var transferRunning: Bool {
        engine.tasks.contains { $0.status == .active && engine.isRunning(id: $0.id) }
    }

    private var transferActiveCount: Int {
        engine.tasks.filter { $0.status == .active || $0.status == .paused }.count
    }

    private var transferDoneCount: Int {
        engine.tasks.filter { $0.status == .done }.count
    }

    private var uploadEngine: UploadEngine { state.uploadEngine }

    /// 上传引擎是否正在跑任务（真实状态，非伪造进程数据）
    private var uploadRunning: Bool {
        uploadEngine.tasks.contains { $0.status == .active && uploadEngine.isRunning(id: $0.id) }
    }

    private var uploadActiveCount: Int {
        uploadEngine.tasks.filter { $0.status == .active || $0.status == .paused }.count
    }

    private var uptimeText: String {
        fmtDuration(state.tick.timeIntervalSince(state.bootTime))
    }

    private var panSouEngine: PanSouEngine { state.panSouEngine }

    /// PanSou 子进程状态（真实状态，非伪造进程数据）：只在搜索页第一次用时
    /// 启动，闲置约 10 分钟自动停掉；CPU/内存是每 5 秒对真实 PID 的 ps 采样。
    private var panSouStatus: String {
        switch panSouEngine.status {
        case .running: return "运行中"
        case .starting: return "启动中"
        case .failed: return "启动失败"
        case .stopped, .notStarted: return "未启动"
        }
    }

    private var panSouUptimeText: String {
        guard let up = panSouEngine.uptime else { return "—" }
        return fmtDuration(up)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "性能")

                // 三张卡等高：照设计稿 .grid3 align-items:stretch + .card height:100%；
                // 旧版三张卡内容高低不一（第三张只有两行字），HStack 默认居中对齐，
                // 看起来参差不齐。改成顶部对齐 + 每张卡 maxHeight:.infinity
                //（写在 .cardStyle 前面，见 DashboardView 注释），都撑到同行最高。
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("CPU 占用")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        SmoothNumberText(value: state.perfCPU,
                                         format: { String(format: "%.1f%%", $0) })
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(state.pal.text)
                            .padding(.top, 4)
                            .animation(.easeOut(duration: 0.6), value: state.perfCPU)
                        SmoothSparkline(values: state.perfCPUHist, maxV: 100)
                            .padding(.top, 12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .cardStyle(state.pal, padding: 16)
                    .contentShape(Rectangle())
                    .onHover { hoveredStat = $0 ? 0 : nil }
                    .hoverLift(hoveredStat == 0)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("内存占用")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        SmoothNumberText(value: state.perfMemMB,
                                         format: { String(format: "%.0f MB", $0) })
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(state.pal.text)
                            .padding(.top, 4)
                            .animation(.easeOut(duration: 0.6), value: state.perfMemMB)
                        SmoothSparkline(values: state.perfMemHist,
                                        maxV: (state.perfMemHist.max() ?? 1) * 1.2)
                            .padding(.top, 12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .cardStyle(state.pal, padding: 16)
                    .contentShape(Rectangle())
                    .onHover { hoveredStat = $0 ? 1 : nil }
                    .hoverLift(hoveredStat == 1)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("bdpan 引擎")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        Text(state.busy == nil ? "空闲待命" : "运行中")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(state.pal.text)
                            .padding(.top, 8)
                        Text(state.busy == nil ? "仅在操作时唤起，平时不占资源" : "正在执行：\(state.busy ?? "")")
                            .font(.system(size: 12.5))
                            .foregroundColor(state.pal.muted)
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .cardStyle(state.pal, padding: 16)
                    .contentShape(Rectangle())
                    .onHover { hoveredStat = $0 ? 2 : nil }
                    .hoverLift(hoveredStat == 2)
                }

                // 子进程明细：五个逻辑引擎。传输/上传引擎不常驻独立进程，
                // 其内存/CPU 记在主进程内，不伪造 OS 进程数据；只列真实调用计数与运行状态。
                // PanSou 是真的独立子进程（只在搜索页第一次用时启动），
                // 内存/CPU 是对真实 PID 的 ps 采样（每 5 秒），不是编的。
                // bdpan 行：转存、列目录等操作时活着的 bdpan 子进程，内存是
                // AppState 每 1.2 秒用 libproc 读到的真实 RSS；没活着时显示“—”。
                // 最末一行“全部进程合计”= 主进程 phys_footprint + 全部子进程 RSS，
                // 共享内存不重复计（子进程读不到 phys_footprint，见 AppState
                // sampleChildrenMemory 的注释）。
                VStack(alignment: .leading, spacing: 0) {
                    Text("子进程明细")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(state.pal.text)
                        .padding(.bottom, 8)
                    EngineRow(header: true, name: "进程", role: "角色", status: "状态",
                              mem: "内存", cpu: "CPU", calls: "本次调用", uptime: "累计运行时长",
                              pal: state.pal)
                    EngineRow(name: "Nimbus 主进程", role: "界面渲染、窗口与交互", status: "运行中",
                              mem: String(format: "%.0f MB", state.perfMemMB),
                              cpu: String(format: "%.1f%%", state.perfCPU),
                              calls: "—", uptime: uptimeText, pal: state.pal)
                    EngineRow(name: "传输引擎", role: "下载任务（进程内）",
                              status: transferRunning ? "运行中" : "空闲待命",
                              mem: "—", cpu: "—",
                              calls: "\(engine.tasks.count) 个任务",
                              uptime: uptimeText, pal: state.pal)
                    EngineRow(name: "上传引擎", role: "上传任务（进程内）",
                              status: uploadRunning ? "运行中" : "空闲待命",
                              mem: "—", cpu: "—",
                              // 进行中为 0 时不带 trailing 的“·”，不再显示成“1 个任务 ·…”；
                              // 文案已缩短（“共 N 个 · M 进行中”），配合加宽的 calls 列完整显示。
                              calls: uploadActiveCount > 0
                                ? "共 \(uploadEngine.tasks.count) 个 · \(uploadActiveCount) 进行中"
                                : "共 \(uploadEngine.tasks.count) 个",
                              uptime: uptimeText, pal: state.pal)
                    EngineRow(name: "bdpan 引擎", role: "文件浏览、转存与分享",
                              status: state.busy == nil ? "空闲待命" : "运行中",
                              mem: state.bdpanChildMemMB.map { String(format: "%.0f MB", $0) } ?? "—",
                              cpu: "—",
                              calls: "\(state.bdCalls) 次", uptime: "—", pal: state.pal)
                    EngineRow(name: "PanSou 搜索服务", role: "搜索（独立子进程）",
                              status: panSouStatus,
                              mem: panSouEngine.isRunning
                                ? String(format: "%.0f MB", panSouEngine.memMB) : "—",
                              cpu: panSouEngine.isRunning
                                ? String(format: "%.1f%%", panSouEngine.cpuPercent) : "—",
                              calls: "\(panSouEngine.searchCalls) 次搜索",
                              uptime: panSouUptimeText, pal: state.pal)
                    EngineRow(name: "全部进程合计", role: "主进程 + 全部子进程",
                              status: "—",
                              mem: String(format: "%.0f MB", state.perfTotalMemMB),
                              cpu: "—", calls: "—", uptime: "—", pal: state.pal)
                }
                .cardStyle(state.pal, padding: 20)
                .padding(.top, 16)

                VStack(spacing: 0) {
                    KVRow(key: "界面进程内存", value: String(format: "%.0f MB", state.perfMemMB))
                    KVRow(key: "本次运行调用 bdpan 次数", value: "\(state.bdCalls) 次")
                    KVRow(key: "本次运行全盘 API 请求", value: "\(state.apiCalls) 次")
                    KVRow(key: "PanSou 搜索服务",
                          value: panSouEngine.isRunning
                            ? "运行中 · 端口 \(panSouEngine.port ?? 0) · \(panSouEngine.searchCalls) 次搜索"
                            : panSouStatus)
                    KVRow(key: "传输引擎任务",
                          value: "\(transferActiveCount) 进行中 · \(transferDoneCount) 已完成 · 共 \(engine.tasks.count) 个")
                    KVRow(key: "本次运行已持续", value: uptimeText)
                }
                .cardStyle(state.pal, padding: 20)
                .contentShape(Rectangle())
                .onHover { hoveredKV = $0 }
                .hoverLift(hoveredKV)
                .padding(.top, 16)
            }
            // 各页整体往上提：内容区顶部内边距 22→10（左右 24、下边 24 不变）。
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
        }
    }
}

/// 数字平滑显示：值变化时用 Animatable 在 0.6 秒内缓动收敛到目标值，不整块跳变。
struct SmoothNumberText: View, Animatable {
    var value: Double
    var format: (Double) -> String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(format(value))
            .monospacedDigit()
    }
}

private struct EngineRow: View {
    /// 行悬停态（本 struct 只在 PerfView 用，@State 放行内即可）；
    /// 表头行（header）不加悬停。
    @State private var hovered = false
    var header = false
    let name: String
    let role: String
    let status: String
    let mem: String
    let cpu: String
    let calls: String
    let uptime: String
    let pal: Palette

    // 列宽按最小窗口 980 算过：内容区 980−216（侧边栏）−48（页边距）−40（卡片内边距）
    // = 676；固定列 100+68+56+48+140+80 = 492，间距 8×6 = 48，角色列剩 136，
    // 最长的角色文案“文件浏览、转存与分享”（10 字 ≈125pt）能完整显示；
    // calls 列 140 能放下“共 12 个 · 3 进行中”（≈135pt），不再截成“1 个任务 ·…”。
    var body: some View {
        HStack(spacing: 8) {
            Text(name)
                .font(.system(size: 13, weight: header ? .semibold : .regular))
                .foregroundColor(header ? pal.faint : pal.text)
                .frame(width: 100, alignment: .leading)
                .lineLimit(1)
            Text(role)
                .font(.system(size: 12.5))
                .foregroundColor(header ? pal.faint : pal.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(1)
            HStack(spacing: 4) {
                Circle()
                    .fill(status == "运行中" ? pal.green : pal.gold)
                    .frame(width: 7, height: 7)
                Text(status)
                    .font(.system(size: 12.5))
                    .foregroundColor(header ? pal.faint : pal.text)
            }
            .frame(width: 68, alignment: .leading)
            Text(mem)
                .font(.system(size: 12.5))
                .foregroundColor(header ? pal.faint : pal.text)
                .frame(width: 56, alignment: .trailing)
                .monospacedDigit()
            Text(cpu)
                .font(.system(size: 12.5))
                .foregroundColor(header ? pal.faint : pal.text)
                .frame(width: 48, alignment: .trailing)
                .monospacedDigit()
            Text(calls)
                .font(.system(size: 12.5))
                .foregroundColor(header ? pal.faint : pal.text)
                .frame(width: 140, alignment: .trailing)
                .lineLimit(1)
            Text(uptime)
                .font(.system(size: 12.5))
                .foregroundColor(header ? pal.faint : pal.text)
                .frame(width: 80, alignment: .trailing)
                .monospacedDigit()
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .hoverLift(!header && hovered)
    }
}

/// 平滑曲线（Catmull-Rom 转贝塞尔 + 渐变面积填充），最近样本靠右。
/// 不再是竖条图。
struct SmoothSparkline: View {
    @EnvironmentObject var state: AppState
    let values: [Double]
    let maxV: Double

    private func points(in size: CGSize) -> [CGPoint] {
        let n = 40
        let vals = Array(values.suffix(n))
        guard !vals.isEmpty else { return [] }
        // 不足 40 点时左端补齐（从左侧进入），保持最近样本靠右。
        let padded = Array(repeating: vals.first!, count: max(0, n - vals.count)) + vals
        return padded.enumerated().map { (i, v) in
            let x = size.width * CGFloat(i) / CGFloat(n - 1)
            let frac = maxV > 0 ? min(max(v / maxV, 0.03), 1) : 0.03
            return CGPoint(x: x, y: size.height * (1 - CGFloat(frac)))
        }
    }

    /// Catmull-Rom 样条 → 三次贝塞尔路径
    private func smoothPath(_ pts: [CGPoint], in size: CGSize) -> Path {
        var path = Path()
        guard pts.count >= 2 else { return path }
        path.move(to: pts[0])
        if pts.count == 2 {
            path.addLine(to: pts[1])
            return path
        }
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)]
            let p1 = pts[i]
            let p2 = pts[i + 1]
            let p3 = pts[min(i + 2, pts.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        return path
    }

    /// 面积填充路径：把线条向下封到底边。单独算成 Path，
    /// 不要把 addLine/closeSubpath 这类返回 Void 的 mutating
    /// 语句写进 ViewBuilder（type '()' cannot conform to 'View'）。
    private func areaPath(from line: Path, in size: CGSize) -> Path {
        var area = line
        area.addLine(to: CGPoint(x: size.width, y: size.height))
        area.addLine(to: CGPoint(x: 0, y: size.height))
        area.closeSubpath()
        return area
    }

    var body: some View {
        GeometryReader { geo in
            let pts = points(in: geo.size)
            if pts.count >= 2 {
                let line = smoothPath(pts, in: geo.size)
                areaPath(from: line, in: geo.size)
                    .fill(LinearGradient(
                        colors: [state.pal.accent.opacity(0.25), state.pal.accent.opacity(0.02)],
                        startPoint: .top, endPoint: .bottom))
                line.stroke(state.pal.accent, lineWidth: 1.8)
            }
        }
        .frame(height: 44)
    }
}
