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

            tabBar(fullWidth: max(58, UIScreen.main.bounds.width - 36))
                .padding(.leading, 18 - 2 * chromeProgress)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 10)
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

    /// Shared collapse progress (0 expanded … 1 small capsule). Driven
    /// directly by scroll deltas in ScrollChromeController, same value
    /// the top category bar uses — top and bottom move together.
    private var chromeProgress: CGFloat { keyboardUp ? 0 : chrome.progress }

    private func tabBar(fullWidth: CGFloat) -> some View {
        let p: CGFloat = chromeProgress
        let width: CGFloat = fullWidth + (58 - fullWidth) * p
        let height: CGFloat = 64 - 12 * p
        let rowOpacity: Double = 1 - min(1, max(0, Double((p - 0.62) / 0.33)))
        let iconOpacity: Double = min(1, max(0, Double((p - 0.62) / 0.33)))
        return ZStack {
            tabRow(p: p, height: height).opacity(rowOpacity)
            tabIcon(tab, selected: true)
                .foregroundColor(settings.accent)
                .opacity(iconOpacity)
            if p > 0.85 {
                Button { chrome.expand(suppressShrink: true) } label: {
                    Color.clear.frame(width: width, height: height)
                        .contentShape(Capsule())
                }
            }
        }
        .frame(width: width, height: height)
        .glassCapsule(radius: 34 - 8 * p)
        .clipped()
        .animation(.spring(response: 0.5, dampingFraction: 0.9), value: p)
    }

    private func tabRow(p: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Tab.allCases, id: \.rawValue) { t in
                tabButton(t, p: p, height: height)
            }
        }
        .padding(.horizontal, 8 * (1 - p))
    }

    private func tabButton(_ t: Tab, p: CGFloat, height: CGFloat) -> some View {
        let labelOpacity: Double = max(0, 1 - Double(p) * 2.2)
        let selected: Bool = tab == t
        return Button {
            if p > 0.5 {
                chrome.expand(suppressShrink: true)
            } else {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { tab = t }
            }
        } label: {
            VStack(spacing: 2) {
                tabIcon(t, selected: selected)
                Text(label(t))
                    .font(.system(size: 11, weight: selected ? .semibold : .regular))
                    .opacity(labelOpacity)
                    .frame(height: 14 * (1 - p))
                    .clipped()
            }
            .frame(maxWidth: .infinity)
            .frame(height: height - 8)
            .background(selected ? Color.primary.opacity(0.08 * Double(1 - p)) : Color.clear)
            .clipShape(Capsule())
            .overlay(alignment: .topTrailing) { unreadBadge(for: t, opacity: labelOpacity) }
        }
        .foregroundColor(selected ? settings.accent : .primary)
        .opacity(selected ? 1 : max(0, 1 - Double(p) * 1.6))
    }

    @ViewBuilder private func unreadBadge(for t: Tab, opacity: Double) -> some View {
        if t == .messages && unread > 0 {
            Text(unread > 99 ? "99+" : "\(unread)")
                .font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Color.red).clipShape(Capsule())
                .offset(x: -14, y: 2)
                .opacity(opacity)
        }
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
