// 数据层对照开源项目 NS Connect（tyrad/nodeseek，MIT）修正，见仓库根目录 NOTICE.md。
// 本文件的接口路径/请求体/签名算法参考其各 Client 与 AutomationScripts 的做法改编；
// UI 与架构为本项目自有。写接口在参考项目里多经隐藏 WebView 同源 fetch 发出，
// 这里用 URLSession + 同步 Cookie 发同样的请求；Cloudflare 拦截时仍可能失败并如实报错。
import Foundation
import CryptoKit
import SwiftUI
import PhotosUI

/// 站点写接口的两种校验（对照参考项目验证过的做法）：
/// - 发帖/编辑：请求头 `csrf-token` 是前端随机生成的 16 位字符串，无动态签名。
/// - 投票等少数接口：`x-dynamic-sign` = SHA-1(method + "\n\n" + 完整URL + "\n\n" + UA + "\n\n" + body)。
/// 其余反应/签到/关注/私信接口不带签名，只靠登录 Cookie。
enum DynamicSign {
    static func csrfToken() -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<16).map { _ in alphabet.randomElement()! })
    }
    static func sign(method: String, url: String, body: String) -> String {
        let text = [method, url, NSConfig.userAgent, body].joined(separator: "\n\n")
        return Insecure.SHA1.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func headers(method: String, path: String, body: [String: Any]?) -> [String: String] {
        let bodyStr = body.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        return ["x-dynamic-sign": sign(method: method, url: NSConfig.base + path, body: bodyStr)]
    }
}

private func jsonInt(_ d: [String: Any], _ keys: [String]) -> Int? {
    for k in keys {
        if let v = d[k] as? Int { return v }
        if let v = d[k] as? Double { return Int(v) }
        if let v = d[k] as? String, let n = Int(v) { return n }
    }
    return nil
}
private func jsonStr(_ d: [String: Any], _ keys: [String]) -> String? {
    for k in keys { if let v = d[k] as? String, !v.isEmpty { return v } }
    return nil
}
/// 区分「服务端明确返回空字符串」与「字段缺失」（P1-6）：
/// 前者返回 ""（网页清空要能覆盖本地），后者返回 nil（保留本地预填）。
private func jsonStrAllowEmpty(_ d: [String: Any], _ keys: [String]) -> String? {
    for k in keys { if let v = d[k] as? String { return v } }
    return nil
}
/// getInfo detail.roles[].display_text（对照 NS Connect loadProfile：
/// roleNames = roles.compactMap(\.displayText)，如交易中介/管理/服主）。
func roleNames(from detail: [String: Any]) -> [String] {
    let roles = detail["roles"] as? [[String: Any]] ?? []
    var out: [String] = []
    for r in roles {
        if let t = jsonStr(r, ["display_text", "displayText", "name"]),
           !out.contains(t) { out.append(t) }
    }
    return out
}
private func checkSuccess(_ obj: Any) throws {
    if let d = obj as? [String: Any], let ok = d["success"] as? Bool, !ok {
        throw NSErr.msg(jsonStr(d, ["message", "msg", "error"]) ?? "操作失败（服务端拒绝）")
    }
}

enum HotPeriod: String, CaseIterable, Identifiable {
    case realtime = "实时"
    case day = "日"
    case week = "周"
    var id: String { rawValue }

    fileprivate var apiURLs: [String] {
        switch self {
        case .realtime: return ["https://api.bimg.eu.org/hot.json"]
        case .day:      return ["https://api.bimg.eu.org/daily.json", "https://api.bimg.eu.org/hot.json"]
        case .week:     return ["https://api.bimg.eu.org/weekly.json"]
        }
    }
}

struct PostRepository {
    func list(category: Category, sort: SortMode, page: Int) async throws -> [PostSummary] {
        // 路径规则：全部 /page-N；板块 /categories/{slug}（第 2 页起 /categories/{slug}/page-N）；
        // 推荐 = 推荐阅读 /award/page-N。排序 sortBy=postTime|replyTime。
        let p = max(1, page)
        let path: String
        switch category {
        case .all: path = "/page-\(p)"
        case .recommend: path = "/award/page-\(p)"
        default:
            let slug = category.slug ?? "daily"
            path = p > 1 ? "/categories/\(slug)/page-\(p)" : "/categories/\(slug)"
        }
        let html = try await HTTPClient.shared.getHTML("\(path)?sortBy=\(sort.query)")
        return await Task.detached(priority: .userInitiated) { HTMLParse.parsePostList(html) }.value
    }

    /// Home first page: pinned carousel (rotateTopics + pinned rows,
    /// carousel first, deduped) split out from the normal list.
    func homeList(category: Category, sort: SortMode, page: Int) async throws
        -> (pinned: [PostSummary], posts: [PostSummary]) {
        let p = max(1, page)
        let path: String
        switch category {
        case .all: path = "/page-\(p)"
        case .recommend: path = "/award/page-\(p)"
        default:
            let slug = category.slug ?? "daily"
            path = p > 1 ? "/categories/\(slug)/page-\(p)" : "/categories/\(slug)"
        }
        let html = try await HTTPClient.shared.getHTML("\(path)?sortBy=\(sort.query)")
        return await Task.detached(priority: .userInitiated) {
            let posts = HTMLParse.parsePostList(html)
            guard p == 1 else { return ([], posts) }
            // 轮播清单 rotateTopics（全部配置根）+ 列表置顶行合并去重；
            // 轮播条目缺标题/作者时用列表同 id 行补齐，补不到的丢弃，
            // 保证轮播里每条都是可显示的整行。
            let byID = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var pinned: [PostSummary] = []
            for var r in HTMLParse.parseRotateTopics(html) {
                if let row = byID[r.id] {
                    if r.title.isEmpty { r.title = row.title }
                    if r.author.isEmpty { r.author = row.author }
                    if r.authorUID == nil { r.authorUID = row.authorUID }
                    if r.avatarURL == nil { r.avatarURL = row.avatarURL }
                    if r.createdAt == nil, let rowDate = row.createdAt {
                        r.createdAt = rowDate
                        r.timeText = row.timeText
                    } else if r.timeText.isEmpty {
                        r.timeText = row.timeText
                    }
                    if r.category.isEmpty { r.category = row.category }
                    if r.views == 0 { r.views = row.views }
                    if r.comments == 0 { r.comments = row.comments }
                    if r.requiredLevel == nil { r.requiredLevel = row.requiredLevel }
                }
                if !r.title.isEmpty { pinned.append(r) }
            }
            let seen = Set(pinned.map { $0.id })
            pinned += posts.filter { $0.pinned && !seen.contains($0.id) }
            let pinnedIDs = Set(pinned.map { $0.id })
            return (pinned, posts.filter { !pinnedIDs.contains($0.id) })
        }.value
    }

    func detail(id: Int, page: Int) async throws -> PostDetail {
        let html = try await HTTPClient.shared.getHTML("/post-\(id)-\(max(1, page))")
        guard var d = await Task.detached(priority: .userInitiated, operation: {
            HTMLParse.parseDetail(html, postID: id, page: page)
        }).value else { throw NSErr.parse }
        // 仅用本地缓存 0ms 快填，不阻塞首屏正文与评论渲染；
        // 未命中的作者资料由 DetailViewModel 后台异步拉取回填。
        await applyCachedLevels(&d)
        return d
    }

    /// 楼层作者资料专用请求，对照 NS Connect NodeSeekAuthorRankClient：
    /// 裸 GET /api/account/getInfo/{uid}（不带 readme/signature 重参数），
    /// Referer 为帖子页，一次取齐等级 detail.rank（缺失按 coin 官网算法）、
    /// 加入天数（detail.created_at）、特殊标签（detail.roles[].display_text，
    /// 对照 NodeSeekUserContentClient.loadProfile 的 roles 解析）。
    func authorMeta(uid: Int, postID: Int) async -> AuthorMeta? {
        // 首屏已不等这批请求，后台回填也不做 600ms 延迟重试：
        // 单次请求即可，失败下次进帖自然再试，避免单个限流/
        // 慢请求拖死整批回填。
        if let obj = try? await HTTPClient.shared.requestJSON(
            "/api/account/getInfo/\(uid)",
            extra: ["Referer": "\(NSConfig.base)/post-\(postID)-1"]),
           let d = obj as? [String: Any], (d["success"] as? Bool) == true,
           let detail = d["detail"] as? [String: Any],
           let lv = jsonInt(detail, ["rank"])
               ?? levelFromCoin(jsonInt(detail, ["coin"])) {
            let rawCreatedAt = jsonStr(detail, ["created_at", "createdAt"])
            return AuthorMeta(
                level: lv,
                joinedDays: joinedDays(fromCreatedAt: rawCreatedAt),
                createdAt: rawCreatedAt,
                roles: roleNames(from: detail))
        }
        return nil
    }

    /// 详情作者资料补齐：详情 HTML 与 __config__ 里都没有作者等级/
    /// 加入天数/特殊标签全集，只能按 uid 调 getInfo 一次取齐
    /// （对照 NS Connect NodeSeekAuthorRankClient + loadProfile roles）。
    /// 结果按 uid 缓存（内存+磁盘 7 天），翻页/重复进帖不重复请求，
    /// 每楼不额外发请求。首屏只做 0ms 缓存快填立刻渲染，未命中
    /// 作者由 DetailViewModel 后台异步拉取增量回填，不再同步死等
    /// 全页作者 getInfo（旧版正文已返回却白屏转圈 3~10s+）。

    /// 0ms 本地缓存快填（不发任何网络请求）
    private func applyCachedLevels(_ d: inout PostDetail) async {
        let uids = collectAuthorUIDs(from: d)
        guard !uids.isEmpty else { return }
        let cached = await AuthorMetaCache.shared.cachedMetas(for: uids)
        Self.mergeAuthorMetas(cached, into: &d)
    }

    /// 后台异步拉取未命中缓存的作者等级/加入天数/特殊标签
    func fetchMissingAuthorMetas(postID: Int, uids: [Int]) async -> [Int: AuthorMeta] {
        guard !uids.isEmpty else { return [:] }
        return await AuthorMetaCache.shared.metas(for: uids) { uid in
            await self.authorMeta(uid: uid, postID: postID)
        }
    }

    /// 按楼层顺序分批增量拉取未命中缓存的作者资料（前几楼优先显示）
    func fetchMissingAuthorMetasStreaming(
        postID: Int,
        orderedUIDs: [Int],
        onBatch: @escaping @Sendable ([Int: AuthorMeta]) async -> Void
    ) async {
        guard !orderedUIDs.isEmpty else { return }
        await AuthorMetaCache.shared.metasStreaming(
            for: orderedUIDs,
            chunkSize: 6,
            fetch: { uid in await self.authorMeta(uid: uid, postID: postID) },
            onBatch: onBatch
        )
    }

    func collectAuthorUIDs(from d: PostDetail) -> [Int] {
        var uids = Set<Int>()
        if let u = d.authorUID { uids.insert(u) }
        for c in d.comments {
            if let u = c.authorUID { uids.insert(u) }
        }
        return Array(uids)
    }

    static func mergeAuthorMetas(_ metas: [Int: AuthorMeta], into d: inout PostDetail) {
        guard !metas.isEmpty else { return }
        func mergeRoles(_ existing: [String], _ extra: [String]) -> [String] {
            var out = existing
            for r in extra where !out.contains(r) { out.append(r) }
            return out
        }
        if let u = d.authorUID, let m = metas[u] {
            if d.level == nil { d.level = m.level }
            if d.authorJoinedDays == nil { d.authorJoinedDays = m.joinedDays }
            d.authorRoles = mergeRoles(d.authorRoles, m.roles)
        }
        for i in d.comments.indices {
            if let u = d.comments[i].authorUID, let m = metas[u] {
                if d.comments[i].level == nil { d.comments[i].level = m.level }
                if d.comments[i].joinedDays == nil { d.comments[i].joinedDays = m.joinedDays }
                d.comments[i].roles = mergeRoles(d.comments[i].roles, m.roles)
            }
        }
    }

    /// 帖子搜索：服务端原生支持 category={slug} 板块筛选与
    /// sortBy=postTime（每页最多 50 条），约 2 秒一次 429 频控。
    /// 全部/推荐 slug 为 nil，不带 category 走全站结果。
    func search(_ keyword: String, page: Int,
                category: Category = .all) async throws -> [PostSummary] {
        var comps = URLComponents()
        comps.path = "/search"
        var items = [URLQueryItem(name: "q", value: keyword)]
        if page > 1 { items.append(URLQueryItem(name: "page", value: "\(page)")) }
        if let slug = category.slug, !slug.isEmpty {
            items.append(URLQueryItem(name: "category", value: slug))
        }
        items.append(URLQueryItem(name: "sortBy", value: SortMode.newPost.query))
        comps.queryItems = items

        let html: String
        do {
            html = try await HTTPClient.shared.getHTML(comps.string ?? "/search")
        } catch let NSErr.http(code, _) where code == 429 {
            throw NSErr.msg("搜索过于频繁，请 2 秒后再试")
        }
        // .userInitiated 解析 + 搜索页禁用全页链接兜底，
        // 无结果严格为空，不抓页脚推广链接。
        let list = await Task.detached(priority: .userInitiated) {
            HTMLParse.parsePostList(html, allowFallbackLinks: false)
        }.value
        // NodeSeek 帖子 id 随发布时间严格递增，按 id 降序即按最新发布时间置顶
        return list.sorted { $0.id > $1.id }
    }

