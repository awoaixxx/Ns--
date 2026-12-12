import SwiftUI
import WebKit

// MARK: - Login web view with auto detection
//
// Ported from NS Connect (tyrad/nodeseek, MIT)
// Features/Accounts/AddAccountWebViewController.swift:
//   - Isolated nonPersistent() data store; only Cloudflare cookies are
//     injected, never the current account's session, so a stale login
//     can neither fake success nor be polluted by cancelling.
//   - Poll every 1s (and on didFinish): when the page is not loading and
//     is on the NodeSeek host, read the page HTML WITH the captured
//     window.__config__ appended (NodeSeekPageScripts.
//     outerHTMLWithCapturedConfig) and parse the account from it
//     (user card / temp-script / captured config). Logged-in user found
//     -> extract account-session cookies -> close and sync.
// Our previous probe read plain outerHTML: after email-code login the
// site lands on the home list whose mobile header has no user card and
// no /space/ link, and __config__.user was never captured, so success
// was never recognised and the sheet stayed open on the logged-in page.
// Switching to 邮箱登录 cannot bounce back: no logged-in user parses
// out of a login form page.
struct LoginWebView: UIViewRepresentable {
    var onSuccess: () -> Void
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: .zero, configuration: cfg)
        wv.customUserAgent = NSConfig.userAgent
        wv.navigationDelegate = context.coordinator
        context.coordinator.webView = wv
        context.coordinator.begin(onSuccess: onSuccess)
        return wv
    }
    func updateUIView(_ wv: WKWebView, context: Context) {}
    func dismantleUIView(_ wv: WKWebView, coordinator: Coordinator) { coordinator.stop() }
    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, WKNavigationDelegate {
        weak var webView: WKWebView?
        private var timer: Timer?
        private var done = false
        private var checking = false

        // NodeSeekPageScripts.outerHTMLWithCapturedConfig (NS Connect):
        // plain outerHTML misses window.__config__.user, which is where
        // the logged-in account lives on the mobile home page.
        private static let capturedConfigScript = """
        (() => {
          const html = document.documentElement.outerHTML;
          try {
            if (!window.__config__) { return html; }
            const json = JSON.stringify(window.__config__).replace(/</g, '\\u003c');
            return html + '\\n<script id="nodeseek-captured-config" type="application/json">' + json + '</' + 'script>';
          } catch (error) { return html; }
        })()
        """

        func begin(onSuccess: @escaping () -> Void) {
            Task { @MainActor in
                guard let wv = webView, !done else { return }
                // Inject only Cloudflare cookies from the shared store.
                let store = wv.configuration.websiteDataStore.httpCookieStore
                for c in await WebCookieSync.pullFromWebView()
                where NSCookieClass.isCloudflare(name: c.name) {
                    await store.setCookie(c)
                }
                guard !done else { return }
                wv.load(URLRequest(url: URL(string: NSConfig.loginURL)!))
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                    guard let self, !self.done, let wv = self.webView else { return }
                    Task { @MainActor in await self.checkLoginStatus(wv, onSuccess: onSuccess) }
                }
            }
        }
        func stop() { timer?.invalidate(); timer = nil }

        @MainActor private func checkLoginStatus(_ wv: WKWebView,
                                                 onSuccess: @escaping () -> Void) async {
            guard !done, !checking, !wv.isLoading,
                  let url = wv.url, url.scheme == "https",
                  let host = url.host, NSConfig.isNodeSeekDomain(host) else { return }
            checking = true
            defer { checking = false }
            guard let html = (try? await wv.evaluateJavaScript(Self.capturedConfigScript)) as? String,
                  !html.isEmpty,
                  let user = HTMLParse.parseCurrentUser(html) else { return }
            let cookies = await wv.configuration.websiteDataStore.httpCookieStore.allCookies()
                .filter { NSConfig.isNodeSeekDomain($0.domain) }
            guard cookies.contains(where: { NSCookieClass.isAccountSession($0) }) else { return }
            await finish(cookies: cookies, user: user, onSuccess: onSuccess)
        }

        @MainActor private func finish(cookies: [HTTPCookie], user: NSUser,
                                       onSuccess: @escaping () -> Void) async {
            guard !done else { return }
            done = true; stop()
            SessionStore.shared.mergeCookies(cookies, accountID: "\(user.uid)",
                                             name: user.name, uid: user.uid)
            if let fresh = try? await PostRepository().currentUser() {
                SessionStore.shared.setCurrentUser(fresh)
            } else {
                SessionStore.shared.setCurrentUser(user)
            }
            SessionStore.shared.sessionExpired = false
            // Keep the shared web view in sync for hidden-page fallback.
            await WebCookieSync.pushToWebView(SessionStore.shared.currentCookies)
            onSuccess()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Poll timer covers this too; didFinish just makes it snappier.
        }
    }
}

