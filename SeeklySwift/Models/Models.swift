import Foundation

/// 点赞 / 鸡腿 / 点踩：三者接口均为单向
/// commentId + action "add"，不支持取消（发 remove 被拒）；
/// 计数字段 upvoteCount/likeCount/dislikeCount，状态字段
/// upvoted/liked/disliked。收藏不在此枚举内（postId 切换）。
enum ReactionKind: String, Identifiable {
    case like      // 点赞 -> /api/statistics/upvote
    case chicken   // 鸡腿 -> /api/statistics/like
    case dislike   // 点踩 -> /api/statistics/dislike

    var id: String { rawValue }

    var apiPath: String {
        switch self {
        case .like:    return "/api/statistics/upvote"
        case .chicken: return "/api/statistics/like"
        case .dislike: return "/api/statistics/dislike"
        }
    }

    var title: String {
        switch self {
        case .like:    return "点赞"
        case .chicken: return "加鸡腿"
        case .dislike: return "点踩"
        }
    }

    func confirmTitle(isCancel: Bool) -> String {
        isCancel ? "取消\(title)" : "确认\(title)"
    }

    func confirmMessage(target: String, isCancel: Bool) -> String {
        if isCancel {
            return "确认取消对\(target)的「\(title)」？"
        }
        switch self {
        case .like:    return "确认给\(target)点赞？"
        case .chicken: return "确认赠送 1 个鸡腿 🍗 给\(target)？"
        case .dislike: return "确认对\(target)点踩（反对）？"
        }
    }

    func successToast(isCancel: Bool) -> String {
        if isCancel { return "已取消\(title)" }
        switch self {
        case .like:    return "点赞成功"
        case .chicken: return "已赠送鸡腿 🍗"
        case .dislike: return "已点踩"
        }
    }
}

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
    /// 浏览/评论数是否来自接口真实字段。list-discussions 等接口只回
    /// rank/title/post_id（对照 NS Connect DiscussionItem），无计数时为
    /// false，行视图隐藏计数而不是显示假的 0。旧缓存无此键解码为 nil。
    var countsKnown: Bool? = nil
    /// 列表行唯一键：评论 tab 同一帖子多条评论 post_id 相同，
    /// ForEach 用 id 会重复导致行布局错乱大片空白，故单独给行键。
    var rowKey: String? = nil
    /// 目标跳转楼层（用户资料页/我的评论列表点击进入帖子详情时自动定位高亮）。
    var targetFloor: Int? = nil
    /// 列表页解析到的绝对时间戳（来自 <time> 的 datetime/title 或接口绝对时间字段），
    /// 展示时据此动态计算相对时间，避免静态 "3min ago" 随时间推移或缓存而停滞。
    var createdAt: Date? = nil
    var listID: String { rowKey ?? "\(id)" }
}

/// 搜索范围：帖子 / 用户（搜索页双胶囊切换，1.5）。
enum SearchScope: String, CaseIterable, Identifiable {
    case posts = "帖子"
    case users = "用户"
    var id: String { rawValue }
}

/// 用户搜索结果（GET /api/account/find/{keyword} -> memberList[]）。
struct UserSearchItem: Identifiable, Hashable {
    var uid: Int
    var name: String
    var avatarURL: String?
    var level: Int?
    var bio: String?
    var joinedText: String?
    var postCount: Int?
    var commentCount: Int?
    var id: Int { uid }
}

/// 正文/回复里的 @提及：name 为用户名（不含 @），uid 来自
/// HTML 里 @链接的 /space/{uid}；纯文本 @ 时 uid 为 nil，点击时按名解析。
struct Mention: Hashable {
    var name: String
    var uid: Int? = nil
}

/// NodeSeek 魔法标签页（nsk-magic-tabs）的一页：胶囊标题 + 页内块。
struct ContentTab: Identifiable, Hashable {
    var id = UUID()
    var title: String
    var blocks: [ContentBlock]
}

