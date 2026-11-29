import SwiftUI
import AppKit

struct FilesView: View {
    @EnvironmentObject var state: AppState

    private let chips: [(Int64, String)] = [(-1, "全部"), (3, "图片"), (1, "视频"), (4, "文档"), (5, "压缩包")]

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                if !state.hasToken {
                    HStack(spacing: 10) {
                        Text("未授权全盘 API：当前仅显示 bdpan 区文件。授权后可浏览全盘、使用回收站与移动归位。")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.gold)
                        Spacer()
                        SmallButton(title: "去设置授权") { state.page = .settings }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Palette.rgba(255, 190, 60, 26)))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Palette.rgba(255, 190, 60, 60), lineWidth: 1))
                    .padding(.bottom, 12)
                }

                // 分类 chips + 计数
                HStack(spacing: 8) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                        let (code, lab) = chip
                        let on = state.fChip == code
                        Button {
                            state.fChip = code
                        } label: {
                            Text(lab)
                                .font(.system(size: 13))
                                .foregroundColor(on ? .white : state.pal.muted)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(on ? state.pal.accent : state.pal.segBg))
                        }
                        .buttonStyle(.plain)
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

                HStack(alignment: .top, spacing: 18) {
                    // 列表 / 网格：交叉淡入（旧视图淡出 + 新视图淡入 + 极轻微缩放回正）
                    // 进/出目录：layer 方向滑动（进下一层从右入、回上一级从左入，.26s）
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

                    if state.selectedEntries().count > 1 {
                        MultiInspectorView(entries: state.selectedEntries())
                            .frame(width: 246)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    } else if let sel = state.selectedEntry() {
                        InspectorView(entry: sel)
                            .frame(width: 246)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(maxHeight: .infinity)
                .animation(.easeOut(duration: 0.18), value: state.fSelected)
                .padding(.bottom, state.fSelected.isEmpty ? 0 : 64)
            }
            .padding(EdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 24))

            // 底部液态玻璃操作条：选中后浮出（v7 glassbar）
            if !state.fSelected.isEmpty {
                GlassActionBar()
                    .padding(.bottom, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.22), value: state.fSelected.isEmpty)
    }
}

/// Shift 是否正按着（单击时读当前修饰键，照 v7 onItemClick 的 shiftKey）
func shiftHeld() -> Bool {
    NSEvent.modifierFlags.contains(.shift)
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

    private var single: Bool { state.fSelected.count == 1 }

    var body: some View {
        HStack(spacing: 2) {
            Text("已选 \(state.fSelected.count) 项")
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
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
        }
        .padding(.vertical, 7)
        .background(GlassBackground())
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
    }

    private func gbButton(_ title: String, _ icon: String,
                          enabled: Bool = true, danger: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 13))
                .foregroundColor(danger ? Palette.rgba(255, 122, 112) : .white.opacity(0.92))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 999)
                    .fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }

    /// 分享：一次只支持一个文件（引擎 share 只接单路径）；多选时提示
    private func openShare() {
        guard let e = state.selectedEntry(), state.fSelected.count == 1 else {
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
        guard state.fSelected.count == 1 else {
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

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Array(state.filteredItems().enumerated()), id: \.element.id) { i, e in
                    let selected = state.fSelected.contains(e.path)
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
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(selected ? state.pal.accentSoft : state.pal.card))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(selected ? state.pal.accent : state.pal.stroke,
                                      lineWidth: selected ? 2 : 1))
                    .contentShape(Rectangle())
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

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(Array(state.filteredItems().enumerated()), id: \.element.id) { i, e in
                    let selected = state.fSelected.contains(e.path)
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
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
                            .frame(width: 130, alignment: .trailing)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 54)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(selected ? state.pal.accentSoft : Color.clear))
                    .contentShape(Rectangle())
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
// 多选汇总栏（246px，照 v7 详情弹窗的多选汇总）
// ---------------------------------------------------------------------------

struct MultiInspectorView: View {
    @EnvironmentObject var state: AppState
    let entries: [FileEntry]

