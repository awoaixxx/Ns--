import SwiftUI
import PhotosUI

/// 点赞/鸡腿/点踩/收藏点击后的确认弹窗（sry 要求：先弹窗确认，
/// 点确认才发请求）。点赞/鸡腿/点踩只有 add、不可取消
/// （对照 NS Connect：已 clicked 时直接报「该帖子已点赞」等），
/// 已操作时弹窗只告知、不发请求；收藏 add/remove 可切换。
struct ReactionConfirm: Identifiable {
    let id = UUID()
    var kind: String
    var message: String
    /// nil = 只告知（已操作），无确认按钮。
    var confirmTitle: String?
    static func make(kind: String, isPost: Bool, active: Bool,
                     favorited: Bool = false) -> ReactionConfirm {
        let target = isPost ? "这篇帖子" : "这条回复"
        switch kind {
        case "like":
            return active
                ? ReactionConfirm(kind: kind, message: "已经点过赞了，点赞不能取消。", confirmTitle: nil)
                : ReactionConfirm(kind: kind, message: "确定给\(target)点赞？点赞后不能取消。", confirmTitle: "点赞")
        case "chicken":
            return active
                ? ReactionConfirm(kind: kind, message: "已经投过鸡腿了，鸡腿不能取消。", confirmTitle: nil)
                : ReactionConfirm(kind: kind, message: "确定给\(target)投鸡腿？投出后不能取消。", confirmTitle: "投鸡腿")
        case "dislike":
            return active
                ? ReactionConfirm(kind: kind, message: "已经点过踩了，点踩不能取消。", confirmTitle: nil)
                : ReactionConfirm(kind: kind, message: "确定给\(target)点踩？点踩后不能取消。", confirmTitle: "点踩")
        default: // favorite
            return favorited
                ? ReactionConfirm(kind: kind, message: "确定取消收藏这篇帖子？", confirmTitle: "取消收藏")
                : ReactionConfirm(kind: kind, message: "确定收藏这篇帖子？", confirmTitle: "收藏")
        }
    }
    var doneToast: String {
        switch kind {
        case "like": return "已点赞"
        case "chicken": return "已投鸡腿"
        case "dislike": return "已点踩"
        default: return "已收藏"
        }
    }
}

@MainActor
final class DetailViewModel: ObservableObject {
    @Published var detail: PostDetail?
    @Published var loading = false
    @Published var refreshing = false
    @Published var error: String?
    @Published var loadedPages = 1
    /// 已加载各页的平铺评论（按楼层索引）：楼中楼建树的数据源。
    /// 子楼常在父楼的下一页，跨页合并后嵌套关系才不断。
    @Published private(set) var allByFloor: [Int: CommentItem] = [:]
    /// 当前页评论楼层（翻页模式的根楼范围）。
    @Published private(set) var currentPageFloors: [Int] = []
    let postID: Int
    init(postID: Int) { self.postID = postID }
    private func ingest(_ d: PostDetail, reset: Bool) {
        if reset { allByFloor = [:] }
        for c in d.comments { allByFloor[c.floor] = c }
        currentPageFloors = d.comments.map { $0.floor }
    }
    func load() async {
        loading = true; defer { loading = false }
        do {
            let d = try await PostRepository().detail(id: postID, page: 1)
            detail = d; ingest(d, reset: true)
            loadedPages = 1; error = nil
        } catch { self.error = error.localizedDescription }
    }
    func loadNextPage() async {
        guard let d = detail, loadedPages < d.totalPages, !loading else { return }
        loading = true; defer { loading = false }
        do {
            let next = try await PostRepository().detail(id: postID, page: loadedPages + 1)
            var merged = d
            let ids = Set(d.comments.map { $0.id })
            merged.comments += next.comments.filter { !ids.contains($0.id) }
            merged.totalPages = next.totalPages
            detail = merged; ingest(next, reset: false); loadedPages += 1
        } catch { self.error = error.localizedDescription }
    }
    func goPage(_ p: Int) async {
        loading = true; defer { loading = false }
        do {
            var d = try await PostRepository().detail(id: postID, page: p)
            preserveMain(into: &d)
            detail = d; ingest(d, reset: false)
            loadedPages = p
        } catch { self.error = error.localizedDescription }
    }

