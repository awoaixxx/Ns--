import SwiftUI

@MainActor
final class HomeViewModel: ObservableObject {
    @Published var posts: [PostSummary] = []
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
            let list = try await repo.list(category: category, sort: sort, page: page)
            if reset { posts = list } else {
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
    @Binding var chromeHidden: Bool   // category bar + tab bar shrink state (home only)
    var onSearch: () -> Void
    @State private var lastOffset: CGFloat = 0
    @State private var accum: CGFloat = 0
    @State private var showEditor = false
    @State private var showHot = false
    @State private var selected: PostSummary?

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        Color.clear.frame(height: 64)
                            .background(GeometryReader { g in
                                Color.clear.preference(key: ScrollOffsetKey.self,
                                                       value: g.frame(in: .named("homeScroll")).minY)
                            })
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
                }
                .coordinateSpace(name: "homeScroll")
                .onPreferenceChange(ScrollOffsetKey.self) { offset in
                    handleScroll(offset)
                }
                .refreshable { chromeHidden = false; await vm.load() }

                // floating buttons: sort + new post
                VStack(spacing: 12) {
                    Button {
                        vm.sort = vm.sort == .newPost ? .newComment : .newPost
                        settings.sortRaw = vm.sort.rawValue
                        Task { await vm.load() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.arrow.down").font(.system(size: 12))
                            Text(vm.sort.rawValue).font(.system(size: 13, weight: .medium))
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    .glassCapsule(radius: 22)
                    Button { showEditor = true } label: {
                        Image(systemName: "square.and.pencil").font(.system(size: 18, weight: .medium))
                            .frame(width: 52, height: 52)
                    }
                    .glassCapsule(radius: 26)
                }
                .foregroundColor(.primary)
                .padding(.trailing, 16)
                .padding(.bottom, chromeHidden ? 84 : 104)
                .animation(.spring(response: 0.38, dampingFraction: 0.82), value: chromeHidden)
            }
            .overlay(alignment: .top) { categoryBar }
            .navigationBarHidden(true)
            .navigationDestination(item: $selected) { post in
                PostDetailView(summary: post)
            }
            .sheet(isPresented: $showEditor) {
                EditorSheet(mode: .newPost) { Task { await vm.load() } }
            }
            .sheet(isPresented: $showHot) { HotView() }
            .task {
                vm.sort = SortMode(rawValue: settings.sortRaw) ?? .newPost
                if vm.posts.isEmpty { await vm.load() }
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
                    Button { showHot = true } label: {
                        Label("热榜", systemImage: "flame.fill")
                            .font(settings.font(15)).foregroundColor(.red)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
                .padding(.horizontal, 6).padding(.vertical, 6)
            }
            .glassCapsule(radius: 26)
            Button { onSearch() } label: {
                Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                    .frame(width: 52, height: 52)
            }
            .glassCapsule(radius: 26)
            .foregroundColor(.primary)
        }
        .padding(.horizontal, 14).padding(.top, 6)
        .offset(y: chromeHidden ? -90 : 0)
        .opacity(chromeHidden ? 0 : 1)
        .animation(.spring(response: 0.38, dampingFraction: 0.85), value: chromeHidden)
    }

    private func handleScroll(_ offset: CGFloat) {
        // offset goes negative scrolling down. Threshold + accumulation = debounce.
        let delta = offset - lastOffset
        lastOffset = offset
        if offset > -60 { // near top / pull-refresh zone: stay expanded
            if chromeHidden { withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { chromeHidden = false } }
            accum = 0; return
        }
        accum += delta
        if accum < -70 { // scrolled down enough
            if !chromeHidden { withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) { chromeHidden = true } }
            accum = 0
        } else if accum > 50 { // scrolled up
            if chromeHidden { withAnimation(.spring(response: 0.38, dampingFraction: 0.85)) { chromeHidden = false } }
            accum = 0
        }
    }
}

struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

struct HotView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var local: LocalStore
    @State private var posts: [PostSummary] = []
    @State private var error: String?
    @State private var selected: PostSummary?
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 0) {
                    if let error { Text(error).font(.footnote).foregroundColor(.secondary).padding(20) }
                    ForEach(Array(posts.enumerated()), id: \.element.id) { i, post in
                        Button { selected = post; local.recordView(post) } label: {
                            HStack(spacing: 4) {
                                Text("\(i + 1)").font(.system(size: 15, weight: .bold))
                                    .foregroundColor(i < 3 ? .red : .secondary).frame(width: 28)
                                PostRow(post: post)
                            }
                        }.buttonStyle(.plain)
                        Divider().padding(.leading, 72)
                    }
                }
            }
            .navigationTitle("热榜").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("关闭") { dismiss() } } }
            .navigationDestination(item: $selected) { PostDetailView(summary: $0) }
            .task {
                do { posts = try await PostRepository().hot() }
                catch { self.error = error.localizedDescription }
            }
        }
    }
}
