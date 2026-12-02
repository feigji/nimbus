import SwiftUI
import AppKit

struct FilesView: View {
    @EnvironmentObject var state: AppState
    /// 当前悬停的分类芯片（fChip 码），nil = 无悬停。
    @State private var hoveredChip: Int64? = nil

    private let chips: [(Int64, String)] = [(-1, "全部"), (3, "图片"), (1, "视频"), (4, "文档"), (5, "压缩包")]

    /// 当前列表里真实可见的选中（fSelected 可能含已不在列表里的旧 path，
    /// 例如切 chip / 搜索过滤 / 列表刷新后；操作条计数与显隐一律以它为准，
    /// 不直接用 fSelected.count）。
    private var visibleSelected: [FileEntry] { state.selectedEntries() }

    /// 清掉 fSelected 里不在当前过滤后列表里的旧 path（任务 12a 的确切 bug：
    /// 切 chip、改搜索词、刷新列表都会换 filteredItems，但原来没人清
    /// fSelected，操作条会显示一个数、行上却一个都没选中）。
    private func pruneStaleSelection() {
        let valid = Set(state.filteredItems().map { $0.path })
        let pruned = state.fSelected.intersection(valid)
        if pruned != state.fSelected {
            state.fSelected = pruned
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                if !state.hasToken {
                    HStack(spacing: 10) {
                        Text("未授权全盘 API：当前仅显示 bdpan 区文件。")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.gold)
                        Spacer()
                        SmallButton(title: "去设置授权") { state.page = .settings }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Palette.rgba(255, 190, 60, 26)))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Palette.rgba(255, 190, 60, 60), lineWidth: 1))
                    .padding(.bottom, 12)
                }

                // 分类 chips + 计数
                HStack(spacing: 8) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                        let (code, lab) = chip
                        let on = state.fChip == code
                        let hovered = hoveredChip == code
                        Button {
                            state.fChip = code
                        } label: {
                            Text(lab)
                                .font(.system(size: 13))
                                .foregroundColor(on ? .white : state.pal.muted)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(on ? state.pal.accent
                                    : (hovered ? state.pal.hoverBg : state.pal.segBg)))
                        }
                        .buttonStyle(.plain)
                        .onHover { hoveredChip = $0 ? code : nil }
                    }
                    Spacer()
                    SmallIconButton(systemImage: "arrow.clockwise", help: "刷新") { state.refreshFiles() }
                    Text("\(state.filteredItems().count) 个项目 · \(state.tokenMode() ? "全盘" : "bdpan 区")")
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                }
                .padding(.bottom, 12)

                if !state.fLoaded && state.busy != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在加载…")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                    }
                    .padding(.bottom, 8)
                }
                if !state.fMsg.isEmpty {
                    Text(state.fMsg)
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.danger)
                        .padding(.bottom, 8)
                }
                if state.fLoaded && state.filteredItems().isEmpty {
                    // 空文件夹：居中图标 + 英文（2026-11-29 用户反馈：不要一行中文小字
                    // “这里是空的。”，改成图标加英文居中展示）。
                    VStack(spacing: 10) {
                        Image(systemName: "folder")
                            .font(.system(size: 56, weight: .light))
                            .foregroundColor(state.pal.faint)
                        Text("No Files")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(state.pal.text)
                        Text("This folder is empty")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                    }
                    .frame(maxWidth: .infinity, minHeight: 380)
                }

                // 列表 / 网格占满整宽（设计稿 .files-wrap 只有 .files-main，无右栏；
                // 任务 5：InspectorView / MultiInspectorView 已删，详情走 DetailModalView）
                Group {
                    if state.fGrid {
                        FilesGridView()
                            // macOS 13：.scale(0.99) 无标签写法只能解析到
                            // macOS 14 的新 Transition 协议，改成纯 .opacity
                            // 交叉淡入（0.99 缩放肉眼不可见，不损失效果）。
                            .transition(.opacity)
                    } else {
                        FilesListView()
                            // 同上：macOS 13 用纯 .opacity，不用 .scale(0.99)。
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity)
                .id(state.fCur)
                .transition(.asymmetric(
                    insertion: .move(edge: state.fNavDir >= 0 ? .trailing : .leading)
                        .combined(with: .opacity),
                    removal: .move(edge: state.fNavDir >= 0 ? .leading : .trailing)
                        .combined(with: .opacity)))
                .animation(.easeInOut(duration: 0.2), value: state.fGrid)
                .animation(.easeOut(duration: 0.26), value: state.fCur)
                .frame(maxHeight: .infinity)
                .padding(.bottom, visibleSelected.isEmpty ? 0 : 64)
            }
            // 内容区顶部内边距 22→10（2026-11-29：顶部留白太大，收紧；
            // 左右 24、下边 18 不变）。
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 18, trailing: 24))
            .onAppear { pruneStaleSelection() }
            .onChange(of: state.fItems) { _ in pruneStaleSelection() }
            .onChange(of: state.fChip) { _ in pruneStaleSelection() }
            .onChange(of: state.fSearch) { _ in pruneStaleSelection() }
            .onChange(of: state.fSearching) { _ in pruneStaleSelection() }

            // 底部液态玻璃操作条：选中后浮出（v7 glassbar）
            if !visibleSelected.isEmpty {
                GlassActionBar()
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.22), value: visibleSelected.isEmpty)
    }
}