    /// 底部「刷新最新回复」：不跳回顶部、不清已加载评论，
    /// 楼中楼展开状态靠行 identity 保留。
    /// 翻页模式刷新当前页并更新总页数；连续滚动模式拉最后一页
    /// 拿新总页数，中间缺的页补齐合并，新回复直接接在后面。
    func refreshLatest(pageMode: Bool) async {
        guard !refreshing else { return }
        guard let d = detail else { await load(); return }
        refreshing = true
        defer { refreshing = false }
        do {
            if pageMode {
                let page = loadedPages
                var nd = try await PostRepository().detail(id: postID, page: page)
                preserveMain(into: &nd)
                detail = nd
                ingest(nd, reset: false)
                loadedPages = page
            } else if d.totalPages <= 1 {
                var nd = try await PostRepository().detail(id: postID, page: 1)
                preserveMain(into: &nd)
                if nd.totalPages <= 1 {
                    detail = nd
                    ingest(nd, reset: true)
                    loadedPages = 1
                } else {
                    // 已有新页：主楼用新数据，继续走下面补页逻辑
                    detail = nd
                    ingest(nd, reset: false)
                    loadedPages = 1
                    let last = try await PostRepository().detail(
                        id: postID, page: nd.totalPages)
                    await refreshLatestPages(from: last)
                }
            } else {
                let last = try await PostRepository().detail(
                    id: postID, page: d.totalPages)
                await refreshLatestPages(from: last)
            }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    /// last 为刚拉到的原最后一页（带新总页数/总回复数）。
    private func refreshLatestPages(from last: PostDetail) async {
        guard var merged = detail else { return }
        let newTotal = max(last.totalPages, 1)
        if newTotal > loadedPages + 1 {
            for page in (loadedPages + 1)..<newTotal {
                if let extra = try? await PostRepository().detail(id: postID, page: page) {
                    ingest(extra, reset: false)
                }
            }
        }
        ingest(last, reset: false)
        merged.totalPages = newTotal
        merged.totalComments = last.totalComments
        merged.comments = allByFloor.values.sorted { $0.floor < $1.floor }
        detail = merged
        // 连续滚动已补齐到最后一页
        loadedPages = newTotal
    }

    /// 后续页没有主楼节点，解析出的主楼计数/状态是 0/false，
    /// 换页/刷新时保留已加载的主楼反应数据，不显示假 0。
    private func preserveMain(into nd: inout PostDetail) {
        guard nd.mainCommentID == nil, let old = detail else { return }
        nd.likes = old.likes; nd.chicken = old.chicken
        nd.dislikes = old.dislikes; nd.favorites = old.favorites
        nd.favorited = old.favorited; nd.liked = old.liked
        nd.chickenGiven = old.chickenGiven; nd.disliked = old.disliked
        nd.mainCommentID = old.mainCommentID
    }
    /// 主楼反应成功后即时更新数量与选中态。current 为服务端
    /// 返回的最新数量（点赞/鸡腿/点踩 current、收藏
    /// postCollectionCount），没带时按 +1/-1。
    func applyMainReaction(kind: String, current: Int?) {
        guard var d = detail else { return }
        switch kind {
        case "like": d.liked = true; d.likes = current ?? d.likes + 1
        case "chicken": d.chickenGiven = true; d.chicken = current ?? d.chicken + 1
        case "dislike": d.disliked = true; d.dislikes = current ?? d.dislikes + 1
        case "favorite":
            d.favorited = true; d.favorites = current ?? d.favorites + 1
        case "unfavorite":
            d.favorited = false
            d.favorites = current ?? max(0, d.favorites - 1)
        default: break
        }
        detail = d
    }
    /// 评论/楼中楼反应成功后即时更新（allByFloor 是建树数据源，
    /// detail.comments 同步一份）。
    func applyCommentReaction(commentID: Int, kind: String, current: Int?) {
        func bump(_ c: inout CommentItem) {
            switch kind {
            case "like": c.liked = true; c.likes = current ?? c.likes + 1
            case "chicken": c.chickenGiven = true; c.chicken = current ?? c.chicken + 1
            case "dislike": c.disliked = true; c.dislikes = current ?? c.dislikes + 1
            default: break
            }
        }
        for (floor, var c) in allByFloor where c.commentID == commentID {
            bump(&c); allByFloor[floor] = c
        }
        if var d = detail {
            for i in d.comments.indices where d.comments[i].commentID == commentID {
                bump(&d.comments[i])
            }
            detail = d
        }
    }

    /// 楼中楼只套一层：根楼下全部后代（回复根楼的、回复子楼的、
    /// 更深的）平铺在同一层 children 里，不再逐层嵌套，子楼从
    /// 主列表移除、不重复；每个根楼线程只有一个展开/收起。
    /// 连续滚动：全部已加载评论建树，父楼未加载的子楼暂作根楼。
    /// 翻页：根楼只取当前页（父楼不在本页的子楼在本页作根楼显示，
    /// 带「回复 @对方」），其后代从全部已加载页里平铺挂在它下一层。
    func commentTree(pageMode: Bool) -> [CommentItem] {
        let all = allByFloor
        var childrenOf: [Int: [CommentItem]] = [:]
        for c in all.values {
            if let p = c.parentFloor, p != c.floor, all[p] != nil {
                childrenOf[p, default: []].append(c)
            }
        }
        /// 某楼下的全部后代（不限层数）。
        func descendants(of floor: Int) -> [CommentItem] {
            (childrenOf[floor] ?? []).flatMap { [$0] + descendants(of: $0.floor) }
        }
        // 只套一层：全部后代按楼层号平铺在根楼下一层，子楼自身
        // children 清空，不再有各自的展开/收起，一条不丢。
        // 父楼层号一定小于子楼（解析层保证），递归不会成环。
        func build(_ c: CommentItem) -> CommentItem {
            var out = c
            out.children = descendants(of: c.floor)
                .sorted { $0.floor < $1.floor }
                .map { var child = $0; child.children = []; return child }
            return out
        }
        let rootFloors: [Int]
        if pageMode {
            let pageSet = Set(currentPageFloors)
            rootFloors = currentPageFloors.filter { f in
                guard let c = all[f] else { return false }
                guard let p = c.parentFloor else { return true }
                return !pageSet.contains(p)
            }
        } else {
            rootFloors = all.values
                .filter { $0.parentFloor == nil || all[$0.parentFloor!] == nil }
                .map { $0.floor }
        }
        return rootFloors.sorted().compactMap { all[$0] }
            .map { build($0) }
    }
}

struct PostDetailView: View {
    var summary: PostSummary
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var settings: AppSettings
    @StateObject private var vm: DetailViewModel
    @State private var showShare = false
    @State private var showEditPost = false
    @State private var pendingReaction: ReactionConfirm?
    @State private var reacting = false
    @State private var showLogin = false
    @State private var showReply = false
    @State private var replyText = ""
    @State private var sending = false
    @State private var toast: String?
    @State private var translated: String?
    @State private var translating = false
    @State private var showStickers = false
    /// @提及/签名链接导航目标：照 Seekly 视频正常推入对方主页
    /// （右滑推入、左滑返回），不用 fullScreenCover。
    /// 之前点不动的根因是站内链接没被 openURL 拦截（1.1.1 已修），
    /// 不是目的地注册冲突；本目标类型与行内头像/用户名的
    /// isPresented 目的地、列表的 PostSummary 目的地类型各不相同，
    /// 同栈多份注册互不干扰。
    /// 详情内全部原生跳转（正文/引用/楼中楼/签名 @、头像/用户名、
    /// 站内帖子链接）共用这一个目的地，照 NS Connect
    /// showDetailDestination 单一 pushViewController 路线。
    /// 旧版 mention/post 两个 navigationDestination(item:) 再叠
    /// 每行头像/用户名的 isPresented 目的地与菜单 NavigationLink，
    /// 同栈多份注册真机推送不可靠，@ 点击落到网页。
    @State private var target: DetailTarget?
    enum DetailTarget: Identifiable, Hashable {
        case mention(uid: Int, name: String)
        case post(pid: Int)
        var id: String {
            switch self {
            case .mention(let uid, let name): return "u-\(uid)-\(name)"
            case .post(let pid): return "p-\(pid)"
            }
        }
    }
    @State private var photoItem: PhotosPickerItem?
    @State private var showPhotoPicker = false
    @State private var showNodeImageAuth = false
    @State private var uploadingImage = false
    @FocusState private var replyFocused: Bool
    @EnvironmentObject var local: LocalStore
    @EnvironmentObject var session: SessionStore

    init(summary: PostSummary) {
        self.summary = summary
        _vm = StateObject(wrappedValue: DetailViewModel(postID: summary.id))
    }
    var body: some View {
        VStack(spacing: 0) {
            topBar
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let d = vm.detail {
                        content(d)
                    } else if vm.loading {
                        ProgressView().frame(maxWidth: .infinity).padding(40)
                    } else if let e = vm.error {
                        VStack(spacing: 10) {
                            Text(e).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                            Button("重试") { Task { await vm.load() } }
                        }.frame(maxWidth: .infinity).padding(30)
                    }
                }
            }
            .refreshable { await vm.load() }
            .scrollBounceBehavior(.always)
            replyBar
        }
        .hidesBottomBar()
        .navigationBarHidden(true)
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
        .sheet(isPresented: $showShare) {
            ShareSheet(items: ["\(summary.title)\n\(NSConfig.base)/post-\(summary.id)-1"])
        }
        .sheet(isPresented: $showReply) {
            EditorSheet(mode: .reply(postID: summary.id, initial: replyText,
                                     expandFormats: true)) {
                replyText = ""
                Task { await vm.load() }
            }
            .presentationDetents([.large])
        }
        .sheet(isPresented: $showNodeImageAuth) {
            NodeImageAuthSheet { showPhotoPicker = true }
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    uploadingImage = true
                    do {
                        let url = try await ActionRepository().uploadImage(
                            data: data, filename: "image.jpg") { _ in }
                        if !replyText.isEmpty && !replyText.hasSuffix("\n") { replyText += "\n" }
                        replyText += "![图片](\(url))\n"
                        replyFocused = true
                    } catch { toast = "图片上传失败：\(error.localizedDescription)" }
                    uploadingImage = false
                }
                photoItem = nil
            }
        }
        .sheet(isPresented: $showEditPost) {
            if let d = vm.detail {
                EditorSheet(mode: .editPost(postID: d.id, title: d.title,
                                            content: d.rawContent,
                                            category: Category.fromSlug(d.categorySlug) ?? .daily,
                                            rank: d.requiredLevel ?? summary.requiredLevel ?? 0)) {
                    Task { await vm.load() }
                }
            }
        }
        // 提示与确认共用一个 alert：同视图叠两个 alert 修饰符
        // 真机可能只认一个，确认弹窗会弹不出来。
        .alert(Text(pendingReaction != nil ? "确认操作" : "提示"),
               isPresented: Binding(
                get: { toast != nil || pendingReaction != nil },
                set: { if !$0 { toast = nil; pendingReaction = nil } })) {
            if let pending = pendingReaction, let confirmTitle = pending.confirmTitle {
                Button("取消", role: .cancel) {}
                Button(confirmTitle) {
                    Task { await performReaction(pending) }
                }
            } else {
                Button("好", role: .cancel) {}
            }
        } message: {
            Text(pendingReaction?.message ?? toast ?? "")
        }
        .sheet(isPresented: $showLogin) { LoginSheet() }
        .task { if vm.detail == nil { await vm.load() } }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold))
                    .frame(width: 44, height: 44)
            }.glassCapsule(radius: 22)
            Spacer()
            if settings.translateEnabled {
                Button { Task { await translate() } } label: {
                    if translating { ProgressView() }
                    else { Image(systemName: "character.bubble").font(.system(size: 16)) }
                }
                .frame(width: 44, height: 44).glassCapsule(radius: 22)
            }
            HStack(spacing: 18) {
                Menu {
                    Button {
                        UIPasteboard.general.string = "\(NSConfig.base)/post-\(summary.id)-1"
                        toast = "帖子链接已复制"
                    } label: { Label("复制帖子链接", systemImage: "link") }
                    Button {
                        UIPasteboard.general.string = "\(summary.id)"
                        toast = "帖子 ID 已复制"
                    } label: { Label("复制帖子 ID", systemImage: "number") }
                } label: { Image(systemName: "square.and.arrow.up") }
                Menu {
                    Button {
                        UIPasteboard.general.string = "\(NSConfig.base)/post-\(summary.id)-1"
                        toast = "帖子链接已复制"
                    } label: { Label("复制帖子链接", systemImage: "link") }
                    Button {
                        UIPasteboard.general.string = "\(summary.id)"
                        toast = "帖子 ID 已复制"
                    } label: { Label("复制帖子 ID", systemImage: "number") }
                    Button { Task { await vm.load() } } label: { Label("刷新", systemImage: "arrow.clockwise") }
                    Button { showReply = true } label: { Label("回复（编辑器）", systemImage: "square.and.pencil") }
                    if let d = vm.detail, let uid = d.authorUID ?? summary.authorUID,
                       uid == session.currentUser?.uid {
                        Button { showEditPost = true } label: { Label("编辑帖子", systemImage: "pencil") }
                    }
                } label: { Image(systemName: "ellipsis") }
            }
            .font(.system(size: 16, weight: .medium))
            .padding(.horizontal, 18).frame(height: 44)
            .glassCapsule(radius: 22)
        }
        .foregroundColor(.primary)
        .padding(.horizontal, 14).padding(.vertical, 8)
    }

    @ViewBuilder private func content(_ d: PostDetail) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                Text(d.title.isEmpty ? summary.title : d.title)
                    .font(settings.font(23, weight: .bold)).lineSpacing(3)
                if let r = d.requiredLevel ?? summary.requiredLevel, r > 0 {
                    Text(r == 255 ? "私密" : "Lv.\(r)")
                        .font(.system(size: 12, weight: .medium)).foregroundColor(.orange)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14)).cornerRadius(5)
                        .padding(.top, 4)
                }
            }
            HStack(spacing: 10) {
                UserProfileTap(uid: d.authorUID ?? summary.authorUID,
                               name: d.author.isEmpty ? summary.author : d.author,
                               onTap: { target = .mention(uid: $0, name: $1) }) {
                    AvatarView(uid: d.authorUID ?? summary.authorUID, pageURL: d.avatarURL ?? summary.avatarURL,
                               size: 42, name: d.author)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        UserProfileTap(uid: d.authorUID ?? summary.authorUID,
                                       name: d.author.isEmpty ? summary.author : d.author,
                                       onTap: { target = .mention(uid: $0, name: $1) }) {
                            Text(d.author.isEmpty ? summary.author : d.author)
                                .font(settings.font(15, weight: .semibold))
                                .foregroundColor(.primary)
                                .padding(.vertical, 2).contentShape(Rectangle())
                        }
                        OPBadge()
                        if let lv = d.level ?? summary.level {
                            LevelBadge(level: lv, joinedDays: d.authorJoinedDays)
                        }
                        RoleBadges(roles: d.authorRoles)
                    }
                    Text(d.timeText).font(settings.font(13)).foregroundColor(.secondary)
                }
                Spacer()
            }
            if let translated {
                Text(translated).font(settings.font(16)).lineSpacing(4)
                    .padding(12).background(Color.orange.opacity(0.07)).cornerRadius(10)
            } else {
                BlocksView(blocks: d.blocks,
                           onMention: { target = .mention(uid: $0, name: $1) },
                           onPost: { target = .post(pid: $0) })
            }
            if let lottery = LotteryInfo(detail: d, fallbackTitle: summary.title) {
                LotteryCard(info: lottery,
                            onMention: { target = .mention(uid: $0, name: $1) })
            }
            actionRow(d)
        }
        .padding(16)

        Rectangle().fill(Color.secondary.opacity(0.1)).frame(height: 10)
        HStack {
            Text(verbatim: "\(d.totalComments) 条回复").font(settings.font(15, weight: .medium)).foregroundColor(.secondary)
            Spacer()
            Text(verbatim: "已加载 \(vm.loadedPages)/\(max(d.totalPages, 1)) 页")
                .font(settings.font(13)).foregroundColor(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        Divider()

        ForEach(vm.commentTree(pageMode: settings.commentMode != "scroll")) { c in
            CommentRow(comment: c, postID: d.id, onChanged: { Task { await vm.load() } },
                       onMention: { target = .mention(uid: $0, name: $1) },
                       onPost: { target = .post(pid: $0) },
                       onReacted: { cid, kind, current in
                           vm.applyCommentReaction(commentID: cid, kind: kind,
                                                   current: current)
                       })
            Divider().padding(.leading, 16)
        }
        if settings.commentMode == "scroll" {
            if vm.loadedPages < d.totalPages {
                ProgressView().frame(maxWidth: .infinity).padding(16)
                    .task { await vm.loadNextPage() }
            }
        } else {
            HStack(spacing: 16) {
                Button("上一页") { Task { await vm.goPage(max(1, vm.loadedPages - 1)) } }
                    .disabled(vm.loadedPages <= 1)
                Text(verbatim: "\(vm.loadedPages)/\(max(d.totalPages, 1))").foregroundColor(.secondary)
                Button("下一页") { Task { await vm.goPage(min(d.totalPages, vm.loadedPages + 1)) } }
                    .disabled(vm.loadedPages >= d.totalPages)
            }
            .frame(maxWidth: .infinity).padding(16)
        }
        // 截图同款：浅灰带 + 居中浅灰胶囊「刷新最新回复」
        HStack {
            Spacer()
            Button {
                Task {
                    await vm.refreshLatest(
                        pageMode: settings.commentMode != "scroll")
                }
            } label: {
                HStack(spacing: 6) {
                    if vm.refreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(vm.refreshing ? "刷新中…" : "刷新最新回复")
                }
                .font(settings.font(15))
                .foregroundColor(.secondary)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Color.secondary.opacity(0.14))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(vm.refreshing)
            Spacer()
        }
        .padding(.vertical, 18)
        .background(Color.secondary.opacity(0.07))
        Color.clear.frame(height: 20)
    }

    /// 主楼四个动作：点赞/鸡腿/点踩/收藏，数量常显（含 0，
    /// 不加千分位），已操作橙色高亮。点击先弹确认弹窗，
    /// 确认才发请求；未登录先走登录页，不发无效请求。
    private func actionRow(_ d: PostDetail) -> some View {
        HStack {
            reactionButton(icon: d.liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                           count: d.likes, active: d.liked) {
                requestReaction(kind: "like", active: d.liked)
            }
            Spacer()
            reactionButton(icon: nil, count: d.chicken, active: d.chickenGiven) {
                requestReaction(kind: "chicken", active: d.chickenGiven)
            }
            Spacer()
            reactionButton(icon: d.disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                           count: d.dislikes, active: d.disliked) {
                requestReaction(kind: "dislike", active: d.disliked)
            }
            Spacer()
            reactionButton(icon: d.favorited ? "star.fill" : "star",
                           count: d.favorites, active: d.favorited) {
                requestReaction(kind: "favorite", active: d.favorited,
                                favorited: d.favorited)
            }
        }
        .font(settings.font(15))
        .padding(.vertical, 4)
        .disabled(reacting)
    }
    private func reactionButton(icon: String?, count: Int, active: Bool,
                                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) } else { Text("🍗") }
                Text(verbatim: String(count))
            }
            .foregroundColor(active ? .orange : .secondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(active ? Color.orange.opacity(0.14) : Color.clear)
            .clipShape(Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func requestReaction(kind: String, active: Bool,
                                 favorited: Bool = false) {
        guard session.isLoggedIn || session.currentUser != nil else {
            showLogin = true
            return
        }
        pendingReaction = .make(kind: kind, isPost: true, active: active,
                                favorited: favorited)
    }
    private func performReaction(_ pending: ReactionConfirm) async {
        guard let d = vm.detail, !reacting else { return }
        reacting = true
        defer { reacting = false }
        do {
            let repo = ActionRepository()
            let current: Int?
            if pending.kind == "favorite" {
                if d.favorited {
                    current = try await repo.unfavorite(postID: d.id)
                    vm.applyMainReaction(kind: "unfavorite", current: current)
                    toast = "已取消收藏"
                    return
                }
                current = try await repo.react(postID: d.id, kind: "favorite")
            } else if let cid = d.mainCommentID {
                current = try await repo.reactComment(
                    commentID: cid, kind: pending.kind, postID: d.id)
            } else {
                current = try await repo.react(postID: d.id, kind: pending.kind)
            }
            vm.applyMainReaction(kind: pending.kind, current: current)
            toast = pending.doneToast
        } catch {
            // 失败不改数量/选中态，弹服务端真实错误
            toast = "操作失败：\(error.localizedDescription)"
        }
    }
    private func translate() async {
        guard let d = vm.detail else { return }
        translating = true; defer { translating = false }
        let text = d.blocks.map { $0.text }.filter { !$0.isEmpty }.joined(separator: "\n")
        do { translated = try await TranslateService().translate(text) }
        catch { toast = error.localizedDescription }
    }

    private var replyBar: some View {
        VStack(spacing: 0) {
            if showStickers {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 8) {
                    ForEach(local.stickers, id: \.self) { s in
                        Button(s) { replyText += s }.font(.system(size: 26))
                    }
                }.padding(10)
            }
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    TextField(settings.t("写下你的回复"), text: $replyText, axis: .vertical)
                        .lineLimit(1...4).focused($replyFocused)
                        .font(settings.font(15))
                    Button { showStickers.toggle() } label: {
                        Image(systemName: "face.smiling").foregroundColor(.secondary)
                    }
                    // 图片按钮只上传图片（直传 NodeImage 插入回复框），
                    // 与展开大编辑器分开，不混在一起。
                    Button {
                        if NodeImageKey.isAuthorized { showPhotoPicker = true }
                        else { showNodeImageAuth = true }
                    } label: {
                        if uploadingImage {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "photo").foregroundColor(.secondary)
                        }
                    }
                    .accessibilityLabel("上传图片")
                    .disabled(uploadingImage)
                    // 独立展开图标（四角框）：打开大编辑界面用更多格式，
                    // 带入回复框已输入内容。
                    Button { replyFocused = false; showReply = true } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(.secondary)
                    }
                    .accessibilityLabel("展开编辑")
                    if replyFocused {
                        Button { replyFocused = false } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                        .accessibilityLabel("收起键盘")
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.secondary.opacity(0.1)).cornerRadius(22)
                if !replyText.trimmingCharacters(in: .whitespaces).isEmpty {
                    Button(sending ? "…" : settings.t("发送")) { Task { await sendQuick() } }
                        .font(settings.font(15, weight: .semibold)).foregroundColor(settings.accent)
                        .disabled(sending)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
        }
        .background(.ultraThinMaterial)
    }
    private func sendQuick() async {
        sending = true; defer { sending = false }
        do {
            try await ActionRepository().reply(postID: summary.id, content: replyText)
            replyText = ""; replyFocused = false
            await vm.load()
        } catch {
            toast = "发送失败：\(error.localizedDescription)\n内容已保留，可点展开图标用完整编辑器重试"
        }
    }
}

