import SwiftUI

struct FilesView: View {
    @EnvironmentObject var state: AppState

    private let chips: [(Int64, String)] = [(-1, "全部"), (3, "图片"), (1, "视频"), (4, "文档"), (5, "压缩包")]

    var body: some View {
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
                Group {
                    if state.fGrid {
                        FilesGridView()
                    } else {
                        FilesListView()
                    }
                }
                .frame(maxWidth: .infinity)

                if let sel = state.selectedEntry() {
                    InspectorView(entry: sel)
                        .frame(width: 246)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(maxHeight: .infinity)
            .animation(.easeOut(duration: 0.18), value: state.fSelected)
        }
        .padding(EdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 24))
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
                ForEach(state.filteredItems()) { e in
                    let selected = state.fSelected == e.path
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
                    .onTapGesture(count: 2) {
                        if state.busy == nil { tap(e, double: true) }
                    }
                    .onTapGesture(count: 1) {
                        tap(e, double: false)
                    }
                }
            }
            .padding(.bottom, 8)
        }
    }

    private func tap(_ e: FileEntry, double: Bool) {
        if double && e.isDir {
            state.navigateTo(e.path)
        } else {
            state.fSelected = e.path
            state.renameBuf = nil
            state.deleteArmed = false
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
                ForEach(state.filteredItems()) { e in
                    let selected = state.fSelected == e.path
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
                    .onTapGesture(count: 2) {
                        if state.busy == nil { tap(e, double: true) }
                    }
                    .onTapGesture(count: 1) {
                        tap(e, double: false)
                    }
                }
            }
            .padding(.bottom, 8)
        }
    }

    private func tap(_ e: FileEntry, double: Bool) {
        if double && e.isDir {
            state.navigateTo(e.path)
        } else {
            state.fSelected = e.path
            state.renameBuf = nil
            state.deleteArmed = false
        }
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
                            state.picker.open = true
                            state.picker.forMove = true
                            state.picker.cur = parentPath(entry.path)
                            state.picker.loaded = false
                            state.loadDir(.picker)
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
                        Text("确认删除「\(entry.name)」？")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.danger)
                        HStack(spacing: 8) {
                            SmallButton(title: "确认删除") {
                                if state.hasToken {
                                    state.send(.xDelete(paths: [entry.path]), "正在删除")
                                } else if let rel = entry.path.dropPrefix("/apps/bdpan/") {
                                    state.send(.bdRm(relPaths: [rel]), "正在删除")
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
