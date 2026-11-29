import SwiftUI

struct TransferView: View {
    @EnvironmentObject var state: AppState

    private var busy: Bool { state.busy != nil }
    private var canBrowse: Bool { !busy && !state.tURL.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "转存", sub: "粘贴别人分享的链接，挑好文件，一键存进你的网盘")

                HStack(spacing: 12) {
                    HStack(spacing: 9) {
                        Image(systemName: "link")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                        TextField("https://pan.baidu.com/s/…（粘贴分享链接）", text: $state.tURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14))
                    }
                    .padding(.horizontal, 15)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(state.pal.inputBg))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(state.pal.inputStroke, lineWidth: 1))

                    TextField("提取码（如有）", text: $state.tPwd)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 12)
                        .frame(width: 170)
                        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(state.pal.inputBg))
                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(state.pal.inputStroke, lineWidth: 1))

                    PrimaryButton(title: "浏览", enabled: canBrowse) {
                        state.tSourceDir = ""
                        state.send(.transferList(
                            url: state.tURL.trimmingCharacters(in: .whitespaces),
                            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                            sourceDir: ""), "正在读取分享内容")
                    }
                }

                // 存入位置
                HStack(spacing: 12) {
                    Text("存入位置")
                        .font(.system(size: 14))
                        .foregroundColor(state.pal.muted)
                    Text(state.tDest == BDPAN_ZONE ? "我的应用数据 / bdpan" : state.tDest)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(state.pal.text)
                    Spacer()
                    Text("转存后直接出现在所选文件夹")
                        .font(.system(size: 12.5))
                        .foregroundColor(state.pal.faint)
                    SmallButton(title: "更改") {
                        if state.hasToken {
                            state.picker.open = true
                            state.picker.forMove = false
                            state.picker.cur = "/"
                            state.picker.loaded = false
                            state.loadDir(.picker)
                        } else {
                            state.tResult = "更换存入位置需要全盘 API 授权（设置页）；未授权时只能存入 bdpan 区。"
                        }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(state.pal.inputBg))
                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                .padding(.top, 12)

                if !state.tSourceDir.isEmpty {
                    HStack(spacing: 10) {
                        SmallButton(title: "‹ 返回上级") {
                            let parent: String
                            if let idx = state.tSourceDir.lastIndex(of: "/"), idx != state.tSourceDir.startIndex {
                                parent = String(state.tSourceDir[..<idx])
                            } else {
                                parent = ""
                            }
                            state.tSourceDir = parent
                            state.send(.transferList(
                                url: state.tURL.trimmingCharacters(in: .whitespaces),
                                pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                                sourceDir: parent), "正在读取分享内容")
                        }
                        Text("当前目录：\(state.tSourceDir)")
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                    }
                    .padding(.top, 12)
                }

                if !state.tItems.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(state.tItems) { item in
                            HStack(spacing: 13) {
                                Button {
                                    if state.tSelected.contains(item.fsId) {
                                        state.tSelected.remove(item.fsId)
                                    } else {
                                        state.tSelected.insert(item.fsId)
                                    }
                                } label: {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .fill(state.tSelected.contains(item.fsId)
                                                  ? state.pal.accent : Color.clear)
                                            .frame(width: 20, height: 20)
                                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                                .strokeBorder(state.tSelected.contains(item.fsId)
                                                              ? state.pal.accent
                                                              : state.pal.text.opacity(0.3), lineWidth: 1.5))
                                        if state.tSelected.contains(item.fsId) {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundColor(.white)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                if item.isDir {
                                    Button {
                                        state.tSourceDir = item.path
                                        state.send(.transferList(
                                            url: state.tURL.trimmingCharacters(in: .whitespaces),
                                            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                                            sourceDir: item.path), "正在读取分享内容")
                                    } label: {
                                        Text("\(item.name) ›")
                                            .font(.system(size: 14))
                                            .foregroundColor(state.pal.text)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(busy)
                                    Text("文件夹")
                                        .font(.system(size: 12.5))
                                        .foregroundColor(state.pal.faint)
                                } else {
                                    Text(item.name)
                                        .font(.system(size: 14))
                                        .foregroundColor(state.pal.text)
                                }
                                Spacer()
                                if !item.isDir {
                                    Text(fmtSize(item.size))
                                        .font(.system(size: 12.5))
                                        .foregroundColor(state.pal.faint)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                        }
                    }
                    .cardStyle(state.pal, padding: 10)
                    .padding(.top, 12)
                }

                HStack(spacing: 12) {
                    PrimaryButton(title: "转存选中（\(state.tSelected.count)）",
                                  enabled: canBrowse && !state.tSelected.isEmpty) {
                        let fsids = Array(state.tSelected)
                        let names = state.tItems
                            .filter { state.tSelected.contains($0.fsId) }
                            .map { $0.name }
                        state.send(.transferGo(
                            url: state.tURL.trimmingCharacters(in: .whitespaces),
                            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                            fsids: fsids, names: names, dest: state.tDest), "正在转存")
                    }
                    GhostButton(title: "整包转存", enabled: canBrowse) {
                        let names: [String] = state.tSourceDir.isEmpty
                            ? state.tItems.map { $0.name }
                            : []
                        state.send(.transferGo(
                            url: state.tURL.trimmingCharacters(in: .whitespaces),
                            pwd: state.tPwd.trimmingCharacters(in: .whitespaces),
                            fsids: nil, names: names, dest: state.tDest), "正在转存")
                    }
                    if !state.tItems.isEmpty {
                        SmallButton(title: "全选") {
                            for it in state.tItems { state.tSelected.insert(it.fsId) }
                        }
                        SmallButton(title: "清空勾选") {
                            state.tSelected.removeAll()
                        }
                    }
                }
                .padding(.top, 16)

                if !state.tResult.isEmpty {
                    Text(state.tResult)
                        .font(.system(size: 13.5))
                        .foregroundColor(state.pal.green)
                        .padding(.top, 10)
                }
            }
            .padding(EdgeInsets(top: 22, leading: 24, bottom: 24, trailing: 24))
        }
    }
}
