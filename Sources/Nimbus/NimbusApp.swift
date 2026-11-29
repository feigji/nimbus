import SwiftUI
import AppKit
import ObjectiveC

@main
struct NimbusApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    init() {
        enableNimbusKeyWindow()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(state)
        }
        // 无边框窗口（2026-11-30）：量过截图，系统标题栏窗口的框只有
        // 约 12pt 圆角，顶上那条浅紫色带就是系统标题栏，不透明，盖住
        // 了内容顶部的圆角，clipShape/layer 设 28pt 也裁不到它。
        // 所以窗口直接去掉标题栏（.hiddenTitleBar 只是声明，真正去
        // 标题栏在 configureNimbusWindow 里删 .titled），形状完全由
        // 内容决定；红绿灯由 RootView 的 TrafficLightsOverlay 用 SwiftUI
        // 自己画，拖动走顶栏 DragHandleView。最小尺寸与可缩放行为不变
        // （.contentMinSize + minSize 980×640）。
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

/// 让无边框窗口能成为 key 窗口（2026-11-30）：删 .titled 后，
/// NSWindow 默认 canBecomeKey/canBecomeMain 返回 false（没标题栏的窗口
/// 默认不能成为 key 窗口），于是整个窗口按“非激活”渲染——设置页的
/// 毛玻璃滑杆从蓝色变灰就是这个原因（标准 Slider 在非 key 窗口里是
/// 灰的），搜索框、重命名输入框也收不到键盘输入；自定义红绿灯的点按
/// 也可能被当成“先激活窗口”吞掉一次。SwiftUI 的 WindowGroup 不让换
/// NSWindow 子类，所以把 NSWindow 的这两个 getter 换掉：标题是 Nimbus
/// 的窗口返回 true，其余窗口走原实现。只换一次。
/// 注意：滑杆本身的代码一个字没动（SettingsView 里就是普通 Slider），
/// 变灰不是改了设置页，是删标题栏的连带反应。
private func enableNimbusKeyWindow() {
    struct Once { static var done = false }
    guard !Once.done else { return }
    Once.done = true
    let cls: AnyClass = NSWindow.self
    for sel in [#selector(getter: NSWindow.canBecomeKey),
                #selector(getter: NSWindow.canBecomeMain)] {
        guard let method = class_getInstanceMethod(cls, sel) else { continue }
        let originalIMP = method_getImplementation(method)
        let block: @convention(block) (AnyObject, Selector) -> Bool = { obj, _ in
            if let window = obj as? NSWindow, window.title == "Nimbus" {
                return true
            }
            typealias Fn = @convention(c) (AnyObject, Selector) -> Bool
            let fn = unsafeBitCast(originalIMP, to: Fn.self)
            return fn(obj, sel)
        }
        method_setImplementation(method, imp_implementationWithBlock(block))
    }
}

/// 无边框窗口配置（原“红绿灯修复”任务 7 的统一入口，AppDelegate 与
/// WindowAccessor 共用一处，避免两处逻辑分叉）。返回 true 表示本次改动了
/// 至少一项（调用方据此决定是否下一 runloop 再补设一次）。所有赋值都是
/// 幂等的：值已对时不写，避免反复触发布局。关键改动（2026-11-30）：
/// 直接删 .titled——量过截图，系统标题栏窗口的框只有约 12pt 圆角，顶上
/// 那条浅紫色带就是系统标题栏，不透明，盖住了内容顶部的圆角，
/// clipShape/layer 设 28pt 也裁不到它；没有标题栏就没有那条带，窗口
/// 形状完全由内容（RootView clipShape 28 + 下面 contentView layer 28）
/// 决定。保留 .closable/.miniaturizable/.resizable：窗口可缩放、可成为
/// key 窗口（键盘输入靠它；红绿灯现在由 SwiftUI 的 TrafficLightsOverlay
/// 自己画，不再依赖系统按钮）。isMovableByWindowBackground = false 是旧修法：
/// 三指滑动曾被当成拖窗口，拖动只留给顶栏 DragHandleView。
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
    if window.isMovableByWindowBackground {
        window.isMovableByWindowBackground = false; changed = true
    }
    if window.styleMask.contains(.titled) {
        window.styleMask.remove(.titled); changed = true
    }
    if !window.styleMask.contains(.resizable) {
        window.styleMask.insert(.resizable); changed = true
    }
    if !window.styleMask.contains(.closable) {
        window.styleMask.insert(.closable); changed = true
    }
    if !window.styleMask.contains(.miniaturizable) {
        window.styleMask.insert(.miniaturizable); changed = true
    }
    // 整个窗口外层圆角（2026-11-29 用户要求：按苹果的来、再大再圆润，
    // 包括红绿灯那一侧）：本窗口已是透明底（isOpaque=false、
    // backgroundColor=.clear）+ 无标题栏，所以直接给内容视图的 layer
    // 设圆角并裁剪，四个角一起变圆。取 28pt：比系统默认大近三倍，
    // 红绿灯按钮（左上角约 20pt 处）仍在裁剪圆弧内，不会被切掉；
    // 窗口阴影仍按系统轮廓画，几乎看不出差别。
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