/// Shift 是否正按着（单击时读当前修饰键，照 v7 onItemClick 的 shiftKey）
func shiftHeld() -> Bool {
    NSEvent.modifierFlags.contains(.shift)
}

/// 读正文入口（任务 C）：bdpan 区文件（path 以 /apps/bdpan/ 开头且 fsid 非空）
/// 走原来的 getContent 流程（contentModal.open + send(.getContent)）；
/// 其余单选文件走全盘 readContentFullDisk（AppState 上的方法，另一组加，
/// 它自己弹 contentModal 并填文本，这里不再重复开弹窗）。
/// @MainActor：函数内读写 state.contentModal、调 state.send / readContentFullDisk，
/// 三者都是 @MainActor AppState 的成员；自由函数默认 nonisolated，CI 报
/// "main actor-isolated property/method can not be mutated/called from a
/// nonisolated context"。调用点都在 View 的 Button 动作里（已是 MainActor
/// 上下文），加标注不改行为、不用改调用点。
@MainActor
func readContent(entry: FileEntry, state: AppState) {
    guard !entry.isDir else { return }
    if entry.path.hasPrefix("/apps/bdpan/") && !entry.fsid.isEmpty {
        state.contentModal.open = true
        state.contentModal.title = entry.name
        state.contentModal.text = nil
        state.send(.getContent(fsid: entry.fsid), "正在读取正文")
    } else {
        state.readContentFullDisk(entry: entry)
    }
}

// ---------------------------------------------------------------------------
// 底部液态玻璃操作条
// ---------------------------------------------------------------------------

struct GlassBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .withinWindow
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// 分享图标：按设计稿 index-v7.html:387（与 732 行 CI.share 同款）
/// 原样画的三圆点连线，不用 SF Symbol 的 square.and.arrow.up。
/// viewBox 0 0 24 24，stroke=currentColor，stroke-width=2，
/// stroke-linecap=round；圆 (6,12,r2.6)、(17.5,5.5,r2.6)、
/// (17.5,18.5,r2.6)；连线 M8.3 10.8l7-4 与 M8.3 13.2l7 4。
/// 按 size/24 缩放绘制，默认 15pt，与操作条其他图标同一尺寸、
/// 同一描边风格、同一颜色（用前景色描边）。
struct ShareIconView: View {
    var size: CGFloat = 15

    var body: some View {
        let s = size / 24
        ZStack {
            Path { p in
                p.move(to: CGPoint(x: 8.3 * s, y: 10.8 * s))
                p.addLine(to: CGPoint(x: 15.3 * s, y: 6.8 * s))
                p.move(to: CGPoint(x: 8.3 * s, y: 13.2 * s))
                p.addLine(to: CGPoint(x: 15.3 * s, y: 17.2 * s))
            }
            .stroke(style: StrokeStyle(lineWidth: 2 * s, lineCap: .round))
            Circle()
                .stroke(lineWidth: 2 * s)
                .frame(width: 5.2 * s, height: 5.2 * s)
                .position(x: 6 * s, y: 12 * s)
            Circle()
                .stroke(lineWidth: 2 * s)
                .frame(width: 5.2 * s, height: 5.2 * s)
                .position(x: 17.5 * s, y: 5.5 * s)
            Circle()
                .stroke(lineWidth: 2 * s)
                .frame(width: 5.2 * s, height: 5.2 * s)
                .position(x: 17.5 * s, y: 18.5 * s)
        }
        .frame(width: size, height: size)
    }
}

