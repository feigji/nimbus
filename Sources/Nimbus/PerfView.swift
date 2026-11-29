import SwiftUI

struct PerfView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "性能", sub: "Nimbus 自己的资源占用 · 每秒刷新")

                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("CPU 占用")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        Text(String(format: "%.1f%%", state.perfCPU))
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(state.pal.text)
                            .padding(.top, 4)
                        Sparkline(values: state.perfCPUHist, maxV: 100)
                            .padding(.top, 12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle(state.pal, padding: 16)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("内存占用")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        Text(String(format: "%.0f MB", state.perfMemMB))
                            .font(.system(size: 30, weight: .bold))
                            .foregroundColor(state.pal.text)
                            .padding(.top, 4)
                        Sparkline(values: state.perfMemHist,
                                  maxV: (state.perfMemHist.max() ?? 1) * 1.2)
                            .padding(.top, 12)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle(state.pal, padding: 16)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("bdpan 引擎")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        Text("空闲待命")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundColor(state.pal.text)
                            .padding(.top, 8)
                        Text("仅在操作时唤起，平时不占资源")
                            .font(.system(size: 12.5))
                            .foregroundColor(state.pal.muted)
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle(state.pal, padding: 16)
                }

                VStack(spacing: 0) {
                    KVRow(key: "界面进程内存", value: String(format: "%.0f MB", state.perfMemMB))
                    KVRow(key: "本次运行调用 bdpan 次数", value: "\(state.bdCalls) 次")
                    KVRow(key: "本次运行全盘 API 请求", value: "\(state.apiCalls) 次")
                    KVRow(key: "本次运行已持续",
                          value: String(format: "%.0f 秒", state.tick.timeIntervalSince(state.bootTime)))
                    KVRow(key: "应用启动耗时（进程）",
                          value: String(format: "%.1f 秒", state.tick.timeIntervalSince(state.bootTime)))
                }
                .cardStyle(state.pal, padding: 20)
                .padding(.top, 14)
            }
            .padding(EdgeInsets(top: 22, leading: 24, bottom: 24, trailing: 24))
        }
    }
}

/// 小折线（竖条版，与 Rust 版 sparkline 一致：最近样本靠右）
struct Sparkline: View {
    @EnvironmentObject var state: AppState
    let values: [Double]
    let maxV: Double

    var body: some View {
        GeometryReader { geo in
            let n = max(values.count, 1)
            let bw = geo.size.width / 40.0
            ZStack(alignment: .bottomTrailing) {
                ForEach(Array(values.enumerated()), id: \.offset) { (i, v) in
                    let frac = maxV > 0 ? min(max(v / maxV, 0.03), 1) : 0.03
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(state.pal.accent)
                        .frame(width: max(bw - 3, 1), height: geo.size.height * CGFloat(frac))
                        .offset(x: -CGFloat(n - 1 - i) * bw)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .frame(height: 44)
    }
}
