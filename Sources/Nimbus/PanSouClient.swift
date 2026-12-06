import Foundation

/// PanSou 搜索服务（fish2018/pansou）的 HTTP 客户端：只懂 JSON 接口，
/// 不管子进程怎么启动（那是 PanSouEngine 的事）。接口形状见 pansou 的
/// model/request.go、model/response.go、model/check.go、api/router.go：
/// - POST /api/search → 信封 {"code":0,"message":"success","data":{...}}
/// - POST /api/check/links → 直接 {"results":[...]}（无信封）
/// - GET /api/health → 直接 {"status":"ok","plugin_count":N,"tg":{...}}（无信封）

enum PanSouError: LocalizedError {
    case serviceUnavailable(String)
    case httpStatus(Int)
    case serverMessage(String)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .serviceUnavailable(let m): return m.isEmpty ? "搜索服务未启动" : m
        case .httpStatus(let c): return "搜索服务返回异常（HTTP \(c)）"
        case .serverMessage(let m): return m.isEmpty ? "搜索失败" : m
        case .badResponse: return "搜索服务返回的数据看不懂"
        }
    }
}

/// 一条网盘链接（pansou model.Link）。
struct PanSouLink: Decodable, Identifiable, Equatable {
    var type: String = ""
    var url: String = ""
    var password: String = ""
    /// RFC3339 字符串（Go 的 time.Time 原样输出），显示时用 fmtPanSouDate 再格式化。
    var datetime: String?
    var workTitle: String?
    var id: String { url + "|" + password }

    enum CodingKeys: String, CodingKey {
        case type, url, password, datetime
        case workTitle = "work_title"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = c.decodeString("type")
        url = c.decodeString("url")
        password = c.decodeString("password")
        datetime = c.decodeOptionalString("datetime")
        workTitle = c.decodeOptionalString("work_title")
    }
}

/// 一条搜索结果（pansou model.SearchResult）：标题 + 内容 + 它带的所有链接。
/// 来源按服务端自己的 getResultSource 规则推断（见 service/search_service.go）：
/// Channel 非空 → TG 频道；否则 UniqueID 里 "-" 前一段是插件名。
struct PanSouSearchResult: Decodable, Identifiable, Equatable {
    var messageID: String = ""
    var uniqueID: String = ""
    var channel: String = ""
    var datetime: String = ""
    var title: String = ""
    var content: String = ""
    var links: [PanSouLink] = []
    var id: String { uniqueID.isEmpty ? (title + "|" + channel) : uniqueID }

    /// 界面上的“来源 …”一行：tg:频道名 或 plugin:插件名。
    var sourceLabel: String {
        if !channel.isEmpty { return "tg:\(channel)" }
        if let dash = uniqueID.firstIndex(of: "-") {
            return "plugin:\(uniqueID[..<dash])"
        }
        return "未知来源"
    }

    enum CodingKeys: String, CodingKey {
        case title, content, links, channel, datetime
        case messageID = "message_id"
        case uniqueID = "unique_id"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messageID = c.decodeString("message_id")
        uniqueID = c.decodeString("unique_id")
        channel = c.decodeString("channel")
        datetime = c.decodeString("datetime")
        title = c.decodeString("title")
        content = c.decodeString("content")
        links = c.decodeArray("links", as: PanSouLink.self)
    }
}

/// /api/search 的 data 部分（pansou model.SearchResponse）。
/// merged_by_type 不用——界面按 results 一张卡一条结果展示。
struct PanSouSearchData: Decodable {
    var total: Int = 0
    var results: [PanSouSearchResult] = []

    enum CodingKeys: String, CodingKey { case total, results }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        total = c.decodeInt("total")
        results = c.decodeArray("results", as: PanSouSearchResult.self)
    }
}

/// PanSou 的通用信封 {"code":0,"message":"success","data":...}。
struct PanSouEnvelope<T: Decodable>: Decodable {
    var code: Int = 0
    var message: String = ""
    var data: T?