struct GlassActionBar: View {
    @EnvironmentObject var state: AppState
    /// 当前悬停的操作条按钮（标题），nil = 无悬停。
    @State private var hoveredButton: String? = nil
    @State private var closeHovered = false

    /// 以当前列表里真实可见的选中为准（不用 fSelected.count，见 FilesView.pruneStaleSelection）。
    private var single: Bool { state.selectedEntries().count == 1 }

    /// 玻璃版圆角：深色、浅色回到 v0.5.4 的胶囊 999（用户 2026-12-02
    /// 20:29、20:31 点名要黑白操作条都用 v0.5.4 的样子）；透明主题保持圆角 20。
    private var barRadius: CGFloat { state.theme == .transparent ? 20 : 999 }

    /// v0.5.8 手调玻璃（用户 2026-12-01 10:40 点选确认：周围 0px、弹窗
    /// 12% / 20px、饱和 100%）：白底 12% 平铺 + 顶部亮面；自身模糊
    /// 20px，用最接近的原生 material（thinMaterial，约 22px，贴近
    /// 20px 目标），饱和 100% 只作用在模糊层上、不动文字。v0.5.9 起
    /// 透明主题改用苹果原生 Liquid Glass（.glassEffect），v0.5.10 起
    /// 三个主题都用原生玻璃（.clear）；v0.5.11 起深色、浅色改用 .regular、
    /// 透明主题仍用 .clear（纯色底上 .clear 没颜色可透、不像玻璃）。
    /// 这套手调参数现在只在 macOS 26 以下回退时用。
    private var tunedFill: Color { Color.white.opacity(0.12) }
    /// 玻璃版描边：1px 半透明亮边，上边最亮、往下渐暗，三个主题统一。
    private var tunedBorderColors: [Color] {
        [Color.white.opacity(0.90), Color.white.opacity(0.50), Color.white.opacity(0.30)]
    }

    /// 玻璃版阴影：很轻，三个主题统一（深色稍重一档）。
    private var shadowOpacity: Double {
        return state.dark ? 0.20 : 0.10
    }
    private var shadowRadius: CGFloat {
        return state.dark ? 14 : 12
    }
    private var shadowY: CGFloat {
        return state.dark ? 6 : 5
    }

