import SwiftUI
import UIKit

/// 统一信息流帖子行入口：根据用户选择的 `FeedTemplate` 分发到 5 套
/// 独立排版模板（杂志精排 / 精致卡片 / 论坛榜单 / 轻盈杂志 / 经典原版），
/// 并统一挂载点击与长按 Peek & Pop 预览菜单。
struct FeedPostRow: View {
    var post: PostSummary
    var isRead: Bool? = nil
    var titleLines: Int = 3
    var showAuthor: Bool = true
    var onOpen: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var settings: AppSettings

    private var readFlag: Bool {
        isRead ?? LocalStore.shared.readIDs.contains(post.id)
    }

    var body: some View {
        let theme = settings.resolvedTheme(dark: scheme == .dark)
        switch settings.feedTemplate {
        case .editorial:
            attachInteractions {
                EditorialPostRow(post: post, isRead: readFlag, titleLines: titleLines,
                                 showAuthor: showAuthor, theme: theme)
            }
        case .modernCard:
            attachInteractions {
                ModernCardPostRow(post: post, isRead: readFlag, titleLines: titleLines,
                                  showAuthor: showAuthor, theme: theme)
            }
        case .compactBoard:
            attachInteractions {
                CompactBoardPostRow(post: post, isRead: readFlag, titleLines: titleLines,
                                    showAuthor: showAuthor, theme: theme)
            }
        case .timeline:
            attachInteractions {
                TimelinePostRow(post: post, isRead: readFlag, titleLines: titleLines,
                                showAuthor: showAuthor, theme: theme)
            }
        case .classic:
            PostRow(post: post, titleLines: titleLines, showAuthor: showAuthor,
                    isRead: readFlag, onOpen: onOpen)
                .themedFeedRow()
        }
    }

    private func attachInteractions<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .contentShape(Rectangle())
            .onTapGesture { onOpen?() }
            .contextMenu {
                Button {
                    onOpen?()
                } label: {
                    Label("打开帖子", systemImage: "arrow.up.right.square")
                }
                Button {
                    UIPasteboard.general.string = "\(NSConfig.base)/post-\(post.id)-1"
                } label: {
                    Label("复制帖子链接", systemImage: "link")
                }
                Button {
                    UIPasteboard.general.string = "\(post.id)"
                } label: {
                    Label("复制帖子 ID", systemImage: "number")
                }
            } preview: {
                PostLongPressPreviewView(summary: post)
                    .environmentObject(settings)
                    .environmentObject(SessionStore.shared)
                    .environmentObject(LocalStore.shared)
            }
    }
}

// MARK: - 共用微型组件（板块胶囊 / 状态徽标 / 热度判断）

private enum FeedMetricStyle {
    static func isHot(_ comments: Int) -> Bool { comments >= 30 }
}

private struct CategoryMicroTag: View {
    let text: String
    let theme: AppTheme
    var fontSize: CGFloat = 11

    var body: some View {
        let tint = FeedTemplate.categoryTint(for: text, accent: theme.accent, dark: theme.isDark)
        Text(text)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundColor(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(tint.opacity(theme.isDark ? 0.18 : 0.11), in: Capsule())
            .fixedSize()
    }
}

private struct PostStatusPills: View {
    let post: PostSummary
    let accent: Color

    var body: some View {
        HStack(spacing: 5) {
            if post.pinned {
                HStack(spacing: 2.5) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 8.5, weight: .bold))
                    Text("置顶")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundColor(accent)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2)
                .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            if post.locked {
                HStack(spacing: 2.5) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 8.5))
                    Text("锁定")
                        .font(.system(size: 10, weight: .medium))
                }
                .foregroundColor(.secondary)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            if let r = post.requiredLevel, r > 0 {
                Text(r == 255 ? "私密" : "Lv.\(r)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(accent)
                    .padding(.horizontal, 5.5)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .fixedSize()
    }
}

