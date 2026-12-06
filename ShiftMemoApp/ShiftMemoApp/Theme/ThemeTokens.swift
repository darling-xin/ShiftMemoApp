import SwiftUI
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// 多套明亮鲜艳主题配色方案（默认：元气珊瑚；兼顾 WCAG >= 4.5:1 对比度与 unslop 中性表面呼吸感）
enum ThemePalette: String, CaseIterable, Identifiable {
    case coral
    case sky
    case mint
    case sunburst
    case berry
    case ink

    var id: String { rawValue }

    var title: String {
        switch self {
        case .coral: return "元气珊瑚"
        case .sky: return "晴空蔚蓝"
        case .mint: return "薄荷翡翠"
        case .sunburst: return "柠檬暖阳"
        case .berry: return "莓果玫粉"
        case .ink: return "经典墨蓝"
        }
    }

    var subtitle: String {
        switch self {
        case .coral: return "暖阳西柚红"
        case .sky: return "通透电光蓝"
        case .mint: return "鲜亮春芽绿"
        case .sunburst: return "向日葵明黄"
        case .berry: return "鲜果树莓粉"
        case .ink: return "沉静石板灰"
        }
    }

    /// 主题选择器圆点展示色（高饱和代表色）
    var swatchColor: Color {
        switch self {
        case .coral: return Color(red: 1.000, green: 0.353, blue: 0.235)     // #FF5A3C
        case .sky: return Color(red: 0.043, green: 0.478, blue: 1.000)       // #0B7AFF
        case .mint: return Color(red: 0.000, green: 0.722, blue: 0.486)      // #00B87C
        case .sunburst: return Color(red: 1.000, green: 0.718, blue: 0.012)  // #FFB703
        case .berry: return Color(red: 0.957, green: 0.173, blue: 0.478)     // #F42C7A
        case .ink: return Color(red: 0.118, green: 0.306, blue: 0.475)       // #1E4E79
        }
    }

    typealias RGBA = (CGFloat, CGFloat, CGFloat, CGFloat)

    struct ModeTokens {
        let bg: RGBA
        let card: RGBA
        let raised: RGBA
        let textPrimary: RGBA
        let textSecondary: RGBA
        let textMuted: RGBA
        let accent: RGBA
        let accentFill: RGBA
        let onAccent: RGBA
        let heroSurface: RGBA
        let onHero: RGBA
    }

