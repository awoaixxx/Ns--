import SwiftUI
import UIKit

/// 首页刷新结果提示胶囊（顶栏下方主题色胶囊，1 秒自动收起）。
struct RefreshBanner: Equatable {
    let id = UUID()
    let text: String
}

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
    /// 在途加载任务与代次号：reset（切分类/排序/刷新）先取消旧任务，
    /// 回写前校验 token，旧请求晚到也不能覆盖新分类列表。
    private var loadTask: Task<Bool, Never>?
    private var loadToken = 0

    @discardableResult
    func load(reset: Bool = true, targetPage: Int? = nil) async -> Bool {
        if reset {
            loadTask?.cancel()
        } else if loading {
            return false
        }
        loadToken += 1
        let token = loadToken
        if reset { page = 1; ended = false }
        let requestPage = reset ? 1 : (targetPage ?? page)
        let requestCategory = category
        let requestSort = sort
        loading = true
        let task = Task { @MainActor [weak self] () -> Bool in
            guard let self else { return false }
            do {
                let result = try await self.repo.homeList(
                    category: requestCategory, sort: requestSort, page: requestPage)
                guard token == self.loadToken, !Task.isCancelled else { return false }
                let list = result.posts
                if reset {
                    self.posts = list
                    self.pinned = result.pinned
                } else {
                    let ids = Set(self.posts.map { $0.id })
                    self.posts += list.filter { !ids.contains($0.id) }
                }
                if list.isEmpty { self.ended = true }
                self.error = nil
                self.loading = false
                return true
            } catch {
                guard token == self.loadToken, !Task.isCancelled else { return false }
                self.error = error.localizedDescription
                self.loading = false
                return false
            }
        }
        loadTask = task
        let ok = await task.value
        if token == loadToken { loadTask = nil }
        return ok
    }
    @Published var refreshBanner: RefreshBanner?
    private var bannerTask: Task<Void, Never>?

    /// 下拉刷新/刷新按钮共用：回到第一页重新请求当前分类，
    /// 列表与置顶轮播一起更新；防连点，失败保留旧列表。
    /// 成功后对比刷新前后帖子 id 弹结果胶囊；切分类/排序会
    /// 取消本次 load（返回 false），不误弹，失败也不弹。
    func refresh() async {
        guard !refreshing else { return }
        refreshing = true
        let oldIDs = Set(posts.map(\.id))
        let hadPosts = !posts.isEmpty
        let ok = await load(reset: true)
        refreshing = false

        guard ok else { return }
        let newCount = hadPosts
            ? posts.reduce(0) { $0 + (oldIDs.contains($1.id) ? 0 : 1) }
            : posts.count
        showRefreshBanner(newCount > 0 ? "更新了 \(newCount) 条帖子" : "已是最新")
    }

    private func showRefreshBanner(_ text: String) {
        bannerTask?.cancel()
        let banner = RefreshBanner(text: text)
        refreshBanner = banner
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, let self, self.refreshBanner?.id == banner.id else { return }
            self.refreshBanner = nil
        }
    }
    func loadMoreIfNeeded(current: PostSummary) async {
        guard !ended, !loading, let idx = posts.firstIndex(of: current), idx >= posts.count - 5 else { return }
        // 先算目标页、成功后才推进 page：失败不跳页，下次触底重试同一页。
        let nextPage = page + 1
        if await load(reset: false, targetPage: nextPage) {
            page = nextPage
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore
    @StateObject private var vm = HomeViewModel()
    @ObservedObject var chrome: ScrollChromeController
    @State private var showEditor = false
    @State private var target: PostListTarget?
    @State private var showSortLabel = false
    @State private var sortLabelToken = 0

    var body: some View {
        NavigationStack {
          ScrollViewReader { proxy in
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        Color.clear.frame(height: settings.topBarH + 16).id("home-top")
                        if vm.refreshing {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("正在刷新…")
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                        if !vm.pinned.isEmpty {
                            PinnedPostCarousel(
                                posts: vm.pinned,
                                autoPlayAllowed: chrome.topOffset < 20,
                                onOpen: { post in
                                    target = .post(post)
                                    local.recordView(post)
                                }
                            )
                        }
                        if let e = vm.error, vm.posts.isEmpty {
                            VStack(spacing: 10) {
                                Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundColor(.secondary)
                                Text(e).font(.footnote).foregroundColor(.secondary).multilineTextAlignment(.center)
                                Button("重试") { Task { await vm.load() } }
                            }.padding(30)
                        }
                        ForEach(vm.posts, id: \.listID) { post in
                            VStack(spacing: 0) {
                                PostRow(post: post,
                                        onOpen: { target = .post(post); local.recordView(post) })
                                Divider()
                                    .padding(.leading, 16)
                            }
                            .task { await vm.loadMoreIfNeeded(current: post) }
                        }
                        if vm.loading { ProgressView().padding(20) }
                        Color.clear.frame(height: 130) // bottom padding, last row not covered
                    }
                    .animation(.easeInOut(duration: 0.2), value: vm.refreshing)
                    .scrollChromeTracker(id: "home")
                    .hideSystemRefreshIndicator()
                }
                // 下拉刷新直接挂滚动容器并强制可回弹：旧版 refreshable
                // 挂在 scrollChrome/onChange 修饰链末尾、内容顶部有
                // 顶栏占位+横幅横向滚动区，真机下拉不触发/无转圈。
                .refreshable { chrome.expand(); await vm.refresh() }
                .scrollBounceBehavior(.always)
                .scrollChrome(chrome, id: "home")
                .onChange(of: vm.posts.count) { _, _ in
                    // Warm the on-phone avatar cache for the visible page.
                    let items = vm.posts.prefix(40).map { (uid: $0.authorUID, pageURL: $0.avatarURL) }
                    Task { await ImageLoader.shared.prefetchAvatars(items) }
                }

                // floating buttons: refresh + sort (icon only) + new post
                // 三个按钮可在「我的 → 首页悬浮按钮」分别隐藏，
                // 全部关闭时整组不渲染、不留空白占位。
                if settings.showRefreshButton || settings.showSortButton || settings.showNewPostButton {
                VStack(alignment: .trailing, spacing: 12) {
                    if settings.showRefreshButton {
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
                    }
                    if settings.showSortButton {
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
                    }
                    if settings.showNewPostButton {
                    Button { showEditor = true } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 18, weight: .medium))
                            .frame(width: 52, height: 52)
                    }
                    .glassCapsule(radius: 26)
                    }
                }
                .foregroundColor(.primary)
                .padding(.trailing, 16)
                .padding(.bottom, 104 - 20 * chrome.bottomProgress)
                }
            }
            .appPageBackground()
            .overlay(alignment: .top) {
                ZStack(alignment: .top) {
                    Group {
                        if let banner = vm.refreshBanner {
                        Text(banner.text)
                            .font(settings.font(13, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 7)
                            .background(settings.accent, in: Capsule())
                            .shadow(color: settings.accent.opacity(0.28), radius: 8, y: 3)
                            .padding(.top, settings.topBarH + 14)
                            .transition(.move(edge: .top).combined(with: .opacity))
                            .allowsHitTesting(false)
                        }
                    }
                    // 动画仅作用于刷新胶囊，不包裹 categoryBar，
                    // 避免动画组破坏顶栏液态玻璃折射（1.5）
                    .animation(.spring(response: 0.3, dampingFraction: 0.85), value: vm.refreshBanner)

                    categoryBar
                }
            }
            .navigationBarHidden(true)
            .postListDestination($target)
            .sheet(isPresented: $showEditor) {
                EditorSheet(mode: .newPost) { Task { await vm.load() } }
            }
            .task {
                vm.sort = SortMode(rawValue: settings.sortRaw) ?? .newPost
                if vm.posts.isEmpty { await vm.load() }
            }
            // 当前选中板块被隐藏后自动切回第一个可见板块，
            // 不停留在已隐藏板块上。
            .onChange(of: settings.visibleCategories) { _, visible in
                if !visible.contains(vm.category), let first = visible.first {
                    vm.category = first
                    Task { await vm.load() }
                }
            }
          }
        }
    }

    private var categoryBar: some View {
        // 高度可调（我的 → 顶栏与底栏外观，36–60，默认 46）：
        // 胶囊圆角 = 高度/2，选中 pill 上下内边距随高度联动。
        let barH = settings.topBarH
        let pillVPad = max(4, min(10, (barH - 28) / 2))
        let hiddenShift: CGFloat = chrome.topVisibility > 0 ? 0 : 120
        return HStack(spacing: 10) {
            // 外层普通 ZStack 承接液态玻璃，ScrollView 只做胶囊裁切；
            // 玻璃直接挂 UIScrollView 会被其独立图层压平（1.5）
            ZStack {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(settings.visibleCategories) { c in
                        Button {
                            vm.category = c
                            chrome.expand()
                            Task { await vm.load() }
                        } label: {
                            Text(c.rawValue)
                                .font(settings.font(15, weight: vm.category == c ? .semibold : .regular))
                                .foregroundColor(vm.category == c ? settings.accent : .primary)
                                .padding(.horizontal, 14).padding(.vertical, pillVPad)
                                // zhihu-minus-minus indicator: primary_26 pill
                                // behind the label.
                                .background(vm.category == c ? settings.accent.opacity(0.26) : Color.clear)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.horizontal, 6)
            }
            .clipShape(Capsule())
            }
            .frame(height: barH)
            // zhihu-minus-minus GlassTopNavigation track: regular
            // liquid glass, BlurView fallback intensity 100
            // (see ChromeViews chromeGlassCapsule).
            .chromeGlassCapsule(radius: barH / 2, fallbackIntensity: 100, slot: .top)
        }
        .padding(.horizontal, 14).padding(.top, 6)
        // 只靠位移隐藏，绝不套 .opacity：外层透明度合成组会破坏
        // UIGlassEffect 折射采样、把顶栏压成灰白实底（1.5 修复）。
        // 完全隐藏时再多移 120pt 彻底出屏不露边。
        .offset(y: -chrome.topOffset - hiddenShift)
        .allowsHitTesting(chrome.topVisibility > 0)
    }

}

