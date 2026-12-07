import SwiftUI

/// 分享文件树（v0.5.33）：搜索页和转存页同一棵树、同一套行样式。
/// - 搜索页只展示：checkStateOf 传 nil，不渲染勾选框，点文件行什么也不做；
/// - 转存页带三态勾选：checkStateOf 给每行的状态，点框走 onToggleCheck，
///   点文件夹行走 onToggleExpand（原地展开），点文件行也是勾选（老规矩）。
/// 子目录按需加载：childrenOf 返回 nil 表示还没加载过（由调用方在
/// onToggleExpand 里发请求）；isLoading 的目录行下显示“正在读取…”；
/// errorText 的目录行下显示那句灰字（死链是“链接已失效。”，绝不用红字）；
/// 加载回来是空目录显示“这个目录是空的。”。
struct ShareTreeView: View {
    @EnvironmentObject var state: AppState

    var rootItems: [ShareItem]
    var depth: Int = 0
    var childrenOf: (String) -> [ShareItem]?
    var isExpanded: (String) -> Bool
    var isLoading: (String) -> Bool
    var errorText: (String) -> String?
    var checkStateOf: ((ShareItem) -> CheckState)?
    var onToggleExpand: (ShareItem) -> Void
    var onToggleCheck: ((ShareItem) -> Void)?

    /// 每级缩进（演示页定好的 36：标题文字到一级名字、一级到二级、
    /// 二级到三级，每级都往右移 36；搜索页和转存页同一棵树，两边一样）。
    private let indent: CGFloat = 36
    /// 悬停在哪个勾选框上（fsId）：跟原来转存页 fileRow 同款反馈。
    @State private var hoveredCheckbox: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rootItems) { item in
                treeRow(item)
                if item.isDir, isExpanded(item.path) {
                    if isLoading(item.path) {
                        statusRow("正在读取…", showSpinner: true)
                    } else if let err = errorText(item.path) {
                        statusRow(err, showSpinner: false)
                    } else if let kids = childrenOf(item.path) {
                        if kids.isEmpty {
                            statusRow("这个目录是空的。", showSpinner: false)
                        } else {
                            ShareTreeView(
                                rootItems: kids, depth: depth + 1,
                                childrenOf: childrenOf, isExpanded: isExpanded,
                                isLoading: isLoading, errorText: errorText,
                                checkStateOf: checkStateOf,
                                onToggleExpand: onToggleExpand, onToggleCheck: onToggleCheck
                            )
                            .padding(.leading, indent)
                        }
                    }
                }
            }
        }
    }

    /// “正在读取…” / 报错 / 空目录那一行：灰字，缩进一级，跟子项对齐。
    private func statusRow(_ text: String, showSpinner: Bool) -> some View {
        HStack(spacing: 8) {
            if showSpinner { ProgressView().controlSize(.small) }
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(state.pal.muted)
        }
        .padding(.leading, indent)
        .padding(.vertical, 8)
    }

    private func treeRow(_ item: ShareItem) -> some View {
        let checked = checkStateOf?(item)
        return HStack(spacing: 6) {
            if item.isDir {
                Button { onToggleExpand(item) } label: {
                    Image(systemName: isExpanded(item.path) ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(state.pal.muted)
                        .frame(width: 16, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isExpanded(item.path) ? "收起" : "展开")
            } else {
                // 文件没有小三角，占同样的宽度，图标才跟文件夹那行对齐。
                Spacer().frame(width: 16)
            }

            if let st = checked {
                Button { onToggleCheck?(item) } label: {
                    AnimatedCheckmark(state: st, accent: state.pal.accent, border: state.pal.muted)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(hoveredCheckbox == item.fsId ? state.pal.hoverBg : Color.clear))
                }
                .buttonStyle(.plain)
                .onHover { hoveredCheckbox = $0 ? item.fsId : nil }
                .help("勾选")
            }

            Button {
                if item.isDir { onToggleExpand(item) } else { onToggleCheck?(item) }
            } label: {
                HStack(spacing: 8) {
                    // 原生 Finder 图标：24×24 透明占位框，图标 16pt 居中。
                    // 占位框 + 间距是卡片标题 36 缩进算数的一部分，别随便改大。
                    FileGlyph(entry: FileEntry(fsid: item.fsId, name: item.name,
                                               path: item.path, isDir: item.isDir,
                                               size: item.size), size: 16)
                        .frame(width: 24, height: 24)
                    Text(item.name)
                        .font(.system(size: 15))
                        .foregroundColor(state.pal.text)
                    Spacer()
                    if !item.isDir {
                        Text(fmtSize(item.size))
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.faint)
                    }
                }
            }
            .buttonStyle(.plain)
            .contentShape(Rectangle())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(checked == .checked ? state.pal.accentSoft : Color.clear)
        )
    }
}