    var lightTokens: ModeTokens {
        switch self {
        case .coral:
            return ModeTokens(
                bg: (1.000, 0.969, 0.961, 1.0),          // #FFF7F5
                card: (1.000, 1.000, 1.000, 1.0),        // #FFFFFF
                raised: (1.000, 0.929, 0.910, 1.0),      // #FFEDE8
                textPrimary: (0.122, 0.078, 0.071, 1.0), // #1F1412
                textSecondary: (0.361, 0.278, 0.259, 1.0), // #5C4742
                textMuted: (0.490, 0.396, 0.373, 1.0),   // #7D655F
                accent: (0.831, 0.208, 0.110, 1.0),      // #D4351C
                accentFill: (0.831, 0.208, 0.110, 1.0),  // #D4351C
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.831, 0.208, 0.110, 1.0), // #D4351C
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .sky:
            return ModeTokens(
                bg: (0.953, 0.973, 1.000, 1.0),          // #F3F8FF
                card: (1.000, 1.000, 1.000, 1.0),        // #FFFFFF
                raised: (0.898, 0.941, 1.000, 1.0),      // #E5F0FF
                textPrimary: (0.059, 0.102, 0.165, 1.0), // #0F1A2A
                textSecondary: (0.275, 0.337, 0.431, 1.0), // #46566E
                textMuted: (0.392, 0.459, 0.561, 1.0),   // #64758F
                accent: (0.000, 0.384, 0.878, 1.0),      // #0062E0
                accentFill: (0.000, 0.384, 0.878, 1.0),  // #0062E0
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.000, 0.384, 0.878, 1.0), // #0062E0
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .mint:
            return ModeTokens(
                bg: (0.949, 0.988, 0.969, 1.0),          // #F2FCF7
                card: (1.000, 1.000, 1.000, 1.0),        // #FFFFFF
                raised: (0.882, 0.969, 0.925, 1.0),      // #E1F7EC
                textPrimary: (0.055, 0.129, 0.098, 1.0), // #0E2119
                textSecondary: (0.259, 0.369, 0.322, 1.0), // #425E52
                textMuted: (0.373, 0.490, 0.439, 1.0),   // #5F7D70
                accent: (0.000, 0.498, 0.329, 1.0),      // #007F54
                accentFill: (0.000, 0.498, 0.329, 1.0),  // #007F54
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.000, 0.498, 0.329, 1.0), // #007F54
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .sunburst:
            return ModeTokens(
                bg: (1.000, 0.992, 0.949, 1.0),          // #FFFDF2
                card: (1.000, 1.000, 1.000, 1.0),        // #FFFFFF
                raised: (0.996, 0.953, 0.780, 1.0),      // #FEF3C7
                textPrimary: (0.129, 0.098, 0.035, 1.0), // #211909
                textSecondary: (0.369, 0.314, 0.208, 1.0), // #5E5035
                textMuted: (0.490, 0.427, 0.306, 1.0),   // #7D6D4E
                accent: (0.698, 0.314, 0.000, 1.0),      // #B25000
                accentFill: (1.000, 0.718, 0.012, 1.0),  // #FFB703
                onAccent: (0.122, 0.082, 0.000, 1.0),    // #1F1500
                heroSurface: (1.000, 0.718, 0.012, 1.0), // #FFB703
                onHero: (0.122, 0.082, 0.000, 1.0)       // #1F1500
            )
        case .berry:
            return ModeTokens(
                bg: (1.000, 0.961, 0.976, 1.0),          // #FFF5F9
                card: (1.000, 1.000, 1.000, 1.0),        // #FFFFFF
                raised: (0.992, 0.902, 0.941, 1.0),      // #FDE6F0
                textPrimary: (0.141, 0.067, 0.102, 1.0), // #24111A
                textSecondary: (0.380, 0.267, 0.322, 1.0), // #614452
                textMuted: (0.510, 0.384, 0.443, 1.0),   // #826271
                accent: (0.812, 0.106, 0.388, 1.0),      // #CF1B63
                accentFill: (0.812, 0.106, 0.388, 1.0),  // #CF1B63
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.812, 0.106, 0.388, 1.0), // #CF1B63
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .ink:
            return ModeTokens(
                bg: (0.961, 0.969, 0.980, 1.0),          // #F5F7FA
                card: (1.000, 1.000, 1.000, 1.0),        // #FFFFFF
                raised: (0.925, 0.937, 0.957, 1.0),      // #ECEFF4
                textPrimary: (0.067, 0.094, 0.153, 1.0), // #111827
                textSecondary: (0.294, 0.333, 0.396, 1.0), // #4B5565
                textMuted: (0.420, 0.455, 0.529, 1.0),   // #6B7487
                accent: (0.118, 0.306, 0.475, 1.0),      // #1E4E79
                accentFill: (0.118, 0.306, 0.475, 1.0),  // #1E4E79
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.067, 0.094, 0.153, 1.0), // #111827
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        }
    }