// MARK: - 置顶帖轮播（信息流样式 + 可滑动圆点指示器 + 自动轮播）

/// 置顶帖轮播组件：
/// - 帖子区域采用与列表一致的信息流排版（头像、标题、橙色置顶书签、元信息与浏览/评论数）
/// - 支持在帖子区域左右滑动无缝循环切换，也支持直接点击或左右拖动下方圆点指示器切换
/// - 约 4 秒自动轮播，手动滑动/拖动圆点/滚离顶部/切后台时自动暂停或重置计时
private struct PinnedPostCarousel: View {
    let posts: [PostSummary]
    let autoPlayAllowed: Bool
    var onOpen: (PostSummary) -> Void

    @EnvironmentObject var settings: AppSettings
    @Environment(\.scenePhase) private var scenePhase

    /// 多于一条时复制 3 份槽位 `[0..<count, count..<2*count, 2*count..<3*count]`，
    /// 默认停在中间一份，滑入首尾副本后在动画结束时无动画回中，实现首尾无缝循环。
    @State private var currentSlot: Int = 0
    @State private var isVisible = false
    @State private var isScrubbingDots = false
    @State private var lastInteractionAt = Date.distantPast
    @State private var isProgrammaticJump = false
    @State private var recenterTask: Task<Void, Never>?
    /// 已回中过的置顶 ID 集合：LazyVStack 滑回 onAppear 时 ID 没变
    /// 就不强制重置回第 0 条，只有首次出现 / ID 变化才回中。
    @State private var centeredPostIDs: [Int] = []

