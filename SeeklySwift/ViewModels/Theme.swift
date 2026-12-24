import SwiftUI
import UIKit

/// 预设主题 ID：每套主题同时改变配色板、列表容器形态、
/// 顶/底/悬浮栏材质与推荐字体，做到「切换主题即换一套 UI」。
enum ThemeID: String, CaseIterable, Identifiable {
    case clarity   = "clarity"    // 素净通栏（白底橙色 + 顶栏下划线分类 + 左圆头像通栏细线）
    case cleanCard = "clean_card" // 柔卡清朗（浅灰底蓝点 + 圆角白卡 + 左圆头像轻盈卡片）
    case liquid    = "liquid"     // 液态默认（通栏 + 液态玻璃）
    case zhihu     = "zhihu"      // 知乎清朗（#F6F6F6 底 + 纯白宽卡片 + 无边框无阴影）
    case card      = "card"       // 卡片轻读（圆角卡片 + 柔和层次）
    case paper     = "paper"      // 护眼纸感（暖米纸 + 衬线 + 细框）
    case minimal   = "minimal"    // 极简纯平（高对比黑白灰 + 去模糊）
    case terminal  = "terminal"   // 极客终端（深色描边 + 等宽极客）

    var id: String { rawValue }

    /// 是否使用带「新帖子 | NodeSeek | +」导航头与下划线/悬浮切换分类条的清朗顶栏
    var usesClarityChrome: Bool {
        self == .clarity || self == .cleanCard
    }

    var name: String {
        switch self {
        case .clarity:   return "素净通栏"
        case .cleanCard: return "柔卡清朗"
        case .liquid:    return "液态默认"
        case .zhihu:     return "知乎清朗"
        case .card:      return "卡片轻读"
        case .paper:     return "护眼纸感"
        case .minimal:   return "极简纯平"
        case .terminal:  return "极客终端"
        }
    }

    var subtitle: String {
        switch self {
        case .clarity:   return "纯白细线 · 下划顶栏"
        case .cleanCard: return "柔灰白卡 · 悬浮胶囊"
        case .liquid:    return "通栏分割 · 液态玻璃"
        case .zhihu:     return "清朗灰白 · 宽幅卡片"
        case .card:      return "圆角卡片 · 柔和层次"
        case .paper:     return "暖纸色调 · 衬线阅读"
        case .minimal:   return "去雾纯平 · 高效利落"
        case .terminal:  return "深色描边 · 等宽极客"
        }
    }

    var icon: String {
        switch self {
        case .clarity:   return "sun.max.fill"
        case .cleanCard: return "rectangle.roundedtop.fill"
        case .liquid:    return "drop.fill"
        case .zhihu:     return "text.bubble.fill"
        case .card:      return "rectangle.grid.1x2.fill"
        case .paper:     return "book.closed.fill"
        case .minimal:   return "square.on.square"
        case .terminal:  return "chevron.left.forwardslash.chevron.right"
        }
    }

    /// 切换主题时推荐的日夜模式（用户仍可手动改回任意模式，每套主题均有成对浅/深色板）
    var recommendedAppearance: String {
        switch self {
        case .terminal: return "dark"
        default:        return "system"
        }
    }

    /// 对应 `AppSettings.accents` 下标：0橙 1蓝 2绿 3红 4紫 5粉 6青 7靛
    var defaultAccentIndex: Int {
        switch self {
        case .clarity:   return 0
        case .cleanCard: return 1
        case .liquid:    return 0
        case .zhihu:     return 1
        case .card:      return 1
        case .paper:     return 0
        case .minimal:   return 7
        case .terminal:  return 6
        }
    }

    var defaultFontName: String {
        switch self {
        case .paper:    return "serif"
        case .terminal: return "mono"
        default:        return "system"
        }
    }

    var defaultChromeStyle: ChromeGlassStyle {
        switch self {
        case .clarity:   return .liquidRegular
        case .cleanCard: return .liquidRegular
        case .liquid:    return .liquidRegular
        case .zhihu:     return .liquidRegular
        case .card:      return .liquidFrosted
        case .paper:     return .solidTint
        case .minimal:   return .solidTint
        case .terminal:  return .liquidDarkSmoke
        }
    }

