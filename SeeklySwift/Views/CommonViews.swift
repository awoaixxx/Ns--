import SwiftUI
import UIKit

// MARK: - Liquid glass background (iOS 26 UIGlassEffect, fallback frosted)
//
// Material parameters follow huamurui/zhihu-minus-minus:
// - iOS 26+: system Liquid Glass, style "regular", no tint, no shadow
//   (src/components/home/GlassTopNavigation.tsx GlassView
//   glassEffectStyle="regular"; src/components/surfaces/
//   FloatingSurface.tsx glassStyle default 'regular'; the native bottom
//   bar in src/app/(tabs)/_layout.ios.tsx is the system tab bar with
//   minimizeBehavior onScrollDown and shadowColor = contentBorder).
// - Border: hairline in the theme border colour (GlassTopNavigation /
//   custom bottom bar: borderWidth StyleSheet.hairlineWidth,
//   borderColor contentBorder), drawn as a capsule stroke below.
// - Shape: borderRadius = half the height (top track 24/48, custom
//   bottom bar 32/64) with overflow 'hidden' on the wrapper
//   (tabsTrackWrapper / bottomBlur). Here: clipShape capsule, so the
//   glass, its corners and the content are all masked to the capsule.
// - Fallback (no Liquid Glass): BlurView over a tinted ground,
//   intensity 130 for the bottom bar / 100 for the top track, tint
//   light/dark, backgroundColor rgba(255,255,255,0.85) in light mode
//   and rgba(0,0,0,0.7) in dark mode (src/app/(tabs)/index.tsx custom
//   bottom bar; GlassTopNavigation fallback). Mapped to
//   systemUltraThinMaterial + the same tint colours on contentView.
//
// Grey square backing (1.0.5 screenshot) root cause: glassCapsule put a
// SwiftUI .shadow (black 0.12, radius 14) on the rectangular frame and
// the tab bar then applied .clipped(), which clipped that shadow to
// the frame rectangle — a grey plate exactly the size of the bar,
// visible at the capsule's corners. The glass view itself was already
// corner-clipped. Fix, matching the reference (which has no shadow at
// all): drop the shadow, drop the rectangular clip, mask everything
// to the capsule shape, and move the border off the UIKit layer (it
// was white 0.45 in makeUIView but label 0.12 in updateUIView) onto a
// single hairline capsule stroke.
struct GlassBackground: UIViewRepresentable {
    var cornerRadius: CGFloat = 28
    func makeUIView(context: Context) -> UIVisualEffectView {
        let v: UIVisualEffectView
        if #available(iOS 26.0, *),
           let glassClass = NSClassFromString("UIGlassEffect") as? UIVisualEffect.Type {
            // Runtime lookup: UIGlassEffect exists on iOS 26+ devices even when
            // built with an older SDK that doesn't declare it. Default
            // initialiser = regular style, no tint (GlassView "regular").
            v = UIVisualEffectView(effect: glassClass.init())
            v.contentView.backgroundColor = .clear
        } else {
            v = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
            // zhihu-minus-minus fallback ground tint (see header note).
            v.contentView.backgroundColor = UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor.black.withAlphaComponent(0.7)
                    : UIColor.white.withAlphaComponent(0.85)
            }
        }
        v.backgroundColor = .clear
        v.layer.cornerRadius = cornerRadius
        v.layer.cornerCurve = .continuous
        v.clipsToBounds = true
        v.layer.masksToBounds = true
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: UIVisualEffectView, context: Context) {
        v.layer.cornerRadius = cornerRadius
        v.layer.cornerCurve = .continuous
        v.clipsToBounds = true
        v.layer.masksToBounds = true
    }
}

extension View {
    /// Transparent liquid-glass capsule: glass background masked to the
    /// capsule shape plus a hairline border stroke following the same
    /// shape. No shadow and no solid backing, so content underneath
    /// stays visible through the glass and nothing rectangular can
    /// show at the corners.
    func glassCapsule(radius: CGFloat = 28) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(GlassBackground(cornerRadius: radius))
            .clipShape(shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5).allowsHitTesting(false))
    }
}

