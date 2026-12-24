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
            if s.isEmpty { return nil }
            let low = s.lowercased()
            if low.hasPrefix("data:") {
                // 过滤极短的 1x1 占位 data URI，保留真实内联 base64 图片
                return (low.hasPrefix("data:image/") && s.count > 120) ? s : nil
            }
            // 仅文件名本身是占位图才忽略，不误杀路径含
            // loading/placeholder 字样的图床/表情包（1.5）。
            if let last = low.split(separator: "/").last {
                if last.hasPrefix("placeholder.") || last.hasPrefix("loading.")
                    || last.hasPrefix("blank.") {
                    return nil
                }
            }
            return s
        }
        // Lazy-loaded imgs keep the real URL in data-src; src may be a
        // placeholder. Prefer a real data-src, then src, then srcset.
        // source 元素的 srcset 同样走下方兜底。
        for attr in ["data-src", "data-original", "data-lazy-src", "data-url", "src"] {
            if let v = try? el.attr(attr), let s = clean(v) { return s }
        }
        if let ss = try? el.attr("srcset"), !ss.isEmpty {
            return ss.split(separator: ",").first?.split(separator: " ").first.flatMap { clean(String($0)) }
        }
        return nil
    }
    /// 仅判断是否为 NodeSeek 站内用户头像路径，避免误杀第三方
    /// 图床里含 /avatar/ 的表情或图片（1.5）。
    private static func isSiteAvatarURL(_ src: String) -> Bool {
        let low = src.lowercased()
        if low.hasPrefix("/avatar/") { return true }
        if let u = URL(string: src), let host = u.host,
           NSConfig.isNodeSeekDomain(host),
           u.path.lowercased().hasPrefix("/avatar/") {
            return true
        }
        return false
    }
    /// 表情/贴纸图判定，照 NS Connect StickerImageRules +
    /// DetailImageLayout：URL 含 /static/image/sticker/ 或 /sticker/
    /// 即表情图，固定高 65pt；另认 img 的 emoji/sticker class 和
    /// width/height 小尺寸属性（网页行内小图）。
    static func isSticker(_ el: Element, src: String) -> Bool {
        let low = src.lowercased()
        if low.contains("/static/image/sticker/") || low.contains("/sticker/")
            || low.contains("/emoji/") { return true }
        let cls = ((try? el.className()) ?? "").lowercased()
        if cls.contains("emoji") || cls.contains("sticker") { return true }
        let w = Double((try? el.attr("width")) ?? "")
        let h = Double((try? el.attr("height")) ?? "")
        if let w, w > 0, w <= 120, (h ?? 0) <= 120 { return true }
        if let h, h > 0, h <= 80, (w ?? 0) <= 160 { return true }
        return false
    }
    /// 开奖页中奖名单。原站 /lucky 是 JS 渲染，结果区结构为
    /// .board > h1「中奖名单」+ .rank-row（.draw-number 序号、
    /// img.avatar、.member-name > a[href=/space/{uid}] + span 标注
    /// 如（重复）/（不符合条件）、.coins「N楼」）；未到开奖时间
    /// 显示 .not-revealed。类名对照 SeekFlow（Apache-2.0）对原站
    /// lucky 页的样式选择器与真实开奖帖页面文本核对。返回 nil
    /// 表示页面还没出结果（未到时间/仍在加载），空数组不返回。
    static func lotteryWinners(_ html: String) -> [LotteryWinner]? {
        guard let doc = try? SwiftSoup.parse(html) else { return nil }
        let rows = sel(doc, ".rank-row")
        guard !rows.isEmpty else { return nil }
        var out: [LotteryWinner] = []
        for (i, row) in rows.enumerated() {
            let link = sel(row, ".member-name a").first
                ?? sel(row, "a[href*=/space/]").first
                ?? sel(row, "a").first
            // 无链接时退回 .member-name 文本（去掉标注括号部分）
            var name = text(link)
            if name.isEmpty {
                name = text(sel(row, ".member-name").first)
                    .components(separatedBy: CharacterSet(charactersIn: "（("))
                    .first?.trimmingCharacters(in: .whitespaces) ?? ""
            }
            guard !name.isEmpty else { continue }
            let href = (try? link?.attr("href")) ?? ""
            var noteRaw = text(sel(row, ".member-name span").first)
            if noteRaw.isEmpty {
                noteRaw = sel(row, "span").map { text($0) }
                    .first { $0.contains("重复") || $0.contains("不符合") } ?? ""
            }
            noteRaw = noteRaw
                .trimmingCharacters(in: CharacterSet(charactersIn: "（）() "))
            let rowText = (try? row.text()) ?? ""
            let floor = firstInt(in: text(sel(row, ".coins").first))
                ?? rowText.range(of: #"(\d+)\s*楼"#, options: .regularExpression)
                    .flatMap { firstInt(in: String(rowText[$0])) }
            out.append(LotteryWinner(
                rank: firstInt(in: text(sel(row, ".draw-number").first)) ?? (i + 1),
                uid: uid(from: href),
                name: name,
                avatarURL: imgSrc(sel(row, "img.avatar").first ?? sel(row, "img").first),
                floor: floor,
                note: noteRaw.isEmpty ? nil : noteRaw))
        }
        return out.isEmpty ? nil : out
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
    /// 内联文本保留链接与行内格式（1.1 全量补齐）：<a> 转 Markdown
    /// 链接，删除线/加粗/斜体转回 Markdown 标记，下划线/高亮保留
    /// <u>/<mark> 交渲染层还原，<kbd> 按行内代码，上下标转 Unicode。
    /// @链接保留为 [/space/{uid}] 形态，渲染层统一拦截站内链接。
    /// 将内联文本安全包裹在 Markdown 标记内（如 ~~、**、*）：
    /// 1) 首尾空白移到标记外侧，避免 CommonMark 紧贴空格渲染失效；
    /// 2) 含换行时按行逐段包裹非空行，避免跨行失效。
    private static func wrapInlineMarkdown(_ text: String, marker: String) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { lineSub -> String in
                let line = String(lineSub)
                let core = line.trimmingCharacters(in: .whitespaces)
                guard !core.isEmpty else { return line }
                let leadingCount = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                let trailingCount = line.reversed().prefix(while: { $0 == " " || $0 == "\t" }).count
                let leading = String(line.prefix(leadingCount))
                let trailing = trailingCount > 0 ? String(line.suffix(trailingCount)) : ""
                return "\(leading)\(marker)\(core)\(marker)\(trailing)"
            }
            .joined(separator: "\n")
    }

    private static func wrapInlineHTMLTag(_ text: String, tag: String) -> String {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return text
        }
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { lineSub -> String in
                let line = String(lineSub)
                let core = line.trimmingCharacters(in: .whitespaces)
                guard !core.isEmpty else { return line }
                let leadingCount = line.prefix(while: { $0 == " " || $0 == "\t" }).count
                let trailingCount = line.reversed().prefix(while: { $0 == " " || $0 == "\t" }).count
                let leading = String(line.prefix(leadingCount))
                let trailing = trailingCount > 0 ? String(line.suffix(trailingCount)) : ""
                return "\(leading)<\(tag)>\(core)</\(tag)>\(trailing)"
            }
            .joined(separator: "\n")
    }

    private static func mapSuperSub(_ text: String, superscript: Bool) -> String {
        let supMap: [Character: Character] = [
            "0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴",
            "5": "⁵", "6": "⁶", "7": "⁷", "8": "⁸", "9": "⁹",
            "+": "⁺", "-": "⁻", "=": "⁼", "(": "⁽", ")": "⁾", "n": "ⁿ"
        ]
        let subMap: [Character: Character] = [
            "0": "₀", "1": "₁", "2": "₂", "3": "₃", "4": "₄",
            "5": "₅", "6": "₆", "7": "₇", "8": "₈", "9": "₉",
            "+": "₊", "-": "₋", "=": "₌", "(": "₍", ")": "₎"
        ]
        let table = superscript ? supMap : subMap
        return String(text.map { table[$0] ?? $0 })
    }

    private static func wrapInlineCode(_ raw: String) -> String {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return "" }
        if t.contains("`") {
            let pad = (t.hasPrefix("`") || t.hasSuffix("`")) ? " " : ""
            return "``\(pad)\(t)\(pad)``"
        }
        return "`\(t)`"
    }

    static func inlineText(_ el: Element?) -> String {
        guard let el else { return "" }
        func walk(_ node: Node) -> String {
            if let t = node as? TextNode {
                // HTML 源码折行不是语义换行，折为空格；真正换行只由 <br> 产生，
                // 避免服务端输出 <br>\n 时被拼成双空行 \n\n。
                return t.getWholeText()
                    .replacingOccurrences(of: #"[\r\n]+"#, with: " ",
                                          options: .regularExpression)
            }
            guard let e = node as? Element else { return "" }
            let tag = e.tagName().lowercased()
            if tag == "br" { return "\n" }
            if tag == "img" || tag == "script" || tag == "style" || tag == "input" { return "" }

            // <code> / <kbd> 内部按纯代码文本提取，避免内部字符被误当 Markdown
            if tag == "code" || tag == "kbd" {
                let codeRaw = (try? e.text()) ?? ""
                return wrapInlineCode(codeRaw)
            }

            var out = e.getChildNodes().map(walk).joined()

            switch tag {
            case "a":
                let href = ((try? e.attr("href")) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let label = out.trimmingCharacters(in: .whitespacesAndNewlines)
                if !href.isEmpty, !label.isEmpty,
                   !href.hasPrefix("javascript:"), href != "#" {
                    let safe = href.replacingOccurrences(of: " ", with: "%20")
                        .replacingOccurrences(of: ")", with: "%29")
                    return "[\(label)](\(safe))"
                }
                return out
            case "del", "s", "strike":
                out = wrapInlineMarkdown(out, marker: "~~")
            case "strong", "b":
                out = wrapInlineMarkdown(out, marker: "**")
            case "em", "i":
                out = wrapInlineMarkdown(out, marker: "*")
            case "u", "ins":
                out = wrapInlineHTMLTag(out, tag: "u")
            case "mark":
                out = wrapInlineHTMLTag(out, tag: "mark")
            case "sup":
                out = mapSuperSub(out, superscript: true)
            case "sub":
                out = mapSuperSub(out, superscript: false)
            default:
                // 兼容富文本粘贴产生的 inline style
                //（如 <span style="text-decoration: line-through">）
                let style = ((try? e.attr("style")) ?? "").lowercased()
                if !style.isEmpty {
                    if style.contains("line-through") {
                        out = wrapInlineMarkdown(out, marker: "~~")
                    }
                    if style.contains("underline") {
                        out = wrapInlineHTMLTag(out, tag: "u")
                    }
                    if style.contains("font-weight") &&
                        (style.contains("bold") || style.contains("600") || style.contains("700")) {
                        out = wrapInlineMarkdown(out, marker: "**")
                    }
                    if style.contains("font-style") && style.contains("italic") {
                        out = wrapInlineMarkdown(out, marker: "*")
                    }
                }
            }
            return out
        }
        let raw = el.getChildNodes().map(walk).joined()
        return raw
            .replacingOccurrences(of: #"[ \t]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[ \t]*\n[ \t]*"#, with: "\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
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
    /// script 内容在 SwiftSoup 里是 DataNode，el.text() 恒返回 ""，
    /// 必须 el.data() 才能读到 temp-script/captured-config 的 JSON
    /// （1.1.22 根因：计数全 0、rotateTopics 全丢、横幅消失）。
    private static func scriptBody(_ el: Element?) -> String {
        guard let el else { return "" }
        let raw = el.data().trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty { return raw }
        return text(el)
    }

    static func configRoots(_ doc: Document) -> [[String: Any]] {
        var roots: [[String: Any]] = []
        let payload = scriptBody(sel(doc, "script#temp-script").first)
        if !payload.isEmpty,
           let data = Data(base64Encoded: payload, options: [.ignoreUnknownCharacters]),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            roots.append(root)
        }
        let payload2 = scriptBody(sel(doc, "script#nodeseek-captured-config").first)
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

    /// 提取时间元素：优先解析 datetime / title 属性中的绝对时间戳，
    /// 避免服务端/CDN/WebView 缓存页面内的静态相对文案（如 "3min ago"）
    /// 导致刷新后时间停滞；属性缺失或不可解析时再回退元素文本。
    private static func bestTimeInfo(in item: Element, selectors: [String]) -> (raw: String, date: Date?) {
        for q in selectors {
            if let el = sel(item, q).first {
                for attr in ["datetime", "title"] {
                    let v = ((try? el.attr(attr)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty, let d = parseAbsoluteNSDate(v) {
                        return (v, d)
                    }
                }
                let t = text(el)
                if !t.isEmpty {
                    return (t, parseAbsoluteNSDate(t))
                }
                for attr in ["title", "datetime"] {
                    let v = ((try? el.attr(attr)) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !v.isEmpty { return (v, nil) }
                }
            }
        }
        return ("", nil)
    }

    // MARK: Post list
    static func parsePostList(_ html: String,
                              allowFallbackLinks: Bool = true) -> [PostSummary] {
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
            // 时间：优先取 datetime/title 绝对时间戳，避免静态相对文案停滞；退到元素文本
            let timeInfo = bestTimeInfo(in: item, selectors: [
                ".last-active", ".info-last-comment-time time", ".info-last-comment-time", "time"
            ])
            let timeText = timeInfo.date.map { relativeEnglish(from: $0) } ?? englishRelative(timeInfo.raw)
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
                                   timeText: timeText, category: cat,
                                   views: views, comments: comments,
                                   locked: locked, pinned: pinned, requiredLevel: requiredLevel,
                                   createdAt: timeInfo.date))
        }

        // 标准列表项：article.post-item / li.post-list-item；blocked-post 跳过
        for item in sel(doc, "article.post-item, li.post-list-item") {
            let cls = (try? item.className()) ?? ""
            if cls.split(separator: " ").contains("blocked-post") { hasBlocked = true; continue }
            if let a = sel(item, "a.post-title, .post-title a[href*=/post-]").first { handle(item, titleAnchor: a) }
        }
        // 仅允许兜底、非空列表容器、未命中标准项时扫正文链接；
        // 搜索页 allowFallbackLinks=false，无结果严格返回 []，
        // 页脚「广告合作 / Premium Provider / 商家申请规则」
        // 不再冒充搜索结果。兜底时也排除页眉/页脚/导航/侧栏。
        let hasPostListContainer =
            !sel(doc, "ul.post-list, .post-list, .search-results").isEmpty
        if allowFallbackLinks && out.isEmpty && !hasBlocked
            && !hasPostListContainer {
            for a in sel(doc, "a[href*=/post-]") {
                if isInsideChromeOrFooter(a) { continue }
                var scope: Element = a
                for _ in 0..<4 { if let p = scope.parent() { scope = p } }
                handle(scope, titleAnchor: a)
            }
        }
        return out
    }

    /// 节点是否位于页眉/页脚/导航/侧栏内（推广/规则链接区）。
    private static func isInsideChromeOrFooter(_ el: Element) -> Bool {
        var cur: Element? = el
        while let node = cur {
            let tag = node.tagName().lowercased()
            if tag == "footer" || tag == "header"
                || tag == "nav" || tag == "aside" {
                return true
            }
            let cls = ((try? node.className()) ?? "").lowercased()
            if cls.contains("footer") || cls.contains("sidebar")
                || cls.contains("side-bar") || cls.contains("nsk-head")
                || cls.contains("promot") {
                return true
            }
            cur = node.parent()
        }
        return false
    }

    // MARK: Content blocks from an element
    static func blocks(from el: Element) -> [ContentBlock] {
        var out: [ContentBlock] = []
        // @提及：HTML 里 @用户名 是指向 /space/{uid} 的链接，提取 name→uid；
        // 纯文本 @名字 由渲染层按名解析。代码块不提取。
        func mentions(in el: Element) -> [Mention] {
            var seen = Set<String>(); var ms: [Mention] = []
            for a in sel(el, "a[href*=/space/]") {
                let href = (try? a.attr("href")) ?? ""
                guard let m = href.range(of: #"/space/(\d+)"#, options: .regularExpression),
                      let uid = Int(href[m].dropFirst(7)) else { continue }
                var name = text(a)
                if name.hasPrefix("@") { name = String(name.dropFirst()) }
                name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, seen.insert(name.lowercased()).inserted else { continue }
                ms.append(Mention(name: name, uid: uid))
            }
            return ms
        }
        func add(_ kind: ContentBlock.Kind, _ text: String, from el: Element? = nil,
                 imageURL: String? = nil, linkURL: String? = nil) {
            let ms: [Mention]
            switch kind {
            case .code, .ansiCode, .table, .tabs, .vote: ms = []
            default: ms = el.map { mentions(in: $0) } ?? []
            }
            // 帖子内嵌投票 nsapp://vote?id=N（裸文本与 Markdown
            // 链接两种写法）：从段落中拆出独立 .vote 块渲染投票
            // 卡片，前后普通文字保留为段落（1.6）。
            if case .paragraph = kind, text.lowercased().contains("nsapp://vote") {
                let pattern = #"(?:\[[^\]]*\]\(\s*nsapp://vote\?id=(\d+)[^)]*\)|nsapp://vote\?id=(\d+))"#
                if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                    let ns = text as NSString
                    let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
                    if !matches.isEmpty {
                        var cursor = 0
                        for m in matches {
                            if m.range.location > cursor {
                                let before = ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                if !before.isEmpty {
                                    out.append(ContentBlock(kind: .paragraph, text: before,
                                                            imageURL: imageURL, linkURL: linkURL, mentions: ms))
                                }
                            }
                            let idRange = m.range(at: 1).location != NSNotFound ? m.range(at: 1) : m.range(at: 2)
                            if idRange.location != NSNotFound,
                               let voteID = Int(ns.substring(with: idRange)), voteID > 0 {
                                out.append(ContentBlock(kind: .vote(voteID),
                                                        text: "nsapp://vote?id=\(voteID)"))
                            }
                            cursor = m.range.location + m.range.length
                        }
                        if cursor < ns.length {
                            let tail = ns.substring(from: cursor)
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if !tail.isEmpty {
                                out.append(ContentBlock(kind: .paragraph, text: tail,
                                                        imageURL: imageURL, linkURL: linkURL, mentions: ms))
                            }
                        }
                        return
                    }
                }
            }
            out.append(ContentBlock(kind: kind, text: text, imageURL: imageURL,
                                    linkURL: linkURL, mentions: ms))
        }
        func normalizedComparableURL(_ raw: String) -> String {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("//") { return "https:" + t }
            if t.hasPrefix("/") { return NSConfig.base + t }
            return t
        }
        /// 向上查找包裹图片/picture 的 <a> 链接；过滤空值、#、
        /// javascript: 以及指向图片自身 URL 的自链（自链仍走
        /// 原生灯箱预览），真正的跳转图片才带 linkURL（1.5）。
        func enclosingLinkHref(for node: Element, imageSrc: String) -> String? {
            var cur = node.parent()
            while let parent = cur {
                if parent.tagName().lowercased() == "a" {
                    let href = ((try? parent.attr("href")) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !href.isEmpty,
                          href != "#",
                          !href.lowercased().hasPrefix("javascript:") else {
                        return nil
                    }
                    if normalizedComparableURL(href) == normalizedComparableURL(imageSrc) {
                        return nil
                    }
                    return href
                }
                if parent === el { break }
                cur = parent.parent()
            }
            return nil
        }
        /// 折叠/Callout/表格内图片编码：带链接时写成
        /// [![图片](src)](href)，渲染层再拆出链接跳转。
        func encodeImageMarkdown(src: String, link: String?) -> String {
            let safeSrc = src.replacingOccurrences(of: " ", with: "%20")
                .replacingOccurrences(of: ")", with: "%29")
            if let link, !link.isEmpty {
                let safeLink = link.replacingOccurrences(of: " ", with: "%20")
                    .replacingOccurrences(of: ")", with: "%29")
                return "[![图片](\(safeSrc))](\(safeLink))"
            }
            return "![图片](\(safeSrc))"
        }
        func addImage(_ img: Element) {
            guard let src = imgSrc(img), !isSiteAvatarURL(src) else { return }
            let link = enclosingLinkHref(for: img, imageSrc: src)
            out.append(ContentBlock(
                kind: .image, text: "", imageURL: src,
                sticker: isSticker(img, src: src),
                imageWidth: Double((try? img.attr("width")) ?? ""),
                imageHeight: Double((try? img.attr("height")) ?? ""),
                linkURL: link))
        }
        /// video 媒体地址：src/data-src 优先，其次 <source> 子元素。
        func videoMediaURL(_ vid: Element) -> String {
            let vSrc = ((try? vid.attr("src")) ?? (try? vid.attr("data-src")) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !vSrc.isEmpty { return vSrc }
            return sel(vid, "source")
                .compactMap { (try? $0.attr("src")) ?? (try? $0.attr("data-src")) }
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty } ?? ""
        }
        /// video 动图表情 / 内联视频：直接产出 .video 块，楼层内
        /// 透明背景自动静音循环播放（webm/mp4，1.5）；无媒体
        /// 地址时退回封面图，整楼不空白。poster 存 text 字段。
        func addVideo(_ vid: Element) {
            let poster = ((try? vid.attr("poster")) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let mediaURL = videoMediaURL(vid)
            guard !mediaURL.isEmpty else {
                if !poster.isEmpty, !isSiteAvatarURL(poster) {
                    out.append(ContentBlock(kind: .image, text: "",
                                            imageURL: poster, sticker: false))
                }
                return
            }
            let w = Double((try? vid.attr("width")) ?? "")
            let h = Double((try? vid.attr("height")) ?? "")
            let low = mediaURL.lowercased()
            let isStickerVideo = low.contains(".webm")
                || low.contains("sticker")
                || low.contains("emoji")
                || (vid.hasAttr("loop") && !vid.hasAttr("controls"))
                || ((w ?? 0) > 0 && (w ?? 0) <= 180)
                || ((h ?? 0) > 0 && (h ?? 0) <= 180)
            out.append(ContentBlock(
                kind: .video,
                text: isSiteAvatarURL(poster) ? "" : poster,
                imageURL: mediaURL,
                sticker: isStickerVideo,
                imageWidth: w,
                imageHeight: h
            ))
        }

        /// 规范化 iframe 嵌入地址（补全 https:，并对
        /// Bilibili/YouTube 关闭自动播放，1.6）。
        func normalizedEmbedURL(_ raw: String) -> String? {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let low = trimmed.lowercased()
            if low.hasPrefix("javascript:") || low.hasPrefix("about:")
                || low.hasPrefix("data:") {
                return nil
            }
            let abs: String
            if trimmed.hasPrefix("//") {
                abs = "https:" + trimmed
            } else if trimmed.hasPrefix("/") {
                abs = NSConfig.base + trimmed
            } else if low.hasPrefix("http://") || low.hasPrefix("https://") {
                abs = trimmed
            } else {
                return nil
            }
            guard var comps = URLComponents(string: abs),
                  let host = comps.host?.lowercased() else { return abs }
            if host.contains("bilibili.com") || host.contains("youtube.com")
                || host.contains("youtube-nocookie.com") {
                var items = comps.queryItems ?? []
                items.removeAll { $0.name.lowercased() == "autoplay" }
                items.append(URLQueryItem(name: "autoplay", value: "0"))
                comps.queryItems = items
                return comps.url?.absoluteString ?? abs
            }
            return abs
        }
        /// iframe 的 src（空时退 data-src；attr 缺失返回空串，
        /// 不能用 ?? 兜底）。
        func iframeRawSrc(_ ifr: Element) -> String {
            let src = ((try? ifr.attr("src")) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !src.isEmpty { return src }
            return ((try? ifr.attr("data-src")) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        /// 从常见视频嵌入地址还原原视频观看链接与平台标签
        /// （用于「打开原视频」按钮，1.6）。
        func embedWatchInfo(from embedURL: String,
                            iframeTitle: String) -> (label: String, watchURL: String) {
            let comps = URLComponents(string: embedURL)
            let host = comps?.host?.lowercased() ?? ""
            if host.contains("bilibili.com") {
                let bvid = comps?.queryItems?
                    .first { $0.name.lowercased() == "bvid" }?.value
                let aid = comps?.queryItems?
                    .first { $0.name.lowercased() == "aid" }?.value
                let watch: String
                if let bvid, !bvid.isEmpty {
                    watch = "https://www.bilibili.com/video/\(bvid)"
                } else if let aid, !aid.isEmpty {
                    watch = "https://www.bilibili.com/video/av\(aid)"
                } else {
                    watch = embedURL
                }
                return (iframeTitle.isEmpty ? "Bilibili 视频" : iframeTitle, watch)
            }
            if host.contains("youtube.com")
                || host.contains("youtube-nocookie.com") {
                let parts = (comps?.path ?? "").split(separator: "/").map(String.init)
                if let idx = parts.firstIndex(of: "embed"), idx + 1 < parts.count {
                    let vid = parts[idx + 1]
                    return (iframeTitle.isEmpty ? "YouTube 视频" : iframeTitle,
                            "https://www.youtube.com/watch?v=\(vid)")
                }
                return (iframeTitle.isEmpty ? "YouTube 视频" : iframeTitle, embedURL)
            }
            return (iframeTitle.isEmpty ? "嵌入视频" : iframeTitle, embedURL)
        }
        /// 解析 <iframe> 嵌入视频（Bilibili/YouTube 等），
        /// 生成 .embed 块：imageURL 存嵌入地址，linkURL 存
        /// 原视频观看地址，text 存平台/标题文案（1.6）。
        func addIframe(_ ifr: Element) {
            guard let embedURL = normalizedEmbedURL(iframeRawSrc(ifr)) else { return }
            let rawTitle = ((try? ifr.attr("title")) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let info = embedWatchInfo(from: embedURL, iframeTitle: rawTitle)
            let w = Double(((try? ifr.attr("width")) ?? "")
                .trimmingCharacters(in: .whitespaces))
            let h = Double(((try? ifr.attr("height")) ?? "")
                .trimmingCharacters(in: .whitespaces))
            out.append(ContentBlock(
                kind: .embed,
                text: info.label,
                imageURL: embedURL,
                imageWidth: (w ?? 0) > 0 ? w : nil,
                imageHeight: (h ?? 0) > 0 ? h : nil,
                linkURL: info.watchURL
            ))
        }
        /// 折叠/Callout/表格内 iframe 编码为可点击链接行，
        /// 不漏到容器外（1.6）。
        func encodeEmbedMarkdown(_ ifr: Element) -> String? {
            guard let embedURL = normalizedEmbedURL(iframeRawSrc(ifr)) else {
                return nil
            }
            let info = embedWatchInfo(from: embedURL, iframeTitle: "")
            let safeWatch = info.watchURL
                .replacingOccurrences(of: " ", with: "%20")
                .replacingOccurrences(of: ")", with: "%29")
            return "[▶ \(info.label)](\(safeWatch))"
        }
        /// 段落/容器内文本与图片按序发出。1.1.3 根因：含图段落走
        /// walk 只遍历子元素，文本节点被丢弃——正文段落整段消失、
        /// 只剩表情图撑满整宽（图1 对比网页图2）。现在先发文本
        /// 段落再发图片；含块级子元素（Tabs/嵌套 div）则递归，
        /// 直接文本先发，顺序不乱、段落不丢。
        func emitMixed(_ child: Element) {
            let blockKids = child.children().contains {
                ["p","div","section","article","table","pre","ul","ol","blockquote","details","h1","h2","h3","h4","h5","h6"]
                    .contains($0.tagName().lowercased())
            }
            if blockKids {
                let own = ((try? child.ownText()) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !own.isEmpty { add(.paragraph, own, from: child) }
                walk(child)
                return
            }
            let full = inlineText(child)
            if !full.isEmpty { add(.paragraph, full, from: child) }
            for img in sel(child, "img") { addImage(img) }
            // 段落内嵌 picture（无 img）/video 表情同样不能丢（1.5）。
            for pic in sel(child, "picture") where sel(pic, "img").isEmpty {
                if let source = sel(pic, "source").first,
                   let src = imgSrc(source), !isSiteAvatarURL(src) {
                    out.append(ContentBlock(kind: .image, text: "",
                                            imageURL: src, sticker: false,
                                            linkURL: enclosingLinkHref(for: pic, imageSrc: src)))
                }
            }
            for vid in sel(child, "video") { addVideo(vid) }
            for ifr in sel(child, "iframe") { addIframe(ifr) }
        }
        /// 代码块原始文本：文本节点原样拼接（保留空格/换行对齐），
        /// span[data-ansicode="27"] 还原为 ESC，其余 data-ansicode
        /// 空 span 丢弃。文档原方案 clone 后改 span 文本，SwiftSoup
        /// 的 copy/wholeText 不确定，改节点遍历且不改原 DOM。
        func rawCodeText(_ node: Node) -> String {
            if let t = node as? TextNode { return t.getWholeText() }
            guard let e = node as? Element else { return "" }
            let tag = e.tagName().lowercased()
            if tag == "br" { return "\n" }
            if tag == "span", let code = try? e.attr("data-ansicode"), !code.isEmpty {
                return code == "27" ? "\u{1B}" : ""
            }
            return e.getChildNodes().map(rawCodeText).joined()
        }
        /// 折叠/Callout 容器正文：文本保留链接/@（inlineText 转
        /// Markdown），图片以 Markdown 图片行编码进正文，渲染层
        /// 拆行出图——否则图片会被文末兜底追加到帖子底部，
        /// 折叠收起时也露在外面。标题/summary 不进正文。
        func containerBodyText(_ el: Element) -> String {
            func imageLines(in e: Element) -> [String] {
                var lines = sel(e, "img").compactMap { img -> String? in
                    guard let s = imgSrc(img), !isSiteAvatarURL(s) else { return nil }
                    return encodeImageMarkdown(
                        src: s, link: enclosingLinkHref(for: img, imageSrc: s))
                }
                // 折叠/Callout 内 video 不能丢也不能漏到折叠外：
                // 有封面编码封面图，无封面编码可点击链接（1.5）。
                for vid in sel(e, "video") {
                    let poster = ((try? vid.attr("poster")) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !poster.isEmpty, !isSiteAvatarURL(poster) {
                        lines.append("![图片](\(poster))")
                    } else {
                        let media = videoMediaURL(vid)
                        if !media.isEmpty {
                            lines.append("[▶ 查看动图 / 视频](\(media))")
                        }
                    }
                }
                // 折叠/Callout 内 iframe 编码为可点击链接，
                // 不漏到折叠外（1.6）。
                for ifr in sel(e, "iframe") {
                    if let line = encodeEmbedMarkdown(ifr) {
                        lines.append(line)
                    }
                }
                return lines
            }
            func encodePreBlock(_ preEl: Element) -> String {
                let codeEl = (try? preEl.select("code").first()) ?? preEl
                let codeCls = ((try? codeEl.className()) ?? "").lowercased()
                let ansiSpans = sel(codeEl, "span[data-ansicode]")
                var raw = rawCodeText(codeEl)
                    .replacingOccurrences(of: "\r\n", with: "\n")
                    .replacingOccurrences(of: "\r", with: "\n")
                while raw.hasSuffix("\n") { raw.removeLast() }
                guard !raw.isEmpty else { return "" }
                let isANSI = codeCls.contains("language-ansi") || !ansiSpans.isEmpty || raw.contains("\u{1B}[")
                var fenceLen = 3
                while raw.contains(String(repeating: "`", count: fenceLen)) { fenceLen += 1 }
                let fence = String(repeating: "`", count: fenceLen)
                let lang = isANSI ? "ansi" : ""
                return "\(fence)\(lang)\n\(raw)\n\(fence)"
            }
            func parts(of container: Element) -> [String] {
                var out: [String] = []
                for kid in container.children() {
                    let tag = kid.tagName().lowercased()
                    let c = ((try? kid.className()) ?? "").lowercased()
                    if tag == "summary" || c.contains("callout-title")
                        || c.contains("markdown-alert-title") { continue }
                    if tag == "pre" {
                        let encoded = encodePreBlock(kid)
                        if !encoded.isEmpty { out.append(encoded) }
                        continue
                    }
                    if (tag == "div" || tag == "section" || tag == "article"),
                       !sel(kid, "pre").isEmpty {
                        out.append(contentsOf: parts(of: kid))
                        continue
                    }
                    if tag == "img" {
                        if let s = imgSrc(kid), !isSiteAvatarURL(s) {
                            out.append(encodeImageMarkdown(
                                src: s, link: enclosingLinkHref(for: kid, imageSrc: s)))
                        }
                        continue
                    }
                    if tag == "iframe" {
                        if let line = encodeEmbedMarkdown(kid) {
                            out.append(line)
                        }
                        continue
                    }
                    let t = inlineText(kid)
                    if !t.isEmpty { out.append(t) }
                    out.append(contentsOf: imageLines(in: kid))
                }
                return out
            }
            if let contentEl = try? el.select(".callout-content").first() {
                let ps = parts(of: contentEl)
                if !ps.isEmpty { return ps.joined(separator: "\n") }
                let t = inlineText(contentEl)
                let imgs = imageLines(in: contentEl)
                return ([t] + imgs).filter { !$0.isEmpty }.joined(separator: "\n")
            }
            let ps = parts(of: el)
            if !ps.isEmpty { return ps.joined(separator: "\n") }
            // 裸文本节点（无子元素正文）：ownText 不含 summary/标题子元素文本。
            let own = ((try? el.ownText()) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let imgs = imageLines(in: el)
            return ([own] + imgs).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        /// Callout 元信息：类型 + 折叠标记（details 的 open 决定
        /// +/-）+ 自定义标题，编码 "NOTE" / "NOTE-" / "NOTE+|标题"，
        /// 与 MarkdownRender 的 > [!NOTE]+ 标题 编码一致，渲染共用。
        func extractCalloutMeta(from el: Element, isDetails: Bool) -> String? {
            let cls = ((try? el.className()) ?? "").lowercased()
            let dataType = (((try? el.attr("data-callout")) ?? "")
                .isEmpty ? ((try? el.attr("data-callout-type")) ?? "")
                : ((try? el.attr("data-callout")) ?? ""))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            var type = dataType.uppercased()
            if type.isEmpty {
                for candidate in ["note", "tip", "important", "warning", "caution"] {
                    if cls.contains("callout-\(candidate)")
                        || cls.contains("markdown-alert-\(candidate)")
                        || cls.contains("alert-\(candidate)") {
                        type = candidate.uppercased()
                        break
                    }
                }
            }
            guard !type.isEmpty else { return nil }
            type = String(type.split(separator: " ").first ?? "")
            let foldFlag = isDetails ? (el.hasAttr("open") ? "+" : "-") : ""
            let titleEl = (try? el.select(".callout-title, .markdown-alert-title, > summary").first())
            let customTitle = titleEl.map { text($0) }?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return customTitle.isEmpty ? "\(type)\(foldFlag)"
                : "\(type)\(foldFlag)|\(customTitle)"
        }
        func walk(_ node: Element) {
            for child in node.children() {
                let tag = child.tagName().lowercased()
                switch tag {
                case "div":
                    // NodeSeek 魔法标签页（NodeQuality 等帖子）：一组
                    // 标题/正文 div 成对出现，原逻辑当普通 div 递归
                    // 展开会把全部标签页平铺堆叠。认出容器后逐页解析，
                    // 页内块走同一套 blocks(from:)（图片/@/链接同正文）。
                    let cls = (try? child.className()) ?? ""
                    if cls.split(separator: " ").contains("nsk-magic-tabs") {
                        var tabs: [ContentTab] = []
                        var pendingTitle: String?
                        for item in child.children() {
                            let icls = (try? item.className()) ?? ""
                            let classes = icls.split(separator: " ")
                            if classes.contains("nsk-magic-tab-title") {
                                pendingTitle = text(item)
                            } else if classes.contains("nsk-magic-tab-body") {
                                let title = pendingTitle?.isEmpty == false ? pendingTitle! : "标签 \(tabs.count + 1)"
                                tabs.append(ContentTab(title: title, blocks: blocks(from: item)))
                                pendingTitle = nil
                            }
                        }
                        if !tabs.isEmpty {
                            out.append(ContentBlock(kind: .tabs(tabs), text: ""))
                        } else {
                            emitMixed(child)
                        }
                    } else if let calloutMeta = extractCalloutMeta(from: child, isDetails: false) {
                        let body = containerBodyText(child)
                        if !body.isEmpty { add(.callout(calloutMeta), body, from: child) }
                    } else {
                        emitMixed(child)
                    }
                case "details":
                    // 可折叠 Callout 服务端渲染成 <details class="callout-…">，
                    // 普通折叠是 <details><summary>标题</summary>正文</details>。
                    if let calloutMeta = extractCalloutMeta(from: child, isDetails: true) {
                        let body = containerBodyText(child)
                        if !body.isEmpty { add(.callout(calloutMeta), body, from: child) }
                    } else {
                        let summaryEl = try? child.select("> summary").first()
                        let summaryTitle = summaryEl.map { text($0) }?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        add(.details(summaryTitle.isEmpty ? "点击展开" : summaryTitle),
                            containerBodyText(child), from: child)
                    }
                case "p", "section", "article":
                    emitMixed(child)
                case "h1", "h2", "h3", "h4", "h5", "h6":
                    add(.heading(Int(tag.dropFirst()) ?? 2), inlineText(child), from: child)
                case "pre":
                    // ANSI 终端输出：ESC 以空 span data-ansicode="27"
                    // 存在，text() 会丢掉它、留下 [36m/[0m 裸文本。
                    // 逐节点还原原始文本（保留空白对齐），27 还原为
                    // ESC、其余 data-ansicode 空 span 丢弃，不改原 DOM。
                    let codeEl = (try? child.select("code").first()) ?? child
                    let codeCls = ((try? codeEl.className()) ?? "").lowercased()
                    let ansiSpans = sel(codeEl, "span[data-ansicode]")
                    var raw = rawCodeText(codeEl)
                    while raw.hasSuffix("\n") { raw.removeLast() }
                    if codeCls.contains("language-ansi") || !ansiSpans.isEmpty || raw.contains("\u{1B}[") {
                        add(.ansiCode, raw)
                    } else {
                        add(.code, raw)
                    }
                case "blockquote":
                    if let calloutMeta = extractCalloutMeta(from: child, isDetails: false) {
                        let body = containerBodyText(child)
                        if !body.isEmpty { add(.callout(calloutMeta), body, from: child) }
                    } else {
                        let q = inlineText(child)
                        if !q.isEmpty { add(.quote, q, from: child) }
                        for img in sel(child, "img") { addImage(img) }
                        for vid in sel(child, "video") { addVideo(vid) }
                        for ifr in sel(child, "iframe") { addIframe(ifr) }
                    }
                case "img":
                    addImage(child)
                case "picture":
                    if let img = sel(child, "img").first {
                        addImage(img)
                    } else if let source = sel(child, "source").first,
                              let src = imgSrc(source), !isSiteAvatarURL(src) {
                        out.append(ContentBlock(kind: .image, text: "",
                                                imageURL: src, sticker: false,
                                                linkURL: enclosingLinkHref(for: child, imageSrc: src)))
                    }
                case "video":
                    addVideo(child)
                case "iframe":
                    addIframe(child)
                case "ul", "ol":
                    // 有序列表显示序号（尊重 start 属性）、任务列表
                    // 显示 ☑/☐，其余无序圆点（1.1 补齐）。
                    let isOrdered = (tag == "ol")
                    let startNum = Int(((try? child.attr("start")) ?? "")
                        .trimmingCharacters(in: .whitespaces)) ?? 1
                    for (idx, li) in child.children().enumerated() {
                        let checkbox: Element? =
                            (try? li.select("> input[type=checkbox], > p > input[type=checkbox]"))?.first()
                        let prefix: String
                        if let cb = checkbox {
                            prefix = cb.hasAttr("checked") ? "☑ " : "☐ "
                        } else if isOrdered {
                            prefix = "\(startNum + idx). "
                        } else {
                            prefix = "• "
                        }
                        add(.listItem, prefix + inlineText(li), from: li)
                        for img in sel(li, "img") { addImage(img) }
                        for vid in sel(li, "video") { addVideo(vid) }
                        for ifr in sel(li, "iframe") { addIframe(ifr) }
                    }
                case "table":
                    // 单元格保留文字与图片：img 编码回 ![图片](url)
                    // 放回对应单元格，保住 2/3 列并排结构与表头；
                    // 文字改 inlineText 保留删除线/加粗/链接，竖线
                    // 转全角防破坏分列（1.1 补齐）。
                    let rows: [String] = sel(child, "tr").map { tr in
                        let cells: [String] = tr.children().map { cell in
                            let imgMDs = sel(cell, "img").compactMap { img -> String? in
                                guard let s = imgSrc(img), !isSiteAvatarURL(s) else { return nil }
                                return encodeImageMarkdown(
                                    src: s, link: enclosingLinkHref(for: img, imageSrc: s))
                            }
                            let embedMDs = sel(cell, "iframe")
                                .compactMap { encodeEmbedMarkdown($0) }
                            let plain = inlineText(cell)
                                .replacingOccurrences(of: "|", with: "｜")
                                .replacingOccurrences(of: "\n", with: " ")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            let mediaMDs = imgMDs + embedMDs
                            if mediaMDs.isEmpty { return plain }
                            let imgMD = mediaMDs.joined(separator: " ")
                            return plain.isEmpty ? imgMD : "\(plain) \(imgMD)"
                        }
                        return "| " + cells.joined(separator: " | ") + " |"
                    }
                    if !rows.isEmpty {
                        add(.table, rows.joined(separator: "\n"))
                    }
                case "hr":
                    add(.divider, "")
                case "a":
                    let imgs = sel(child, "img")
                    let vids = sel(child, "video")
                    let ifrs = sel(child, "iframe")
                    if !imgs.isEmpty {
                        for img in imgs { addImage(img) }
                    } else if !vids.isEmpty {
                        for vid in vids { addVideo(vid) }
                    } else if !ifrs.isEmpty {
                        for ifr in ifrs { addIframe(ifr) }
                    } else {
                        let t = text(child)
                        if !t.isEmpty { add(.paragraph, t, from: child, linkURL: try? child.attr("href")) }
                    }
                default:
                    let own = ((try? child.ownText()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !own.isEmpty { add(.paragraph, inlineText(child), from: child) }
                    else if !child.children().isEmpty() { walk(child) }
                }
            }
            if node.children().isEmpty() {
                let t = inlineText(node)
                if !t.isEmpty { add(.paragraph, t, from: node) }
            }
        }
        walk(el)
        if out.isEmpty {
            let t = inlineText(el)
            if !t.isEmpty { add(.paragraph, t, from: el) }
        }
        // 图片兜底去重递归进标签页：标签内的测速图已在页内发出，
        // 不能再被兜底追加到正文底部重复一遍。
        func collectImageURLs(_ list: [ContentBlock]) -> Set<String> {
            var urls = Set<String>()
            for b in list {
                if let u = b.imageURL { urls.insert(u) }
                if case .tabs(let tabs) = b.kind {
                    for t in tabs { urls.formUnion(collectImageURLs(t.blocks)) }
                }
                // 折叠/Callout 正文里编码的 Markdown 图片行已在块内
                // 渲染，兜底不能再追加到正文底部重复/外泄。
                switch b.kind {
                case .details, .callout, .table:
                    // 表格单元格里的 ![图片](url) 已在网格内渲染，
                    // 兜底不能再竖着追加到文末重复一遍（1.2）。
                    let ns = b.text as NSString
                    // 折叠/Callout/表格内 iframe 编码为
                    // [▶ 平台](原视频链接)，链接同样收集，
                    // 文末兜底按 watchURL 判重不外泄（1.6）。
                    if let re = try? NSRegularExpression(pattern: #"\[[^\]]*\]\(([^)\s]+)\)"#) {
                        let matches = re.matches(in: b.text, range: NSRange(location: 0, length: ns.length))
                        for m in matches where m.range(at: 1).location != NSNotFound {
                            let u = ns.substring(with: m.range(at: 1))
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            if !u.isEmpty { urls.insert(u) }
                        }
                    }
                default:
                    break
                }
            }
            return urls
        }
        let existing = collectImageURLs(out)
        for img in sel(el, "img") {
            if let s = imgSrc(img), !existing.contains(s), !isSiteAvatarURL(s) {
                addImage(img)
            }
        }
        // picture/video 被容器分支吞掉时的兜底（1.5）：picture
        // source 图未发出才补；video 仅整楼为空时补 .video 块，
        // 避免整楼空白且不把折叠内视频漏到文末。
        for pic in sel(el, "picture") where sel(pic, "img").isEmpty {
            if let source = sel(pic, "source").first,
               let src = imgSrc(source), !existing.contains(src),
               !isSiteAvatarURL(src) {
                out.append(ContentBlock(kind: .image, text: "",
                                        imageURL: src, sticker: false,
                                        linkURL: enclosingLinkHref(for: pic, imageSrc: src)))
            }
        }
        if out.isEmpty {
            for vid in sel(el, "video") { addVideo(vid) }
        }
        // iframe 兜底（1.6）：嵌在特殊容器里被吞的嵌入视频
        // 补到文末；已发出（embedURL 在 existing）或已编码进
        // 折叠/Callout/表格（watchURL 在 existing）的不重复、
        // 不外泄。
        for ifr in sel(el, "iframe") {
            guard let embedURL = normalizedEmbedURL(iframeRawSrc(ifr)),
                  !existing.contains(embedURL) else { continue }
            let info = embedWatchInfo(from: embedURL, iframeTitle: "")
            if existing.contains(info.watchURL) { continue }
            addIframe(ifr)
        }
        return out
    }

    /// 受限帖提示文案：.restricted-post 存在且无主楼内容时用。
    /// parseDetail 非 throwing（调用方把 nil 映射为通用解析失败），
    /// 故以正文提示块呈现明确原因，不改签名（P1-10）。
    static func restrictedPostMessage(in doc: Document) -> String? {
        guard let el = sel(doc, ".restricted-post").first else { return nil }
        let t = text(el)
        return t.isEmpty ? "该帖子为受限帖，当前账号无权查看（可能需要更高等级或重新登录）" : t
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
            if let id = cfgInt(c, ["commentId", "comment_id"]) { cfgByID[id] = c }
            if let f = cfgInt(c, ["floorIndex", "floor_index", "floor"]) { cfgByFloor[f] = c }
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
        // 第 2 页起无主楼：绝不能兜底 #nsk-body-left .content-item，
        // 那会选中 ul.comments 首条评论当主楼、覆盖楼主数据（P0-1）。
        let bodyItem = sel(doc, ".nsk-post .content-item").first {
            !(((try? $0.parent()?.className()) ?? "").contains("comments"))
        }
        let commentItems = sel(doc, ".comments > .content-item")

        // 受限帖：无主楼节点时直接返回带明确提示的详情，
        // 而不是空详情/通用解析失败（P1-10）。
        if bodyItem == nil, let restricted = restrictedPostMessage(in: doc) {
            let op = postData?["op"] as? [String: Any]
            var d = PostDetail(
                id: postID, title: title,
                author: cfgStr(op, ["name", "member_name", "memberName", "username"]) ?? "",
                authorUID: cfgInt(op, ["uid", "member_id", "memberID", "id"]),
                avatarURL: nil,
                level: cfgInt(op, ["rank", "level", "member_rank"]),
                timeText: "",
                blocks: [ContentBlock(kind: .paragraph, text: restricted)],
                comments: [], totalComments: 0, page: page, totalPages: page)
            d.requiredLevel = cfgInt(postData, ["rank"])
            d.categorySlug = cfgStr(postData, ["category"])
            return d
        }

        // 反应菜单项匹配（对照 NS Connect AutomationScripts 的
        // pick*Element：.menu-item 按 title 点赞/加鸡腿/反对/收藏，
        // 退到文字/类名关键词）。
        func menuItem(_ el: Element, kind: String) -> Element? {
            let titles = ["like": "点赞", "chicken": "加鸡腿",
                          "dislike": "反对", "favorite": "收藏"]
            let words = ["like": ["点赞", "赞同", "upvote"],
                         "chicken": ["加鸡腿", "鸡腿", "chicken"],
                         "dislike": ["反对", "点踩", "dislike", "oppose"],
                         "favorite": ["收藏", "collection"]]
            let items = sel(el, ".menu-item")
            if let t = titles[kind],
               let hit = items.first(where: { ((try? $0.attr("title")) ?? "") == t }) {
                return hit
            }
            return items.first { node in
                let src = (((try? node.attr("title")) ?? "") + " " + text(node)
                    + " " + ((try? node.className()) ?? "")).lowercased()
                return (words[kind] ?? []).contains { src.contains($0) }
            }
        }
        func menuClicked(_ el: Element, kind: String) -> Bool {
            guard let node = menuItem(el, kind: kind) else { return false }
            return ((try? node.className()) ?? "")
                .split(separator: " ").contains("clicked")
        }
        func menuCount(_ el: Element, kind: String) -> Int? {
            guard let node = menuItem(el, kind: kind) else { return nil }
            return firstInt(in: text(node))
        }

        func parseItem(_ el: Element, fallbackFloor: Int) -> CommentItem {
            // cfg 匹配三路：data-comment-id → 锚点楼层 id →
            // 推算楼层。主楼节点常无 data-comment-id、锚点也
            // 对不上，只认前两路会匹配失败、主楼计数偶发为 0
            // （sry 修改说明 2.1）；commentID 再从 cfg 补。
            let anchorFloor = Int((try? el.attr("id")) ?? "")
            let rawCommentID = Int((try? el.attr("data-comment-id")) ?? "")
            let cfg = rawCommentID.flatMap { cfgByID[$0] }
                ?? anchorFloor.flatMap { cfgByFloor[$0] }
                ?? cfgByFloor[fallbackFloor]
            let commentID = rawCommentID ?? cfgInt(cfg, ["commentId", "comment_id"])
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
            // 特殊标签：author-info 徽章里非楼主/非 Lv 的文字
            // （交易中介/管理/版主/临时禁言/Dev 等），界面粉色显示；
            // getInfo roles 还会再补一份，仓库层合并去重。
            var roleTags: [String] = []
            for badge in sel(el, ".author-info .nsk-badge, .author-info .role-tag") {
                let t = text(badge)
                if t.isEmpty || t == "楼主" || level(in: t) != nil { continue }
                if !roleTags.contains(t) { roleTags.append(t) }
            }
            let timeEl = sel(el, ".date-created time").first
            var time = text(timeEl)
            if time.isEmpty { time = (try? timeEl?.attr("title")) ?? "" }
            // 最后编辑时间：优先 .date-updated time（文本或 title），
            // 再退 .date-updated 纯文本，兜底 __config__ 编辑时间字段；
            // 没有数据保持 nil，界面不显示、不伪造。
            var editedRaw = ""
            if let editTimeEl = sel(el, ".date-updated time").first {
                editedRaw = text(editTimeEl)
                if editedRaw.isEmpty { editedRaw = (try? editTimeEl.attr("title")) ?? "" }
            } else if let editWrap = sel(el, ".date-updated").first {
                editedRaw = text(editWrap)
            }
            if editedRaw.isEmpty,
               let cfgEdited = cfgStr(cfg, ["editedAt", "edited_at", "updatedAt",
                                            "updated_at", "editTime"]),
               cfgEdited != time {
                editedRaw = cfgEdited
            }
            let cleanedEdited = editedRaw
                .replacingOccurrences(
                    of: #"(?i)^\s*(edited|last\s*edited|编辑于|最后编辑)[:：\s]*"#,
                    with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let editedTimeText: String? = cleanedEdited.isEmpty
                ? nil : englishRelative(cleanedEdited)
            var sig: String?
            for child in el.children() where ((try? child.className()) ?? "").split(separator: " ").contains("signature") {
                sig = inlineText(child); break
            }
            if sig == nil, let nestedSig = sel(el, ".signature").first {
                sig = inlineText(nestedSig)
            }
            if sig?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true { sig = nil }
            let contentEl = sel(el, "article.post-content, div.post-content").first ?? el
            let blks = blocks(from: contentEl)
            let markdown = cfgStr(cfg, ["markdown"])
            var item = CommentItem(
                id: commentID.map(String.init) ?? "\(postID)-\(floor)-\(auid ?? 0)",
                commentID: commentID, floor: floor, author: author, authorUID: auid,
                avatarURL: avatarSrc(in: el), level: lv,
                timeText: englishRelative(time), editedTimeText: editedTimeText,
                blocks: blks, signature: sig,
                roles: roleTags,
                rawText: markdown ?? blks.map { $0.text }.joined(separator: "\n"))
            // 反应计数优先读 __config__（upvoteCount=点赞，
            // likeCount=鸡腿，dislikeCount=点踩，含别名字段）。
            var upCount = cfgInt(cfg, ["upvoteCount", "upvote_count", "upvotes"])
            var ckCount = cfgInt(cfg, ["likeCount", "like_count", "likes"])
            var dnCount = cfgInt(cfg, ["dislikeCount", "dislike_count", "dislikes"])
            // __config__ 缺失时从页面操作栏 DOM 兜底读数字
            // （图标 use 引用 / title 匹配种类，sry 修改说明 2.2）。
            if cfg == nil {
                for btn in sel(el, ".comment-menu .menu-item, .nsk-content-meta-info .menu-item") {
                    let html = (try? btn.html()) ?? ""
                    let title = (try? btn.attr("title")) ?? ""
                    let n = intFrom(text(btn))
                    if html.contains("#thumbs-up") || title.contains("赞") {
                        upCount = max(upCount ?? 0, n)
                    } else if html.contains("#chicken") || html.contains("drumstick") || title.contains("鸡腿") {
                        ckCount = max(ckCount ?? 0, n)
                    } else if html.contains("#thumbs-down") || title.contains("反对") || title.contains("踩") {
                        dnCount = max(dnCount ?? 0, n)
                    }
                }
            }
            // cfg 有但某计数段缺失时，再退渲染菜单数字
            // （对照 NS Connect parseReactionCount，原有兜底保留）。
            item.likes = upCount ?? menuCount(el, kind: "like") ?? 0
            item.chicken = ckCount ?? menuCount(el, kind: "chicken") ?? 0
            item.dislikes = dnCount ?? menuCount(el, kind: "dislike") ?? 0
            // 已操作状态看配置 upvoted/liked/disliked，配置无
            // 此字段时退渲染菜单 .menu-item.clicked（对照
            // NS Connect parseReactionClicked）。
            item.upvoted = cfgBool(cfg, ["upvoted"]) ?? menuClicked(el, kind: "like")
            item.chickened = cfgBool(cfg, ["liked"]) ?? menuClicked(el, kind: "chicken")
            item.disliked = cfgBool(cfg, ["disliked"]) ?? menuClicked(el, kind: "dislike")
            return item
        }

        var opAuthor = ""; var opUID: Int?; var opAvatar: String?
        var opLevel: Int?; var opTime = ""; var opEditedTime: String?
        var opBlocks: [ContentBlock] = []
        var opRoles: [String] = []
        var opSignature: String?
        var mainCommentID: Int?
        var rawContent = ""
        var likes = 0, chicken = 0, dislikes = 0
        var upvoted = false, chickened = false, disliked = false
        if let bodyItem {
            let main = parseItem(bodyItem, fallbackFloor: 0)
            opAuthor = main.author; opUID = main.authorUID; opAvatar = main.avatarURL
            opLevel = main.level; opTime = main.timeText
            opEditedTime = main.editedTimeText; opBlocks = main.blocks
            opRoles = main.roles; opSignature = main.signature
            mainCommentID = main.commentID; rawContent = main.rawText
            likes = main.likes; chicken = main.chicken; dislikes = main.dislikes
            upvoted = main.upvoted; chickened = main.chickened
            disliked = main.disliked
        } else if let mainCfg = cfgByFloor[0] {
            // 后续页无主楼节点时，配置里若带 0 楼计数/状态也用上；
            // 没有则视图模型保留上一页主楼数据，不显示假 0。
            likes = cfgInt(mainCfg, ["upvoteCount", "upvote_count", "upvotes"]) ?? 0
            chicken = cfgInt(mainCfg, ["likeCount", "like_count", "likes"]) ?? 0
            dislikes = cfgInt(mainCfg, ["dislikeCount", "dislike_count", "dislikes"]) ?? 0
            upvoted = cfgBool(mainCfg, ["upvoted"]) ?? false
            chickened = cfgBool(mainCfg, ["liked"]) ?? false
            disliked = cfgBool(mainCfg, ["disliked"]) ?? false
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
            mainCommentID = cfgInt(main, ["commentId", "comment_id"])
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
        // 楼中楼：给平铺评论标父楼（第一个直接回复目标），嵌套树由
        // 详情视图模型把各页评论合并后建，子楼从主列表移入父楼下，
        // 不再主列表一份、children 里再重复一份（旧做法真机看着像没做）。
        for i in comments.indices {
            var rels = replyRelations(markdown: comments[i].rawText, postID: postID,
                                      currentFloor: comments[i].floor)
            if rels.isEmpty {
                rels = replyRelations(blocks: comments[i].blocks, postID: postID,
                                      currentFloor: comments[i].floor)
            }
            comments[i].replyTargets = rels.map { $0.floor }
            comments[i].parentFloor = rels.first?.floor
            comments[i].replyToName = rels.first?.name
        }

        var detail = PostDetail(id: postID, title: title, author: opAuthor, authorUID: opUID,
                                avatarURL: opAvatar, level: opLevel, timeText: opTime,
                                editedTimeText: opEditedTime,
                                blocks: opBlocks, comments: comments,
                                totalComments: totalComments, page: page, totalPages: totalPages)
        detail.likes = likes; detail.chicken = chicken; detail.dislikes = dislikes
        detail.upvoted = upvoted; detail.chickened = chickened
        detail.disliked = disliked
        detail.favorites = cfgInt(postData, ["collectionCount"])
            ?? bodyItem.flatMap { menuCount($0, kind: "favorite") } ?? 0
        detail.favorited = cfgBool(postData, ["collected"])
            ?? bodyItem.map { menuClicked($0, kind: "favorite") } ?? false
        detail.mainCommentID = mainCommentID
        detail.authorRoles = opRoles
        detail.requiredLevel = cfgInt(postData, ["rank"])
        detail.categorySlug = cfgStr(postData, ["category"])
        detail.rawContent = rawContent
        detail.signature = opSignature
        return detail
    }

    /// 提取评论直接回复关系（目标楼层+对方名字），对照 NS Connect
    /// CommentReplyRelationParser.extractTargets：只认原始 Markdown
    /// 开头的前导引用块头 `> @用户名 [#楼](/post-{id}-{页}#楼) 发布于…`
    /// 和紧随其后的前导段落 `@用户名 [#楼](…) @另一位 [#楼](…) 正文`，
    /// 同帖、楼层小于本楼、按出现顺序去重。正文中间的 @提及、代码块、
    /// 纯 @用户名（无楼层链接）不建边。第一个目标即楼中楼父楼。
    static func replyRelations(markdown: String, postID: Int,
                               currentFloor: Int) -> [(floor: Int, name: String)] {
        guard currentFloor > 0, !markdown.isEmpty else { return [] }
        let markdown = markdown.replacingOccurrences(of: "&gt;", with: ">")
        // 目标链接形态照 NS Connect validatedTargetFloor +
        // NodeSeekPostRouteResolver：/post-{id}(-{页})?#{楼}，
        // 绝对/相对/无前导 / 均可，标签 [#楼] 必须与锚点一致。
        let linkPat = #"@([^\s@\[\]]+)\s+\[#(\d+)\]\((?:https?://[^)\s/]+)?/?post-"#
            + "\(postID)" + #"(?:-\d+)?/?(?:#(\d+))?\)"#
        guard let re = try? NSRegularExpression(pattern: linkPat) else { return [] }
        var out: [(floor: Int, name: String)] = []
        func collect(_ line: String) {
            let ns = line as NSString
            for m in re.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                guard let name = Range(m.range(at: 1), in: line),
                      let label = Range(m.range(at: 2), in: line),
                      let f = Int(line[label]),
                      Range(m.range(at: 3), in: line).map({ Int(line[$0]) == f }) ?? true,
                      f > 0, f < currentFloor,
                      !out.contains(where: { $0.floor == f }) else { continue }
                out.append((f, String(line[name])))
            }
        }
        var inFence = false
        var sawBody = false
        var inQuoteBlock = false
        for rawLine in markdown.components(separatedBy: "\n").prefix(16) {
            let t = rawLine.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") { inFence.toggle(); if sawBody { break }; continue }
            if inFence { continue }
            if t.isEmpty { inQuoteBlock = false; continue }
            if t.hasPrefix(">") {
                // 照 NS Connect targetFromQuoteBlock：每个最外层
                // 引用块只认第一行引用头，引用正文里出现的
                // @x [#楼](…) 不建边；嵌套引用不建边。
                let inner = t.dropFirst().trimmingCharacters(in: .whitespaces)
                if !inQuoteBlock, !inner.hasPrefix(">") { collect(t) }
                inQuoteBlock = true
                continue
            }
            inQuoteBlock = false
            if t.hasPrefix("@") {
                collect(t)
                sawBody = true
                continue
            }
            break
        }
        return out
    }

    /// 识别文本开头的一个回复头，兼容原始与渲染两种形态：
    /// `@名字 #6`、`@名字 [#6](…)`、`[@名字](…) [#6](…)`、`[@名字](…) [[#6]](…)`。
    /// 带链接时必须指向本帖，且锚点（若有）与标签楼层一致。
    /// length 为匹配到的 UTF-16 长度（含尾随空白），剥前缀时用。
    static func replyHead(in text: String, postID: Int)
        -> (floor: Int, name: String, length: Int)? {
        let pattern = #"^\s*(?:\[@([^\]]+)\]\([^)]*\)|@([^\s@\[\]]+))\s+"#
            + #"(?:\[\[?#(\d+)\]?\]\(([^)]*)\)|#(\d+)\b)\s*"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
        else { return nil }
        func group(_ i: Int) -> String? {
            let r = m.range(at: i)
            return r.location == NSNotFound ? nil : ns.substring(with: r)
        }
        guard let name = group(1) ?? group(2),
              let floor = (group(3) ?? group(5)).flatMap({ Int($0) }) else { return nil }
        if let url = group(4) {
            guard url.range(of: "post-\(postID)(?![0-9])", options: .regularExpression) != nil
            else { return nil }
            if let hash = url.lastIndex(of: "#"),
               Int(url[url.index(after: hash)...]) != floor { return nil }
        }
        return (floor, name, m.range.length)
    }

    /// Markdown 缺失时的兜底：从渲染块开头认回复头（引用块或首段），
    /// 连续多个 `@a #1 @b #2` 依次收集，第一个即父楼。
    static func replyRelations(blocks: [ContentBlock], postID: Int,
                               currentFloor: Int) -> [(floor: Int, name: String)] {
        guard currentFloor > 0 else { return [] }
        var out: [(floor: Int, name: String)] = []
        for b in blocks.prefix(3) {
            let isQuote: Bool
            switch b.kind {
            case .quote: isQuote = true
            case .paragraph: isQuote = false
            default: return out
            }
            var rest = b.text
            while let head = replyHead(in: rest, postID: postID) {
                if head.floor > 0, head.floor < currentFloor,
                   !out.contains(where: { $0.floor == head.floor }) {
                    out.append((head.floor, head.name))
                }
                rest = (rest as NSString).substring(from: head.length)
                if isQuote { break }   // 引用块只认引用头
            }
            if !isQuote { break }      // 正文首段之后不再找
        }
        return out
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
    /// 轮播在前、去重。1.0.9 修：旧实现只查 configRoot 选中的一份配置，
    /// rotateTopics 在另一份（temp-script / captured-config）时整份漏掉，
    /// 只剩列表里 1 条置顶行、轮播无从轮换。现在遍历全部配置根并递归
    /// 找 rotateTopics 数组（含嵌套在 postData/data/config 里的）。
    static func parseRotateTopics(_ html: String) -> [PostSummary] {
        guard let doc = try? SwiftSoup.parse(html) else { return [] }
        var rawItems: [Any] = []
        func collect(_ any: Any) {
            if let d = any as? [String: Any] {
                for (k, v) in d {
                    if ["rotateTopics", "rotate_topics", "rotateTopic", "pinnedTopics"].contains(k),
                       let arr = v as? [Any] {
                        rawItems += arr
                    } else { collect(v) }
                }
            } else if let arr = any as? [Any] {
                for v in arr { collect(v) }
            }
        }
        for root in configRoots(doc) { collect(root) }
        var seen = Set<Int>(); var out: [PostSummary] = []
        for item in rawItems {
            // 条目形态：帖子字典 / {post:{...}} / 纯 id 数字（标题由列表合并补）
            let post: [String: Any]
            if let d = item as? [String: Any] {
                post = (d["post"] as? [String: Any]) ?? (d["topic"] as? [String: Any]) ?? d
            } else if let n = item as? Int {
                post = ["post_id": n]
            } else if let str = item as? String, let n = Int(str) {
                post = ["post_id": n]
            } else { continue }
            // 站点真实形态：postId/titleText/op{uid,name,avatar,profile}/
            // views 字符串/comments/categoryWord/lastCommentDateRel/rank/
            // pined/locked/blocked（1.1.22 按真实 JSON 对齐字段映射）。
            if cfgBool(post, ["blocked"]) == true { continue }
            guard let pid = cfgInt(post, ["post_id", "postId", "id", "topic_id", "topicId"]),
                  pid > 0, !seen.contains(pid) else { continue }
            seen.insert(pid)
            let op = post["op"] as? [String: Any]
            let uid = cfgInt(op, ["uid", "member_id", "memberId", "id"])
                ?? cfgInt(post, ["author_id", "authorId", "member_id", "uid", "poster_id"])
            let title = cfgStr(post, ["titleText", "title", "post_title", "subject"]) ?? ""
            let author = cfgStr(op, ["name", "member_name", "memberName", "username"])
                ?? cfgStr(post, ["author", "author_name", "member_name", "username", "poster"]) ?? ""
            let avatar = cfgStr(op, ["avatar"])
                ?? cfgStr(post, ["avatar", "author_avatar"])
                ?? uid.map { "/avatar/\($0).png" }
            let absTimeRaw = cfgStr(post, [
                "lastCommentDate", "last_comment_date",
                "updatedAt", "updated_at",
                "createdAt", "created_at"
            ])
            let createdAt = absTimeRaw.flatMap { parseAbsoluteNSDate($0) }
            let rawTime = createdAt != nil
                ? (absTimeRaw ?? "")
                : (cfgStr(post, ["lastCommentDateRel", "last_comment_date_rel", "time"]) ?? absTimeRaw ?? "")
            let timeText = createdAt.map { relativeEnglish(from: $0) }
                ?? (rawTime.isEmpty ? "" : englishRelative(rawTime))
            let category = cfgStr(post, ["categoryWord", "category_word", "category_name", "category", "node"]) ?? ""
            let rank = cfgInt(post, ["rank"])
            let requiredLevel = (rank ?? 0) > 0 ? rank : nil
            let locked = cfgBool(post, ["locked"]) ?? false
            out.append(PostSummary(
                id: pid,
                title: title,
                author: author,
                authorUID: uid,
                avatarURL: avatar,
                level: nil,
                timeText: timeText,
                category: category,
                views: cfgInt(post, ["views", "view_count", "nView"]) ?? 0,
                comments: cfgInt(post, ["comments", "comment_count", "nComment", "reply_count"]) ?? 0,
                locked: locked,
                pinned: true,
                requiredLevel: requiredLevel,
                createdAt: createdAt))
        }
        return out
    }

    /// 纯文本 @用户名 → uid。@链接形态是 /member?t={name}（对照
    /// NS Connect 详情样本），站点重定向到 /space/{uid}；仓库层
    /// 先看最终 URL，这里再从页面多路提取。中文名（点点滴滴）
    /// 旧实现只抓 /space/{name} 一条路且只认配置里名字全等，
    /// 真机解析失败主页全空。找不到返回 nil（点击不乱跳）。
    static func resolveUID(html: String, name: String) -> Int? {
        let target = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !target.isEmpty, let doc = try? SwiftSoup.parse(html) else { return nil }
        func search(_ any: Any) -> Int? {
            if let d = any as? [String: Any] {
                if let n = cfgStr(d, ["member_name", "memberName", "username"]),
                   n.trimmingCharacters(in: .whitespaces).lowercased() == target,
                   let uid = cfgInt(d, ["member_id", "memberId", "uid", "id"]), uid > 0 {
                    return uid
                }
                for v in d.values { if let r = search(v) { return r } }
            } else if let arr = any as? [Any] {
                for v in arr { if let r = search(v) { return r } }
            }
            return nil
        }
        for root in configRoots(doc) { if let r = search(root) { return r } }
        // canonical / og:url 指向 /space/{uid}
        for css in ["link[rel=canonical]", "meta[property=og:url]"] {
            for el in sel(doc, css) {
                // SwiftSoup attr() 缺失时返回 "" 而非抛错，旧写法
                // href ?? content 永远走不到 content（og:url 死代码）。
                let href = ((try? el.attr("href")) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let content = ((try? el.attr("content")) ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let v = !href.isEmpty ? href : content
                if !v.isEmpty, let uid = uid(from: v) { return uid }
            }
        }
        // 页面里文字正好是该用户名的 /space/{uid} 链接
        for a in sel(doc, "a[href*=/space/]") {
            let href = (try? a.attr("href")) ?? ""
            guard let uid = uid(from: href) else { continue }
            let label = text(a).trimmingCharacters(in: .whitespaces).lowercased()
            if label == target || label == "@" + target { return uid }
        }
        // 原始 JSON 文本里 member_name/member_id 成对出现（名字可能是
        // \uXXXX 转义形态，两种都认），顺序不限、间隔限窗防误配。
        let escaped = name.unicodeScalars.map { s -> String in
            s.isASCII ? String(s) : String(format: "\\u%04x", s.value)
        }.joined()
        for needle in [name, escaped] where !needle.isEmpty {
            let pats = [
                #""member_name"\s*:\s*""# + NSRegularExpression.escapedPattern(for: needle)
                    + #""[^}]{0,300}?"member_id"\s*:\s*(\d+)"#,
                #""member_id"\s*:\s*(\d+)[^}]{0,300}?"member_name"\s*:\s*""#
                    + NSRegularExpression.escapedPattern(for: needle) + #"""#,
            ]
            for pat in pats {
                if let re = try? NSRegularExpression(pattern: pat),
                   let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                   let r = Range(m.range(at: 1), in: html),
                   let uid = Int(html[r]), uid > 0 { return uid }
            }
        }
        return nil
    }

    static func parseUserPage(_ html: String, uid: Int) -> NSUser {
        guard let doc = try? SwiftSoup.parse(html) else { return NSUser(uid: uid, name: "用户\(uid)") }
        // 用户名优先取页面配置 member_name（与 getInfo 同字段），
        // 再取标题节点；<title> 是「NodeSeek-用户空间」类占位，不能当用户名。
        var name = ""
        // 配置里的 user 是当前登录者，只有 member_id 与主页 uid 一致时
        // 才能用它的 member_name，否则会把自己名字安到别人主页上。
        for root in configRoots(doc) {
            for key in ["member", "profile", "spaceUser", "user"] {
                if let u = root[key] as? [String: Any],
                   cfgInt(u, ["member_id", "memberId", "uid", "id"]) == uid,
                   let n = cfgStr(u, ["member_name", "memberName", "username", "name"]),
                   !n.isEmpty { name = n; break }
            }
            if !name.isEmpty { break }
        }
        if name.isEmpty {
            name = firstText(doc.body() ?? doc,
                             [".user-name", ".username", ".member-name", "h1"])
        }
        if name == "NodeSeek-用户空间" || name.hasSuffix("-用户空间") { name = "" }
        let textAll = text(doc.body())
        var sig: String?
        if let s = sel(doc, ".signature, [class*=signature]").first {
            sig = inlineText(s); if sig?.isEmpty == true { sig = nil }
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