    var defaultChromeTintAlpha: Double {
        switch self {
        case .clarity:   return 0.14
        case .cleanCard: return 0.16
        case .liquid:    return 0.58
        case .zhihu:     return 0.15
        case .card:      return 0.72
        case .paper:     return 0.90
        case .minimal:   return 0.92
        case .terminal:  return 0.80
        }
    }

    var defaultChromeBorderAlpha: Double {
        switch self {
        case .clarity:   return 0.08
        case .cleanCard: return 0.08
        case .liquid:    return 0.10
        case .zhihu:     return 0.08
        case .card:      return 0.10
        case .paper:     return 0.14
        case .minimal:   return 0.14
        case .terminal:  return 0.20
        }
    }

    var listLayout: ThemeListLayout {
        switch self {
        case .clarity, .liquid, .minimal: return .flush
        case .cleanCard, .zhihu, .card:   return .card
        case .paper, .terminal:           return .bordered
        }
    }

    var previewColors: [Color] {
        switch self {
        case .clarity:
            return [.white, .orange, Color(red: 0.92, green: 0.92, blue: 0.93)]
        case .cleanCard:
            return [Color(red: 0.953, green: 0.957, blue: 0.969), Color(red: 0.0, green: 0.478, blue: 1.0), .white]
        case .liquid:
            return [Color(red: 0.98, green: 0.98, blue: 0.99), .orange, Color(red: 0.88, green: 0.90, blue: 0.93)]
        case .zhihu:
            return [Color(red: 0.965, green: 0.965, blue: 0.965), Color(red: 0.0, green: 0.518, blue: 1.0), .white]
        case .card:
            return [Color(red: 0.95, green: 0.96, blue: 0.98), .blue, .white]
        case .paper:
            return [Color(red: 0.965, green: 0.945, blue: 0.906), .orange, Color(red: 0.89, green: 0.84, blue: 0.75)]
        case .minimal:
            return [.white, .indigo, Color(red: 0.10, green: 0.10, blue: 0.12)]
        case .terminal:
            return [Color(red: 0.05, green: 0.08, blue: 0.11), .teal, Color(red: 0.11, green: 0.17, blue: 0.22)]
        }
    }
}

/// 列表与详情模块的容器排版风格
enum ThemeListLayout: String {
    case flush    // 通栏 + 细分割线
    case card     // 独立圆角卡片 + 柔和间距/阴影
    case bordered // 描边轻量卡片（纸感 / 极客终端）
}

/// 帖子列表排版模板：与色彩主题完全正交，任意主题 × 任意模板自由组合。
/// 所有模板均完整保留：标题、头像与作者、发布时间、板块、阅读量、评论数。
enum FeedTemplate: String, CaseIterable, Identifiable {
    case clarity      = "clarity"       // 清朗头像（左 36pt 圆头像 + 标题 + 单行纯灰元信息/数据，自动适配通栏细线与圆角白卡）
    case zhihu        = "zhihu"         // 知乎宽卡（参考 zhihu-minus-minus：6pt 窄外距 + 纯白宽卡 + 无边框无阴影）
    case calm         = "calm"          // 舒雅留白（推荐：去噪克制、纯灰元信息、极高可读性）
    case splitMeta    = "split_meta"    // 右置数据（左标题+元信息 / 右纯数字对齐阅读与回复）
    case softCard     = "soft_card"     // 柔光卡片（低对比细框轻卡片 + 舒展留白）
    case editorial    = "editorial"     // 杂志精排（三层清晰层级 + 克制中性板块标签）
    case modernCard   = "modern_card"   // 精致卡片（独立圆角卡片 + 头部大头像）
    case compactBoard = "compact_board" // 论坛榜单（高密度扫读 + 右侧柔和回复方标）
    case timeline     = "timeline"      // 轻盈杂志（大字标题 + 顶部细点索引 + 小头像）
    case classic      = "classic"       // 经典原版（优化字重与呼吸感后的原版排版）

    var id: String { rawValue }