    var body: some View {
        // 设计稿 .glassbar 的 CSS 尺寸是底线（gap 2px、内边距 8/20/8/10、
        // 按钮 7/11、竖线高 20、关闭钮 28×28）；截图里条子显得太紧凑，
        // 各项统一放大一档：间距 2→8、内边距 12/24/12/14、按钮 10/14、
        // 竖线高 24、关闭钮 32×32。
        let bar = HStack(spacing: 8) {
            Text("已选 \(state.selectedEntries().count) 项")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(state.dark ? .white : state.pal.text)
                .shadow(color: state.dark ? .black.opacity(0.45) : .clear, radius: 4, y: 1)
                .padding(.trailing, 4)
            gbDivider
            gbButton("下载", "arrow.down") { state.downloadSelected() }
            gbShareButton()
            // 用 IINA 播放：只在单选一个视频文件时出现。v0.5.2 单视频：
            // 开新视频自动关旧的，不再有“播满”变灰，按钮一直可点。
            if single, let e = state.selectedEntry(),
               classify(name: e.name, category: e.category, isDir: false) == 1 {
                gbButton("IINA", "play.fill") {
                    state.playInIINA(entry: e)
                }
            }
            gbButton("移动", "arrow.up.arrow.down") { state.openPickerForMove() }
            // 设计稿玻璃条只有 7 个按钮（下载/分享/移动/复制/重命名/详情/删除），
            // 没有“正文”；用户要求操作条再去掉“复制”与“正文”——两者只在
            // 右键菜单里保留（见 RowContextMenu），操作条上不再出现。
            gbButton("修改", "pencil", enabled: single) {
                if let e = state.selectedEntry() { state.renameBuf = e.name }
            }
            gbButton("详情", "info.circle") { state.detailModal.open = true }
            gbButton("删除", "trash", danger: true) { state.deleteArmed = true }
            gbDivider
            Button {
                state.clearSelection()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor((state.dark ? Color.white : state.pal.text).opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(state.dark
                              ? Color.white.opacity(closeHovered ? 0.20 : 0.10)
                              : Color.black.opacity(closeHovered ? 0.08 : 0.04)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { closeHovered = $0 }
            .animation(.easeOut(duration: 0.18), value: closeHovered)
        }
        // 内边距在设计稿 8/20/8/10 基础上放大一档：12/24/12/14
        // （见本 struct 顶部注释）。
        let paddedBar = bar
            .padding(EdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 14))
        if state.dark {
            // v0.5.17：深色操作条回到 v0.5.4 的 .hudWindow 配方（用户
            // 2026-12-02 20:29 点名要的）：GlassBackground()（NSVisualEffectView，
            // material .hudWindow、blendingMode .withinWindow）+ 白渐变
            // （0.13/0.045/0.07）+ 1px 亮边（白 0.42/0.22/0.10）+ 阴影
            // 黑 0.38/21/9，胶囊圆角 999。不再走原生 .glassEffect（.regular
            // 在纯色深底上看着发闷）。所有 macOS 版本都走这套（.hudWindow
            // 是老 AppKit API，不用 #available 守门）。浅色走下面的 G 方案
            // 分支，透明主题不动。
            paddedBar
                .background(
                    ZStack {
                        GlassBackground()
                        LinearGradient(
                            colors: [Color.white.opacity(0.13), Color.white.opacity(0.045),
                                     Color.white.opacity(0.07)],
                            startPoint: .top, endPoint: .bottom)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: barRadius, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.42), Color.white.opacity(0.22),
                                                    Color.white.opacity(0.10)],
                                startPoint: .top, endPoint: .bottom),
                            lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.38), radius: 21, y: 9)
        } else if state.theme == .light {
            // v0.5.17：浅色操作条回到 v0.5.4 的 G 方案（用户 2026-12-02
            // 20:31 补充点名要的）：全透明玻璃——不用 .hudWindow（它自带
            // 深色底，会把条子染暗），只靠 ultraThinMaterial 的模糊 + 一丝
            // 白亮面成形；可读性全靠近黑的字，删除仍是红色。1px 亮边
            // （白 0.65/0.35/0.20）+ 阴影黑 0.20/24/10，胶囊圆角 999。
            // 所有 macOS 版本都走这套（.ultraThinMaterial 是老 API，
            // 不用 #available 守门）。透明主题不动。
            paddedBar
                .background(
                    ZStack {
                        Color.clear.background(.ultraThinMaterial)
                        LinearGradient(
                            colors: [Color.white.opacity(0.05), Color.white.opacity(0.0)],
                            startPoint: .top, endPoint: .bottom)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: barRadius, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.65), Color.white.opacity(0.35),
                                                    Color.white.opacity(0.20)],
                                startPoint: .top, endPoint: .bottom),
                            lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.20), radius: 24, y: 10)
        } else if #available(macOS 26, *) {
            // v0.5.11（用户 2026-12-02 16:54 反馈：深色、浅色主题换成
            // .clear 后操作条不晶莹了——.clear 是背板玻璃，透明主题后面是
            // 照片壁纸，糊出来就透亮；深色/浅色后面是纯色底，没颜色可透，
            // 就只剩一片白/一片黑。所以深色、浅色改用 .regular，带一点霜
            // 和底色，在纯色底上也能看出来是玻璃、字也好读；透明主题仍用
            // .clear。GlassEffectContainer 包着整条，让条内多个玻璃元素
            // 需要时能正确合并；圆角仍 20，阴影仍很轻。#available 守门，
            // 低于 macOS 26 回退手调玻璃。v0.5.17 起深色、浅色不再走这里
            // （上面的 .hudWindow / G 方案分支），这条只剩透明主题（.clear）。
            GlassEffectContainer {
                paddedBar
                    .glassEffect(Glass.clear,
                                 in: RoundedRectangle(cornerRadius: barRadius, style: .continuous))
            }
            .shadow(color: .black.opacity(shadowOpacity),
                    radius: shadowRadius, y: shadowY)
        } else {
            // macOS 26 以下的回退（v0.5.8 手调玻璃）——白底 12% 平铺 +
            // 顶部亮面；自身模糊 20px（thinMaterial，约 22px，饱和 100%
            // 只作用在模糊层上）；1px 半透明亮边。macOS 26 上永远走上面
            // 的原生玻璃。
            paddedBar
                .background(
                    ZStack {
                        tunedFill
                        LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.0)],
                                       startPoint: .top, endPoint: .center)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: barRadius, style: .continuous))
                )
                .background(
                    RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                        .fill(.thinMaterial)
                        .saturation(1.0)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: barRadius, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: tunedBorderColors,
                                startPoint: .top, endPoint: .bottom),
                            lineWidth: 1)
                )
                .shadow(color: .black.opacity(shadowOpacity),
                        radius: shadowRadius, y: shadowY)
        }
    }

    /// 设计稿 .gb-div：1px 宽、24px 高的竖线（设计稿 20px，放大一档），
    /// 深色白 .22 + 右侧 1px 黑 .12 阴影；浅色改深 .16 + 右侧白 .5 阴影。
    private var gbDivider: some View {
        Rectangle()
            .fill(state.dark ? Color.white.opacity(0.22) : Color.black.opacity(0.16))
            .frame(width: 1, height: 24)
            .shadow(color: state.dark ? .black.opacity(0.12) : .white.opacity(0.5), radius: 0, x: 1, y: 0)
            .padding(.horizontal, 10)
    }

    private func gbButton(_ title: String, _ icon: String,
                          enabled: Bool = true, danger: Bool = false,
                          help: String = "",
                          action: @escaping () -> Void) -> some View {
        let hovered = hoveredButton == title
        return Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13.5))
                // 浅色 G 方案：字改深色（pal.text），危险操作仍红色（pal.danger）。
                .foregroundColor(danger
                                 ? (state.dark ? Palette.rgba(255, 122, 112) : state.pal.danger)
                                 : (state.dark ? .white.opacity(0.94) : state.pal.text.opacity(0.94)))
                // 设计稿 .gb-btn 是 7/11，放大一档：10/14。
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(hovered
                          // 设计稿 .gb-btn.danger:hover 是 rgba(255,69,58,.18)，
                          // 不是旧版的 .46；普通悬停深色白 .14、浅色黑 .07。平时完全透明无背景，
                          // 悬停才显示半透明圆角背景（旧版白 0.08 常驻底看着怪）。
                          ? (danger ? Palette.rgba(255, 69, 58, 46)
                                    : (state.dark ? Color.white.opacity(0.14) : Color.black.opacity(0.07)))
                          : Color.clear))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        // 设计稿 .gb-btn.disabled 是 opacity .32，不是 .4。
        .opacity(enabled ? 1 : 0.32)
        .help(help)
        .onHover { hoveredButton = $0 ? title : nil }
        // 悬停背景 0.18s easeOut 淡入淡出（与关闭按钮、hoverLift 同一时长），不生硬出现。
        .animation(.easeOut(duration: 0.18), value: hovered)
        .hoverLift(hovered && enabled)
    }

    /// 分享按钮：不用 SF Symbol（square.and.arrow.up），用设计稿
    /// index-v7.html:387 的三圆点连线图标（见 ShareIconView），
    /// 其余样式与 gbButton 完全一致（同一尺寸、同一描边风格、同一颜色）。
    private func gbShareButton() -> some View {
        let hovered = hoveredButton == "分享"
        return Button { openShare() } label: {
            HStack(spacing: 6) {
                ShareIconView(size: 15)
                Text("分享")
            }
            .font(.system(size: 13.5))
            .foregroundColor(state.dark ? .white.opacity(0.94) : state.pal.text.opacity(0.94))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            // 平时完全透明无背景，悬停才显示圆角背景（深色白 .14、浅色黑 .07，与 gbButton 一致）。
            .background(RoundedRectangle(cornerRadius: 999, style: .continuous)
                .fill(hovered ? (state.dark ? Color.white.opacity(0.14) : Color.black.opacity(0.07)) : Color.clear))
        }
        .buttonStyle(.plain)
        .onHover { hoveredButton = $0 ? "分享" : nil }
        // 悬停背景 0.18s easeOut 淡入淡出，不生硬出现。
        .animation(.easeOut(duration: 0.18), value: hovered)
        .hoverLift(hovered)
    }

    /// 分享：一次只支持一个文件（引擎 share 只接单路径）；多选时提示
    private func openShare() {
        guard let e = state.selectedEntry(), state.selectedEntries().count == 1 else {
            state.fMsg = "分享一次只能选一个文件。"
            return
        }
        state.shareModal.open = true
        state.shareModal.path = e.path
        state.shareModal.name = e.name
        state.shareModal.period = state.defaultPeriod
        state.shareModal.result = nil
        state.shareModal.msg = ""
    }
}

