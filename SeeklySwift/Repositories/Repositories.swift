import Foundation
import CryptoKit

/// NodeSeek write APIs may require a dynamic signature (x-dynamic-sign).
/// We compute a best-effort sign (md5 of path+timestamp+body) and surface the
/// server's real error if rejected — never pretend a write succeeded.
enum DynamicSign {
    static func headers(path: String, body: [String: Any]?) -> [String: String] {
        let ts = String(Int(Date().timeIntervalSince1970 * 1000))
        let bodyStr = body.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        let raw = path + ts + bodyStr
        let digest = Insecure.MD5.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
        return ["x-dynamic-sign": digest, "x-timestamp": ts]
    }
}

struct PostRepository {
    func list(category: Category, sort: SortMode, page: Int) async throws -> [PostSummary] {
        var path: String
        if let slug = category.slug { path = "/categories/\(slug)" }
        else if category == .recommend { path = "/recommend" }
        else { path = "/" }
        var q = "?sortBy=\(sort.query)"
        if page > 1 { q += "&page=\(page)" }
        let html = try await HTTPClient.shared.getHTML(path + q)
        let posts = await Task.detached(priority: .userInitiated) { HTMLParse.parsePostList(html) }.value
        if posts.isEmpty && page == 1 && category == .recommend {
            // recommend may not exist as path; fall back to home
            let h2 = try await HTTPClient.shared.getHTML("/?sortBy=\(sort.query)")
            return await Task.detached { HTMLParse.parsePostList(h2) }.value
        }
        return posts
    }

    func detail(id: Int, page: Int) async throws -> PostDetail {
        let html = try await HTTPClient.shared.getHTML("/post-\(id)-\(page)")
        guard let d = await Task.detached(priority: .userInitiated, operation: { HTMLParse.parseDetail(html, postID: id, page: page) }).value
        else { throw NSErr.parse }
        return d
    }

    func search(_ keyword: String, page: Int) async throws -> [PostSummary] {
        let q = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let html = try await HTTPClient.shared.getHTML("/search?q=\(q)&page=\(page)")
        return await Task.detached { HTMLParse.parsePostList(html) }.value
    }

    func hot() async throws -> [PostSummary] {
        // 热榜: try /hot, fall back to most-viewed ordering of home page parse
        if let html = try? await HTTPClient.shared.getHTML("/hot") {
            let p = await Task.detached { HTMLParse.parsePostList(html) }.value
            if !p.isEmpty { return p }
        }
        let posts = try await list(category: .all, sort: .newComment, page: 1)
        return posts.sorted { $0.views > $1.views }
    }

    func userPosts(uid: Int, tab: String, page: Int) async throws -> [PostSummary] {
        // tab: posts / favorites / comments / following — try space subpaths, parse list
        let paths = ["/space/\(uid)/\(tab)?page=\(page)", "/space/\(uid)?tab=\(tab)&page=\(page)"]
        for p in paths {
            if let html = try? await HTTPClient.shared.getHTML(p) {
                let posts = await Task.detached { HTMLParse.parsePostList(html) }.value
                if !posts.isEmpty { return posts }
            }
        }
        return []
    }

    func user(uid: Int) async throws -> NSUser {
        let html = try await HTTPClient.shared.getHTML("/space/\(uid)")
        return await Task.detached { HTMLParse.parseUserPage(html, uid: uid) }.value
    }

    func currentUser() async throws -> NSUser? {
        let html = try await HTTPClient.shared.getHTML("/")
        return await Task.detached { HTMLParse.parseCurrentUser(html) }.value
    }
}

