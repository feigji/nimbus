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
                    SmallButton(title: "刷新") { state.refreshFiles() }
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
                    Text("这里是空的。")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.muted)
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
            .padding(EdgeInsets(top: 22, leading: 24, bottom: 18, trailing: 24))
            .onAppear { pruneStaleSelection() }
            .onChange(of: state.fItems) { _ in pruneStaleSelection() }
            .onChange(of: state.fChip) { _ in pruneStaleSelection() }
            .onChange(of: state.fSearch) { _ in pruneStaleSelection() }
            .onChange(of: state.fSearching) { _ in pruneStaleSelection() }

            // 改名 / 删除确认：原来只在右侧 InspectorView 里有界面，删右栏后
            // 若不补，操作条的“重命名 / 删除”只剩触发、点完没地方输入与确认。
            // 改成底部浮层小面板（在操作条上方），逻辑照 InspectorView 原样搬过来；
            // 两者可能同时出现，用 VStack 纵向叠放避免重叠。
            VStack(spacing: 10) {
                if state.renameBuf != nil {
                    RenameEditorPanel()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if state.deleteArmed {
                    DeleteConfirmPanel()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.bottom, 86)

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

    var body: some View {
        // 设计稿 .glassbar 的 CSS 尺寸是底线（gap 2px、内边距 8/20/8/10、
        // 按钮 7/11、竖线高 20、关闭钮 28×28）；截图里条子显得太紧凑，
        // 各项统一放大一档：间距 2→8、内边距 12/24/12/14、按钮 10/14、
        // 竖线高 24、关闭钮 32×32。
        HStack(spacing: 8) {
            Text("已选 \(state.selectedEntries().count) 项")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .padding(.trailing, 4)
            gbDivider
            gbButton("下载", "arrow.down") { state.downloadSelected() }
            gbShareButton()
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
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(Color.white.opacity(closeHovered ? 0.20 : 0.10)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { closeHovered = $0 }
            .animation(.easeOut(duration: 0.18), value: closeHovered)
        }
        // 液态玻璃材质（照设计稿 .glassbar，旧版只是半透明 NSVisualEffectView）：
        // 底是 .hudWindow 毛玻璃，上叠一层纵向渐变（白 .13 → .045 → .07，
        // 顶亮底暗，玻璃的“透亮”感就靠它）+ 上亮下暗的渐变描边（顶 .42、
        // 底 .10，照设计稿 border-top/bottom-color）+ 0 18px 42px 的投影。
        // 圆角照设计稿是 999（胶囊），不是 22；内边距在设计稿 8/20/8/10
        // 基础上放大一档：12/24/12/14（见本 struct 顶部注释）。
        .padding(EdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 14))
        .background(
            ZStack {
                GlassBackground()
                LinearGradient(
                    colors: [Color.white.opacity(0.13), Color.white.opacity(0.045),
                             Color.white.opacity(0.07)],
                    startPoint: .top, endPoint: .bottom)
            }
            .clipShape(RoundedRectangle(cornerRadius: 999, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 999, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.42), Color.white.opacity(0.22),
                                 Color.white.opacity(0.10)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.38), radius: 21, y: 9)
    }

    /// 设计稿 .gb-div：1px 宽、24px 高的竖线（设计稿 20px，放大一档），
    /// 白 .22 + 右侧 1px 黑 .12 阴影。
    private var gbDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.22))
            .frame(width: 1, height: 24)
            .shadow(color: .black.opacity(0.12), radius: 0, x: 1, y: 0)
            .padding(.horizontal, 10)
    }

    private func gbButton(_ title: String, _ icon: String,
                          enabled: Bool = true, danger: Bool = false,
                          action: @escaping () -> Void) -> some View {
        let hovered = hoveredButton == title
        return Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13.5))
                .foregroundColor(danger ? Palette.rgba(255, 122, 112) : .white.opacity(0.94))
                // 设计稿 .gb-btn 是 7/11，放大一档：10/14。
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(hovered
                          // 设计稿 .gb-btn.danger:hover 是 rgba(255,69,58,.18)，
                          // 不是旧版的 .46；普通悬停白 .14。
                          ? (danger ? Palette.rgba(255, 69, 58, 46) : Color.white.opacity(0.14))
                          : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        // 设计稿 .gb-btn.disabled 是 opacity .32，不是 .4。
        .opacity(enabled ? 1 : 0.32)
        .onHover { hoveredButton = $0 ? title : nil }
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
            .foregroundColor(.white.opacity(0.94))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 999, style: .continuous)
                .fill(hovered ? Color.white.opacity(0.14) : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .onHover { hoveredButton = $0 ? "分享" : nil }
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
        Button { selectThen { openShare() } } label: {
            HStack {
                ShareIconView(size: 15)
                Text("分享")
            }
        }
        Button { selectThen { state.openPickerForMove() } } label: {
            Label("移动", systemImage: "arrow.up.arrow.down")
        }
        Button { selectThen { state.openPickerForCopy() } } label: {
            Label("复制", systemImage: "doc.on.doc")
        }
        Button { selectThen { state.renameBuf = entry.name } } label: {
            Label("修改", systemImage: "pencil")
        }
        .disabled(renameDisabled)
        Button { selectThen { state.detailModal.open = true } } label: {
            Label("详情", systemImage: "info.circle")
        }
        Button { selectThen { readContent(entry: entry, state: state) } } label: {
            Label("读正文", systemImage: "doc.text")
        }
        .disabled(readContentDisabled)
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

    /// 设计稿 .fgrid 是 3 列、间距 16px（原来写了 4 列、12px 间距）。
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 16), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(Array(state.filteredItems().enumerated()), id: \.element.id) { i, e in
                    let selected = state.fSelected.contains(e.path)
                    let hovered = hoveredId == e.id
                    VStack(spacing: 0) {
                        ZStack {
                            // 网格图标再改小（访达图标视图中档为参照）：
                            // 图标块 56×56→44×44、FileGlyph 30→24、卡高 148→132；
                            // 列表模式不动。
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(state.pal.tile)
                                .frame(width: 44, height: 44)
                            FileGlyph(entry: e, size: 24)
                            if !e.isDir {
                                let ext = extOf(e.name)
                                if !ext.isEmpty {
                                    Text(ext.uppercased())
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(Palette.rgba(16, 40, 80))
                                        .offset(y: 6)
                                }
                            }
                        }
                        .padding(.top, 8)
                        Text(e.name)
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.text)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 6)
                            .padding(.top, 6)
                        Text(e.isDir ? "文件夹" : fmtSize(e.size))
                            .font(.system(size: 11.5))
                            .foregroundColor(state.pal.faint)
                            .padding(.top, 3)
                            .padding(.bottom, 8)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 132)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(selected ? Palette.selFill
                              : (hovered ? state.pal.cardHover : state.pal.card)))
                    // 选中态（访达风轻量）：1pt 淡蓝描边 + 淡蓝填充 + 轻微阴影，
                    // 不用旧版 2pt 纯蓝粗边框（设计稿 .fcard.sel 是 2px outline，
                    // 用户明确要求淡一点）。未选中时描边是常规 stroke。
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(selected ? Palette.selStroke : state.pal.stroke,
                                      lineWidth: 1))
                    .shadow(color: selected ? Palette.rgba(47, 123, 255, 38) : .clear,
                            radius: 8, y: 3)
                    // 选中切换平滑过渡：填充/描边/阴影随 selected 渐变
                    //（0.2s easeOut），不再“刷一下”瞬间跳变。selectItem
                    // 本身只有一次 Set 赋值、无网络与整页刷新，卡顿感
                    // 来自选中态没有动画，不是逻辑阻塞。
                    .animation(.easeOut(duration: 0.2), value: selected)
                    .contentShape(Rectangle())
                    .hoverLift(hovered)
                    .onHover { hoveredId = $0 ? e.id : nil }
                    .transition(.opacity.combined(with: .offset(y: 7)))
                    .animation(.easeOut(duration: 0.32).delay(Double(i) * 0.025),
                               value: state.fCur)
                    .onTapGesture(count: 2) {
                        if state.busy == nil { tap(e, double: true) }
                    }
                    .onTapGesture(count: 1) {
                        tap(e, double: false)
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
        .contentShape(Rectangle())
        .onTapGesture { state.clearSelection() }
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

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(state.filteredItems().enumerated()), id: \.element.id) { i, e in
                    let selected = state.fSelected.contains(e.path)
                    let hovered = hoveredId == e.id
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(state.pal.tile)
                                .frame(width: 36, height: 36)
                            FileGlyph(entry: e, size: 18)
                        }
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
                    .onTapGesture(count: 2) {
                        if state.busy == nil { tap(e, double: true) }
                    }
                    .onTapGesture(count: 1) {
                        tap(e, double: false)
                    }
                    .contextMenu { RowContextMenu(entry: e) }
                }
            }
            .padding(.bottom, 8)
        }
        // 点空白处取消选中（与网格同理：行上的点按由行手势优先处理）。
        .contentShape(Rectangle())
        .onTapGesture { state.clearSelection() }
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
// 改名 / 删除确认浮层：原来只在右侧 InspectorView 里有界面（任务 5 删右栏后，
// 操作条的“重命名 / 删除”只剩触发、点完没地方输入与确认），改成底部浮层面板，
// 逻辑照 InspectorView 原样搬过来；详情与多选汇总走 DetailModalView（Modals.swift）。
// ---------------------------------------------------------------------------

