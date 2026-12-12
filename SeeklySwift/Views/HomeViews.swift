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
    @State private var pinnedScrollID: Int?
    @State private var pinnedVisible = false
    @State private var pinnedManualAt = Date.distantPast
    @State private var pinnedAutoAdvancing = false
    private var pinnedIndex: Int {
        vm.pinned.firstIndex { $0.id == pinnedScrollID } ?? 0
    }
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
                        ForEach(vm.posts, id: \.listID) { post in
                            Button { selected = post; local.recordView(post) } label: {
                                PostRow(post: post, card: true)
                            }
                            .buttonStyle(.plain)
                            .task { await vm.loadMoreIfNeeded(current: post) }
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

    /// 置顶轮播照 sry 视频（Seekly）：不是卡片，就是与列表一致的整行
    /// （头像/标题+橙色书签/meta/浏览评论数），整行整页横滑，
    /// 行下方居中小圆点（当前橙色、其余浅灰），下方分割线接列表。
    /// 自动约 4 秒滑下一个循环，手动左右滑分页跟手，手动后重置计时。
    private var pinnedCarousel: some View {
        VStack(spacing: 0) {
            // 整行整页横滑分页（paging ScrollView，嵌在纵向列表里
            // 比 TabView 可靠：手动左右滑跟手、自动滚动同路径）。
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 0) {
                        ForEach(vm.pinned, id: \.listID) { post in
                            Button { selected = post; local.recordView(post) } label: {
                                var row = post; row.pinned = true
                                return PostRow(post: row, titleLines: 2)
                                    .frame(width: geo.size.width, height: 96,
                                           alignment: .topLeading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(post.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $pinnedScrollID)
            }
            .frame(height: 96)
            if vm.pinned.count > 1 {
                HStack(spacing: 7) {
                    ForEach(vm.pinned.indices, id: \.self) { i in
                        Circle()
                            .fill(i == pinnedIndex ? Color.orange : Color.secondary.opacity(0.3))
                            .frame(width: 6, height: 6)
                    }
                }
                .padding(.vertical, 7)
            }
            Divider()
        }
        .onChange(of: vm.pinned.map(\.id)) { _, ids in
            if pinnedScrollID == nil || !ids.contains(pinnedScrollID!) {
                pinnedScrollID = ids.first
            }
        }
        .onAppear {
            pinnedVisible = true
            if pinnedScrollID == nil { pinnedScrollID = vm.pinned.first?.id }
        }
        .onDisappear { pinnedVisible = false }
        .onChange(of: pinnedScrollID) { _, _ in
            if !pinnedAutoAdvancing { pinnedManualAt = Date() }
            pinnedAutoAdvancing = false
        }
        .task(id: vm.pinned.count) {
            // 自动轮换：约 4 秒滑下一个循环；手动滑后重置计时；
            // 列表滚离顶部（顶栏已隐藏）/切后台时暂停。
            guard vm.pinned.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard pinnedVisible, scenePhase == .active, vm.pinned.count > 1,
                      chrome.topOffset < 20,
                      Date().timeIntervalSince(pinnedManualAt) >= 4 else { continue }
                let next = vm.pinned[(pinnedIndex + 1) % vm.pinned.count]
                pinnedAutoAdvancing = true
                pinnedManualAt = Date()
                withAnimation(.easeInOut(duration: 0.45)) {
                    pinnedScrollID = next.id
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
                                // zhihu-minus-minus indicator: primary_26 pill
                                // (topPill height 34, radius 17) behind the label.
                                .background(vm.category == c ? settings.accent.opacity(0.26) : Color.clear)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 6)
            }
            // zhihu-minus-minus GlassTopNavigation track: height 48,
            // borderRadius 24, regular liquid glass, BlurView fallback
            // intensity 100 (see ChromeViews chromeGlassCapsule).
            .chromeGlassCapsule(radius: 24, fallbackIntensity: 100)
        }
        .padding(.horizontal, 14).padding(.top, 6)
        // zhihu-minus-minus topGlassNavAnimStyle (glass mode):
        // translateY = -topOffset ONLY, no opacity — its comment notes
        // intermediate opacity destroys the native glass refraction
        // context, which flattened this bar to solid white. No touch
        // once hidden. Direct follow, no spring: scroll-driven offset.
        .offset(y: -chrome.topOffset)
        .allowsHitTesting(chrome.topVisibility > 0)
    }

}


