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

                // 更新日志（v0.5.1 新增）：每次发版在这里记一笔，写清新增、
                // 优化与修复；与 KV 卡同宽 640。
                VStack(alignment: .leading, spacing: 0) {
                    Text("更新日志")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(state.pal.text)
                        .padding(.bottom, 12)
                    changelogSection(version: "v0.5.21", date: "2026-12-02", items: [
                        "转存页按演示页原样改了三处（0.5.20 跟演示页对不上，这版逐字照做）：一是顺序——现在是 ① 粘贴链接 → ② 选择文件 → ③ 存入位置，0.5.20 把存入位置和选择文件放反了；二是一开始页面只有步骤 1，链接识别出来、分享加载完，步骤 2、3 才滑出来，0.5.20 一开始全摊开；三是存入位置一开始只有“手动选择”这一行，不存任何文件夹、没有根文件夹那一行、也不自带音乐、视频两个位置，点“手动选择”就是打开文件夹选择、自己选存到哪里，其他位置只由用户在齿轮“管理存储位置”里自己建，加完才出现在列表里，手动选择永远在最下面，默认不选中任何文件夹，老设置里残留的两个默认值这版也一并清掉。存入位置点不动也修了：行整行都是点按区（中间空白也能点）、悬停有提亮，点下去立刻有勾号和高亮，点按只改一个值；管理面板也重写了，改名改路径改图标先填草稿、点保存才写回，0.5.20 是边打字边改设置，输入框反复丢焦点、没法正常改。标题下面的副标题小字也拿掉了。转存本身、自动加载、勾选、结果行、图标、按钮、动画都不变。",
                    ])
                    changelogSection(version: "v0.5.20", date: "2026-12-02", items: [
                        "转存页重写：粘贴链接自动识别提取码、自动加载分享内容，不用再点“浏览”，链接框右端 × 一键清空整页重来；文件列表勾选框与行分开点——点框勾选，点文件夹名进目录、点文件名勾选，0.25 秒延迟的老 hack 拿掉，面包屑回上级，实时显示“已选 N 项，共 X GB”；存入位置改成常用预设（音乐、视频，右上角齿轮管理，可自己新建、改名、改路径、换图标，存在设置里），最下面永远是手动选择；一个大转存按钮——选了文件就转存选中，没选就转存整包；转存结果只有一行字（成功“已存入 N 个文件”点 OK 清空，失败“转存失败”点 Clear 清空），没有任务卡、没有历史，失败一律灰字、没有红字；文件列表展开、结果行出现都有淡入淡出；文件图标与文件页同一套苹果原生图标，按钮也全是苹果原生样式。转存本身还是只走 bdpan（开放 API 没有转存接口），先落 bdpan 区再归位，界面上不体现这两步；上传、下载、播放、玻璃、滑杆、回收站都不动。",
                    ])
                    changelogSection(version: "v0.5.19", date: "2026-12-02", items: [
                        "上传按 baidunetgo 的方法改了，但还是走官方 API（precreate → superfile2 → createFile，access_token 不变，31363 那套恢复逻辑也不动，不走 PCS 网页接口、不用 BDUSS）：分片大小按文件自动定——8GB 以下 4MB、8–32GB 16MB、32GB 以上 64MB，设置里“上传分片大小”那行拿掉了，不用手动改；分片并行改成抢活模式，哪个 worker 空闲就领下一片没传完的，断点续传已传完的分片直接跳过不重传；分片失败重试前停一下（第几次重试停几秒），不再立刻重打。上传并发（默认 4）还在设置里，下载、播放、界面都不动。",
                    ])
                    changelogSection(version: "v0.5.18", date: "2026-12-02", items: [
                        "下载速度回来了：下载改回一个分片一个请求（整块 Range 一次拉完），但不再等整块到手才写盘——用系统流式取数边到边写，256KB 一攒即写盘、即报进度，进度还是顺滑的、速度回到最开始的水平。之前 0.5.2 为了让进度顺滑，把一个分片切成 1MB 子块串行拉，请求数变 4 倍、每路同时只传 1MB，速度掉到了 10MB/s 左右。60 秒没数据就换链重试、整块收满才算成功、断点续传这些都不变；上传、播放、界面都不动。",
                    ])
                    changelogSection(version: "v0.5.17", date: "2026-12-02", items: [
                        "黑色、白色主题的操作条都回到 v0.5.4 的配方：深色是 .hudWindow 毛玻璃（NSVisualEffectView）+ 白渐变（0.13/0.045/0.07）+ 1px 亮边（白 0.42/0.22/0.10）+ 阴影黑 0.38/21/9；浅色是 v0.5.0 的 G 方案——全透明玻璃，不用 .hudWindow（它自带深色底，会把条子染暗），只靠 ultraThinMaterial 的模糊 + 一丝白亮面，1px 亮边（白 0.65/0.35/0.20）+ 阴影黑 0.20/24/10；两个主题都是胶囊圆角 999，不再走原生 .glassEffect（.regular 在纯色底上看着发闷）。透明主题的操作条不动（仍是原生玻璃 .clear、圆角 20），弹窗、窗口透明度滑杆、纯色背景、点空白处关弹窗也都不动。",
                    ])
                    changelogSection(version: "v0.5.16", date: "2026-12-02", items: [
                        "弹窗透明度拿掉了：苹果的玻璃本来就没有不透明度参数，之前用 .regular 与 .clear 两层玻璃交叉淡变来绕路，结果两层没尺寸的玻璃胀满整窗——弹窗一开整窗都上了一层雾，还看不见卡片边，点空白处也关不掉。现在弹窗回到一层原生玻璃、直接画在卡片上（透明主题 .clear，浅色、深色 .regular，圆角 22），玻璃只在卡片里、只有主窗口加弹窗两个窗口，雾没了，点空白处关弹窗也通了。窗口透明度滑杆保留（0–60%，默认 0% 纯白），窗口纯色平铺、点空白处关弹窗、操作条玻璃都不动。",
                    ])
                    changelogSection(version: "v0.5.15", date: "2026-12-02", items: [
                        "点空白处关弹窗回来了：主窗口加弹窗总共就两个窗口，点弹窗外面的空白处就关掉最上面那个（右上角 × 也还能关）。接住点按的是一层完全看不见的点按层，不压暗、不模糊、不留任何可见的东西；v0.5.12 时这层点按总被文件列表自己的空白点按抢走、点了没反应，这版两处一起改——点按层用真实画出来的黑 0.001（肉眼与全清无异，但命中测试一定能接住），文件列表的空白点按在弹窗打开时直接让路。",
                        "0% 透明度现在是真正的纯白：以前 0% 画的根本不是纯白，是浅灰渐变（240,241,247 → 216,218,228）加三团蓝紫青柔光，盖在半透明窗口上，看着就是发灰、发透。现在浅色、深色主题的背景是一块纯色平铺——浅色纯白 255，深色中间调 43,40,51；渐变和柔光的代码整个拿掉。透明度滑杆不变（0–60%，默认 0%），拉高时背景仍淡到零、桌面清晰地透上来；透明主题整窗全透不受影响；弹窗仍是全软件唯一的玻璃。",
                    ])
                    changelogSection(version: "v0.5.14", date: "2026-12-02", items: [
                        "拿掉夹在主窗口和弹窗之间的那层雾：浅色、深色主题拉高窗口透明度时，渐变和柔光现在一起淡到零——0% 时全实、桌面一点也透不进来，60% 时渐变和柔光全淡没了，只剩透明窗口底，桌面清晰地透上来。原来渐变只收到 40% 就停了，半透白底加柔光蒙在清晰桌面上，整页还是像蒙了一层雾；主窗口加弹窗总共就两个窗口，中间不该再多一层。窗口透明度滑杆保留（0–60%，默认 0% 纯白），实时模糊层仍不铺，透明主题整窗全透不受影响；弹窗仍是全软件唯一的玻璃，弹窗透明度滑杆、.regular 与 .clear 的交叉淡变、全窗遮罩已去掉（只弹卡片、用 × 关）都不变。",
                    ])
                    changelogSection(version: "v0.5.13", date: "2026-12-02", items: [
                        "去雾：浅色、深色主题拉高窗口透明度时，不再铺透桌面的实时模糊层——以前是糊掉的桌面加半透白底，整页像蒙了雾；拿掉之后桌面清晰地透上来，和调参页右边、和透明主题一个样子。0% 纯白默认不动，渐变和柔光仍随透明度收；两个滑杆的范围和默认值都不变。",
                        "弹窗不再铺全窗遮罩层：以前弹窗一开，整个窗口上就盖一层透明遮罩，点外面由它接住，点按还总被文件列表自己的空白点按抢走，点了也没反应、看着像卡住。现在只弹卡片本身：窗外点按直接落到后面的文件列表上，弹窗只由右上角 × 或自己的关闭动作关掉，不再铺任何遮罩、也不加压暗或模糊。",
                    ])
                    changelogSection(version: "v0.5.12", date: "2026-12-02", items: [
                        "设置页新增两个透明度滑杆：窗口透明度 0–60%，默认 0% 纯白实底——背景不透明度约等于 1 减透明度，0% 时关掉透桌面的毛玻璃层、背景真正实底，60% 时背景只剩约 40% 不透明（超出老“毛玻璃程度”滑杆的范围，老滑杆只到约 42% 透明）；老设置按公式一次性换算过来。透明主题整窗本来就是全透，窗口滑杆在该主题下置灰不可调。弹窗透明度滑杆三个主题都能调：浅色、深色在 .regular 与 .clear 之间调节（0% 是现在的样子、60% 最透），透明主题本来就是 .clear、往右是加磨砂；只调弹窗，操作条玻璃不动。",
                    ])
                    changelogSection(version: "v0.5.11", date: "2026-12-02", items: [
                        "深色、浅色主题的弹窗与操作条改用苹果原生 Liquid Glass 的 .regular：.clear 是背板玻璃，透明主题后面是照片壁纸、颜色多，糊出来就透亮；深色、浅色后面是纯色底，没颜色可透，.clear 就只剩一片白/一片黑。换成带一点霜和底色的 .regular 后，纯色底上也能看出来是玻璃，字也好读；透明主题仍用最透的 .clear。设置页玻璃按钮和缓存清除不动。",
                    ])
                    changelogSection(version: "v0.5.10", date: "2026-12-02", items: [
                        "深色、浅色主题的弹窗与操作条也换成苹果原生 Liquid Glass：三个主题全部只用系统 .glassEffect（.clear），不再手调白底、模糊 px、饱和 %，模糊、饱和、亮度、亮边全由系统自己做，像 iPad 控制中心那样晶莹剔透；圆角不变（弹窗 22、操作条 20），遮罩仍是一层清、周围只有浅浅阴影。文字颜色不变（深色近白、浅色深色），v0.5.8 的手调玻璃只留作 macOS 26 以下的回退。设置页所有按钮也换成同款透明玻璃（.clear，最透的那个变体）：分段选择、清除、在 Finder 中打开、清理缓存与日志、重新校验、清除授权、保存并校验、退出登录等，标签、功能、布局不变，清除按钮短暂显示“✓ 已清除”不变，缓存卡轻 pulse + 数字淡变也不动。",
                    ])
                    changelogSection(version: "v0.5.9", date: "2026-12-02", items: [
                        "透明主题的弹窗与操作条试用苹果原生 Liquid Glass：不再手调白底、模糊 px、饱和 %，改用系统 .glassEffect（.clear），模糊、饱和、亮度、亮边全由系统自己做，像 iPad 控制中心那样晶莹剔透；圆角不变（弹窗 22、操作条 20），遮罩仍是一层清、周围只有浅浅阴影。深色、浅色主题很好、一字不动，缓存清除也不动。注：.glassEffect 是 macOS 26 才有的 API，低于 macOS 26 时自动回退到 v0.5.8 的手调玻璃。",
                    ])
                    changelogSection(version: "v0.5.8", date: "2026-12-01", items: [
                        "弹窗与操作条按用户点选确认的参数改：周围模糊 0px、不加饱和、不压暗，背景直接透上来；弹窗与操作条本身白底 12% + 顶部亮面，自身模糊 20px（用最接近的原生毛玻璃 thinMaterial，约 22px，贴近 20px 目标）、饱和 100%；1px 半透明白边 + 顶部亮线，阴影很轻。三个主题统一。缓存清除已确认没问题，这版不动。",
                    ])
                    changelogSection(version: "v0.5.7", date: "2026-12-01", items: [
                        "设置页缓存单独成卡：播放缓存、数据目录两行从偏好卡搬出来自成一张缓存卡，点清除时轻 pulse 只亮这张缓存卡，显眼、不整页闪；数字淡变 + 数字旁小勾、按钮短暂显示“✓ 已清除”不变，仍不弹任何提示、不留常驻小字。",
                        "弹窗与操作条按用户点选确认的参数改：周围模糊 0px、不加饱和、不压暗，背景直接透上来；弹窗与操作条本身白底 12% + 顶部亮面，自身模糊 3px、饱和 100%；1px 半透明白边 + 顶部亮线，阴影很轻。三个主题统一。注：SwiftUI 最轻的原生毛玻璃也约 10px、会超调 3px 目标，所以本体不铺毛玻璃层、用纯 12% 平铺贴近 3px。",
                    ])
                    changelogSection(version: "v0.5.6", date: "2026-12-01", items: [
                        "弹窗与操作条全部换成 iPad 版玻璃：遮罩轻模糊（约 10px）+ 饱和 160%，壁纸颜色和文件行还认得出来；弹窗本身白底 38% + 自己模糊约 22px，壁纸颜色透进来、亮而不脏；1px 半透明白边 + 顶部亮线，阴影很轻。三个主题统一。",
                        "清理反馈换成卡片轻 pulse + 数字自己动：玻璃胶囊提示整个拿掉，不再弹任何提示；点清除后整张设置卡轻亮一下，被清的数字从旧值淡变到新值，数字旁边打个小勾、约 1.2 秒后淡出，按钮仍短暂显示“✓ 已清除”，不留常驻小字。",
                    ])
                    changelogSection(version: "v0.5.5", date: "2026-12-01", items: [
                        "深色、浅色主题的操作条与小弹窗也换成透明主题那套玻璃：白底 12% 平铺 + 顶部亮面 + 细亮边，遮罩一层清、不压暗、不模糊背景，背景保持锐利；字仍按各主题走（深色白字、浅色黑字），可读性不变。",
                        "清理提示变轻了：进场 0.2 秒淡入 + 轻微放大上浮，共可见 1.8 秒，退场 0.25 秒淡出，不再突然出现、停 2.6 秒；文案不变，仍不留常驻小字。",
                    ])
                    changelogSection(version: "v0.5.4", date: "2026-12-01", items: [
                        "透明主题弹窗与操作条按用户调参改：周围模糊 1px、白底 12%、弹窗内不模糊、饱和 100%——不用背景模糊的方法，背景保持锐利、直接透上来，亮靠顶部亮面 + 细亮边。深色、浅色主题的弹窗与操作条恢复原样，一字不动。",
                        "设置页清理反馈换成会自己消失的提示：点的按钮短暂显示“✓ 已清除”，数字当场更新，再加一个玻璃胶囊提示 2.6 秒后自动消失，不再留常驻小字。",
                    ])
                    changelogSection(version: "v0.5.3", date: "2026-12-01", items: [
                        "设置页清理有反馈了：点“清除”或“清理缓存与日志”后会明确显示清掉了多少（没什么可清也会说一声），两个数字立刻刷新，不再像死按键；两个按钮各清各的——“清除”只清播放缓存，“清理缓存与日志”只清缓存与日志，互不干扰。",
                        "设置页数字每次进页都刷新：每次点进设置、应用回到前台时都重新算一遍播放缓存和数据目录大小；不做每秒轮询。修复“清理缓存与日志”后播放缓存数字不刷新的问题。",
                    ])
                    changelogSection(version: "v0.5.2", date: "2026-12-01", items: [
                        "播放改成单视频：一次只播一个，开新视频自动关旧的，不再两个互相抢带宽（实测两个一起播，第二个只有几百 KB/s）；关视频（IINA 没关）5 秒内传输页消失。",
                        "传输丝滑化：下载、上传、播放取数都改成边到边报进度——下载按 1MB 子块逐个拉、到手即写盘；上传按发出的字节报进度；播放取数按 256KB 子块拉、边到边写缓存、边到边给 IINA；子块 15/60 秒无响应即超时换链重试，不再让一个慢块钉死几分钟（参考 baidunetgo / BaiduPCS-Go 的 64KB 流式读写）。上传分片重试由 3 次改成 5 次。",
                        "界面：透明主题所有小弹窗改成背景模糊 + 透明玻璃（遮罩不再是深色压暗，白底降到几乎没有，阴影收弱）；浅色主题小弹窗也用同一套 Liquid Glass；深色主题保持不变。传输页正在播放加速度显示，不加进度条。",
                    ])
                    changelogSection(version: "v0.5.1", date: "2026-11-30", items: [
                        "播放优化：拖动秒切——拖动时立即取消旧预取，新位置全并发抢取，首个 256KB 到就出画面，不再等整块；首帧并行拉文件头、moov 尾与首块；预取窗口扩大到约 64MB；播放并发跟随下载并发设置。",
                        "播放修复：关闭 IINA 窗口（或断开连接）8 秒后自动停止并释放名额，不再占着 2 个名额；缓存按实际下载字节计、不再预分配整文件，超出上限自动清理远离播放位置的旧片段，单个大文件也不再撑爆上限。",
                        "界面：操作条与小弹窗在浅色、透明主题改为 iOS 26 Liquid Glass（半透明乳白玻璃 + 真模糊 + 亮边）；深色主题保持不变；播满 2 个时 IINA 按钮变灰并悬停提示，不再用红色大字。",
                    ])
                    changelogSection(version: "v0.5.0", date: "2026-11-30", items: [
                        "新增流媒体播放：视频不用下载完就能用 IINA 播（本地中转 + 并行拉取 + 磁盘缓存 + 预取 + 链接过期自动刷新），最多同时播 2 个；任务页顶部可看正在播放。",
                        "新增下载设置：并发（2/4/8/12/16）、分片（1/2/4/8MB）可调；播放缓存上限（1/2/4GB）可调、可清理。",
                        "修复上传 errno 31363：createFile 补传 uploadid，38.7MB 文件上传恢复正常。",
                    ])
                }
                .frame(maxWidth: 640)
                .cardStyle(state.pal, padding: 20)
                .padding(.top, 22)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    private func changelogSection(version: String, date: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(version)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(state.pal.text)
                Text(date)
                    .font(.system(size: 12.5))
                    .foregroundColor(state.pal.muted)
            }
            .padding(.bottom, 2)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 6) {
                    Text("•").foregroundColor(state.pal.muted)
                    Text(item).foregroundColor(state.pal.muted)
                }
                .font(.system(size: 13.5))
                .lineSpacing(3)
            }
        }
        .padding(.bottom, 14)
    }
}
