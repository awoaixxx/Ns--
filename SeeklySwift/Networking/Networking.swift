// 数据层对照开源项目 NS Connect（tyrad/nodeseek，MIT）修正，见仓库根目录 NOTICE.md。
// 本文件参考其 WebRequestFingerprint（UA/请求头）与 NodeSeekCookieClassifier（Cookie 分类）做法改编。
import Foundation
import CryptoKit
import WebKit
import UIKit
import ImageIO
import Security

enum NSConfig {
    static let base = "https://www.nodeseek.com"
    static let loginURL = base + "/signIn.html"
    static let htmlAccept = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8"
    static let imageAccept = "image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8"
    private static let uaLock = NSLock()
    private static let uaDefaultsKey = "ns.resolvedUserAgent"
    private static var _resolvedUserAgent: String? = UserDefaults.standard.string(forKey: uaDefaultsKey)
    /// 按当前系统版本/设备动态拼的兜底 Safari UA；一旦登录 WebView 读到真实
    /// navigator.userAgent，会优先使用真实值，避免 cf_clearance 与 UA 指纹不匹配。
    static let fallbackUserAgent: String = {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let osToken = os.patchVersion > 0
            ? "\(os.majorVersion)_\(os.minorVersion)_\(os.patchVersion)"
            : "\(os.majorVersion)_\(os.minorVersion)"
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        let platform = isPad ? "iPad" : "iPhone"
        let cpu = isPad ? "CPU OS" : "CPU iPhone OS"
        return "Mozilla/5.0 (\(platform); \(cpu) \(osToken) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(os.majorVersion).\(os.minorVersion) Mobile/15E148 Safari/604.1"
    }()
    /// The one and only UA for HTTPClient / WebFallback / images.
    static var userAgent: String {
        uaLock.lock()
        defer { uaLock.unlock() }
        if let ua = _resolvedUserAgent, !ua.isEmpty { return ua }
        return fallbackUserAgent
    }
    static func updateResolvedUserAgent(_ ua: String) {
        let trimmed = ua.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("AppleWebKit/") else { return }
        uaLock.lock()
        let changed = (_resolvedUserAgent != trimmed)
        _resolvedUserAgent = trimmed
        uaLock.unlock()
        if changed {
            UserDefaults.standard.set(trimmed, forKey: uaDefaultsKey)
        }
    }
    static var acceptLanguage: String {
        let langs = Locale.preferredLanguages.map { $0.replacingOccurrences(of: "_", with: "-") }.filter { !$0.isEmpty }
        guard !langs.isEmpty else { return "en-US,en;q=0.9" }
        return langs.prefix(3).enumerated().map { i, l in
            i == 0 ? l : "\(l);q=\(String(format: "%.1f", max(0.1, 1.0 - Double(i) * 0.1)))"
        }.joined(separator: ",")
    }
    static func isNodeSeekDomain(_ domain: String) -> Bool {
        let d = domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        return d == "nodeseek.com" || d.hasSuffix(".nodeseek.com")
    }
}

/// Cookie 分类（排除法）：站点登录 Cookie 名不硬编码，凡 nodeseek 域下
/// 非 Cloudflare、非站点偏好的都算账号会话 Cookie。
enum NSCookieClass {
    /// 一次性 Cloudflare 挑战/风控状态 Cookie：绝不能跨 WebView 注入或回写。
    static func isCloudflareChallenge(name: String) -> Bool {
        let n = name.lowercased()
        return ["__cf_bm", "_cfuvid", "__cflb"].contains(n) || n.hasPrefix("cf_chl_")
    }
    /// 仅长期过盾凭证（cf_clearance）：可在用户真实过盾后同步回共享存储。
    static func isCloudflareClearance(name: String) -> Bool {
        name.lowercased() == "cf_clearance"
    }
    static func isCloudflare(name: String) -> Bool {
        let n = name.lowercased()
        return isCloudflareClearance(name: n)
            || isCloudflareChallenge(name: n)
            || n.hasPrefix("cf_")
            || n.hasPrefix("__cf")
    }
    static func isPreference(name: String) -> Bool {
        let n = name.lowercased()
        return ["colorscheme", "sortby", "hmti_"].contains(n)
            || n == "_ga" || n == "_gid" || n == "_gat" || n.hasPrefix("_ga_")
    }
    static func isAccountSession(name: String, domain: String) -> Bool {
        NSConfig.isNodeSeekDomain(domain) && !isCloudflare(name: name) && !isPreference(name: name)
    }
    static func isAccountSession(_ c: HTTPCookie) -> Bool { isAccountSession(name: c.name, domain: c.domain) }
    static func isAccountSession(_ r: CookieRecord) -> Bool { isAccountSession(name: r.name, domain: r.domain) }
}

// MARK: - Keychain
enum Keychain {
    static func save(_ data: Data, key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key,
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemDelete(q as CFDictionary)
        var add = q; add[kSecValueData as String] = data
        SecItemAdd(add as CFDictionary, nil)
    }
    static func load(key: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func delete(key: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key]
        SecItemDelete(q as CFDictionary)
    }
}

// MARK: - Cookies (multi-account snapshots in Keychain)
struct CookieRecord: Codable, Hashable {
    var name: String; var value: String; var domain: String; var path: String
    var expires: Date?
    var secure: Bool? = nil
    init(_ c: HTTPCookie) {
        name = c.name; value = c.value; domain = c.domain; path = c.path
        expires = c.expiresDate; secure = c.isSecure
    }
    var cookie: HTTPCookie? {
        var p: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: path]
        if let e = expires { p[.expires] = e }
        if secure == true { p[.secure] = "TRUE" }
        return HTTPCookie(properties: p)
    }
}

struct AccountSnapshot: Codable, Identifiable, Hashable {
    var id: String          // uid string or "main"
    var name: String
    var uid: Int?
    var cookies: [CookieRecord]
}

@MainActor
final class SessionStore: ObservableObject {
    static let shared = SessionStore()
    @Published var accounts: [AccountSnapshot] = []
    @Published var currentID: String = "main"
    @Published var currentUser: NSUser?
    @Published var sessionExpired = false
    /// 每次退出登录/切换或删除账号时递增，用来拦截在途响应回写旧会话 Cookie。
    private(set) var sessionEpoch = 0
    private var persistTask: Task<Void, Never>?
    private var lifecycleObservers: [NSObjectProtocol] = []

    var isLoggedIn: Bool {
        currentCookies.contains { NSCookieClass.isAccountSession($0) }
    }
    var currentCookies: [CookieRecord] {
        (accounts.first { $0.id == currentID }?.cookies ?? [])
            .filter { NSCookieClass.isAccountSession($0) }
    }
    var cookieHeader: String { currentCookies.map { "\($0.name)=\($0.value)" }.joined(separator: "; ") }

