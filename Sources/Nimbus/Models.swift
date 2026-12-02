import Foundation

/// 文件条目（xpan 的 XItem 与 bdpan 区的 FEntry 在 Rust 版里字段一致，这里统一）
struct FileEntry: Identifiable, Equatable {
    var fsid: String = ""
    var name: String = ""
    var path: String = "" // 全盘绝对路径（bdpan 区文件也是 /apps/bdpan/... 形式）
    var isDir: Bool = false
    var size: UInt64 = 0
    var mtime: Int64 = 0
    var ctime: Int64 = 0
    var category: Int64 = 0
    var id: String { path.isEmpty ? (fsid + "|" + name) : path }
}

/// 转存浏览里的分享条目
struct ShareItem: Identifiable {
    var fsId: String = ""
    var name: String = ""
    var isDir: Bool = false
    var size: UInt64 = 0
    var path: String = ""
    var id: String { fsId.isEmpty ? name : fsId }
}

/// 转存存入位置的常用预设（v0.5.20）：名字 + 文件夹路径 + SF Symbol 图标名，
/// 存在 settings.json 的 destPresets 里；默认音乐、视频两个。
struct DestPreset: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var path: String
    var icon: String
    static var defaults: [DestPreset] {
        [DestPreset(name: "音乐", path: "/我的资源/音乐", icon: "music.note"),
         DestPreset(name: "视频", path: "/我的资源/视频", icon: "film")]
    }
}

enum Page: Equatable {
    case dash, files, tasks, transfer, recycle, settings, perf, about
}

enum Screen: Equatable {
    case checking, login, main, fatal
}

enum ThemeSel: Equatable {
    // 2026-11-30 用户要求去掉“跟随系统”：只剩深色 / 浅色 / 透明。
    // 透明主题的字是白是黑仍跟系统（AppState.dark 用 systemDark），
    // 只是设置里不再提供“跟随系统”这个独立选项。
    case dark, light, transparent
}

/// 列表类任务的结果去向：文件页主列表，或文件夹选择弹窗
enum ListTarget: Equatable {
    case files, picker
}

struct ShareModalState {
    var open = false
    var path = ""
    var name = ""
    var period: Int64 = 7
    var customPwd = false
    var result: (link: String, pwd: String)? = nil
    var msg = ""
}

struct PickerState {
    var open = false
    var forMove = true // true=移动文件，false=转存目的地；forCopy 时为复制
    var forCopy = false
    var cur = "/"
    var dirs: [FileEntry] = []
    var loaded = false
    var msg = ""
    /// 选位置弹窗切目录方向：+1 进下一层（从右滑入），-1 回上一级（从左滑入）
    var navDirection = 1
}

struct ContentModalState {
    var open = false
    var title = ""
    var text: String? = nil
}

/// 详情弹窗（v7 detail-modal）：单选看单项详情，多选看汇总
struct DetailModalState {
    var open = false
}