struct ActionRepository {
    private func post(_ path: String, _ body: [String: Any]) async throws -> Any {
        try await HTTPClient.shared.requestJSON(path, method: "POST", body: body,
                                                extra: DynamicSign.headers(path: path, body: body))
    }
    private func check(_ obj: Any) throws {
        if let d = obj as? [String: Any] {
            if let ok = d["success"] as? Bool, !ok {
                throw NSErr.msg((d["message"] as? String) ?? (d["msg"] as? String) ?? "操作失败（服务端拒绝）")
            }
            if let code = d["code"] as? Int, code != 0 && code != 200 {
                throw NSErr.msg((d["message"] as? String) ?? "操作失败 code=\(code)")
            }
        }
    }
    func reply(postID: Int, content: String) async throws {
        let obj = try await post("/api/content/new-comment",
                                 ["postId": postID, "content": content, "mode": "new-comment"])
        try check(obj)
    }
    func editComment(commentID: String, content: String) async throws {
        let obj = try await post("/api/content/edit-comment",
                                 ["commentId": Int(commentID) ?? 0, "content": content])
        try check(obj)
    }
    func newPost(title: String, content: String, category: Category) async throws -> Int? {
        let obj = try await post("/api/content/new-discussion",
                                 ["title": title, "content": content,
                                  "category": category.slug ?? "daily", "mode": "new-discussion"])
        try check(obj)
        if let d = obj as? [String: Any] {
            if let id = d["postId"] as? Int { return id }
            if let data = d["data"] as? [String: Any], let id = data["postId"] as? Int { return id }
        }
        return nil
    }
    func react(postID: Int, kind: String) async throws { // like / chicken / dislike / favorite
        let paths = ["/api/statistics/\(kind)", "/api/content/\(kind)"]
        var last: Error = NSErr.msg("操作失败")
        for p in paths {
            do { let o = try await post(p, ["postId": postID, "type": kind]); try check(o); return }
            catch { last = error }
        }
        throw last
    }
    func follow(uid: Int) async throws {
        let o = try await post("/api/follow/toggle", ["uid": uid]); try check(o)
    }
    func checkIn() async throws -> String {
        let paths = ["/api/attendance/checkin", "/api/checkin", "/api/attendance"]
        var last: Error = NSErr.msg("签到失败")
        for p in paths {
            do {
                let o = try await post(p, [:]); try check(o)
                if let d = o as? [String: Any], let m = (d["message"] as? String) ?? (d["msg"] as? String) { return m }
                return "签到成功"
            } catch { last = error }
        }
        throw last
    }
    func uploadImage(data: Data, filename: String) async throws -> String {
        // multipart upload to site image endpoint; honest error if rejected
        let url = URL(string: NSConfig.base + "/api/upload/image")!
        var req = URLRequest(url: url); req.httpMethod = "POST"
        let boundary = "----NS\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(NSConfig.userAgent, forHTTPHeaderField: "User-Agent")
        let cookie = await MainActor.run { SessionStore.shared.cookieHeader }
        if !cookie.isEmpty { req.setValue(cookie, forHTTPHeaderField: "Cookie") }
        var body = Data()
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        let (respData, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(decoding: respData, as: UTF8.self)
        if let obj = try? JSONSerialization.jsonObject(with: respData) as? [String: Any] {
            if let u = (obj["url"] as? String) ?? (obj["data"] as? [String: Any])?["url"] as? String { return u }
        }
        throw NSErr.http(status, text)
    }
}

struct MessageRepository {
    private func dicts(_ obj: Any) -> [[String: Any]] {
        if let a = obj as? [[String: Any]] { return a }
        if let d = obj as? [String: Any] {
            for k in ["data", "list", "messages", "notifications", "items"] {
                if let a = d[k] as? [[String: Any]] { return a }
                if let inner = d[k] as? [String: Any] { return dicts(inner) }
            }
        }
        return []
    }
    private func s(_ d: [String: Any], _ keys: [String]) -> String {
        for k in keys { if let v = d[k] as? String, !v.isEmpty { return v }
            if let v = d[k] as? Int { return "\(v)" } }
        return ""
    }
    private func i(_ d: [String: Any], _ keys: [String]) -> Int {
        for k in keys { if let v = d[k] as? Int { return v }
            if let v = d[k] as? String, let n = Int(v) { return n } }
        return 0
    }