// ---------------------------------------------------------------------------
// 右键菜单（行上 = 操作条同款；空白处 = 上传 / 新建）
// ---------------------------------------------------------------------------

struct RowContextMenu: View {
    @EnvironmentObject var state: AppState
    let entry: FileEntry

    /// 行已在多选中时，重命名不可用（照 v7：重命名仅单选）
    private var renameDisabled: Bool {
        state.fSelected.contains(entry.path) && state.fSelected.count > 1
    }

    /// 读正文可用：非文件夹，且不是“已在多选里的一行”（多选时禁用；
    /// 右键点未选中的行会先单选它，见 selectThen，所以那种情况可用）。
    private var readContentDisabled: Bool {
        entry.isDir || renameDisabled
    }

    var body: some View {
        Button { selectThen { state.downloadSelected() } } label: {
            Label("下载", systemImage: "arrow.down")
        }
        // 分享用系统图标：右键菜单是原生 macOS 菜单，只能显示真正的
        // 图片，自己画的 ShareIconView（Path）转不成菜单图标，会空着；
        // 操作条上的分享按钮仍用 ShareIconView（普通 SwiftUI 视图，能正常画）。
        Button { selectThen { openShare() } } label: {
            Label("分享", systemImage: "square.and.arrow.up")
        }
        // 用 IINA 播放（流媒体一期）：只对视频文件显示；菜单项必须用
        // 真正的 SF Symbol Label（原生菜单画不出自定义 Path 图标，
        // 分享图标就是这么空掉的），所以这里用 play.fill，不用自画图标。
        if classify(name: entry.name, category: entry.category, isDir: entry.isDir) == 1 {
            // v0.5.2 单视频：开新视频自动关旧的，菜单项不再变灰。
            Button { selectThen { state.playInIINA(entry: entry) } } label: {
                Label("IINA", systemImage: "play.fill")
            }
        }
        Button { selectThen { state.openPickerForMove() } } label: {
            Label("移动", systemImage: "arrow.up.arrow.down")
        }
        Button { selectThen { state.renameBuf = entry.name } } label: {
            Label("修改", systemImage: "pencil")
        }
        .disabled(renameDisabled)
        Button { selectThen { state.detailModal.open = true } } label: {
            Label("详情", systemImage: "info.circle")
        }
        Divider()
        Button(role: .destructive) { selectThen { state.deleteArmed = true } } label: {
            Label("删除", systemImage: "trash")
        }
    }

