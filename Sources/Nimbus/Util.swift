import Foundation

// 通用小工具：大小/时间格式化、URL 编码、路径与分类（移植自 Rust 版 util.rs）

func fmtSize(_ n: UInt64) -> String {
    let kb: UInt64 = 1024
    let mb: UInt64 = kb * 1024
    let gb: UInt64 = mb * 1024
    let tb: UInt64 = gb * 1024
    if n >= tb { return String(format: "%.2f TB", Double(n) / Double(tb)) }
    if n >= gb { return String(format: "%.2f GB", Double(n) / Double(gb)) }
    if n >= mb { return String(format: "%.2f MB", Double(n) / Double(mb)) }
    if n >= kb { return String(format: "%.1f KB", Double(n) / Double(kb)) }
    return "\(n) B"
}

/// 仪表盘大号数字：返回 (数值, 单位)
func fmtSizeParts(_ n: UInt64) -> (String, String) {
    let kb = 1024.0
    let mb = kb * 1024
    let gb = mb * 1024
    let tb = gb * 1024
    let f = Double(n)
    if f >= tb { return (String(format: "%.2f", f / tb), "TB") }
    if f >= gb { return (String(format: "%.2f", f / gb), "GB") }
    if f >= mb { return (String(format: "%.1f", f / mb), "MB") }
    if f >= kb { return (String(format: "%.1f", f / kb), "KB") }
    return ("\(n)", "B")
}

private func beijingFormatter(_ format: String) -> DateFormatter {
    let f = DateFormatter()
    f.locale = Locale(identifier: "zh_CN")
    f.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    f.dateFormat = format
    return f
}

/// unix 时间戳（秒）→ 北京时间 "2026年11月3日 21:46"；<=0 返回 "—"
func fmtTime(_ ts: Int64) -> String {
    if ts <= 0 { return "—" }
    return beijingFormatter("yyyy年M月d日 HH:mm").string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
}

/// unix 时间戳 → 北京时间 "2026-11-03 21:46"
func fmtTimeShort(_ ts: Int64) -> String {
    if ts <= 0 { return "—" }
    return beijingFormatter("yyyy-MM-dd HH:mm").string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
}

/// 当前北京时间的小时（问候语用）
func nowHourBeijing() -> Int {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
    return cal.component(.hour, from: Date())
}

/// application/x-www-form-urlencoded 风格的百分号编码（与 Rust url_encode 一致）
func urlEncode(_ s: String) -> String {
    var out = ""
    out.reserveCapacity(s.utf8.count * 2)
    for b in s.utf8 {
        switch b {
        case 65...90, 97...122, 48...57, 45, 95, 46, 126: // A-Z a-z 0-9 - _ . ~
            out.append(Character(UnicodeScalar(b)))
        default:
            out += String(format: "%%%02X", b)
        }
    }
    return out
}

func parentPath(_ p: String) -> String {
    let t = p.hasSuffix("/") ? String(p.dropLast()) : p
    if t.isEmpty { return "/" }
    guard let idx = t.lastIndex(of: "/") else { return "/" }
    if idx == t.startIndex { return "/" }
    return String(t[..<idx])
}

func baseName(_ p: String) -> String {
    let t = p.hasSuffix("/") ? String(p.dropLast()) : p
    return t.split(separator: "/").last.map(String.init) ?? ""
}

func joinPath(_ dir: String, _ name: String) -> String {
    if dir == "/" { return "/\(name)" }
    let d = dir.hasSuffix("/") ? String(dir.dropLast()) : dir
    return "\(d)/\(name)"
}

/// 文件扩展名（小写，无点）
func extOf(_ name: String) -> String {
    guard let idx = name.lastIndex(of: "."),
          idx != name.startIndex,
          name.index(after: idx) != name.endIndex else { return "" }
    return String(name[name.index(after: idx)...]).lowercased()
}

/// 拆文件名为主名 + 扩展名（扩展名不带点；无扩展名 / 以点开头的文件返回 ("", name) 式结果）。
/// 供 moveToUnique 的“ (1)”重命名用：后缀加在主名后、扩展名前（`名 (1).rar`）。
func splitNameExt(_ name: String) -> (stem: String, ext: String) {
    guard let idx = name.lastIndex(of: "."),
          idx != name.startIndex,
          name.index(after: idx) != name.endIndex else { return (name, "") }
    return (String(name[..<idx]), String(name[name.index(after: idx)...]))
}

