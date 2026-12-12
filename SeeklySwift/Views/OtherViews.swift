import SwiftUI
import WebKit

struct HistoryView: View {
    @ObservedObject var chrome: ScrollChromeController
    @EnvironmentObject var local: LocalStore
    @State private var selected: PostSummary?
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if local.history.isEmpty {
                        Text("暂无浏览历史").foregroundColor(.secondary).padding(40)
                    }
                    ForEach(local.history, id: \.listID) { post in
                        Button { selected = post } label: { PostRow(post: post, card: true) }
                            .buttonStyle(.plain)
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
            .navigationDestination(item: $selected) { PostDetailView(summary: $0) }
            .onChange(of: selected?.id) { _, id in if id != nil { chrome.expand() } }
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
    @State private var selected: PostSummary?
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
                            Button { selected = post; local.recordView(post) } label: {
                                HStack(spacing: 4) {
                                    Text("\(i + 1)").font(.system(size: 15, weight: .bold))
                                        .foregroundColor(i < 3 ? .red : .secondary).frame(width: 28)
                                    PostRow(post: post)
                                }
                            }.buttonStyle(.plain)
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
                        Button { selected = post; local.recordView(post) } label: {
                            PostRow(post: post, card: true)
                        }
                        .buttonStyle(.plain)
                    }
                    Color.clear.frame(height: 110)
                }
                .scrollChromeTracker(id: "search")
            }
            .scrollChrome(chrome, id: "search")
            .navigationTitle(settings.t("搜索"))
            .navigationDestination(item: $selected) { PostDetailView(summary: $0) }
            .onChange(of: selected?.id) { _, id in if id != nil { chrome.expand() } }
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
                                NavigationLink { ChatView(thread: t) } label: {
                                    HStack(spacing: 12) {
                                        UserProfileTap(uid: t.uid, name: sanitizedDisplayName(t.name, uid: t.uid)) {
                                            AvatarView(uid: t.uid, pageURL: t.avatarURL, size: 46, name: sanitizedDisplayName(t.name, uid: t.uid))
                                        }
                                        VStack(alignment: .leading, spacing: 3) {
                                            HStack {
                                                UserProfileTap(uid: t.uid, name: sanitizedDisplayName(t.name, uid: t.uid)) {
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
                                                    Text("\(t.unread)").font(.caption2).foregroundColor(.white)
                                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                                        .background(Color.red).clipShape(Capsule())
                                                }
                                            }
                                        }
                                    }.padding(.horizontal, 16).padding(.vertical, 10)
                                }.buttonStyle(.plain)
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
            }
            .navigationTitle(settings.t("消息"))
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
                                        .background(m.mine ? settings.accent : Color.secondary.opacity(0.14))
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
    var uid: Int; var name: String = ""
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore
    @State private var user: NSUser?
    @State private var tab = "posts"
    @State private var posts: [PostSummary] = []
    @State private var error: String?
    @State private var toast: String?
    @State private var selected: PostSummary?
    /// 标题与头部一律显示真用户名：接口名是占位时用传入的真名，
    /// 都没有才退回「用户{uid}」，绝不显示「NodeSeek-用户空间」。
    private var displayName: String {
        if let u = user, !isPlaceholderName(u.name) { return u.displayName }
        let passed = sanitizedDisplayName(name, uid: uid)
        if !isPlaceholderName(passed) { return passed }
        return user?.displayName ?? passed
    }
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                VStack(spacing: 10) {
                    AvatarView(uid: uid, pageURL: user?.avatarURL, size: 76, name: displayName)
                    HStack(spacing: 6) {
                        Text(displayName).font(settings.font(19, weight: .bold))
                        if let lv = user?.level {
                            Text("Lv \(lv)").font(.system(size: 11)).foregroundColor(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.secondary.opacity(0.14)).cornerRadius(5)
                        }
                    }
                    Text(metaLine).font(.footnote).foregroundColor(.secondary)
                    if let bio = user?.bio, !bio.isEmpty {
                        Text(bio).font(settings.font(14)).foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    if let sig = user?.signature, !sig.isEmpty {
                        Text(sig).font(settings.font(14)).foregroundColor(settings.accent)
                    }
                    HStack(spacing: 14) {
                        Button(user?.following == true ? "已关注" : "关注") { Task { await follow() } }
                            .padding(.horizontal, 22).padding(.vertical, 8)
                            .background(settings.accent).foregroundColor(.white).cornerRadius(20)
                        NavigationLink {
                            ChatView(thread: MessageThread(uid: uid, name: displayName,
                                                           avatarURL: user?.avatarURL, lastText: "", timeText: ""))
                        } label: {
                            Text("私信").padding(.horizontal, 22).padding(.vertical, 8)
                                .background(Color.secondary.opacity(0.12)).cornerRadius(20)
                                .foregroundColor(.primary)
                        }
                    }
                }.padding(20)
                Picker("", selection: $tab) {
                    Text("帖子").tag("posts"); Text("收藏").tag("favorites")
                    Text("评论").tag("comments"); Text("关注").tag("following")
                }
                .pickerStyle(.segmented).padding(.horizontal, 16).padding(.bottom, 8)
                if let error { Text(error).font(.footnote).foregroundColor(.secondary).padding(16) }
                ForEach(posts, id: \.listID) { post in
                    Button { selected = post; local.recordView(post) } label: { PostRow(post: post) }
                        .buttonStyle(.plain)
                    Divider().padding(.leading, 16)
                }
                if posts.isEmpty && error == nil { Text("暂无内容").foregroundColor(.secondary).padding(24) }
            }
        }
        .navigationTitle(displayName).navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                }
                .accessibilityLabel("返回")
            }
        }
        .hidesBottomBar()
        .navigationDestination(item: $selected) { PostDetailView(summary: $0) }
        .alert("提示", isPresented: .constant(toast != nil)) { Button("好") { toast = nil } }
            message: { Text(toast ?? "") }
        .task { await loadUser() }
        .task(id: tab) { await loadPosts() }
    }
    private var metaLine: String {
        var parts = ["UID \(uid)"]
        if let d = user?.joinedDays { parts.append("加入 \(d) 天") }
        if let f = user?.follows { parts.append("关注 \(f)") }
        if let f = user?.fans { parts.append("粉丝 \(f)") }
        return parts.joined(separator: " · ")
    }
    private func loadUser() async {
        do { user = try await PostRepository().user(uid: uid) }
        catch { self.error = error.localizedDescription }
    }
    private func loadPosts() async {
        posts = (try? await PostRepository().userPosts(uid: uid, tab: tab, page: 1)) ?? []
    }
    private func follow() async {
        do {
            try await ActionRepository().follow(uid: uid)
            user?.following.toggle(); toast = "操作成功"
        } catch { toast = "操作失败：\(error.localizedDescription)" }
    }
}
