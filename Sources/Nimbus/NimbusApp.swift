import SwiftUI
import AppKit

@main
struct NimbusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
        }
        // 全窗口圆角（照 Clash 那种一体圆角、无直角标题栏条）：
        // .titleBar 会在窗口顶部画一条系统标题栏（直角、不透明），
        // RootView 的 clipShape 只能裁 SwiftUI 内容、裁不到它，
        // 所以顶栏永远是方的。改成 .hiddenTitleBar：标题栏隐藏，
        // 系统只保留左上角红绿灯（仍由系统画、可点），内容顶到窗口
        // 边缘，再由 RootView 的 clipShape(28) 统一裁圆角（须与
        // configureNimbusWindow 里 contentView 的 layer 圆角同值，
        // 否则露出的是两处里较小的那个）；
        // 侧边栏顶部已留出红绿灯位置（见 SidebarView）。
        // 最小尺寸与可缩放行为不变（.contentMinSize + minSize 980×640）。
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var frameObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async {
            // 只作第一遍尽力设置：窗口可能还没建出来（见下面 WindowAccessor
            // 的注释），这一遍落空也不怕，真正的配置由 WindowAccessor 兜底。
            for window in NSApp.windows {
                _ = configureNimbusWindow(window)
            }
            // 记住窗口位置：开着时恢复上次 frame（UserDefaults "windowFrame"）
            if UserDefaults.standard.object(forKey: "rememberWindowPosition") as? Bool ?? true,
               let saved = UserDefaults.standard.string(forKey: "windowFrame"),
               let window = NSApp.windows.first {
                let frame = NSRectFromString(saved)
                if frame.width >= 980, frame.height >= 640,
                   let screen = window.screen ?? NSScreen.main,
                   screen.visibleFrame.intersects(frame) {
                    window.setFrame(frame, display: true)
                }
            }
        }
        // 窗口移动/缩放时落盘 frame（只在记住位置开着时写）
        let center = NotificationCenter.default
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            let obs = center.addObserver(forName: name, object: nil, queue: .main) { note in
                guard UserDefaults.standard.object(forKey: "rememberWindowPosition") as? Bool ?? true,
                      let window = note.object as? NSWindow,
                      window.title == "Nimbus" else { return }
                UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "windowFrame")
            }
            frameObservers.append(obs)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        if UserDefaults.standard.object(forKey: "rememberWindowPosition") as? Bool ?? true,
           let window = NSApp.windows.first(where: { $0.title == "Nimbus" }) {
            UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: "windowFrame")
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// 红绿灯修复（任务 7）：统一的窗口配置入口，AppDelegate 与 WindowAccessor
/// 共用一处，避免两处逻辑分叉。返回 true 表示本次改动了至少一项（调用方
/// 据此决定是否下一 runloop 再补设一次）。所有赋值都是幂等的：值已对时
/// 不写，避免反复触发布局。关键两项：titlebarAppearsTransparent = true +
/// styleMask 加入 .fullSizeContentView，让内容区从窗口顶开始、深色背景
/// 一直延伸到红绿灯下方；再配 backgroundColor = .clear + isOpaque = false，
/// 标题栏区域不再按系统默认浅色绘制（截图里的浅紫色带就是它）。
/// 不要改回 .titleBar（会丢圆角）。isMovableByWindowBackground = false
/// 是旧修法：三指滑动曾被当成拖窗口，拖动只留给顶栏 DragHandleView。
/// 全部是 macOS 13 可用 API。
@discardableResult
func configureNimbusWindow(_ window: NSWindow) -> Bool {
    var changed = false
    if window.title != "Nimbus" { window.title = "Nimbus"; changed = true }
    let minSize = NSSize(width: 980, height: 640)
    if window.minSize != minSize { window.minSize = minSize; changed = true }
    if window.isOpaque { window.isOpaque = false; changed = true }
    if window.backgroundColor?.isEqual(NSColor.clear) != true {
        window.backgroundColor = .clear; changed = true
    }
    if !window.titlebarAppearsTransparent {
        window.titlebarAppearsTransparent = true; changed = true
    }
    if !window.styleMask.contains(.fullSizeContentView) {
        window.styleMask.insert(.fullSizeContentView); changed = true
    }
    if window.isMovableByWindowBackground {
        window.isMovableByWindowBackground = false; changed = true
    }
    // 整个窗口外层圆角（2026-11-29 用户要求：按苹果的来、再大再圆润，
    // 包括红绿灯那一侧）：系统标题栏窗口默认只有约 10pt 圆角；本窗口
    // 已是透明底（isOpaque=false、backgroundColor=.clear）+ 内容铺满
    // 标题栏，所以直接给内容视图的 layer 设圆角并裁剪，四个角一起变圆。
    // 取 28pt：比系统默认大近三倍，红绿灯按钮（左上角约 20pt 处）仍在
    // 裁剪圆弧内，不会被切掉；窗口阴影仍按系统轮廓画，几乎看不出差别。
    if let contentView = window.contentView {
        contentView.wantsLayer = true
        if contentView.layer?.cornerRadius != 28 {
            contentView.layer?.cornerRadius = 28; changed = true
        }
        if contentView.layer?.masksToBounds != true {
            contentView.layer?.masksToBounds = true; changed = true
        }
    }
    return changed
}

