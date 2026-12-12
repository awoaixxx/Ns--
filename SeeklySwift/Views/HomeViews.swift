import SwiftUI

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var posts: [PostSummary] = []
    @Published var pinned: [PostSummary] = []
    @Published var loading = false
    @Published var error: String?
    @Published var category: Category = .all
    @Published var sort: SortMode = .newPost
    private var page = 1
    private var ended = false
    private let repo = PostRepository()

    func load(reset: Bool = true) async {
        if loading && !reset { return }
        if reset { page = 1; ended = false }
        loading = true; defer { loading = false }
        do {
            let result = try await repo.homeList(category: category, sort: sort, page: page)
            let list = result.posts
            if reset { posts = list; pinned = result.pinned } else {
                let ids = Set(posts.map { $0.id })
                posts += list.filter { !ids.contains($0.id) }
            }
            if list.isEmpty { ended = true }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    func loadMoreIfNeeded(current: PostSummary) async {
        guard !ended, !loading, let idx = posts.firstIndex(of: current), idx >= posts.count - 5 else { return }
        page += 1
        await load(reset: false)
    }
}

struct HomeView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore
    @StateObject private var vm = HomeViewModel()
    @ObservedObject var chrome: ScrollChromeController
    @State private var showEditor = false
    @State private var selected: PostSummary?
    @State private var showSortLabel = false
    @State private var sortLabelToken = 0
    @State private var pinnedIndex = 0
    @State private var pinnedVisible = false
    @State private var pinnedManualAt = Date.distantPast
    @State private var pinnedAutoAdvancing = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        Color.clear.frame(height: 64)
                        if !vm.pinned.isEmpty { pinnedCarousel }
                        if let e = vm.error, vm.posts.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundColor(.secondary)
                                Text(e).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                                Button("重试") { Task { await vm.load() } }
                            }.padding(30)
                        }
                        ForEach(vm.posts) { post in
                            Button { selected = post; local.recordView(post) } label: { PostRow(post: post) }
                                .buttonStyle(.plain)
                                .task { await vm.loadMoreIfNeeded(current: post) }
                            Divider().padding(.leading, 72)
                        }
                        if vm.loading { ProgressView().padding(20) }
                        Color.clear.frame(height: 130) // bottom padding, last row not covered
                    }
                    .scrollChromeTracker(id: "home")
                }
                .scrollChrome(chrome, id: "home")
                .onChange(of: vm.posts.count) { _, _ in
                    // Warm the on-phone avatar cache for the visible page.
                    let items = vm.posts.prefix(40).map { (uid: $0.authorUID, pageURL: $0.avatarURL) }
                    Task { await ImageLoader.shared.prefetchAvatars(items) }
                }
                .refreshable { chrome.expand(); await vm.load() }

                // floating buttons: sort (icon only) + new post
                VStack(alignment: .trailing, spacing: 12) {
                    HStack(spacing: 8) {
                        if showSortLabel {
                            Text(vm.sort.rawValue)
                                .font(.system(size: 13, weight: .medium))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .glassCapsule(radius: 18)
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        }
                        Button {
                            vm.sort = vm.sort == .newPost ? .newComment : .newPost
                            settings.sortRaw = vm.sort.rawValue
                            // Show which sort is active, hide after 2s.
                            sortLabelToken += 1
                            let token = sortLabelToken
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                                showSortLabel = true
                            }
                            Task {
                                try? await Task.sleep(nanoseconds: 2_000_000_000)
                                if sortLabelToken == token {
                                    withAnimation(.easeOut(duration: 0.3)) {
                                        showSortLabel = false
                                    }
                                }
                            }
                            Task { await vm.load() }
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 17, weight: .medium))
                                .frame(width: 52, height: 52)
                        }
                        .glassCapsule(radius: 26)
                        .accessibilityLabel("排序：\(vm.sort.rawValue)")
                    }
                    Button { showEditor = true } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 18, weight: .medium))
                            .frame(width: 52, height: 52)
                    }
                    .glassCapsule(radius: 26)
                }
                .foregroundColor(.primary)
                .padding(.trailing, 16)
                .padding(.bottom, 104 - 20 * chrome.bottomProgress)
            }
            .overlay(alignment: .top) { categoryBar }
            .navigationBarHidden(true)
            .navigationDestination(item: $selected) { post in
                PostDetailView(summary: post)
            }
            .sheet(isPresented: $showEditor) {
                EditorSheet(mode: .newPost) { Task { await vm.load() } }
            }
            .task {
                vm.sort = SortMode(rawValue: settings.sortRaw) ?? .newPost
                if vm.posts.isEmpty { await vm.load() }
            }
        }
    }

    /// 置顶帖横滑卡片区（分页圆点），点卡片进详情。
    private var pinnedCarousel: some View {
        TabView(selection: $pinnedIndex) {
            ForEach(Array(vm.pinned.enumerated()), id: \.element.id) { idx, post in
                Button { selected = post; local.recordView(post) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        AvatarView(uid: post.authorUID, pageURL: post.avatarURL,
                                   size: 44, name: post.author)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 5) {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 11)).foregroundColor(settings.accent)
                                Text("置顶").font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(settings.accent)
                                if !post.category.isEmpty {
                                    Text(post.category).font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                }
                                if let r = post.requiredLevel, r > 0 {
                                    Text(r == 255 ? "私密" : "Lv.\(r)")
                                        .font(.system(size: 11, weight: .medium)).foregroundColor(.orange)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.orange.opacity(0.14)).cornerRadius(5)
                                }
                            }
                            Text(post.title)
                                .font(settings.font(16, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(2).multilineTextAlignment(.leading)
                            HStack(spacing: 10) {
                                if !post.author.isEmpty {
                                    Text(post.author).font(settings.font(12.5))
                                        .foregroundColor(.secondary).lineLimit(1)
                                }
                                if post.views > 0 {
                                    Label(formatCount(post.views), systemImage: "eye")
                                        .font(settings.font(12.5)).foregroundColor(.secondary)
                                }
                                if post.comments > 0 {
                                    Label("\(post.comments)", systemImage: "bubble.right")
                                        .font(settings.font(12.5)).foregroundColor(.secondary)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 22)
                }
                .buttonStyle(.plain)
                .tag(idx)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .always))
        .frame(height: 138)
        .onChange(of: vm.pinned.count) { _, _ in pinnedIndex = 0 }
        .onChange(of: pinnedIndex) { _, _ in
            // 手动左右滑后重置自动计时；自动推进不算手动
            if !pinnedAutoAdvancing { pinnedManualAt = Date() }
            pinnedAutoAdvancing = false
        }
        .onAppear { pinnedVisible = true }
        .onDisappear { pinnedVisible = false }
        .task {
            // 自动轮换：约 4 秒滑下一个并循环；手动滑后重新计时；
            // 列表滚离顶部（顶栏已隐藏）/页面不可见/切后台时暂停。
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard pinnedVisible, scenePhase == .active, vm.pinned.count > 1,
                      chrome.topOffset < 20,
                      Date().timeIntervalSince(pinnedManualAt) >= 4 else { continue }
                pinnedAutoAdvancing = true
                pinnedManualAt = Date()
                withAnimation(.easeInOut(duration: 0.45)) {
                    pinnedIndex = (pinnedIndex + 1) % vm.pinned.count
                }
            }
        }
    }

    private var categoryBar: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(Category.allCases) { c in
                        Button {
                            vm.category = c
                            chrome.expand()
                            Task { await vm.load() }
                        } label: {
                            Text(c.rawValue)
                                .font(settings.font(15, weight: vm.category == c ? .semibold : .regular))
                                .foregroundColor(vm.category == c ? settings.accent : .primary)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(vm.category == c ? settings.accent.opacity(0.16) : Color.clear)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 6)
            }
            .glassCapsule(radius: 26)
        }
        .padding(.horizontal, 14).padding(.top, 6)
        // zhihu-minus-minus topNavAnimStyle: translateY = -topOffset,
        // opacity = 1 - topOffset/hideDistance, no touch once hidden.
        // Direct follow, no spring: the offset itself is scroll-driven.
        .offset(y: -chrome.topOffset)
        .opacity(chrome.topVisibility)
        .allowsHitTesting(chrome.topVisibility > 0)
    }

}


