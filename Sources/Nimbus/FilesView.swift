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
            .padding(EdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 24))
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

struct GlassActionBar: View {
    @EnvironmentObject var state: AppState
    /// 当前悬停的操作条按钮（标题），nil = 无悬停。
    @State private var hoveredButton: String? = nil
    @State private var closeHovered = false

    /// 以当前列表里真实可见的选中为准（不用 fSelected.count，见 FilesView.pruneStaleSelection）。
    private var single: Bool { state.selectedEntries().count == 1 }

    /// 正文可用：仅单选非文件夹（任务 C：bdpan 区与全盘都显示，点后在 readContent 里分流）。
    private var canReadContent: Bool {
        guard single, let e = state.selectedEntry() else { return false }
        return !e.isDir
    }

    var body: some View {
        HStack(spacing: 2) {
            Text("已选 \(state.selectedEntries().count) 项")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)
                .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                .padding(.leading, 14)
                .padding(.trailing, 4)
            Divider()
                .frame(height: 20)
                .padding(.horizontal, 8)
            gbButton("下载", "arrow.down") { state.downloadSelected() }
            gbButton("分享", "square.and.arrow.up") { openShare() }
            gbButton("移动", "arrow.up.arrow.down") { state.openPickerForMove() }
            gbButton("复制", "doc.on.doc") { state.openPickerForCopy() }
            gbButton("重命名", "pencil", enabled: single) {
                if let e = state.selectedEntry() { state.renameBuf = e.name }
            }
            gbButton("详情", "info.circle") { state.detailModal.open = true }
            gbButton("正文", "doc.text", enabled: canReadContent) {
                if let e = state.selectedEntry() { readContent(entry: e, state: state) }
            }
            gbButton("删除", "trash", danger: true) { state.deleteArmed = true }
            Divider()
                .frame(height: 20)
                .padding(.horizontal, 8)
            Button {
                state.clearSelection()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(closeHovered ? 0.20 : 0.10)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { closeHovered = $0 }
            .animation(.easeOut(duration: 0.18), value: closeHovered)
            .padding(.trailing, 8)
        }
        .padding(.vertical, 7)
        .background(GlassBackground())
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private func gbButton(_ title: String, _ icon: String,
                          enabled: Bool = true, danger: Bool = false,
                          action: @escaping () -> Void) -> some View {
        let hovered = hoveredButton == title
        return Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13))
                .foregroundColor(danger ? Palette.rgba(255, 122, 112) : .white.opacity(0.92))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 999, style: .continuous)
                    .fill(hovered
                          ? (danger ? Palette.rgba(255, 69, 58, 46) : Color.white.opacity(0.14))
                          : Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .onHover { hoveredButton = $0 ? title : nil }
        .hoverLift(hovered && enabled)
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
            Label("分享", systemImage: "square.and.arrow.up")
        }
        Button { selectThen { state.openPickerForMove() } } label: {
            Label("移动", systemImage: "arrow.up.arrow.down")
        }
        Button { selectThen { state.openPickerForCopy() } } label: {
            Label("复制", systemImage: "doc.on.doc")
        }
        Button { selectThen { state.renameBuf = entry.name } } label: {
            Label("重命名", systemImage: "pencil")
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

    /// 设计稿 .fgrid 是 3 列（原来写了 4 列）。
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Array(state.filteredItems().enumerated()), id: \.element.id) { i, e in
                    let selected = state.fSelected.contains(e.path)
                    let hovered = hoveredId == e.id
                    VStack(spacing: 0) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(state.pal.tile)
                                .frame(width: 74, height: 74)
                            FileGlyph(entry: e, size: 38)
                            if !e.isDir {
                                let ext = extOf(e.name)
                                if !ext.isEmpty {
                                    Text(ext.uppercased())
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(Palette.rgba(16, 40, 80))
                                        .offset(y: 8)
                                }
                            }
                        }
                        .padding(.top, 12)
                        Text(e.name)
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.text)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 6)
                            .padding(.top, 8)
                        Text(e.isDir ? "文件夹" : fmtSize(e.size))
                            .font(.system(size: 11.5))
                            .foregroundColor(state.pal.faint)
                            .padding(.top, 3)
                            .padding(.bottom, 12)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 168)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(selected ? state.pal.accentSoft
                              : (hovered ? state.pal.cardHover : state.pal.card)))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(selected ? state.pal.accent : state.pal.stroke,
                                      lineWidth: selected ? 2 : 1))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.white.opacity(selected && hovered ? 0.05 : 0)))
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
                        .fill(selected ? state.pal.accentSoft
                              : (hovered ? state.pal.hoverBg : Color.clear)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(selected && hovered ? 0.05 : 0)))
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
            Text("重命名")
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
                        state.send(.xRename(path: entry.path, newName: newName), "正在重命名")
                    } else {
                        state.fMsg = "重命名需要全盘 API 授权（设置页）。"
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