    init() {
        if let d = Keychain.load(key: "ns.accounts"), let a = try? JSONDecoder().decode([AccountSnapshot].self, from: d) { accounts = a }
        currentID = UserDefaults.standard.string(forKey: "ns.currentAccount") ?? (accounts.first?.id ?? "main")
        if let d = UserDefaults.standard.data(forKey: "ns.currentUser"),
           let u = try? JSONDecoder().decode(NSUser.self, from: d) { currentUser = u }
        // 旧快照可能存了 cf_clearance/sortBy 等非会话 Cookie，
        // 启动时剔除，避免旧过盾 Cookie 覆盖最新状态（P0-7）。
        var pruned = false
        for i in accounts.indices {
            let kept = accounts[i].cookies.filter { NSCookieClass.isAccountSession($0) }
            if kept.count != accounts[i].cookies.count { accounts[i].cookies = kept; pruned = true }
        }
        if pruned { persist() }
        applyToHTTPCookieStorage()
        // 去抖的 Keychain 写入在进后台/失活时立即落盘，不丢登录 Cookie。
        for name in [UIApplication.didEnterBackgroundNotification,
                     UIApplication.willResignActiveNotification] {
            lifecycleObservers.append(NotificationCenter.default.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.flushPersist() }
            })
        }
    }

    private func persist() {
        persistTask?.cancel(); persistTask = nil
        if let d = try? JSONEncoder().encode(accounts) { Keychain.save(d, key: "ns.accounts") }
        UserDefaults.standard.set(currentID, forKey: "ns.currentAccount")
    }

    /// 仅过期时间等元数据刷新时去抖写 Keychain（600ms 合并），
    /// 避免 Set-Cookie 高频响应在主线程同步写（P2）。
    /// 新账号/会话 Cookie 值变化走 persist() 立即落盘，不经此路。
    private func persistDebounced() {
        persistTask?.cancel()
        persistTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.persist()
        }
    }

    func flushPersist() {
        guard persistTask != nil else { return }
        persist()
    }

    func applyToHTTPCookieStorage() {
        // 只替换账号会话 Cookie，保留 cf_clearance 等过盾 Cookie 与站点偏好，
        // 否则切号/启动会把过盾状态清掉、反复触发 Cloudflare。
        let store = HTTPCookieStorage.shared
        for c in store.cookies ?? [] where NSCookieClass.isAccountSession(c) { store.deleteCookie(c) }
        for r in currentCookies { if let c = r.cookie { store.setCookie(c) } }
    }

    /// Merge-save: new cookies replace same name+domain, others kept (never wipe session).
    /// 只存账号会话 Cookie：cf_clearance/sortBy 等不进快照，
    /// 否则旧过盾 Cookie 会在切号时覆盖最新状态（P0-7）；
    /// sortBy 等偏好 Cookie 也不再触发 Keychain 同步写（P2）。
    func mergeCookies(_ incoming: [HTTPCookie], accountID: String? = nil, name: String? = nil, uid: Int? = nil, expectedEpoch: Int? = nil) {
        if let expectedEpoch, expectedEpoch != sessionEpoch { return }
        let id = accountID ?? currentID
        // 游客态下后台响应（accountID == nil）绝不自动把响应 Cookie 写进 guest 槽位，
        // 避免退出登录后在途请求或非会话 Cookie 意外把登录态“复活”。
        if accountID == nil, id.hasPrefix("guest-"), !isLoggedIn { return }
        let existing = accounts.first { $0.id == id }
        var merged = (existing?.cookies ?? []).filter { NSCookieClass.isAccountSession($0) }
        let before = merged
        for c in incoming where NSCookieClass.isAccountSession(c) {
            merged.removeAll { $0.name == c.name && $0.domain == c.domain && $0.path == c.path }
            merged.append(CookieRecord(c))
        }
        // 游客响应只有 sortBy/cf 等非会话 Cookie 时不建空账号快照。
        if existing == nil, merged.isEmpty, name == nil, uid == nil { return }
        let nameChanged = name != nil && name != existing?.name
        let uidChanged = uid != nil && uid != existing?.uid
        // 无会话 Cookie 变化（如只有 sortBy 的响应）直接返回，
        // 不写 Keychain、不重刷 Cookie 存储。
        if existing != nil, merged == before, !nameChanged, !uidChanged, currentID == id {
            return
        }
        // 会话 Cookie 值变化/新账号 = 登录态落盘，必须立即写；
        // 仅 expires 等元数据刷新可去抖。
        let valueChanged = existing == nil
            || Dictionary(before.map { ("\($0.name)|\($0.domain)|\($0.path)", $0.value) },
                          uniquingKeysWith: { a, _ in a })
               != Dictionary(merged.map { ("\($0.name)|\($0.domain)|\($0.path)", $0.value) },
                             uniquingKeysWith: { a, _ in a })
        if let i = accounts.firstIndex(where: { $0.id == id }) {
            accounts[i].cookies = merged
            if let name { accounts[i].name = name }
            if let uid { accounts[i].uid = uid }
        } else {
            accounts.append(AccountSnapshot(id: id, name: name ?? "账号", uid: uid, cookies: merged))
        }
        currentID = id
        if valueChanged || nameChanged || uidChanged { persist() } else { persistDebounced() }
        applyToHTTPCookieStorage()
    }

    func switchAccount(_ id: String) {
        sessionEpoch += 1
        WebFallback.shared.cancelAllAndReset()
        currentID = id; currentUser = nil; sessionExpired = false
        // 同步清旧账号的 currentUser 缓存，防切号后串号显示（P0-7）。
        UserDefaults.standard.removeObject(forKey: "ns.currentUser")
        persist(); applyToHTTPCookieStorage()
        Task { await WebCookieSync.pushToWebView(currentCookies) }
    }

    func removeAccount(_ id: String) {
        let wasCurrent = currentID == id
        if wasCurrent {
            sessionEpoch += 1
            WebFallback.shared.cancelAllAndReset()
        }
        accounts.removeAll { $0.id == id }
        if wasCurrent {
            currentID = accounts.first?.id ?? "main"; currentUser = nil
            UserDefaults.standard.removeObject(forKey: "ns.currentUser")
        }
        persist(); applyToHTTPCookieStorage()
        if wasCurrent {
            // WebView 同步到新当前账号（无账号时为空），不留被删账号会话。
            let cookies = currentCookies
            Task { await WebCookieSync.pushToWebView(cookies) }
        }
    }

    /// 退出登录：只移除当前账号登录态，其他账号快照保留，
    /// 界面回到未登录态（不自动切到下一个账号）。currentID
    /// 指向一个空槽位，重新登录时在此槽位建新快照；
    /// 账号管理里仍可手动切到保留的其他账号。
    /// 同时递增 sessionEpoch、取消在途 WebFallback 请求并清理
    /// 失效的 Cloudflare 挑战 Cookie，防止脏 Cookie 污染后续登录。
    func logout() {
        sessionEpoch += 1
        WebFallback.shared.cancelAllAndReset()
        accounts.removeAll { $0.id == currentID }
        currentID = "guest-\(UUID().uuidString)"
        currentUser = nil
        sessionExpired = false
        UserDefaults.standard.removeObject(forKey: "ns.currentUser")
        persist(); applyToHTTPCookieStorage()
        Task {
            await WebCookieSync.pushToWebView([])
            await WebCookieSync.clearCloudflareCookies()
        }
    }

    func setCurrentUser(_ u: NSUser?) {
        currentUser = u
        if let u, let d = try? JSONEncoder().encode(u) { UserDefaults.standard.set(d, forKey: "ns.currentUser") }
        if u == nil {
            UserDefaults.standard.removeObject(forKey: "ns.currentUser")
            Task { await WebCookieSync.pushToWebView([]) }
        }
        if let u, let i = accounts.firstIndex(where: { $0.id == currentID }) {
            // 占位名（用户{uid}/邮箱）不覆盖账号快照里的真实用户名
            if !isPlaceholderName(u.name) { accounts[i].name = u.name }
            accounts[i].uid = u.uid; persist()
        }
    }
}

enum WebCookieSync {
    @MainActor static func pushToWebView(_ records: [CookieRecord]) async {
        // 同 applyToHTTPCookieStorage：只换账号会话 Cookie，保留 WebView 里的过盾 Cookie。
        let store = WKWebsiteDataStore.default().httpCookieStore
        for c in await store.allCookies() where NSCookieClass.isAccountSession(c) { await store.deleteCookie(c) }
        for r in records where NSCookieClass.isAccountSession(r) {
            if let c = r.cookie { await store.setCookie(c) }
        }
    }
    /// 将登录页刚通过验证获得的 cf_clearance 同步回共享 WebView 与 HTTPCookieStorage，
    /// 避免回首页刷帖时丢掉新过盾状态再次弹 CF。一次性 cf_chl_* 等挑战 Cookie 不同步。
    @MainActor static func pushClearanceCookies(_ cookies: [HTTPCookie]) async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        let shared = HTTPCookieStorage.shared
        for c in cookies where NSConfig.isNodeSeekDomain(c.domain)
            && NSCookieClass.isCloudflareClearance(name: c.name) {
            await store.setCookie(c)
            shared.setCookie(c)
        }
    }
    /// 清理共享 WebView 与 HTTPCookieStorage 中的 Cloudflare Cookie，
    /// 用于退出登录或遭遇 CF 循环后重置干净状态。
    @MainActor static func clearCloudflareCookies() async {
        let store = WKWebsiteDataStore.default().httpCookieStore
        for c in await store.allCookies()
        where NSConfig.isNodeSeekDomain(c.domain) && NSCookieClass.isCloudflare(name: c.name) {
            await store.deleteCookie(c)
        }
        let shared = HTTPCookieStorage.shared
        for c in shared.cookies ?? []
        where NSConfig.isNodeSeekDomain(c.domain) && NSCookieClass.isCloudflare(name: c.name) {
            shared.deleteCookie(c)
        }
    }
    @MainActor static func pullFromWebView() async -> [HTTPCookie] {
        await WKWebsiteDataStore.default().httpCookieStore.allCookies().filter { NSConfig.isNodeSeekDomain($0.domain) }
    }
}