    private let autoPlayInterval: TimeInterval = 4.0

    private var count: Int { posts.count }
    private var copies: Int { count > 1 ? 3 : 1 }
    private var totalSlots: Int { count * copies }
    private var middleStart: Int { count > 1 ? count : 0 }

    private var currentIndex: Int {
        guard count > 0 else { return 0 }
        let mod = currentSlot % count
        return mod >= 0 ? mod : mod + count
    }

    private var rowHeight: CGFloat {
        // 紧凑高度：兼容两行标题 + 元信息行不裁切，去掉多余底部留白
        let scale = max(1, settings.baseFontSize / 16.0)
        return 76 * settings.layout * scale
    }

    var body: some View {
        VStack(spacing: 0) {
            if count == 1, let first = posts.first {
                PinnedPostRow(
                    post: first,
                    onOpen: { onOpen(first) }
                )
            } else if count > 1 {
                TabView(selection: $currentSlot) {
                    ForEach(0..<totalSlots, id: \.self) { slot in
                        let post = posts[slot % count]
                        PinnedPostRow(
                            post: post,
                            onOpen: { onOpen(post) }
                        )
                        .tag(slot)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: rowHeight)

                pageDots
            }

            Divider()
                .padding(.leading, 16)
        }
        .onAppear {
            isVisible = true
            let ids = posts.map(\.id)
            if centeredPostIDs != ids {
                centeredPostIDs = ids
                resetToMiddle()
            }
            prefetchAvatars()
        }
        .onDisappear {
            isVisible = false
            recenterTask?.cancel()
        }
        .onChange(of: posts.map(\.id)) { _, newIDs in
            recenterTask?.cancel()
            centeredPostIDs = newIDs
            resetToMiddle()
            prefetchAvatars()
        }
        .onChange(of: currentSlot) { _, newSlot in
            if !isProgrammaticJump {
                lastInteractionAt = Date()
            }
            isProgrammaticJump = false

            recenterTask?.cancel()
            guard count > 1,
                  newSlot < middleStart || newSlot >= middleStart + count
            else { return }

            let targetSlot = middleStart + ((newSlot % count) + count) % count
            recenterTask = Task {
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard !Task.isCancelled, currentSlot == newSlot else { return }
                jumpWithoutAnimation(to: targetSlot)
            }
        }
        // 任务只在可自动轮播时存在：滚离顶部/拖圆点/切后台/不可见
        // 时直接结束，不再每 500ms 后台唤醒轮询。
        .task(id: shouldAutoPlay) {
            guard shouldAutoPlay else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled,
                      shouldAutoPlay,
                      currentSlot < totalSlots,
                      Date().timeIntervalSince(lastInteractionAt) >= autoPlayInterval
                else { continue }

                let nextSlot: Int
                if currentSlot + 1 < totalSlots {
                    nextSlot = currentSlot + 1
                } else {
                    nextSlot = middleStart + ((currentSlot + 1) % count)
                }
                isProgrammaticJump = true
                lastInteractionAt = Date()
                withAnimation(.easeInOut(duration: 0.45)) {
                    currentSlot = nextSlot
                }
            }
        }
    }