struct LoginSheet: View {
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            LoginWebView { dismiss() }
                .navigationTitle("登录 NodeSeek").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() } } }
                .safeAreaInset(edge: .bottom) {
                    Text("在网页中完成登录（含 Cloudflare 验证），成功后自动同步并关闭")
                        .font(.footnote).foregroundColor(.secondary)
                        .frame(maxWidth: .infinity).padding(10).background(.ultraThinMaterial)
                }
        }
    }
}

// MARK: - Me + Settings (screenshot layout)
struct ProfileView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var session: SessionStore
    @EnvironmentObject var local: LocalStore
    @State private var showLogin = false
    @State private var toast: String?
    @State private var showInvite = false
    @State private var newSticker = ""
    @State private var showNodeImageAuth = false
    @State private var nodeImageAuthorized = NodeImageKey.isAuthorized
    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let u = session.currentUser {
                        NavigationLink { UserProfileView(uid: u.uid, name: u.name) } label: {
                            HStack(spacing: 14) {
                                AvatarView(uid: u.uid, pageURL: u.avatarURL, size: 52, name: u.name)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(u.name).font(settings.font(17, weight: .semibold))
                                    if let lv = u.level {
                                        Text("Lv \(lv)").font(.footnote).foregroundColor(.secondary)
                                    }
                                }
                            }.padding(.vertical, 4)
                        }
                    } else {
                        Button { showLogin = true } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "person.crop.circle.badge.plus")
                                    .font(.system(size: 34)).foregroundColor(settings.accent)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(settings.t("登录")).font(settings.font(17, weight: .semibold))
                                    Text(session.sessionExpired ? "登录已过期，点击重新登录" : "登录后可发帖、回复、私信")
                                        .font(.footnote).foregroundColor(.secondary)
                                }
                            }.foregroundColor(.primary)
                        }
                    }
                    NavigationLink { AccountsView(showLogin: $showLogin) } label: {
                        rowIcon("person.badge.plus", .blue); Text("添加账号")
                    }
                    if session.currentUser != nil {
                        Button { Task { await checkIn() } } label: {
                            HStack { rowIcon("calendar.badge.checkmark", .green); Text("签到") }
                        }.foregroundColor(.primary)
                    }
                }
                Section {
                    settingPicker("日夜模式", icon: "circle.lefthalf.filled", color: .purple,
                                  selection: $settings.appearance,
                                  options: [("system", "随系统"), ("light", "浅色"), ("dark", "深色")])
                    HStack {
                        rowIcon("paintpalette.fill", .orange); Text("配色")
                        Spacer()
                        ForEach(Array(AppSettings.accents.enumerated()), id: \.offset) { i, item in
                            Button {
                                settings.accentIndex = i
                            } label: {
                                Circle().fill(item.1).frame(width: 24, height: 24)
                                    .overlay(Circle().stroke(Color.primary,
                                                             lineWidth: settings.accentIndex == i ? 2 : 0))
                            }.buttonStyle(.plain)
                        }
                    }
                    settingPicker("字体", icon: "textformat", color: .indigo,
                                  selection: $settings.fontName,
                                  options: [("system", "系统"), ("rounded", "圆体"), ("serif", "衬线"), ("mono", "等宽")])
                    HStack {
                        rowIcon("textformat.size", .cyan); Text("字体大小")
                        Spacer()
                        Picker("", selection: $settings.fontSize) {
                            Text("小").tag(0); Text("中").tag(1); Text("大").tag(2); Text("特大").tag(3)
                        }.pickerStyle(.segmented).frame(width: 190)
                    }
                    Toggle(isOn: $settings.compact) {
                        HStack { rowIcon("arrow.up.and.down.text.horizontal", .teal); Text("紧凑布局") }
                    }
                    settingPicker("评论浏览方式", icon: "text.justify", color: .brown,
                                  selection: $settings.commentMode,
                                  options: [("scroll", "连续滚动"), ("page", "翻页")],
                                  subtitle: "滚到底自动加载下一页")
                    Toggle(isOn: $settings.autoExpand) {
                        HStack { rowIcon("rectangle.expand.vertical", .blue); Text("自动展开楼中楼") }
                    }
                    Toggle(isOn: $settings.showSignature) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { rowIcon("signature", .pink); Text("显示签名") }
                            Text("楼层下方显示作者的签名").font(.footnote).foregroundColor(.secondary)
                                .padding(.leading, 42)
                        }
                    }
                    Toggle(isOn: $settings.translateEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { rowIcon("character.bubble.fill", .green); Text("帖子翻译") }
                            Text("在帖子顶栏显示翻译按钮").font(.footnote).foregroundColor(.secondary)
                                .padding(.leading, 42)
                        }
                    }
                    settingPicker("界面语言", icon: "globe", color: .teal,
                                  selection: $settings.language,
                                  options: [("system", "跟随系统"), ("zh-Hans", "简体中文"),
                                            ("zh-Hant", "繁體中文"), ("en", "English")],
                                  subtitle: "覆盖主要界面文案，帖子内容不变")
                    Toggle(isOn: $settings.dnd) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack { rowIcon("moon.zzz.fill", .indigo); Text("夜间免打扰") }
                            Text("23:00–07:00 不推送本地通知").font(.footnote).foregroundColor(.secondary)
                                .padding(.leading, 42)
                        }
                    }
                }
                Section {
                    Button { showInvite = true } label: {
                        HStack { rowIcon("person.2.fill", .pink); Text("邀请好友"); Spacer()
                            Image(systemName: "chevron.right").font(.footnote).foregroundColor(.secondary) }
                    }.foregroundColor(.primary)
                    NavigationLink { StickerManageView() } label: {
                        rowIcon("face.smiling.fill", .orange); Text("表情包")
                    }
                    NavigationLink { NotifySettingsView() } label: {
                        rowIcon("bell.fill", .purple); Text("通知提醒")
                    }
                    Button {
                        Task { await ImageLoader.shared.clearDisk(); toast = "图片与头像缓存已清理" }
                    } label: {
                        HStack { rowIcon("trash", .gray); Text("清理图片缓存（含头像）") }
                    }.foregroundColor(.primary)
                }
                Section {
                    HStack {
                        rowIcon("photo.on.rectangle.angled", .teal)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("NodeImage 图床")
                            Text(nodeImageAuthorized ? "已授权，发帖/回复可直接传图" : "未授权，传图前需用 NodeSeek 账号授权")
                                .font(.footnote).foregroundColor(.secondary)
                        }
                        Spacer()
                        if nodeImageAuthorized {
                            Button("取消授权", role: .destructive) {
                                NodeImageKey.clear(); nodeImageAuthorized = false
                            }.font(.footnote)
                        } else {
                            Button("授权") { showNodeImageAuth = true }.font(.footnote)
                        }
                    }
                }
                Section {
                    Text("Seekly 1.0 · 自己写的 SwiftUI 客户端，非官方应用")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle(settings.t("我的"))
            .sheet(isPresented: $showLogin) { LoginSheet() }
            .sheet(isPresented: $showNodeImageAuth) {
                NodeImageAuthSheet { nodeImageAuthorized = true }
            }
            .sheet(isPresented: $showInvite) {
                ShareSheet(items: ["来 NodeSeek 一起玩：\(NSConfig.base)"])
            }
            .alert("提示", isPresented: .constant(toast != nil)) { Button("好") { toast = nil } }
                message: { Text(toast ?? "") }
            .task { await refreshUser() }
        }
    }
    private func rowIcon(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 15)).foregroundColor(.white)
            .frame(width: 30, height: 30).background(color.opacity(0.85)).cornerRadius(8)
    }
    private func settingPicker(_ title: String, icon: String, color: Color,
                               selection: Binding<String>, options: [(String, String)],
                               subtitle: String? = nil) -> some View {
        HStack {
            rowIcon(icon, color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let subtitle { Text(subtitle).font(.footnote).foregroundColor(.secondary) }
            }
            Spacer()
            Picker("", selection: selection) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
            }.pickerStyle(.menu).labelsHidden()
        }
    }
    private func checkIn() async {
        do { toast = try await ActionRepository().checkIn() }
        catch { toast = "签到失败：\(error.localizedDescription)" }
    }
    private func refreshUser() async {
        guard session.isLoggedIn || session.currentUser != nil else { return }
        if let u = try? await PostRepository().currentUser() {
            session.setCurrentUser(u); session.sessionExpired = false
        } else if session.currentUser != nil {
            session.sessionExpired = true
        }
    }
}