// MARK: - Avatar (UID url + page src fallback, cached/downsampled via ImageLoader)
struct AvatarView: View {
    var uid: Int?; var pageURL: String?; var size: CGFloat = 44; var name: String = ""
    @State private var image: UIImage?
    @State private var loadedKey = ""
    @State private var retryTick = 0
    private var identity: String { "\(uid ?? 0)|\(pageURL ?? "")" }
    private var defaultColor: Color {
        let palette: [Color] = [.orange, .blue, .green, .purple, .pink, .teal, .indigo, .brown]
        let seed = uid ?? name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        return palette[abs(seed) % palette.count]
    }
    var body: some View {
        Group {
            if let image, loadedKey == identity {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                // Locally generated default avatar (deterministic colour
                // from uid/name + silhouette) while loading / on failure —
                // never a blank circle.
                ZStack {
                    Circle().fill(LinearGradient(
                        colors: [defaultColor, defaultColor.opacity(0.65)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.52))
                        .foregroundColor(.white.opacity(0.92))
                        .offset(y: size * 0.06)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .task(id: "\(identity)#\(retryTick)") {
            let key = identity
            if loadedKey != key { image = nil }
            if let img = await ImageLoader.shared.avatar(uid: uid, pageURL: pageURL,
                                                         maxPixel: size * 3) {
                image = img; loadedKey = key
            }
        }
        .onAppear {
            // Failed before (placeholder showing): retry when it reappears.
            // Failures are never cached, so this can succeed next time.
            if image == nil || loadedKey != identity { retryTick += 1 }
        }
    }
}

/// 点头像/用户名进用户主页。用 Button + navigationDestination 而不是
/// NavigationLink，这样嵌在列表行/卡片的外层 Button 里也能独立响应，
/// 不会被外层进详情的点击吞掉。uid 为空时原样显示不可点。
struct UserProfileTap<Content: View>: View {
    var uid: Int?
    var name: String = ""
    @ViewBuilder var content: () -> Content
    @State private var go = false
    var body: some View {
        if let uid, uid > 0 {
            Button { go = true } label: { content() }
                .buttonStyle(.plain)
                .contentShape(Rectangle())
                .navigationDestination(isPresented: $go) {
                    UserProfileView(uid: uid, name: name)
                }
        } else {
            content()
        }
    }
}

struct RemoteImageView: View {
    var url: String; var maxHeight: CGFloat = 420
    @State private var image: UIImage?
    @State private var failed = false
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: maxHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else if failed {
                Label("图片加载失败，点击重试", systemImage: "photo")
                    .font(.footnote).foregroundColor(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 18)
                    .background(Color.secondary.opacity(0.08)).cornerRadius(10)
                    .onTapGesture { failed = false; Task { await load() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
            }
        }
        .task(id: url) { await load() }
    }
    private func load() async {
        let abs = url.hasPrefix("http") ? url : (url.hasPrefix("//") ? "https:" + url : NSConfig.base + url)
        image = await ImageLoader.shared.image(url: abs, maxPixel: 1200)
        failed = image == nil
    }
}

// MARK: - Post row (screenshot style)
struct PostRow: View {
    var post: PostSummary
    var titleLines: Int = 3
    /// 分块式：每条帖子一个圆角小框（浅灰底+灰色框线），页面白底。
    var card: Bool = false
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            UserProfileTap(uid: post.authorUID, name: post.author) {
                AvatarView(uid: post.authorUID, pageURL: post.avatarURL,
                           size: settings.compact ? 38 : 44, name: post.author)
            }
            VStack(alignment: .leading, spacing: settings.compact ? 2 : 4) {
                HStack(spacing: 6) {
                    if post.locked {
                        Label("已锁定", systemImage: "lock.fill")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.14)).cornerRadius(5)
                    }
                    Text(post.title)
                        .font(settings.font(16.5, weight: .medium))
                        .foregroundColor(local.readIDs.contains(post.id) ? .secondary : .primary)
                        .lineLimit(titleLines)
                    if post.pinned {
                        Image(systemName: "bookmark.fill").foregroundColor(.orange).font(.system(size: 14))
                    }
                    // 阅读等级徽标（发帖人设置）：Lv.1–Lv.6 / 私密，公开不显示
                    if let r = post.requiredLevel, r > 0 {
                        Text(r == 255 ? "私密" : "Lv.\(r)")
                            .font(.system(size: 11, weight: .medium)).foregroundColor(.orange)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14)).cornerRadius(5)
                    }
                }
                HStack(spacing: 4) {
                    if !post.author.isEmpty {
                        UserProfileTap(uid: post.authorUID, name: post.author) {
                            Text(post.author).font(settings.font(13))
                                .foregroundColor(.secondary).lineLimit(1)
                                .padding(.vertical, 2).contentShape(Rectangle())
                        }
                    }
                    Text(metaRest).font(settings.font(13)).foregroundColor(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if post.countsKnown != false {
                        Image(systemName: "eye").font(.system(size: 12)).foregroundColor(.secondary)
                        Text(formatCount(post.views)).font(settings.font(13)).foregroundColor(.secondary)
                        Image(systemName: "bubble.right").font(.system(size: 12)).foregroundColor(.secondary)
                        Text("\(post.comments)").font(settings.font(13)).foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, card ? 14 : 16)
        .padding(.vertical, settings.compact ? 7 : 10)
        .background(card ? Color.secondary.opacity(0.06) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: card ? 16 : 0))
        .overlay {
            if card {
                RoundedRectangle(cornerRadius: 16)
                    .stroke(Color.secondary.opacity(0.14), lineWidth: 1)
            }
        }
        .padding(.horizontal, card ? 12 : 0)
        .padding(.vertical, card ? 5 : 0)
        .contentShape(Rectangle())
        .onAppear {
            Task { await ImageLoader.shared.prefetchAvatars([(uid: post.authorUID, pageURL: post.avatarURL)]) }
        }
    }
    private var metaRest: String {
        let rest = [post.timeText, post.category].filter { !$0.isEmpty }.joined(separator: " · ")
        return post.author.isEmpty ? rest : "· \(rest)"
    }
}

// MARK: - 徽标（颜色固定，不随配色变：楼主/等级橙、特殊标签粉、Lv0 红）
struct OPBadge: View {
    var body: some View {
        Text("楼主").font(.system(size: 11, weight: .medium)).foregroundColor(.orange)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.orange.opacity(0.14)).cornerRadius(5)
            .fixedSize()
    }
}
struct LevelBadge: View {
    var level: Int
    var joinedDays: Int? = nil
    var body: some View {
        let c: Color = level == 0 ? .red : .orange
        Text(joinedDays.map { "Lv \(level) · \($0)天" } ?? "Lv \(level)")
            .font(.system(size: 11, weight: .medium)).foregroundColor(c)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(c.opacity(0.14)).cornerRadius(5)
            .fixedSize()
    }
}
struct RoleBadge: View {
    var text: String
    var body: some View {
        Text(text).font(.system(size: 11, weight: .medium)).foregroundColor(.pink)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.pink.opacity(0.14)).cornerRadius(5)
            .fixedSize()
    }
}
/// 特殊标签一排（中介/管理/版主等，粉色）。
struct RoleBadges: View {
    var roles: [String]
    var body: some View {
        ForEach(roles, id: \.self) { RoleBadge(text: $0) }
    }
}

