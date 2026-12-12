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
        drawDate = found.query["time"].flatMap { Double($0) }
            .map { Date(timeIntervalSince1970: $0 / 1000) }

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
        let count = found.query["count"].flatMap { Int($0) } ?? 1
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
                  quantity: item.quantity ?? (single ? (declared ?? count) : 1))
        }
    }
}

/// 主楼底部的抽奖卡片：礼物图标 + 奖品内容 + 数量。
struct LotteryCard: View {
    var info: LotteryInfo
    @EnvironmentObject var settings: AppSettings
    @State private var showPage = false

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
            HStack {
                if let date = info.drawDate {
                    Text(verbatim: "\(date > Date() ? "开奖时间" : "已到开奖时间") \(Self.format(date))")
                }
                Spacer(minLength: 8)
                Button("查看开奖") { showPage = true }
                    .font(settings.font(14, weight: .semibold))
                    .foregroundColor(settings.accent)
                    .buttonStyle(.plain)
            }
            .font(settings.font(13))
            .foregroundColor(.secondary)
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
    }

    private static func format(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }
}
