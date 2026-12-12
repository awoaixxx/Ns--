import SwiftUI
import BackgroundTasks

@main
struct SeeklyApp: App {
    @StateObject private var settings = AppSettings.shared
    @StateObject private var session = SessionStore.shared
    @StateObject private var local = LocalStore.shared
    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: NotifyService.taskID, using: nil) { task in
            if let t = task as? BGAppRefreshTask { NotifyService.handleBackground(t) }
        }
        NotifyService.scheduleBackground()
    }
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(session)
                .environmentObject(local)
                .preferredColorScheme(settings.colorScheme)
                .tint(settings.accent)
        }
    }
}

enum Tab: Int, CaseIterable { case home, history, search, messages, profile }

struct RootView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var session: SessionStore
    @State private var tab: Tab = .home
    @StateObject private var chrome = ScrollChromeController()
    @State private var unread = 0
    @State private var keyboardUp = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch tab {
                case .home: HomeView(chrome: chrome)
                case .history: HistoryView(chrome: chrome)
                case .search: SearchView(chrome: chrome)
                case .messages: MessagesView(chrome: chrome)
                case .profile: ProfileView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SwipeBackEnabler())

            tabBar
                .padding(.horizontal, shrunk ? 0 : 18)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: shrunk ? .leading : .center)
                .padding(.leading, shrunk ? 16 : 0)
        }
        .background(SwipeBackEnabler())
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true; chrome.keyboardUp = true; chrome.expand()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false; chrome.keyboardUp = false
        }
        .task {
            unread = await MessageRepository().unreadCount()
        }
        .onChange(of: tab) { _, _ in
            chrome.reset()
            Task { unread = await MessageRepository().unreadCount() }
        }
    }

    private var shrunk: Bool { chrome.hidden && !keyboardUp }

    private var tabBar: some View {
        Group {
            if shrunk {
                // small capsule, current icon only (bottom-left), tap to expand
                Button {
                    chrome.expand(suppressShrink: true)
                } label: {
                    tabIcon(tab, selected: true)
                        .frame(width: 58, height: 52)
                }
                .glassCapsule(radius: 26)
                .transition(.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
            } else {
                HStack(spacing: 0) {
                    ForEach(Tab.allCases, id: \.rawValue) { t in
                        Button {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { tab = t }
                        } label: {
                            VStack(spacing: 2) {
                                tabIcon(t, selected: tab == t)
                                Text(label(t)).font(.system(size: 11, weight: tab == t ? .semibold : .regular))
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(tab == t ? Color.primary.opacity(0.08) : Color.clear)
                            .clipShape(Capsule())
                            .overlay(alignment: .topTrailing) {
                                if t == .messages && unread > 0 {
                                    Text(unread > 99 ? "99+" : "\(unread)")
                                        .font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Color.red).clipShape(Capsule())
                                        .offset(x: -14, y: 2)
                                }
                            }
                        }
                        .foregroundColor(tab == t ? settings.accent : .primary)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 4)
                .glassCapsule(radius: 34)
                .transition(.scale(scale: 0.85, anchor: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.6, dampingFraction: 0.85), value: shrunk)
    }

    @ViewBuilder private func tabIcon(_ t: Tab, selected: Bool) -> some View {
        switch t {
        case .home: Image(systemName: selected ? "house.fill" : "house").font(.system(size: 21))
        case .history: Image(systemName: "clock.arrow.circlepath").font(.system(size: 21))
        case .search: Image(systemName: "magnifyingglass").font(.system(size: 21))
        case .messages: Image(systemName: selected ? "bell.fill" : "bell").font(.system(size: 21))
        case .profile:
            if let u = session.currentUser {
                AvatarView(uid: u.uid, pageURL: u.avatarURL, size: 26, name: u.name)
                    .overlay(Circle().stroke(settings.accent, lineWidth: selected ? 2 : 0))
            } else {
                Image(systemName: selected ? "person.fill" : "person").font(.system(size: 21))
            }
        }
    }
    private func label(_ t: Tab) -> String {
        switch t {
        case .home: return settings.t("首页"); case .history: return settings.t("历史")
        case .search: return settings.t("搜索"); case .messages: return settings.t("消息")
        case .profile: return settings.t("我的")
        }
    }
}
