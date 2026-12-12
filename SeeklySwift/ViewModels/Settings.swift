import SwiftUI
import UserNotifications
import BackgroundTasks

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    @AppStorage("set.appearance") var appearance = "system"      // system/light/dark
    @AppStorage("set.accent") var accentIndex = 0
    @AppStorage("set.font") var fontName = "system"             // system/rounded/serif/mono
    @AppStorage("set.fontSize") var fontSize = 1                // 0小 1中 2大 3特大
    /// 帖子列表布局大小（1.1.17 起取代旧「紧凑布局」开关）：
    /// 滑杆连续调节 0.8–1.25，1.0 为默认。旧开关值在 init 迁移。
    @AppStorage("set.layoutScale") var layoutScale = 1.0
    @AppStorage("set.commentMode") var commentMode = "scroll"   // scroll/page
    @AppStorage("set.autoExpand.v2") var autoExpand = true   // 楼中楼默认展开（照 Seekly 视频），设置里可关
    @AppStorage("set.showSignature") var showSignature = true
    @AppStorage("set.translate") var translateEnabled = false
    @AppStorage("set.language") var language = "system"         // system/zh-Hans/zh-Hant/en
    @AppStorage("set.dnd") var dnd = false
    @AppStorage("set.autoCheckIn") var autoCheckIn = true
    @AppStorage("set.notifyKeyword") var notifyKeyword = false
    @AppStorage("set.notifyInbox") var notifyInbox = false
    @AppStorage("set.keywords") var keywordsText = ""
    @AppStorage("set.sort") var sortRaw = SortMode.newPost.rawValue

    static let accents: [(String, Color)] = [
        ("橙", .orange), ("蓝", .blue), ("绿", .green), ("红", .red),
        ("紫", .purple), ("粉", .pink), ("青", .teal), ("靛", .indigo)
    ]
    var accent: Color { Self.accents[min(max(accentIndex, 0), Self.accents.count - 1)].1 }
    var colorScheme: ColorScheme? {
        appearance == "light" ? .light : appearance == "dark" ? .dark : nil
    }
    var fontDesign: Font.Design {
        switch fontName { case "rounded": return .rounded; case "serif": return .serif
        case "mono": return .monospaced; default: return .default }
    }
    init() {
        // 旧「紧凑布局」开关迁移：开=偏小（0.86，约旧紧凑档），
        // 关/没设置过=默认 1.0；只迁移一次，之后以滑杆值为准。
        let d = UserDefaults.standard
        if d.object(forKey: "set.layoutScale") == nil {
            layoutScale = d.bool(forKey: "set.compact") ? 0.86 : 1.0
        }
    }
    /// 布局大小钳制在滑杆范围，防极端值挤坏/撑爆列表。
    var layout: CGFloat { CGFloat(min(max(layoutScale, 0.8), 1.25)) }
    /// 字号联动幅度减半：布局 80%–125% 时列表字号约 90%–112.5%。
    var layoutFontScale: CGFloat { 1 + (layout - 1) * 0.5 }
    var baseFontSize: CGFloat { [14, 16, 18, 20][min(max(fontSize, 0), 3)] }
    func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size * baseFontSize / 16.0, weight: weight, design: fontDesign)
    }
    var effectiveLanguage: String {
        if language != "system" { return language }
        let pref = Locale.preferredLanguages.first ?? "zh-Hans"
        if pref.hasPrefix("zh-Hant") || pref.contains("TW") || pref.contains("HK") { return "zh-Hant" }
        if pref.hasPrefix("en") { return "en" }
        return "zh-Hans"
    }
    /// Main UI strings only (tab bar, settings, common actions). Post content stays as-is.
    func t(_ key: String) -> String {
        let table: [String: [String: String]] = [
            "首页": ["zh-Hant": "首頁", "en": "Home"],
            "历史": ["zh-Hant": "歷史", "en": "History"],
            "搜索": ["zh-Hant": "搜尋", "en": "Search"],
            "消息": ["zh-Hant": "訊息", "en": "Messages"],
            "我的": ["zh-Hant": "我的", "en": "Me"],
            "设置": ["zh-Hant": "設定", "en": "Settings"],
            "登录": ["zh-Hant": "登入", "en": "Log in"],
            "发帖": ["zh-Hant": "發帖", "en": "New post"],
            "回复": ["zh-Hant": "回覆", "en": "Reply"],
            "取消": ["zh-Hant": "取消", "en": "Cancel"],
            "发送": ["zh-Hant": "傳送", "en": "Send"],
            "写下你的回复": ["zh-Hant": "寫下你的回覆", "en": "Write a reply"],
        ]
        return table[key]?[effectiveLanguage] ?? key
    }
    var inDND: Bool {
        guard dnd else { return false }
        let h = Calendar.current.component(.hour, from: Date())
        return h >= 23 || h < 7
    }
}

