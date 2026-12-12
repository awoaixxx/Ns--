import SwiftUI
import UIKit

// MARK: - Liquid glass background (iOS 26 UIGlassEffect, fallback frosted)
struct GlassBackground: UIViewRepresentable {
    var cornerRadius: CGFloat = 28
    func makeUIView(context: Context) -> UIVisualEffectView {
        let v: UIVisualEffectView
        if #available(iOS 26.0, *),
           let glassClass = NSClassFromString("UIGlassEffect") as? UIVisualEffect.Type {
            // Runtime lookup: UIGlassEffect exists on iOS 26+ devices even when
            // built with an older SDK that doesn't declare it.
            v = UIVisualEffectView(effect: glassClass.init())
        } else {
            v = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterial))
        }
        v.layer.cornerRadius = cornerRadius
        v.layer.cornerCurve = .continuous
        v.clipsToBounds = true
        v.layer.borderWidth = 0.6
        v.layer.borderColor = UIColor.white.withAlphaComponent(0.45).cgColor
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: UIVisualEffectView, context: Context) {
        v.layer.cornerRadius = cornerRadius
        v.layer.borderColor = UIColor.label.withAlphaComponent(0.12).cgColor
    }
}

extension View {
    func glassCapsule(radius: CGFloat = 28) -> some View {
        background(GlassBackground(cornerRadius: radius))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
    }
}

// MARK: - Avatar (UID url + page src fallback, cached/downsampled via ImageLoader)
struct AvatarView: View {
    var uid: Int?; var pageURL: String?; var size: CGFloat = 44; var name: String = ""
    @State private var image: UIImage?
    @State private var loadedKey = ""
    @State private var retryTick = 0
    private var identity: String { "\(uid ?? 0)|\(pageURL ?? "")" }
    var body: some View {
        Group {
            if let image, loadedKey == identity {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Circle().fill(Color.orange.opacity(0.18))
                    Text(String(name.prefix(1)).uppercased())
                        .font(.system(size: size * 0.42, weight: .semibold)).foregroundColor(.orange)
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
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(uid: post.authorUID, pageURL: post.avatarURL,
                       size: settings.compact ? 36 : 44, name: post.author)
            VStack(alignment: .leading, spacing: settings.compact ? 2 : 5) {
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
                        .lineLimit(1)
                    if post.pinned {
                        Image(systemName: "bookmark.fill").foregroundColor(settings.accent).font(.system(size: 14))
                    }
                    if let lv = post.level {
                        Text("Lv.\(lv)").font(.system(size: 11, weight: .medium)).foregroundColor(settings.accent)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(settings.accent.opacity(0.14)).cornerRadius(5)
                    }
                }
                HStack(spacing: 4) {
                    Text(metaText).font(settings.font(13)).foregroundColor(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    Image(systemName: "eye").font(.system(size: 12)).foregroundColor(.secondary)
                    Text(formatCount(post.views)).font(settings.font(13)).foregroundColor(.secondary)
                    Image(systemName: "bubble.right").font(.system(size: 12)).foregroundColor(.secondary)
                    Text("\(post.comments)").font(settings.font(13)).foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, settings.compact ? 8 : 12)
        .contentShape(Rectangle())
        .onAppear {
            Task { await ImageLoader.shared.prefetchAvatars([(uid: post.authorUID, pageURL: post.avatarURL)]) }
        }
    }
    private var metaText: String {
        [post.author, post.timeText, post.category].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Content blocks renderer
struct BlocksView: View {
    var blocks: [ContentBlock]
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { b in
                switch b.kind {
                case .paragraph:
                    if let link = b.linkURL, let u = URL(string: link.hasPrefix("http") ? link : NSConfig.base + link) {
                        Link(b.text, destination: u).font(settings.font(16)).foregroundColor(settings.accent)
                    } else {
                        Text(inlineMarkdown(b.text)).font(settings.font(16)).lineSpacing(4)
                            .textSelection(.enabled)
                    }
                case .heading(let lvl):
                    Text(b.text).font(settings.font(lvl <= 2 ? 20 : 17, weight: .bold))
                case .code:
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(b.text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
                            .padding(10)
                    }
                    .background(Color.secondary.opacity(0.1)).cornerRadius(8)
                case .quote:
                    HStack(alignment: .top, spacing: 8) {
                        Rectangle().fill(settings.accent.opacity(0.6)).frame(width: 3)
                        Text(b.text).font(settings.font(15)).foregroundColor(.secondary)
                    }
                case .image:
                    if let u = b.imageURL { RemoteImageView(url: u) }
                case .table:
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(b.text).font(.system(size: 13, design: .monospaced)).padding(10)
                    }
                    .background(Color.secondary.opacity(0.08)).cornerRadius(8)
                case .listItem:
                    Text(inlineMarkdown(b.text)).font(settings.font(16)).padding(.leading, 6)
                case .divider:
                    Divider()
                }
            }
        }
    }
    private func inlineMarkdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s)) ?? AttributedString(s)
    }
}

// MARK: - Markdown -> blocks (editor preview, NodeSeek style)
enum MarkdownRender {
    static func blocks(_ md: String) -> [ContentBlock] {
        var out: [ContentBlock] = []
        var inCode = false; var codeLines: [String] = []
        for line in md.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if inCode { out.append(ContentBlock(kind: .code, text: codeLines.joined(separator: "\n"))); codeLines = [] }
                inCode.toggle(); continue
            }
            if inCode { codeLines.append(line); continue }
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if t.hasPrefix("### ") { out.append(ContentBlock(kind: .heading(3), text: String(t.dropFirst(4)))) }
            else if t.hasPrefix("## ") { out.append(ContentBlock(kind: .heading(2), text: String(t.dropFirst(3)))) }
            else if t.hasPrefix("# ") { out.append(ContentBlock(kind: .heading(1), text: String(t.dropFirst(2)))) }
            else if t.hasPrefix("> ") { out.append(ContentBlock(kind: .quote, text: String(t.dropFirst(2)))) }
            else if t == "---" || t == "***" { out.append(ContentBlock(kind: .divider, text: "")) }
            else if t.hasPrefix("- ") || t.hasPrefix("* ") { out.append(ContentBlock(kind: .listItem, text: "• " + String(t.dropFirst(2)))) }
            else if let m = t.range(of: #"^\d+\.\s"#, options: .regularExpression) {
                out.append(ContentBlock(kind: .listItem, text: t.replacingCharacters(in: m, with: String(t[m].dropLast(1)) + " ")))
            }
            else if t.hasPrefix("![") , let open = t.range(of: "]("), let close = t.range(of: ")", range: open.upperBound..<t.endIndex) {
                out.append(ContentBlock(kind: .image, text: "", imageURL: String(t[open.upperBound..<close.lowerBound])))
            }
            else if t.hasPrefix("|") { out.append(ContentBlock(kind: .table, text: t.replacingOccurrences(of: "|", with: " | "))) }
            else { out.append(ContentBlock(kind: .paragraph, text: t)) }
        }
        if inCode && !codeLines.isEmpty { out.append(ContentBlock(kind: .code, text: codeLines.joined(separator: "\n"))) }
        return out
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
