import SwiftUI

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var posts: [PostSummary] = []
    @Published var pinned: [PostSummary] = []
    @Published var loading = false
    @Published var refreshing = false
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
    /// 下拉刷新/刷新按钮共用：回到第一页重新请求当前分类，
    /// 列表与横幅一起更新；防连点，失败保留旧列表。
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        await load(reset: true)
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
    /// 横幅当前停在第几格（格子是置顶帖的多份重复，用来首尾无缝循环）。
    @State private var pinnedSlot: Int?
    @State private var pinnedVisible = false
    @State private var pinnedManualAt = Date.distantPast
    @State private var pinnedAutoAdvancing = false
    private var pinnedIndex: Int {
        vm.pinned.isEmpty ? 0 : (pinnedSlot ?? 0) % vm.pinned.count
    }
    /// 多于一条时重复有限份数并从正中开始，左右都能一直滑；
    /// 滑近边缘时无动画回中到等价位置（同一张卡，看不出来）。
    /// 旧版 LazyHStack 重复 200 份 + scrollPosition 跳正中：
    /// 正中格子在懒加载栈里还没物化，绑定位置与实际偏移对不上，
    /// 自动滑不动、手动拖也被吸回原位（1.1.11 真机报告）。
    /// 改非懒加载 HStack 且总格数封顶，全部格子真实存在，
    /// scrollPosition 跳转/自动/手动都落在真实偏移上。
    private var pinnedCopies: Int {
        guard vm.pinned.count > 1 else { return 1 }
        let copies = max(5, min(21, 90 / vm.pinned.count))
        return copies % 2 == 1 ? copies : copies + 1
    }
    private var pinnedSlots: Int { vm.pinned.count * pinnedCopies }
    private var pinnedMiddle: Int { vm.pinned.count * (pinnedCopies / 2) }
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
          ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        Color.clear.frame(height: 64).id("home-top")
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
                // 下拉刷新直接挂滚动容器并强制可回弹：旧版 refreshable
                // 挂在 scrollChrome/onChange 修饰链末尾、内容顶部有
                // 64pt 占位+横幅横向滚动区，真机下拉不触发/无转圈。
                .refreshable { chrome.expand(); await vm.refresh() }
                .scrollBounceBehavior(.always)
                .scrollChrome(chrome, id: "home")
                .onChange(of: vm.posts.count) { _, _ in
                    // Warm the on-phone avatar cache for the visible page.
                    let items = vm.posts.prefix(40).map { (uid: $0.authorUID, pageURL: $0.avatarURL) }
                    Task { await ImageLoader.shared.prefetchAvatars(items) }
                }

                // floating buttons: refresh + sort (icon only) + new post
                VStack(alignment: .trailing, spacing: 12) {
                    Button {
                        chrome.expand()
                        withAnimation(.easeInOut(duration: 0.35)) {
                            proxy.scrollTo("home-top", anchor: .top)
                        }
                        Task { await vm.refresh() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 52, height: 52)
                            .rotationEffect(.degrees(vm.refreshing ? 360 : 0))
                            .animation(vm.refreshing
                                       ? .linear(duration: 0.8).repeatForever(autoreverses: false)
                                       : .default,
                                       value: vm.refreshing)
                    }
                    .glassCapsule(radius: 26)
                    .disabled(vm.refreshing)
                    .accessibilityLabel("刷新")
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
    }

    /// 置顶横幅：圆角色块卡片，两侧露出相邻卡片边缘；约 4 秒自动滑到
    /// 下一张，可手动左右滑（手动后重新计时），首尾无缝循环。
    private var pinnedCarousel: some View {
        VStack(spacing: 8) {
            GeometryReader { geo in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<pinnedSlots, id: \.self) { slot in
                            if !vm.pinned.isEmpty {
                                pinnedBanner(vm.pinned[slot % vm.pinned.count])
                                    // 卡宽 = 视口 - 64，左右各留 32 边距，
                                    // 相邻卡各露出 24（旧版整宽，露边不对称）。
                                    .frame(width: max(geo.size.width - 64, 120))
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .contentMargins(.horizontal, 32, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned(limitBehavior: .always))
                .scrollPosition(id: $pinnedSlot)
            }
            // 高度跟随字号设置，大字号时标题两行不被裁切。
            .frame(height: 100 * max(1, settings.baseFontSize / 16))
            if vm.pinned.count > 1 {
                HStack(spacing: 5) {
                    ForEach(vm.pinned.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == pinnedIndex ? settings.accent : Color.secondary.opacity(0.3))
                            .frame(width: i == pinnedIndex ? 14 : 5, height: 5)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: pinnedIndex)
            }
        }
        .padding(.top, 4)
        .padding(.bottom, 8)
        .onChange(of: vm.pinned.map(\.id)) { _, _ in
            pinnedSlot = pinnedMiddle
            pinnedManualAt = Date()
        }
        .onAppear {
            pinnedVisible = true
            if pinnedSlot == nil || pinnedSlot! >= pinnedSlots { pinnedSlot = pinnedMiddle }
            pinnedManualAt = Date()
        }
        .onDisappear { pinnedVisible = false }
        .onChange(of: pinnedSlot) { _, newSlot in
            if !pinnedAutoAdvancing { pinnedManualAt = Date() }
            pinnedAutoAdvancing = false
            // 滑近边缘：停稳后无动画回中到等价格（同一张卡），
            // 保证左右一直能滑。拖动中格子持续变化，令牌失效不回中。
            guard vm.pinned.count > 1, let slot = newSlot,
                  slot < vm.pinned.count || slot >= pinnedSlots - vm.pinned.count
            else { return }
            let token = slot
            Task {
                try? await Task.sleep(nanoseconds: 600_000_000)
                guard pinnedSlot == token else { return }
                pinnedAutoAdvancing = true
                pinnedSlot = pinnedMiddle + slot % vm.pinned.count
            }
        }
        .task(id: vm.pinned.count) {
            // 列表滚离顶部（顶栏已隐藏）/切后台时暂停。
            guard vm.pinned.count > 1 else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, pinnedVisible, scenePhase == .active,
                      vm.pinned.count > 1, chrome.topOffset < 20,
                      Date().timeIntervalSince(pinnedManualAt) >= 4 else { continue }
                guard let current = pinnedSlot else {
                    pinnedSlot = pinnedMiddle
                    pinnedManualAt = Date()
                    continue
                }
                var next = current + 1
                if next >= pinnedSlots { next = pinnedMiddle + next % vm.pinned.count }
                pinnedAutoAdvancing = true
                pinnedManualAt = Date()
                withAnimation(.easeInOut(duration: 0.45)) {
                    pinnedSlot = next
                }
            }
        }
    }

    private func pinnedBanner(_ post: PostSummary) -> some View {
        Button { selected = post; local.recordView(post) } label: {
            VStack(alignment: .leading, spacing: 6) {
                (Text("置顶  ").font(settings.font(11, weight: .bold))
                    .foregroundColor(settings.accent)
                 + Text(post.title).font(settings.font(15, weight: .semibold))
                    .foregroundColor(.primary))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Text([post.author, post.timeText, post.category]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if post.countsKnown != false {
                        Label {
                            Text(verbatim: String(post.comments))
                        } icon: {
                            Image(systemName: "bubble.right")
                        }
                    }
                }
                .font(settings.font(12))
                .foregroundColor(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(settings.accent.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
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