struct ContentBlock: Identifiable, Hashable {
    enum Kind: Hashable { case paragraph, heading(Int), code, ansiCode, quote, image, video, embed, vote(Int), table, listItem, divider, taskItem(Bool), details(String), callout(String), tabs([ContentTab]) }
    var id = UUID()
    var kind: Kind
    var text: String
    var imageURL: String? = nil
    /// 表情/贴纸图（NS Connect StickerImageRules：/static/image/sticker/
    /// 或 /sticker/ 路径）：固定高 65pt 显示，不整宽放大。
    var sticker: Bool = false
    /// HTML img 的 width/height 属性（网页声明尺寸），小图照此显示。
    var imageWidth: Double? = nil
    var imageHeight: Double? = nil
    var linkURL: String? = nil
    var mentions: [Mention] = []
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
    /// 最后一次编辑时间（已编辑时解析自 .date-updated，未编辑为 nil）。
    var editedTimeText: String? = nil
    var blocks: [ContentBlock]
    var signature: String?
    /// 特殊标签（中介/管理/版主等）：详情徽章解析 + getInfo roles。
    var roles: [String] = []
    /// 加入天数（getInfo created_at，与等级同一请求补齐）。
    var joinedDays: Int? = nil
    var likes: Int = 0
    var chicken: Int = 0
    var dislikes: Int = 0
    /// 当前账号是否已点赞/投鸡腿/点踩（__config__
    /// upvoted/liked/disliked，缺失退渲染菜单
    /// .menu-item.clicked）。三者 add/remove 可取消切换。
    var upvoted: Bool = false
    var chickened: Bool = false
    var disliked: Bool = false
    var children: [CommentItem] = []
    /// 楼中楼父楼层（原始 Markdown 前导引用/@回复前缀的第一个目标，
    /// 对照 NS Connect CommentReplyRelationParser.extractTargets）。
    /// 解析层只给平铺评论标父楼，嵌套树由详情视图模型跨页合并后建。
    var parentFloor: Int? = nil
    /// 父楼作者名（前导引用/@前缀里带的名字），显示「回复 @对方」用。
    var replyToName: String? = nil
    /// 全部直接回复目标楼层（多目标时只嵌套到第一个，其余 @ 留正文）。
    var replyTargets: [Int] = []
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
    /// 主楼最后一次编辑时间（已编辑时解析自 .date-updated，未编辑为 nil）。
    var editedTimeText: String? = nil
    var blocks: [ContentBlock]
    var comments: [CommentItem]
    var totalComments: Int
    var page: Int
    var totalPages: Int
    var likes: Int = 0
    var chicken: Int = 0
    var dislikes: Int = 0
    /// 收藏数（postData.collectionCount）；favorited 为当前账号
    /// 是否已收藏（postData.collected）。收藏可 add/remove 切换。
    var favorites: Int = 0
    var favorited: Bool = false
    var upvoted: Bool = false
    var chickened: Bool = false
    var disliked: Bool = false
    /// 主楼的服务端评论 ID（点赞/鸡腿/反对接口传的是它，不是 postId）。
    var mainCommentID: Int? = nil
    /// 阅读限制 rank：0 公开 / 1–6 等级 / 255 私有（发帖人设置）。
    var requiredLevel: Int? = nil
    /// 楼主特殊标签（中介/管理/版主等）。
    var authorRoles: [String] = []
    /// 楼主加入天数（getInfo created_at）。
    var authorJoinedDays: Int? = nil
    /// 板块 slug（编辑帖子回填分类）。
    var categorySlug: String? = nil
    /// 主楼 Markdown 原文（编辑帖子回填正文）。
    var rawContent: String = ""
    /// 楼主签名（对应主楼 DOM 的 .signature，受 settings.showSignature 控制）。
    var signature: String? = nil
}

/// 开奖页中奖名单一行（原站 /lucky 结果 .rank-row）。
struct LotteryWinner: Identifiable, Hashable {
    var rank: Int
    var uid: Int?
    var name: String
    var avatarURL: String?
    var floor: Int?
    /// 原站标注，如「重复」「不符合条件」；这类行不计入中奖人数。
    var note: String?
    var id: String { "\(rank)-\(uid ?? 0)-\(name)-\(floor ?? 0)" }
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
    /// 个人介绍（getInfo detail.bio），与签名 signature 分开；旧缓存无此键可解码。
    var bio: String? = nil
    /// Readme（getInfo detail.readme，编辑资料回填）；旧缓存无此键可解码。
    var readme: String? = nil
    /// 加入天数（由 getInfo detail.created_at 计算），拿不到为 nil，界面隐藏该项。
    var joinedDays: Int? = nil
    /// 特殊标签（getInfo detail.roles[].display_text，如交易中介/管理/服主）。
    var roles: [String]? = nil