// MARK: - 1. 杂志精排（默认新模板：三层清晰层级 + 右侧板块胶囊 + 热帖回复胶囊）
private struct EditorialPostRow: View {
    let post: PostSummary
    let isRead: Bool
    let titleLines: Int
    let showAuthor: Bool
    let theme: AppTheme
    @EnvironmentObject private var settings: AppSettings

    private var timeLabel: String { englishRelative(post.timeText) }
    private var hot: Bool { FeedMetricStyle.isHot(post.comments) }

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 8 * settings.layout) {
            // 第一层：小头像 + 作者 + 时间（左） / 板块微胶囊（右）
            HStack(spacing: 7) {
                if showAuthor, !post.author.isEmpty {
                    AvatarView(uid: post.authorUID, pageURL: post.avatarURL,
                               size: 20 * settings.layout, name: post.author)
                    Text(post.author)
                        .font(settings.font(12.5 * settings.layoutFontScale, weight: .medium))
                        .foregroundColor(.primary.opacity(isRead ? 0.55 : 0.85))
                        .lineLimit(1)
                }
                if !timeLabel.isEmpty {
                    if showAuthor && !post.author.isEmpty {
                        Text("·")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary.opacity(0.6))
                    }
                    Text(timeLabel)
                        .font(settings.font(12 * settings.layoutFontScale))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if !post.category.isEmpty {
                    CategoryMicroTag(text: post.category, theme: theme, fontSize: 10.5)
                }
            }

            // 第二层：突出标题（未读 semibold，已读降级 regular + secondary）
            Text(post.title)
                .font(settings.font(16.5 * settings.layoutFontScale,
                                    weight: isRead ? .regular : .semibold))
                .lineSpacing(3.5)
                .foregroundColor(isRead ? .secondary : .primary)
                .lineLimit(titleLines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            // 第三层：状态徽标 + 浏览数（左） / 回复胶囊（右，热帖轻高亮）
            if post.countsKnown != false || post.pinned || post.locked || (post.requiredLevel ?? 0) > 0 {
                HStack(spacing: 8) {
                    if post.pinned || post.locked || (post.requiredLevel ?? 0) > 0 {
                        PostStatusPills(post: post, accent: theme.accent)
                    }
                    if post.countsKnown != false {
                        HStack(spacing: 4) {
                            Image(systemName: "eye")
                                .font(.system(size: 11))
                            Text(formatCount(post.views))
                                .font(settings.font(12 * settings.layoutFontScale).monospacedDigit())
                        }
                        .foregroundColor(.secondary.opacity(0.82))
                    }
                    Spacer(minLength: 6)
                    if post.countsKnown != false {
                        HStack(spacing: 4) {
                            Image(systemName: hot ? "flame.fill" : "bubble.right")
                                .font(.system(size: 10.5, weight: hot ? .semibold : .regular))
                            Text(verbatim: formatCount(post.comments))
                                .font(settings.font(12 * settings.layoutFontScale,
                                                    weight: hot ? .semibold : .medium).monospacedDigit())
                        }
                        .foregroundColor(hot ? theme.accent : .secondary)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3.5)
                        .background(
                            hot ? theme.accent.opacity(theme.isDark ? 0.18 : 0.11)
                                : Color.secondary.opacity(theme.isDark ? 0.14 : 0.08),
                            in: Capsule()
                        )
                    }
                }
            }
        }
        .padding(.horizontal, theme.listLayout == .flush ? 16 : 14)
        .padding(.vertical, (theme.listLayout == .flush ? 13 : 12) * settings.layout)

        if theme.listLayout == .flush {
            VStack(spacing: 0) {
                content
                Divider()
                    .overlay(theme.dividerColor)
                    .padding(.leading, 16)
            }
        } else {
            let shape = RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            content
                .background(theme.surfaceBackground, in: shape)
                .overlay(
                    shape.stroke(theme.borderColor, lineWidth: theme.cardBorderWidth)
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: theme.cardHasShadow ? Color.black.opacity(0.045) : .clear,
                    radius: theme.cardHasShadow ? 6 : 0,
                    x: 0,
                    y: theme.cardHasShadow ? 2 : 0
                )
                .padding(.horizontal, 12)
                .padding(.vertical, max(theme.cardSpacing / 2, 4))
        }
    }
}