    private var shouldAutoPlay: Bool {
        count > 1 && isVisible && autoPlayAllowed
            && !isScrubbingDots && scenePhase == .active
    }

    /// 帖子下方可点击、可左右滑动切换的圆点指示器
    private var pageDots: some View {
        let dotSize: CGFloat = 6
        let dotSpacing: CGFloat = 7
        let horizontalPad: CGFloat = 14
        let totalDotsWidth = CGFloat(count) * dotSize + CGFloat(max(count - 1, 0)) * dotSpacing

        return HStack(spacing: dotSpacing) {
            ForEach(0..<count, id: \.self) { i in
                Circle()
                    .fill(i == currentIndex ? settings.accent : Color.secondary.opacity(0.28))
                    .frame(width: dotSize, height: dotSize)
                    .scaleEffect(i == currentIndex ? 1.15 : 1.0)
                    .animation(.easeInOut(duration: 0.2), value: currentIndex)
            }
        }
        .padding(.horizontal, horizontalPad)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard count > 1 else { return }
                    isScrubbingDots = true
                    lastInteractionAt = Date()
                    let relativeX = value.location.x - horizontalPad
                    let fraction = min(max(relativeX / max(totalDotsWidth, 1), 0), 0.9999)
                    let targetIndex = Int(fraction * CGFloat(count))
                    if targetIndex != currentIndex {
                        selectPage(targetIndex, haptic: true)
                    }
                }
                .onEnded { _ in
                    isScrubbingDots = false
                    lastInteractionAt = Date()
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("置顶帖轮播指示器")
        .accessibilityValue("第 \(currentIndex + 1) 条，共 \(count) 条")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                selectPage((currentIndex + 1) % count, haptic: false)
            case .decrement:
                selectPage((currentIndex - 1 + count) % count, haptic: false)
            @unknown default:
                break
            }
        }
    }

    private func selectPage(_ targetIndex: Int, haptic: Bool) {
        guard count > 1, targetIndex >= 0, targetIndex < count else { return }
        let targetSlot = middleStart + targetIndex
        // 已在目标槽位：不设 isProgrammaticJump（否则 onChange 不触发、
        // 标志卡死，后续手动滑动被误判为程序跳转）。
        guard targetSlot != currentSlot else {
            isProgrammaticJump = false
            lastInteractionAt = Date()
            return
        }
        recenterTask?.cancel()
        isProgrammaticJump = true
        lastInteractionAt = Date()
        withAnimation(.easeInOut(duration: 0.28)) {
            currentSlot = targetSlot
        }
        if haptic {
            let generator = UISelectionFeedbackGenerator()
            generator.selectionChanged()
        }
    }

    private func resetToMiddle() {
        lastInteractionAt = Date()
        jumpWithoutAnimation(to: middleStart)
    }

    private func jumpWithoutAnimation(to slot: Int) {
        guard slot != currentSlot else {
            isProgrammaticJump = false
            return
        }
        isProgrammaticJump = true
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            currentSlot = slot
        }
    }

    private func prefetchAvatars() {
        let items = posts.map { (uid: $0.authorUID, pageURL: $0.avatarURL) }
        Task { await ImageLoader.shared.prefetchAvatars(items) }
    }
}

