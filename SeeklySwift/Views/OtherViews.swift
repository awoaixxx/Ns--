import SwiftUI
import WebKit

struct HistoryView: View {
    @ObservedObject var chrome: ScrollChromeController
    @EnvironmentObject var local: LocalStore
    @State private var target: PostListTarget?
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if local.history.isEmpty {
                        Text("暂无浏览历史").foregroundColor(.secondary).padding(40)
                    }
                    ForEach(local.history, id: \.listID) { post in
                        PostRow(post: post, card: true,
                                onOpen: { target = .post(post) },
                                onAuthorTap: { target = .user(uid: $0, name: $1) })
                    }
                    Color.clear.frame(height: 110)
                }
                .scrollChromeTracker(id: "history")
            }
            .scrollChrome(chrome, id: "history")
            .navigationTitle("历史")
            .toolbar {
                if !local.history.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button("清空") { local.clearHistory() }
                    }
                }
            }
            .postListDestination($target)
            .onChange(of: target?.id) { _, id in if id != nil { chrome.expand() } }
        }
    }
}

struct SearchView: View {
    @ObservedObject var chrome: ScrollChromeController
    @EnvironmentObject var local: LocalStore
    @EnvironmentObject var settings: AppSettings
    @State private var keyword = ""
    @State private var results: [PostSummary] = []
    @State private var loading = false
    @State private var error: String?
    @State private var target: PostListTarget?
    @State private var hot: [PostSummary] = []
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                        TextField("搜索帖子", text: $keyword)
                            .focused($focused).submitLabel(.search)
                            .onSubmit { Task { await search(keyword) } }
                        if !keyword.isEmpty {
                            Button { keyword = ""; results = [] } label: {
                                Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                            }
                        }
                    }
                    .padding(12).background(Color.secondary.opacity(0.1)).cornerRadius(14)
                    .padding(16)
                    if results.isEmpty && !loading && !hot.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "flame.fill").foregroundColor(.red)
                            Text("热榜").font(settings.font(15, weight: .semibold))
                            Spacer()
                        }.padding(.horizontal, 16).padding(.top, 4)
                        ForEach(Array(hot.prefix(10).enumerated()), id: \.element.id) { i, post in
                            HStack(spacing: 4) {
                                Text(verbatim: String(i + 1)).font(.system(size: 15, weight: .bold))
                                    .foregroundColor(i < 3 ? .red : .secondary).frame(width: 28)
                                    .contentShape(Rectangle())
                                    .onTapGesture { target = .post(post); local.recordView(post) }
                                PostRow(post: post,
                                        onOpen: { target = .post(post); local.recordView(post) },
                                        onAuthorTap: { target = .user(uid: $0, name: $1) })
                            }
                            Divider().padding(.leading, 16)
                        }
                    }
                    if results.isEmpty && !loading {
                        if !local.searchKeywords.isEmpty {
                            HStack {
                                Text("搜索历史").font(settings.font(15, weight: .semibold))
                                Spacer()
                                Button("清空") { local.clearKeywords() }.font(.footnote)
                            }.padding(.horizontal, 16)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), alignment: .leading)], spacing: 10) {
                                ForEach(local.searchKeywords, id: \.self) { k in
                                    Button(k) { keyword = k; Task { await search(k) } }
                                        .font(.footnote).padding(.horizontal, 12).padding(.vertical, 7)
                                        .background(Color.secondary.opacity(0.1)).cornerRadius(16)
                                        .foregroundColor(.primary)
                                }
                            }.padding(16)
                        }
                    }
                    if loading { ProgressView().padding(20) }
                    if let error { Text(error).font(.footnote).foregroundColor(.secondary).padding(16) }
                    ForEach(results, id: \.listID) { post in
                        PostRow(post: post, card: true,
                                onOpen: { target = .post(post); local.recordView(post) },
                                onAuthorTap: { target = .user(uid: $0, name: $1) })
                    }
                    Color.clear.frame(height: 110)
                }
                .scrollChromeTracker(id: "search")
            }
            .scrollChrome(chrome, id: "search")
            .navigationTitle(settings.t("搜索"))
            .postListDestination($target)
            .onChange(of: target?.id) { _, id in if id != nil { chrome.expand() } }
            .task { hot = (try? await PostRepository().hot()) ?? [] }
        }
    }
    private func search(_ k: String) async {
        let t = k.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        local.addKeyword(t); loading = true; error = nil
        defer { loading = false }
        do { results = try await PostRepository().search(t, page: 1)
            if results.isEmpty { error = "没有找到相关帖子" } }
        catch { self.error = error.localizedDescription }
    }
}