    func unreadCount() async -> Int {
        for p in ["/api/notification/unread-count", "/api/notification/unread"] {
            if let o = try? await HTTPClient.shared.requestJSON(p) {
                if let d = o as? [String: Any] {
                    let n = i(d, ["count", "unread", "unreadCount", "total"])
                    if n > 0 { return n }
                    if let inner = d["data"] as? [String: Any] { return i(inner, ["count", "unread", "total"]) }
                }
                if let n = o as? Int { return n }
            }
        }
        return 0
    }

    func notifications(type: String) async throws -> [NoticeItem] {
        // type: reply / mention / system
        let paths = ["/api/notification/list?type=\(type)", "/api/notification/\(type)"]
        var last: Error = NSErr.msg("通知加载失败")
        for p in paths {
            do {
                let o = try await HTTPClient.shared.requestJSON(p)
                return dicts(o).enumerated().map { idx, d in
                    NoticeItem(id: s(d, ["id", "_id"]).isEmpty ? "\(type)-\(idx)" : s(d, ["id", "_id"]),
                               title: s(d, ["title", "senderName", "fromName", "username", "name"]),
                               body: s(d, ["content", "body", "text", "message", "excerpt"]),
                               timeText: englishRelative(s(d, ["createdAt", "time", "created_at", "date"])),
                               postID: { let n = i(d, ["postId", "post_id"]); return n > 0 ? n : nil }(),
                               uid: { let n = i(d, ["senderUid", "fromUid", "uid", "senderId"]); return n > 0 ? n : nil }(),
                               avatarURL: s(d, ["avatar", "avatarUrl"]).isEmpty ? nil : s(d, ["avatar", "avatarUrl"]),
                               unread: (d["read"] as? Bool) == false || (d["isRead"] as? Bool) == false)
                }
            } catch { last = error }
        }
        throw last
    }

    func threads() async throws -> [MessageThread] {
        let o = try await HTTPClient.shared.requestJSON("/api/notification/message/list")
        return dicts(o).map { d in
            let uid = i(d, ["uid", "peerUid", "userId", "senderUid", "receiverUid", "id"])
            return MessageThread(uid: uid,
                                 name: s(d, ["username", "name", "peerName", "senderName"]).isEmpty ? "用户\(uid)" : s(d, ["username", "name", "peerName", "senderName"]),
                                 avatarURL: s(d, ["avatar", "avatarUrl"]).isEmpty ? nil : s(d, ["avatar", "avatarUrl"]),
                                 lastText: s(d, ["lastMessage", "content", "text", "message"]),
                                 timeText: englishRelative(s(d, ["updatedAt", "createdAt", "time"])),
                                 unread: i(d, ["unread", "unreadCount"]))
        }.filter { $0.uid > 0 }
    }

    func conversation(uid: Int) async throws -> [ChatMessage] {
        let o = try await HTTPClient.shared.requestJSON("/api/notification/message/with/\(uid)")
        let myUID = await MainActor.run { SessionStore.shared.currentUser?.uid ?? 0 }
        return dicts(o).enumerated().map { idx, d in
            let sender = i(d, ["senderUid", "senderId", "fromUid", "uid"])
            return ChatMessage(id: s(d, ["id", "_id"]).isEmpty ? "m\(idx)" : s(d, ["id", "_id"]),
                               mine: (d["mine"] as? Bool) ?? (sender == myUID && myUID != 0),
                               text: s(d, ["content", "text", "message", "body"]),
                               timeText: englishRelative(s(d, ["createdAt", "time", "created_at"])))
        }
    }

    func send(uid: Int, content: String) async throws {
        let body: [String: Any] = ["receiverUid": uid, "content": content]
        let o = try await HTTPClient.shared.requestJSON("/api/notification/message/send", method: "POST",
                                                        body: body,
                                                        extra: DynamicSign.headers(path: "/api/notification/message/send", body: body))
        if let d = o as? [String: Any], let ok = d["success"] as? Bool, !ok {
            throw NSErr.msg((d["message"] as? String) ?? "发送失败")
        }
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
            let q = c.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            let url = URL(string: "https://api.mymemory.translated.net/get?q=\(q)&langpair=zh-CN|en")!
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