// MARK: - HTTP
enum NSErr: LocalizedError {
    case http(Int, String), cloudflare, notLoggedIn, parse, msg(String)
    var errorDescription: String? {
        switch self {
        case .http(let c, let b): return "HTTP \(c)\(b.isEmpty ? "" : "：\(String(b.prefix(160)))")"
        case .cloudflare: return "被 Cloudflare 拦截，请在登录页完成验证后重试"
        case .notLoggedIn: return "登录已过期，请重新登录"
        case .parse: return "页面解析失败（站点结构可能变化）"
        case .msg(let m): return m
        }
    }
}

final class HTTPClient {
    static let shared = HTTPClient()
    private let session: URLSession
    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.httpCookieStorage = HTTPCookieStorage.shared
        cfg.httpShouldSetCookies = true
        cfg.timeoutIntervalForRequest = 25
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    /// 识别真正的 Cloudflare 拦截/验证页，避免讨论 Cloudflare 的正常帖子或评论误报：
    /// 1) 含 NodeSeek 站点自身结构/配置标记的一律视为正常页面；
    /// 2) 仅匹配 <title> 与 Cloudflare 拦截页专属 DOM/脚本标记，不对正文做宽泛词匹配。
    static func isCloudflare(_ html: String, status: Int) -> Bool {
        let h = html.lowercased()

        // 1. 已包含 NodeSeek 正常页面标记：无论帖子正文提到什么词，都不是拦截页
        let siteMarkers = [
            "id=\"temp-script\"",
            "id='temp-script'",
            "id=\"nodeseek-captured-config\"",
            "id=\"nsk-body\"",
            "id=\"nsk-body-left\"",
            "class=\"nsk-post\"",
            "class=\"nsk-head\"",
            "class=\"post-content\"",
            "class=\"post-list\""
        ]
        if siteMarkers.contains(where: { h.contains($0) }) {
            return false
        }

        // 2. 仅从 <title> 中提取标题判断，防止正文出现 "just a moment" 等字样误伤
        if let tStart = h.range(of: "<title"),
           let gt = h.range(of: ">", range: tStart.upperBound..<h.endIndex),
           let tEnd = h.range(of: "</title>", range: gt.upperBound..<h.endIndex) {
            let title = String(h[gt.upperBound..<tEnd.lowerBound])
            if title.contains("just a moment")
                || title.contains("attention required")
                || title.contains("请稍候") {
                return true
            }
        }

        // 3. Cloudflare 拦截/验证页专属 DOM 或脚本标记
        let challengeMarkers = [
            "id=\"challenge-form\"",
            "id=\"challenge-running\"",
            "id=\"challenge-stage\"",
            "id=\"cf-wrapper\"",
            "id=\"cf-error-details\"",
            "window._cf_chl_opt",
            "/cdn-cgi/challenge-platform/"
        ]
        if challengeMarkers.contains(where: { h.contains($0) }) {
            return true
        }

        // 4. 仅在非 NodeSeek 页面且实际状态码为 403/503 时兜底判断
        if status == 403 || status == 503 {
            return h.contains("cloudflare")
                || h.contains("cf-ray")
                || h.contains("challenges.cloudflare.com")
        }

        return false
    }

    @MainActor private func makeRequest(_ url: URL, method: String, body: Data?, json: Bool, extra: [String: String]) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method; r.httpBody = body
        r.setValue(NSConfig.userAgent, forHTTPHeaderField: "User-Agent")
        r.setValue(NSConfig.acceptLanguage, forHTTPHeaderField: "Accept-Language")
        r.setValue(json ? "application/json" : NSConfig.htmlAccept, forHTTPHeaderField: "Accept")
        if method != "GET" { r.setValue(NSConfig.base, forHTTPHeaderField: "Origin") }
        let cookie = SessionStore.shared.cookieHeader
        if !cookie.isEmpty { r.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if json { r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        r.setValue(NSConfig.base + "/", forHTTPHeaderField: "Referer")
        for (k, v) in extra { r.setValue(v, forHTTPHeaderField: k) }
        return r
    }

    /// GET page HTML; on CF block, fall back to hidden WKWebView outerHTML.
    func getHTML(_ path: String) async throws -> String {
        try await getHTMLResolved(path).html
    }

    /// 同 getHTML，另回重定向后的最终 URL。按名进主页走
    /// /member?t={name}，站点会重定向到 /space/{uid}，最终 URL
    /// 本身就是 uid 来源（旧实现只拿 HTML、丢掉跳转目标，
    /// 中文名解析不到 uid 导致主页加载失败）。
    func getHTMLResolved(_ path: String) async throws -> (html: String, finalURL: URL?) {
        guard let url = URL(string: path.hasPrefix("http") ? path : NSConfig.base + path) else {
            throw NSErr.msg("非法地址")
        }
        let epoch = await MainActor.run { SessionStore.shared.sessionEpoch }
        let req = await makeRequest(url, method: "GET", body: nil, json: false, extra: [:])
        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let html = String(decoding: data, as: UTF8.self)
            await syncResponseCookies(resp, expectedEpoch: epoch)
            if Self.isCloudflare(html, status: status) || status == 403 || status == 503 {
                let r = try await WebFallback.shared.fetchHTMLResolved(url: url)
                return (r.html, r.finalURL ?? resp.url)
            }
            if status >= 400 { throw NSErr.http(status, html) }
            return (html, resp.url)
        } catch {
            // 取消直接抛，不反拉 WebView（P0-6）。
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw error }
            if error is NSErr { throw error }
            let r = try await WebFallback.shared.fetchHTMLResolved(url: url)
            return (r.html, r.finalURL)
        }
    }

    func requestJSON(_ path: String, method: String = "GET", body: [String: Any]? = nil,
                     extra: [String: String] = [:]) async throws -> Any {
        guard let url = URL(string: path.hasPrefix("http") ? path : NSConfig.base + path) else {
            throw NSErr.msg("非法地址")
        }
        let epoch = await MainActor.run { SessionStore.shared.sessionEpoch }
        let data = body.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) } // 与 DynamicSign 键序一致（P2）
        let req = await makeRequest(url, method: method, body: data, json: body != nil,
                                    extra: extra.merging(["Accept": "application/json",
                                                          "X-Requested-With": "XMLHttpRequest"]) { a, _ in a })
        let (respData, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        await syncResponseCookies(resp, expectedEpoch: epoch)
        let text = String(decoding: respData, as: UTF8.self)
        if Self.isCloudflare(text, status: status) { throw NSErr.cloudflare }
        if status == 401 { throw NSErr.notLoggedIn }
        // 未登录时部分接口回 HTTP 500：只在响应文案明确指向
        // 未登录时映射 .notLoggedIn，不把所有 500 都算登录过期（P1-10）。
        func looksNotLoggedIn(_ s: String) -> Bool {
            let low = s.lowercased()
            return ["未登录", "请先登录", "请登录", "登录已过期", "登录过期",
                    "not logged in", "need login", "unauthorized"].contains { low.contains($0) }
        }
        guard let obj = try? JSONSerialization.jsonObject(with: respData) else {
            if status >= 400 {
                if looksNotLoggedIn(text) { throw NSErr.notLoggedIn }
                throw NSErr.http(status, text)
            }
            throw NSErr.msg("接口返回非 JSON：\(String(text.prefix(160)))")
        }
        let message = (obj as? [String: Any]).flatMap {
            ($0["message"] as? String) ?? ($0["msg"] as? String) ?? ($0["error"] as? String)
        }
        if let message, looksNotLoggedIn(message),
           status >= 400 || ((obj as? [String: Any])?["success"] as? Bool) == false {
            throw NSErr.notLoggedIn
        }
        if status >= 400 { throw NSErr.http(status, message ?? text) }
        return obj
    }

    /// 原始字节请求：调用方自备 body Data（投票接口签名与
    /// 发送必须同一份字节，requestJSON 的字典序列化无法
    /// 保证调用方拿到的就是发出的那份）。返回 (data, status)，
    /// 错误语义由调用方按接口处理；Cookie/UA/Origin 与
    /// requestJSON 一致，extra 可覆盖 Referer 等头。
    func request(_ path: String, method: String, body: Data?,
                 extra: [String: String] = [:]) async throws -> (Data, Int) {
        guard let url = URL(string: path.hasPrefix("http") ? path : NSConfig.base + path) else {
            throw NSErr.msg("非法地址")
        }
        let epoch = await MainActor.run { SessionStore.shared.sessionEpoch }
        let req = await makeRequest(url, method: method, body: body,
                                    json: body != nil, extra: extra)
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        await syncResponseCookies(resp, expectedEpoch: epoch)
        return (data, status)
    }

    @MainActor private func syncResponseCookies(_ resp: URLResponse, expectedEpoch: Int) {
        guard let http = resp as? HTTPURLResponse, let url = http.url,
              let fields = http.allHeaderFields as? [String: String] else { return }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        if !cookies.isEmpty {
            SessionStore.shared.mergeCookies(cookies, expectedEpoch: expectedEpoch)
        }
    }
}