/// 红绿灯修复（任务 7）：挂在视图层级里的窗口配置器（挂在 RootView 最外层）。
/// 根因见下：AppDelegate 的 applicationDidFinishLaunching + DispatchQueue.main.async
/// 遍历 NSApp.windows 不可靠——SwiftUI 的 WindowGroup 窗口是懒创建的，delegate
/// 回调 + 一个 runloop 后窗口仍可能没建出来，循环遍历到空列表就静默什么都没做；
/// 即使当时窗口已在，之后 SwiftUI 仍可能按自己的 .hiddenTitleBar 把窗口配置
/// 改回默认，而 delegate 再也不会跑第二遍。结果就是 fullSizeContentView 从未
/// 真正落到窗口上：内容区从标题栏下方才开始，BackgroundView 再黑也盖不到
/// 标题栏那 28pt，系统按默认浅色画出一条浅紫色带，与深色界面割裂。
/// WindowAccessor 不一样：它的 NSView 就长在真正的窗口内容层级里，
/// view.window 非空当且仅当它已挂到真窗口上——不用再猜 NSApp.windows 里
/// 哪一个是真窗口；viewDidMoveToWindow 在每次挂上（新建、换窗口）时由
/// AppKit 保证调用，updateNSView 在每次 SwiftUI 重绘时重设一次，所以配置
/// 一定落在真窗口上，且即使被改回去也会在下一次重绘时纠回来；再加一次
/// 下一 runloop 的补设，盖住 SwiftUI 可能在同轮里后设置的默认值。
/// macOS 13 可用 API（NSViewRepresentable + viewDidMoveToWindow）。
struct WindowAccessorView: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowAccessorNSView {
        WindowAccessorNSView()
    }

    func updateNSView(_ nsView: WindowAccessorNSView, context: Context) {
        nsView.applyToWindow()
    }
}

final class WindowAccessorNSView: NSView {
    /// view.window 出现/变化时必调（AppKit 保证）：此时 window 就是 SwiftUI
    /// 真正用的那个窗口。
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyToWindow()
    }

    func applyToWindow() {
        guard let window = window else { return }
        // 若本次改动了配置，下一 runloop 再补设一次；configure 是幂等的，
        // 没改动时就是一次空检查，不会反复触发布局。
        if configureNimbusWindow(window) {
            DispatchQueue.main.async { [weak window] in
                guard let window = window else { return }
                _ = configureNimbusWindow(window)
            }
        }
    }
}

/// 顶部拖拽手柄：28pt 高、通栏宽的透明 NSView，作顶栏的 .background
///（见 RootView.TopBarView）。点空白处拖动窗口；按钮、输入框等控件
/// 在它上面，点控件不受影响（控件先收到点击）；红绿灯按钮由系统画在
/// 内容之上，不会被盖住。isMovableByWindowBackground 已关（false），
/// 只有这里能拖顶栏，三指滑动/滚动不再被当成拖窗口。
struct DragHandleView: NSViewRepresentable {
    func makeNSView(context: Context) -> DragHandleNSView {
        DragHandleNSView()
    }

    func updateNSView(_ nsView: DragHandleNSView, context: Context) {}
}

final class DragHandleNSView: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}
