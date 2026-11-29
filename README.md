# Nimbus v0.3.0（Swift 原生版）

Nimbus —— 百度网盘的轻量图形壳子，Swift + SwiftUI 原生重写版。双引擎驱动：百度官方 bdpan CLI 负责转存、分享与登录，自研全盘 API（xpan）负责全盘文件浏览、文件管理和回收站。界面照定版设计稿用 SwiftUI 声明式还原：系统毛玻璃、深紫灰底加柔光、左侧边栏、文件信息栏、系统曲线弹窗动画。

适用：Apple Silicon（M 系列芯片）的 Mac，macOS 13 或更高。

## 构建

本工程是 SwiftPM 包（无 .xcodeproj），需要 macOS + Xcode 命令行工具：

```bash
bash packaging/assemble.sh   # swift build -c release + 组装 build/Nimbus.app（ad-hoc 签名）
cd build && ditto -c -k --keepParent Nimbus.app Nimbus-app.zip
```

GitHub Actions（`.github/workflows/build.yml`）在 macos-14 上跑同样的流程，组装后会校验 Info.plist 的图标键、Resources 内容与 icns 文件头，并把 `Nimbus-app.zip` 作为 artifact 上传。

工程结构：

- `Sources/Nimbus/NimbusApp.swift` — 入口与窗口配置
- `Sources/Nimbus/AppState.swift` — 全局状态、任务调度与结果处理、导航、设置存取、性能采样
- `Sources/Nimbus/Engine.swift` — bdpan 子进程调用与 JSON 解析、转存/分享复合流程、任务队列
- `Sources/Nimbus/Xpan.swift` — 全盘 API 客户端与 token 本地存取
- `Sources/Nimbus/Theme.swift` — 调色板、毛玻璃背景、通用控件
- `Sources/Nimbus/RootView.swift` — 侧边栏、顶栏、登录/检查页
- `Sources/Nimbus/{Dashboard,Files,Transfer,Recycle,Settings,Perf,About}View.swift` — 各页面
- `Sources/Nimbus/Modals.swift` — 分享/选文件夹/正文弹窗
- `packaging/` — Info.plist、组装脚本、随包资源（bdpan 二进制、login.sh、VERSION、AppIcon.icns）

## 安装

1. 解压 `Nimbus-app.zip`，把 `Nimbus.app` 拖进「应用程序」文件夹。
2. 首次打开若提示「已损坏」或被拦截（本应用未做苹果开发者签名），在「终端」执行：
   ```bash
   xattr -dr com.apple.quarantine /Applications/Nimbus.app
   codesign --force --deep --sign - /Applications/Nimbus.app
   ```
   然后正常双击打开即可。每次更新版本后需要重跑一遍这两行。
3. 若 Dock / 启动台里的图标显示为黑色或通用占位图（旧版本图标缓存未刷新）：先退出 Nimbus，把 Dock 上的旧图标拖出 Dock 移除，再从「应用程序」重新打开一次，图标即会恢复正常。

## 首次使用：两份授权

应用需要两份互相独立的授权（与旧版同路径，老用户无需重新授权）：

**1. bdpan 登录（转存 / 分享用）**
打开应用停在登录页 → 阅读安全须知并勾选同意 →「打开授权页面」在浏览器完成百度授权 → 回到应用点「我已授权，完成登录」。有效期约 30 天。授权后 bdpan 只能访问网盘中「我的应用数据 / bdpan」文件夹。

**2. 全盘 API 授权（全盘浏览 / 回收站 / 移动归位用）**
到「设置」页的「全盘 API 授权」区，粘贴百度网盘开放平台的 access_token，点「保存并校验」。
- 令牌只保存在本机 `~/Library/Application Support/BdPan/token.txt`（权限 0600），不上传、不随应用分发；应用内也没有内置任何令牌。
- 未授权时应用照样能用：文件页只显示 bdpan 区，转存只能存进 bdpan 区，回收站与跨区移动不可用，页面上会有黄色提示。
- 令牌过期后重新粘贴一枚新的即可；也可以在设置页一键清除授权。

不要把 `token.txt`、`~/.config/bdpan/` 里的配置文件发给任何人，它们等同于账号钥匙。

## 功能

- **仪表盘**：存储用量（优先全盘 API 的 quota，回退 bdpan quota）、账号与 SVIP 状态、双引擎连接状态、快速入口、本次运行的操作动态。
- **文件**：全盘浏览（有全盘令牌时）或 bdpan 区浏览；图标 / 列表两种视图、分类筛选、顶部搜索（回车走全盘搜索）。单击选中文件，右侧出现信息栏：预览、类型 / 大小 / 修改与创建时间 / 路径，以及四个动作——
  - **修改**：行内重命名（走全盘 API）。
  - **移动**：弹窗里选目标文件夹（走全盘 API）。
  - **分享**：点开才弹分享窗（有效期 7 / 30 天 / 永久），点「生成」才请求接口；全盘文件会先自动复制一份到 bdpan 区的「分享中转」文件夹再生成链接，原文件不动。提取码由百度自动生成，暂不支持自定义。
  - **删除**：红色按钮，二次确认；有全盘令牌走 API 删除（进回收站），否则用 bdpan rm 删 bdpan 区文件。
  - bdpan 区文档还可「读正文」（沿用 bdpan 的文档解析）。
- **转存**：粘贴分享链接 + 提取码 → 浏览勾选 → 选「存入位置」（默认 bdpan 区；有全盘令牌时可任选全盘文件夹）→ 后台先转存到 bdpan 区、再用全盘 API 自动移动归位，界面上就是一步到位。
- **回收站**：与百度网盘官方回收站同一份数据（走全盘 API）：恢复、彻底删除、右上角清空回收站（均需全盘令牌）。
- **设置**：界面风格（深色透明 / 浅色 / 跟随系统，真实切换配色并记住）、默认分享有效期、本地缓存大小与清理、全盘 API 授权管理、bdpan 退出登录（二次确认）。
- **性能**：本进程 CPU / 内存实时占用（每秒采样，带小折线）、bdpan 与全盘 API 的本次调用次数。
- **关于**：Nimbus 版本 0.3.0、引擎构成、GitHub 链接（占位）。

## 已知限制

- 回收站接口使用百度开放平台 xpan 的 `listrecycle` / `restore` / `delete`（fsidlist）方法，清空 = 列表后批量彻底删除；若百度调整接口，回收站页会直接显示接口报错，不会假装成功。
- 分享的提取码由百度生成，不支持自定义（bdpan 引擎没有此参数）。
- 启动日志会写到 `~/Library/Logs/BdPan/startup.log`，遇到启动问题可看这个文件。
- 若检查登录状态超过 8 秒无结果，会自动跳到登录页并说明原因，不会无限停在检查页。