// MARK: - Hidden WKWebView fallback
@MainActor
final class WebFallback: NSObject, WKNavigationDelegate {
    static let shared = WebFallback()
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<(html: String, finalURL: URL?), Error>?
    /// 串行等待队列：前一个请求结束前排队，绝不覆盖 continuation（P0-6）。
    private var waiters: [(id: UUID, url: URL, readySelector: String?,
                           cont: CheckedContinuation<(html: String, finalURL: URL?), Error>)] = []
    private var currentRequestID: UUID?
    private var timeoutTask: Task<Void, Never>?
    private var targetURL: URL?
    /// JS 渲染页（如 /lucky 开奖结果）要等结果区出现再取 HTML，
    /// 只等 didFinish+1.5 秒会拿到 Loading 空壳。
    private var readySelector: String?
    /// 代次号：超时/失败后旧 didFinish 任务不得误伤下一个排队请求。
    private var generation = 0
    private var requestEpoch = 0
    private var finishing = false
    /// 常驻复用隐藏 WKWebView：不每次重建 WebContent 进程。
    private var reusableWebView: WKWebView?
    private var contentRuleList: WKContentRuleList?
    private var ruleListCompiled = false
    private var lastSyncedCookieHeader: String?
    /// 主框架真实 HTTP 状态码：判定拦截页时用它，不再硬编码 403
    /// （硬编码会让含 cloudflare 字样的正常帖子在降级里必误判）。
    private var lastMainFrameStatus: Int = 200

    /// 退出登录或切换账号时调用：取消当前及排队中的全部降级请求，
    /// 重置 Cookie 同步缓存，避免旧响应回写新会话或沿用旧状态。
    func cancelAllAndReset() {
        timeoutTask?.cancel(); timeoutTask = nil
        generation += 1
        finishing = false
        lastSyncedCookieHeader = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        targetURL = nil
        readySelector = nil
        currentRequestID = nil
        lastMainFrameStatus = 200
        let pendingCont = continuation
        continuation = nil
        let pendingWaiters = waiters
        waiters.removeAll()
        pendingCont?.resume(throwing: CancellationError())
        for w in pendingWaiters {
            w.cont.resume(throwing: CancellationError())
        }
    }

    /// 屏蔽图片/媒体/字体/样式表子资源，只保留 document 与
    /// script（Cloudflare 过盾与 window.__config__ 不受影响），
    /// 缩短 didFinish 等待。
    private func ensureContentRuleList() async -> WKContentRuleList? {
        if ruleListCompiled { return contentRuleList }
        ruleListCompiled = true
        let rules = """
        [{
          "trigger": {
            "url-filter": ".*",
            "resource-type": ["image", "media", "font", "style-sheet"]
          },
          "action": { "type": "block" }
        }]
        """
        contentRuleList = try? await WKContentRuleListStore.default()
            .compileContentRuleList(
                forIdentifier: "seekly.webfallback.strip.assets",
                encodedContentRuleList: rules)
        return contentRuleList
    }