// MARK: - Local persistence: history / read / search keywords / stickers
@MainActor
final class LocalStore: ObservableObject {
    static let shared = LocalStore()
    @Published var history: [PostSummary] = []
    @Published var readIDs: Set<Int> = []
    @Published var searchKeywords: [String] = []
    @Published var stickers: [String] = ["😀","😂","🥲","👍","🍗","🔥","🎉","🤔","😅","🙏","💯","🐔"]

    init() {
        let d = UserDefaults.standard
        if let data = d.data(forKey: "local.history"),
           let v = try? JSONDecoder().decode([PostSummary].self, from: data) { history = v }
        readIDs = Set(d.array(forKey: "local.read") as? [Int] ?? [])
        searchKeywords = d.stringArray(forKey: "local.searchKw") ?? []
        if let s = d.stringArray(forKey: "local.stickers"), !s.isEmpty { stickers = s }
    }
    func recordView(_ p: PostSummary) {
        history.removeAll { $0.id == p.id }
        history.insert(p, at: 0)
        if history.count > 200 { history = Array(history.prefix(200)) }
        readIDs.insert(p.id)
        let d = UserDefaults.standard
        if let data = try? JSONEncoder().encode(history) { d.set(data, forKey: "local.history") }
        d.set(Array(readIDs), forKey: "local.read")
    }
    func clearHistory() {
        history = []; UserDefaults.standard.removeObject(forKey: "local.history")
    }
    func addKeyword(_ k: String) {
        let t = k.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        searchKeywords.removeAll { $0 == t }; searchKeywords.insert(t, at: 0)
        searchKeywords = Array(searchKeywords.prefix(20))
        UserDefaults.standard.set(searchKeywords, forKey: "local.searchKw")
    }
    func clearKeywords() { searchKeywords = []; UserDefaults.standard.removeObject(forKey: "local.searchKw") }
    func saveStickers() { UserDefaults.standard.set(stickers, forKey: "local.stickers") }
}

// MARK: - Local notifications + background refresh
enum NotifyService {
    static let taskID = "com.example.nodeseekswift.refresh"
    static func requestAuth() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }
    static func scheduleBackground() {
        let req = BGAppRefreshTaskRequest(identifier: taskID)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 30 * 60)
        try? BGTaskScheduler.shared.submit(req)
    }
    static func handleBackground(_ task: BGAppRefreshTask) {
        scheduleBackground()
        let work = Task { await check(); task.setTaskCompleted(success: true) }
        task.expirationHandler = { work.cancel(); task.setTaskCompleted(success: false) }
    }
    @MainActor static func check() async {
        let s = AppSettings.shared
        guard (s.notifyKeyword || s.notifyInbox), !s.inDND else { return }
        if s.notifyInbox {
            let n = await MessageRepository().unreadCount()
            let last = UserDefaults.standard.integer(forKey: "notify.lastUnread")
            if n > last { push(title: "NodeSeek", body: "你有 \(n) 条未读消息") }
            UserDefaults.standard.set(n, forKey: "notify.lastUnread")
        }
        if s.notifyKeyword {
            let kws = s.keywordsText.split(whereSeparator: { ",， ".contains($0) }).map(String.init).filter { !$0.isEmpty }
            guard !kws.isEmpty, let posts = try? await PostRepository().list(category: .all, sort: .newPost, page: 1) else { return }
            var seen = Set(UserDefaults.standard.array(forKey: "notify.seenPosts") as? [Int] ?? [])
            for p in posts where kws.contains(where: { p.title.lowercased().contains($0.lowercased()) }) && !seen.contains(p.id) {
                push(title: "关键词命中", body: p.title); seen.insert(p.id)
            }
            UserDefaults.standard.set(Array(seen.suffix(500)), forKey: "notify.seenPosts")
        }
    }
    static func push(title: String, body: String) {
        let c = UNMutableNotificationContent(); c.title = title; c.body = body; c.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}