    /// 右键未选中行：先单选它（照 v7），再执行操作
    private func selectThen(_ action: () -> Void) {
        if !state.fSelected.contains(entry.path) {
            state.selectItem(entry, shift: false)
        }
        action()
    }

    private func openShare() {
        guard state.selectedEntries().count == 1 else {
            state.fMsg = "分享一次只能选一个文件。"
            return
        }
        state.shareModal.open = true
        state.shareModal.path = entry.path
        state.shareModal.name = entry.name
        state.shareModal.period = state.defaultPeriod
        state.shareModal.result = nil
        state.shareModal.msg = ""
    }
}

struct BlankContextMenu: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Button { state.uploadFiles() } label: {
            Label("上传文件", systemImage: "arrow.up")
        }
        Button {
            state.newFolderName = "未命名文件夹"
            state.newFolderOpen = true
        } label: {
            Label("新建文件夹", systemImage: "folder.badge.plus")
        }
    }
}

// ---------------------------------------------------------------------------
// 图标视图
// ---------------------------------------------------------------------------

struct FilesGridView: View {
    @EnvironmentObject var state: AppState
    /// 当前悬停的卡片（FileEntry.id = path），nil = 无悬停。
    @State private var hoveredId: String? = nil
    /// 最近一次点按（路径+时间）：单双击一个手势 + 时间戳判定——两个
    /// onTapGesture 并存时单击要等约 0.25 秒排除双击才触发，选中看着卡
    ///（Picker 弹窗同款根因）；第一次点立即选中，0.3 秒内再点同一项算双击。
    @State private var lastTapPath = ""
    @State private var lastTapTime = Date.distantPast