    var name: String {
        switch self {
        case .clarity:      return "清朗头像"
        case .zhihu:        return "知乎宽卡"
        case .calm:         return "舒雅留白"
        case .splitMeta:    return "右置数据"
        case .softCard:     return "柔光卡片"
        case .editorial:    return "杂志精排"
        case .modernCard:   return "精致卡片"
        case .compactBoard: return "论坛榜单"
        case .timeline:     return "轻盈杂志"
        case .classic:      return "经典原版"
        }
    }

    var subtitle: String {
        switch self {
        case .clarity:      return "左圆头像 · 两层轻扫"
        case .zhihu:        return "6pt 窄边 · 无框宽卡"
        case .calm:         return "克制留白 · 耐看舒适"
        case .splitMeta:    return "左文右数 · 齐整扫读"
        case .softCard:     return "轻框卡片 · 柔和层次"
        case .editorial:    return "三层层级 · 轻量胶囊"
        case .modernCard:   return "圆角独立 · 头像置顶"
        case .compactBoard: return "高密列表 · 回复方标"
        case .timeline:     return "大字标题 · 彩点索引"
        case .classic:      return "原版结构 · 细节优化"
        }
    }

    var icon: String {
        switch self {
        case .clarity:      return "person.crop.circle"
        case .zhihu:        return "text.bubble.fill"
        case .calm:         return "doc.plaintext"
        case .splitMeta:    return "rectangle.split.2x1"
        case .softCard:     return "rectangle.portrait.on.rectangle.portrait"
        case .editorial:    return "text.below.photo"
        case .modernCard:   return "rectangle.stack"
        case .compactBoard: return "list.number"
        case .timeline:     return "newspaper"
        case .classic:      return "list.bullet"
        }
    }

    /// 板块徽标低饱和度语义配色（兼顾浅/深模式与主题协调）
    static func categoryTint(for category: String, accent: Color, dark: Bool) -> Color {
        switch category {
        case "技术":
            return dark ? Color(red: 0.42, green: 0.68, blue: 0.98) : Color(red: 0.16, green: 0.45, blue: 0.82)
        case "情报":
            return dark ? Color(red: 0.98, green: 0.64, blue: 0.34) : Color(red: 0.82, green: 0.40, blue: 0.08)
        case "测评":
            return dark ? Color(red: 0.38, green: 0.82, blue: 0.72) : Color(red: 0.09, green: 0.56, blue: 0.47)
        case "交易":
            return dark ? Color(red: 0.95, green: 0.52, blue: 0.56) : Color(red: 0.76, green: 0.24, blue: 0.29)
        case "拼车":
            return dark ? Color(red: 0.72, green: 0.58, blue: 0.96) : Color(red: 0.44, green: 0.28, blue: 0.76)
        case "推广":
            return dark ? Color(red: 0.86, green: 0.68, blue: 0.32) : Color(red: 0.64, green: 0.46, blue: 0.08)
        case "生活", "日常":
            return dark ? Color(red: 0.55, green: 0.78, blue: 0.52) : Color(red: 0.24, green: 0.54, blue: 0.24)
        case "内版", "沙盒":
            return Color.secondary
        default:
            return accent
        }
    }
}

/// 单套色板（浅色或深色）
struct ThemePalette {
    let pageBg: Color
    let surface: Color
    let elevated: Color
    let separator: Color
    let divider: Color
    let border: Color
    let chromeTint: UIColor
}

/// 运行时解析后的完整主题令牌
struct AppTheme {
    let id: ThemeID
    let isDark: Bool
    let palette: ThemePalette
    let listLayout: ThemeListLayout
    let cardCornerRadius: CGFloat
    let cardSpacing: CGFloat
    let cardHorizontalPadding: CGFloat
    let cardBorderWidth: CGFloat
    let cardHasShadow: Bool
    let accent: Color
    let isFlatChrome: Bool

    // MARK: - 颜色快捷访问（供各 View 直接读取）
    var pageBackground: Color { palette.pageBg }
    var surfaceBackground: Color { palette.surface }
    var elevatedBackground: Color { palette.elevated }
    var separatorColor: Color { palette.separator }
    var dividerColor: Color { palette.divider }
    var borderColor: Color { palette.border }
    var linkColor: Color { accent }
    var quoteBarColor: Color { accent.opacity(isDark ? 0.80 : 0.65) }