    /// 界面显示名：一律用户名。旧缓存里 name 若存成了邮箱，不把邮箱当名字显示。
    var displayName: String { sanitizedDisplayName(name, uid: uid) }
}

/// 显示名清洗：空或邮箱形态（旧缓存/接口异常）时不显示邮箱本身，
/// 有 uid 显示「用户{uid}」，否则只显示 @ 前部分。
func sanitizedDisplayName(_ raw: String, uid: Int?) -> String {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    // 站点页面标题类占位（主页解析退回 <title> 时会出现），不是用户名
    if s.isEmpty || s == "NodeSeek-用户空间" || s == "NodeSeek" || s.hasSuffix("-用户空间") || s == "用户空间" {
        return uid.map { "用户\($0)" } ?? ""
    }
    if s.contains("@") {
        if let uid, uid > 0 { return "用户\(uid)" }
        return String(s.split(separator: "@").first ?? "")
    }
    return s
}

/// 由注册时间字符串算加入天数（getInfo created_at：ISO8601 / yyyy-MM-dd HH:mm:ss / 时间戳）。
func joinedDays(fromCreatedAt raw: String?) -> Int? {
    guard let raw, !raw.isEmpty else { return nil }
    var date: Date?
    if let ts = Double(raw), ts > 1_000_000_000 {
        date = Date(timeIntervalSince1970: ts > 10_000_000_000 ? ts / 1000 : ts)
    } else {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        date = iso.date(from: raw)
        if date == nil {
            iso.formatOptions = [.withInternetDateTime]
            date = iso.date(from: raw)
        }
        if date == nil {
            for f in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
                let df = DateFormatter()
                df.dateFormat = f
                df.timeZone = TimeZone(identifier: "Asia/Shanghai")
                if let d = df.date(from: String(raw.prefix(19))) { date = d; break }
            }
        }
    }
    guard let date else { return nil }
    let days = Calendar.current.dateComponents([.day], from: date, to: Date()).day ?? 0
    return max(days, 0)
}

/// 屏蔽名单成员（/api/block-list/list 的 data 项）。
struct BlockedMember: Identifiable, Hashable {
    var id: Int
    var name: String
    var displayName: String { sanitizedDisplayName(name, uid: id) }
}

/// 管理记录关联对象类型
enum RulingTargetType: Hashable {
    case user      // 针对用户账号（post_id <= 0）
    case post      // 针对主题帖（post_id > 0 且 floor_index 为空或 0）
    case comment   // 针对评论楼层（post_id > 0 且 floor_index > 0）
}

/// 单条管理动作的语义分类（用于列表徽章与文字着色）
enum RulingActionTone: Hashable {
    case danger    // 禁言、隐藏全部内容、扣鸡腿
    case warning   // 锁定修改、阅读权限调整、隐藏内容
    case info      // 移动版块、改标题、置顶
    case positive  // 加鸡腿、推荐阅读、解除禁言
}

struct RulingActionItem: Identifiable, Hashable {
    var id: String { "\(tone)-\(text)" }
    var text: String
    var tone: RulingActionTone
}

/// 论坛公开管理记录单条数据（GET /api/admin/ruling/page-N）
struct RulingRecord: Identifiable, Hashable {
    var id: String
    var targetUID: Int?
    var targetName: String
    var targetType: RulingTargetType
    var adminName: String
    var actions: [RulingActionItem]
    var reason: String
    var postID: Int?
    var floor: Int?
    var timeText: String
    var rawTime: String

    /// 供搜索过滤使用
    var actionSummary: String {
        actions.map(\.text).joined(separator: " ")
    }
}

/// seek.li 邮箱（邮箱宫格）：邮箱与邮件，接口见 Repositories.SeekMailRepository。
struct SeekMailbox: Identifiable, Hashable {
    var id: Int64
    var address: String
}

struct SeekMailItem: Identifiable, Hashable {
    var id: Int64
    var mailboxID: Int64
    var fromAddress: String
    var fromName: String?
    var toAddress: String?
    var subject: String
    var bodyText: String
    var verificationCode: String?
    var isRead: Bool
    var receivedAtText: String
}

/// 鸡腿流水（/api/account/credit/page-N，行 = [变动, 余额, 理由, 时间]）。
struct CreditRecord: Identifiable, Hashable {
    var id: String
    var diff: Int
    var balance: Int
    var reason: String
    var timeText: String
    /// 接口原始时间字符串（今日进度按北京时间自然日统计用）。
    var rawTime: String = ""
}