    /// 用户搜索：官方 JSON 接口 GET /api/account/find/{encoded}。
    /// 未登录服务端回 HTTP 500（USER NOT FOUND），友好提示先登录；
    /// 单字/过短关键词 success=false 透传服务端文案。
    func searchUsers(_ keyword: String) async throws -> [UserSearchItem] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = trimmed.addingPercentEncoding(
            withAllowedCharacters: allowed) ?? trimmed

        let obj: Any
        do {
            obj = try await HTTPClient.shared.requestJSON(
                "/api/account/find/\(encoded)",
                extra: ["Referer": "\(NSConfig.base)/member?q=\(encoded)"]
            )
        } catch NSErr.notLoggedIn {
            throw NSErr.msg("请先登录后再搜索用户")
        } catch let NSErr.http(code, body) {
            if code == 500 && body.uppercased().contains("USER NOT FOUND") {
                throw NSErr.msg("请先登录后再搜索用户")
            }
            if code == 429 {
                throw NSErr.msg("搜索过于频繁，请稍后再试")
            }
            throw NSErr.http(code, body)
        }

        guard let dict = obj as? [String: Any] else {
            throw NSErr.parse
        }
        if (dict["success"] as? Bool) == false {
            let msg = jsonStr(dict, ["message", "msg", "error"]) ?? "未找到相关用户"
            throw NSErr.msg(msg)
        }

