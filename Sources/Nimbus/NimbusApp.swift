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
        // 边缘，再由 RootView 的 clipShape(12) 统一裁圆角；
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
            for window in NSApp.windows {
                window.title = "Nimbus"
                window.minSize = NSSize(width: 980, height: 640)
                window.isOpaque = false
                window.backgroundColor = .clear
                // 红绿灯那一栏的颜色（截图里的浅紫色带）：.hiddenTitleBar 后
                // 没开全尺寸内容区，内容从标题栏下方才开始，标题栏区域按
                // 系统默认浅色绘制，与深色界面割裂。开透明标题栏 +
                // fullSizeContentView，让深色背景从窗口顶一直延伸，
                // 红绿灯直接画在深色界面上。不要改回 .titleBar（会丢圆角）。
                window.titlebarAppearsTransparent = true
                window.styleMask.insert(.fullSizeContentView)
                // 三指滑动不了的根因：旧版 isMovableByWindowBackground = true，
                // 整个窗口背景都能拖动，三指滑动也被当成拖窗口。改成 false，
                // 只保留顶部一小条可拖：见下面的 DragHandleView（28pt 高、
                // 通栏宽的透明 NSView，作顶栏的 .background），
                // mouseDown 里调 window?.performDrag(with:)。
                window.isMovableByWindowBackground = false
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
