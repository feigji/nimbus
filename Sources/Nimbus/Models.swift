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

/// 三态勾选的一格状态（v0.5.33 转存树）：全勾 / 半勾（一横杠，里面只勾了一部分）/ 不勾。
enum CheckState: Equatable {
    case unchecked, half, checked
}

/// 转存存入位置的常用预设（v0.5.20）：名字 + 文件夹路径 + SF Symbol 图标名，
/// 存在 settings.json 的 destPresets 里；默认音乐、视频两个。
struct DestPreset: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var path: String
    var icon: String
    // 注意：不要在这里放自带默认值。v0.5.20 的音乐/视频默认值是写死的，
    // 用户要求存入位置一开始只有“手动选择”，常用位置只由用户自己建；
    // v0.5.21 起默认就是空数组（见 AppState.tDestPresets）。
}

enum Page: Equatable {
    case dash, files, search, tasks, transfer, recycle, settings, perf, about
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
    /// true=在给常用位置选路径（v0.5.22）：确认后只写 presetEditor.path，
    /// 不改 tDest；弹窗标题与确认按钮也跟着换。
    var forPreset = false
    var cur = "/"
    var dirs: [FileEntry] = []
    var loaded = false
    var msg = ""
    /// 选位置弹窗切目录方向：+1 进下一层（从右滑入），-1 回上一级（从左滑入）
    var navDirection = 1
}

/// 新建 / 编辑常用位置的草稿（v0.5.23）：演示页的做法——管理面板里点
/// “新建常用位置”在原地展开一张卡片（不是弹窗），第一行名字、第二行选
/// 路径、第三行选图标，底部取消 / 保存；编辑已有位置也用同一张卡片。
/// v0.5.22 曾用弹窗大框（PresetEditorModalView），用户 2026-12-03 反馈
/// 弹窗不对、且框里再点“选择位置”又叠一个弹窗——这版弹窗整个拿掉。
/// 草稿存在 AppState（@Published），点保存才写回 tDestPresets 并存
/// settings.json；卡片开合是 TransferView 的本地 @State，不放这里。
struct PresetEditorState {
    var isAdding = false // true=新建，false=编辑已有
    var editingID: String? = nil
    var name = ""
    var path = ""
    var icon = "folder"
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