        let list = dict["memberList"] as? [[String: Any]] ?? []
        return list.compactMap { item in
            guard let uid = jsonInt(item, ["member_id", "uid", "id"]), uid > 0,
                  let name = jsonStr(item, ["member_name", "name", "username"]) else {
                return nil
            }
            let lv = jsonInt(item, ["rank", "level"])
                ?? levelFromCoin(jsonInt(item, ["coin"]))
            let bio = jsonStr(item, ["bio"])?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let joinedRaw = jsonStr(item, ["created_at_str", "created_at", "createdAt"])
            let joined = joinedRaw.map { englishRelative($0) }
            return UserSearchItem(
                uid: uid,
                name: name,
                avatarURL: "/avatar/\(uid).png",
                level: lv,
                bio: (bio?.isEmpty == true) ? nil : bio,
                joinedText: (joined?.isEmpty == true) ? nil : joined,
                postCount: jsonInt(item, ["nPost", "postCount"]),
                commentCount: jsonInt(item, ["nComment", "commentCount"])
            )
        }
    }

    func hot(period: HotPeriod = .realtime) async throws -> [PostSummary] {
        // 第三方热榜插件公开 JSON（不带登录 Cookie）：
        // 实时 hot.json；日 daily.json（失败回退 hot.json）；周 weekly.json。
        for urlStr in period.apiURLs {
            guard let url = URL(string: urlStr) else { continue }
            var req = URLRequest(url: url, timeoutInterval: 8)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let posts = root["posts"] as? [[String: Any]] {
                let out: [PostSummary] = posts.compactMap { item in
                    guard let post = item["post"] as? [String: Any],
                          let pid = jsonInt(post, ["id"]), pid > 0,
                          let title = jsonStr(post, ["title"]) else { return nil }
                    let authorID = jsonInt(post, ["author_id"])
                    var time = ""
                    if let ts = (post["post_timestamp"] as? Double) ?? (post["post_timestamp"] as? Int).map(Double.init) {
                        time = englishRelative(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: ts)))
                    }
                    return PostSummary(id: pid, title: title,
                                       author: jsonStr(post, ["author"]) ?? "",
                                       authorUID: authorID,
                                       avatarURL: authorID.map { "/avatar/\($0).png" },
                                       level: nil, timeText: time,
                                       category: jsonStr(post, ["category"]) ?? "",
                                       views: jsonInt(post, ["views"]) ?? 0,
                                       comments: jsonInt(post, ["comments"]) ?? 0)
                }
                if !out.isEmpty { return out }
            }
        }
        // 兜底：第三方接口不可用时退回首页按浏览量排序
        let posts = try await list(category: .all, sort: .newComment, page: 1)
        return posts.sorted { $0.views > $1.views }
    }

    func userPosts(uid: Int, tab: String, page: Int) async throws -> [PostSummary] {
        // tab: posts / favorites / comments / following
        let p = max(1, page)
        switch tab {
        case "favorites", "collections":
            // 收藏列表接口只返回当前登录账号自己的收藏（无 uid 参数，
            // 接口不支持查他人）：明确传了他人 uid 时拒绝，绝不把
            // 自己的收藏冒充他人的返回。uid=0 为「我的收藏」入口。
            if uid > 0 {
                let myUID = await MainActor.run { SessionStore.shared.currentUser?.uid }
                if let myUID, myUID != uid {
                    throw NSErr.msg("暂不支持查看他人的收藏")
                }
            }
            let obj = try await HTTPClient.shared.requestJSON("/api/statistics/list-collection?page=\(p)")
            try checkSuccess(obj)
            let items = (obj as? [String: Any])?["collections"] as? [[String: Any]] ?? []
            return items.compactMap { d in
                guard let pid = jsonInt(d, ["post_id"]), let title = jsonStr(d, ["title"]) else { return nil }
                return PostSummary(id: pid, title: title, author: "", authorUID: nil, avatarURL: nil,
                                   level: nil, timeText: "", category: "", views: 0, comments: 0,
                                   requiredLevel: jsonInt(d, ["rank"]), countsKnown: false)
            }
        case "comments":
            return try await userCommentsPage(uid: uid, page: p).items
        case "following":
            // 关注名单接口 /api/fans/follow 只返回当前账号名单且是用户列表，
            // 无法映射成帖子列表；返回空，避免把 uid 当 postId 误跳。
            return []
        default: // posts
            let obj = try await HTTPClient.shared.requestJSON("/api/content/list-discussions?uid=\(uid)&page=\(p)")
            try checkSuccess(obj)
            let items = (obj as? [String: Any])?["discussions"] as? [[String: Any]] ?? []
            return items.compactMap { d in
                guard let pid = jsonInt(d, ["post_id"]), let title = jsonStr(d, ["title"]) else { return nil }
                // list-discussions 只回 rank/title/post_id（对照 NS Connect
                // DiscussionItem），没有浏览/评论数字段，隐藏计数不显示假 0
                // 时间/板块字段接口若回就填（不同版本字段名不一，多路取），
                // 没有则留空，行视图用作者名做 meta，不编造。
                let rawTime = jsonStr(d, ["created_at", "createdAt", "post_time",
                                          "postTime", "time", "date"]) ?? ""
                return PostSummary(id: pid, title: title, author: "", authorUID: uid,
                                   avatarURL: "/avatar/\(uid).png", level: nil,
                                   timeText: rawTime.isEmpty ? "" : englishRelative(rawTime),
                                   category: jsonStr(d, ["category", "category_name",
                                                         "categoryName", "node"]) ?? "",
                                   views: jsonInt(d, ["views", "view_count", "nView"]) ?? 0,
                                   comments: jsonInt(d, ["comments", "comment_count",
                                                         "nComment", "reply_count"]) ?? 0,
                                   requiredLevel: jsonInt(d, ["rank"]), countsKnown: false)
            }
        }
    }

    /// 用户评论分页：返回过滤后的评论列表与接口原始条数 rawCount。
    /// NodeSeek 的 /api/content/list-comments 会混入用户自己发帖的 #0 主楼
    /// （无 floor_id 且无 text），过滤掉后需按 rawCount 判断是否还有下一页，
    /// 避免因本页有效条数减少而提前断页。
    /// 同一帖子多条评论 post_id 相同，必须给每行唯一 rowKey，
    /// 否则 ForEach id 重复、行布局错乱出现大片空白。
    func userCommentsPage(uid: Int, page: Int) async throws -> (items: [PostSummary], rawCount: Int) {
        let p = max(1, page)
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/content/list-comments?uid=\(uid)&page=\(p)",
            extra: ["Referer": "\(NSConfig.base)/space/\(uid)#/comments"]
        )
        try checkSuccess(obj)
        let rawItems = (obj as? [String: Any])?["comments"] as? [[String: Any]] ?? []
        let parsed: [PostSummary] = rawItems.enumerated().compactMap { idx, d in
            guard let pid = jsonInt(d, ["post_id", "postId", "pid"]) else { return nil }
            let rawText = jsonStr(d, ["text", "content", "markdown", "body", "comment", "excerpt"]) ?? ""
            let cleanText = Self.cleanCommentExcerpt(rawText)
            let title = jsonStr(d, ["title", "post_title", "subject"]) ?? ""
            let floor = jsonInt(d, ["floor_id", "floorId", "floor"]) ?? 0

            // 接口混入的 #0 主楼记录（无楼层且无评论内容）：归属「主题帖」Tab，评论列表直接过滤。
            if floor <= 0 && cleanText.isEmpty { return nil }
            guard !title.isEmpty || !cleanText.isEmpty else { return nil }

            let displayExcerpt: String
            if !cleanText.isEmpty {
                displayExcerpt = cleanText
            } else {
                displayExcerpt = "[无文本内容]"
            }

            return PostSummary(id: pid,
                               title: title.isEmpty ? displayExcerpt : title,
                               author: "",
                               authorUID: uid,
                               avatarURL: "/avatar/\(uid).png",
                               level: nil,
                               timeText: floor > 0 ? "#\(floor)" : "",
                               category: title.isEmpty ? "" : displayExcerpt,
                               views: 0,
                               comments: 0,
                               requiredLevel: jsonInt(d, ["rank"]),
                               countsKnown: false,
                               rowKey: "c-\(pid)-\(floor)-\(p)-\(idx)",
                               targetFloor: floor > 0 ? floor : nil)
        }
        return (parsed, rawItems.count)
    }

    /// 清洗评论列表单行摘要：图片标签/Markdown 图片转为 [图片]，剥离 HTML 标签并压缩空白。
    private static func cleanCommentExcerpt(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        return raw
            .replacingOccurrences(of: #"<img\b[^>]*>"#, with: " [图片] ", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: " [图片] ", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 纯文本 @用户名解析 uid（HTML @链接已带 uid 时不走这里）。
    /// @链接形态是 /member?t={name}（对照 NS Connect 详情样本），
    /// 站点重定向到 /space/{uid}：先走这条并看最终 URL，再退
    /// /space/{name} 页面多路解析。中文名必须严格百分号编码
    /// （只留非保留字符），旧实现只抓 /space/{name} 一条路，
    /// 点点滴滴这类中文名真机解析失败、主页加载全空。
    /// 成功结果缓存；解析不到返回 nil 不乱跳。
    func resolveUID(name: String) async -> Int? {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if let cached = await MentionUIDCache.shared.get(trimmed) { return cached }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: allowed) ?? trimmed
        for path in ["/member?t=\(encoded)", "/space/\(encoded)"] {
            guard let page = try? await HTTPClient.shared.getHTMLResolved(path) else { continue }
            if let final = page.finalURL?.absoluteString,
               let uid = HTMLParse.uid(from: final), uid > 0 {
                await MentionUIDCache.shared.set(trimmed, uid)
                return uid
            }
            let html = page.html
            if let uid = await Task.detached(priority: .userInitiated, operation: {
                HTMLParse.resolveUID(html: html, name: trimmed)
            }).value {
                await MentionUIDCache.shared.set(trimmed, uid)
                return uid
            }
        }
        return nil
    }

    /// 用户主页资料。对照 NS Connect NodeSeekUserContentClient.loadProfile：
    /// GET /api/account/getInfo/{uid}?readme=1，Referer /space/{uid}，
    /// detail 字段 member_id/member_name/rank/coin/stardust/nPost/nComment/
    /// follows/fans/bio/readme/created_at/followed/roles[].display_text。
    /// signature=1 只在自己编辑资料时带（NS Connect ProfileEditClient），
    /// 看别人主页带它会让请求失败/资料全空——上一版无条件带
    /// ?readme=1&signature=1，真机别人主页只剩「用户{uid}」+假 Lv0+数据全 —。
    /// 等级拿不到保持 nil（界面显示加载中/重试），绝不兜底假 Lv0。
    func user(uid: Int, includeSignature: Bool = false) async throws -> NSUser {
        let paths = includeSignature
            ? ["/api/account/getInfo/\(uid)?readme=1&signature=1",
               "/api/account/getInfo/\(uid)?readme=1",
               "/api/account/getInfo/\(uid)"]
            : ["/api/account/getInfo/\(uid)?readme=1",
               "/api/account/getInfo/\(uid)",
               "/api/account/getInfo/\(uid)?readme=1"]
        var lastError: Error?
        for (i, path) in paths.enumerated() {
            if i > 0 { try? await Task.sleep(nanoseconds: 500_000_000) }
            do {
                let obj = try await HTTPClient.shared.requestJSON(
                    path, extra: ["Referer": "\(NSConfig.base)/space/\(uid)"])
                guard let d = obj as? [String: Any],
                      (d["success"] as? Bool) == true,
                      let detail = d["detail"] as? [String: Any] else {
                    lastError = NSErr.msg("资料接口返回异常")
                    continue
                }
                let realUID = jsonInt(detail, ["member_id", "memberId", "uid", "id"]) ?? uid
                guard realUID == uid else {
                    lastError = NSErr.msg("资料接口返回了其他用户")
                    continue
                }
                let rawName = jsonStr(detail, ["member_name", "memberName", "username", "name"]) ?? ""
                let level = jsonInt(detail, ["rank"])
                    ?? levelFromCoin(jsonInt(detail, ["coin"]))
                // 名字和等级都缺 = 这份响应不可用，换下一种参数重试，
                // 不把占位名+假等级当资料交出去。
                if isPlaceholderName(rawName), level == nil {
                    lastError = NSErr.msg("资料不完整")
                    continue
                }
                let rawCreatedAt = jsonStr(detail, ["created_at", "createdAt"])
                let computedDays = joinedDays(fromCreatedAt: rawCreatedAt)
                let roles = roleNames(from: detail)
                if let lv = level {
                    let freshMeta = AuthorMeta(
                        level: lv,
                        joinedDays: computedDays,
                        createdAt: rawCreatedAt,
                        roles: roles
                    )
                    Task { await AuthorMetaCache.shared.update(uid: realUID, meta: freshMeta) }
                }
                return NSUser(uid: realUID,
                              name: sanitizedDisplayName(rawName, uid: realUID),
                              avatarURL: "/avatar/\(realUID).png",
                              level: level,
                              signature: jsonStrAllowEmpty(detail, ["signature_markdown", "signatureMarkdown", "signature"]),
                              following: (detail["followed"] as? Bool) ?? false,
                              coin: jsonInt(detail, ["coin"]),
                              stardust: jsonInt(detail, ["stardust"]),
                              postCount: jsonInt(detail, ["nPost"]),
                              commentCount: jsonInt(detail, ["nComment"]),
                              follows: jsonInt(detail, ["follows"]),
                              fans: jsonInt(detail, ["fans"]),
                              bio: jsonStrAllowEmpty(detail, ["bio"]),
                              readme: jsonStrAllowEmpty(detail, ["readme"]),
                              joinedDays: computedDays,
                              roles: roles)
            } catch { lastError = error }
        }
        // getInfo 三种参数都失败才退回抓主页 HTML；解析不到等级保持 nil，
        // 界面显示加载失败可重试，不显示假 Lv0。
        if let html = try? await HTTPClient.shared.getHTML("/space/\(uid)") {
            let parsed = await Task.detached { HTMLParse.parseUserPage(html, uid: uid) }.value
            if !isPlaceholderName(parsed.name) || parsed.level != nil {
                return parsed
            }
        }
        throw lastError ?? NSErr.msg("资料加载失败")
    }

    func currentUser() async throws -> NSUser? {
        // 当前用户链路（对照 NS Connect loadAccount + loadProfile）：
        // 首页解析拿 uid（卡片/配置任一处），再用 getInfo 补齐全部资料；
        // 首页解析不到时用已知 uid（缓存用户/账号快照）直走 getInfo——
        // 用户主页就是这条链路且真机正常，旧实现把 getInfo 堵在首页解析
        // 成功之后，解析一断我的页就只剩「用户{uid}」占位、无数据行。
        let known: (uid: Int?, cached: NSUser?) = await MainActor.run {
            let s = SessionStore.shared
            let accountUID = s.accounts.first { $0.id == s.currentID }?.uid
                ?? Int(s.currentID)
            return (s.currentUser?.uid ?? accountUID, s.currentUser)
        }
        var parsed: NSUser?
        if let html = try? await HTTPClient.shared.getHTML("/") {
            parsed = await Task.detached { HTMLParse.parseCurrentUser(html) }.value
        }
        guard let uid = parsed?.uid ?? known.uid, uid > 0 else { return nil }
        if let full = try? await user(uid: uid), full.uid == uid {
            var merged = full
            // getInfo 名字异常时才退到首页解析的真实用户名，占位名不覆盖
            if isPlaceholderName(merged.name), let p = parsed, !isPlaceholderName(p.name) {
                merged.name = p.name
            }
            if merged.avatarURL == nil { merged.avatarURL = parsed?.avatarURL }
            if merged.level == nil { merged.level = parsed?.level }
            if merged.coin == nil { merged.coin = parsed?.coin }
            if merged.stardust == nil { merged.stardust = parsed?.stardust }
            if merged.signature == nil { merged.signature = known.cached?.signature }
            if merged.readme == nil { merged.readme = known.cached?.readme }
            if merged.bio == nil { merged.bio = known.cached?.bio ?? parsed?.bio }
            if merged.joinedDays == nil { merged.joinedDays = known.cached?.joinedDays ?? parsed?.joinedDays }
            if merged.roles == nil { merged.roles = known.cached?.roles }
            return merged
        }
        // getInfo 失败：首页解析结果 + 同 uid 缓存数据合并，数据行不消失
        if var p = parsed {
            if let c = known.cached, c.uid == uid {
                if isPlaceholderName(p.name), !isPlaceholderName(c.name) { p.name = c.name }
                if p.level == nil { p.level = c.level }
                if p.coin == nil { p.coin = c.coin }
                if p.stardust == nil { p.stardust = c.stardust }
                if p.postCount == nil { p.postCount = c.postCount }
                if p.commentCount == nil { p.commentCount = c.commentCount }
                if p.joinedDays == nil { p.joinedDays = c.joinedDays }
                if p.bio == nil { p.bio = c.bio }
                if p.signature == nil { p.signature = c.signature }
                if p.readme == nil { p.readme = c.readme }
                if p.roles == nil { p.roles = c.roles }
            }
            return p
        }
        return known.cached?.uid == uid ? known.cached : nil
    }

    /// 关注/粉丝名单：GET /api/fans/follow | /api/fans/fans，只返回当前账号名单
    /// （对照 NS Connect loadConnections，响应 {success, memberList:[...]}）。
    func connections(kind: String) async throws -> [NSUser] {
        let path = kind == "fans" ? "/api/fans/fans" : "/api/fans/follow"
        let obj = try await HTTPClient.shared.requestJSON(
            path, extra: ["Referer": "\(NSConfig.base)/fans?type=\(kind == "fans" ? "fans" : "follow")"])
        try checkSuccess(obj)
        let items = (obj as? [String: Any])?["memberList"] as? [[String: Any]] ?? []
        return items.compactMap { d in
            guard let uid = jsonInt(d, ["member_id"]), uid > 0 else { return nil }
            return NSUser(uid: uid,
                          name: sanitizedDisplayName(jsonStr(d, ["member_name"]) ?? "", uid: uid),
                          avatarURL: "/avatar/\(uid).png",
                          level: jsonInt(d, ["rank"]),
                          following: (d["followed"] as? Bool) ?? (kind != "fans"),
                          coin: jsonInt(d, ["coin"]), stardust: jsonInt(d, ["stardust"]),
                          postCount: jsonInt(d, ["nPost"]), commentCount: jsonInt(d, ["nComment"]),
                          fans: jsonInt(d, ["fans"]), bio: jsonStr(d, ["bio"]))
        }
    }

    /// 屏蔽名单：GET /api/block-list/list（对照 NS Connect blockListRequest，
    /// 响应 {success, data:[{block_member_id, block_member_name}]}）。
    func blockedMembers() async throws -> [BlockedMember] {
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/block-list/list", extra: ["Referer": "\(NSConfig.base)/setting"])
        try checkSuccess(obj)
        let items = (obj as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return items.compactMap { d in
            guard let uid = jsonInt(d, ["block_member_id"]), uid > 0 else { return nil }
            return BlockedMember(id: uid, name: jsonStr(d, ["block_member_name"]) ?? "用户\(uid)")
        }
    }
    /// 添加屏蔽按用户名（POST /api/block-list/add {block_member_name}）。
    func blockMember(name: String) async throws {
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/block-list/add", method: "POST", body: ["block_member_name": name],
            extra: ["Referer": "\(NSConfig.base)/setting", "Origin": NSConfig.base])
        try checkSuccess(obj)
    }
    /// 解除屏蔽按 uid（POST /api/block-list/del {block_member_id}）。
    func unblockMember(uid: Int) async throws {
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/block-list/del", method: "POST", body: ["block_member_id": uid],
            extra: ["Referer": "\(NSConfig.base)/setting", "Origin": NSConfig.base])
        try checkSuccess(obj)
    }
    /// 论坛管理记录：GET /api/admin/ruling/page-N（每页 20 条，最多 100 页）。
    /// 任意已登录账号可读，未登录时服务端可能返回 HTTP 500。
    func rulingRecords(page: Int) async throws -> (records: [RulingRecord], total: Int) {
        let p = min(100, max(1, page))
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/admin/ruling/page-\(p)",
            extra: ["Referer": "\(NSConfig.base)/ruling#/p-\(p)"]
        )
        try checkSuccess(obj)
        let root = obj as? [String: Any] ?? [:]
        let rows = (root["data"] as? [[String: Any]])
            ?? ((root["data"] as? [String: Any])?["list"] as? [[String: Any]])
            ?? []
        let total = jsonInt(root, ["total", "count"])
            ?? jsonInt(root["data"] as? [String: Any] ?? [:], ["total", "count"])
            ?? rows.count

        let records: [RulingRecord] = rows.enumerated().map { idx, row in
            // request 为 JSON 字符串，需二次解析为字典
            let reqDict: [String: Any] = {
                if let dict = row["request"] as? [String: Any] { return dict }
                if let rawStr = row["request"] as? String,
                   let data = rawStr.data(using: .utf8),
                   let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    return parsed
                }
                return [:]
            }()

            let recID = jsonInt(row, ["id", "ruling_id"]).map(String.init)
                ?? jsonStr(row, ["id", "ruling_id"])
                ?? "\(p)-\(idx)"

            let targetUID = jsonInt(row, ["target_member_id", "member_id", "target_id", "user_id", "uid"])
                ?? jsonInt(reqDict["target"] as? [String: Any] ?? [:], ["uid", "member_id"])

            let targetName = jsonStr(row, ["target_member_name", "member_name", "target_name", "username"])
                ?? (targetUID.map { "用户 #\($0)" } ?? "未知用户")

            let adminName = jsonStr(row, ["admin_member_name", "admin_name", "operator_name", "mod_name"])
                ?? "管理员"

            let rawPostID = jsonInt(row, ["post_id", "postId", "discussion_id"])
            let postID = rawPostID.flatMap { $0 > 0 ? $0 : nil }

            let rawFloor = jsonInt(row, ["floor_index", "floorIndex", "floor"])
            let floor = rawFloor.flatMap { $0 > 0 ? $0 : nil }

            let targetType: RulingTargetType = {
                guard postID != nil else { return .user }
                return (floor ?? 0) > 0 ? .comment : .post
            }()

            let coinDict = reqDict["coin"] as? [String: Any] ?? [:]
            let stardustDict = reqDict["stardust"] as? [String: Any] ?? [:]
            let reason = (jsonStr(coinDict, ["reason"])
                ?? jsonStr(stardustDict, ["reason"])
                ?? jsonStr(row, ["reason", "remark", "note", "message"])
                ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

            let actions = Self.parseRulingActions(req: reqDict, fallbackRow: row)

            let rawTime = jsonStr(row, ["created_at", "createdAt", "time", "updated_at"]) ?? ""
            let timeText = rawTime.isEmpty ? "" : englishRelative(rawTime)

            return RulingRecord(
                id: recID,
                targetUID: targetUID,
                targetName: targetName,
                targetType: targetType,
                adminName: adminName,
                actions: actions,
                reason: reason,
                postID: postID,
                floor: floor,
                timeText: timeText,
                rawTime: rawTime
            )
        }
        return (records, total)
    }

    private static func rulingBool(_ dict: [String: Any], _ key: String) -> Bool? {
        if let b = dict[key] as? Bool { return b }
        if let n = dict[key] as? Int { return n != 0 }
        if let s = dict[key] as? String {
            let low = s.lowercased()
            if low == "true" || low == "1" { return true }
            if low == "false" || low == "0" { return false }
        }
        return nil
    }

    private static func rulingBoardTitle(for slug: String) -> String {
        let extraMap: [String: String] = [
            "meaningless": "无意义",
            "promotion": "推广",
            "outdated": "过期",
            "daily": "日常",
            "tech": "技术",
            "info": "情报",
            "review": "测评",
            "trade": "交易",
            "carpool": "拼车",
            "life": "生活",
            "dev": "Dev",
            "photo-share": "贴图",
            "expose": "曝光",
            "inside": "内版",
            "sandbox": "沙盒",
            "announcement": "公告",
            "help": "求助"
        ]
        if let mapped = extraMap[slug.lowercased()] { return mapped }
        if let cat = Category.fromSlug(slug) { return cat.rawValue }
        return slug
    }

    /// 将嵌套 request 拆解为带语义分类的动作条目（供列表卡片直接渲染）
    private static func parseRulingActions(req: [String: Any], fallbackRow: [String: Any]) -> [RulingActionItem] {
        var items: [RulingActionItem] = []

        if let coin = req["coin"] as? [String: Any],
           let diff = jsonInt(coin, ["coin_diff", "diff", "amount"]) {
            let signed = diff >= 0 ? "+\(diff)" : "\(diff)"
            let tone: RulingActionTone = diff < 0 ? .danger : (diff > 0 ? .positive : .warning)
            items.append(RulingActionItem(text: "鸡腿 \(signed)", tone: tone))
        }

        if let stardust = req["stardust"] as? [String: Any],
           let diff = jsonInt(stardust, ["stardust_diff", "diff", "amount"]) {
            let signed = diff >= 0 ? "+\(diff)" : "\(diff)"
            let tone: RulingActionTone = diff < 0 ? .danger : (diff > 0 ? .positive : .warning)
            items.append(RulingActionItem(text: "星辰 \(signed)", tone: tone))
        }

        if let summary = req["postSummary"] as? [String: Any] {
            if let title = jsonStr(summary, ["title"]), !title.isEmpty {
                items.append(RulingActionItem(text: "标题改为「\(title)」", tone: .info))
            }
            if let slug = jsonStr(summary, ["category"]), !slug.isEmpty {
                items.append(RulingActionItem(text: "移至 \(rulingBoardTitle(for: slug)) 版块", tone: .info))
            }
            if let rank = jsonInt(summary, ["rank"]) {
                items.append(RulingActionItem(text: "阅读权限改为 \(rank)", tone: .warning))
            }
            if let locked = rulingBool(summary, "locked") {
                items.append(RulingActionItem(text: locked ? "锁定修改" : "取消锁定修改", tone: locked ? .warning : .positive))
            }
            if let award = rulingBool(summary, "award") {
                items.append(RulingActionItem(text: award ? "设为推荐阅读" : "取消推荐阅读", tone: award ? .positive : .info))
            }
        }

        if let hide = req["hideComment"] as? [String: Any] {
            let hidden = rulingBool(hide, "status") ?? true
            let targetDict = req["target"] as? [String: Any] ?? [:]
            let wholeUser = jsonInt(targetDict, ["uid"]) != nil
            if hidden {
                items.append(RulingActionItem(text: wholeUser ? "隐藏全部内容" : "内容被隐藏", tone: .danger))
            } else {
                items.append(RulingActionItem(text: wholeUser ? "取消隐藏全部内容" : "取消隐藏内容", tone: .positive))
            }
        }

        if let pin = req["pinComment"] as? [String: Any] {
            let pinned = rulingBool(pin, "status") ?? true
            items.append(RulingActionItem(text: pinned ? "置顶评论" : "取消置顶评论", tone: .info))
        }

        if let suspend = req["suspend"] as? [String: Any] {
            let active = rulingBool(suspend, "status") ?? true
            if active, let days = jsonInt(suspend, ["value", "days"]), days > 0 {
                items.append(RulingActionItem(text: "禁言 \(days) 天", tone: .danger))
            } else if !active {
                items.append(RulingActionItem(text: "解除禁言", tone: .positive))
            }
        }

        if items.isEmpty, let rawAction = jsonStr(fallbackRow, ["action", "type", "op"]), !rawAction.isEmpty {
            items.append(RulingActionItem(text: rawAction, tone: .info))
        }
        return items.isEmpty ? [RulingActionItem(text: "管理处理", tone: .info)] : items
    }

}