// MARK: - Messages
struct MessagesView: View {
    @ObservedObject var chrome: ScrollChromeController
    @EnvironmentObject var settings: AppSettings
    @State private var tab = 0 // 0私信 1回复 2@ 3系统
    @State private var threads: [MessageThread] = []
    @State private var notices: [NoticeItem] = []
    @State private var loading = false
    @State private var error: String?
    @State private var msgTarget: MsgTarget?
    enum MsgTarget: Identifiable, Hashable {
        case chat(MessageThread)
        case user(uid: Int, name: String)
        var id: String {
            switch self {
            case .chat(let t): return "c-\(t.uid)"
            case .user(let uid, let name): return "u-\(uid)-\(name)"
            }
        }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("私信").tag(0); Text("回复").tag(1); Text("@我").tag(2); Text("系统").tag(3)
                }
                .pickerStyle(.segmented).padding(14)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if loading { ProgressView().padding(24) }
                        if let error { Text(error).font(.footnote).foregroundColor(.secondary).padding(16) }
                        if tab == 0 {
                            ForEach(threads) { t in
                                HStack(spacing: 12) {
                                        UserProfileTap(uid: t.uid, name: sanitizedDisplayName(t.name, uid: t.uid),
                                                       onTap: { msgTarget = .user(uid: $0, name: $1) }) {
                                            AvatarView(uid: t.uid, pageURL: t.avatarURL, size: 46, name: sanitizedDisplayName(t.name, uid: t.uid))
                                        }
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack {
                                                UserProfileTap(uid: t.uid, name: sanitizedDisplayName(t.name, uid: t.uid),
                                                               onTap: { msgTarget = .user(uid: $0, name: $1) }) {
                                                    Text(sanitizedDisplayName(t.name, uid: t.uid))
                                                        .font(settings.font(15, weight: .semibold))
                                                        .foregroundColor(.primary)
                                                        .padding(.vertical, 2).contentShape(Rectangle())
                                                }
                                                Spacer()
                                                Text(t.timeText).font(.footnote).foregroundColor(.secondary)
                                            }
                                            HStack {
                                                Text(t.lastText).font(settings.font(14)).foregroundColor(.secondary).lineLimit(1)
                                                Spacer()
                                                if t.unread > 0 {
                                                    Text(verbatim: String(t.unread)).font(.caption2).foregroundColor(.white)
                                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                                        .background(Color.red).clipShape(Capsule())
                                                }
                                            }
                                        }
                                }
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                .contentShape(Rectangle())
                                .onTapGesture { msgTarget = .chat(t) }
                                Divider().padding(.leading, 74)
                            }
                            if threads.isEmpty && !loading && error == nil {
                                Text("暂无私信（未登录时为空）").foregroundColor(.secondary).padding(30)
                            }
                        } else {
                            ForEach(notices) { n in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        if n.unread { Circle().fill(Color.red).frame(width: 7, height: 7) }
                                        Text(n.title.isEmpty ? "通知" : n.title)
                                            .font(settings.font(15, weight: .semibold))
                                        Spacer()
                                        Text(n.timeText).font(.footnote).foregroundColor(.secondary)
                                    }
                                    Text(n.body).font(settings.font(14)).foregroundColor(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16).padding(.vertical, 10)
                                Divider().padding(.leading, 16)
                            }
                            if notices.isEmpty && !loading && error == nil {
                                Text("暂无通知").foregroundColor(.secondary).padding(30)
                            }
                        }
                        Color.clear.frame(height: 110)
                    }
                    .scrollChromeTracker(id: "messages")
                }
                .scrollChrome(chrome, id: "messages")
                .refreshable { chrome.expand(); await load() }
                .scrollBounceBehavior(.always)
            }
            .navigationTitle(settings.t("消息"))
            .navigationDestination(item: $msgTarget) { t in
                switch t {
                case .chat(let thread): ChatView(thread: thread)
                case .user(let uid, let name): UserProfileView(uid: uid, name: name)
                }
            }
            .task(id: tab) { await load() }
        }
    }
    private func load() async {
        loading = true; error = nil; defer { loading = false }
        do {
            if tab == 0 { threads = try await MessageRepository().threads() }
            else {
                let type = ["", "reply", "mention", "system"][tab]
                notices = try await MessageRepository().notifications(type: type)
            }
        } catch { self.error = error.localizedDescription }
    }
}