    enum CodingKeys: String, CodingKey { case code, message, data }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.decodeInt("code")
        message = c.decodeString("message")
        data = try c.decodeIfPresent(T.self, forKey: .data)
    }
}

/// /api/health 的返回（api/router.go：直接回 map，无信封）。
struct PanSouHealth: Decodable {
    var status: String = ""
    var pluginCount: Int = 0
    var plugins: [String] = []
    var channels: [String] = []
    /// TG 可达性：{"reachable":Bool,"reason":String,...}
    var tgReachable: Bool?
    var tgReason: String = ""

    enum CodingKeys: String, CodingKey {
        case status, plugins, channels, tg
        case pluginCount = "plugin_count"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.decodeString("status")
        pluginCount = c.decodeInt("plugin_count")
        plugins = c.decodeArray("plugins", as: String.self)
        channels = c.decodeArray("channels", as: String.self)
        if let tg = try c.decodeIfPresent([String: AnyDecodable].self, forKey: .tg) {
            tgReachable = tg["reachable"]?.value as? Bool
            tgReason = tg["reason"]?.value as? String ?? ""
        }
    }
}

/// JSON 里值类型不确定的小对象（只为读 health 的 tg 块）；不用于别的接口。
private struct AnyDecodable: Decodable {
    var value: Any
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Bool.self) { value = v }
        else if let v = try? c.decode(String.self) { value = v }
        else if let v = try? c.decode(Int.self) { value = v }
        else if let v = try? c.decode(Double.self) { value = v }
        else { value = "" }
    }
}

/// /api/check/links 的请求项（pansou model.CheckItem）。
struct PanSouCheckItem: Encodable {
    var diskType: String
    var url: String
    var password: String

    enum CodingKeys: String, CodingKey {
        case diskType = "disk_type"
        case url, password
    }
}

/// /api/check/links 的一条结果（pansou model.CheckResult）。
/// state 取值见 service/check_service.go：ok / bad / locked /
/// unsupported / uncertain；只有 bad 是确认失效。
struct PanSouCheckResult: Decodable {
    var url: String = ""
    var state: String = ""

    enum CodingKeys: String, CodingKey { case url, state }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = c.decodeString("url")
        state = c.decodeString("state")
    }
}

struct PanSouCheckData: Decodable {
    var results: [PanSouCheckResult] = []

    enum CodingKeys: String, CodingKey { case results }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        results = c.decodeArray("results", as: PanSouCheckResult.self)
    }
}

// MARK: - 解码小工具：缺字段时取默认值，不让整个响应因一个新字段报废

extension KeyedDecodingContainer {
    // 注意：不要写成 (try? decodeIfPresent(...)) ?? 默认值——
    // decodeIfPresent 本来就回 Optional，再包 try? 会变成双重 Optional，
    // ?? 只解一层，赋给非可选属性编不过。这里用 decode（缺字段/错类型
    // 都抛）+ try?（变单层 Optional）+ ?? 默认值，一步到位。
    func decodeString(_ key: String) -> String {
        guard let k = Key(stringValue: key) else { return "" }
        return (try? decode(String.self, forKey: k)) ?? ""
    }

    func decodeOptionalString(_ key: String) -> String? {
        guard let k = Key(stringValue: key) else { return nil }
        return try? decode(String.self, forKey: k)
    }

    func decodeInt(_ key: String) -> Int {
        guard let k = Key(stringValue: key) else { return 0 }
        return (try? decode(Int.self, forKey: k)) ?? 0
    }

    func decodeArray<T: Decodable>(_ key: String, as: T.Type) -> [T] {
        guard let k = Key(stringValue: key) else { return [] }
        return (try? decode([T].self, forKey: k)) ?? []
    }
}

// MARK: - 客户端：只发 HTTP，不碰子进程

struct PanSouClient {
    let baseURL: URL