// MARK: - Content blocks renderer
struct BlocksView: View {
    var blocks: [ContentBlock]
    /// @提及点击回调（uid, name）：导航由详情根视图统一接，
    /// 不能在每条评论的 BlocksView 里各自注册 navigationDestination
    /// （LazyVStack 里多份注册会互相冲突、点不动）。
    var onMention: ((Int, String) -> Void)? = nil
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { b in
                switch b.kind {
                case .paragraph:
                    if let link = b.linkURL, !link.contains("/space/"),
                       let u = URL(string: link.hasPrefix("http") ? link : NSConfig.base + link) {
                        Link(b.text, destination: u).font(settings.font(16)).foregroundColor(.orange)
                    } else {
                        // 不能开 textSelection：会吞掉 @提及链接的点击
                        Text(richText(b)).font(settings.font(16)).lineSpacing(4)
                    }
                case .heading(let lvl):
                    Text(richText(b)).font(settings.font(lvl <= 2 ? 20 : 17, weight: .bold))
                case .code:
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(b.text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            .padding(10)
                    }
                    .background(Color.secondary.opacity(0.1)).cornerRadius(8)
                case .quote:
                    HStack(alignment: .top, spacing: 8) {
                        Rectangle().fill(Color.orange.opacity(0.6)).frame(width: 3)
                        Text(richText(b)).font(settings.font(15)).foregroundColor(.secondary)
                    }
                case .image:
                    if let u = b.imageURL { RemoteImageView(url: u) }
                case .table:
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(b.text).font(.system(size: 13, design: .monospaced)).padding(10)
                    }
                    .background(Color.secondary.opacity(0.08)).cornerRadius(8)
                case .listItem:
                    Text(richText(b)).font(settings.font(16)).padding(.leading, 6)
                case .divider:
                    Divider()
                case .taskItem(let done):
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: done ? "checkmark.square.fill" : "square")
                            .foregroundColor(done ? .orange : .secondary)
                        Text(richText(b)).font(settings.font(16))
                            .foregroundColor(done ? .secondary : .primary)
                    }.padding(.leading, 6)
                case .details(let title):
                    VStack(alignment: .leading, spacing: 6) {
                        Label(title, systemImage: "chevron.right.circle")
                            .font(settings.font(16, weight: .semibold))
                        Text(richText(b)).font(settings.font(15)).foregroundColor(.secondary)
                            .padding(.leading, 14)
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.07)).cornerRadius(8)
                case .callout(let type):
                    VStack(alignment: .leading, spacing: 4) {
                        Text(type).font(settings.font(14, weight: .bold)).foregroundColor(.orange)
                        Text(richText(b)).font(settings.font(15))
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.08)).cornerRadius(8)
                    .overlay(Rectangle().fill(Color.orange).frame(width: 3), alignment: .leading)
                }
            }
        }
        .environment(\.openURL, OpenURLAction { url in
            // @提及自定义链接：seekly://user/{uid} 直接进主页；
            // seekly://mention/{name} 先按用户名解析 uid，解析不到不乱跳。
            guard url.scheme == "seekly" else { return .systemAction(url) }
            let name = url.pathComponents.dropFirst().first
                .map { $0.removingPercentEncoding ?? $0 } ?? ""
            if url.host == "user", let uid = Int(name), uid > 0 {
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first { $0.name == "name" }?.value ?? ""
                onMention?(uid, q)
            } else if url.host == "mention", !name.isEmpty {
                Task {
                    if let uid = await PostRepository().resolveUID(name: name) {
                        onMention?(uid, name)
                    }
                }
            }
            return .handled
        })
    }
    private func inlineMarkdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s)) ?? AttributedString(s)
    }
    /// 正文富文本：Markdown 渲染后把 @用户名 标橙色并挂主页链接。
    /// uid 优先用解析层从 HTML @链接（/space/{uid}）提取的映射；
    /// 纯文本 @ 走 seekly://mention/{name} 点击时按名解析。
    /// 邮箱（@ 前是字母数字/./%）、行内代码、已有链接里的 @ 不误伤。
    private func richText(_ b: ContentBlock) -> AttributedString {
        var attr = inlineMarkdown(b.text)
        let plain = String(attr.characters)
        guard plain.contains("@") else { return attr }
        // 受保护区间：已有链接 / 行内代码
        var protected: [Range<Int>] = []
        for run in attr.runs {
            let isCode = run.inlinePresentationIntent?.contains(.code) == true
            if run.link != nil || isCode {
                let lo = attr.characters.distance(from: attr.startIndex, to: run.range.lowerBound)
                let hi = attr.characters.distance(from: attr.startIndex, to: run.range.upperBound)
                protected.append(lo..<hi)
            }
        }
        let byName = Dictionary(b.mentions.map { ($0.name.lowercased(), $0.uid) },
                                uniquingKeysWith: { a, _ in a })
        let pattern = #"(?<![A-Za-z0-9._%+\-/@])@([A-Za-z0-9_\-\u4e00-\u9fff]{1,30})"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return attr }
        let ns = plain as NSString
        for m in re.matches(in: plain, range: NSRange(location: 0, length: ns.length)) {
            var name = ns.substring(with: m.range(at: 1))
            while name.hasSuffix("-") { name = String(name.dropLast()) }
            guard !name.isEmpty else { continue }
            let lo = plain.distance(from: plain.startIndex,
                                    to: Range(m.range, in: plain)?.lowerBound ?? plain.startIndex)
            let hi = lo + 1 + name.count
            if protected.contains(where: { $0.overlaps(lo..<hi) }) { continue }
            let start = attr.index(attr.startIndex, offsetByCharacters: lo)
            let end = attr.index(attr.startIndex, offsetByCharacters: hi)
            attr[start..<end].foregroundColor = .orange
            if let uid = byName[name.lowercased()] ?? nil {
                var comps = URLComponents()
                comps.scheme = "seekly"; comps.host = "user"; comps.path = "/\(uid)"
                comps.queryItems = [URLQueryItem(name: "name", value: name)]
                attr[start..<end].link = comps.url
            } else {
                var comps = URLComponents()
                comps.scheme = "seekly"; comps.host = "mention"
                comps.path = "/" + name
                attr[start..<end].link = comps.url
            }
        }
        return attr
    }
}