struct CommentRow: View {
    var comment: CommentItem
    var postID: Int
    var onChanged: () -> Void
    var onMention: ((Int, String) -> Void)? = nil
    var onPost: ((Int) -> Void)? = nil
    /// 评论反应成功回调（commentID, kind, 服务端最新数量）。
    var onReacted: ((Int, String, Int?) -> Void)? = nil
    /// 楼中楼深度（0=主列表根楼，1=平铺子楼）；只套一层。
    var depth: Int = 0
    /// 根楼作者（子楼实际回复根楼时「回复 @对方」点按带 uid 直推）。
    var parentName: String? = nil
    var parentUID: Int? = nil
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var session: SessionStore
    @State private var pendingReaction: ReactionConfirm?
    @State private var reacting = false
    @State private var showLogin = false
    @State private var expanded: Bool
    @State private var showEdit = false
    @State private var showReply = false
    @State private var showShare = false
    @State private var toast: String?
    init(comment: CommentItem, postID: Int, onChanged: @escaping () -> Void,
         onMention: ((Int, String) -> Void)? = nil,
         onPost: ((Int) -> Void)? = nil,
         onReacted: ((Int, String, Int?) -> Void)? = nil,
         depth: Int = 0, parentName: String? = nil, parentUID: Int? = nil) {
        self.comment = comment; self.postID = postID; self.onChanged = onChanged
        self.onMention = onMention
        self.onPost = onPost
        self.onReacted = onReacted
        self.depth = depth; self.parentName = parentName; self.parentUID = parentUID
        _expanded = State(initialValue: AppSettings.shared.autoExpand)
    }
    /// 显示的「回复 @对方」：嵌套层用父楼作者；根楼若父楼不在本页
    /// （翻页模式）用解析出的 replyToName，关系不断。
    private var replyTo: String? {
        // 只显示本楼实际回复的人：平铺子楼的回复对象可能是同层
        // 另一子楼，不是根楼，不能拿根楼作者兜底显示错人。
        if depth > 0 { return comment.replyToName }
        return comment.parentFloor != nil ? comment.replyToName : nil
    }
    /// 嵌套层剥掉指向父楼的引用块和前导 @楼层前缀，只留正文；
    /// 引用别处内容的引用块保留；剥空则保留原文。
    private var displayBlocks: [ContentBlock] {
        guard depth > 0, let parent = comment.parentFloor else { return comment.blocks }
        var blocks = comment.blocks
        if let first = blocks.first, case .quote = first.kind,
           HTMLParse.replyHead(in: first.text, postID: postID)?.floor == parent {
            blocks.removeFirst()
        }
        if let idx = blocks.firstIndex(where: {
            if case .paragraph = $0.kind { return true }; return false
        }), let head = HTMLParse.replyHead(in: blocks[idx].text, postID: postID),
           head.floor == parent {
            blocks[idx].text = (blocks[idx].text as NSString)
                .substring(from: head.length)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if blocks[idx].text.isEmpty { blocks.remove(at: idx) }
        }
        return blocks.isEmpty ? comment.blocks : blocks
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                UserProfileTap(uid: comment.authorUID, name: comment.author,
                               onTap: onMention) {
                    AvatarView(uid: comment.authorUID, pageURL: comment.avatarURL,
                               size: depth > 0 ? 36 : 40, name: comment.author)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        UserProfileTap(uid: comment.authorUID, name: comment.author,
                                       onTap: onMention) {
                            Text(comment.author)
                                .font(settings.font(15, weight: .semibold))
                                .foregroundColor(.primary)
                                .padding(.vertical, 2).contentShape(Rectangle())
                        }
                        if comment.isOP { OPBadge() }
                        if let lv = comment.level {
                            LevelBadge(level: lv, joinedDays: comment.joinedDays)
                        }
                        RoleBadges(roles: comment.roles)
                    }
                    Text(comment.timeText).font(settings.font(13)).foregroundColor(.secondary)
                }
                Spacer()
                Button { showShare = true } label: { Image(systemName: "arrowshape.turn.up.right") }
                Menu {
                    Button { showReply = true } label: { Label("回复", systemImage: "arrowshape.turn.up.left") }
                    Button { showEdit = true } label: { Label("重新编辑", systemImage: "pencil") }
                    Button {
                        UIPasteboard.general.string = comment.rawText; toast = "已复制"
                    } label: { Label("复制内容", systemImage: "doc.on.doc") }
                    Button {
                        onMention?(comment.authorUID ?? 0, comment.author)
                    } label: {
                        Label("查看主页", systemImage: "person")
                    }
                } label: { Image(systemName: "ellipsis") }
                Text(verbatim: "#\(comment.floor)").font(settings.font(13)).foregroundColor(.secondary)
            }
            .font(.system(size: 14)).foregroundColor(.secondary)
            if let replyTo {
                Button {
                    // uid 已知直推；未知按名直推内部主页（主页内
                    // 解析），不等网络解析、解析失败也不落网页。
                    onMention?(replyTo == parentName ? (parentUID ?? 0) : 0, replyTo)
                } label: {
                    Text("回复 @\(replyTo)")
                        .font(settings.font(13)).foregroundColor(.secondary)
                        .padding(.vertical, 2).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            BlocksView(blocks: displayBlocks, onMention: onMention, onPost: onPost)
            if settings.showSignature, let sig = comment.signature, !sig.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Divider().frame(width: 60)
                    // 签名富文本：链接可点（站内进主页/帖子，外链浏览器），@可点
                    RichTextView(text: sig, fontSize: 14, color: .orange,
                                 onMention: onMention, onPost: onPost)
                }
            }
            HStack {
                commentReactionButton(
                    icon: comment.liked ? "hand.thumbsup.fill" : "hand.thumbsup",
                    count: comment.likes, active: comment.liked, kind: "like")
                Spacer()
                commentReactionButton(icon: nil, count: comment.chicken,
                                      active: comment.chickenGiven, kind: "chicken")
                Spacer()
                commentReactionButton(
                    icon: comment.disliked ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                    count: comment.dislikes, active: comment.disliked, kind: "dislike")
                Spacer()
                Button(settings.t("回复")) { showReply = true }
            }
            .font(settings.font(14)).foregroundColor(.secondary)
            .disabled(reacting)
            if !comment.children.isEmpty {
                // 楼中楼只套一层：全部后代同一缩进+竖线平铺在根楼下；
                // 整个线程只有一个展开/收起，在嵌套块底部
                // （「— 收起 ∧」），默认展开与否由设置
                // 「自动展开楼中楼」决定。子楼 children 为空，
                // 不再有各自的展开/收起。
                HStack(alignment: .top, spacing: 12) {
                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 1.5)
                    VStack(alignment: .leading, spacing: 0) {
                        if expanded {
                            ForEach(comment.children) { child in
                                CommentRow(comment: child, postID: postID,
                                           onChanged: onChanged,
                                           onMention: onMention, onPost: onPost,
                                           onReacted: onReacted,
                                           depth: depth + 1,
                                           parentName: comment.author,
                                           parentUID: comment.authorUID)
                                if child.id != comment.children.last?.id {
                                    Divider()
                                }
                            }
                        }
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { expanded.toggle() }
                        } label: {
                            HStack(spacing: 6) {
                                Text(expanded ? "— 收起" : "— 展开 \(comment.children.count) 条回复")
                                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 11))
                            }
                            .font(settings.font(13)).foregroundColor(.secondary)
                            .padding(.vertical, 6).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 8)
            }
        }
        .padding(.horizontal, depth > 0 ? 0 : 16)
        .padding(.vertical, depth > 0 ? 10 : 12)
        .sheet(isPresented: $showEdit) {
            EditorSheet(mode: .edit(commentID: comment.id, initial: comment.rawText)) { onChanged() }
        }
        .sheet(isPresented: $showReply) {
            // 回复某楼预填 @作者 [#楼层](链接) 前缀（站点/NS Connect
            // 的回复格式），发出去才形成楼中楼关系。
            EditorSheet(mode: .reply(postID: postID,
                                     initial: "@\(comment.author) [#\(comment.floor)](/post-\(postID)-\((max(comment.floor, 1) - 1) / 10 + 1)#\(comment.floor)) ",
                                     expandFormats: false)) { onChanged() }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: ["\(comment.author)：\(comment.rawText)\n\(NSConfig.base)/post-\(postID)-1"])
        }
        // 提示与确认共用一个 alert：同视图叠两个 alert 修饰符
        // 真机可能只认一个，确认弹窗会弹不出来。
        .alert(Text(pendingReaction != nil ? "确认操作" : "提示"),
               isPresented: Binding(
                get: { toast != nil || pendingReaction != nil },
                set: { if !$0 { toast = nil; pendingReaction = nil } })) {
            if let pending = pendingReaction, let confirmTitle = pending.confirmTitle {
                Button("取消", role: .cancel) {}
                Button(confirmTitle) {
                    Task { await performReaction(pending) }
                }
            } else {
                Button("好", role: .cancel) {}
            }
        } message: {
            Text(pendingReaction?.message ?? toast ?? "")
        }
        .sheet(isPresented: $showLogin) { LoginSheet() }
    }
    private func commentReactionButton(icon: String?, count: Int,
                                       active: Bool, kind: String) -> some View {
        Button {
            guard session.isLoggedIn || session.currentUser != nil else {
                showLogin = true
                return
            }
            guard comment.commentID != nil else {
                toast = "这条回复没有服务端 ID，无法操作"
                return
            }
            pendingReaction = .make(kind: kind, isPost: false, active: active)
        } label: {
            HStack(spacing: 4) {
                if let icon { Image(systemName: icon) } else { Text("🍗") }
                Text(verbatim: String(count))
            }
            .foregroundColor(active ? .orange : .secondary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(active ? Color.orange.opacity(0.14) : Color.clear)
            .clipShape(Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    private func performReaction(_ pending: ReactionConfirm) async {
        guard let cid = comment.commentID, !reacting else { return }
        reacting = true
        defer { reacting = false }
        do {
            let current = try await ActionRepository().reactComment(
                commentID: cid, kind: pending.kind, postID: postID)
            onReacted?(cid, pending.kind, current)
            toast = pending.doneToast
        } catch {
            toast = "操作失败：\(error.localizedDescription)"
        }
    }
}