struct ChatView: View {
    var thread: MessageThread
    @EnvironmentObject var settings: AppSettings
    @State private var messages: [ChatMessage] = []
    @State private var text = ""
    @State private var error: String?
    @State private var sending = false
    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(messages) { m in
                            HStack {
                                if m.mine { Spacer() }
                                VStack(alignment: m.mine ? .trailing : .leading, spacing: 2) {
                                    Text(m.text).font(settings.font(15))
                                        .padding(.horizontal, 12).padding(.vertical, 8)
                                        .background(m.mine ? Color.orange : Color.secondary.opacity(0.14))
                                        .foregroundColor(m.mine ? .white : .primary)
                                        .cornerRadius(16)
                                    Text(m.timeText).font(.caption2).foregroundColor(.secondary)
                                }
                                if !m.mine { Spacer() }
                            }.id(m.id)
                        }
                    }.padding(16)
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            if let error { Text(error).font(.footnote).foregroundColor(.red).padding(.horizontal, 16) }
            HStack(spacing: 10) {
                TextField("发送私信", text: $text, axis: .vertical).lineLimit(1...4)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Color.secondary.opacity(0.1)).cornerRadius(20)
                Button(sending ? "…" : settings.t("发送")) { Task { await send() } }
                    .disabled(sending || text.trimmingCharacters(in: .whitespaces).isEmpty)
                    .foregroundColor(settings.accent)
            }.padding(12)
        }
        .navigationTitle(sanitizedDisplayName(thread.name, uid: thread.uid)).navigationBarTitleDisplayMode(.inline)
        .hidesBottomBar()
        .task { await load() }
    }
    private func load() async {
        do { messages = try await MessageRepository().conversation(uid: thread.uid) }
        catch { self.error = error.localizedDescription }
    }
    private func send() async {
        sending = true; defer { sending = false }
        do {
            try await MessageRepository().send(uid: thread.uid, content: text)
            messages.append(ChatMessage(id: UUID().uuidString, mine: true, text: text, timeText: "just now"))
            text = ""
        } catch { self.error = "发送失败：\(error.localizedDescription)" }
    }
}

