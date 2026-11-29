import SwiftUI

struct AboutView: View {
    @EnvironmentObject var state: AppState

    /// 应用版本号：从 Info.plist 的 CFBundleShortVersionString 读，不再写死，
    /// 以后改 packaging/Info.plist 一处，关于页与“访达显示版本”自动同步。
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.4.0"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(LinearGradient(
                            colors: [Palette.rgba(74, 144, 255), Palette.rgba(37, 99, 235)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 76, height: 76)
                        .shadow(color: Palette.rgba(37, 99, 235).opacity(0.45), radius: 16, y: 6)
                    Image(systemName: "cloud.fill")
                        .font(.system(size: 38))
                        .foregroundColor(.white)
                }
                // 关于页顶部间距：容器本身没有 top padding，实际顶部就是这里
                // 的 30；与其他页统一从 30 改成 10（左右 24、下边 24 不变）。
                .padding(.top, 10)
                Text("Nimbus")
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(state.pal.text)
                    .padding(.top, 12)
                Text("版本 \(appVersion) · 百度网盘 macOS 客户端")
                    .font(.system(size: 13))
                    .foregroundColor(state.pal.muted)
                    .padding(.top, 5)

                // 正式产品简介（居中、与 KV 卡同宽 640）：不写口语化文案。
                // 三段均衡排版：旧文案 60/54/24 字（约 710/648/253pt），
                // 第一段两行、第三段只有一行且不到一半宽，头重脚轻。
                // 改法不是调字号，而是把总字数在三段间均分（46/46/44 字，
                // 约 521/541/523pt）：分享链接转存、分享与回收站从第一段
                // 移到第三段，第二段省掉与第一段重复的“百度网盘”，意思
                // 不变；同一字号同一容器下，三段换行行数与每行长度必然接近。
                // 容器保持 640 不变，与下方 KV 卡对齐。
                VStack(spacing: 8) {
                    Text("Nimbus 是一款面向 macOS 的百度网盘桌面客户端，支持文件浏览与管理、下载与上传。")
                    Text("双引擎架构：开放平台 API 负责全盘文件操作，bdpan 命令行工具处理登录、转存与分享。")
                    Text("同时支持分享链接转存、分享与回收站管理；本应用仅供个人使用，未上架 App Store。")
                }
                .font(.system(size: 13.5))
                .foregroundColor(state.pal.muted)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .frame(maxWidth: 640)
                .padding(.top, 16)

                VStack(spacing: 0) {
                    HStack {
                        Text("开发者")
                            .font(.system(size: 13.5))
                            .foregroundColor(state.pal.muted)
                        Spacer()
                        Button {
                            state.openURL("https://github.com/feigji")
                        } label: {
                            Text("feigji")
                                .font(.system(size: 13.5))
                                .foregroundColor(state.pal.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 9)
                    HStack {
                        Text("GitHub 仓库")
                            .font(.system(size: 13.5))
                            .foregroundColor(state.pal.muted)
                        Spacer()
                        Button {
                            state.openURL("https://github.com/feigji/nimbus")
                        } label: {
                            Text("github.com/feigji/nimbus")
                                .font(.system(size: 13.5))
                                .foregroundColor(state.pal.accent)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 9)
                    KVRow(key: "技术架构", value: "百度网盘开放平台 API（全盘浏览、管理、传输）与 bdpan 命令行工具（登录、转存、分享）")
                    KVRow(key: "使用范围", value: "仅供个人使用；未上架 App Store，无需签名")
                    KVRow(key: "鸣谢与许可", value: "鸣谢百度网盘开放平台与 bdpan；上传、下载分片传输参考 BaiduPCS-Go（Apache License 2.0）与 baidunetgo 的工程实现")
                }
                // KV 卡定宽 640 居中（照设计稿 max-width:640px; margin:auto）：
                // 定宽写在 .cardStyle 前面，否则背景只按内容宽、不撑到 640
                //（同首页两卡“定尺寸写在 cardStyle 前面”的修法）。
                .frame(maxWidth: 640)
                .cardStyle(state.pal, padding: 20)
                .padding(.top, 22)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }
}