// MARK: - Markdown -> blocks (editor preview, NodeSeek-supported syntax only)
// Verified against NodeSeek's own Markdown compatibility test post
// (post-255160) and the tabs/details tutorial (post-661603): headings,
// bold/italic/strikethrough, quote, lists, task lists, table, divider,
// inline code, fenced code with language, image, LaTeX, callout
// (> [!NOTE] etc.), ::: details fold, :::: tabs. Highlight (==), sub/sup,
// spoiler (||), footnote were NOT confirmed on the forum, so the toolbar
// does not offer them.
enum MarkdownRender {
    static func blocks(_ md: String) -> [ContentBlock] {
        var out: [ContentBlock] = []
        let lines = md.components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let line = lines[i]; i += 1
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                var code: [String] = []
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[i]); i += 1
                }
                i += 1
                out.append(ContentBlock(kind: .code, text: code.joined(separator: "\n")))
                continue
            }
            if t.isEmpty { continue }
            if t.hasPrefix(":::"), t.contains("details") {
                let title = t.replacingOccurrences(of: ":::details", with: "")
                    .replacingOccurrences(of: "::: details", with: "")
                    .trimmingCharacters(in: .whitespaces)
                var body: [String] = []
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) != ":::" {
                    body.append(lines[i]); i += 1
                }
                i += 1
                out.append(ContentBlock(kind: .details(title.isEmpty ? "点击展开" : title),
                                        text: body.joined(separator: "\n")))
                continue
            }
            if t.hasPrefix("::::") || t.hasPrefix(":::tab-item") || t.hasPrefix("::: tab-item") {
                if t.contains("tab-item") {
                    let title = t.replacingOccurrences(of: ":::tab-item", with: "")
                        .replacingOccurrences(of: "::: tab-item", with: "")
                        .trimmingCharacters(in: .whitespaces)
                    var body: [String] = []
                    while i < lines.count {
                        let lt = lines[i].trimmingCharacters(in: .whitespaces)
                        if lt == ":::" || lt == "::::" || lt.contains("tab-item") { break }
                        body.append(lines[i]); i += 1
                    }
                    if i < lines.count, lines[i].trimmingCharacters(in: .whitespaces) == ":::" { i += 1 }
                    out.append(ContentBlock(kind: .details(title.isEmpty ? "标签" : title),
                                            text: body.joined(separator: "\n")))
                }
                continue
            }
            if t == ":::" { continue }
            if t.hasPrefix("> [!"), let close = t.range(of: "]") {
                let type = String(t[t.index(t.startIndex, offsetBy: 4)..<close.lowerBound])
                var body: [String] = []
                let rest = String(t[close.upperBound...]).trimmingCharacters(in: .whitespaces)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "+- "))
                if !rest.isEmpty { body.append(rest) }
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard lt.hasPrefix(">") else { break }
                    body.append(String(lt.dropFirst()).trimmingCharacters(in: .whitespaces)); i += 1
                }
                out.append(ContentBlock(kind: .callout(type), text: body.joined(separator: "\n")))
                continue
            }
            if t.hasPrefix("$$") {
                if t.hasSuffix("$$"), t.count > 4 {
                    out.append(ContentBlock(kind: .code, text: String(t.dropFirst(2).dropLast(2))))
                } else {
                    var body: [String] = [String(t.dropFirst(2))]
                    while i < lines.count, !lines[i].contains("$$") { body.append(lines[i]); i += 1 }
                    i += 1
                    out.append(ContentBlock(kind: .code, text: body.joined(separator: "\n")))
                }
                continue
            }
            if t.hasPrefix("#### ") { out.append(ContentBlock(kind: .heading(4), text: String(t.dropFirst(5)))) }
            else if t.hasPrefix("### ") { out.append(ContentBlock(kind: .heading(3), text: String(t.dropFirst(4)))) }
            else if t.hasPrefix("## ") { out.append(ContentBlock(kind: .heading(2), text: String(t.dropFirst(3)))) }
            else if t.hasPrefix("# ") { out.append(ContentBlock(kind: .heading(1), text: String(t.dropFirst(2)))) }
            else if t.hasPrefix("- [ ] ") { out.append(ContentBlock(kind: .taskItem(false), text: String(t.dropFirst(6)))) }
            else if t.hasPrefix("- [x] ") || t.hasPrefix("- [X] ") {
                out.append(ContentBlock(kind: .taskItem(true), text: String(t.dropFirst(6))))
            }
            else if t.hasPrefix("> ") || t == ">" {
                out.append(ContentBlock(kind: .quote, text: t == ">" ? "" : String(t.dropFirst(2))))
            }
            else if t == "---" || t == "***" { out.append(ContentBlock(kind: .divider, text: "")) }
            else if t.hasPrefix("- ") || t.hasPrefix("* ") { out.append(ContentBlock(kind: .listItem, text: "• " + String(t.dropFirst(2)))) }
            else if let m = t.range(of: #"^\d+\.\s"#, options: .regularExpression) {
                out.append(ContentBlock(kind: .listItem, text: t.replacingCharacters(in: m, with: String(t[m].dropLast(1)) + " ")))
            }
            else if let img = imageURL(in: t) {
                let textOnly = t.replacingOccurrences(of: "!\\[[^\\]]*\\]\\([^)]*\\)",
                                                      with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                if !textOnly.isEmpty { out.append(ContentBlock(kind: .paragraph, text: textOnly)) }
                out.append(ContentBlock(kind: .image, text: "", imageURL: img))
            }
            else if t.hasPrefix("|") { out.append(ContentBlock(kind: .table, text: t.replacingOccurrences(of: "|", with: " | "))) }
            else { out.append(ContentBlock(kind: .paragraph, text: t)) }
        }
        return out
    }
    private static func imageURL(in t: String) -> String? {
        guard let open = t.range(of: "!["),
              let mid = t.range(of: "](", range: open.upperBound..<t.endIndex),
              let close = t.range(of: ")", range: mid.upperBound..<t.endIndex) else { return nil }
        let url = String(t[mid.upperBound..<close.lowerBound])
            .trimmingCharacters(in: .whitespaces)
        return url.isEmpty ? nil : url
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