    /// 访达图标视图（2026-11-29 用户以访达截图为准）：自适应列、排紧凑，
    /// 每格内容定宽 116，图标 64pt、名字在图标下方（只显示名字，不显示
    /// 大小行）；选中/悬停的高亮只包住图标+名字那一小块，不铺满整列，
    /// 不用深色底、不带阴影上浮。
    private let columns = [GridItem(.adaptive(minimum: 112, maximum: 140), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 20) {
                ForEach(Array(state.filteredItems().enumerated()), id: \.element.id) { i, e in
                    let selected = state.fSelected.contains(e.path)
                    let hovered = hoveredId == e.id
                    VStack(spacing: 0) {
                        VStack(spacing: 5) {
                            // 原生 Finder 图标 64pt（访达截图里的图标就这么大）。
                            FileGlyph(entry: e, size: 64)
                                .frame(width: 72, height: 72)
                            Text(e.name)
                                .font(.system(size: 13))
                                .foregroundColor(state.pal.text)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .frame(width: 108)
                        }
                        .frame(width: 116)
                        .padding(.vertical, 8)
                        // 高亮只包内容格：选中淡蓝底+细边框，悬停只淡淡提亮
                        //（hoverBg 是浅色，绝不用 cardHover 深色底）。
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selected ? Palette.selFill
                                  : (hovered ? state.pal.hoverBg : Color.clear)))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(selected ? Palette.selStroke : Color.clear,
                                          lineWidth: 1))
                        // 选中切换平滑过渡：填充/描边随 selected 渐变
                        //（0.2s easeOut），不再“刷一下”瞬间跳变。
                        .animation(.easeOut(duration: 0.2), value: selected)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onHover { hoveredId = $0 ? e.id : nil }
                    .transition(.opacity.combined(with: .offset(y: 7)))
                    .animation(.easeOut(duration: 0.32).delay(Double(i) * 0.025),
                               value: state.fCur)
                    .onTapGesture {
                        let now = Date()
                        if e.path == lastTapPath,
                           now.timeIntervalSince(lastTapTime) < 0.3 {
                            lastTapPath = ""
                            lastTapTime = .distantPast
                            if state.busy == nil { tap(e, double: true) }
                        } else {
                            lastTapPath = e.path
                            lastTapTime = now
                            tap(e, double: false)
                        }
                    }
                    .contextMenu { RowContextMenu(entry: e) }
                }
            }
            .padding(.bottom, 8)
        }
        // 点列表/网格的空白处取消选中：ScrollView 整块可点，行上的点按
        // 由行自己的 onTapGesture（更深层级）优先处理，不会误清；
        // 空白处（行之间、列表下方）点按落到这里，清掉 fSelected。
        // 右键空白处的上传/新建入口（BlankContextMenu）不受影响。
        // v0.5.15：弹窗打开时这里让路——点空白处该关弹窗（走 ModalsOverlay
        // 的点按层），不能由这里抢走点按只清选中。
        .contentShape(Rectangle())
        .onTapGesture { if !state.anyModalOpen { state.clearSelection() } }
        .contextMenu { BlankContextMenu() }
    }

    private func tap(_ e: FileEntry, double: Bool) {
        if double && e.isDir {
            state.navigateTo(e.path)
        } else {
            state.selectItem(e, shift: shiftHeld())
        }
    }
}