    /// 根据主题 ID、日夜模式、用户自定义底色 Hex 及主色解析完整令牌
    static func resolve(
        id: ThemeID,
        dark: Bool,
        customBgHex: String,
        accent: Color,
        chromeStyle: ChromeGlassStyle
    ) -> AppTheme {
        var palette = basePalette(for: id, dark: dark)

        // 若用户显式自定义了页面底色 Hex，则自动从该底色派生
        // 协调的 surface / elevated / separator，彻底避免「彩底贴纯白/死黑方块」。
        if let customUI = UIColor(chromeHex: customBgHex) {
            let pageIsDark = customUI.relativeLuminance < 0.45
            let surfaceUI = customUI.derivedSurface(isDark: pageIsDark, delta: 0.045)
            let elevatedUI = customUI.derivedSurface(isDark: pageIsDark, delta: 0.075)
            let separatorUI = customUI.derivedSeparator(isDark: pageIsDark, delta: 0.055)
            palette = ThemePalette(
                pageBg: Color(uiColor: customUI),
                surface: Color(uiColor: surfaceUI),
                elevated: Color(uiColor: elevatedUI),
                separator: Color(uiColor: separatorUI),
                divider: pageIsDark ? Color.white.opacity(0.11) : Color.black.opacity(0.08),
                border: pageIsDark ? Color.white.opacity(0.13) : Color.black.opacity(0.10),
                chromeTint: palette.chromeTint
            )
        }

        let isZhihu = id == .zhihu
        let isCleanCard = id == .cleanCard
        let isCard = id.listLayout == .card
        let isBordered = id.listLayout == .bordered
        let flatChrome = (id == .minimal || id == .paper || chromeStyle == .solidTint)

        return AppTheme(
            id: id,
            isDark: dark,
            palette: palette,
            listLayout: id.listLayout,
            cardCornerRadius: isCleanCard ? 14 : (isZhihu ? 12 : (isCard ? 16 : (isBordered ? 12 : 0))),
            cardSpacing: isCleanCard ? 8 : (isZhihu ? 8 : (isCard ? 10 : (isBordered ? 8 : 0))),
            cardHorizontalPadding: isCleanCard ? 10 : (isZhihu ? 6 : ((isCard || isBordered) ? 12 : 0)),
            cardBorderWidth: (isZhihu || isCleanCard) ? 0 : (isBordered ? (id == .terminal ? 0.9 : 0.7) : (isCard ? 0.5 : 0)),
            cardHasShadow: !isZhihu && !isCleanCard && isCard && !dark,
            accent: accent,
            isFlatChrome: flatChrome
        )
    }