    private func obtainWebView() async -> WKWebView {
        if let existing = reusableWebView {
            existing.customUserAgent = NSConfig.userAgent
            return existing
        }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        if let rules = await ensureContentRuleList() {
            cfg.userContentController.add(rules)
        }
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844),
                           configuration: cfg)
        wv.customUserAgent = NSConfig.userAgent
        reusableWebView = wv
        return wv
    }

    func fetchHTML(url: URL, readySelector: String? = nil) async throws -> String {
        try await fetchHTMLResolved(url: url, readySelector: readySelector).html
    }

    /// 同 fetchHTML，另回重定向后的 webView.url（P1-11）。
    /// 旧签名保留，Repositories 等既有调用方不受影响。
    func fetchHTMLResolved(url: URL, readySelector: String? = nil)
        async throws -> (html: String, finalURL: URL?) {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                } else if continuation != nil {
                    waiters.append((id, url, readySelector, cont))
                } else {
                    start(id: id, url: url, readySelector: readySelector, cont: cont)
                }
            }
        } onCancel: {
            Task { @MainActor in WebFallback.shared.cancelRequest(id) }
        }
    }

    private func cancelRequest(_ id: UUID) {
        if let i = waiters.firstIndex(where: { $0.id == id }) {
            waiters.remove(at: i).cont.resume(throwing: CancellationError())
        } else if currentRequestID == id {
            finishThrowing(CancellationError(), generation: generation)
        }
    }

    private func start(id: UUID, url: URL, readySelector: String?,
                       cont: CheckedContinuation<(html: String, finalURL: URL?), Error>) {
        currentRequestID = id
        generation += 1
        let gen = generation
        requestEpoch = SessionStore.shared.sessionEpoch
        finishing = false
        lastMainFrameStatus = 200
        continuation = cont; targetURL = url; self.readySelector = readySelector
        Task { @MainActor [weak self] in
            guard let self, self.generation == gen else { return }
            let wv = await self.obtainWebView()
            guard self.generation == gen else { return }
            wv.navigationDelegate = self
            self.webView = wv
            // Cookie 未变化时跳过全量同步。
            let cookieHeader = SessionStore.shared.cookieHeader
            if self.lastSyncedCookieHeader != cookieHeader {
                await WebCookieSync.pushToWebView(
                    SessionStore.shared.currentCookies)
                self.lastSyncedCookieHeader = cookieHeader
            }
            guard self.generation == gen, self.webView === wv else { return }
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            wv.load(req)
        }
        timeoutTask?.cancel()
        timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, self.generation == gen else { return }
            self.finishThrowing(NSErr.cloudflare, generation: gen)
        }
    }

    /// 结束当前请求并启动队列中的下一个（串行）。
    private func advance() {
        timeoutTask?.cancel(); timeoutTask = nil
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        // 保留 reusableWebView 复用，仅清本次引用。
        webView = nil; targetURL = nil; readySelector = nil
        currentRequestID = nil
        finishing = false
        lastMainFrameStatus = 200
        guard !waiters.isEmpty else { return }
        let next = waiters.removeFirst()
        start(id: next.id, url: next.url, readySelector: next.readySelector, cont: next.cont)
    }

    private func finishThrowing(_ error: Error, generation gen: Int) {
        guard gen == generation, !finishing, let c = continuation else { return }
        finishing = true
        continuation = nil
        c.resume(throwing: error)
        advance()
    }

    // 照 NS Connect NodeSeekPageScripts.outerHTMLWithCapturedConfig：
    // 整页 HTML 后附 window.__config__。只取 outerHTML 时页面 JS
    // 已消费掉 temp-script，postData.comments[].markdown 拿不到，
    // 评论原始 Markdown 缺失 → 楼中楼父子关系无从提取（真机看不到
    // 嵌套的数据层断点）；解析层 configRoots 已认 captured-config。
    private static let capturedConfigScript = """
    (() => {
      const html = document.documentElement.outerHTML;
      try {
        if (!window.__config__) { return html; }
        const json = JSON.stringify(window.__config__).replace(/</g, '\\\\u003c');
        return html + '\n<script id="nodeseek-captured-config" type="application/json">' + json + '</' + 'script>';
      } catch (error) { return html; }
    })()
    """

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if webView === self.webView,
           navigationResponse.isForMainFrame,
           let http = navigationResponse.response as? HTTPURLResponse {
            lastMainFrameStatus = http.statusCode
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        let gen = generation
        Task { @MainActor [weak self] in
            guard let self, self.generation == gen, self.webView === webView,
                  self.continuation != nil, !self.finishing else { return }

            // 1. 需要等待 JS 渲染特定节点（如 /lucky 开奖页）
            if let selector = self.readySelector {
                let probe = "!!document.querySelector('\(selector)') || !!document.querySelector('.not-revealed')"
                for _ in 0..<20 {
                    if ((try? await webView.evaluateJavaScript(probe)) as? Bool) == true { break }
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard self.generation == gen, self.webView === webView else { return }
                }
            }

            // 2. 立即取一次 HTML：正常页面 0 等待直接返回，
            // 不再无条件硬睡 1.5s（旧版每次降级白等）。
            let html = (try? await webView.evaluateJavaScript(Self.capturedConfigScript)) as? String ?? ""
            if !html.isEmpty && !HTTPClient.isCloudflare(html, status: self.lastMainFrameStatus) {
                await self.finish(html, finalURL: webView.url, generation: gen)
                return
            }

            // 3. 确认为 Cloudflare 挑战页时再等待过盾
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard self.generation == gen, self.webView === webView else { return }
            let html2 = (try? await webView.evaluateJavaScript(Self.capturedConfigScript)) as? String ?? ""
            await self.finish(html2, finalURL: webView.url, generation: gen)
        }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        finishThrowing(error, generation: generation)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        finishThrowing(error, generation: generation)
    }
    private func finish(_ html: String, finalURL: URL?, generation gen: Int) async {
        guard gen == generation, !finishing, continuation != nil else { return }
        finishing = true
        timeoutTask?.cancel(); timeoutTask = nil
        let epoch = requestEpoch
        let cookies = await WebCookieSync.pullFromWebView()
        if !cookies.isEmpty {
            SessionStore.shared.mergeCookies(cookies, expectedEpoch: epoch)
        }
        guard gen == generation, let c = continuation else { return }
        continuation = nil
        if html.isEmpty || HTTPClient.isCloudflare(html, status: self.lastMainFrameStatus) {
            c.resume(throwing: NSErr.cloudflare)
        } else { c.resume(returning: (html, finalURL)) }
        advance()
    }
}