    private var dirs: Int { entries.filter { $0.isDir }.count }
    private var files: Int { entries.count - dirs }
    private var totalSize: UInt64 {
        entries.filter { !$0.isDir }.reduce(0) { $0 + $1.size }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Palette.rgba(90, 140, 220, 71), Palette.rgba(40, 60, 110, 56)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 100)
                    FileGlyph(entry: FileEntry(name: "", path: "", isDir: true), size: 46)
                }
                Text("已选 \(entries.count) 项")
                    .font(.system(size: 16.5, weight: .semibold))
                    .foregroundColor(state.pal.text)
                    .padding(.top, 14)
                Text("多选汇总")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 3)
                VStack(spacing: 0) {
                    KVRow(key: "文件夹", value: "\(dirs) 个")
                    KVRow(key: "文件", value: "\(files) 个")
                    KVRow(key: "文件总大小", value: files > 0 ? fmtSize(totalSize) : "—")
                    KVRow(key: "所在路径", value: state.fCur)
                    KVRow(key: "数据来源", value: state.hasToken ? "全盘 API" : "bdpan 区")
                }
                .padding(.top, 6)
                GhostButton(title: "清空选中") {
                    state.clearSelection()
                }
                .padding(.top, 10)
            }
            .padding(16)
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(state.pal.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(state.pal.stroke, lineWidth: 1))
    }
}

// ---------------------------------------------------------------------------
// 右侧信息栏（246px，照设计稿）
// ---------------------------------------------------------------------------

struct InspectorView: View {
    @EnvironmentObject var state: AppState
    let entry: FileEntry

    private var busy: Bool { state.busy != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // 预览块
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Palette.rgba(90, 140, 220, 71), Palette.rgba(40, 60, 110, 56)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(height: 100)
                    FileGlyph(entry: entry, size: 46)
                }

                // 四个动作按钮：修改 / 移动 / 分享 / 删除
                HStack(spacing: 8) {
                    actionButton("修改") {
                        state.renameBuf = entry.name
                    }
                    actionButton("移动") {
                        if state.hasToken {
                            state.openPickerForMove()
                        } else {
                            state.fMsg = "移动需要全盘 API 授权（设置页）。"
                        }
                    }
                    actionButton("分享") {
                        state.shareModal.open = true
                        state.shareModal.path = entry.path
                        state.shareModal.name = entry.name
                        state.shareModal.period = state.defaultPeriod
                        state.shareModal.result = nil
                        state.shareModal.msg = ""
                    }
                    Button {
                        state.deleteArmed = true
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 13))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 36)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(Palette.rgba(224, 62, 52)))
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                }
                .padding(.top, 12)

                if state.deleteArmed {
                    VStack(alignment: .leading, spacing: 8) {
                        let n = state.fSelected.count
                        Text(n > 1 ? "确认删除选中的 \(n) 项？" : "确认删除「\(entry.name)」？")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.danger)
                        HStack(spacing: 8) {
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
                            SmallButton(title: "取消") { state.deleteArmed = false }
                        }
                    }
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.dangerBg))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(state.pal.dangerStroke, lineWidth: 1))
                    .padding(.top, 10)
                }

                // 名字（或改名编辑态）
                if state.renameBuf != nil {
                    renameEditor
                } else {
                    Text(entry.name)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundColor(state.pal.text)
                        .padding(.top, 14)
                    Text(kindLabel(name: entry.name, category: entry.category, isDir: entry.isDir))
                        .font(.system(size: 13))
                        .foregroundColor(state.pal.muted)
                        .padding(.top, 3)
                }

                VStack(spacing: 0) {
                    KVRow(key: "类型", value: kindLabel(name: entry.name, category: entry.category, isDir: entry.isDir))
                    KVRow(key: "大小", value: entry.isDir ? "—" : fmtSize(entry.size))
                    KVRow(key: "修改时间", value: fmtTime(entry.mtime))
                    KVRow(key: "创建时间", value: fmtTime(entry.ctime))
                    KVRow(key: "路径", value: entry.path)
                    KVRow(key: "数据来源", value: state.hasToken ? "全盘 API" : "bdpan 区")
                }
                .padding(.top, 6)

                // 读正文（仅 bdpan 区文件可用 bdpan get-content）
                if !entry.isDir && entry.path.hasPrefix("/apps/bdpan/") && !entry.fsid.isEmpty {
                    GhostButton(title: "读正文", enabled: !busy) {
                        state.contentModal.open = true
                        state.contentModal.title = entry.name
                        state.contentModal.text = nil
                        state.send(.getContent(fsid: entry.fsid), "正在读取正文")
                    }
                    .padding(.top, 10)
                }
            }
            .padding(16)
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(state.pal.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(state.pal.stroke, lineWidth: 1))
    }

    private func actionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(state.pal.text.opacity(0.85))
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(state.pal.segBg))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    private var renameEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("重命名")
                .font(.system(size: 12.5))
                .foregroundColor(state.pal.muted)
            TextField("", text: Binding(
                get: { state.renameBuf ?? "" },
                set: { state.renameBuf = $0 }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 14))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9).fill(state.pal.inputBg))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(state.pal.inputStroke, lineWidth: 1))
            HStack(spacing: 8) {
                SmallButton(title: "保存") {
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
        }
        .padding(.top, 14)
    }
}
