import Foundation

struct PostSummary: Identifiable, Hashable, Codable {
    var id: Int
    var title: String
    var author: String
    var authorUID: Int?
    var avatarURL: String?
    var level: Int?
    var timeText: String
    var category: String
    var views: Int
    var comments: Int
    var locked: Bool = false
    var pinned: Bool = false
    /// 阅读权限等级（列表锁形徽章旁的数字），与作者等级 `level` 不同。
    var requiredLevel: Int? = nil
}

struct ContentBlock: Identifiable, Hashable {
    enum Kind: Hashable { case paragraph, heading(Int), code, quote, image, table, listItem, divider, taskItem(Bool), details(String), callout(String) }
    var id = UUID()
    var kind: Kind
    var text: String
    var imageURL: String? = nil
    var linkURL: String? = nil
}

struct CommentItem: Identifiable, Hashable {
    /// 服务端评论 ID（页面 `data-comment-id`）的字符串形式；编辑/反应接口用它，不是楼层号。
    var id: String
    var commentID: Int? = nil
    var floor: Int
    var author: String
    var authorUID: Int?
    var avatarURL: String?
    var level: Int?
    var timeText: String
    var blocks: [ContentBlock]
    var signature: String?
    var likes: Int = 0
    var chicken: Int = 0
    var dislikes: Int = 0
    var children: [CommentItem] = []
    var isOP: Bool = false
    var rawText: String = ""
}

struct PostDetail {
    var id: Int
    var title: String
    var author: String
    var authorUID: Int?
    var avatarURL: String?
    var level: Int?
    var timeText: String
    var blocks: [ContentBlock]
    var comments: [CommentItem]
    var totalComments: Int
    var page: Int
    var totalPages: Int
    var likes: Int = 0
    var chicken: Int = 0
    var dislikes: Int = 0
    var favorited: Bool = false
    /// 主楼的服务端评论 ID（点赞/鸡腿/反对接口传的是它，不是 postId）。
    var mainCommentID: Int? = nil
}

struct NSUser: Identifiable, Hashable, Codable {
    var id: Int { uid }
    var uid: Int
    var name: String
    var avatarURL: String?
    var level: Int?
    var signature: String?
    var following: Bool = false
    // /api/account/getInfo 字段（可选，旧缓存 JSON 无这些键也能解码）
    var coin: Int? = nil
    var stardust: Int? = nil
    var postCount: Int? = nil
    var commentCount: Int? = nil
    var follows: Int? = nil
    var fans: Int? = nil
}

struct NoticeItem: Identifiable, Hashable {
    var id: String
    var title: String
    var body: String
    var timeText: String
    var postID: Int?
    var uid: Int?
    var avatarURL: String?
    var unread: Bool = false
}

struct MessageThread: Identifiable, Hashable {
    var id: Int { uid }
    var uid: Int
    var name: String
    var avatarURL: String?
    var lastText: String
    var timeText: String
    var unread: Int = 0
}

struct ChatMessage: Identifiable, Hashable {
    var id: String
    var mine: Bool
    var text: String
    var timeText: String
}

enum Category: String, CaseIterable, Identifiable {
    case all = "全部", recommend = "推荐", daily = "日常", tech = "技术", info = "情报",
         review = "测评", trade = "交易", carpool = "拼车", promotion = "推广",
         life = "生活", dev = "Dev", expose = "曝光", sandbox = "沙盒"
    var id: String { rawValue }
    var slug: String? {
        switch self {
        case .all, .recommend: return nil
        case .daily: return "daily"; case .tech: return "tech"; case .info: return "info"
        case .review: return "review"; case .trade: return "trade"; case .carpool: return "carpool"
        case .promotion: return "promotion"; case .life: return "life"; case .dev: return "dev"
        case .expose: return "expose"; case .sandbox: return "sandbox"
        }
    }
}

enum SortMode: String, CaseIterable { case newPost = "新帖子", newComment = "新评论"
    var query: String { self == .newPost ? "postTime" : "replyTime" } }

func formatCount(_ n: Int) -> String {
    if n >= 10000 { return String(format: "%.1fk", Double(n) / 1000.0) }
    if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000.0) }
    return "\(n)"
}

/// English relative time like screenshot: 31min ago / 2h ago / 3d ago. Input may be Chinese text or date string.
func englishRelative(_ raw: String) -> String {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.contains("ago") || s.isEmpty { return s }
    if s.contains("刚刚") { return "just now" }
    let num = Int(s.filter { $0.isNumber }) ?? 0
    if s.contains("秒") { return "\(max(num,1))s ago" }
    if s.contains("分钟") { return "\(num)min ago" }
    if s.contains("小时") { return "\(num)h ago" }
    if s.contains("天") { return "\(num)d ago" }
    if s.contains("月") { return "\(num)mo ago" }
    if s.contains("年") { return "\(num)y ago" }
    // ISO8601（通知/私信接口的 created_at）
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    let isoDate = iso.date(from: s) ?? { iso.formatOptions = [.withInternetDateTime]; return iso.date(from: s) }()
    if let d = isoDate {
        let diff = Int(Date().timeIntervalSince(d))
        if diff < 60 { return "just now" }
        if diff < 3600 { return "\(diff/60)min ago" }
        if diff < 86400 { return "\(diff/3600)h ago" }
        return "\(diff/86400)d ago"
    }
    // yyyy-MM-dd HH:mm
    let fmts = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm"]
    for f in fmts {
        let df = DateFormatter(); df.dateFormat = f; df.timeZone = TimeZone(identifier: "Asia/Shanghai")
        if let d = df.date(from: String(s.prefix(19))) {
            let diff = Int(Date().timeIntervalSince(d))
            if diff < 60 { return "just now" }
            if diff < 3600 { return "\(diff/60)min ago" }
            if diff < 86400 { return "\(diff/3600)h ago" }
            return "\(diff/86400)d ago"
        }
    }
    return s
}