struct AccountsView: View {
    @Binding var showLogin: Bool
    @EnvironmentObject var session: SessionStore
    @Environment(\.dismiss) var dismiss
    var body: some View {
        List {
            ForEach(session.accounts) { a in
                HStack(spacing: 12) {
                    AvatarView(uid: a.uid, pageURL: nil, size: 40, name: a.name)
                    Text(a.name)
                    Spacer()
                    if a.id == session.currentID {
                        Image(systemName: "checkmark.circle.fill").foregroundColor(.orange)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    session.switchAccount(a.id)
                    Task {
                        if let u = try? await PostRepository().currentUser() { session.setCurrentUser(u) }
                    }
                    dismiss()
                }
                .swipeActions {
                    Button("删除", role: .destructive) { session.removeAccount(a.id) }
                }
            }
            Button {
                // new account: fresh login, snapshot saved under its uid
                Task { await WebCookieSync.pushToWebView([]) }
                showLogin = true; dismiss()
            } label: { Label("添加账号", systemImage: "plus.circle") }
        }
        .navigationTitle("账号管理").navigationBarTitleDisplayMode(.inline)
    }
}

struct StickerManageView: View {
    @EnvironmentObject var local: LocalStore
    @State private var newSticker = ""
    @State private var showNodeImageAuth = false
    @State private var nodeImageAuthorized = NodeImageKey.isAuthorized
    var body: some View {
        List {
            Section("添加（输入 emoji 或文字表情）") {
                HStack {
                    TextField("例如 🐔", text: $newSticker)
                    Button("添加") {
                        let t = newSticker.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty && !local.stickers.contains(t) {
                            local.stickers.append(t); local.saveStickers()
                        }
                        newSticker = ""
                    }
                }
            }
            Section("我的表情包（回复框内可直接插入）") {
                ForEach(local.stickers, id: \.self) { s in Text(s).font(.title3) }
                    .onDelete { idx in local.stickers.remove(atOffsets: idx); local.saveStickers() }
                    .onMove { from, to in local.stickers.move(fromOffsets: from, toOffset: to); local.saveStickers() }
            }
        }
        .navigationTitle("表情包").navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

struct NotifySettingsView: View {
    @EnvironmentObject var settings: AppSettings
    var body: some View {
        Form {
            Section {
                Toggle("收件箱提醒", isOn: $settings.notifyInbox)
                Toggle("关键词提醒", isOn: $settings.notifyKeyword)
                if settings.notifyKeyword {
                    TextField("关键词，逗号分隔", text: $settings.keywordsText)
                }
            } footer: {
                Text("通过后台刷新检查新帖/未读并推送本地通知（系统调度，约 30 分钟起）；夜间免打扰时段不推送。")
            }
            Section {
                Button("请求通知权限") { NotifyService.requestAuth() }
                Button("立即检查一次") { Task { await NotifyService.check() } }
            }
        }
        .navigationTitle("通知提醒").navigationBarTitleDisplayMode(.inline)
        .onChange(of: settings.notifyInbox) { _, v in if v { NotifyService.requestAuth(); NotifyService.scheduleBackground() } }
        .onChange(of: settings.notifyKeyword) { _, v in if v { NotifyService.requestAuth(); NotifyService.scheduleBackground() } }
    }
}