// MARK: - 2. 精致卡片（独立圆角卡片 + 头部 32pt 头像行 + 无双倍边距）
private struct ModernCardPostRow: View {
    let post: PostSummary
    let isRead: Bool
    let titleLines: Int
    let showAuthor: Bool
    let theme: AppTheme
    @EnvironmentObject private var settings: AppSettings

    private var timeLabel: String { englishRelative(post.timeText) }
    private var hot: Bool { FeedMetricStyle.isHot(post.comments) }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(theme.cardCornerRadius, 16), style: .continuous)
        let cardSurface = theme.id == .liquid && !theme.isDark && !settings.hasCustomPageBackground
            ? Color.white
            : theme.surfaceBackground
        VStack(alignment: .leading, spacing: 10 * settings.layout) {
            // 头部：32pt 头像 + 两行作者/时间 + 右侧状态
            HStack(spacing: 9) {
                if showAuthor, !post.author.isEmpty {
                    AvatarView(uid: post.authorUID, pageURL: post.avatarURL,
                               size: 32 * settings.layout, name: post.author)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(post.author)
                                .font(settings.font(13.5 * settings.layoutFontScale, weight: .semibold))
                                .foregroundColor(.primary.opacity(isRead ? 0.6 : 1.0))
                                .lineLimit(1)
                            if let lv = post.level {
                                Text(verbatim: "Lv.\(lv)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(.secondary)
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1)
                                    .background(Color.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                        if !timeLabel.isEmpty {
                            Text(timeLabel)
                                .font(settings.font(11.5 * settings.layoutFontScale))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                    }
                } else if !timeLabel.isEmpty {
                    Text(timeLabel)
                        .font(settings.font(11.5 * settings.layoutFontScale))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 6)
                if post.pinned || post.locked || (post.requiredLevel ?? 0) > 0 {
                    PostStatusPills(post: post, accent: theme.accent)
                }
            }

            // 正文标题
            Text(post.title)
                .font(settings.font(16 * settings.layoutFontScale,
                                    weight: isRead ? .regular : .semibold))
                .lineSpacing(3)
                .foregroundColor(isRead ? .secondary : .primary)
                .lineLimit(titleLines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            // 底部：板块微胶囊（左） / 浏览与评论（右）
            HStack(spacing: 8) {
                if !post.category.isEmpty {
                    CategoryMicroTag(text: post.category, theme: theme, fontSize: 11)
                }
                Spacer(minLength: 6)
                if post.countsKnown != false {
                    HStack(spacing: 12) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "eye")
                                .font(.system(size: 11))
                            Text(formatCount(post.views))
                                .font(settings.font(12 * settings.layoutFontScale).monospacedDigit())
                        }
                        .foregroundColor(.secondary.opacity(0.85))
                        HStack(spacing: 3.5) {
                            Image(systemName: hot ? "bubble.left.and.text.bubble.right.fill" : "bubble.right")
                                .font(.system(size: 11))
                            Text(verbatim: formatCount(post.comments))
                                .font(settings.font(12 * settings.layoutFontScale,
                                                    weight: hot ? .semibold : .medium).monospacedDigit())
                        }
                        .foregroundColor(hot ? theme.accent : .secondary)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13 * settings.layout)
        .background(cardSurface, in: shape)
        .overlay(
            shape.stroke(theme.borderColor, lineWidth: max(theme.cardBorderWidth, 0.6))
                .allowsHitTesting(false)
        )
        .shadow(
            color: theme.isDark || theme.id == .minimal ? .clear : Color.black.opacity(0.05),
            radius: theme.isDark || theme.id == .minimal ? 0 : 8,
            x: 0,
            y: theme.isDark || theme.id == .minimal ? 0 : 2
        )
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }
}

// MARK: - 3. 论坛榜单（高密度 + 右侧醒目回复数方标）
private struct CompactBoardPostRow: View {
    let post: PostSummary
    let isRead: Bool
    let titleLines: Int
    let showAuthor: Bool
    let theme: AppTheme
    @EnvironmentObject private var settings: AppSettings

    private var timeLabel: String { englishRelative(post.timeText) }
    private var hot: Bool { FeedMetricStyle.isHot(post.comments) }

    var body: some View {
        let content = HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6 * settings.layout) {
                Text(post.title)
                    .font(settings.font(15.5 * settings.layoutFontScale,
                                        weight: isRead ? .regular : .medium))
                    .lineSpacing(2.5)
                    .foregroundColor(isRead ? .secondary : .primary)
                    .lineLimit(titleLines)
                    .multilineTextAlignment(.leading)

                HStack(spacing: 6) {
                    if !post.category.isEmpty {
                        CategoryMicroTag(text: post.category, theme: theme, fontSize: 10)
                    }
                    if showAuthor, !post.author.isEmpty {
                        AvatarView(uid: post.authorUID, pageURL: post.avatarURL,
                                   size: 16 * settings.layout, name: post.author)
                        Text(post.author)
                            .font(settings.font(11.5 * settings.layoutFontScale))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    if !timeLabel.isEmpty {
                        Text(timeLabel)
                            .font(settings.font(11.5 * settings.layoutFontScale))
                            .foregroundColor(.secondary.opacity(0.85))
                            .lineLimit(1)
                    }
                    if post.pinned || post.locked || (post.requiredLevel ?? 0) > 0 {
                        PostStatusPills(post: post, accent: theme.accent)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if post.countsKnown != false {
                VStack(spacing: 1) {
                    Text(verbatim: formatCount(post.comments))
                        .font(settings.font(14.5 * settings.layoutFontScale, weight: .bold).monospacedDigit())
                        .foregroundColor(hot ? theme.accent : .primary.opacity(isRead ? 0.45 : 0.85))
                    Text(formatCount(post.views))
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundColor(.secondary.opacity(0.85))
                }
                .frame(minWidth: 46)
                .padding(.horizontal, 6)
                .padding(.vertical, 7)
                .background(
                    hot ? theme.accent.opacity(theme.isDark ? 0.18 : 0.12)
                        : Color.secondary.opacity(theme.isDark ? 0.12 : 0.07),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }
        }
        .padding(.horizontal, theme.listLayout == .flush ? 16 : 13)
        .padding(.vertical, 10.5 * settings.layout)

        if theme.listLayout == .flush {
            VStack(spacing: 0) {
                content
                Divider()
                    .overlay(theme.dividerColor)
                    .padding(.leading, 16)
            }
        } else {
            let shape = RoundedRectangle(cornerRadius: max(theme.cardCornerRadius, 12), style: .continuous)
            content
                .background(theme.surfaceBackground, in: shape)
                .overlay(
                    shape.stroke(theme.borderColor, lineWidth: theme.cardBorderWidth)
                        .allowsHitTesting(false)
                )
                .padding(.horizontal, 12)
                .padding(.vertical, 3.5)
        }
    }
}

// MARK: - 4. 轻盈杂志（无头像大字标题 + 顶部彩色分类圆点，极简阅读节奏）
private struct TimelinePostRow: View {
    let post: PostSummary
    let isRead: Bool
    let titleLines: Int
    let showAuthor: Bool
    let theme: AppTheme
    @EnvironmentObject private var settings: AppSettings

    private var timeLabel: String { englishRelative(post.timeText) }
    private var hot: Bool { FeedMetricStyle.isHot(post.comments) }

    var body: some View {
        let dotColor = FeedTemplate.categoryTint(for: post.category, accent: theme.accent, dark: theme.isDark)
        let content = VStack(alignment: .leading, spacing: 7 * settings.layout) {
            // 极简顶部索引行
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6.5, height: 6.5)
                if !post.category.isEmpty {
                    Text(post.category)
                        .font(settings.font(11.5 * settings.layoutFontScale, weight: .semibold))
                        .foregroundColor(dotColor)
                }
                if !timeLabel.isEmpty {
                    Text("·")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text(timeLabel)
                        .font(settings.font(11.5 * settings.layoutFontScale))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 6)
                if showAuthor, !post.author.isEmpty {
                    Text(post.author)
                        .font(settings.font(11.5 * settings.layoutFontScale))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            // 大号标题
            Text(post.title)
                .font(settings.font(17 * settings.layoutFontScale,
                                    weight: isRead ? .regular : .semibold))
                .lineSpacing(4)
                .foregroundColor(isRead ? .secondary : .primary)
                .lineLimit(titleLines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            // 轻盈底栏
            HStack(spacing: 10) {
                if post.pinned || post.locked || (post.requiredLevel ?? 0) > 0 {
                    PostStatusPills(post: post, accent: theme.accent)
                }
                if post.countsKnown != false {
                    Text("\(formatCount(post.views)) 浏览")
                        .font(settings.font(11.5 * settings.layoutFontScale).monospacedDigit())
                        .foregroundColor(.secondary.opacity(0.85))
                    Text("·")
                        .foregroundColor(.secondary.opacity(0.5))
                    Text("\(formatCount(post.comments)) 回复")
                        .font(settings.font(11.5 * settings.layoutFontScale,
                                            weight: hot ? .semibold : .regular).monospacedDigit())
                        .foregroundColor(hot ? theme.accent : .secondary.opacity(0.85))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, theme.listLayout == .flush ? 18 : 15)
        .padding(.vertical, 14 * settings.layout)

        if theme.listLayout == .flush {
            VStack(spacing: 0) {
                content
                Divider()
                    .overlay(theme.dividerColor)
                    .padding(.horizontal, 18)
            }
        } else {
            let shape = RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            content
                .background(theme.surfaceBackground, in: shape)
                .overlay(
                    shape.stroke(theme.borderColor, lineWidth: theme.cardBorderWidth)
                        .allowsHitTesting(false)
                )
                .padding(.horizontal, 12)
                .padding(.vertical, max(theme.cardSpacing / 2, 4))
        }
    }
}

// MARK: - 设置页实时预览用缩略行
struct FeedTemplatePreviewSample: View {
    let template: FeedTemplate
    let theme: AppTheme
    @EnvironmentObject private var settings: AppSettings

    private let title1 = "分享一套自建监控面板的轻量方案"
    private let title2 = "大家最近续费小鸡都选哪家的线路？"

    var body: some View {
        let spacing: CGFloat = (template == .modernCard || theme.listLayout != .flush) ? 6 : 0
        VStack(spacing: spacing) {
            sampleRow(title: title1, author: "alice", time: "2m", cat: "技术", views: "1.2k", replies: 42, hot: true, showDivider: true)
            sampleRow(title: title2, author: "bob", time: "8m", cat: "日常", views: "640", replies: 11, hot: false, showDivider: false)
        }
    }

    @ViewBuilder
    private func sampleRow(title: String, author: String, time: String, cat: String,
                           views: String, replies: Int, hot: Bool, showDivider: Bool) -> some View {
        let tint = FeedTemplate.categoryTint(for: cat, accent: theme.accent, dark: theme.isDark)
        let isCard = (template == .modernCard || theme.listLayout != .flush)
        let shape = RoundedRectangle(cornerRadius: min(max(theme.cardCornerRadius, 10), 12), style: .continuous)

        let inner: AnyView = {
            switch template {
            case .editorial:
                return AnyView(
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Circle().fill(theme.accent.opacity(0.28)).frame(width: 14, height: 14)
                            Text("\(author) · \(time)").font(settings.font(9.5)).foregroundColor(.secondary)
                            Spacer()
                            Text(cat).font(.system(size: 8.5, weight: .semibold)).foregroundColor(tint)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(tint.opacity(0.14), in: Capsule())
                        }
                        Text(title).font(settings.font(11.5, weight: .semibold)).foregroundColor(.primary).lineLimit(1)
                        HStack {
                            Text(views).font(.system(size: 9).monospacedDigit()).foregroundColor(.secondary)
                            Spacer()
                            Text("\(replies)").font(.system(size: 9, weight: .semibold).monospacedDigit())
                                .foregroundColor(hot ? theme.accent : .secondary)
                                .padding(.horizontal, 6).padding(.vertical, 1.5)
                                .background((hot ? theme.accent : Color.secondary).opacity(0.14), in: Capsule())
                        }
                    }
                )
            case .modernCard:
                return AnyView(
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Circle().fill(theme.accent.opacity(0.28)).frame(width: 18, height: 18)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(author).font(settings.font(9.5, weight: .semibold)).foregroundColor(.primary)
                                Text(time).font(settings.font(8.5)).foregroundColor(.secondary)
                            }
                            Spacer()
                        }
                        Text(title).font(settings.font(11.5, weight: .semibold)).foregroundColor(.primary).lineLimit(1)
                        HStack {
                            Text(cat).font(.system(size: 8.5, weight: .semibold)).foregroundColor(tint)
                                .padding(.horizontal, 5).padding(.vertical, 1.5)
                                .background(tint.opacity(0.14), in: Capsule())
                            Spacer()
                            Text("\(views) · \(replies)").font(.system(size: 9).monospacedDigit())
                                .foregroundColor(hot ? theme.accent : .secondary)
                        }
                    }
                )
            case .compactBoard:
                return AnyView(
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(settings.font(11, weight: .medium)).foregroundColor(.primary).lineLimit(1)
                            HStack(spacing: 4) {
                                Text(cat).font(.system(size: 8.5, weight: .semibold)).foregroundColor(tint)
                                Text("\(author) · \(time)").font(settings.font(9)).foregroundColor(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        VStack(spacing: 0) {
                            Text("\(replies)").font(.system(size: 11, weight: .bold).monospacedDigit())
                                .foregroundColor(hot ? theme.accent : .primary)
                            Text(views).font(.system(size: 7.5).monospacedDigit()).foregroundColor(.secondary)
                        }
                        .frame(width: 32)
                        .padding(.vertical, 3)
                        .background((hot ? theme.accent : Color.secondary).opacity(0.14),
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                )
            case .timeline:
                return AnyView(
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Circle().fill(tint).frame(width: 5, height: 5)
                            Text("\(cat) · \(time)").font(settings.font(9, weight: .medium)).foregroundColor(tint)
                            Spacer()
                            Text(author).font(settings.font(9)).foregroundColor(.secondary)
                        }
                        Text(title).font(settings.font(12, weight: .semibold)).foregroundColor(.primary).lineLimit(1)
                        Text("\(views) 浏览 · \(replies) 回复").font(settings.font(8.5).monospacedDigit()).foregroundColor(.secondary)
                    }
                )
            case .classic:
                return AnyView(
                    HStack(spacing: 8) {
                        Circle().fill(theme.accent.opacity(0.24)).frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(settings.font(11.5)).foregroundColor(.primary).lineLimit(1)
                            Text("\(author) · \(time) · \(cat)   \(views) / \(replies)")
                                .font(settings.font(9)).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                )
            }
        }()

        if isCard {
            inner
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(theme.surfaceBackground, in: shape)
                .overlay(shape.stroke(theme.borderColor, lineWidth: max(theme.cardBorderWidth, 0.5)))
                .shadow(color: theme.cardHasShadow ? Color.black.opacity(0.045) : .clear,
                        radius: theme.cardHasShadow ? 4 : 0, x: 0, y: theme.cardHasShadow ? 1 : 0)
        } else {
            VStack(spacing: 0) {
                inner
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(theme.surfaceBackground)
                if showDivider {
                    Divider().overlay(theme.dividerColor).padding(.leading, 10)
                }
            }
        }
    }
}