// MARK: - User profile
struct UserProfileView: View {
    /// uid=0 表示按用户名直推进来（@点击），主页内先解析 uid，
    /// 解析中显示加载、失败可重试，绝不退回 WebView。
    @State var uid: Int
    var name: String
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var session: SessionStore
    @Environment(\.dismiss) var dismiss
    @State private var user: NSUser?
    @State private var tab = 0   // 0概况 1主题帖 2评论（照 Seekly 别人主页）
    @State private var posts: [PostSummary] = []
    @State private var comments: [PostSummary] = []
    @State private var loading = true
    @State private var error: String?
    @State private var following = false
    @State private var selected: PostSummary?
    @State private var toast: String?
    /// 介绍/签名/Readme 的 @ 与站内帖子链接共用单一目的地
    /// （同详情页，照 NS Connect 单一 push 路线）。
    @State private var target: ProfileTarget?
    enum ProfileTarget: Identifiable, Hashable {
        case mention(uid: Int, name: String)
        case post(pid: Int)
        var id: String {
            switch self {
            case .mention(let uid, let name): return "u-\(uid)-\(name)"
            case .post(let pid): return "p-\(pid)"
            }
        }
    }
    private var displayName: String {
        // 传入的真用户名优先于占位名，资料没拉到时也不显示「用户{uid}」
        if let u = user, !isPlaceholderName(u.name) { return u.displayName }
        if !isPlaceholderName(name) { return sanitizedDisplayName(name, uid: uid) }
        return sanitizedDisplayName(user?.name ?? name, uid: uid)
    }
    private var isSelf: Bool { session.currentUser?.uid == uid }
    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                header
                if !isSelf { actionButtons }
                tabBar
                if loading { ProgressView().padding(24) }
                if let error {
                    HStack(spacing: 10) {
                        Text(error).font(.footnote).foregroundColor(.secondary)
                        Button("重试") { Task { await load() } }
                            .font(.footnote.weight(.semibold))
                    }.padding(.horizontal, 16)
                }
                switch tab {
                case 1:
                    if posts.isEmpty && !loading {
                        Text("暂无主题帖").foregroundColor(.secondary).padding(30)
                    }
                    // 间隙收紧：小框上下各 4pt 内距、行间不再叠加 VStack 间距
                    VStack(spacing: 0) {
                        ForEach(posts, id: \.listID) { post in
                            PostRow(post: withAuthor(post), card: true, dense: true,
                                    onOpen: { selected = post },
                                    onAuthorTap: { target = .mention(uid: $0, name: $1) })
                        }
                    }
                case 2:
                    if comments.isEmpty && !loading {
                        Text("暂无评论").foregroundColor(.secondary).padding(30)
                    }
                    VStack(spacing: 8) {
                    ForEach(comments, id: \.listID) { row in
                        Button { selected = row } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.title).font(settings.font(15, weight: .medium))
                                    .foregroundColor(.primary).lineLimit(2)
                                if !row.category.isEmpty {
                                    Text(row.category).font(settings.font(14))
                                        .foregroundColor(.secondary).lineLimit(2)
                                }
                                if !row.timeText.isEmpty {
                                    Text(row.timeText).font(.footnote).foregroundColor(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(Color.secondary.opacity(0.07))
                            .cornerRadius(14)
                            .padding(.horizontal, 12)
                        }.buttonStyle(.plain)
                    }
                    }
                default:
                    overview
                }
                Color.clear.frame(height: 30)
            }
            .padding(.top, 8)
        }
        .background(Color.secondary.opacity(0.06))
        .hidesBottomBar()
        .navigationBarHidden(true)
        .safeAreaInset(edge: .top) { topBar }
        .navigationDestination(item: $selected) { PostDetailView(summary: $0) }
        // @/签名链接照视频正常推入，不用 fullScreenCover
        .navigationDestination(item: $target) { t in
            switch t {
            case .mention(let uid, let name):
                UserProfileView(uid: uid, name: name)
            case .post(let pid):
                PostDetailView(summary: PostSummary(
                    id: pid, title: "", author: "", authorUID: nil,
                    avatarURL: nil, level: nil, timeText: "", category: "",
                    views: 0, comments: 0, countsKnown: false))
            }
        }
        .task { await load() }
        .task(id: tab) { await loadTab() }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.footnote).foregroundColor(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color.black.opacity(0.75)).cornerRadius(16)
                    .padding(.bottom, 30)
            }
        }
    }
    /// 顶栏：返回圆钮 / 用户名 / ···圆钮（菜单只放真实动作）。
    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary).frame(width: 40, height: 40)
            }.glassCapsule(radius: 20)
            Spacer()
            Text(displayName).font(settings.font(16, weight: .semibold)).lineLimit(1)
            Spacer()
            Menu {
                Button("复制主页链接") {
                    UIPasteboard.general.string = "\(NSConfig.base)/space/\(uid)"
                    showToast("已复制主页链接")
                }
                Button("复制 UID") {
                    UIPasteboard.general.string = "\(uid)"
                    showToast("已复制 UID")
                }
                if !isSelf {
                    Button("屏蔽该用户", role: .destructive) {
                        Task {
                            do {
                                try await PostRepository().blockMember(name: displayName)
                                showToast("已屏蔽")
                            } catch { showToast("屏蔽失败") }
                        }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.primary).frame(width: 40, height: 40)
            }.glassCapsule(radius: 20)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
    }
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                AvatarView(uid: uid, pageURL: user?.avatarURL, size: 72, name: displayName)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(displayName).font(settings.font(19, weight: .bold))
                            .foregroundColor(.primary).lineLimit(1)
                        // 等级只显示真值：没拉到显示加载中/重试，绝不假 Lv0
                        if let lv = user?.level {
                            LevelBadge(level: lv)
                        } else if loading {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini)
                                Text("加载中").font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.12)).cornerRadius(5)
                        } else {
                            Button { Task { await load() } } label: {
                                Text("等级加载失败 · 重试")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.12))
                                    .cornerRadius(5)
                            }.buttonStyle(.plain)
                        }
                        RoleBadges(roles: user?.roles ?? [])
                        Spacer()
                    }
                    Text(verbatim: metaLine).font(.footnote).foregroundColor(.secondary)
                }
            }
            HStack(spacing: 0) {
                stat(user?.follows, "关注")
                stat(user?.fans, "粉丝")
                stat(user?.postCount, "主题帖")
                stat(user?.commentCount, "评论")
            }
        }
        .padding(16)
        .background(Color(.systemBackground))
        .cornerRadius(16)
        .padding(.horizontal, 12)
    }
    private var metaLine: String {
        var parts = uid > 0 ? ["UID \(uid)"] : [String]()
        if let days = user?.joinedDays { parts.append("加入 \(days) 天") }
        return parts.joined(separator: " · ")
    }
    private func stat(_ value: Int?, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value.map(String.init) ?? (loading ? "…" : "—"))
                .font(settings.font(16, weight: .bold)).foregroundColor(.primary)
            Text(label).font(.footnote).foregroundColor(.secondary)
        }.frame(maxWidth: .infinity)
    }
    private var actionButtons: some View {
        HStack(spacing: 12) {
            Button {
                Task {
                    do {
                        try await ActionRepository().follow(uid: uid)
                        following.toggle()
                        if var u = user {
                            u.fans = max(0, (u.fans ?? 0) + (following ? 1 : -1))
                            user = u
                        }
                    } catch { showToast("操作失败") }
                }
            } label: {
                Text(following ? "已关注" : "关注")
                    .font(settings.font(15, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .background(following ? Color.secondary.opacity(0.15) : settings.accent)
                    .foregroundColor(following ? .primary : .white)
                    .cornerRadius(12)
            }
            NavigationLink {
                ChatView(thread: MessageThread(uid: uid, name: displayName,
                                               avatarURL: user?.avatarURL,
                                               lastText: "", timeText: ""))
            } label: {
                Text("私信").font(settings.font(15, weight: .semibold))
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .background(Color(.systemBackground))
                    .foregroundColor(.primary)
                    .overlay(RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.secondary.opacity(0.25)))
                    .cornerRadius(12)
            }
        }.padding(.horizontal, 12)
    }
    private var tabBar: some View {
        HStack(spacing: 4) {
            ForEach(Array(["概况", "主题帖", "评论"].enumerated()), id: \.offset) { i, title in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { tab = i }
                } label: {
                    Text(title).font(settings.font(14, weight: tab == i ? .semibold : .regular))
                        .frame(maxWidth: .infinity).padding(.vertical, 8)
                        .background(tab == i ? Color.primary : Color.clear)
                        .foregroundColor(tab == i ? Color(.systemBackground) : .secondary)
                        .cornerRadius(10)
                }.buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Color.secondary.opacity(0.12))
        .cornerRadius(13)
        .padding(.horizontal, 12)
    }
    private var overview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("介绍").font(settings.font(15, weight: .semibold))
            // 介绍/签名/Readme 富文本：链接和 @ 都可点
            if let bio = user?.bio, !bio.isEmpty {
                RichTextView(text: bio, fontSize: 15, color: .primary,
                             onMention: { target = .mention(uid: $0, name: $1) },
                             onPost: { target = .post(pid: $0) })
            }
            if let sig = user?.signature, !sig.isEmpty {
                RichTextView(text: sig, fontSize: 14, color: .orange,
                             onMention: { target = .mention(uid: $0, name: $1) },
                             onPost: { target = .post(pid: $0) })
            }
            if let readme = user?.readme, !readme.isEmpty {
                RichTextView(text: readme, fontSize: 14, color: .secondary,
                             onMention: { target = .mention(uid: $0, name: $1) },
                             onPost: { target = .post(pid: $0) })
            }
            if (user?.bio ?? "").isEmpty && (user?.signature ?? "").isEmpty
                && (user?.readme ?? "").isEmpty && !loading {
                Text("这个人很懒，什么都没写").font(settings.font(14)).foregroundColor(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.systemBackground))
        .cornerRadius(16)
        .padding(.horizontal, 12)
    }
    /// 主题帖行补作者 meta（list-discussions 不回作者/时间，框内只有
    /// 标题撑大框；作者用主页用户名，时间字段接口有则已在仓库层填）。
    private func withAuthor(_ post: PostSummary) -> PostSummary {
        var p = post
        if p.author.isEmpty { p.author = displayName }
        if p.authorUID == nil { p.authorUID = uid }
        if p.avatarURL == nil { p.avatarURL = "/avatar/\(uid).png" }
        return p
    }
    private func showToast(_ text: String) {
        toast = text
        Task { try? await Task.sleep(nanoseconds: 1_600_000_000); toast = nil }
    }
    private func load() async {
        loading = true; error = nil; defer { loading = false }
        if uid <= 0 {
            if let resolved = await PostRepository().resolveUID(name: name) {
                uid = resolved
            } else {
                error = "用户主页加载失败"; return
            }
        }
        do {
            let u = try await PostRepository().user(uid: uid)
            user = u; following = u.following
        } catch { self.error = error.localizedDescription }
    }
    private func loadTab() async {
        if tab == 1 && posts.isEmpty {
            posts = (try? await PostRepository().userPosts(uid: uid, tab: "posts", page: 1)) ?? []
        } else if tab == 2 && comments.isEmpty {
            comments = (try? await PostRepository().userPosts(uid: uid, tab: "comments", page: 1)) ?? []
        }
    }
}
