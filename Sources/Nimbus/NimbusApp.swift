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
                // hiddenTitleBar 后没有标题栏可拖：背景可拖动（按钮、
                // 输入框等控件照常收点击，只有点在空白背景上拖动才移窗口），
                // 否则窗口只能靠边缘拖、顶部拖不动。
                window.isMovableByWindowBackground = true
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