/// 仅解析绝对时间戳（Unix 秒/毫秒、ISO8601、常见中英文日期格式，默认按北京时间
/// Asia/Shanghai），忽略「刚刚/N分钟前/3min ago」等相对文案；解析失败返回 nil。
func parseAbsoluteNSDate(_ raw: String) -> Date? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    // 纯数字时间戳（秒 10 位 / 毫秒 13 位）
    if s.allSatisfy({ $0.isNumber }), let v = Double(s), v > 1_000_000_000 {
        return Date(timeIntervalSince1970: v > 10_000_000_000 ? v / 1000 : v)
    }
    let iso = ISO8601DateFormatter()
    iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let d = iso.date(from: s) { return d }
    iso.formatOptions = [.withInternetDateTime]
    if let d = iso.date(from: s) { return d }
    let tz = TimeZone(identifier: "Asia/Shanghai")
    let asciiFmts = [
        "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm",
        "yyyy/MM/dd HH:mm:ss", "yyyy/MM/dd HH:mm"
    ]
    let posix = Locale(identifier: "en_US_POSIX")
    for f in asciiFmts {
        let df = DateFormatter()
        df.dateFormat = f
        df.locale = posix
        df.timeZone = tz
        if let d = df.date(from: s) { return d }
        if s.count >= 19, let d = df.date(from: String(s.prefix(19))) { return d }
    }
    if s.contains("年"), s.contains("月"), s.contains("日") {
        let zhFmts = ["yyyy年MM月dd日 HH:mm:ss", "yyyy年MM月dd日 HH:mm", "yyyy年MM月dd日"]
        let zh = Locale(identifier: "zh_CN")
        for f in zhFmts {
            let df = DateFormatter()
            df.dateFormat = f
            df.locale = zh
            df.timeZone = tz
            if let d = df.date(from: s) { return d }
        }
    }
    return nil
}

/// 将 NodeSeek 接口返回的时间字符串解析为 Date（默认按北京时间
/// Asia/Shanghai）。支持 ISO8601、常见日期格式、中文日期、相对
/// 时间（刚刚/N分钟前/N小时前/N天前）与秒/毫秒时间戳；解析
/// 不了返回 nil，调用方不得把 nil 当今日数据编造统计。
func parseNSDate(_ raw: String) -> Date? {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return nil }
    if s.contains("刚刚") { return Date() }
    // 中文相对时间
    let num = Double(String(s.drop(while: { !$0.isNumber })
        .prefix(while: { $0.isNumber || $0 == "." }))) ?? 0
    if s.contains("秒前") { return Date().addingTimeInterval(-num) }
    if s.contains("分钟前") { return Date().addingTimeInterval(-num * 60) }
    if s.contains("小时前") { return Date().addingTimeInterval(-num * 3600) }
    if s.contains("天前") { return Date().addingTimeInterval(-num * 86400) }
    return parseAbsoluteNSDate(s)
}

/// 星辰记录（/api/stardust/list，cursor 分页）。
struct StardustRecord: Identifiable, Hashable {
    var id: Int
    var diff: Int
    var reason: String
    var peerUID: Int?
    var timeText: String
}

struct NoticeItem: Identifiable, Hashable {
    var id: String
    var title: String
    var body: String
    var timeText: String
    var postID: Int?
    /// 通知对应的目标楼层（floor_id）：点进帖子自动跳到该楼。
    var floor: Int? = nil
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
    /// 最后一条私信是否为自己发出。
    var lastMine: Bool = false
    /// 最后一条私信的服务端已读标记（lastMine == true 时用于展示对方是否已读）。
    var lastViewed: Bool = true
}

struct ChatMessage: Identifiable, Hashable {
    var id: String
    var mine: Bool
    var text: String
    var timeText: String
    /// 解析后的原始时间（私信页按 5 分钟间隔聚合时间分隔胶囊）。
    var createdAt: Date? = nil
    /// 服务端已读标记（进对话后把对方未读私信 markViewed）。
    var viewed: Bool = true
}