/// 单条置顶轮播帖子行：头像 + 标题 + 橙色置顶书签 + 作者/时间/分类 + 浏览/评论数
private struct PinnedPostRow: View {
    let post: PostSummary
    var onOpen: () -> Void

    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var local: LocalStore

    private var metaRest: String {
        let rest = [post.timeText, post.category].filter { !$0.isEmpty }.joined(separator: " · ")
        if rest.isEmpty { return "" }
        return post.author.isEmpty ? rest : "· \(rest)"
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10 * settings.layout) {
            AvatarView(
                uid: post.authorUID,
                pageURL: post.avatarURL,
                size: 44 * settings.layout,
                name: post.author
            )
            VStack(alignment: .leading, spacing: 4 * settings.layout) {
                HStack(alignment: .top, spacing: 6) {
                    if post.locked {
                        Label("已锁定", systemImage: "lock.fill")
                            .font(.system(size: 11)).foregroundColor(.secondary)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.14)).cornerRadius(5)
                    }
                    Text(post.title)
                        .font(settings.font(16.5 * settings.layoutFontScale, weight: .medium))
                        .foregroundColor(local.readIDs.contains(post.id) ? .secondary : .primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "bookmark.fill")
                        .foregroundColor(.orange)
                        .font(.system(size: 14))
                        .padding(.top, 3)
                    if let r = post.requiredLevel, r > 0 {
                        Text(r == 255 ? "私密" : "Lv.\(r)")
                            .font(.system(size: 11, weight: .medium)).foregroundColor(.orange)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.orange.opacity(0.14)).cornerRadius(5)
                    }
                }
                HStack(spacing: 4) {
                    if !post.author.isEmpty {
                        Text(post.author)
                            .font(settings.font(13 * settings.layoutFontScale))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .padding(.vertical, 1)
                    }
                    if !metaRest.isEmpty {
                        Text(metaRest)
                            .font(settings.font(13 * settings.layoutFontScale))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if post.countsKnown != false {
                        Image(systemName: "eye").font(.system(size: 12)).foregroundColor(.secondary)
                        Text(formatCount(post.views)).font(settings.font(13 * settings.layoutFontScale)).foregroundColor(.secondary)
                        Image(systemName: "bubble.right").font(.system(size: 12)).foregroundColor(.secondary)
                        Text(verbatim: String(post.comments)).font(settings.font(13 * settings.layoutFontScale)).foregroundColor(.secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10 * settings.layout)
        .padding(.bottom, 2 * settings.layout)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
    }
}
