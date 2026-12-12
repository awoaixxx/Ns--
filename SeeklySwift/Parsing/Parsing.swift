// 数据层对照开源项目 NS Connect（tyrad/nodeseek，MIT）修正，见仓库根目录 NOTICE.md。
// 本文件的选择器与 __config__/temp-script 解析路径参考其 XPathRules 与
// KannaNodeSeekParser 的做法改编为 SwiftSoup CSS 选择器；UI 与架构为本项目自有。
import Foundation
import SwiftSoup

enum HTMLParse {
    static func intFrom(_ s: String) -> Int {
        let t = s.lowercased().replacingOccurrences(of: ",", with: "")
        if t.contains("k"), let v = Double(t.filter { $0.isNumber || $0 == "." }) { return Int(v * 1000) }
        return Int(t.filter { $0.isNumber }) ?? 0
    }
    static func firstInt(in s: String) -> Int? {
        guard let r = s.range(of: #"\d+"#, options: .regularExpression) else { return nil }
        return Int(s[r])
    }
    static func uid(from href: String) -> Int? {
        guard let r = href.range(of: "/space/") else { return nil }
        return Int(href[r.upperBound...].prefix { $0.isNumber })
    }
    static func postID(from href: String) -> Int? {
        guard let r = href.range(of: "/post-") else { return nil }
        return Int(href[r.upperBound...].prefix { $0.isNumber })
    }
    static func imgSrc(_ el: Element?) -> String? {
        guard let el else { return nil }
        func clean(_ v: String) -> String? {
            let s = v.replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty || s.hasPrefix("data:") { return nil }
            let low = s.lowercased()
            if low.contains("placeholder") || low.contains("loading") || low.contains("blank.") { return nil }
            return s
        }
        // Lazy-loaded imgs keep the real URL in data-src; src may be a
        // placeholder. Prefer a real data-src, then src, then srcset.
        for attr in ["data-src", "data-original", "data-lazy-src", "src"] {
            if let v = try? el.attr(attr), let s = clean(v) { return s }
        }
        if let ss = try? el.attr("srcset"), !ss.isEmpty {
            return ss.split(separator: ",").first?.split(separator: " ").first.flatMap { clean(String($0)) }
        }
        return nil
    }
    static func level(in text: String) -> Int? {
        let patterns = ["Lv\\.?\\s*(\\d+)", "等级\\s*(\\d+)"]
        for p in patterns {
            if let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
               let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let r = Range(m.range(at: 1), in: text) { return Int(text[r]) }
        }
        return nil
    }
    private static func text(_ el: Element?) -> String {
        ((try? el?.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private static func sel(_ el: Element, _ css: String) -> [Element] {
        (try? el.select(css))?.array() ?? []
    }
    private static func sel(_ doc: Document, _ css: String) -> [Element] {
        (try? doc.select(css))?.array() ?? []
    }
    private static func firstText(_ el: Element, _ cssList: [String]) -> String {
        for css in cssList {
            let t = text(sel(el, css).first)
            if !t.isEmpty { return t }
        }
        return ""
    }
    private static func avatarSrc(in el: Element) -> String? {
        // 1) explicit avatar imgs / avatar containers / author-space links.
        //    External (Gravatar etc.) avatars don't contain /avatar/ in src,
        //    so the old img.avatar-only selector missed them entirely.
        for css in ["img.avatar", ".avatar img", "a.avatar img",
                    "a[href*=/space/] img", ".user-card img",
                    "img[src*=/avatar/]", "img[data-src*=/avatar/]"] {
            if let s = imgSrc(sel(el, css).first) { return s }
        }
        // 2) any img whose URL smells like an avatar
        for img in sel(el, "img") {
            if let s = imgSrc(img) {
                let low = s.lowercased()
                if low.contains("avatar") || low.contains("gravatar") { return s }
            }
        }
        // 3) list items only: first img is the author avatar
        if !sel(el, ".post-title, .info-author").isEmpty {
            return imgSrc(sel(el, "img").first)
        }
        return nil
    }

    // MARK: - 页面配置 __config__（temp-script 是 base64 JSON）
    /// 站点把当前用户与帖子数据放在 script#temp-script（base64 编码的 JSON）里：
    /// user{member_id,member_name,rank,avatar}、postData{op,category,postPageCount,
    /// collectionCount,collected,comments[{commentId,floorIndex,markdown,poster{uid},
    /// upvoteCount,likeCount,dislikeCount,upvoted,pined}]}。
    /// 全部页面配置根：temp-script（base64）+ captured-config（登录页注入的
    /// window.__config__ JSON）。对照 NS Connect configRoots：两处都读，
    /// 不能只认先命中的一份——temp-script 里 user 可能只有 member_id，
    /// member_name/rank/coin 在 captured-config 里，反之亦然。
    static func configRoots(_ doc: Document) -> [[String: Any]] {
        var roots: [[String: Any]] = []
        let payload = text(sel(doc, "script#temp-script").first)
        if !payload.isEmpty,
           let data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            roots.append(root)
        }
        let payload2 = text(sel(doc, "script#nodeseek-captured-config").first)
        if !payload2.isEmpty,
           let data = payload2.data(using: .utf8),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            roots.append(root)
        }
        return roots
    }
    static func configRoot(_ doc: Document) -> [String: Any]? {
        let roots = configRoots(doc)
        // 详情优先带 postData 的那份，账号优先带 user 的那份，其余取第一份
        return roots.first { $0["postData"] != nil }
            ?? roots.first { $0["user"] != nil }
            ?? roots.first
    }
    static func cfgInt(_ d: [String: Any]?, _ keys: [String]) -> Int? {
        guard let d else { return nil }
        for k in keys {
            if let v = d[k] as? Int { return v }
            if let v = d[k] as? Double { return Int(v) }
            if let v = d[k] as? String, let n = Int(v.trimmingCharacters(in: .whitespaces)) { return n }
        }
        return nil
    }
    static func cfgBool(_ d: [String: Any]?, _ keys: [String]) -> Bool? {
        guard let d else { return nil }
        for k in keys {
            if let v = d[k] as? Bool { return v }
            if let v = d[k] as? Int { return v != 0 }
        }
        return nil
    }
    static func cfgStr(_ d: [String: Any]?, _ keys: [String]) -> String? {
        guard let d else { return nil }
        for k in keys {
            if let v = d[k] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty { return v }
        }
        return nil
    }

    // MARK: Post list
    static func parsePostList(_ html: String) -> [PostSummary] {
        guard let doc = try? SwiftSoup.parse(html) else { return [] }
        var seen = Set<Int>(); var out: [PostSummary] = []
        var hasBlocked = false

        func handle(_ item: Element, titleAnchor: Element) {
            let href = (try? titleAnchor.attr("href")) ?? ""
            guard let pid = postID(from: href), !seen.contains(pid) else { return }
            let title = text(titleAnchor)
            guard title.count >= 2 else { return }
            seen.insert(pid)

            // 作者：.post-author / .info-author a；uid 取作者链接，退到头像外层链接
            let authorEl = sel(item, ".post-author, .info-author a").first
            var author = text(authorEl)
            var authorUID = authorEl.flatMap { uid(from: (try? $0.attr("href")) ?? "") }
            if authorUID == nil {
                for a in sel(item, "a[href*=/space/]") {
                    if let u = uid(from: (try? a.attr("href")) ?? "") {
                        authorUID = u
                        if author.isEmpty { author = text(a) }
                        break
                    }
                }
            }
            // 板块：.post-node / .post-category，退到 /categories/ 或 /go/ 链接
            var cat = firstText(item, [".post-node", ".post-category"])
            if cat.isEmpty { cat = firstText(item, ["a[href*=/categories/]", "a[href*=/go/]"]) }
            // 浏览：.info-views span（title 属性是精确值）；回复：.reply-count / .info-comments-count 最后一个 span
            let viewEl = sel(item, ".info-views span").first
            let views = firstInt(in: ((try? viewEl?.attr("title")) ?? "") ) ?? intFrom(text(viewEl))
            var comments = 0
            if let r = sel(item, ".reply-count").first { comments = intFrom(text(r)) }
            else if let r = sel(item, ".info-comments-count span").last { comments = intFrom(text(r)) }
            // 时间：.last-active / .info-last-comment-time time，退到任意 time
            var time = firstText(item, [".last-active", ".info-last-comment-time time", "time"])
            if time.isEmpty, let t = sel(item, "time").first { time = (try? t.attr("title")) ?? "" }
            // 置顶：标题区 title='置顶' / .pined / use[href=#pin]；锁定：use[href=#lock]，徽章文字是阅读等级
            let titleArea = sel(item, ".post-title").first ?? item
            let titleHTML = (try? titleArea.html()) ?? ""
            let pinned = !sel(titleArea, "[title='置顶'], .pined").isEmpty || titleHTML.contains("#pin")
            // 锁形图标带数字 = 发帖人设置的阅读等级（rank 1–6），显示 Lv.x 徽标；
            // 锁形无数字才是真锁定（已锁定）。私有帖 rank=255，徽章文字可能为「私有」。
            var requiredLevel: Int?
            if titleHTML.contains("#lock") {
                for badge in sel(titleArea, "span, a") where ((try? badge.html()) ?? "").contains("#lock") {
                    let t = text(badge)
                    if t.contains("私有") || t.contains("私密") { requiredLevel = 255 }
                    else { requiredLevel = level(in: t) ?? firstInt(in: t) }
                    break
                }
            }
            if requiredLevel == nil {
                // 兜底：标题区直接出现 Lv.x / 私有徽章文字
                for badge in sel(titleArea, "span") {
                    let t = text(badge)
                    if t == "私有" || t == "私密" { requiredLevel = 255; break }
                    if let v = level(in: t), (1...6).contains(v) { requiredLevel = v; break }
                }
            }
            if let r = requiredLevel, r == 0 { requiredLevel = nil }
            let locked = titleHTML.contains("#lock") && requiredLevel == nil
            // 作者等级只看作者区徽章，避免把阅读等级误当作者 Lv
            var authorLevel: Int?
            let authorArea = sel(item, ".info-author, .post-author").first
            if let authorArea { authorLevel = level(in: text(authorArea)) }

            out.append(PostSummary(id: pid, title: title, author: author, authorUID: authorUID,
                                   avatarURL: avatarSrc(in: item), level: authorLevel,
                                   timeText: englishRelative(time), category: cat,
                                   views: views, comments: comments,
                                   locked: locked, pinned: pinned, requiredLevel: requiredLevel))
        }

        // 标准列表项：article.post-item / li.post-list-item；blocked-post 跳过
        for item in sel(doc, "article.post-item, li.post-list-item") {
            let cls = (try? item.className()) ?? ""
            if cls.split(separator: " ").contains("blocked-post") { hasBlocked = true; continue }
            if let a = sel(item, "a.post-title, .post-title a[href*=/post-]").first { handle(item, titleAnchor: a) }
        }
        // 标准列表命中后不再扫全页链接，避免页脚推广入口混入
        if out.isEmpty && !hasBlocked {
            for a in sel(doc, "a[href*=/post-]") {
                var scope: Element = a
                for _ in 0..<4 { if let p = scope.parent() { scope = p } }
                handle(scope, titleAnchor: a)
            }
        }
        return out
    }

    // MARK: Content blocks from an element
    static func blocks(from el: Element) -> [ContentBlock] {
        var out: [ContentBlock] = []
        func walk(_ node: Element) {
            for child in node.children() {
                let tag = child.tagName().lowercased()
                switch tag {
                case "p", "div", "section", "article":
                    let imgs = sel(child, "img")
                    let own = ((try? child.ownText()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if child.children().isEmpty() || (own.count > 0 && imgs.isEmpty) {
                        let full = text(child)
                        if !full.isEmpty { out.append(ContentBlock(kind: .paragraph, text: full)) }
                    } else { walk(child) }
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    out.append(ContentBlock(kind: .heading(Int(tag.dropFirst()) ?? 2), text: text(child)))
                case "pre":
                    out.append(ContentBlock(kind: .code, text: (try? child.text()) ?? ""))
                case "blockquote":
                    out.append(ContentBlock(kind: .quote, text: text(child)))
                case "img":
                    if let s = imgSrc(child) { out.append(ContentBlock(kind: .image, text: "", imageURL: s)) }
                case "ul", "ol":
                    for li in child.children() { out.append(ContentBlock(kind: .listItem, text: "• " + text(li))) }
                case "table":
                    let rows = sel(child, "tr").map { tr in
                        tr.children().map { text($0) }.joined(separator: " | ")
                    }
                    out.append(ContentBlock(kind: .table, text: rows.joined(separator: "\n")))
                case "hr":
                    out.append(ContentBlock(kind: .divider, text: ""))
                case "a":
                    let t = text(child)
                    if !t.isEmpty { out.append(ContentBlock(kind: .paragraph, text: t, linkURL: try? child.attr("href"))) }
                default:
                    let own = ((try? child.ownText()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !own.isEmpty { out.append(ContentBlock(kind: .paragraph, text: own)) }
                    else if !child.children().isEmpty() { walk(child) }
                }
            }
            if node.children().isEmpty() {
                let t = text(node)
                if !t.isEmpty { out.append(ContentBlock(kind: .paragraph, text: t)) }
            }
        }
        walk(el)
        if out.isEmpty {
            let t = text(el)
            if !t.isEmpty { out.append(ContentBlock(kind: .paragraph, text: t)) }
        }
        let existing = Set(out.compactMap { $0.imageURL })
        for img in sel(el, "img") {
            if let s = imgSrc(img), !existing.contains(s), !s.contains("/avatar/") {
                out.append(ContentBlock(kind: .image, text: "", imageURL: s))
            }
        }
        return out
    }

    // MARK: Post detail
    static func parseDetail(_ html: String, postID: Int, page: Int) -> PostDetail? {
        guard let doc = try? SwiftSoup.parse(html) else { return nil }
        let root = configRoot(doc)
        let postData = root?["postData"] as? [String: Any]
        let cfgComments = (postData?["comments"] as? [[String: Any]]) ?? []
        var cfgByID: [Int: [String: Any]] = [:]
        var cfgByFloor: [Int: [String: Any]] = [:]
        for c in cfgComments {
            if let id = cfgInt(c, ["commentId"]) { cfgByID[id] = c }
            if let f = cfgInt(c, ["floorIndex"]) { cfgByFloor[f] = c }
        }

        var title = firstText(doc.body() ?? doc, [".post-title a.post-title-link", ".post-title h1"])
        if title.isEmpty {
            title = ((try? sel(doc, "meta[property='og:title']").first?.attr("content")) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if title.isEmpty { title = cfgStr(postData, ["title"]) ?? "" }
        if title.isEmpty {
            title = ((try? doc.title()) ?? "").replacingOccurrences(of: " - NodeSeek", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 主楼：.nsk-post > .content-item（不在 ul.comments 内）；评论：.comments > .content-item
        let bodyItem = sel(doc, ".nsk-post .content-item").first {
            !(((try? $0.parent()?.className()) ?? "").contains("comments"))
        } ?? sel(doc, "#nsk-body-left .content-item").first
        let commentItems = sel(doc, ".comments > .content-item")

        func parseItem(_ el: Element, fallbackFloor: Int) -> CommentItem {
            let commentID = Int((try? el.attr("data-comment-id")) ?? "")
            let anchorFloor = Int((try? el.attr("id")) ?? "")
            let cfg = commentID.flatMap { cfgByID[$0] } ?? anchorFloor.flatMap { cfgByFloor[$0] }
            let floor = cfgInt(cfg, ["floorIndex"]) ?? anchorFloor
                ?? firstInt(in: firstText(el, [".floor-link"])) ?? fallbackFloor
            let authorEl = sel(el, ".author-name").first
            var author = text(authorEl)
            // uid 多路提取（任一命中即可，等级补齐和点头像进主页都靠它）：
            // 作者名链接 → 头像链接 → 作者区任意 /space/ 链接 →
            // 头像图 /avatar/{uid}.png → 配置 poster.uid/profile。
            // 上一版只认前两路，真机整页等级全空，说明某一路在
            // WebView 提取的 DOM 里对不上，必须兜底到底。
            var auid = authorEl.flatMap { uid(from: (try? $0.attr("href")) ?? "") }
            if auid == nil, let a = sel(el, ".avatar-wrapper a[href*=/space/]").first {
                auid = uid(from: (try? a.attr("href")) ?? "")
            }
            if auid == nil {
                for a in sel(el, ".nsk-content-meta-info a[href*=/space/], .author-info a[href*=/space/]") {
                    if let u = uid(from: (try? a.attr("href")) ?? "") { auid = u; break }
                }
            }
            if auid == nil, let src = avatarSrc(in: el), let r = src.range(of: "/avatar/") {
                auid = Int(src[r.upperBound...].prefix { $0.isNumber })
            }
            if author.isEmpty {
                author = cfgStr(cfg?["poster"] as? [String: Any],
                                ["name", "member_name", "memberName", "username"]) ?? ""
            }
            if auid == nil {
                let poster = cfg?["poster"] as? [String: Any]
                auid = cfgInt(poster, ["uid", "member_id", "memberID", "id"])
                    ?? cfgStr(poster, ["profile"]).flatMap { uid(from: $0) }
            }
            // 等级：.author-info 的 .nsk-badge/.role-tag 徽章优先；
            // 兜底 __config__ poster 的 rank/level，再兜底按 poster.coin 官网算法算。
            var lv: Int?
            // 徽章对照 NS Connect contentAuthorBadges：
            // .author-info 内的 .nsk-badge / .role-tag，文字形如「Lv3」；
            // 再放宽到 author-info 内任意带 Lv 文字的元素。
            for badge in sel(el, ".author-info .nsk-badge, .author-info .role-tag") {
                if let v = level(in: text(badge)) { lv = v; break }
            }
            if lv == nil {
                for badge in sel(el, ".author-info span, .author-info a") {
                    if let v = level(in: text(badge)) { lv = v; break }
                }
            }
            if lv == nil {
                let poster = cfg?["poster"] as? [String: Any]
                lv = cfgInt(poster, ["rank", "level", "member_rank"])
                    ?? levelFromCoin(cfgInt(poster, ["coin"]))
            }
            let timeEl = sel(el, ".date-created time").first
            var time = text(timeEl)
            if time.isEmpty { time = (try? timeEl?.attr("title")) ?? "" }
            var sig: String?
            for child in el.children() where ((try? child.className()) ?? "").split(separator: " ").contains("signature") {
                sig = text(child); break
            }
            if sig?.isEmpty == true { sig = nil }
            let contentEl = sel(el, "article.post-content, div.post-content").first ?? el
            let blks = blocks(from: contentEl)
            let markdown = cfgStr(cfg, ["markdown"])
            var item = CommentItem(
                id: commentID.map(String.init) ?? "\(postID)-\(floor)-\(auid ?? 0)",
                commentID: commentID, floor: floor, author: author, authorUID: auid,
                avatarURL: avatarSrc(in: el), level: lv,
                timeText: englishRelative(time), blocks: blks, signature: sig,
                rawText: markdown ?? blks.map { $0.text }.joined(separator: "\n"))
            // 反应计数以配置为准：upvoteCount=点赞，likeCount=鸡腿，dislikeCount=反对
            item.likes = cfgInt(cfg, ["upvoteCount"]) ?? 0
            item.chicken = cfgInt(cfg, ["likeCount"]) ?? 0
            item.dislikes = cfgInt(cfg, ["dislikeCount"]) ?? 0
            return item
        }

        var opAuthor = ""; var opUID: Int?; var opAvatar: String?
        var opLevel: Int?; var opTime = ""; var opBlocks: [ContentBlock] = []
        var mainCommentID: Int?
        var rawContent = ""
        var likes = 0, chicken = 0, dislikes = 0
        if let bodyItem {
            let main = parseItem(bodyItem, fallbackFloor: 0)
            opAuthor = main.author; opUID = main.authorUID; opAvatar = main.avatarURL
            opLevel = main.level; opTime = main.timeText; opBlocks = main.blocks
            mainCommentID = main.commentID; rawContent = main.rawText
            likes = main.likes; chicken = main.chicken; dislikes = main.dislikes
        }
        // 后续页没有主楼，楼主身份/等级从 postData.op 取
        if let op = postData?["op"] as? [String: Any] {
            if opUID == nil { opUID = cfgInt(op, ["uid", "member_id", "memberID", "id"]) }
            if opAuthor.isEmpty {
                opAuthor = cfgStr(op, ["name", "member_name", "memberName", "username"]) ?? ""
            }
            if opLevel == nil {
                opLevel = cfgInt(op, ["rank", "level", "member_rank"])
                    ?? levelFromCoin(cfgInt(op, ["coin"]))
            }
        }
        if mainCommentID == nil, let main = cfgByFloor[0] {
            mainCommentID = cfgInt(main, ["commentId"])
        }

        var comments: [CommentItem] = []
        var seenCommentIDs = Set<Int>()
        for (i, el) in commentItems.enumerated() {
            let cls = (try? el.className()) ?? ""
            if cls.split(separator: " ").contains("blocked-comment") { continue }
            let item = parseItem(el, fallbackFloor: (page - 1) * 10 + i + 1)
            // 首页置顶评论会出现副本（同一 data-comment-id 两次），只保留一份
            if let cid = item.commentID {
                if seenCommentIDs.contains(cid) { continue }
                seenCommentIDs.insert(cid)
            }
            if item.floor == 0 && page == 1 { continue } // 主楼不重复进评论列表
            comments.append(item)
        }

        // 总页数：postData.postPageCount 优先，其次分页器链接
        var totalPages = cfgInt(postData, ["postPageCount"]) ?? page
        if totalPages <= page {
            for a in sel(doc, ".post-top-pager a, .post-bottom-pager a, a[href*=/post-\(postID)-]") {
                let href = (try? a.attr("href")) ?? ""
                if let r = href.range(of: "/post-\(postID)-") {
                    totalPages = max(totalPages, Int(href[r.upperBound...].prefix { $0.isNumber }) ?? 0)
                }
            }
        }
        totalPages = max(totalPages, page)
        // 每页 10 楼（主楼 floor 0 在第一页额外占位）：末页可算精确总数
        let totalComments = page >= totalPages
            ? (totalPages - 1) * 10 + comments.count
            : totalPages * 10

        for i in comments.indices where comments[i].authorUID != nil && comments[i].authorUID == opUID {
            comments[i].isOP = true
        }
        // 楼中楼：从原始 Markdown 前导引用/@回复前缀提取目标楼层，挂到父楼 children
        // （主列表仍保持时间顺序，children 供展开查看，与参考项目的楼中楼关系一致）
        var childrenOf: [Int: [CommentItem]] = [:]
        for c in comments {
            for parentFloor in replyTargetFloors(markdown: c.rawText, postID: postID,
                                                 currentFloor: c.floor) {
                childrenOf[parentFloor, default: []].append(c)
            }
        }
        for i in comments.indices {
            comments[i].children = (childrenOf[comments[i].floor] ?? [])
                .map { var copy = $0; copy.children = []; return copy }
        }

        var detail = PostDetail(id: postID, title: title, author: opAuthor, authorUID: opUID,
                                avatarURL: opAvatar, level: opLevel, timeText: opTime,
                                blocks: opBlocks, comments: comments,
                                totalComments: totalComments, page: page, totalPages: totalPages)
        detail.likes = likes; detail.chicken = chicken; detail.dislikes = dislikes
        detail.favorited = cfgBool(postData, ["collected"]) ?? false
        detail.mainCommentID = mainCommentID
        detail.requiredLevel = cfgInt(postData, ["rank"])
        detail.categorySlug = cfgStr(postData, ["category"])
        detail.rawContent = rawContent
        return detail
    }

    /// 提取评论直接回复的目标楼层：前导引用块 `> @用户名 [..](/post-{id}-{page}#{floor})`
    /// 或前导 `@用户名 [..](#{floor})` 前缀。只认同帖、早于本楼的目标。
    static func replyTargetFloors(markdown: String, postID: Int, currentFloor: Int) -> [Int] {
        guard currentFloor > 0 else { return [] }
        var targets: [Int] = []
        let lines = markdown.components(separatedBy: "\n")
        for line in lines.prefix(6) {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix(">") || t.hasPrefix("@") else {
                if t.isEmpty { continue }
                break
            }
            // 链接里的 #楼层
            if let re = try? NSRegularExpression(pattern: "\\]\\((?:[^)]*?/post-\(postID)-\\d+)?#(\\d+)\\)"),
               let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
               let r = Range(m.range(at: 1), in: t),
               let f = Int(t[r]), f > 0, f < currentFloor, !targets.contains(f) {
                targets.append(f)
            }
        }
        return targets
    }

    static func parseCurrentUser(_ html: String) -> NSUser? {
        guard let doc = try? SwiftSoup.parse(html) else { return nil }
        // 对照 NS Connect parseAccount：用户卡片、temp-script、captured-config
        // 三处合并取值。旧实现卡片名字为空/邮箱且有配置就整段放弃、配置里
        // member_name 缺失又返回 nil，于是当前用户永远刷新不出来，只剩缓存里
        // 的「用户{uid}」占位。现在只要拿到 uid 就返回，用户名/等级/鸡腿
        // 缺项由仓库层 getInfo 补齐（与用户主页同一条链路）。
        var uid: Int?
        var name = ""
        var avatar: String?
        // 1) 用户卡片 #nsk-right-panel-container .user-card
        if let card = sel(doc, "#nsk-right-panel-container .user-card, .user-card").first {
            let nameEl = sel(card, "a.Username, a[href*=/space/]").first
            uid = nameEl.flatMap { Self.uid(from: (try? $0.attr("href")) ?? "") }
                ?? sel(card, "a[href*=/space/]").first.flatMap { Self.uid(from: (try? $0.attr("href")) ?? "") }
            // 名字兜底照 NS Connect parseAccountFromUserCard：
            // 用户名节点文字 → title 属性 → 头像 alt
            let candidates = [text(nameEl),
                              ((try? nameEl?.attr("title")) ?? ""),
                              ((try? sel(card, "img").first?.attr("alt")) ?? "")]
            name = candidates.first { !$0.isEmpty && !$0.contains("@") } ?? ""
            avatar = avatarSrc(in: card)
        }
        // 2) 全部配置根的 user{member_id,member_name,rank,coin,stardust,...}
        var cfgUser: [String: Any] = [:]
        for root in configRoots(doc) {
            let u = (["user", "currentUser", "current_user", "member"]
                .compactMap { root[$0] as? [String: Any] }.first) ?? root
            for (k, v) in u where cfgUser[k] == nil { cfgUser[k] = v }
        }
        if uid == nil { uid = cfgInt(cfgUser, ["member_id", "memberID", "uid", "id"]) }
        if name.isEmpty {
            name = cfgStr(cfgUser, ["member_name", "memberName", "name", "username"]) ?? ""
            if name.contains("@") { name = "" }
        }
        guard let uid, uid > 0 else { return nil }
        let coin = cfgInt(cfgUser, ["coin"])
        return NSUser(uid: uid,
                      name: name.isEmpty ? "用户\(uid)" : name,
                      avatarURL: avatar ?? cfgStr(cfgUser, ["avatar"]) ?? "/avatar/\(uid).png",
                      level: cfgInt(cfgUser, ["rank", "level"]) ?? levelFromCoin(coin),
                      coin: coin, stardust: cfgInt(cfgUser, ["stardust"]),
                      postCount: cfgInt(cfgUser, ["nPost"]),
                      commentCount: cfgInt(cfgUser, ["nComment"]),
                      follows: cfgInt(cfgUser, ["follows"]), fans: cfgInt(cfgUser, ["fans"]),
                      bio: cfgStr(cfgUser, ["bio"]),
                      joinedDays: joinedDays(fromCreatedAt: cfgStr(cfgUser, ["created_at", "createdAt"])))
    }

    static func isLoggedInPage(_ html: String) -> Bool {
        if parseCurrentUser(html) != nil { return true }
        // 游客页有 signIn.html 登录入口且无用户卡片；两者同时满足才判游客，
        // 避免维护页/异常页被误判为登录过期。
        let guest = (html.contains("signIn.html") || html.contains("signIn"))
            && !html.contains("usercard-me") && !html.contains("user-card")
        if guest { return false }
        return html.contains("usercard-me")
    }

    /// 首页轮播/置顶：__config__.rotateTopics（官网轮播帖）+ 列表置顶帖合并，
    /// 轮播在前、去重。rotateTopics 字段形态按站点配置推定并做多键兜底。
    static func parseRotateTopics(_ html: String) -> [PostSummary] {
        guard let doc = try? SwiftSoup.parse(html), let root = configRoot(doc) else { return [] }
        let raw = (root["rotateTopics"] as? [[String: Any]])
            ?? (root["rotate_topics"] as? [[String: Any]]) ?? []
        var seen = Set<Int>(); var out: [PostSummary] = []
        for item in raw {
            let post = (item["post"] as? [String: Any]) ?? item
            guard let pid = cfgInt(post, ["post_id", "postId", "id", "topic_id", "topicId"]),
                  pid > 0, !seen.contains(pid),
                  let title = cfgStr(post, ["title", "post_title", "subject"]) else { continue }
            seen.insert(pid)
            let uid = cfgInt(post, ["author_id", "authorId", "member_id", "uid", "poster_id"])
            out.append(PostSummary(
                id: pid, title: title,
                author: cfgStr(post, ["author", "author_name", "member_name", "username", "poster"]) ?? "",
                authorUID: uid,
                avatarURL: cfgStr(post, ["avatar", "author_avatar"]) ?? uid.map { "/avatar/\($0).png" },
                level: nil, timeText: "", category: cfgStr(post, ["category", "category_name", "node"]) ?? "",
                views: cfgInt(post, ["views", "view_count", "nView"]) ?? 0,
                comments: cfgInt(post, ["comments", "comment_count", "nComment", "reply_count"]) ?? 0,
                pinned: true, requiredLevel: cfgInt(post, ["rank"])))
        }
        return out
    }

    static func parseUserPage(_ html: String, uid: Int) -> NSUser {
        guard let doc = try? SwiftSoup.parse(html) else { return NSUser(uid: uid, name: "用户\(uid)") }
        var name = firstText(doc.body() ?? doc, ["h1", ".username"])
        if name.isEmpty {
            name = ((try? doc.title()) ?? "").replacingOccurrences(of: " - NodeSeek", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let textAll = text(doc.body())
        var sig: String?
        if let s = sel(doc, ".signature, [class*=signature]").first {
            sig = text(s); if sig?.isEmpty == true { sig = nil }
        }
        var bio: String?
        for css in [".bio", "[class*=bio]", ".readme", "[class*=readme]"] {
            if let el = sel(doc, css).first {
                let t = text(el)
                if !t.isEmpty { bio = t; break }
            }
        }
        var joined: Int?
        if let re = try? NSRegularExpression(pattern: #"加入\s*(\d+)\s*天"#),
           let m = re.firstMatch(in: textAll, range: NSRange(textAll.startIndex..., in: textAll)),
           let r = Range(m.range(at: 1), in: textAll) { joined = Int(textAll[r]) }
        return NSUser(uid: uid, name: sanitizedDisplayName(name, uid: uid),
                      avatarURL: avatarSrc(in: doc.body() ?? doc),
                      level: level(in: textAll), signature: sig,
                      following: textAll.contains("已关注") || textAll.contains("取消关注"),
                      bio: bio, joinedDays: joined)
    }
}