/// 官方 /api/progress/today 返回的今日进度（已用数 + 当日上限）。
struct DailyProgressData: Equatable {
    var postBonusCount: Int
    var maxPostBonusCount: Int
    var commentBonusCount: Int
    var maxCommentBonusCount: Int
    var freeLikeUsed: Int
    var maxFreeLike: Int
}

struct ActionRepository {
    private func post(_ path: String, _ body: [String: Any], referer: String? = nil,
                      csrf: Bool = false) async throws -> Any {
        var extra: [String: String] = [:]
        if csrf { extra["csrf-token"] = DynamicSign.csrfToken() }
        if let referer { extra["Referer"] = referer }
        let obj = try await HTTPClient.shared.requestJSON(path, method: "POST", body: body, extra: extra)
        try checkSuccess(obj)
        return obj
    }

    func reply(postID: Int, content: String) async throws {
        // 参考项目靠驱动帖子页编辑器提交，未公开请求体；这里按同族接口
        // （new-discussion/edit-comment）的字段形态推定，未经真机验证。
        _ = try await post("/api/content/new-comment",
                           ["content": content, "mode": "new-comment", "postId": postID],
                           referer: "\(NSConfig.base)/post-\(postID)-1", csrf: true)
    }
    func editComment(commentID: String, content: String) async throws {
        guard let cid = Int(commentID), cid > 0 else {
            throw NSErr.msg("这条评论没有服务端 ID，无法编辑")
        }
        _ = try await post("/api/content/edit-comment",
                           ["content": content, "mode": "edit-comment", "commentId": cid],
                           csrf: true)
    }
    /// rank = 阅读限制：0 公开 / 1–6 等级 / 255 私有（与网页 select#rank 一致，
    /// 对照 NS Connect DiscussionReadRank）。内版 category=inside 收 5 鸡腿。
    func newPost(title: String, content: String, category: Category, rank: Int = 0) async throws -> Int? {
        let obj = try await post("/api/content/new-discussion",
                                 ["content": content, "mode": "new-discussion", "title": title,
                                  "category": category.slug ?? "daily", "rank": rank],
                                 referer: "\(NSConfig.base)/new-discussion", csrf: true)
        // 成功响应带 redirect（如 /post-123456-1），不是 postId 字段
        if let d = obj as? [String: Any], let redirect = jsonStr(d, ["redirect"]) {
            return HTMLParse.postID(from: redirect)
        }
        return nil
    }

    /// 编辑自己的主题帖：POST /api/content/edit-discussion
    /// {mode,content,title,postId,rank}（对照 NS Connect EditableDiscussion；
    /// 网页编辑不提交 category，这里带上用户选的分类，服务端不认则忽略）。
    /// 已有主题改私有（rank 255）收费 10 鸡腿，调用方先确认。
    func editDiscussion(postID: Int, title: String, content: String,
                        category: Category, rank: Int) async throws {
        _ = try await post("/api/content/edit-discussion",
                           ["content": content, "mode": "edit-discussion", "title": title,
                            "postId": postID, "rank": rank,
                            "category": category.slug ?? "daily"],
                           referer: "\(NSConfig.base)/post-\(postID)-1", csrf: true)
    }

    /// 保存 Bio/签名/Readme：POST /api/account/introduction {bio,signature,readme}
    /// （对照 NS Connect NodeSeekProfileEditClient，与网页 /setting#introduction 一致）。
    func updateIntroduction(bio: String, signature: String, readme: String) async throws {
        _ = try await post("/api/account/introduction",
                           ["bio": bio, "signature": signature, "readme": readme],
                           referer: "\(NSConfig.base)/setting")
    }

    /// 上传头像：POST /api/avatar/upload，multipart 字段顺序 token/name/img，
    /// 头 x-csrf-challenge: simple-token（对照 NS Connect ProfileAvatarUploader，
    /// token 是网页组件的固定值）。调用方先把图裁成方形 PNG。
    func uploadAvatar(pngData: Data) async throws {
        let boundary = "NodeSeekBoundary-\(UUID().uuidString)"
        guard let uploadURL = URL(string: NSConfig.base + "/api/avatar/upload") else {
            throw NSErr.msg("非法地址")
        }
        var req = URLRequest(url: uploadURL)
        req.httpMethod = "POST"; req.timeoutInterval = 60
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue("simple-token", forHTTPHeaderField: "x-csrf-challenge")
        req.setValue(NSConfig.base, forHTTPHeaderField: "Origin")
        req.setValue(NSConfig.base + "/setting", forHTTPHeaderField: "Referer")
        req.setValue(NSConfig.userAgent, forHTTPHeaderField: "User-Agent")
        let cookie = await MainActor.run { SessionStore.shared.cookieHeader }
        if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        var body = Data()
        for (name, value) in [("token", "123456798"), ("name", "avatar")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"img\"; filename=\"img.png\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        body.append(pngData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        req.httpBody = body
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if status == 429 { throw NSErr.msg("上传时间最短间隔为一分钟") }
        let text = String(decoding: data, as: UTF8.self)
        if HTTPClient.isCloudflare(text, status: status) { throw NSErr.cloudflare }
        guard let obj = try? JSONSerialization.jsonObject(with: data) else {
            throw NSErr.http(status, text)
        }
        try checkSuccess(obj)
    }

    /// 鸡腿流水：GET /api/account/credit/page-N（每页 20，最多 100 页），
    /// data 行 = [变动, 余额, 理由, 时间]（对照 NS Connect UserCreditRecord）。
    func creditRecords(page: Int) async throws -> (records: [CreditRecord], total: Int) {
        let p = min(100, max(1, page))
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/account/credit/page-\(p)", extra: ["Referer": NSConfig.base + "/credit"])
        try checkSuccess(obj)
        let d = obj as? [String: Any] ?? [:]
        let rows = d["data"] as? [[Any]] ?? []
        let records: [CreditRecord] = rows.enumerated().compactMap { i, row in
            guard row.count >= 4 else { return nil }
            func int(_ v: Any) -> Int { (v as? Int) ?? (v as? Double).map(Int.init) ?? Int("\(v)") ?? 0 }
            let rawTime = "\(row[3])"
            return CreditRecord(id: "\(p)-\(i)-\(rawTime)", diff: int(row[0]),
                                balance: int(row[1]), reason: "\(row[2])",
                                timeText: englishRelative(rawTime),
                                rawTime: rawTime)
        }
        return (records, jsonInt(d, ["total"]) ?? records.count)
    }

    /// 官方今日进度接口：GET /api/progress/today（对照开源
    /// 客户端 chentyke/iNod 核实），直接返回发帖/评论/免费
    /// 投喂的真实已用数与当日上限，不再翻鸡腿流水猜文案
    /// （1.1.37）。等级/余额仍走 getInfo。
    func todayProgress() async throws -> DailyProgressData {
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/progress/today",
            extra: ["Referer": NSConfig.base + "/credit"])
        try checkSuccess(obj)
        let root = obj as? [String: Any] ?? [:]
        // 兼容字段在顶层或包裹在 data 字典内两种形态
        let d = (root["data"] as? [String: Any]) ?? root
        guard let postUsed = jsonInt(d, ["postBonusCount", "post_bonus_count"]),
              let commentUsed = jsonInt(d, ["commentBonusCount", "comment_bonus_count"]),
              let freeUsed = jsonInt(d, ["freeLikeUsed", "free_like_used"]) else {
            throw NSErr.msg("今日进度返回字段缺失")
        }
        let postMax = max(1, jsonInt(d, ["maxPostBonusCount", "max_post_bonus_count"]) ?? 4)
        let commentMax = max(1, jsonInt(d, ["maxCommentBonusCount", "max_comment_bonus_count"]) ?? 20)
        let freeMax = max(1, jsonInt(d, ["maxFreeLike", "max_free_like"]) ?? 3)
        return DailyProgressData(
            postBonusCount: max(0, postUsed),
            maxPostBonusCount: postMax,
            commentBonusCount: max(0, commentUsed),
            maxCommentBonusCount: commentMax,
            freeLikeUsed: max(0, freeUsed),
            maxFreeLike: freeMax)
    }