// ---------------------------------------------------------------------------
// 列表视图
// ---------------------------------------------------------------------------

struct FilesListView: View {
    @EnvironmentObject var state: AppState
    /// 当前悬停的行（FileEntry.id = path），nil = 无悬停。
    @State private var hoveredId: String? = nil
    /// 最近一次点按（路径+时间）：与网格同理，单双击一个手势 + 时间戳
    /// 判定，不用两个 onTapGesture 并存（单击要等 0.25 秒排除双击）。
    @State private var lastTapPath = ""
    @State private var lastTapTime = Date.distantPast

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(state.filteredItems().enumerated()), id: \.element.id) { i, e in
                    let selected = state.fSelected.contains(e.path)
                    let hovered = hoveredId == e.id
                    HStack(spacing: 12) {
                        // 原生 Finder 图标：去掉色块底，只留 36×36 透明占位框（图标 18pt 居中）。
                        FileGlyph(entry: e, size: 18)
                            .frame(width: 36, height: 36)
                        Text(e.name)
                            .font(.system(size: 14))
                            .foregroundColor(state.pal.text)
                            .lineLimit(1)
                        Spacer()
                        Text(e.isDir ? "—" : fmtSize(e.size))
                            .font(.system(size: 12.5))
                            .foregroundColor(state.pal.faint)
                            .frame(width: 90, alignment: .trailing)
                        Text(fmtTimeShort(e.mtime))
                            .font(.system(size: 12.5))
                            .foregroundColor(state.pal.faint)
                            .frame(width: 150, alignment: .trailing)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 54)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(selected ? Palette.selFill
                              : (hovered ? state.pal.hoverBg : Color.clear)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(selected && hovered ? 0.05 : 0)))
                    .contentShape(Rectangle())
                    .hoverLift(hovered)
                    // 选中切换平滑过渡：填充随 selected 渐变（0.2s easeOut），
                    // 与网格卡一致，不再“刷一下”瞬间跳变。
                    .animation(.easeOut(duration: 0.2), value: selected)
                    .onHover { hoveredId = $0 ? e.id : nil }
                    .transition(.opacity.combined(with: .offset(y: 7)))
                    .animation(.easeOut(duration: 0.32).delay(Double(i) * 0.025),
                               value: state.fCur)
                    .onTapGesture {
                        let now = Date()
                        if e.path == lastTapPath,
                           now.timeIntervalSince(lastTapTime) < 0.3 {
                            lastTapPath = ""
                            lastTapTime = .distantPast
                            if state.busy == nil { tap(e, double: true) }
                        } else {
                            lastTapPath = e.path
                            lastTapTime = now
                            tap(e, double: false)
                        }
                    }
                    .contextMenu { RowContextMenu(entry: e) }
                }
            }
            .padding(.bottom, 8)
        }
        // 点空白处取消选中（与网格同理：行上的点按由行手势优先处理）。
        // v0.5.15：弹窗打开时这里让路，点空白处关弹窗（见上面列表同款守卫）。
        .contentShape(Rectangle())
        .onTapGesture { if !state.anyModalOpen { state.clearSelection() } }
        .contextMenu { BlankContextMenu() }
    }

    private func tap(_ e: FileEntry, double: Bool) {
        if double && e.isDir {
            state.navigateTo(e.path)
        } else {
            state.selectItem(e, shift: shiftHeld())
        }
    }
}
// ---------------------------------------------------------------------------
// 删除确认已改成居中弹窗（见 Modals.swift DeleteModalView，与重命名弹窗
// 同一套 ModalCard 样式）；底部浮层 DeleteConfirmPanel 已删，不要留两套。
// 确认后走原有删除链路（xDelete / bdRm，见 DeleteModalView.confirm）。
// ---------------------------------------------------------------------------