    static func basePalette(for id: ThemeID, dark: Bool) -> ThemePalette {
        switch id {
        case .clarity:
            if dark {
                return ThemePalette(
                    pageBg: Color(red: 0.067, green: 0.067, blue: 0.075),
                    surface: Color(red: 0.094, green: 0.094, blue: 0.106),
                    elevated: Color(red: 0.133, green: 0.133, blue: 0.149),
                    separator: Color(red: 0.067, green: 0.067, blue: 0.075),
                    divider: Color.white.opacity(0.09),
                    border: Color.white.opacity(0.11),
                    chromeTint: UIColor(red: 0.09, green: 0.09, blue: 0.10, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color.white,
                    surface: Color.white,
                    elevated: Color(red: 0.969, green: 0.973, blue: 0.980),
                    separator: Color(red: 0.961, green: 0.965, blue: 0.973),
                    divider: Color.black.opacity(0.075),
                    border: Color.black.opacity(0.07),
                    chromeTint: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
                )
            }

        case .cleanCard:
            if dark {
                return ThemePalette(
                    pageBg: Color(red: 0.055, green: 0.059, blue: 0.071),
                    surface: Color(red: 0.110, green: 0.114, blue: 0.133),
                    elevated: Color(red: 0.149, green: 0.157, blue: 0.180),
                    separator: Color(red: 0.055, green: 0.059, blue: 0.071),
                    divider: Color.white.opacity(0.08),
                    border: Color.white.opacity(0.09),
                    chromeTint: UIColor(red: 0.11, green: 0.115, blue: 0.13, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color(red: 0.953, green: 0.957, blue: 0.969),
                    surface: Color.white,
                    elevated: Color(red: 0.976, green: 0.980, blue: 0.988),
                    separator: Color(red: 0.953, green: 0.957, blue: 0.969),
                    divider: Color.black.opacity(0.06),
                    border: Color.black.opacity(0.05),
                    chromeTint: UIColor(red: 0.98, green: 0.985, blue: 0.992, alpha: 1)
                )
            }

        case .liquid:
            if dark {
                return ThemePalette(
                    pageBg: Color(.systemBackground),
                    surface: Color(.secondarySystemGroupedBackground),
                    elevated: Color(.tertiarySystemGroupedBackground),
                    separator: Color(.systemGroupedBackground),
                    divider: Color.white.opacity(0.10),
                    border: Color.white.opacity(0.12),
                    chromeTint: UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color(.systemBackground),
                    surface: Color(.systemBackground),
                    elevated: Color(.secondarySystemGroupedBackground),
                    separator: Color(.systemGroupedBackground),
                    divider: Color.black.opacity(0.08),
                    border: Color.black.opacity(0.08),
                    chromeTint: UIColor(red: 0.89, green: 0.89, blue: 0.91, alpha: 1)
                )
            }

        case .zhihu:
            // 忠实参考 huamurui/zhihu-minus-minus designTokens.json：
            // 浅色 #F6F6F6 底 + #FFFFFF 纯白宽卡；深色 #121212 底 + #1E1E22 卡片。
            if dark {
                return ThemePalette(
                    pageBg: Color(red: 0.071, green: 0.071, blue: 0.071),
                    surface: Color(red: 0.118, green: 0.118, blue: 0.133),
                    elevated: Color(red: 0.173, green: 0.173, blue: 0.188),
                    separator: Color(red: 0.071, green: 0.071, blue: 0.071),
                    divider: Color.white.opacity(0.10),
                    border: Color(red: 0.20, green: 0.20, blue: 0.20),
                    chromeTint: UIColor(red: 0.10, green: 0.10, blue: 0.11, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color(red: 0.965, green: 0.965, blue: 0.965),
                    surface: Color.white,
                    elevated: Color(red: 0.953, green: 0.953, blue: 0.953),
                    separator: Color(red: 0.965, green: 0.965, blue: 0.965),
                    divider: Color.black.opacity(0.05),
                    border: Color(red: 0.933, green: 0.933, blue: 0.933),
                    chromeTint: UIColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1)
                )
            }

        case .card:
            if dark {
                return ThemePalette(
                    pageBg: Color(red: 0.067, green: 0.075, blue: 0.094),
                    surface: Color(red: 0.114, green: 0.125, blue: 0.153),
                    elevated: Color(red: 0.145, green: 0.161, blue: 0.196),
                    separator: Color(red: 0.055, green: 0.063, blue: 0.078),
                    divider: Color.white.opacity(0.08),
                    border: Color.white.opacity(0.09),
                    chromeTint: UIColor(red: 0.12, green: 0.14, blue: 0.17, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color(red: 0.945, green: 0.953, blue: 0.969),
                    surface: Color.white,
                    elevated: Color(red: 0.976, green: 0.980, blue: 0.988),
                    separator: Color(red: 0.922, green: 0.933, blue: 0.953),
                    divider: Color.black.opacity(0.06),
                    border: Color.black.opacity(0.06),
                    chromeTint: UIColor(red: 0.96, green: 0.97, blue: 0.98, alpha: 1)
                )
            }

        case .paper:
            if dark {
                return ThemePalette(
                    pageBg: Color(red: 0.122, green: 0.110, blue: 0.094),
                    surface: Color(red: 0.161, green: 0.145, blue: 0.122),
                    elevated: Color(red: 0.196, green: 0.176, blue: 0.149),
                    separator: Color(red: 0.094, green: 0.086, blue: 0.071),
                    divider: Color(red: 0.92, green: 0.86, blue: 0.76).opacity(0.12),
                    border: Color(red: 0.92, green: 0.86, blue: 0.76).opacity(0.16),
                    chromeTint: UIColor(red: 0.15, green: 0.135, blue: 0.115, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color(red: 0.965, green: 0.945, blue: 0.906),
                    surface: Color(red: 0.988, green: 0.976, blue: 0.949),
                    elevated: Color(red: 0.945, green: 0.918, blue: 0.863),
                    separator: Color(red: 0.925, green: 0.894, blue: 0.835),
                    divider: Color(red: 0.36, green: 0.28, blue: 0.18).opacity(0.12),
                    border: Color(red: 0.36, green: 0.28, blue: 0.18).opacity(0.16),
                    chromeTint: UIColor(red: 0.945, green: 0.922, blue: 0.875, alpha: 1)
                )
            }

        case .minimal:
            if dark {
                return ThemePalette(
                    pageBg: Color.black,
                    surface: Color(red: 0.071, green: 0.071, blue: 0.078),
                    elevated: Color(red: 0.110, green: 0.110, blue: 0.122),
                    separator: Color(red: 0.098, green: 0.098, blue: 0.110),
                    divider: Color.white.opacity(0.14),
                    border: Color.white.opacity(0.18),
                    chromeTint: UIColor(red: 0.06, green: 0.06, blue: 0.07, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color.white,
                    surface: Color.white,
                    elevated: Color(red: 0.965, green: 0.965, blue: 0.973),
                    separator: Color(red: 0.945, green: 0.945, blue: 0.957),
                    divider: Color.black.opacity(0.10),
                    border: Color.black.opacity(0.14),
                    chromeTint: UIColor(red: 0.97, green: 0.97, blue: 0.98, alpha: 1)
                )
            }

        case .terminal:
            if dark {
                return ThemePalette(
                    pageBg: Color(red: 0.039, green: 0.055, blue: 0.078),
                    surface: Color(red: 0.071, green: 0.098, blue: 0.133),
                    elevated: Color(red: 0.098, green: 0.137, blue: 0.184),
                    separator: Color(red: 0.024, green: 0.035, blue: 0.051),
                    divider: Color(red: 0.36, green: 0.85, blue: 0.78).opacity(0.14),
                    border: Color(red: 0.36, green: 0.85, blue: 0.78).opacity(0.22),
                    chromeTint: UIColor(red: 0.06, green: 0.085, blue: 0.118, alpha: 1)
                )
            } else {
                return ThemePalette(
                    pageBg: Color(red: 0.925, green: 0.945, blue: 0.957),
                    surface: Color(red: 0.980, green: 0.988, blue: 0.992),
                    elevated: Color(red: 0.898, green: 0.925, blue: 0.941),
                    separator: Color(red: 0.882, green: 0.910, blue: 0.929),
                    divider: Color(red: 0.08, green: 0.32, blue: 0.36).opacity(0.14),
                    border: Color(red: 0.08, green: 0.32, blue: 0.36).opacity(0.20),
                    chromeTint: UIColor(red: 0.91, green: 0.935, blue: 0.95, alpha: 1)
                )
            }
        }
    }
}

// MARK: - 颜色派生辅助
extension UIColor {
    /// 相对亮度（0 黑 ~ 1 白），用于判断自定义底色是深色还是浅色
    var relativeLuminance: CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0.5 }
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// 根据页面底色派生协调的卡片/模块表面色
    func derivedSurface(isDark: Bool, delta: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return isDark ? .secondarySystemGroupedBackground : .systemBackground
        }
        let shift = isDark ? delta : min(delta * 0.75, 0.04)
        return UIColor(
            red: min(max(r + shift, 0), 1),
            green: min(max(g + shift, 0), 1),
            blue: min(max(b + shift, 0), 1),
            alpha: 1
        )
    }

    /// 根据页面底色派生协调的区块隔离带颜色
    func derivedSeparator(isDark: Bool, delta: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard getRed(&r, green: &g, blue: &b, alpha: &a) else {
            return .systemGroupedBackground
        }
        let shift = isDark ? -delta * 0.65 : -delta
        // 纯黑底色往下减没有变化，改为轻微提亮以便区分板块
        if isDark && (r + g + b) < 0.06 {
            return UIColor(white: 0.09, alpha: 1)
        }
        return UIColor(
            red: min(max(r + shift, 0), 1),
            green: min(max(g + shift, 0), 1),
            blue: min(max(b + shift, 0), 1),
            alpha: 1
        )
    }
}

// MARK: - 主题化通用容器修饰器

/// 主题化 List 页面的背景修饰器（隐藏系统默认灰底，透出主题/自定义页底）
struct ThemedListBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .appPageBackground()
    }
}

/// 主题化信息流列表行容器：通栏分割线 / 独立圆角卡片 / 描边轻量卡片
struct ThemedFeedRowModifier: ViewModifier {
    var showDivider: Bool = true
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var settings: AppSettings