    /// 创建投票：POST /api/vote/info（需 x-dynamic-sign 签名：
    /// SHA-1(method + "\n\n" + 完整URL + "\n\n" + UA + "\n\n" +
    /// 原始JSONBody)，源自官网 vote JS），返回投票 ID。
    /// 插入帖子正文格式：nsapp://vote?id=\(voteID)。
    /// 同一份 sortedKeys JSON 同时用于签名与发送，保证字节
    /// 完全一致，否则服务端校验签名失败返回 403。
    func createVote(title: String, items: [String],
                    multiple: Bool, isPublic: Bool) async throws -> Int {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedItems = items
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmedTitle.isEmpty else { throw NSErr.msg("请输入投票标题") }
        guard cleanedItems.count >= 2 else { throw NSErr.msg("至少需要填写 2 个选项") }

        let path = "/api/vote/info"
        let payload: [String: Any] = [
            "title": trimmedTitle,
            "multiple": multiple,
            "isPublic": isPublic,
            "items": cleanedItems
        ]
        let bodyData = try JSONSerialization.data(
            withJSONObject: payload, options: [.sortedKeys])
        let bodyStr = String(decoding: bodyData, as: UTF8.self)
        let sign = DynamicSign.sign(method: "POST",
                                    url: NSConfig.base + path, body: bodyStr)
        let extra: [String: String] = [
            "Content-Type": "application/json",
            "Accept": "application/json",
            "Referer": "\(NSConfig.base)/new-discussion",
            "Origin": NSConfig.base,
            "X-Requested-With": "XMLHttpRequest",
            "x-dynamic-sign": sign
        ]
        let (data, status) = try await HTTPClient.shared.request(
            path, method: "POST", body: bodyData, extra: extra)
        let text = String(decoding: data, as: UTF8.self)
        if HTTPClient.isCloudflare(text, status: status) {
            throw NSErr.cloudflare
        }
        if status == 401 { throw NSErr.notLoggedIn }
        guard let obj = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any] else {
            throw NSErr.http(status, text)
        }
        try checkSuccess(obj)
        if status >= 400 {
            throw NSErr.http(status, jsonStr(obj, ["message", "msg", "error"]) ?? text)
        }
        if let vote = obj["vote"] as? [String: Any],
           let id = jsonInt(vote, ["id"]) {
            return id
        }
        if let id = jsonInt(obj, ["id", "voteId", "vote_id"]) {
            return id
        }
        throw NSErr.msg("投票已提交但未返回投票编号")
    }

    private static func jsonBool(_ d: [String: Any], _ key: String) -> Bool {
        if let b = d[key] as? Bool { return b }
        if let n = d[key] as? Int { return n != 0 }
        if let s = d[key] as? String {
            return s.lowercased() == "true" || s == "1"
        }
        return false
    }

    /// 获取投票详情：GET /api/vote/info/{id}（需 x-dynamic-sign，
    /// GET 时签名 body 为空串，未登录也可读；未投票前 items
    /// 不下发 count，保留 nil 不伪造 0）。
    func voteInfo(id: Int) async throws -> VoteInfo {
        let path = "/api/vote/info/\(id)"
        let sign = DynamicSign.sign(method: "GET", url: NSConfig.base + path, body: "")
        let extra: [String: String] = [
            "Accept": "application/json",
            "Referer": "\(NSConfig.base)/",
            "X-Requested-With": "XMLHttpRequest",
            "x-dynamic-sign": sign
        ]
        let (data, status) = try await HTTPClient.shared.request(
            path, method: "GET", body: nil, extra: extra)
        let text = String(decoding: data, as: UTF8.self)
        if HTTPClient.isCloudflare(text, status: status) {
            throw NSErr.cloudflare
        }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSErr.http(status, text)
        }
        try checkSuccess(obj)
        if status >= 400 {
            throw NSErr.http(status, jsonStr(obj, ["message", "msg", "error"]) ?? text)
        }
        guard let vote = obj["vote"] as? [String: Any] else {
            throw NSErr.msg("投票数据格式异常")
        }
        let rawItems = vote["items"] as? [[String: Any]] ?? []
        let options: [VoteOption] = rawItems.compactMap { item in
            guard let itemID = jsonInt(item, ["vote_item_id", "voteItemId", "id"]) else { return nil }
            let optText = jsonStrAllowEmpty(item, ["text", "title", "name"]) ?? ""
            let voted = Self.jsonBool(item, "voted")
            // 未投票前服务端不返回 count 字段，保留为 nil 不伪造 0
            let count = jsonInt(item, ["count"])
            let voters: [Int] = (item["voters"] as? [Any] ?? []).compactMap { v in
                if let i = v as? Int { return i }
                if let s = v as? String { return Int(s) }
                return nil
            }
            return VoteOption(id: itemID, text: optText, voted: voted, count: count, voters: voters)
        }
        return VoteInfo(
            id: jsonInt(vote, ["id"]) ?? id,
            title: jsonStr(vote, ["title"]) ?? "投票 #\(id)",
            ownerUID: jsonInt(vote, ["uid", "owner_uid"]) ?? 0,
            isPublic: Self.jsonBool(vote, "isPublic"),
            locked: Self.jsonBool(vote, "locked"),
            multiple: Self.jsonBool(vote, "multiple"),
            items: options
        )
    }

    /// 提交投票：POST /api/vote/voteforitem，body {"ids":[...]}
    /// （单选也传单元素数组），需 x-dynamic-sign，签名与发送
    /// 用同一份 sortedKeys JSON 字节。失败抛真实错误不假成功。
    func submitVote(itemIDs: [Int]) async throws {
        guard !itemIDs.isEmpty else { throw NSErr.msg("请先选择投票选项") }
        let path = "/api/vote/voteforitem"
        let payload: [String: Any] = ["ids": itemIDs]
        let bodyData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let bodyStr = String(decoding: bodyData, as: UTF8.self)
        let sign = DynamicSign.sign(method: "POST", url: NSConfig.base + path, body: bodyStr)
        let extra: [String: String] = [
            "Content-Type": "application/json",
            "Accept": "application/json",
            "Referer": "\(NSConfig.base)/",
            "Origin": NSConfig.base,
            "X-Requested-With": "XMLHttpRequest",
            "x-dynamic-sign": sign
        ]
        let (data, status) = try await HTTPClient.shared.request(
            path, method: "POST", body: bodyData, extra: extra)
        let text = String(decoding: data, as: UTF8.self)
        if HTTPClient.isCloudflare(text, status: status) {
            throw NSErr.cloudflare
        }
        if status == 401 { throw NSErr.notLoggedIn }
        // 优先解析 JSON 里的真实错误文案（403/422/500 均带 message）
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            try checkSuccess(obj)
            if status >= 400 {
                throw NSErr.http(status, jsonStr(obj, ["message", "msg", "error"]) ?? text)
            }
            return
        }
        if status >= 400 { throw NSErr.http(status, text) }
    }

    /// 星辰记录：GET /api/stardust/list?member_id=&count=20&before_id=cursor
    /// （对照 NS Connect loadStardust，cursor 分页不能用页码代替）。
    func stardustRecords(uid: Int, beforeID: Int? = nil)
        async throws -> (records: [StardustRecord], cursor: Int?, hasMore: Bool) {
        var path = "/api/stardust/list?member_id=\(uid)&count=20"
        if let beforeID { path += "&before_id=\(beforeID)" }
        let obj = try await HTTPClient.shared.requestJSON(
            path, extra: ["Referer": "\(NSConfig.base)/space/\(uid)"])
        try checkSuccess(obj)
        let d = obj as? [String: Any] ?? [:]
        let items = d["records"] as? [[String: Any]] ?? []
        let records: [StardustRecord] = items.compactMap { r in
            guard let id = jsonInt(r, ["id"]) else { return nil }
            let sender = jsonInt(r, ["member_id", "sender_id"])
            let peer = jsonInt(r, ["peer_id", "receiver_id"])
            // diff 已自带正负号（member_id 为账本本人），不再取反
            let diff = jsonInt(r, ["diff", "amount", "count", "stardust"]) ?? 0
            let type = jsonStr(r, ["type"]) ?? ""
            let reason = jsonStr(r, ["reason", "description", "remark"])
                ?? (type == "transfer" ? "转账" : type == "upvote" ? "点赞" : type)
            return StardustRecord(id: id, diff: diff, reason: reason,
                                  peerUID: sender == uid ? peer : sender,
                                  timeText: englishRelative(jsonStr(r, ["created_at", "time"]) ?? ""))
        }
        let cursor = jsonInt(d, ["cursor"]) ?? records.last?.id
        let hasMore = (d["exist_more"] as? Bool) ?? (d["hasMore"] as? Bool)
            ?? (d["has_more"] as? Bool) ?? (records.count >= 20)
        return (records, cursor, hasMore)
    }

    // 主楼 commentId 缓存：点赞/鸡腿/反对传的是主楼评论 ID，不是 postId
    private static var mainCommentIDCache: [Int: Int] = [:]
    private static let cacheLock = NSLock()
    private func mainCommentID(postID: Int) async throws -> Int {
        Self.cacheLock.lock()
        let cached = Self.mainCommentIDCache[postID]
        Self.cacheLock.unlock()
        if let cached { return cached }
        let detail = try await PostRepository().detail(id: postID, page: 1)
        guard let cid = detail.mainCommentID else {
            throw NSErr.msg("未找到帖子正文的评论 ID，无法操作")
        }
        Self.cacheLock.lock(); Self.mainCommentIDCache[postID] = cid; Self.cacheLock.unlock()
        return cid
    }

    /// 点赞/鸡腿/点踩 + 收藏：
    /// - 点赞 POST /api/statistics/upvote
    /// - 鸡腿 POST /api/statistics/like
    /// - 点踩 POST /api/statistics/dislike
    ///   三者均为单向接口，只支持 {commentId, action:"add"}，
    ///   发 "remove" 会被服务端拒绝，故仓库层固定 add（P0-2）；
    ///   主楼传主楼 commentId，不是 postId。
    /// - 收藏 POST /api/statistics/collection
    ///   {postId, action:"add"/"remove"}，可切换。
    /// 返回服务端最新数量：三动作响应 current，收藏响应
    /// postCollectionCount；响应没带数量时返回 nil，调用方
    /// 按 +1/-1 更新。success=false 由 post() 抛真实错误。
    @discardableResult
    func reactComment(commentID: Int, kind: ReactionKind,
                      postID: Int? = nil, remove: Bool = false) async throws -> Int? {
        // remove 参数仅为兼容现有调用方保留：三动作单向不可取消，
        // 固定发 "add"，绝不发 "remove"（收藏走 react 的 favorite 分支）。
        _ = remove
        let obj = try await post(
            kind.apiPath,
            ["commentId": commentID, "action": "add"],
            referer: postID.map { "\(NSConfig.base)/post-\($0)-1" })
        return (obj as? [String: Any]).flatMap { jsonInt($0, ["current"]) }
    }
    @discardableResult
    func reactPost(postID: Int, mainCommentID: Int?, kind: ReactionKind,
                   remove: Bool = false) async throws -> Int? {
        let cid: Int
        if let mainCommentID {
            cid = mainCommentID
        } else {
            cid = try await self.mainCommentID(postID: postID)
        }
        return try await reactComment(commentID: cid, kind: kind,
                                      postID: postID, remove: remove)
    }
    @discardableResult
    func react(postID: Int, kind: String, remove: Bool = false) async throws -> Int? {
        if kind == "favorite" {
            let obj = try await post("/api/statistics/collection",
                               ["postId": postID, "action": remove ? "remove" : "add"],
                               referer: "\(NSConfig.base)/post-\(postID)-1")
            return (obj as? [String: Any]).flatMap {
                jsonInt($0, ["postCollectionCount", "current"])
            }
        }
        guard let rk = ReactionKind(rawValue: kind) else {
            throw NSErr.msg("未知操作 \(kind)")
        }
        _ = remove // 点赞/鸡腿/点踩单向，只发 add（收藏分支才用 remove）
        return try await reactPost(postID: postID, mainCommentID: nil, kind: rk)
    }
    @discardableResult
    func unfavorite(postID: Int) async throws -> Int? {
        return try await react(postID: postID, kind: "favorite", remove: true)
    }

    /// 显式设置关注状态（调用方已知目标状态时用这个，不查状态不猜）。
    func setFollowing(uid: Int, follow: Bool) async throws {
        _ = try await post(follow ? "/api/fans/add" : "/api/fans/del",
                           ["followed_member_id": uid], referer: NSConfig.base + "/")
    }

    func follow(uid: Int) async throws {
        // 切换关注：先查当前状态再决定 add/del。查状态失败或
        // followed 字段缺失时直接抛错，绝不默认未关注反发 add
        // （已关注时误发 add / 想取关却变关注）。
        let obj = try await HTTPClient.shared.requestJSON("/api/account/getInfo/\(uid)")
        guard let d = obj as? [String: Any],
              let detail = d["detail"] as? [String: Any],
              let following = detail["followed"] as? Bool else {
            throw NSErr.msg("无法确认当前关注状态，请稍后再试")
        }
        try await setFollowing(uid: uid, follow: !following)
    }

    /// 今日签到状态：GET /api/attendance/board?page=1，record 为空=未签，
    /// record 对象=已签（gain 为今日鸡腿）。对照 NS Connect
    /// NodeSeekAttendanceParser.parseBoard。
    func checkInStatus() async throws -> (checked: Bool, gain: Int?) {
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/attendance/board?page=1",
            extra: ["Referer": "\(NSConfig.base)/board", "Accept": "application/json"])
        guard let d = obj as? [String: Any], d.keys.contains("record") else {
            throw NSErr.parse
        }
        if let record = d["record"] as? [String: Any] {
            return (true, jsonInt(record, ["gain"]))
        }
        return (false, nil)
    }

    func checkIn(random: Bool = false) async throws -> String {
        // POST /api/attendance?random=false 固定 5 鸡腿；
        // random=true 为随机签到。无请求体。响应 gain 为今日增量，
        // current 是账户总余额，不能当增量读。
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/attendance?random=\(random ? "true" : "false")", method: "POST",
            extra: ["Referer": "\(NSConfig.base)/board", "Accept": "application/json"])
        try checkSuccess(obj)
        if let d = obj as? [String: Any] {
            if let gain = jsonInt(d, ["gain", "amount"]) { return "签到成功，鸡腿 +\(gain)" }
            if let m = jsonStr(d, ["message", "msg"]) { return m }
        }
        return "签到成功"
    }

    func uploadImage(data: Data, filename: String,
                     onProgress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> String {
        // NodeSeek 自己的图床 NodeImage（参考 NS Connect 开源实现与官方上传脚本）：
        // POST https://api.nodeimage.com/api/upload，multipart 字段名 image，
        // 鉴权头 X-API-Key，成功返回 links.direct。Key 不能用论坛 Cookie 代替：
        // 需在 nodeimage.com 用 NodeSeek 账号授权后取得（App 内授权页自动读取，
        // 也可手动填），存 Keychain。没有 Key 时如实报错并引导授权。
        guard let apiKey = NodeImageKey.load(), !apiKey.isEmpty else {
            throw NSErr.msg("图片上传需要先授权 NodeImage 图床（设置 → NodeImage 授权）")
        }
        let (ext, mime) = Self.imageType(data)
        let name = "image.\(ext)"
        guard let url = URL(string: "https://api.nodeimage.com/api/upload") else {
            throw NSErr.msg("非法地址")
        }
        var req = URLRequest(url: url); req.httpMethod = "POST"
        req.timeoutInterval = 60
        let boundary = "----NS\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(apiKey, forHTTPHeaderField: "X-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(NSConfig.userAgent, forHTTPHeaderField: "User-Agent")
        var body = Data()
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"\(name)\"\r\nContent-Type: \(mime)\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        let (respData, resp) = try await UploadSession.shared.upload(req, body: body, onProgress: onProgress)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(decoding: respData, as: UTF8.self)
        if let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] {
            if let links = obj["links"] as? [String: Any],
               let u = jsonStr(links, ["direct", "url"]) { return u }
            if let inner = obj["data"] as? [String: Any] {
                if let links = inner["links"] as? [String: Any],
                   let u = jsonStr(links, ["direct", "url"]) { return u }
                if let u = jsonStr(inner, ["url", "direct"]) { return u }
            }
            if let u = jsonStr(obj, ["url", "direct", "direct_url", "image_url", "src", "link"]) { return u }
            if let m = jsonStr(obj, ["message", "error", "msg"]) { throw NSErr.msg("NodeImage：\(m)") }
        }
        throw NSErr.http(status, text)
    }

    private static func imageType(_ data: Data) -> (String, String) {
        let b = [UInt8](data.prefix(12))
        if b.count >= 4, b[0] == 0x89, b[1] == 0x50 { return ("png", "image/png") }
        if b.count >= 3, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46 { return ("gif", "image/gif") }
        if b.count >= 12, b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return ("webp", "image/webp") }
        return ("jpg", "image/jpeg")
    }
}


