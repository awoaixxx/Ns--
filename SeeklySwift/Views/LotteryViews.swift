import SwiftUI

/// 抽奖帖信息：主楼里带本帖开奖链接
/// `/lucky?post={id}&time={毫秒}&count={中奖人数}&start={起始楼层}…` 时成立。
/// 链接里没有奖品名，奖品从正文的「奖品：xxx x2」行提取。
struct LotteryInfo {
    struct Prize: Identifiable {
        let id: Int
        var name: String
        var quantity: Int
    }
    var prizes: [Prize]
    var drawDate: Date?
    var url: URL
    /// 开奖链接参数，中奖名单按原站同一算法算（见
    /// LotteryRepository）：post/time/count/start/duplicate。
    var postID: Int
    var timeMs: Int64
    var count: Int
    var startFloor: Int
    /// duplicate=false 表示去重（原站参数语义反着写）。
    var removeDuplicates: Bool

    init?(detail d: PostDetail, fallbackTitle: String) {
        // 链接可能在 Markdown 原文、渲染文本或整段链接里
        let haystack = ([d.rawContent]
            + d.blocks.map { $0.text }
            + d.blocks.compactMap { $0.linkURL })
            .joined(separator: "\n")
            .replacingOccurrences(of: "&amp;", with: "&")

        var found: (url: URL, query: [String: String])?
        let linkPattern = #"/lucky\?[A-Za-z0-9_=&%.\-]+"#
        var from = haystack.startIndex
        while let r = haystack.range(of: linkPattern, options: .regularExpression,
                                     range: from..<haystack.endIndex) {
            from = r.upperBound
            guard let comps = URLComponents(string: NSConfig.base + haystack[r]),
                  let url = comps.url else { continue }
            var q: [String: String] = [:]
            for item in comps.queryItems ?? [] { q[item.name] = item.value }
            // 只认本帖的开奖链接，引用别人抽奖帖的不算；改过链接时取第一个
            if q["post"] == String(d.id) { found = (url, q); break }
        }
        guard let found else { return nil }
        url = found.url
        postID = d.id
        timeMs = found.query["time"].flatMap { Double($0) }
            .map { Int64($0.rounded()) } ?? 0
        drawDate = timeMs > 0
            ? Date(timeIntervalSince1970: Double(timeMs) / 1000) : nil
        count = max(1, found.query["count"].flatMap { Int($0) } ?? 1)
        startFloor = max(1, found.query["start"].flatMap { Int($0) } ?? 1)
        removeDuplicates = found.query["duplicate"] == "false"

        let lines = d.blocks.flatMap { $0.text.components(separatedBy: "\n") }
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " \t•*")) }
        func value(after pattern: String, in line: String) -> String? {
            guard let r = line.range(of: pattern, options: .regularExpression) else { return nil }
            let v = String(line[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            return v.isEmpty ? nil : v
        }
        var items: [(name: String, quantity: Int?)] = []
        for line in lines {
            guard var name = value(after: #"^奖品[一二三四五六七八九十0-9]*\s*[:：]"#, in: line)
            else { continue }
            var quantity: Int?
            // 行尾的「x2」「×2」「*2」；要求前面不是字母数字，避免误切型号
            if let r = name.range(of: #"(?<![A-Za-z0-9])[xX×*]\s*[0-9]{1,4}\s*$"#,
                                  options: .regularExpression) {
                quantity = Int(name[r].filter { $0.isNumber })
                name = String(name[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            if !name.isEmpty { items.append((name, quantity)) }
        }

        // 只有一种奖品且行尾没写数量：依次用「数量：N」行、链接的中奖人数
        let declared = lines.lazy
            .compactMap { value(after: #"^数量\s*[:：]"#, in: $0) }
            .compactMap { Int($0.prefix { $0.isNumber }) }
            .first
        let linkCount = count
        let single = items.count <= 1

        if items.isEmpty {
            // 没写「奖品：」行：用标题去掉「【抽奖】」一类前缀
            let title = d.title.isEmpty ? fallbackTitle : d.title
            let stripped = title.replacingOccurrences(
                of: #"^(\s*[\[【「(（][^\]】」)）]{0,6}(抽奖|开奖)[^\]】」)）]{0,6}[\]】」)）])+\s*"#,
                with: "", options: .regularExpression)
            items = [(stripped.isEmpty ? title : stripped, nil)]
        }
        prizes = items.enumerated().map { i, item in
            Prize(id: i, name: item.name,
                  quantity: item.quantity ?? (single ? (declared ?? linkCount) : 1))
        }
    }
}

/// 主楼底部的抽奖卡片：礼物图标 + 奖品内容 + 数量。
/// 开奖后显示「已开奖」徽标和中奖用户（头像+用户名+楼层，
/// 点进软件内部主页）；名单从原站开奖页真实抓取，抓不到
/// 显示加载/重试，不显示假名单。
struct LotteryCard: View {
    var info: LotteryInfo
    /// 中奖用户点进内部主页（详情根单一 navigationDestination）。
    var onMention: ((Int, String) -> Void)? = nil
    @EnvironmentObject var settings: AppSettings
    @State private var showPage = false
    @State private var winners: [LotteryWinner]?
    @State private var loadingWinners = false
    @State private var winnersFailed = false
    @State private var winnersFailReason: String?
    @State private var retryTick = 0
    @State private var now = Date()
    @Environment(\.scenePhase) private var scenePhase

    private var isDrawn: Bool {
        guard let date = info.drawDate else { return winners != nil }
        return date <= now
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(info.prizes) { prize in
                HStack(spacing: 12) {
                    Image(systemName: "gift.fill")
                        .font(.system(size: 24))
                        .foregroundColor(.white)
                        .frame(width: 52, height: 52)
                        .background(LinearGradient(colors: [.orange, .red],
                                                   startPoint: .topLeading,
                                                   endPoint: .bottomTrailing))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .accessibilityHidden(true)
                    Text(prize.name)
                        .font(settings.font(15, weight: .semibold))
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Text(verbatim: "×\(prize.quantity)")
                        .font(settings.font(17, weight: .bold))
                        .foregroundColor(.orange)
                        .fixedSize()
                }
            }
            Divider()
            // drawDate 缺失也展示名单区：加载/失败重试不被隐藏。
            if isDrawn || info.drawDate == nil {
                drawnSection
            }
            HStack(spacing: 8) {
                if isDrawn {
                    Text("已开奖")
                        .font(settings.font(12, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.orange)
                        .clipShape(Capsule())
                }
                if let date = info.drawDate {
                    Text(verbatim: "开奖时间 \(Self.format(date))")
                        .font(settings.font(13))
                        .foregroundColor(.secondary)
                } else {
                    Text("开奖时间未知")
                        .font(settings.font(13))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 8)
                Button("查看开奖") { showPage = true }
                    .font(settings.font(14, weight: .semibold))
                    .foregroundColor(settings.accent)
                    .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(Color.orange.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .sheet(isPresented: $showPage) {
            NavigationStack {
                SiteWebPageView(title: "开奖", url: info.url)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { showPage = false }
                        }
                    }
            }
        }
        .task(id: "\(info.url.absoluteString)#\(retryTick)") {
            let tick = retryTick
            // 还没到开奖时间：等到点再抓（最多等 1 小时内的一次，
            // 更久的靠回前台/下次进详情刷新），不提前误报已开奖。
            if let date = info.drawDate, date > Date() {
                let wait = date.timeIntervalSinceNow
                guard wait <= 3600 else { return }
                try? await Task.sleep(nanoseconds: UInt64(max(0, wait + 2) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                now = Date()
            }
            guard winners == nil else { return }
            loadingWinners = true
            winnersFailed = false
            winnersFailReason = nil
            do {
                let result = try await LotteryRepository().winners(info: info)
                guard tick == retryTick, !Task.isCancelled else {
                    if tick == retryTick { loadingWinners = false }
                    return
                }
                winners = result
            } catch {
                if tick == retryTick, !Task.isCancelled {
                    winnersFailed = true
                    winnersFailReason = (error as? LotteryError)?.message
                }
            }
            if tick == retryTick { loadingWinners = false }
        }
        .onChange(of: scenePhase) { _, phase in
            // 回前台刷新：>1 小时未等到的开奖、或后台期间已开奖，
            // 在此重新判定并抓名单。
            guard phase == .active else { return }
            now = Date()
            if winners == nil, !loadingWinners,
               info.drawDate == nil || info.drawDate! <= now {
                retryTick += 1
            }
        }
    }

    @ViewBuilder
    private var drawnSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("中奖用户")
                .font(settings.font(14, weight: .bold))
                .foregroundColor(.orange)
            if let winners {
                if winners.isEmpty {
                    Text("暂无中奖名单")
                        .font(settings.font(13))
                        .foregroundColor(.secondary)
                }
                ForEach(winners) { w in
                    HStack(spacing: 10) {
                        Text(verbatim: String(w.rank))
                            .font(settings.font(14, weight: .bold))
                            .foregroundColor(.orange)
                            .frame(width: 24, alignment: .leading)
                        UserProfileTap(uid: w.uid, name: w.name, onTap: onMention) {
                            AvatarView(uid: w.uid, pageURL: w.avatarURL,
                                       size: 34, name: w.name)
                        }
                        UserProfileTap(uid: w.uid, name: w.name, onTap: onMention) {
                            Text(w.name)
                                .font(settings.font(15, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                        }
                        if let note = w.note {
                            Text(verbatim: "（\(note)）")
                                .font(settings.font(12))
                                .foregroundColor(.red)
                                .fixedSize()
                        }
                        Spacer(minLength: 8)
                        if let floor = w.floor {
                            Text(verbatim: "\(floor)楼")
                                .font(settings.font(13))
                                .foregroundColor(.secondary)
                                .fixedSize()
                        }
                    }
                }
            } else if loadingWinners {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在加载中奖名单…")
                        .font(settings.font(13))
                        .foregroundColor(.secondary)
                }
            } else if winnersFailed {
                HStack(spacing: 8) {
                    Text(winnersFailReason ?? "中奖名单加载失败")
                        .font(settings.font(13))
                        .foregroundColor(.secondary)
                    Button("重试") { retryTick += 1 }
                        .font(settings.font(13, weight: .semibold))
                        .foregroundColor(settings.accent)
                        .buttonStyle(.plain)
                }
            } else if info.drawDate == nil {
                Text("开奖时间未知，正在尝试加载中奖名单…")
                    .font(settings.font(13))
                    .foregroundColor(.secondary)
            }
        }
    }

    private static func format(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }
}