    var darkTokens: ModeTokens {
        switch self {
        case .coral:
            return ModeTokens(
                bg: (0.078, 0.055, 0.051, 1.0),          // #140E0D
                card: (0.114, 0.082, 0.078, 1.0),        // #1D1514
                raised: (0.157, 0.114, 0.106, 1.0),      // #281D1B
                textPrimary: (0.976, 0.925, 0.918, 1.0), // #F9ECEA
                textSecondary: (0.761, 0.671, 0.655, 1.0), // #C2ABA7
                textMuted: (0.580, 0.490, 0.475, 1.0),   // #947D79
                accent: (1.000, 0.455, 0.349, 1.0),      // #FF7459
                accentFill: (0.831, 0.208, 0.110, 1.0),  // #D4351C
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.831, 0.208, 0.110, 1.0), // #D4351C
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .sky:
            return ModeTokens(
                bg: (0.039, 0.063, 0.094, 1.0),          // #0A1018
                card: (0.067, 0.098, 0.149, 1.0),        // #111926
                raised: (0.102, 0.145, 0.212, 1.0),      // #1A2536
                textPrimary: (0.925, 0.953, 0.988, 1.0), // #ECF3FC
                textSecondary: (0.639, 0.706, 0.800, 1.0), // #A3B4CC
                textMuted: (0.463, 0.537, 0.639, 1.0),   // #7689A3
                accent: (0.322, 0.659, 1.000, 1.0),      // #52A8FF
                accentFill: (0.039, 0.431, 0.941, 1.0),  // #0A6EF0
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.039, 0.431, 0.941, 1.0), // #0A6EF0
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .mint:
            return ModeTokens(
                bg: (0.039, 0.078, 0.063, 1.0),          // #0A1410
                card: (0.067, 0.125, 0.102, 1.0),        // #11201A
                raised: (0.098, 0.180, 0.145, 1.0),      // #192E25
                textPrimary: (0.910, 0.969, 0.941, 1.0), // #E8F7F0
                textSecondary: (0.620, 0.761, 0.698, 1.0), // #9EC2B2
                textMuted: (0.447, 0.588, 0.525, 1.0),   // #729686
                accent: (0.220, 0.878, 0.639, 1.0),      // #38E0A3
                accentFill: (0.000, 0.498, 0.329, 1.0),  // #007F54
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.000, 0.498, 0.329, 1.0), // #007F54
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .sunburst:
            return ModeTokens(
                bg: (0.078, 0.067, 0.035, 1.0),          // #141109
                card: (0.118, 0.098, 0.055, 1.0),        // #1E190E
                raised: (0.169, 0.141, 0.082, 1.0),      // #2B2415
                textPrimary: (0.980, 0.953, 0.882, 1.0), // #FAF3E1
                textSecondary: (0.769, 0.714, 0.592, 1.0), // #C4B697
                textMuted: (0.588, 0.533, 0.412, 1.0),   // #968869
                accent: (1.000, 0.784, 0.200, 1.0),      // #FFC833
                accentFill: (1.000, 0.718, 0.012, 1.0),  // #FFB703
                onAccent: (0.122, 0.082, 0.000, 1.0),    // #1F1500
                heroSurface: (1.000, 0.718, 0.012, 1.0), // #FFB703
                onHero: (0.122, 0.082, 0.000, 1.0)       // #1F1500
            )
        case .berry:
            return ModeTokens(
                bg: (0.086, 0.047, 0.067, 1.0),          // #160C11
                card: (0.129, 0.075, 0.102, 1.0),        // #21131A
                raised: (0.180, 0.106, 0.145, 1.0),      // #2E1B25
                textPrimary: (0.980, 0.925, 0.949, 1.0), // #FAECF2
                textSecondary: (0.780, 0.655, 0.710, 1.0), // #C7A7B5
                textMuted: (0.600, 0.471, 0.529, 1.0),   // #997887
                accent: (1.000, 0.435, 0.659, 1.0),      // #FF6FA8
                accentFill: (0.839, 0.141, 0.420, 1.0),  // #D6246B
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.839, 0.141, 0.420, 1.0), // #D6246B
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        case .ink:
            return ModeTokens(
                bg: (0.043, 0.051, 0.078, 1.0),          // #0B0D14
                card: (0.067, 0.078, 0.110, 1.0),        // #11141C
                raised: (0.102, 0.118, 0.157, 1.0),      // #1A1E28
                textPrimary: (0.933, 0.941, 0.961, 1.0), // #EEF0F5
                textSecondary: (0.639, 0.663, 0.722, 1.0), // #A3A9B8
                textMuted: (0.478, 0.510, 0.588, 1.0),   // #7A8296
                accent: (0.357, 0.608, 0.835, 1.0),      // #5B9BD5
                accentFill: (0.118, 0.306, 0.475, 1.0),  // #1E4E79
                onAccent: (1.000, 1.000, 1.000, 1.0),    // #FFFFFF
                heroSurface: (0.102, 0.133, 0.204, 1.0), // #1A2234
                onHero: (1.000, 1.000, 1.000, 1.0)       // #FFFFFF
            )
        }
    }
}

