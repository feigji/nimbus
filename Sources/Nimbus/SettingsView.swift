import SwiftUI
import AppKit
import ServiceManagement

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    private var busy: Bool { state.busy != nil }

    /// 当前默认下载目录（UserDefaults "downloadDir"，缺省 ~/Downloads）
    @State private var downloadDirPath: String = TransferEngine.defaultDownloadDirectory().path
    @State private var launchAtLogin = false
    @State private var launchMsg = ""

    /// 悬停动画（hoverLift，见 Theme.swift）：行用标题作 id，卡片用分组 id。
    @State private var hoveredRow: String? = nil
    @State private var hoveredCard: String? = nil

    private var themeSel: Binding<Int> {
        Binding(
            get: {
                switch state.theme {
                case .dark: return 0
                case .light: return 1
                case .transparent: return 2
                }
            },
            set: { i in
                state.theme = [.dark, .light, .transparent][i]
                state.saveSettings()
            }
        )
    }

    private var periodSel: Binding<Int> {
        let opts: [Int64] = [1, 7, 30, 0]
        return Binding(
            get: { opts.firstIndex(of: state.defaultPeriod) ?? 1 },
            set: { i in
                state.defaultPeriod = opts[i]
                state.saveSettings()
            }
        )
    }

    /// 上传分片大小（4/8/16/32 MB），SegControl 用下标 Binding（照 themeSel/periodSel 写法）。
    private var chunkSizeSel: Binding<Int> {
        let opts = [4, 8, 16, 32]
        return Binding(
            get: { opts.firstIndex(of: state.uploadChunkSizeMB) ?? 0 },
            set: { i in
                state.uploadChunkSizeMB = opts[i]
                state.saveSettings()
            }
        )
    }

    /// 下载并发（2/4/8/12/16，默认 4），SegControl 用下标 Binding。
    private var downloadParallelismSel: Binding<Int> {
        let opts = [2, 4, 8, 12, 16]
        return Binding(
            get: { opts.firstIndex(of: state.downloadParallelism) ?? 1 },
            set: { i in
                state.downloadParallelism = opts[i]
                // 流媒体播放也跟着用这组并发（v0.5.1：实测 12 并发最快，
                // 原来写死 4 并发拖慢了首帧和拖动）。
                state.streamPlayer.streamParallelism = opts[i]
                state.saveSettings()
            }
        )
    }

    /// 下载分片大小（1/2/4/8 MB，默认 4 MB，大文件用），SegControl 用下标 Binding。
    private var downloadChunkSizeSel: Binding<Int> {
        let opts = [1, 2, 4, 8]
        return Binding(
            get: { opts.firstIndex(of: state.downloadChunkSizeMB) ?? 2 },
            set: { i in
                state.downloadChunkSizeMB = opts[i]
                state.saveSettings()
            }
        )
    }

    /// 播放缓存上限（1/2/4 GB，默认 2 GB），SegControl 用下标 Binding；
    /// 改完同步给播放管理器（新会话按新上限建）和设置文件。
    private var streamCacheCapSel: Binding<Int> {
        let opts = [1, 2, 4]
        return Binding(
            get: { opts.firstIndex(of: state.streamCacheCapGB) ?? 1 },
            set: { i in
                state.streamCacheCapGB = opts[i]
                state.streamPlayer.cacheCapBytes = UInt64(opts[i]) * 1024 * 1024 * 1024
                state.saveSettings()
            }
        )
    }

    /// 当前播放缓存大小（设置页“播放缓存”行显示；进页与清理后刷新）。
    @State private var streamCacheSize: UInt64 = 0

    /// 清理反馈（v0.5.6，用户 2026-12-01 从对比页选了“卡片轻 pulse +
    /// 数字自己动”；v0.5.7：pulse 只亮下面独立的缓存卡，不再亮整张
    /// 偏好卡）：v0.5.5 的玻璃胶囊提示整个拿掉，不再弹任何提示，
    /// 也不留常驻小字。反馈只在原地：缓存卡轻亮一下（0.2 秒亮起、
    /// 0.45 秒时开始 0.25 秒淡回），被清的数字从旧值淡变到新值，数字
    /// 旁边打个小勾，约 1.2 秒后淡出。按钮仍短暂显示“✓ 已清除”。
    @State private var cachePulse = false
    @State private var clearPulseGen = 0
    @State private var streamNumCheck = false
    @State private var logsNumCheck = false
    @State private var streamClearFlash = false
    @State private var logsClearFlash = false

    /// 显示一次清理反馈：缓存卡轻 pulse + 数字淡变 + 数字旁小勾 +
    /// 按钮短暂变“✓ 已清除”。gen 守门：连续点两次时，旧的那次定时
    /// 到了也不能把新的反馈清掉。
    private func showClearFeedback(button: String) {
        clearPulseGen += 1
        let gen = clearPulseGen
        withAnimation(.easeOut(duration: 0.2)) {
            cachePulse = true
            if button == "stream" { streamNumCheck = true; streamClearFlash = true }
            else { logsNumCheck = true; logsClearFlash = true }
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard gen == clearPulseGen else { return }
            withAnimation(.easeInOut(duration: 0.25)) { cachePulse = false }
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard gen == clearPulseGen else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                streamNumCheck = false
                logsNumCheck = false
                streamClearFlash = false
                logsClearFlash = false
            }
        }
    }

    /// 刷新两个数字（播放缓存 + 数据目录）：进设置页时调一次，
    /// 点清除后也调一次。数据目录总数本来就包含播放缓存
    /// （Cache + Logs + Transfers + StreamCache），所以清播放缓存
    /// 会让两个数字一起变小；只在进页时刷，不做每秒轮询
    /// （每次都要扫磁盘算大小，没必要）。
    private func refreshSizes() {
        streamCacheSize = LocalStore.streamCacheSize()
        state.dataSize = LocalStore.dataSize()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                PageTitle(title: "设置")

                // 界面与偏好
                VStack(spacing: 0) {
                    settingRow(title: "界面风格", desc: "深色 / 浅色 / 透明（整窗一块玻璃，看桌面）") {
                        SegControl(labels: ["深色", "浅色", "透明"], selection: themeSel, glass: true)
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "默认分享有效期", desc: "生成分享链接时默认使用") {
                        SegControl(labels: ["1 天", "7 天", "30 天", "永久"], selection: periodSel, glass: true)
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "窗口透明度", desc: "0% 纯白实底 · 60% 很透 · 当前 \(Int(state.windowTransparency * 100))%") {
                        Slider(value: $state.windowTransparency, in: 0...0.6, step: 0.01)
                            .frame(width: 150)
                            .onChange(of: state.windowTransparency) { _ in state.saveSettings() }
                    }
                    // 透明主题整窗本来就是全透，窗口透明度滑杆在该主题下置灰不可调（不写说明）。
                    .disabled(state.theme == .transparent)
                    .opacity(state.theme == .transparent ? 0.4 : 1)
                    Divider().opacity(0.4)
                    settingRow(title: "弹窗透明度", desc: "玻璃在 .regular 与 .clear 之间调节 · 当前 \(Int(state.popupTransparency * 100))%") {
                        Slider(value: $state.popupTransparency, in: 0...0.6, step: 0.01)
                            .frame(width: 150)
                            .onChange(of: state.popupTransparency) { _ in state.saveSettings() }
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "默认下载目录", desc: downloadDirPath) {
                        GhostButton(title: "更改", glass: true) {
                            pickDownloadDir()
                        }
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "上传并发", desc: "默认 4") {
                        HStack(spacing: 10) {
                            Text("\(state.uploadParallelism)")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundColor(state.pal.text)
                                .monospacedDigit()
                                .frame(width: 16, alignment: .trailing)
                            Stepper("", value: $state.uploadParallelism, in: 1...8)
                                .labelsHidden()
                                .onChange(of: state.uploadParallelism) { _ in state.saveSettings() }
                        }
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "上传分片大小", desc: "默认 4 MB") {
                        SegControl(labels: ["4 MB", "8 MB", "16 MB", "32 MB"], selection: chunkSizeSel, glass: true)
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "下载并发", desc: "默认 4（实测 12 并发 + 8MB 块最快；流媒体播放也用这组并发）") {
                        SegControl(labels: ["2", "4", "8", "12", "16"], selection: downloadParallelismSel, glass: true)
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "下载分片大小", desc: "默认 4 MB（大文件用）") {
                        SegControl(labels: ["1 MB", "2 MB", "4 MB", "8 MB"], selection: downloadChunkSizeSel, glass: true)
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "开机时启动", desc: "登录 Mac 后自动打开 Nimbus") {
                        Toggle("", isOn: $launchAtLogin)
                            .labelsHidden()
                            .onChange(of: launchAtLogin) { v in setLaunchAtLogin(v) }
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "退出时记住窗口位置", desc: "下次打开恢复到上次的样子") {
                        Toggle("", isOn: $state.rememberWindowPosition)
                            .labelsHidden()
                            .onChange(of: state.rememberWindowPosition) { _ in
                                state.saveRememberWindowPosition()
                            }
                    }
                    if !launchMsg.isEmpty {
                        Text(launchMsg)
                            .font(.system(size: 12.5))
                            .foregroundColor(state.pal.danger)
                            .padding(.top, 8)
                    }
                }
                .cardStyle(state.pal, padding: 20)
                // v0.5.7：缓存两行已搬去下面独立的缓存卡，这张偏好卡
                // 不再跟着 pulse——点清除只亮缓存卡，显眼、不整页闪。
                .contentShape(Rectangle())
                .onHover { hoveredCard = $0 ? "prefs" : nil }
                .hoverLift(hoveredCard == "prefs" && hoveredRow == nil)
                .onAppear {
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                    downloadDirPath = TransferEngine.defaultDownloadDirectory().path
                    refreshSizes()
                }
                // 回到设置页也刷新（v0.5.3）：切页时 SettingsView 是新
                // 建的，onAppear 本来就会触发；但应用在后台放一阵再
                // 回来、设置页还开着时，onAppear 不会再触发，数字就停
                // 在进页那一刻——所以应用回到前台时也刷一次。
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    refreshSizes()
                }

                // 缓存（v0.5.7，用户 2026-12-01 10:26：缓存那两个单独做
                // 一个卡片）：播放缓存 + 数据目录两行从偏好卡搬出来自成
                // 一张卡，清理反馈的轻 pulse 只亮这张卡，显眼、不整页闪。
                VStack(spacing: 0) {
                    settingRow(title: "播放缓存",
                               desc: "当前 \(fmtSize(streamCacheSize))",
                               descTail: " · 上限 \(state.streamCacheCapGB) GB",
                               descCheck: streamNumCheck, animateDesc: true) {
                        HStack(spacing: 10) {
                            SegControl(labels: ["1 GB", "2 GB", "4 GB"], selection: streamCacheCapSel, glass: true)
                            GhostButton(title: streamClearFlash ? "✓ 已清除" : "清除", glass: true) {
                                clearStreamCache()
                            }
                        }
                    }
                    Divider().opacity(0.4)
                    settingRow(title: "数据目录",
                               desc: "\(LocalStore.appSupportDir().path) · 当前 \(fmtSize(state.dataSize))",
                               descCheck: logsNumCheck, animateDesc: true) {
                        HStack(spacing: 10) {
                            GhostButton(title: "在 Finder 中打开", glass: true) {
                                NSWorkspace.shared.open(LocalStore.appSupportDir())
                            }
                            GhostButton(title: logsClearFlash ? "✓ 已清除" : "清理缓存与日志", glass: true) {
                                clearCacheAndLogs()
                            }
                        }
                    }
                }
                .cardStyle(state.pal, padding: 20)
                // 清理反馈（v0.5.6 引入、v0.5.7 改只亮这张卡）：点清除后
                // 缓存卡亮度轻提 0.10 再淡回，showClearFeedback 里包着
                // withAnimation。
                .brightness(cachePulse ? 0.10 : 0)
                .contentShape(Rectangle())
                .onHover { hoveredCard = $0 ? "cache" : nil }
                .hoverLift(hoveredCard == "cache" && hoveredRow == nil)
                .padding(.top, 16)

                // 全盘 API 授权：横向长条样式（通栏、收矮、标题+状态+按钮
                // 横向排布一行），同页其他分组卡保持原样。
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 12) {
                        Text("全盘 API 授权")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(state.pal.text)
                            .fixedSize()
                        if state.hasToken {
                            HStack(spacing: 6) {
                                Text("已连接")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(state.pal.green)
                                if !state.apiName.isEmpty {
                                    Text("· \(state.apiName)")
                                        .font(.system(size: 14))
                                        .foregroundColor(state.pal.muted)
                                }
                            }
                        } else {
                            Text("未授权")
                                .font(.system(size: 14))
                                .foregroundColor(state.pal.gold)
                        }
                        Spacer()
                        if state.hasToken {
                            GhostButton(title: "重新校验", enabled: !busy, glass: true) {
                                state.send(.xUinfo, "正在校验全盘 API")
                            }
                            DangerButton(title: "清除授权", enabled: !busy, glass: true) {
                                state.send(.clearToken, "正在清除授权")
                            }
                        } else {
                            SecureField("粘贴 access_token", text: $state.tokenInput)
                                .textFieldStyle(.plain)
                                .font(.system(size: 14))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(maxWidth: 320)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(state.pal.inputBg))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(state.pal.inputStroke, lineWidth: 1))
                            PrimaryButton(title: "保存并校验",
                                          enabled: !busy && !state.tokenInput.trimmingCharacters(in: .whitespaces).isEmpty,
                                          glass: true) {
                                state.send(.saveToken(token: state.tokenInput.trimmingCharacters(in: .whitespaces)),
                                           "正在校验令牌")
                            }
                        }
                    }
                    if !state.tokenMsg.isEmpty {
                        Text(state.tokenMsg)
                            .font(.system(size: 13))
                            .foregroundColor(state.pal.muted)
                            .padding(.top, 8)
                    }
                }
                .cardStyle(state.pal, padding: 14)
                .contentShape(Rectangle())
                .onHover { hoveredCard = $0 ? "api" : nil }
                .hoverLift(hoveredCard == "api")
                .padding(.top, 16)

                // bdpan 账号
                VStack(alignment: .leading, spacing: 0) {
                    Text("bdpan 账号")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(state.pal.text)
                    if state.whoami != nil {
                        VStack(spacing: 0) {
                            KVRow(key: "账号", value: state.username.isEmpty ? "—" : state.username)
                            KVRow(key: "会员", value: state.isSvip ? "SVIP" : "普通用户")
                        }
                        .padding(.top, 6)
                    }
                    if !state.logoutArmed {
                        DangerButton(title: "退出登录", enabled: !busy, glass: true) {
                            state.logoutArmed = true
                        }
                        .padding(.top, 10)
                    } else {
                        HStack(spacing: 12) {
                            Text("确认退出登录？退出后需要重新授权。")
                                .font(.system(size: 14))
                                .foregroundColor(state.pal.danger)
                            DangerButton(title: "确认退出", enabled: !busy, glass: true) {
                                state.send(.logout, "正在退出登录")
                            }
                            SmallButton(title: "取消", glass: true) { state.logoutArmed = false }
                        }
                        .padding(.top, 10)
                    }
                }
                .cardStyle(state.pal, padding: 20)
                .contentShape(Rectangle())
                .onHover { hoveredCard = $0 ? "bdpan" : nil }
                .hoverLift(hoveredCard == "bdpan")
                .padding(.top, 16)
            }
            // 各页整体往上提：内容区顶部内边距 22→10（左右 24、下边 24 不变）。
            .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
        }
    }

    /// 清理播放缓存：删 StreamCache/ 下全部缓存文件（正在播的不删，
    /// 播完重开还能走缓存秒开）。不删 token.txt、不删 settings.json。
    /// v0.5.3：清之前先记大小，清完立刻刷两个数字并给反馈——
    /// 哪怕没什么可清，也要明确说出来，不能像死按键。
    /// v0.5.6：反馈改成卡片轻 pulse + 数字淡变 + 数字旁小勾，
    /// 不再弹胶囊提示；没什么可清时也一样亮一下、打个勾。
    private func clearStreamCache() {
        let playing = Set(state.streamPlayer.playing.map { $0.fsId })
        StreamCache.clearAll(except: playing)
        refreshSizes()
        showClearFeedback(button: "stream")
    }

    /// 清理缓存与日志：清 Cache/ 与 Logs/ 的全部内容，再删已完成任务
    /// 遗留的传输状态文件（进行中 / 已暂停 / 失败任务的状态文件保留，
    /// 断点续传不受影响）。不删 token.txt、不删 settings.json。
    /// 只清 Cache/ 与 Logs/，不碰播放缓存（StreamCache/）——
    /// 播放缓存用上面那行的“清除”。v0.5.3：之前这里只刷了数据目录
    /// 的数字，没刷播放缓存的数字，两个数会各说各话；现在两个都刷，
    /// 并且一定给反馈。v0.5.6：反馈改成卡片轻 pulse + 数字淡变 +
    /// 数字旁小勾，不再弹胶囊提示。
    private func clearCacheAndLogs() {
        let keeping = Set(
            state.transferEngine.tasks
                .filter { [.active, .paused, .failed].contains($0.status) }
                .compactMap { $0.saveURL.map { DownloadStateFile.stateFileURL(for: $0) } }
            + state.uploadEngine.tasks
                .filter { [.active, .paused, .failed].contains($0.status) }
                .compactMap { $0.saveURL.map { UploadStateFile.stateFileURL(for: $0) } }
        )
        LocalStore.clearCacheAndLogs()
        LocalStore.removeOrphanedTransferStates(keeping: keeping)
        refreshSizes()
        showClearFeedback(button: "logs")
    }

    private func pickDownloadDir() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = TransferEngine.defaultDownloadDirectory()
        panel.message = "选择默认下载目录"
        // 同 promptSaveLocation：旧版 runModal 同步阻塞、弹出突兀，
        // 改成 beginSheetModal 贴在 Nimbus 窗口上滑入滑出；
        // 找不到主窗口时才回退 runModal。
        guard let window = NSApp.windows.first(where: { $0.title == "Nimbus" }) else {
            guard panel.runModal() == .OK, let url = panel.url else { return }
            TransferEngine.setDefaultDownloadDirectory(url)
            downloadDirPath = url.path
            return
        }
        panel.beginSheetModal(for: window) { [self] response in
            guard response == .OK, let url = panel.url else { return }
            TransferEngine.setDefaultDownloadDirectory(url)
            downloadDirPath = url.path
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            launchMsg = ""
        } catch {
            launchAtLogin = !on
            launchMsg = "设置开机启动失败：\(error.localizedDescription)"
        }
    }

    private func settingRow<Content: View>(title: String, desc: String,
                                           descTail: String = "",
                                           descCheck: Bool = false,
                                           animateDesc: Bool = false,
                                           @ViewBuilder control: () -> Content) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14.5))
                    .foregroundColor(state.pal.text)
                HStack(spacing: 0) {
                    Text(desc)
                        .font(.system(size: 12.5))
                        .foregroundColor(state.pal.faint)
                        // 数字淡变（v0.5.6）：清理后数字从旧值过渡到新值，
                        // 不直接跳变；只对传了 animateDesc 的两行开，
                        // 别让毛玻璃滑杆那行的百分比也跟着排队动画。
                        .contentTransition(.numericText())
                        .animation(animateDesc ? .easeInOut(duration: 0.35) : nil, value: desc)
                    // 数字旁的小勾（v0.5.6）：清理后淡入 + 轻微放大，
                    // 约 1.2 秒后淡出；颜色跟正文走，不用绿色。
                    if descCheck {
                        Text(" ✓")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(state.pal.text)
                            .transition(.opacity.combined(with: .scale(scale: 0.8)))
                    }
                    if !descTail.isEmpty {
                        Text(descTail)
                            .font(.system(size: 12.5))
                            .foregroundColor(state.pal.faint)
                    }
                }
            }
            Spacer()
            control()
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
        .onHover { hoveredRow = $0 ? title : nil }
        .hoverLift(hoveredRow == title)
    }
}