enum Category: String, CaseIterable, Identifiable {
    case all = "全部", recommend = "推荐", daily = "日常", tech = "技术", info = "情报",
         review = "测评", trade = "交易", carpool = "拼车", promotion = "推广",
         life = "生活", dev = "Dev", photoShare = "贴图", expose = "曝光",
         inside = "内版", sandbox = "沙盒"
    var id: String { rawValue }
    var slug: String? {
        switch self {
        case .all, .recommend: return nil
        case .daily: return "daily"; case .tech: return "tech"; case .info: return "info"
        case .review: return "review"; case .trade: return "trade"; case .carpool: return "carpool"
        case .promotion: return "promotion"; case .life: return "life"; case .dev: return "dev"
        case .photoShare: return "photo-share"; case .expose: return "expose"
        case .inside: return "inside"; case .sandbox: return "sandbox"
        }
    }
    static func fromSlug(_ slug: String?) -> Category? {
        guard let slug else { return nil }
        return allCases.first { $0.slug == slug }
    }
}

/// 用户等级由鸡腿数按官网算法计算：达到 100×等级²，最高 6 级
/// （iNod 接口记录；账号 rank 字段是阅读限制语义，不是显示等级时用它兜底）。
func levelFromCoin(_ coin: Int?) -> Int? {
    guard let coin, coin >= 0 else { return nil }
    var lv = 0
    while lv < 6, coin >= 100 * (lv + 1) * (lv + 1) { lv += 1 }
    return lv
}

enum SortMode: String, CaseIterable { case newPost = "新帖子", newComment = "新评论"
    var query: String { self == .newPost ? "postTime" : "replyTime" } }

func formatCount(_ n: Int) -> String {
    if n >= 10000 { return String(format: "%.1fk", Double(n) / 1000.0) }
    if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000.0) }
    return "\(n)"
}

/// 将绝对日期格式化为英文相对时间：just now / 31min ago / 2h ago / 3d ago。
func relativeEnglish(from date: Date, now: Date = Date()) -> String {
    let diff = Int(now.timeIntervalSince(date))
    if diff < 60 { return "just now" }
    if diff < 3600 { return "\(diff/60)min ago" }
    if diff < 86400 { return "\(diff/3600)h ago" }
    return "\(diff/86400)d ago"
}

/// English relative time like screenshot: 31min ago / 2h ago / 3d ago. Input may be Chinese text or date string.
/// 1.2 曾改中文，sry 2026-12-13 要求改回英文；缓存里的中文相对时间
/// （刚刚/X分钟前/X小时前/X天前/X个月前/X年前）在此一并转回英文不残留。
func englishRelative(_ raw: String) -> String {
    let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if s.contains("ago") || s.isEmpty { return s }
    if s.contains("刚刚") { return "just now" }
    // 中文绝对日期「2026年04月27日（可带时分秒）」必须先按日期解析，
    // 不能落到下方「年/月」相对分支被拼成 20260427mo ago。
    if s.contains("年"), s.contains("月"), s.contains("日") {
        if let d = parseAbsoluteNSDate(s) { return relativeEnglish(from: d) }
        return s
    }
    // 中文相对时间：取第一个整数（「1小时30分钟前」按小时计），
    // 不把全串数字拼接。
    let num = Int(String(s.drop(while: { !$0.isNumber })
                          .prefix(while: { $0.isNumber }))) ?? 0
    if s.contains("秒") { return "\(max(num,1))s ago" }
    if s.contains("分钟") { return "\(num)min ago" }
    if s.contains("小时") { return "\(num)h ago" }
    if s.contains("天") { return "\(num)d ago" }
    if s.contains("月") { return "\(num)mo ago" }
    if s.contains("年") { return "\(num)y ago" }
    if let d = parseAbsoluteNSDate(s) { return relativeEnglish(from: d) }
    return s
}

/// 帖子内嵌投票（GET /api/vote/info/{id}）。
/// 投票状态与票数因当前登录账号而异，不落本地持久化缓存，每次现拉。
struct VoteInfo: Identifiable, Hashable {
    var id: Int
    var title: String
    var ownerUID: Int
    var isPublic: Bool
    var locked: Bool
    var multiple: Bool
    var items: [VoteOption]

    /// 当前账号是否已投过票。
    var hasVoted: Bool { items.contains { $0.voted } }

    /// 总票数：任一选项未下发 count 时返回 nil（未投票前服务端隐藏票数，不伪造 0）。
    var totalCount: Int? {
        var sum = 0
        for item in items {
            guard let c = item.count else { return nil }
            sum += c
        }
        return sum
    }
}

struct VoteOption: Identifiable, Hashable {
    var id: Int          // vote_item_id
    var text: String
    var voted: Bool
    var count: Int?      // 未投票前为 nil
    var voters: [Int] = []
}