// MARK: - Image loading: memory+disk cache, downsample, dedup, concurrency limit, retry, no cache on failure
actor ImageLoader {
    static let shared = ImageLoader()
    /// 内存缓存上限：最多 200 张 / 约 64MB（按像素字节数计 cost），
    /// NSCache 在内存压力下也会自动淘汰（P2）。
    /// NSCache 本身线程安全，nonisolated 暴露供同步读缓存：
    /// RemoteImageView 首帧直接命中，避免滚动复现时闪转圈
    /// 与高度塌陷（1.1.37 滑到底跳回一楼修复）。
    nonisolated let memory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 200
        c.totalCostLimit = 64 * 1024 * 1024
        return c
    }()

    /// 头像专用内存缓存：与 2400px 正文大图彻底隔离，
    /// 避免看几张帖子大图就把列表头像全部挤出内存
    /// （1.6 头像滞后优化文档）。
    nonisolated let avatarMemory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 500
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    /// 同步读取内存缓存（key 与 image(url:maxPixel:) 一致）。
    nonisolated func cachedSync(url: String, maxPixel: CGFloat) -> UIImage? {
        memory.object(forKey: "v2|\(url)|\(Int(maxPixel))" as NSString)
    }

    /// 统一生成头像缓存 key（同步读与异步加载共用）。
    nonisolated static func avatarCacheKey(uid: Int?, pageURL: String?) -> String? {
        let candidates = avatarCandidates(uid: uid, pageURL: pageURL)
        guard !candidates.isEmpty else { return nil }
        if let uid { return "avatar-uid-\(uid)" }
        let hash = SHA256.hash(data: Data(candidates[0].utf8))
            .map { String(format: "%02x", $0) }.joined()
        return "avatar-url-\(hash)"
    }

    /// 同步读取头像内存缓存：AvatarView 首帧直接命中，
    /// 不闪默认人像（1.5 头像提速文档）。
    nonisolated func cachedAvatarSync(uid: Int?, pageURL: String?) -> UIImage? {
        guard let key = Self.avatarCacheKey(uid: uid, pageURL: pageURL) else { return nil }
        return avatarMemory.object(forKey: key as NSString)
    }

    /// 后台预加载正文/Tabs 图片（maxPixel 与 RemoteImageView
    /// 一致 2400，确保命中同一内存缓存 key）。
    func prefetchImages(_ urls: [String], maxPixel: CGFloat = 2400) {
        var seen = Set<String>()
        for raw in urls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let abs = trimmed.hasPrefix("http") ? trimmed
                : (trimmed.hasPrefix("//") ? "https:" + trimmed : NSConfig.base + trimmed)
            guard seen.insert(abs).inserted else { continue }
            if cachedSync(url: abs, maxPixel: maxPixel) != nil { continue }
            Task.detached(priority: .utility) {
                _ = await ImageLoader.shared.image(url: abs, maxPixel: maxPixel)
            }
        }
    }
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var running = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// 磁盘缓存上限约 200MB，超限删最旧文件到 80%（P2）。
    private static let diskLimitBytes = 200 * 1024 * 1024
    private var diskCleanupRunning = false
    private var diskCleanupChecked = false
    private var writesSinceCleanup = 0

    private func cached(_ key: String) -> UIImage? { memory.object(forKey: key as NSString) }
    private func store(_ img: UIImage, key: String) {
        let cost = Int(img.size.width * img.scale * img.size.height * img.scale) * 4
        memory.setObject(img, forKey: key as NSString, cost: max(1, cost))
    }
    private func cachedAvatar(_ key: String) -> UIImage? {
        avatarMemory.object(forKey: key as NSString)
    }
    private func storeAvatar(_ img: UIImage, key: String) {
        let cost = Int(img.size.width * img.scale * img.size.height * img.scale) * 4
        avatarMemory.setObject(img, forKey: key as NSString, cost: max(1, cost))
    }

    /// 异步清理磁盘缓存：首次加载时查一次，之后每写 20 个文件查一次。
    /// 文件枚举/删除在 detached 任务做，不阻塞 actor 与主线程。
    private func scheduleDiskCleanupIfNeeded(afterWrite: Bool = false) {
        if afterWrite {
            writesSinceCleanup += 1
            guard writesSinceCleanup >= 20 else { return }
        } else {
            guard !diskCleanupChecked else { return }
            diskCleanupChecked = true
        }
        guard !diskCleanupRunning else { return }
        diskCleanupRunning = true
        writesSinceCleanup = 0
        let dir = diskDir
        Task.detached(priority: .utility) {
            Self.trimDisk(dir: dir)
            await self.diskCleanupDone()
        }
    }
    private func diskCleanupDone() { diskCleanupRunning = false }

    private static func trimDisk(dir: URL) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return }
        var entries: [(url: URL, size: Int, date: Date)] = []
        var total = 0
        for f in files {
            let v = try? f.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let size = v?.fileSize ?? 0
            total += size
            entries.append((f, size, v?.contentModificationDate ?? .distantPast))
        }
        guard total > diskLimitBytes else { return }
        let target = diskLimitBytes * 4 / 5
        for e in entries.sorted(by: { $0.date < $1.date }) {
            if total <= target { break }
            if (try? fm.removeItem(at: e.url)) != nil { total -= e.size }
        }
    }
    private let diskDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("ns-images")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// 正文大图并发上限 8，头像独立并发上限 12，互不阻塞
    /// （1.5 头像提速文档）。release 把槽位直接转交队首
    /// waiter（不先减后加），waiter 醒来不再 += 1，避免
    /// actor 重入时新请求抢先占槽突破上限（P2）。
    private var avatarRunning = 0
    private var avatarWaiters: [CheckedContinuation<Void, Never>] = []

    /// 头像专用 Session：单域名并发放宽至 12（突破
    /// URLSession.shared 默认 6 路限制），让首屏
    /// 10~12 个头像真正一次并行拉回（1.5 同步同出文档）。
    private static let avatarSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 12
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        cfg.urlCache = nil // 已有自管磁盘/内存缓存，避免重复占磁盘
        return URLSession(configuration: cfg)
    }()

    private func acquire() async {
        if running < 8 { running += 1; return }
        await withCheckedContinuation { waiters.append($0) }
        // 槽位已由 release 转交，running 计数不变。
    }
    private func release() {
        if !waiters.isEmpty {
            waiters.removeFirst().resume()  // 槽位转交，running 不变
        } else {
            running = max(0, running - 1)
        }
    }

    private func acquireAvatar() async {
        if avatarRunning < 12 { avatarRunning += 1; return }
        await withCheckedContinuation { avatarWaiters.append($0) }
    }
    private func releaseAvatar() {
        if !avatarWaiters.isEmpty {
            avatarWaiters.removeFirst().resume()
        } else {
            avatarRunning = max(0, avatarRunning - 1)
        }
    }

    func image(urls: [String], maxPixel: CGFloat = 160) async -> UIImage? {
        for u in urls {
            if let img = await image(url: u, maxPixel: maxPixel) { return img }
        }
        return nil
    }

    // MARK: Avatars — cached on the phone, keyed by uid (not by size/URL),
    // so list/detail/comments/profile/tab bar all share one disk entry and
    // a relaunch renders from disk without re-downloading.
    func avatar(uid: Int?, pageURL: String?, maxPixel: CGFloat = 160) async -> UIImage? {
        let candidates = avatarCandidates(uid: uid, pageURL: pageURL)
        guard !candidates.isEmpty,
              let key = Self.avatarCacheKey(uid: uid, pageURL: pageURL) else { return nil }
        scheduleDiskCleanupIfNeeded()
        if let m = cachedAvatar(key) { return m }
        if let t = inflight[key] { return await t.value }
        let targetMaxPixel = max(160, maxPixel)
        let dir = diskDir
        let task = Task<UIImage?, Never> {
            await self.loadAvatar(key: key, candidates: candidates, maxPixel: targetMaxPixel, dir: dir)
        }
        inflight[key] = task
        let result = await task.value
        inflight[key] = nil
        return result
    }

    /// 预取列表头像：前 16 条高优（覆盖首屏及紧邻行），其余低优，
    /// 上限 36 条（覆盖整页 30 条 + 置顶），按缓存 key 去重
    /// （1.6 头像滞后优化文档）。
    func prefetchAvatars(_ items: [(uid: Int?, pageURL: String?)]) {
        var seen = Set<String>()
        var queued = 0
        for item in items {
            guard queued < 36 else { break }
            guard let key = Self.avatarCacheKey(uid: item.uid, pageURL: item.pageURL),
                  seen.insert(key).inserted else { continue }
            if avatarMemory.object(forKey: key as NSString) != nil { continue }
            let prio: TaskPriority = queued < 16 ? .userInitiated : .utility
            queued += 1
            Task.detached(priority: prio) {
                _ = await ImageLoader.shared.avatar(uid: item.uid, pageURL: item.pageURL)
            }
        }
    }

    /// 首屏头像同步预热：等待传入头像全部进入内存缓存，
    /// 或到达 timeout 后立即返回（1.5 同步同出文档）。
    /// 磁盘命中场景通常 20~40ms 完成；弱网/慢图床触发
    /// 超时后不阻塞列表展示，已发起的下载任务继续在
    /// inflight 中完成并写入缓存。
    func warmUpAvatars(
        _ items: [(uid: Int?, pageURL: String?)],
        timeout: TimeInterval = 0.55
    ) async {
        // 去重并跳过已在内存缓存中的头像
        var seen = Set<String>()
        var pending: [(uid: Int?, pageURL: String?)] = []
        for item in items {
            guard let key = Self.avatarCacheKey(uid: item.uid, pageURL: item.pageURL),
                  seen.insert(key).inserted else { continue }
            if avatarMemory.object(forKey: key as NSString) != nil { continue }
            pending.append(item)
        }
        guard !pending.isEmpty else { return }

        // 独立启动下载任务（超时放行时不取消，避免浪费
        // 已经下了一半的头像）
        let tasks = pending.map { item in
            Task.detached(priority: .userInitiated) {
                _ = await ImageLoader.shared.avatar(uid: item.uid, pageURL: item.pageURL)
            }
        }

        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for t in tasks { _ = await t.value }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, timeout) * 1_000_000_000))
            }
            // 任意一方先完成即放行（全部完成 或 超时）
            _ = await group.next()
            group.cancelAll()
        }
    }

    private func loadAvatar(key: String, candidates: [String], maxPixel: CGFloat, dir: URL) async -> UIImage? {
        let file = dir.appendingPathComponent(
            SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".img")

        // 1. 磁盘读取与解码脱离 actor 并行执行，避免冷启动
        // 首屏头像在 actor 上排单队串行读盘解码。
        let diskImage: UIImage? = await Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: file) else { return nil }
            if Self.isImageData(data),
               let img = await Self.decode(data, maxPixel: maxPixel, forceSquare: true),
               img.size.width >= 8 {
                return img
            }
            try? FileManager.default.removeItem(at: file)   // corrupt/HTML cache: drop, refetch
            return nil
        }.value

        if let diskImage {
            storeAvatar(diskImage, key: key)
            return diskImage
        }

        // 2. 磁盘未命中走独立头像网络通道；失败不缓存。
        for url in candidates {
            if let data = await fetchAvatarData(url) {
                let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
                    guard let img = await Self.decode(data, maxPixel: maxPixel, forceSquare: true),
                          img.size.width >= 8 else { return nil }
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    // SVG default avatars are cached as rendered PNG so a
                    // relaunch shows them instantly without re-rendering.
                    let toCache = Self.isSVG(data) ? (img.pngData() ?? data) : data
                    try? toCache.write(to: file, options: .atomic)
                    return img
                }.value
                if let decoded {
                    scheduleDiskCleanupIfNeeded(afterWrite: true)
                    storeAvatar(decoded, key: key)
                    return decoded
                }
            }
            // candidate failed (404 / CF HTML / not an image): try next, cache nothing
        }
        return nil
    }

    /// 头像专用请求：独立 12 并发槽位，404/403/410 立即切
    /// 下一个候选 URL，不空等重试（1.5 头像提速文档）。
    /// 返回数据仅当真的是图片（magic bytes），绝不缓存
    /// Cloudflare 挑战页。
    private func fetchAvatarData(_ url: String) async -> Data? {
        guard let u = URL(string: url) else { return nil }
        await acquireAvatar()
        defer { releaseAvatar() }
        for attempt in 0..<2 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: 250_000_000) }
            var req = URLRequest(url: u, timeoutInterval: 10)
            req.setValue(NSConfig.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(NSConfig.imageAccept, forHTTPHeaderField: "Accept")
            req.setValue(NSConfig.acceptLanguage, forHTTPHeaderField: "Accept-Language")
            let isNSAvatar = u.host.map { NSConfig.isNodeSeekDomain($0) } ?? false
            req.setValue("image", forHTTPHeaderField: "Sec-Fetch-Dest")
            req.setValue("no-cors", forHTTPHeaderField: "Sec-Fetch-Mode")
            req.setValue(isNSAvatar ? "same-origin" : "cross-site", forHTTPHeaderField: "Sec-Fetch-Site")
            req.setValue(NSConfig.base + "/", forHTTPHeaderField: "Referer")
            // 登录 Cookie 只发给 nodeseek 域，绝不带到第三方图床/Gravatar。
            if let host = u.host, NSConfig.isNodeSeekDomain(host) {
                let cookie = await MainActor.run { SessionStore.shared.cookieHeader }
                if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
            }
            guard let (data, resp) = try? await Self.avatarSession.data(for: req) else { continue }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200, Self.isImageData(data) {
                return data
            }
            if code == 404 || code == 403 || code == 410 {
                return nil
            }
        }
        return nil
    }

    static func isImageData(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        let b = [UInt8](data.prefix(12))
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return true }        // PNG
        if b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return true }                      // JPEG
        if b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return true }                      // GIF
        if b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46,
           b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return true }      // WebP
        if b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70 { return true }        // AVIF/HEIF (ftyp)
        return isSVG(data)
    }

    /// NodeSeek default avatars are SVG served as /avatar/{uid}.png
    /// (extension lies). The old magic-bytes check rejected them, so
    /// default-avatar users (e.g. the 公测 pinned posts) showed blank.
    /// Detection per NS Connect SVGContentInspector: <svg in the prefix.
    static func isSVG(_ data: Data) -> Bool {
        guard let prefix = String(data: data.prefix(512), encoding: .utf8) else { return false }
        let low = prefix.lowercased()
        return low.contains("<svg") || (low.contains("<?xml") && low.contains("svg"))
    }

    /// forceSquare: 头像 true（正方形渲染不变）；正文图 false，
    /// SVG 徽章/统计图按原始宽高比渲染，不再拉成正方形
    /// （sry 2026-12-12 SVG 徽章修复说明）。
    static func decode(_ data: Data, maxPixel: CGFloat, forceSquare: Bool = false) async -> UIImage? {
        if isSVG(data) {
            return await SVGAvatarRenderer.render(data, maxSide: maxPixel, forceSquare: forceSquare)
        }
        return downsample(data, maxPixel: maxPixel)
    }

    func image(url: String, maxPixel: CGFloat = 160) async -> UIImage? {
        // v2：绕过旧版已落盘的防直链「403 提示图」污染缓存（1.5）。
        let key = "v2|\(url)|\(Int(maxPixel))"
        scheduleDiskCleanupIfNeeded()
        if let m = cached(key) { return m }
        if let t = inflight[key] { return await t.value }
        let task = Task<UIImage?, Never> { await self.load(key: key, url: url, maxPixel: maxPixel) }
        inflight[key] = task
        let result = await task.value
        inflight[key] = nil
        return result
    }

    /// 含中文/空格的图片 URL 百分比编码兜底（1.5）。
    private static func makeURL(_ raw: String) -> URL? {
        if let u = URL(string: raw) { return u }
        if let encoded = raw.addingPercentEncoding(
            withAllowedCharacters: .urlFragmentAllowed),
           let u = URL(string: encoded) {
            return u
        }
        return nil
    }

    /// 已知拒绝跨站 Referer 的图床域名：默认不带 Referer，避免首请求吃 403。
    private static func prefersNoReferer(host: String?) -> Bool {
        guard let h = host?.lowercased() else { return false }
        let suffixes = [
            "sinaimg.cn", "hdslb.com", "mmbiz.qpic.cn", "qpic.cn",
            "zhimg.com", "baidu.com", "bdstatic.com", "pximg.net"
        ]
        return suffixes.contains { h == $0 || h.hasSuffix("." + $0) }
    }

    private func load(key: String, url: String, maxPixel: CGFloat) async -> UIImage? {
        // 内联 data:image/...;base64,... 直接本地解码，不走网络（1.5）。
        if url.lowercased().hasPrefix("data:image/"),
           let comma = url.firstIndex(of: ",") {
            let b64 = String(url[url.index(after: comma)...])
            if let data = Data(base64Encoded: b64,
                               options: .ignoreUnknownCharacters),
               let img = await Self.decode(data, maxPixel: maxPixel) {
                store(img, key: key)
                return img
            }
            return nil
        }
        let file = diskDir.appendingPathComponent(SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".img")
        if let data = try? Data(contentsOf: file) {
            if Self.isImageData(data), let img = await Self.decode(data, maxPixel: maxPixel) {
                store(img, key: key); return img
            }
            try? FileManager.default.removeItem(at: file)
        }
        guard let u = Self.makeURL(url) else { return nil }
        await acquire()
        defer { release() }
        let isNS = u.host.map { NSConfig.isNodeSeekDomain($0) } ?? false
        // 对齐 Safari 网页嵌入 <img> 行为：默认带 Referer（兼容 16 图床等
        // 防直链图床，避免其返回 HTTP 200 的「403 提示图」并污染缓存）；
        // 仅对已知拒跨站 Referer 的域名默认不带；403/401 时仍自动切换重试。
        var sendReferer = isNS || !Self.prefersNoReferer(host: u.host)
        for attempt in 0..<3 {
            if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 400_000_000) }
            var req = URLRequest(url: u, timeoutInterval: 15)
            req.setValue(NSConfig.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue(NSConfig.imageAccept, forHTTPHeaderField: "Accept")
            req.setValue(NSConfig.acceptLanguage, forHTTPHeaderField: "Accept-Language")
            req.setValue("image", forHTTPHeaderField: "Sec-Fetch-Dest")
            req.setValue("no-cors", forHTTPHeaderField: "Sec-Fetch-Mode")
            req.setValue(isNS ? "same-origin" : "cross-site", forHTTPHeaderField: "Sec-Fetch-Site")
            if sendReferer {
                req.setValue(NSConfig.base + "/", forHTTPHeaderField: "Referer")
            }
            // 登录 Cookie 只发给 nodeseek 域，绝不带到第三方图床/Gravatar。
            if isNS {
                let cookie = await MainActor.run { SessionStore.shared.cookieHeader }
                if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
            }
            guard let (data, resp) = try? await URLSession.shared.data(for: req) else { continue }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200, Self.isImageData(data),
               let img = await Self.decode(data, maxPixel: maxPixel) {
                try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
                scheduleDiskCleanupIfNeeded(afterWrite: true)
                store(img, key: key)
                return img
            }
            if !isNS && (code == 403 || code == 401) {
                sendReferer.toggle()
            }
        }
        return nil // failure not cached
    }

    static func downsample(_ data: Data, maxPixel: CGFloat) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return UIImage(data: data) }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }

    /// 换头像后清掉该 uid 的内存+磁盘缓存，下次显示重新拉新头像。
    func invalidateAvatar(uid: Int) {
        let key = "avatar-uid-\(uid)"
        avatarMemory.removeObject(forKey: key as NSString)
        memory.removeObject(forKey: key as NSString)
        let file = diskDir.appendingPathComponent(
            SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined() + ".img")
        try? FileManager.default.removeItem(at: file)
    }

    func clearDisk() {
        try? FileManager.default.removeItem(at: diskDir)
        // Recreate immediately: without this, every later disk write fails
        // silently until relaunch and avatars stop being cached.
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
        memory.removeAllObjects()
        avatarMemory.removeAllObjects()
    }
}