struct RenameEditorPanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            Text("修改")
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
            TextField("", text: Binding(
                get: { state.renameBuf ?? "" },
                set: { state.renameBuf = $0 }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(state.pal.inputStroke, lineWidth: 1))
            SmallButton(title: "保存") {
                guard let entry = state.selectedEntry() else {
                    state.renameBuf = nil
                    return
                }
                let newName = (state.renameBuf ?? "").trimmingCharacters(in: .whitespaces)
                if !newName.isEmpty && newName != entry.name {
                    if state.hasToken {
                        state.send(.xRename(path: entry.path, newName: newName), "正在修改")
                    } else {
                        state.fMsg = "修改需要全盘 API 授权（设置页）。"
                        state.renameBuf = nil
                    }
                } else {
                    state.renameBuf = nil
                }
            }
            SmallButton(title: "取消") { state.renameBuf = nil }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(state.pal.card))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(state.pal.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
    }
}

struct DeleteConfirmPanel: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            let n = state.selectedEntries().count
            Text(n > 1 ? "确认删除选中的 \(n) 项？"
                       : "确认删除「\(state.selectedEntry()?.name ?? "")」？")
                .font(.system(size: 13))
                .foregroundColor(state.pal.danger)
            Spacer()
            SmallButton(title: "确认删除") {
                let paths = state.selectedEntries().map { $0.path }
                if state.hasToken {
                    state.send(.xDelete(paths: paths), "正在删除")
                } else {
                    let rels = paths.compactMap { $0.dropPrefix("/apps/bdpan/") }
                    if !rels.isEmpty {
                        state.send(.bdRm(relPaths: rels), "正在删除")
                    }
                }
                state.deleteArmed = false
            }
            .disabled(state.busy != nil)
            SmallButton(title: "取消") { state.deleteArmed = false }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(state.pal.card))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(state.pal.dangerStroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
    }
}