/// 浅色 / 深色 / 跟随系统外观模式
enum ThemeAppearance: String, CaseIterable, Identifiable {
    case light = "明亮浅色"
    case dark = "深色夜间"
    case system = "跟随系统"

    var id: String { rawValue }

    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .system: return nil
        }
    }
}

/// 全局可观测主题管理器（使用 UserDefaults 持久化，切换配色后立即同步全应用）
@Observable
final class ThemeManager {
    static let shared = ThemeManager()

    private static let paletteKey = "selectedThemePalette"
    private static let appearanceKey = "selectedThemeAppearance"

    var palette: ThemePalette {
        didSet {
            UserDefaults.standard.set(palette.rawValue, forKey: Self.paletteKey)
        }
    }

    var appearance: ThemeAppearance {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
        }
    }

    private init() {
        let savedPalette = UserDefaults.standard.string(forKey: Self.paletteKey) ?? ""
        self.palette = ThemePalette(rawValue: savedPalette) ?? .coral

        let savedAppearance = UserDefaults.standard.string(forKey: Self.appearanceKey) ?? ""
        self.appearance = ThemeAppearance(rawValue: savedAppearance) ?? .light
    }
}

/// 全局动态设计令牌（所有颜色均实时响应 ThemeManager.shared.palette，保持 unslop 4px 网格与同心圆角）
enum AppTheme {
    // MARK: - 1. 4px 网格间距 & 同心圆角

    static let tagRadius: CGFloat = 6
    static let controlRadius: CGFloat = 10
    static let innerCardRadius: CGFloat = 12
    static let cardRadius: CGFloat = 16

    // MARK: - 2. 动态表面色阶（内容层保持实心整洁，绝不使用玻璃材质）

    static var bg: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.bg, dark: p.darkTokens.bg)
    }

    static var card: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.card, dark: p.darkTokens.card)
    }

    static var raised: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.raised, dark: p.darkTokens.raised)
    }

    /// 排班页顶部「今日工牌」专属视觉重心卡（全屏唯一高对比主色焦点块）
    static var heroSurface: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.heroSurface, dark: p.darkTokens.heroSurface)
    }

    /// 「今日工牌」焦点块上的高对比前景色
    static var onHero: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.onHero, dark: p.darkTokens.onHero)
    }

    static var hairline: Color {
        let p = ThemeManager.shared.palette
        let l = p.lightTokens.textPrimary
        let d = p.darkTokens.textPrimary
        return adaptive(light: (l.0, l.1, l.2, 0.08), dark: (d.0, d.1, d.2, 0.08))
    }

    // MARK: - 3. 三级文本角色

    static var textPrimary: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.textPrimary, dark: p.darkTokens.textPrimary)
    }

    static var textSecondary: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.textSecondary, dark: p.darkTokens.textSecondary)
    }

    static var textMuted: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.textMuted, dark: p.darkTokens.textMuted)
    }

    // MARK: - 4. 当前主题强调色（文字/图标与填充按钮分离，保证浅/深色全达 WCAG AA 对比度）

    /// 用于文字、图标、链接与线条强调（在卡片底色上保持 >= 4.5:1）
    static var accent: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.accent, dark: p.darkTokens.accent)
    }

    /// 用于实心胶囊/按钮填充（如选中日期、选中筛选标签、主要按钮）
    static var accentFill: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.accentFill, dark: p.darkTokens.accentFill)
    }

    /// 用于落在 accentFill 填充块之上的文字/图标前景色
    static var onAccent: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.onAccent, dark: p.darkTokens.onAccent)
    }

    static var positive: Color {
        adaptive(
            light: (0.063, 0.620, 0.337, 1.0), // #109E56
            dark: (0.220, 0.878, 0.639, 1.0)   // #38E0A3
        )
    }

    static var warning: Color {
        adaptive(
            light: (0.761, 0.333, 0.039, 1.0), // #C2550A
            dark: (0.961, 0.620, 0.043, 1.0)   // #F59E0B
        )
    }

    static var danger: Color {
        adaptive(
            light: (0.863, 0.149, 0.149, 1.0), // #DC2626
            dark: (0.973, 0.443, 0.443, 1.0)   // #F87171
        )
    }

    /// 落在 warning / danger 实心角标背景上的文字前景色（浅色白字 / 深色深墨字）
    static var onSemanticFill: Color {
        adaptive(
            light: (1.000, 1.000, 1.000, 1.0), // #FFFFFF
            dark: (0.078, 0.067, 0.035, 1.0)   // #141109
        )
    }

    private static func adaptive(
        light: ThemePalette.RGBA,
        dark: ThemePalette.RGBA
    ) -> Color {
        #if canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: c.3)
        })
        #else
        return Color(red: light.0, green: light.1, blue: light.2, opacity: light.3)
        #endif
    }
}