/// 粗略分类：0 其他 1 视频 2 音频 3 图片 4 文档 5 压缩包
func classify(name: String, category: Int64, isDir: Bool) -> Int64 {
    if isDir { return 0 }
    let ext = extOf(name)
    if ["zip", "rar", "7z", "tar", "gz", "bz2", "xz", "tgz"].contains(ext) { return 5 }
    switch category {
    case 1: return 1
    case 2: return 2
    case 3: return 3
    case 4: return 4
    default:
        if ["jpg", "jpeg", "png", "gif", "webp", "bmp", "heic", "svg"].contains(ext) { return 3 }
        if ["mp4", "mkv", "mov", "avi", "flv", "webm", "rmvb"].contains(ext) { return 1 }
        if ["mp3", "flac", "wav", "m4a", "ogg"].contains(ext) { return 2 }
        if ["txt", "md", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv"].contains(ext) { return 4 }
        return 0
    }
}

func kindLabel(name: String, category: Int64, isDir: Bool) -> String {
    if isDir { return "文件夹" }
    switch classify(name: name, category: category, isDir: false) {
    case 1: return "视频"
    case 2: return "音频"
    case 3: return "图片"
    case 4: return "文档"
    case 5: return "压缩包"
    default:
        let e = extOf(name)
        return e.isEmpty ? "文件" : "\(e.uppercased()) 文件"
    }
}

// ---------------------------------------------------------------------------
// JSON 小助手（JSONSerialization 的 Any 树）
// ---------------------------------------------------------------------------

func jdict(_ v: Any?) -> [String: Any]? { v as? [String: Any] }
func jarr(_ v: Any?) -> [Any]? { v as? [Any] }

func jval(_ v: Any?, _ key: String) -> Any? {
    guard let d = jdict(v) else { return nil }
    return d[key]
}

/// 沿 "/data/0/content" 风格路径取值
func jptr(_ v: Any?, _ path: String) -> Any? {
    var cur: Any? = v
    for part in path.split(separator: "/", omittingEmptySubsequences: true) {
        if let d = jdict(cur) {
            cur = d[String(part)]
        } else if let a = jarr(cur), let i = Int(part), i >= 0, i < a.count {
            cur = a[i]
        } else {
            return nil
        }
    }
    return cur
}

/// 对应 Rust 的 v_str：String/Number/Bool 都转成字符串，其余返回 ""
func jstr(_ v: Any?, _ key: String) -> String {
    guard let x = jval(v, key) else { return "" }
    if let s = x as? String { return s }
    if let b = x as? Bool { return b ? "true" : "false" }
    if let n = x as? NSNumber { return n.stringValue }
    return ""
}

func jnum(_ v: Any?) -> NSNumber? {
    if let n = v as? NSNumber { return n }
    if let s = v as? String { return NSNumber(value: Int64(s) ?? 0) }
    return nil
}

func ju64(_ v: Any?) -> UInt64 { jnum(v)?.uint64Value ?? 0 }
func ji64(_ v: Any?) -> Int64 { jnum(v)?.int64Value ?? 0 }

func jbool(_ v: Any?) -> Bool {
    if let b = v as? Bool { return b }
    if let n = v as? NSNumber { return n.intValue != 0 }
    if let s = v as? String { return s == "true" }
    return false
}

/// 引擎错误（消息字符串，与 Rust 版 Result<_, String> 对应）
struct Fail: Error, CustomStringConvertible {
    let description: String
    init(_ s: String) { description = s }
}

func errString(_ e: Error) -> String {
    if let f = e as? Fail { return f.description }
    return e.localizedDescription
}

/// 线程安全计数器（bdpan / API 调用次数）
final class Counter {
    private var v: UInt64 = 0
    private let lock = NSLock()
    func inc() { lock.lock(); v += 1; lock.unlock() }
    func get() -> UInt64 { lock.lock(); defer { lock.unlock() }; return v }
}