/// Avatar candidates: page HTML 已给出的真实 src 优先
/// （带版本/哈希的精确地址，少一次无效请求），
/// /avatar/{uid}.png 兜底（1.5 头像提速文档）。
func avatarCandidates(uid: Int?, pageURL: String?) -> [String] {
    var out: [String] = []
    if let p0 = pageURL, !p0.isEmpty {
        var p = p0.replacingOccurrences(of: "&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if p.hasPrefix("http://") { p = "https://" + p.dropFirst(7) }   // ATS: upgrade
        let abs = p.hasPrefix("https://") ? p : (p.hasPrefix("//") ? "https:" + p : NSConfig.base + (p.hasPrefix("/") ? p : "/" + p))
        // Gravatar: ask for a bigger render than the scraped thumbnail size
        if abs.contains("gravatar.com"), !abs.contains("s=") {
            out.append(abs + (abs.contains("?") ? "&" : "?") + "s=256")
        }
        if !out.contains(abs) { out.append(abs) }
    }
    if let uid {
        let fallback = "\(NSConfig.base)/avatar/\(uid).png"
        if !out.contains(fallback) { out.append(fallback) }
    }
    return out
}

// MARK: - SVG rendering (avatars + inline badges/diagrams)
// NS Connect renders these with SVGKit; we render with an offscreen
// WKWebView snapshot instead (no extra dependency) and cache the PNG.
// 头像 forceSquare 正方形；正文 SVG（徽章约 120x20、统计图）先解析
// width/height/viewBox、没有则 JS 读 naturalWidth/Height，按真实
// 宽高比截图，Retina 倍率渲染（sry 2026-12-12 SVG 修复说明）。
@MainActor
final class SVGAvatarRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<UIImage?, Never>?
    private var finished = false
    private var forceSquare = false
    private var maxSide: CGFloat = 512
    private var knownSize: CGSize?

    static func render(_ data: Data, maxSide: CGFloat, forceSquare: Bool = false) async -> UIImage? {
        let renderer = SVGAvatarRenderer()
        return await renderer.render(data, maxSide: maxSide, forceSquare: forceSquare)
    }

    private func render(_ data: Data, maxSide: CGFloat, forceSquare: Bool) async -> UIImage? {
        self.forceSquare = forceSquare
        self.maxSide = min(1200, max(128, maxSide))
        self.knownSize = forceSquare ? nil : Self.parseIntrinsicSize(data)

        let targetSize: CGSize
        if forceSquare {
            let s = min(512, max(256, maxSide))
            targetSize = CGSize(width: s, height: s)
        } else if let intrinsic = knownSize {
            targetSize = Self.clampedSize(intrinsic, maxSide: self.maxSide)
        } else {
            // 未声明宽高/viewBox 时先用临时画布加载，didFinish 时按 naturalWidth/Height 调整
            targetSize = CGSize(width: 300, height: 150)
        }

        let b64 = data.base64EncodedString()
        let imgStyle: String
        if forceSquare || knownSize != nil {
            imgStyle = "display:block;width:\(Int(targetSize.width))px;height:\(Int(targetSize.height))px;"
        } else {
            imgStyle = "display:block;"
        }

        let html = """
        <html><head><meta name="viewport" content="width=device-width,initial-scale=1"></head>
        <body style="margin:0;padding:0;background:transparent">
        <img id="svgimg" src="data:image/svg+xml;base64,\(b64)" style="\(imgStyle)">
        </body></html>
        """

        return await withCheckedContinuation { cont in
            continuation = cont
            let wv = WKWebView(frame: CGRect(origin: .zero, size: targetSize))
            wv.isOpaque = false
            wv.backgroundColor = .clear
            wv.scrollView.isScrollEnabled = false
            wv.navigationDelegate = self
            webView = wv
            wv.loadHTMLString(html, baseURL: nil)
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                self.finish(nil)
            }
        }
    }

    private func finish(_ image: UIImage?) {
        guard !finished else { return }
        finished = true
        continuation?.resume(returning: image)
        continuation = nil
        webView?.navigationDelegate = nil
        webView = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            // 头像（forceSquare）内联 base64 且尺寸固定，等待缩短；
            // 正文非正方形 SVG 保持 120ms（1.6 头像滞后优化文档）。
            let delayNs: UInt64 = self.forceSquare ? 40_000_000 : 120_000_000
            try? await Task.sleep(nanoseconds: delayNs)
            guard let wv = self.webView, !self.finished else { return }

            if !self.forceSquare && self.knownSize == nil {
                // 兜底：从浏览器实际解码结果读取原始宽高，按比例调整画布
                let js = "(() => { const i = document.getElementById('svgimg'); return i ? [i.naturalWidth, i.naturalHeight] : [0, 0]; })()"
                if let arr = (try? await wv.evaluateJavaScript(js)) as? [NSNumber],
                   arr.count == 2,
                   arr[0].doubleValue > 0, arr[1].doubleValue > 0 {
                    let nat = CGSize(width: arr[0].doubleValue, height: arr[1].doubleValue)
                    let clamped = Self.clampedSize(nat, maxSide: self.maxSide)
                    wv.frame = CGRect(origin: .zero, size: clamped)
                    _ = try? await wv.evaluateJavaScript(
                        "(() => { const i = document.getElementById('svgimg'); if (i) { i.style.width='\(Int(clamped.width))px'; i.style.height='\(Int(clamped.height))px'; } })()"
                    )
                    try? await Task.sleep(nanoseconds: 80_000_000)
                }
            }

            let config = WKSnapshotConfiguration()
            config.rect = wv.bounds
            wv.takeSnapshot(with: config) { [weak self] image, _ in
                Task { @MainActor in self?.finish(image) }
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(nil)
    }

    /// 保持原尺寸不放大，超过 maxSide 时等比缩小
    private static func clampedSize(_ size: CGSize, maxSide: CGFloat) -> CGSize {
        let w = max(size.width, 1)
        let h = max(size.height, 1)
        let longest = max(w, h)
        let scale = longest > maxSide ? (maxSide / longest) : 1.0
        return CGSize(width: max(1, ceil(w * scale)), height: max(1, ceil(h * scale)))
    }

    /// 从 <svg> 根标签解析 width/height 或 viewBox
    private static func parseIntrinsicSize(_ data: Data) -> CGSize? {
        guard let head = String(data: data.prefix(2048), encoding: .utf8),
              let svgRegex = try? NSRegularExpression(pattern: "<svg\\b[^>]*>", options: [.caseInsensitive, .dotMatchesLineSeparators]),
              let match = svgRegex.firstMatch(in: head, range: NSRange(head.startIndex..., in: head)),
              let range = Range(match.range, in: head)
        else { return nil }

        let tag = String(head[range])

        func attrNumber(_ name: String) -> CGFloat? {
            // (?<![A-Za-z-]) 避免 stroke-width 之类误匹配 width
            let p = "(?<![A-Za-z-])\(name)\\s*=\\s*[\"']\\s*([0-9]+(?:\\.[0-9]+)?)(?:px)?\\s*[\"']"
            guard let r = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
                  let m = r.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
                  let vr = Range(m.range(at: 1), in: tag),
                  let val = Double(tag[vr]), val > 0
            else { return nil }
            return CGFloat(val)
        }

        if let w = attrNumber("width"), let h = attrNumber("height") {
            return CGSize(width: w, height: h)
        }

        // 只取 viewBox 属性值本身解析，避免 xmlns 等其它属性里的数字混入
        let vbPattern = "(?<![A-Za-z-])viewBox\\s*=\\s*[\"']\\s*([-0-9.]+(?:[\\s,]+[-0-9.]+){3})\\s*[\"']"
        if let r = try? NSRegularExpression(pattern: vbPattern, options: .caseInsensitive),
           let m = r.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)),
           let vr = Range(m.range(at: 1), in: tag) {
            let nums = tag[vr]
                .components(separatedBy: CharacterSet(charactersIn: " ,"))
                .compactMap { Double($0) }
            if nums.count == 4, nums[2] > 0, nums[3] > 0 {
                let vbW = CGFloat(nums[2]), vbH = CGFloat(nums[3])
                if let w = attrNumber("width") { return CGSize(width: w, height: w * vbH / vbW) }
                if let h = attrNumber("height") { return CGSize(width: h * vbW / vbH, height: h) }
                return CGSize(width: vbW, height: vbH)
            }
        }
        return nil
    }
}