// MARK: - 主题选择器组件（首页工具栏弹窗 & 「导入与我」设置页共用）

struct ThemePaletteSelectorContent: View {
    @Bindable private var manager = ThemeManager.shared

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("外观模式")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textMuted)

                Picker("外观模式", selection: $manager.appearance) {
                    ForEach(ThemeAppearance.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("明亮鲜艳主题配色")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textMuted)

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ThemePalette.allCases) { item in
                        let isSelected = manager.palette == item
                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                manager.palette = item
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Circle()
                                        .fill(item.swatchColor)
                                        .frame(width: 22, height: 22)
                                        .overlay(
                                            Circle()
                                                .strokeBorder(Color.white.opacity(0.65), lineWidth: 1.5)
                                        )

                                    Spacer()

                                    if isSelected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.subheadline)
                                            .foregroundStyle(AppTheme.accent)
                                    }
                                }

                                // 迷你预览条：展示该主题下工牌与底部色调
                                HStack(spacing: 4) {
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(Color(red: item.lightTokens.heroSurface.0, green: item.lightTokens.heroSurface.1, blue: item.lightTokens.heroSurface.2))
                                        .frame(height: 6)
                                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                                        .fill(Color(red: item.lightTokens.raised.0, green: item.lightTokens.raised.1, blue: item.lightTokens.raised.2))
                                        .frame(width: 18, height: 6)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(AppTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(item.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(AppTheme.textMuted)
                                        .lineLimit(1)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                                    .fill(AppTheme.card)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: AppTheme.innerCardRadius, style: .continuous)
                                    .strokeBorder(
                                        isSelected ? AppTheme.accent : AppTheme.hairline,
                                        lineWidth: isSelected ? 2 : 1
                                    )
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct ThemeSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ThemePaletteSelectorContent()

                    Text("切换后将实时更新底部玻璃导航、排班工牌、日历选中态与心愿预算图表；内容卡片保持轻量淡彩表面，久看依然清晰舒适。")
                        .font(.caption)
                        .foregroundStyle(AppTheme.textMuted)
                }
                .padding(16)
            }
            .background(AppTheme.bg)
            .navigationTitle("外观与主题配色")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Apple HIG Liquid Glass 控制层封装（仅用于悬浮导航与控件层，绝不包裹内容卡片）

/// 将相邻的玻璃控件纳入同一渲染容器，避免玻璃互相采样并支持流体融合过渡
struct LiquidGlassBarContainer<Content: View>: View {
    var spacing: CGFloat = 4
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

private struct LiquidGlassControlModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme

    let cornerRadius: CGFloat
    let tintColor: Color?
    let interactive: Bool
    let useCapsule: Bool

    func body(content: Content) -> some View {
        if useCapsule {
            styledGlass(content: content, shape: Capsule())
        } else {
            styledGlass(
                content: content,
                shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
        }
    }

    @ViewBuilder
    private func styledGlass<S: InsettableShape>(content: Content, shape: S) -> some View {
        if reduceTransparency {
            content
                .background(shape.fill(tintColor ?? AppTheme.raised))
                .overlay(shape.strokeBorder(AppTheme.hairline, lineWidth: 1))
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                let tinted: Glass = tintColor.map { Glass.regular.tint($0) } ?? .regular
                let configured: Glass = interactive ? tinted.interactive() : tinted
                content.glassEffect(configured, in: shape)
            } else {
                fallbackGlass(content: content, shape: shape)
            }
            #else
            fallbackGlass(content: content, shape: shape)
            #endif
        }
    }

    @ViewBuilder
    private func fallbackGlass<S: InsettableShape>(content: Content, shape: S) -> some View {
        let specularTop = Color.white.opacity(colorScheme == .dark ? 0.18 : 0.72)
        content
            .background {
                if let tintColor {
                    shape.fill(tintColor)
                } else {
                    shape.fill(.ultraThinMaterial)
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [specularTop, AppTheme.hairline],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.06), radius: 8, x: 0, y: 2)
    }
}

private struct SolidCardSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    let highlightedBorder: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(AppTheme.card))
            .overlay(shape.strokeBorder(highlightedBorder ?? AppTheme.hairline, lineWidth: 1))
    }
}

extension View {
    /// Apple HIG Liquid Glass 控件层修饰符（iOS 26+ 使用原生 .glassEffect，低版本回退为高光毛玻璃，开启降低透明度时切为实心表面）
    func liquidGlassControl(
        cornerRadius: CGFloat = AppTheme.controlRadius,
        tintColor: Color? = nil,
        interactive: Bool = true,
        useCapsule: Bool = false
    ) -> some View {
        modifier(LiquidGlassControlModifier(
            cornerRadius: cornerRadius,
            tintColor: tintColor,
            interactive: interactive,
            useCapsule: useCapsule
        ))
    }

    /// 内容层实心卡片表面（遵循 Apple HIG：内容列表与卡片不使用玻璃效果）
    func solidCardSurface(
        cornerRadius: CGFloat = AppTheme.cardRadius,
        highlightedBorder: Color? = nil
    ) -> some View {
        modifier(SolidCardSurfaceModifier(cornerRadius: cornerRadius, highlightedBorder: highlightedBorder))
    }

    /// 单一强调色玻璃按钮（每屏最多一处主要强调动作，自动匹配文字对比度）
    @ViewBuilder
    func liquidGlassProminentAction(
        tintColor: Color = AppTheme.accentFill,
        foregroundColor: Color = AppTheme.onAccent
    ) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
                .buttonStyle(.glassProminent)
                .tint(tintColor)
                .foregroundStyle(foregroundColor)
        } else {
            self
                .buttonStyle(.borderedProminent)
                .tint(tintColor)
                .foregroundStyle(foregroundColor)
        }
        #else
        self
            .buttonStyle(.borderedProminent)
            .tint(tintColor)
            .foregroundStyle(foregroundColor)
        #endif
    }

    /// 次要操作玻璃按钮（与主按钮保持一致的 iOS 26 Liquid Glass 胶囊几何与触控回弹）
    @ViewBuilder
    func liquidGlassSecondaryAction(
        foregroundColor: Color = AppTheme.textPrimary
    ) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self
                .buttonStyle(.glass)
                .foregroundStyle(foregroundColor)
        } else {
            self
                .buttonStyle(.bordered)
                .foregroundStyle(foregroundColor)
        }
        #else
        self
            .buttonStyle(.bordered)
            .foregroundStyle(foregroundColor)
        #endif
    }
}