    func body(content: Content) -> some View {
        let theme = settings.resolvedTheme(dark: scheme == .dark)
        switch theme.listLayout {
        case .flush:
            VStack(spacing: 0) {
                content
                if showDivider {
                    Divider()
                        .overlay(theme.dividerColor)
                        .padding(.leading, 16)
                }
            }
        case .card:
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
                .padding(.horizontal, theme.cardHorizontalPadding)
                .padding(.vertical, theme.cardSpacing / 2)
        case .bordered:
            let shape = RoundedRectangle(cornerRadius: theme.cardCornerRadius, style: .continuous)
            content
                .background(theme.surfaceBackground, in: shape)
                .overlay(
                    shape.stroke(theme.borderColor, lineWidth: theme.cardBorderWidth)
                        .allowsHitTesting(false)
                )
                .padding(.horizontal, theme.cardHorizontalPadding)
                .padding(.vertical, theme.cardSpacing / 2)
        }
    }
}

/// 主题化区块卡片（用于详情页模块、个人主页分区、设置分组）
struct ThemedSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat? = nil
    var useOuterPadding: Bool = false
    @Environment(\.colorScheme) private var scheme
    @EnvironmentObject private var settings: AppSettings

    func body(content: Content) -> some View {
        let theme = settings.resolvedTheme(dark: scheme == .dark)
        let r = cornerRadius ?? theme.cardCornerRadius
        if useOuterPadding && theme.listLayout != .flush {
            let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
            content
                .background(theme.surfaceBackground, in: shape)
                .overlay(
                    shape.stroke(theme.borderColor, lineWidth: theme.cardBorderWidth)
                        .allowsHitTesting(false)
                )
                .shadow(
                    color: theme.cardHasShadow ? Color.black.opacity(0.04) : .clear,
                    radius: theme.cardHasShadow ? 6 : 0,
                    x: 0,
                    y: theme.cardHasShadow ? 2 : 0
                )
                .padding(.horizontal, theme.cardHorizontalPadding)
        } else {
            content
                .background(theme.surfaceBackground)
                .overlay(alignment: .top) {
                    Rectangle().fill(theme.dividerColor).frame(height: 0.5)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.dividerColor).frame(height: 0.5)
                        .allowsHitTesting(false)
                }
        }
    }
}

extension View {
    /// 适用于 SwiftUI `List` / `Form` 页面：隐藏系统默认底色并应用当前主题背景。
    func themedListBackground() -> some View {
        modifier(ThemedListBackgroundModifier())
    }

    /// 适用于信息流 `PostRow`：随主题在「通栏分割线 / 圆角卡片 / 描边卡片」间自动切换。
    func themedFeedRow(showDivider: Bool = true) -> some View {
        modifier(ThemedFeedRowModifier(showDivider: showDivider))
    }

    /// 适用于模块/卡片背景：随主题自动切换表面色、描边与圆角。
    func themedSurface(cornerRadius: CGFloat? = nil, useOuterPadding: Bool = false) -> some View {
        modifier(ThemedSurfaceModifier(cornerRadius: cornerRadius, useOuterPadding: useOuterPadding))
    }
}