/// 多选图片上传结果：已成功 URL（按选择顺序）+ 失败计数。
struct MultiImageUploadResult {
    var urls: [String]
    var failedCount: Int
    var lastError: String?
}

/// 公共多选传图助手（1.2）：发帖/完整回复编辑器、帖子底部
/// 快捷回复、私信对话三处统一。按用户勾选顺序逐张上传，
/// 实时回调当前张数与总进度（0...1）；单张失败不中断其余
/// 图片，已成功的不丢。逐张串行避免高并发触发 NodeImage 限流。
enum MultiImageUploader {
    static func upload(
        items: [PhotosPickerItem],
        onProgress: @escaping @Sendable (Int, Int, Double) -> Void
    ) async -> MultiImageUploadResult {
        let total = items.count
        guard total > 0 else {
            return MultiImageUploadResult(urls: [], failedCount: 0, lastError: nil)
        }
        var urls: [String] = []
        var failed = 0
        var lastError: String? = nil
        for (index, item) in items.enumerated() {
            let current = index + 1
            onProgress(current, total, Double(index) / Double(total))
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    failed += 1
                    lastError = "读取图片失败"
                    continue
                }
                let url = try await ActionRepository().uploadImage(
                    data: data,
                    filename: "image_\(current).jpg"
                ) { singleProgress in
                    let overall = (Double(index) + singleProgress) / Double(total)
                    onProgress(current, total, overall)
                }
                urls.append(url)
            } catch {
                failed += 1
                lastError = error.localizedDescription
            }
        }
        onProgress(total, total, 1.0)
        return MultiImageUploadResult(urls: urls, failedCount: failed, lastError: lastError)
    }
}

/// NodeImage API Key，存 Keychain（旧版 UserDefaults 里的自动迁移过来）。
enum NodeImageKey {
    /// 按账号隔离（P1-7）：Key 存在 nodeimage.apiKey.{accountID}，
    /// 切号不会串用上个号的图床 Key。旧版全局 Key 首次读取时
    /// 迁移到当前账号名下并删除全局键。
    private static var keychainKey: String {
        let account = UserDefaults.standard.string(forKey: "ns.currentAccount") ?? "main"
        return "nodeimage.apiKey.\(account)"
    }
    private static let legacyKey = "nodeimage.apiKey"
    static func load() -> String? {
        if let d = Keychain.load(key: keychainKey),
           let s = String(data: d, encoding: .utf8), !s.isEmpty { return s }
        if let d = Keychain.load(key: legacyKey),
           let s = String(data: d, encoding: .utf8), !s.isEmpty {
            save(s); Keychain.delete(key: legacyKey)
            return s
        }
        if let old = UserDefaults.standard.string(forKey: legacyKey), !old.isEmpty {
            save(old); UserDefaults.standard.removeObject(forKey: legacyKey)
            return old
        }
        return nil
    }
    /// NS Connect NodeImageAPIKeyNormalizer 等价实现：剥掉
    /// X-API-Key 头行、Bearer 前缀和首尾引号，只留 Key 本身。
    static func normalized(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let line = trimmed.components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { $0.lowercased().hasPrefix("x-api-key") }),
           let sep = line.firstIndex(where: { $0 == ":" || $0 == "=" }) {
            return strippedQuotes(String(line[line.index(after: sep)...]))
        }
        if trimmed.lowercased().hasPrefix("bearer ") {
            return strippedQuotes(String(trimmed.dropFirst("Bearer ".count)))
        }
        return strippedQuotes(trimmed)
    }
    private static func strippedQuotes(_ value: String) -> String {
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count >= 2,
              (t.first == "\"" && t.last == "\"") || (t.first == "'" && t.last == "'")
        else { return t }
        return String(t.dropFirst().dropLast())
    }
    static func save(_ key: String) {
        let t = normalized(key)
        if t.isEmpty { clear() } else { Keychain.save(Data(t.utf8), key: keychainKey) }
    }
    static func clear() {
        Keychain.delete(key: keychainKey)
        Keychain.delete(key: legacyKey)
        UserDefaults.standard.removeObject(forKey: "nodeimage.apiKey")
    }
    static var isAuthorized: Bool { !(load() ?? "").isEmpty }
}

/// 带上传进度回调的 URLSession 封装。
final class UploadSession: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = UploadSession()
    private var progressHandler: (@Sendable (Double) -> Void)?
    private let handlerLock = NSLock()
    func upload(_ req: URLRequest, body: Data,
                onProgress: @escaping @Sendable (Double) -> Void) async throws -> (Data, URLResponse) {
        handlerLock.lock(); progressHandler = onProgress; handlerLock.unlock()
        let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await session.upload(for: req, from: body)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    didSendBodyData bytesSent: Int64, totalBytesSent: Int64,
                    totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        handlerLock.lock(); let handler = progressHandler; handlerLock.unlock()
        handler?(Double(totalBytesSent) / Double(totalBytesExpectedToSend))
    }
}

extension Notification.Name {
    /// 通知或私信标记已读后广播，驱动 MessagesView 与底栏徽标立即刷新。
    static let nsUnreadDidChange = Notification.Name("nsUnreadDidChange")
}

struct MessageRepository {
    func unreadCount() async -> Int {
        await unreadCountIfAvailable() ?? 0
    }

    /// 未读总数；请求失败返回 nil，轮询/静默刷新据此保留旧值，
    /// 不把网络抖动误报成「已读清零」。
    func unreadCountIfAvailable() async -> Int? {
        // {success, unreadCount:{message, atMe, reply, all}}
        guard let obj = try? await HTTPClient.shared.requestJSON(
            "/api/notification/unread-count",
            extra: ["Referer": "\(NSConfig.base)/notification"]),
              let d = obj as? [String: Any],
              let counts = d["unreadCount"] as? [String: Any] else { return nil }
        if let all = jsonInt(counts, ["all"]) { return all }
        return (jsonInt(counts, ["message"]) ?? 0) + (jsonInt(counts, ["atMe"]) ?? 0)
            + (jsonInt(counts, ["reply"]) ?? 0)
    }

    /// 拆分未读数：私信 / @我 / 回复（供消息页顶部三宫格角标展示）
    func unreadBreakdown() async -> (message: Int, atMe: Int, reply: Int) {
        await unreadBreakdownIfAvailable() ?? (0, 0, 0)
    }

    /// 拆分未读数；请求失败返回 nil，静默刷新保留旧角标。
    func unreadBreakdownIfAvailable() async -> (message: Int, atMe: Int, reply: Int)? {
        guard let obj = try? await HTTPClient.shared.requestJSON(
            "/api/notification/unread-count",
            extra: ["Referer": "\(NSConfig.base)/notification"]),
              let d = obj as? [String: Any],
              let counts = d["unreadCount"] as? [String: Any] else {
            return nil
        }
        return (
            jsonInt(counts, ["message"]) ?? 0,
            jsonInt(counts, ["atMe"]) ?? 0,
            jsonInt(counts, ["reply"]) ?? 0
        )
    }

    func notifications(type: String) async throws -> [NoticeItem] {
        // type: reply -> reply-to-me/list，mention -> at-me/list；站点无 system 通知接口
        let path: String
        switch type {
        case "mention": path = "/api/notification/at-me/list"
        case "reply": path = "/api/notification/reply-to-me/list"
        default: return []
        }
        let obj = try await HTTPClient.shared.requestJSON(
            path, extra: ["Referer": "\(NSConfig.base)/notification"])
        try checkSuccess(obj)
        let items = (obj as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return items.map { d in
            let commenter = jsonInt(d, ["commenter_id"])
            let floor = jsonInt(d, ["floor_id", "floor"]) ?? 0
            let name = jsonStr(d, ["commenter_name"]) ?? ""
            return NoticeItem(
                id: jsonInt(d, ["id"]).map(String.init) ?? UUID().uuidString,
                title: jsonStr(d, ["title"]) ?? "通知",
                body: "\(name)\(floor > 0 ? " 在 #\(floor)" : "") \(type == "mention" ? "@了你" : "回复了你")",
                timeText: englishRelative(jsonStr(d, ["created_at"]) ?? ""),
                postID: jsonInt(d, ["post_id"]),
                floor: floor > 0 ? floor : nil,
                uid: commenter,
                avatarURL: commenter.map { "/avatar/\($0).png" },
                unread: (jsonInt(d, ["viewed"]) ?? 1) == 0)
        }
    }

    /// 标记指定通知为已读（type: "mention" | "reply"；接口对照
    /// 开源客户端 tyrad/nodeseek，回复字段服务端拼写为 replys）。
    func markNoticeViewed(type: String, ids: [Int]) async throws {
        let validIDs = ids.filter { $0 > 0 }
        guard !validIDs.isEmpty else { return }
        let path: String
        let bodyKey: String
        switch type {
        case "mention":
            path = "/api/notification/at-me/markViewed"
            bodyKey = "atMe"
        case "reply":
            path = "/api/notification/reply-to-me/markViewed"
            bodyKey = "replys"
        default:
            return
        }
        let obj = try await HTTPClient.shared.requestJSON(
            path,
            method: "POST",
            body: [bodyKey: validIDs],
            extra: [
                "Referer": "\(NSConfig.base)/notification",
                "Origin": NSConfig.base,
                "csrf-token": DynamicSign.csrfToken()
            ]
        )
        try checkSuccess(obj)
    }

    /// 将当前分类（@我 / 回复我的）全部未读通知标记为已读。
    func markAllNoticesViewed(type: String) async throws {
        let path: String
        switch type {
        case "mention": path = "/api/notification/at-me/markViewed?all=true"
        case "reply": path = "/api/notification/reply-to-me/markViewed?all=true"
        default: return
        }
        let obj = try await HTTPClient.shared.requestJSON(
            path,
            method: "POST",
            body: [:],
            extra: [
                "Referer": "\(NSConfig.base)/notification",
                "Origin": NSConfig.base,
                "csrf-token": DynamicSign.csrfToken()
            ]
        )
        try checkSuccess(obj)
    }

    /// 标记指定私信为已读（进对话页时调用）。
    func markMessagesViewed(ids: [Int]) async throws {
        let validIDs = ids.filter { $0 > 0 }
        guard !validIDs.isEmpty else { return }
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/notification/message/markViewed",
            method: "POST",
            body: ["messages": validIDs],
            extra: [
                "Referer": "\(NSConfig.base)/notification",
                "Origin": NSConfig.base,
                "csrf-token": DynamicSign.csrfToken()
            ]
        )
        try checkSuccess(obj)
    }