    /// 三档超时各一个共享 session（health 要 5 秒快失败，搜索可以等 60 秒）；
    /// 不要每次请求 new 一个 URLSession——旧 session 不 invalidate 会一直占着资源。
    private static let session60: URLSession = makeSession(timeout: 60)
    private static let session30: URLSession = makeSession(timeout: 30)
    private static let session5: URLSession = makeSession(timeout: 5)

    private static func makeSession(timeout: TimeInterval) -> URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        return URLSession(configuration: cfg)
    }

    /// 搜一次：res=all（results + merged_by_type 都要，界面只用 results），
    /// src=all（TG + 插件都搜）。forceRefresh=true 时不走服务端缓存。
    func search(keyword: String, forceRefresh: Bool) async throws -> PanSouSearchData {
        var req = URLRequest(url: baseURL.appendingPathComponent("api/search"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["kw": keyword, "res": "all", "src": "all",
                                   "refresh": forceRefresh]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await Self.session60.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw PanSouError.httpStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let env = try JSONDecoder().decode(PanSouEnvelope<PanSouSearchData>.self, from: data)
        guard env.code == 0, let d = env.data else {
            throw PanSouError.serverMessage(env.message)
        }
        return d
    }

    /// 批量验链接：返回 [url: state]（state 见 PanSouCheckResult 的注释）。
    /// 服务端单次上限 256 条，超了的调用方自己分批。
    func checkLinks(_ items: [PanSouCheckItem]) async throws -> [String: String] {
        guard !items.isEmpty else { return [:] }
        var req = URLRequest(url: baseURL.appendingPathComponent("api/check/links"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let enc = JSONEncoder()
        req.httpBody = try enc.encode(["items": items])
        let (data, resp) = try await Self.session30.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw PanSouError.httpStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let decoded = try JSONDecoder().decode(PanSouCheckData.self, from: data)
        var out: [String: String] = [:]
        for r in decoded.results where !r.url.isEmpty { out[r.url] = r.state }
        return out
    }

    /// 健康检查：200 + status=="ok" 才算活着。
    func health() async throws -> PanSouHealth {
        let req = URLRequest(url: baseURL.appendingPathComponent("api/health"))
        let (data, resp) = try await Self.session5.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            throw PanSouError.httpStatus((resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
        let h = try JSONDecoder().decode(PanSouHealth.self, from: data)
        guard h.status == "ok" else { throw PanSouError.badResponse }
        return h
    }
}

// MARK: - PanSou 的 RFC3339 时间 → "2026-12-06 14:32"

/// "2026-12-06T14:32:05+08:00" → "2026-12-06 14:32"；解析失败时
/// 退回原串前 16 位（把 T 换成空格），再失败就原样返回。
func fmtPanSouDate(_ s: String) -> String {
    if let d = PanSouDateFormatters.iso.date(from: s) {
        return PanSouDateFormatters.out.string(from: d)
    }
    var alt = ISO8601DateFormatter()
    alt.formatOptions = [.withInternetDateTime]
    if let d = alt.date(from: s) {
        return PanSouDateFormatters.out.string(from: d)
    }
    if s.count >= 16 {
        return String(s.prefix(16)).replacingOccurrences(of: "T", with: " ")
    }
    return s
}

private enum PanSouDateFormatters {
    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    static let out: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
}

/// 网盘类型 → 界面上的名字；没列出来的原样显示类型串。
func panSouTypeName(_ type: String) -> String {
    switch type {
    case "baidu": return "百度网盘"
    case "aliyun": return "阿里云盘"
    case "quark": return "夸克网盘"
    case "tianyi": return "天翼云盘"
    case "uc": return "UC网盘"
    case "115": return "115网盘"
    case "xunlei": return "迅雷网盘"
    case "123": return "123网盘"
    case "pikpak": return "PikPak"
    case "magnet": return "磁力链接"
    case "ed2k": return "电驴链接"
    case "mobile": return "移动云盘"
    case "guangya": return "光鸭云盘"
    default: return type.isEmpty ? "其他" : type
    }
}
