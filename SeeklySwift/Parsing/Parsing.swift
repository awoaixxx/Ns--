import Foundation
import SwiftSoup

enum HTMLParse {
    static func intFrom(_ s: String) -> Int {
        let t = s.lowercased().replacingOccurrences(of: ",", with: "")
        if t.contains("k"), let v = Double(t.filter { $0.isNumber || $0 == "." }) { return Int(v * 1000) }
        return Int(t.filter { $0.isNumber }) ?? 0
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
        for attr in ["src", "data-src", "data-original"] {
            if let v = try? el.attr(attr), !v.isEmpty, !v.hasPrefix("data:") { return v }
        }
        if let ss = try? el.attr("srcset"), !ss.isEmpty {
            return ss.split(separator: ",").first?.split(separator: " ").first.map(String.init)
        }
        return nil
    }
    static func level(in text: String) -> Int? {
        // "Lv.3" / "Lv 4" / "等级 3"
        let patterns = ["Lv\\.?\\s*(\\d+)", "等级\\s*(\\d+)"]
        for p in patterns {
            if let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
               let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let r = Range(m.range(at: 1), in: text) { return Int(text[r]) }
        }
        return nil
    }

    // MARK: Post list
    static func parsePostList(_ html: String) -> [PostSummary] {
        guard let doc = try? SwiftSoup.parse(html) else { return [] }
        var seen = Set<Int>(); var out: [PostSummary] = []
        // Prefer list item containers; fall back to anchors.
        let containers = (try? doc.select("li.post-list-item, .post-list-item, ul.post-list li, .topic-list li, li[class*=post]"))?.array() ?? []
        func handle(_ scope: Element, anchor: Element) {
            guard let href = try? anchor.attr("href"), let pid = postID(from: href), !seen.contains(pid) else { return }
            let title = ((try? anchor.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard title.count >= 2 else { return }
            seen.insert(pid)
            let scopeText = (try? scope.text()) ?? ""
            var author = ""; var authorUID: Int?; var avatar: String?
            if let a = try? scope.select("a[href*=/space/]").first() {
                authorUID = uid(from: (try? a.attr("href")) ?? "")
                author = ((try? a.text()) ?? "").trimmingCharacters(in: .whitespaces)
            }
            if let img = try? scope.select("img").first() { avatar = imgSrc(img) }
            // meta pieces split by ·
            var time = ""; var cat = ""
            let metaEls = (try? scope.select(".post-meta, .meta, [class*=meta]"))?.array() ?? []
            let metaText = metaEls.first.flatMap { try? $0.text() } ?? ""
            let parts = metaText.split(separator: "·").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count >= 2 { time = parts[1] }
            if parts.count >= 3 { cat = parts[2] }
            if cat.isEmpty, let c = try? scope.select("a[href*=/categories/]").first() { cat = (try? c.text()) ?? "" }
            if time.isEmpty {
                // find relative time pattern in scope text
                if let re = try? NSRegularExpression(pattern: "(刚刚|\\d+\\s*(秒|分钟|小时|天|月|年)前|\\d{4}-\\d{2}-\\d{2})"),
                   let m = re.firstMatch(in: scopeText, range: NSRange(scopeText.startIndex..., in: scopeText)),
                   let r = Range(m.range, in: scopeText) { time = String(scopeText[r]) }
            }
            if author.isEmpty, let first = parts.first { author = first }
            var views = 0, comments = 0
            let nums = (try? scope.select(".post-count, [class*=count], [class*=stat]"))?.array() ?? []
            let numTexts = nums.compactMap { try? $0.text() }.filter { !$0.isEmpty }
            if numTexts.count >= 2 { views = intFrom(numTexts[0]); comments = intFrom(numTexts[1]) }
            else if numTexts.count == 1 { comments = intFrom(numTexts[0]) }
            let locked = scopeText.contains("已锁定") || scopeText.lowercased().contains("locked")
            let pinned = scopeText.contains("置顶") || ((try? scope.className()) ?? "").contains("pinned")
                || ((try? scope.select("[class*=pinned], [class*=sticky], .bookmark").first()) != nil)
            out.append(PostSummary(id: pid, title: title, author: author, authorUID: authorUID,
                                   avatarURL: avatar, level: level(in: scopeText), timeText: time,
                                   category: cat, views: views, comments: comments,
                                   locked: locked, pinned: pinned))
        }
        if !containers.isEmpty {
            for c in containers {
                if let a = try? c.select("a[href*=/post-]").first() { handle(c, anchor: a) }
            }
        }
        if out.isEmpty {
            for a in (try? doc.select("a[href*=/post-]"))?.array() ?? [] {
                var scope: Element = a
                for _ in 0..<4 { if let p = scope.parent() { scope = p } }
                handle(scope, anchor: a)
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
                    let imgs = (try? child.select("img"))?.array() ?? []
                    let text = ((try? child.ownText()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if child.children().isEmpty() || (text.count > 0 && imgs.isEmpty) {
                        let full = ((try? child.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !full.isEmpty { out.append(ContentBlock(kind: .paragraph, text: full)) }
                    } else { walk(child) }
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    let lvl = Int(tag.dropFirst()) ?? 2
                    out.append(ContentBlock(kind: .heading(lvl), text: (try? child.text()) ?? ""))
                case "pre":
                    out.append(ContentBlock(kind: .code, text: (try? child.text()) ?? ""))
                case "blockquote":
                    out.append(ContentBlock(kind: .quote, text: (try? child.text()) ?? ""))
                case "img":
                    if let s = imgSrc(child) { out.append(ContentBlock(kind: .image, text: "", imageURL: s)) }
                case "ul", "ol":
                    for li in child.children() { out.append(ContentBlock(kind: .listItem, text: "• " + ((try? li.text()) ?? ""))) }
                case "table":
                    var rows: [String] = []
                    for tr in (try? child.select("tr"))?.array() ?? [] {
                        let cells = tr.children().map { (try? $0.text()) ?? "" }
                        rows.append(cells.joined(separator: " | "))
                    }
                    out.append(ContentBlock(kind: .table, text: rows.joined(separator: "\n")))
                case "hr":
                    out.append(ContentBlock(kind: .divider, text: ""))
                case "a":
                    let t = ((try? child.text()) ?? "").trimmingCharacters(in: .whitespaces)
                    if !t.isEmpty { out.append(ContentBlock(kind: .paragraph, text: t, linkURL: try? child.attr("href"))) }
                default:
                    let t = ((try? child.ownText()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { out.append(ContentBlock(kind: .paragraph, text: t)) }
                    else if !child.children().isEmpty() { walk(child) }
                }
            }
            // images directly under node not wrapped
            if node.children().isEmpty() {
                let t = ((try? node.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append(ContentBlock(kind: .paragraph, text: t)) }
            }
        }
        // standalone images inside paragraphs
        walk(el)
        if out.isEmpty {
            let t = ((try? el.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { out.append(ContentBlock(kind: .paragraph, text: t)) }
        }
        // append images that walk missed (img inside p with text)
        let existing = Set(out.compactMap { $0.imageURL })
        for img in (try? el.select("img"))?.array() ?? [] {
            if let s = imgSrc(img), !existing.contains(s), !s.contains("/avatar/") {
                out.append(ContentBlock(kind: .image, text: "", imageURL: s))
            }
        }
        return out
    }

    // MARK: Post detail
    static func parseDetail(_ html: String, postID: Int, page: Int) -> PostDetail? {
        guard let doc = try? SwiftSoup.parse(html) else { return nil }
        let title = ((try? doc.select("h1").first()?.text()) ?? (try? doc.title()) ?? "")
            .replacingOccurrences(of: " - NodeSeek", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        // comment containers
        var containers = (try? doc.select(".comment-item, li.comment, [class*=comment-item], .floor-item, [id^=comment-]"))?.array() ?? []
        if containers.isEmpty {
            containers = (try? doc.select("[class*=floor]"))?.array() ?? []
        }
        var comments: [CommentItem] = []
        var opAuthor = ""; var opUID: Int?; var opAvatar: String?; var opLevel: Int?; var opTime = ""
        var opBlocks: [ContentBlock] = []

        func parseOne(_ el: Element, floor: Int) -> CommentItem {
            let text = (try? el.text()) ?? ""
            var author = ""; var auid: Int?; var avatar: String?
            if let a = try? el.select("a[href*=/space/]").first() {
                auid = uid(from: (try? a.attr("href")) ?? "")
                author = ((try? a.text()) ?? "").trimmingCharacters(in: .whitespaces)
            }
            if let img = try? el.select("img").first() { avatar = imgSrc(img) }
            let contentEl = (try? el.select(".comment-content, .post-content, .content, [class*=content]").first()) ?? el
            var sig: String?
            if let s = try? el.select("[class*=signature], .sig").first() {
                sig = ((try? s.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if sig?.isEmpty == true { sig = nil }
            }
            var time = ""
            if let t = try? el.select("time").first() {
                time = (try? t.attr("datetime")) ?? ""
                if time.isEmpty { time = (try? t.text()) ?? "" }
            }
            if time.isEmpty, let re = try? NSRegularExpression(pattern: "(刚刚|\\d+\\s*(秒|分钟|小时|天)前|\\d{4}-\\d{2}-\\d{2}[ T]\\d{2}:\\d{2})"),
               let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
               let r = Range(m.range, in: text) { time = String(text[r]) }
            let blks = blocks(from: contentEl)
            return CommentItem(id: "\(postID)-\(floor)-\(auid ?? 0)", floor: floor, author: author,
                               authorUID: auid, avatarURL: avatar, level: level(in: text),
                               timeText: englishRelative(time), blocks: blks, signature: sig,
                               rawText: blks.map { $0.text }.joined(separator: "\n"))
        }

        if !containers.isEmpty {
            for (i, c) in containers.enumerated() {
                let item = parseOne(c, floor: i)
                if i == 0 && page == 1 {
                    opAuthor = item.author; opUID = item.authorUID; opAvatar = item.avatarURL
                    opLevel = item.level; opTime = item.timeText; opBlocks = item.blocks
                } else {
                    var it = item; it.floor = comments.count + 1 + (page - 1) * 10
                    it.id = "\(postID)-\(it.floor)-\(it.authorUID ?? 0)"
                    comments.append(it)
                }
            }
        }
        if opBlocks.isEmpty {
            if let body = try? doc.select(".post-content, article, .topic-content").first() {
                opBlocks = blocks(from: body)
            }
            if let a = try? doc.select("a[href*=/space/]").first() {
                opUID = uid(from: (try? a.attr("href")) ?? ""); opAuthor = (try? a.text()) ?? ""
            }
        }
        // total pages / comments from pagination text
        var totalPages = page
        for a in (try? doc.select("a[href*=/post-]"))?.array() ?? [] {
            let href = (try? a.attr("href")) ?? ""
            if let r = href.range(of: "/post-\(postID)-") {
                let n = Int(href[r.upperBound...].prefix { $0.isNumber }) ?? 0
                totalPages = max(totalPages, n)
            }
        }
        var totalComments = comments.count
        let docText = (try? doc.body()?.text()) ?? ""
        if let re = try? NSRegularExpression(pattern: "(\\d+)\\s*(条回复|回复|comments)"),
           let m = re.firstMatch(in: docText, range: NSRange(docText.startIndex..., in: docText)),
           let r = Range(m.range(at: 1), in: docText) { totalComments = Int(docText[r]) ?? totalComments }
        if totalPages == page && totalComments > comments.count && comments.count > 0 {
            totalPages = max(page, Int(ceil(Double(totalComments) / Double(max(comments.count, 1)))))
        }
        for i in comments.indices where comments[i].authorUID != nil && comments[i].authorUID == opUID {
            comments[i].isOP = true
        }
        return PostDetail(id: postID, title: title, author: opAuthor, authorUID: opUID,
                          avatarURL: opAvatar, level: opLevel, timeText: opTime, blocks: opBlocks,
                          comments: comments, totalComments: totalComments, page: page, totalPages: totalPages)
    }

    static func parseCurrentUser(_ html: String) -> NSUser? {
        guard let doc = try? SwiftSoup.parse(html) else { return nil }
        // header user link usually /space/{uid} with avatar img
        for a in (try? doc.select("a[href*=/space/]"))?.array() ?? [] {
            let href = (try? a.attr("href")) ?? ""
            guard let uid = uid(from: href) else { continue }
            let cls = ((try? a.className()) ?? "") + ((try? a.parent()?.className()) ?? "")
            let hasImg = (try? a.select("img").first()) != nil
            if cls.contains("user") || cls.contains("avatar") || cls.contains("profile") || hasImg {
                let name = ((try? a.text()) ?? "").trimmingCharacters(in: .whitespaces)
                let avatar = (try? a.select("img").first()).flatMap { imgSrc($0) }
                if !name.isEmpty || avatar != nil {
                    return NSUser(uid: uid, name: name.isEmpty ? "用户\(uid)" : name, avatarURL: avatar,
                                  level: level(in: (try? doc.body()?.text()) ?? ""))
                }
            }
        }
        return nil
    }

    static func isLoggedInPage(_ html: String) -> Bool {
        let h = html.lowercased()
        if h.contains("/signout") || h.contains("退出登录") || h.contains("logout") { return true }
        return parseCurrentUser(html) != nil && !h.contains("/signin")
    }

    static func parseUserPage(_ html: String, uid: Int) -> NSUser {
        guard let doc = try? SwiftSoup.parse(html) else { return NSUser(uid: uid, name: "用户\(uid)") }
        var name = ""
        if let h = try? doc.select("h1, .username, [class*=user-name]").first() { name = (try? h.text()) ?? "" }
        if name.isEmpty { name = ((try? doc.title()) ?? "").replacingOccurrences(of: " - NodeSeek", with: "") }
        var avatar: String?
        if let img = try? doc.select("img[src*=/avatar/], .avatar img, img.avatar").first() { avatar = imgSrc(img) }
        let text = (try? doc.body()?.text()) ?? ""
        var sig: String?
        if let s = try? doc.select("[class*=signature], .sig, [class*=bio]").first() {
            sig = ((try? s.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return NSUser(uid: uid, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                      avatarURL: avatar, level: level(in: text), signature: sig,
                      following: text.contains("已关注") || text.contains("取消关注"))
    }
}