    /// 将全部未读私信标记为已读。
    func markAllMessagesViewed() async throws {
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/notification/message/markViewed?all=true",
            method: "POST",
            body: [:],
            extra: [
                "Referer": "\(NSConfig.base)/notification",
                "Origin": NSConfig.base,
                "csrf-token": DynamicSign.csrfToken()
            ]
        )
        try checkSuccess(obj)
    }

    func threads() async throws -> [MessageThread] {
        // {success, msgArray:[{receiver_id,sender_id,content,created_at,viewed,sender_name,receiver_name}]}
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/notification/message/list",
            extra: ["Referer": "\(NSConfig.base)/notification"])
        try checkSuccess(obj)
        let items = (obj as? [String: Any])?["msgArray"] as? [[String: Any]] ?? []
        let myUID = await MainActor.run { SessionStore.shared.currentUser?.uid }
        return items.compactMap { d in
            let sender = jsonInt(d, ["sender_id"]) ?? 0
            let receiver = jsonInt(d, ["receiver_id"]) ?? 0
            let mine = myUID != nil && sender == myUID
            let peer = mine ? receiver : sender
            guard peer > 0 else { return nil }
            let viewed = (jsonInt(d, ["viewed"]) ?? 1) != 0
            return MessageThread(
                uid: peer,
                name: sanitizedDisplayName(
                    (mine ? jsonStr(d, ["receiver_name"]) : jsonStr(d, ["sender_name"])) ?? "",
                    uid: peer),
                avatarURL: "/avatar/\(peer).png",
                lastText: jsonStr(d, ["content"]) ?? "",
                timeText: englishRelative(jsonStr(d, ["created_at"]) ?? ""),
                unread: (!mine && !viewed) ? 1 : 0,
                lastMine: mine,
                lastViewed: viewed)
        }
    }

    func conversation(uid: Int) async throws -> [ChatMessage] {
        // {success, talkTo:{member_id,member_name}, msgArray:[{id,sender_id,receiver_id,content,created_at,viewed,is_markdown}]}
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/notification/message/with/\(uid)",
            extra: ["Referer": "\(NSConfig.base)/notification"])
        try checkSuccess(obj)
        let items = (obj as? [String: Any])?["msgArray"] as? [[String: Any]] ?? []
        // uid 是对方：sender_id 不是对方即自己发的，不依赖
        // currentUser（未加载/切号时判 mine 会全错位）。
        return items.map { d in
            let rawTime = jsonStr(d, ["created_at"]) ?? ""
            return ChatMessage(
                id: jsonInt(d, ["id"]).map(String.init) ?? UUID().uuidString,
                mine: jsonInt(d, ["sender_id"]).map { $0 != uid } ?? false,
                text: jsonStr(d, ["content"]) ?? "",
                timeText: englishRelative(rawTime),
                createdAt: parseNSDate(rawTime),
                viewed: (jsonInt(d, ["viewed"]) ?? 1) != 0)
        }
    }

    func send(uid: Int, content: String) async throws {
        let obj = try await HTTPClient.shared.requestJSON(
            "/api/notification/message/send", method: "POST",
            body: ["receiverUid": uid, "content": content, "markdown": true],
            extra: ["Referer": "\(NSConfig.base)/notification", "Origin": NSConfig.base])
        try checkSuccess(obj)
    }
}

struct TranslateService {
    /// Real translation via MyMemory public API; honest error when unavailable.
    func translate(_ text: String) async throws -> String {
        let chunks = stride(from: 0, to: text.count, by: 450).map {
            String(text.dropFirst($0).prefix(450))
        }
        var out: [String] = []
        for c in chunks where !c.trimmingCharacters(in: .whitespaces).isEmpty {
            var comps = URLComponents()
            comps.scheme = "https"
            comps.host = "api.mymemory.translated.net"
            comps.path = "/get"
            comps.queryItems = [URLQueryItem(name: "q", value: c),
                                URLQueryItem(name: "langpair", value: "zh-CN|en")]
            guard let url = comps.url else { throw NSErr.msg("非法地址") }
            let (data, resp) = try await URLSession.shared.data(from: url)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rd = obj["responseData"] as? [String: Any],
                  let t = rd["translatedText"] as? String, !t.isEmpty,
                  !t.uppercased().contains("INVALID") else {
                throw NSErr.msg("翻译服务不可用，请稍后再试")
            }
            out.append(t)
        }
        if out.isEmpty { throw NSErr.msg("没有可翻译的内容") }
        return out.joined(separator: "\n")
    }
}

/// seek.li 邮箱（「我的」邮箱宫格，对照 NS Connect Features/Mail）：
/// 独立服务 https://seek.li/openapi/v1，Bearer API Key（在 seek.li 控制台创建，
/// 只存本机 Keychain）。绑定时先请求邮箱列表验证，成功才保存。
enum SeekMailKey {
    private static let keychainKey = "seekmail.apiKey"
    static func load() -> String? {
        guard let d = Keychain.load(key: keychainKey),
              let s = String(data: d, encoding: .utf8), !s.isEmpty else { return nil }
        return s
    }
    static func save(_ key: String) { Keychain.save(Data(key.utf8), key: keychainKey) }
    static func clear() { Keychain.delete(key: keychainKey) }
    static var isBound: Bool { load() != nil }
}

struct SeekMailRepository {
    private func request(_ path: String, key: String) async throws -> Any {
        guard let url = URL(string: "https://seek.li/openapi/v1" + path) else {
            throw NSErr.msg("非法地址")
        }
        var req = URLRequest(url: url, timeoutInterval: 20)
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(NSConfig.userAgent, forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = try? JSONSerialization.jsonObject(with: data)
        guard (200..<300).contains(status) else {
            let m = (obj as? [String: Any]).flatMap {
                jsonStr($0, ["message", "msg", "error"])
            } ?? String(decoding: data, as: UTF8.self)
            throw NSErr.http(status, m)
        }
        guard let obj else { throw NSErr.msg("seek.li 返回非 JSON") }
        return obj
    }
    private func mailItem(_ d: [String: Any]) -> SeekMailItem? {
        guard let id = jsonInt(d, ["id"]) else { return nil }
        return SeekMailItem(
            id: Int64(id),
            mailboxID: Int64(jsonInt(d, ["mailboxId"]) ?? 0),
            fromAddress: jsonStr(d, ["fromAddress"]) ?? "",
            fromName: jsonStr(d, ["fromName"]),
            toAddress: jsonStr(d, ["toAddress"]),
            subject: jsonStr(d, ["subject"]) ?? "(无主题)",
            bodyText: jsonStr(d, ["bodyText"]) ?? "",
            verificationCode: jsonStr(d, ["verificationCode"]),
            isRead: (d["isRead"] as? Bool) ?? false,
            receivedAtText: englishRelative(jsonStr(d, ["receivedAt"]) ?? ""))
    }
    /// GET /mailboxes → {data:[{id,address,...}]}；绑定验证也用它。
    func mailboxes(key: String) async throws -> [SeekMailbox] {
        let obj = try await request("/mailboxes", key: key)
        let items = (obj as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return items.compactMap { d in
            guard let id = jsonInt(d, ["id"]), let addr = jsonStr(d, ["address"]) else { return nil }
            return SeekMailbox(id: Int64(id), address: addr)
        }
    }
    /// GET /mails?mailbox_id=&limit=50 → {data:[...], pagination}（列表 bodyText 为摘要）。
    func mails(key: String, mailboxID: Int64?) async throws -> [SeekMailItem] {
        var path = "/mails?limit=50"
        if let mailboxID { path += "&mailbox_id=\(mailboxID)" }
        let obj = try await request(path, key: key)
        let items = (obj as? [String: Any])?["data"] as? [[String: Any]] ?? []
        return items.compactMap(mailItem)
    }
    /// GET /mails/{id} → {data:{mail:{...}, tags:[...]}}（bodyText 为全文）。
    func mail(key: String, id: Int64) async throws -> SeekMailItem {
        let obj = try await request("/mails/\(id)", key: key)
        let data = (obj as? [String: Any])?["data"] as? [String: Any]
        let mail = (data?["mail"] as? [String: Any]) ?? data
        guard let mail, let item = mailItem(mail) else { throw NSErr.parse }
        return item
    }
}


/// 占位名判定：「用户{uid}」/空/邮箱形态都不是真实用户名，不能覆盖真名。
func isPlaceholderName(_ name: String) -> Bool {
    let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
    if t.isEmpty || t.contains("@") { return true }
    if t.hasPrefix("用户"), Int(t.dropFirst(2)) != nil { return true }
    if t == "NodeSeek-用户空间" || t == "NodeSeek" || t.hasSuffix("-用户空间") || t == "用户空间" { return true }
    return false
}

/// @用户名 → uid 缓存（纯文本提及解析用）。
/// 开奖名单失败分类（UI 只显示简短原因，代码层区分）。
enum LotteryError: Error {
    case notLoggedIn
    case cloudflare
    case timeout
    case structure
    case network(String)
    var message: String {
        switch self {
        case .notLoggedIn: return "登录已过期，重新登录后重试"
        case .cloudflare: return "被 Cloudflare 拦截，稍后重试"
        case .timeout: return "加载超时，点重试"
        case .structure: return "中奖名单加载失败"
        case .network: return "网络异常，点重试"
        }
    }
}

/// 开奖结果。原站 /lucky 页本身不存名单：页面 JS 调
/// GET /api/content/floor-data?postId={id}&time={毫秒} 拿
/// 参与楼层，再用 drand 公开随机数（chain 固定、round 由
/// 开奖时间算）经 cyrb128 + sfc32 给每层一个随机值排序，
/// 按起始楼层/去重规则取前 count 名。算法与接口对照
/// iNod（chentyke/iNod，MIT）LuckyDraw / SiteDataStore+
/// LuckyDraw 及其 docs/API.md（官网抽奖脚本记录）改编，
/// 与官网同一结果。1.1.12/1.1.13 隐藏 WKWebView 抓
/// .rank-row 真机失败（页面渲染/选择器链不可靠），改走
/// 这条真实数据链；网页解析只作兜底。
struct LotteryRepository {
    private static var cache: [String: [LotteryWinner]] = [:]
    private static let drandChain =
        "8990e7a9aaed2ffed73dbd7092123d6f289930540d7651336225dc172e51b2ce"

    @MainActor
    func winners(info: LotteryInfo) async throws -> [LotteryWinner] {
        if let hit = Self.cache[info.url.absoluteString] { return hit }
        var lastError: LotteryError = .structure
        do {
            let floors = try await fetchFloors(info)
            let randomness = try await fetchRandomness(info)
            let picked = Self.pick(floors: floors, randomness: randomness,
                                   count: info.count,
                                   startFloor: info.startFloor,
                                   removeDuplicates: info.removeDuplicates)
            guard !picked.isEmpty else { throw LotteryError.structure }
            let winners = picked.enumerated().map { i, f in
                LotteryWinner(rank: i + 1, uid: f.memberID, name: f.name,
                              avatarURL: nil, floor: f.floor, note: nil)
            }
            Self.cache[info.url.absoluteString] = winners
            return winners
        } catch let e as LotteryError {
            lastError = e
        } catch {
            lastError = Self.classify(error)
        }
        // 兜底：登录态隐藏 WKWebView 打开开奖页解析 .rank-row
        if let html = try? await WebFallback.shared.fetchHTML(
                url: info.url, readySelector: ".rank-row"),
           let winners = HTMLParse.lotteryWinners(html), !winners.isEmpty {
            Self.cache[info.url.absoluteString] = winners
            return winners
        }
        throw lastError
    }

    private struct Floor { var floor: Int; var memberID: Int; var name: String }

    private func fetchFloors(_ info: LotteryInfo) async throws -> [Floor] {
        let obj: Any
        do {
            obj = try await HTTPClient.shared.requestJSON(
                "/api/content/floor-data?postId=\(info.postID)&time=\(info.timeMs)")
        } catch { throw Self.classify(error) }
        guard let dict = obj as? [String: Any],
              let rows = dict["data"] as? [[String: Any]], !rows.isEmpty
        else { throw LotteryError.structure }
        let floors: [Floor] = rows.compactMap { r in
            func int(_ keys: [String]) -> Int? {
                for k in keys {
                    if let v = r[k] as? Int { return v }
                    if let v = r[k] as? NSNumber { return v.intValue }
                    if let v = r[k] as? String, let n = Int(v) { return n }
                }
                return nil
            }
            guard let floor = int(["floor_id", "floorId", "floor"]),
                  let mid = int(["member_id", "memberId", "uid"]),
                  let name = (r["member_name"] as? String)
                      ?? (r["memberName"] as? String)
                      ?? (r["name"] as? String), !name.isEmpty
            else { return nil }
            return Floor(floor: floor, memberID: mid, name: name)
        }
        guard !floors.isEmpty else { throw LotteryError.structure }
        return floors
    }

    private func fetchRandomness(_ info: LotteryInfo) async throws -> String {
        // drand round：与官网/iNod 同一公式（毫秒整除 30 秒轮次）
        let round = Int(floor((Double(info.timeMs) - 1_595_431_050_000) / 30_000))
        guard round > 0,
              let url = URL(string: "https://api.drand.sh/\(Self.drandChain)/public/\(round)")
        else { throw LotteryError.structure }
        // 公开接口不带 NodeSeek Cookie/UA，走裸 URLSession
        let data: Data
        do {
            var req = URLRequest(url: url, timeoutInterval: 15)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (d, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else {
                throw LotteryError.network("drand")
            }
            data = d
        } catch let e as LotteryError { throw e }
        catch { throw Self.classify(error) }
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let dict = obj as? [String: Any],
              (dict["round"] as? NSNumber)?.intValue == round,
              let randomness = dict["randomness"] as? String,
              randomness.count == 64,
              randomness.allSatisfy({ $0.isHexDigit })
        else { throw LotteryError.structure }
        return randomness
    }

    /// cyrb128 + sfc32 排序后按规则取中奖楼层（对照 iNod
    /// LuckyDraw.order/winners，与官网抽奖脚本同一算法）：
    /// 起始楼层之前不参与、去重时同一用户后续楼层剔除，
    /// 结果按楼层号升序展示。
    private static func pick(floors: [Floor], randomness: String,
                             count: Int, startFloor: Int,
                             removeDuplicates: Bool) -> [Floor] {
        var seen = Set<Int>(), duplicates = Set<Int>()
        for (index, item) in floors.enumerated() where item.floor >= startFloor {
            if !seen.insert(item.memberID).inserted { duplicates.insert(index) }
        }
        return order(seed: randomness, count: floors.count)
            .filter { floors[$0].floor >= startFloor
                && (!removeDuplicates || !duplicates.contains($0)) }
            .prefix(count)
            .map { floors[$0] }
            .sorted { $0.floor < $1.floor }
    }

    private static func order(seed: String, count: Int) -> [Int] {
        var a: UInt32 = 1779033703, b: UInt32 = 3144134277
        var c: UInt32 = 1013904242, d: UInt32 = 2773480762
        for character in seed.utf16 {
            let t = UInt32(character)
            a = b ^ ((a ^ t) &* 597399067); b = c ^ ((b ^ t) &* 2869860233)
            c = d ^ ((c ^ t) &* 951274213); d = a ^ ((d ^ t) &* 2716044179)
        }
        a = (c ^ (a >> 18)) &* 597399067; b = (d ^ (b >> 22)) &* 2869860233
        c = (a ^ (c >> 17)) &* 951274213; d = (b ^ (d >> 19)) &* 2716044179
        let first = a ^ b ^ c ^ d; b ^= a; c ^= a; d ^= a; a = first
        var values: [(UInt32, Int)] = []
        values.reserveCapacity(max(0, count))
        for index in 0..<max(0, count) {
            var value = a &+ b; a = b ^ (b >> 9); b = c &+ (c << 3)
            c = (c << 21) | (c >> 11)
            d &+= 1; value &+= d; c &+= value
            values.append((value, index))
        }
        values.sort { left, right in
            left.0 == right.0 ? left.1 < right.1 : left.0 < right.0
        }
        return values.map { $0.1 }
    }

    private static func classify(_ error: Error) -> LotteryError {
        if let e = error as? NSErr {
            switch e {
            case .notLoggedIn: return .notLoggedIn
            case .cloudflare: return .cloudflare
            case .http(let code, _):
                return code == 401 || code == 403 ? .notLoggedIn
                    : .network("HTTP \(code)")
            case .parse, .msg: return .structure
            }
        }
        if let u = error as? URLError {
            return u.code == .timedOut ? .timeout : .network(u.code.rawValue.description)
        }
        return .network(error.localizedDescription)
    }
}

actor MentionUIDCache {
    static let shared = MentionUIDCache()
    private var cache: [String: Int] = [:]
    func get(_ name: String) -> Int? { cache[name.lowercased()] }
    func set(_ name: String, _ uid: Int) { cache[name.lowercased()] = uid }
}

/// 详情作者资料（等级+加入天数+注册时间+特殊标签，同一 getInfo 请求取齐）。
struct AuthorMeta: Codable, Hashable {
    var level: Int
    var joinedDays: Int? = nil
    /// 原始注册时间（detail.created_at）：缓存读取时按当前时间动态重算
    /// joinedDays，避免 7 天磁盘缓存导致帖子详情与用户主页天数相差数天。
    var createdAt: String? = nil
    var roles: [String] = []
}

/// uid → 作者资料缓存（详情补等级/天数/标签用）：内存 + UserDefaults
/// 磁盘（7 天），整批版并发上限 4、分批增量版 6，避免十几个
/// getInfo 同时打出被限流整页全空。
actor AuthorMetaCache {
    static let shared = AuthorMetaCache()
    // 每条目带自己的写入时间戳：saveDisk 不再把全部条目刷成
    // 当前时间，7 天过期才能真正生效。
    private var cache: [Int: Entry] = [:]
    private var loaded = false
    /// 升级至 V2：清掉 V1 写死的静态 joinedDays 旧缓存，统一存 createdAt 动态算天数。
    private let key = "authorMetaCacheV2"
    private let legacyKey = "authorMetaCacheV1"
    private struct Entry: Codable { var meta: AuthorMeta; var ts: Double }
    private func isFresh(_ e: Entry, now: Double) -> Bool { now - e.ts < 7 * 86400 }

    /// 读取缓存时按当前时间动态重算加入天数，保证跨天后与用户主页完全一致。
    private func resolvedMeta(from entry: Entry, now: Double) -> AuthorMeta {
        var meta = entry.meta
        if let raw = meta.createdAt, let dynamicDays = joinedDays(fromCreatedAt: raw) {
            meta.joinedDays = dynamicDays
        } else if let cachedDays = meta.joinedDays {
            let elapsedDays = max(0, Int((now - entry.ts) / 86400))
            meta.joinedDays = cachedDays + elapsedDays
        }
        return meta
    }

    private func loadDisk() {
        guard !loaded else { return }
        loaded = true
        UserDefaults.standard.removeObject(forKey: legacyKey)
        guard let data = UserDefaults.standard.data(forKey: key),
              let raw = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        let now = Date().timeIntervalSince1970
        for (k, v) in raw where isFresh(v, now: now) {
            if let uid = Int(k) { cache[uid] = v }
        }
    }
    private func saveDisk() {
        let now = Date().timeIntervalSince1970
        cache = cache.filter { isFresh($0.value, now: now) }
        let raw = Dictionary(uniqueKeysWithValues: cache.map {
            (String($0.key), $0.value)
        })
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
    /// 供用户主页实时拉取资料后回写最新元数据，保持详情与主页一致。
    func update(uid: Int, meta: AuthorMeta) {
        loadDisk()
        cache[uid] = Entry(meta: meta, ts: Date().timeIntervalSince1970)
        saveDisk()
    }

    /// 仅读取内存/磁盘已命中的新鲜缓存，绝不发网络请求（首屏 0ms 快填用）。
    func cachedMetas(for uids: [Int]) -> [Int: AuthorMeta] {
        loadDisk()
        let now = Date().timeIntervalSince1970
        var out: [Int: AuthorMeta] = [:]
        for u in uids {
            if let e = cache[u], isFresh(e, now: now) { out[u] = resolvedMeta(from: e, now: now) }
        }
        return out
    }
    func metas(for uids: [Int],
               fetch: @escaping @Sendable (Int) async -> AuthorMeta?) async -> [Int: AuthorMeta] {
        loadDisk()
        let now = Date().timeIntervalSince1970
        var out: [Int: AuthorMeta] = [:]
        var todo: [Int] = []
        for u in uids {
            if let e = cache[u], isFresh(e, now: now) { out[u] = resolvedMeta(from: e, now: now) }
            else { todo.append(u) }
        }
        guard !todo.isEmpty else { return out }
        var fetched: [Int: AuthorMeta] = [:]
        var i = 0
        while i < todo.count {
            let chunk = Array(todo[i..<min(i + 4, todo.count)])
            i += chunk.count
            let part = await withTaskGroup(of: (Int, AuthorMeta?).self) { group in
                for u in chunk { group.addTask { (u, await fetch(u)) } }
                var acc: [Int: AuthorMeta] = [:]
                for await (u, v) in group { if let v { acc[u] = v } }
                return acc
            }
            fetched.merge(part) { a, _ in a }
        }
        if !fetched.isEmpty {
            let ts = Date().timeIntervalSince1970
            for (u, v) in fetched { cache[u] = Entry(meta: v, ts: ts); out[u] = v }
            saveDisk()
        }
        return out
    }

    /// 按传入顺序分批并发拉取未命中缓存的作者资料，每批完成立即回调
    /// onBatch 刷新 UI（不再等整页全部拉完，慢请求只拖自己那批）。
    /// 缓存命中先回调一批；新拉到的逐批写内存、全部完成写盘一次。
    func metasStreaming(
        for uids: [Int],
        chunkSize: Int = 6,
        fetch: @escaping @Sendable (Int) async -> AuthorMeta?,
        onBatch: @escaping @Sendable ([Int: AuthorMeta]) async -> Void
    ) async {
        loadDisk()
        let now = Date().timeIntervalSince1970
        var cachedOut: [Int: AuthorMeta] = [:]
        var todo: [Int] = []
        var seen = Set<Int>()
        for u in uids where seen.insert(u).inserted {
            if let e = cache[u], isFresh(e, now: now) {
                cachedOut[u] = resolvedMeta(from: e, now: now)
            } else {
                todo.append(u)
            }
        }
        if !cachedOut.isEmpty {
            await onBatch(cachedOut)
        }
        guard !todo.isEmpty else { return }

        var anyFetched = false
        var i = 0
        while i < todo.count {
            if Task.isCancelled { break }
            let chunk = Array(todo[i..<min(i + chunkSize, todo.count)])
            i += chunk.count
            let part = await withTaskGroup(of: (Int, AuthorMeta?).self) { group in
                for u in chunk { group.addTask { (u, await fetch(u)) } }
                var acc: [Int: AuthorMeta] = [:]
                for await (u, v) in group { if let v { acc[u] = v } }
                return acc
            }
            if !part.isEmpty {
                let ts = Date().timeIntervalSince1970
                for (u, v) in part { cache[u] = Entry(meta: v, ts: ts) }
                anyFetched = true
                await onBatch(part)
            }
        }
        if anyFetched { saveDisk() }
    }
}


/// 自动签到：每天首次打开/切回前台时，若开启且当前账号今日未签则自动签。
/// 已签判定走 board 接口 record（对照 NS Connect NodeSeekAttendanceParser），
/// 本地按 uid+日期记完成标记避免重复请求；失败静默，下次前台再试。
@MainActor
enum AutoCheckIn {
    private static var running = false
    private static func dayKey(uid: Int) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return "autoCheckIn.\(uid).\(f.string(from: Date()))"
    }
    static func isDoneToday(uid: Int) -> Bool {
        UserDefaults.standard.bool(forKey: dayKey(uid: uid))
    }
    static func markDone(uid: Int) {
        UserDefaults.standard.set(true, forKey: dayKey(uid: uid))
    }
    /// 返回轻提示文案（签到成功时），已签/失败/关闭返回 nil。
    static func runIfNeeded(uid: Int?) async -> String? {
        guard AppSettings.shared.autoCheckIn, let uid, uid > 0, !running,
              !isDoneToday(uid: uid) else { return nil }
        running = true; defer { running = false }
        let repo = ActionRepository()
        // 先查已签状态：已签只记标记不重复提交
        if let status = try? await repo.checkInStatus(), status.checked {
            markDone(uid: uid)
            return nil
        }
        do {
            let msg = try await repo.checkIn()
            markDone(uid: uid)
            return msg
        } catch {
            // 可能已签（board 查询失败但提交被拒）：文案含已签也记标记
            if error.localizedDescription.contains("已签") { markDone(uid: uid) }
            return nil
        }
    }
}

// MARK: - 官方表情包（内置精确清单）

/// NodeSeek 官方贴纸一项：站内 /static/image/sticker/{group}/{file}。
struct OfficialStickerItem: Identifiable, Hashable {
    var id: String { url }
    let url: String
    let group: String
    let name: String
}

/// 官方三组表情包内置精确清单（共 108 张）：此前动态抓取
/// 发帖页 HTML 因编辑器分块加载抓不到贴纸路径，改为内置
/// 实测可达的官方静态路径，点开面板秒出图、不报错，
/// 复用 RemoteImageView 本地图片缓存。点选后按标准
/// Markdown ![name](url) 插入，帖内由已有 isSticker
/// 规则固定 65pt 高度渲染，GIF 走现有图片链路。
enum OfficialStickerPack: String, CaseIterable, Identifiable {
    case ac = "AC娘"
    case yct = "洋葱头"
    case xhj = "小黄鸡"

    var id: String { rawValue }

    var items: [OfficialStickerItem] {
        let base = "\(NSConfig.base)/static/image/sticker"
        switch self {
        case .ac:
            return (1...54).map { idx in
                let code = String(format: "%02d", idx)
                return OfficialStickerItem(
                    url: "\(base)/ac/\(code).png",
                    group: rawValue,
                    name: "ac\(code)"
                )
            }
        case .yct:
            return (1...22).map { idx in
                let code = String(format: "%03d", idx)
                return OfficialStickerItem(
                    url: "\(base)/yct/\(code).gif",
                    group: rawValue,
                    name: "yct\(code)"
                )
            }
        case .xhj:
            let files = [
                "001.png", "002.png", "003.png", "004.gif", "005.png", "006.png",
                "007.png", "008.gif", "009.gif", "010.gif", "011.png", "012.gif",
                "013.gif", "014.gif", "015.gif", "016.gif", "017.gif", "018.gif",
                "019.gif", "020.gif", "021.gif", "022.png", "023.gif", "024.png",
                "025.png", "026.gif", "027.gif", "028.gif", "029.gif", "030.gif",
                "031.png", "032.png"
            ]
            return files.map { file in
                let name = "xhj" + (file as NSString).deletingPathExtension
                return OfficialStickerItem(
                    url: "\(base)/xhj/\(file)",
                    group: rawValue,
                    name: name
                )
            }
        }
    }
}
