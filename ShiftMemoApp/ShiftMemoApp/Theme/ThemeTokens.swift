import SwiftUI
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// 桌面背景风格（默认：柔和流体毛玻璃；可切回静谧手账纸）
enum DeskBackdropStyle: String, CaseIterable, Identifiable {
    case liquidFrosted = "流体毛玻璃"
    case calmPaper = "静谧手账纸"

    var id: String { rawValue }
}

/// 6 套主题强调色方案（表面锚定 unslop 暖调手账纸/深炭黑桌垫中性色阶，仅以克制强调色区分主题个性）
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
        case .sky: return "通透钴海蓝"
        case .mint: return "沉静春芽绿"
        case .sunburst: return "温暖琥珀金"
        case .berry: return "克制莓果红"
        case .ink: return "静谧石板蓝"
        }
    }

    /// 主题选择器圆点展示色
    var swatchColor: Color {
        switch self {
        case .coral: return Color(red: 0.808, green: 0.251, blue: 0.165)     // #CE402A
        case .sky: return Color(red: 0.086, green: 0.424, blue: 0.808)       // #166CCE
        case .mint: return Color(red: 0.055, green: 0.510, blue: 0.369)      // #0E825E
        case .sunburst: return Color(red: 0.859, green: 0.576, blue: 0.055)  // #DB930E
        case .berry: return Color(red: 0.761, green: 0.165, blue: 0.412)     // #C22A69
        case .ink: return Color(red: 0.173, green: 0.310, blue: 0.451)       // #2C4F73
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

    // unslop Warm Analog Desk 中性色阶（浅色：#F7F4EE / #FDFBF7 / #EFE9DF）
    private static let warmLightBg: RGBA = (0.969, 0.957, 0.933, 1.0)            // #F7F4EE
    private static let warmLightCard: RGBA = (0.992, 0.984, 0.969, 1.0)          // #FDFBF7
    private static let warmLightRaised: RGBA = (0.937, 0.914, 0.875, 1.0)        // #EFE9DF
    private static let warmLightTextPrimary: RGBA = (0.122, 0.106, 0.086, 1.0)   // #1F1B16
    private static let warmLightTextSecondary: RGBA = (0.369, 0.333, 0.290, 1.0) // #5E554A
    private static let warmLightTextMuted: RGBA = (0.482, 0.447, 0.400, 1.0)     // #7B7266

    // unslop Warm Analog Desk 深色中性色阶（深色：#161513 / #1C1A18 / #262421）
    private static let warmDarkBg: RGBA = (0.086, 0.082, 0.075, 1.0)             // #161513
    private static let warmDarkCard: RGBA = (0.110, 0.102, 0.094, 1.0)           // #1C1A18
    private static let warmDarkRaised: RGBA = (0.149, 0.141, 0.129, 1.0)         // #262421
    private static let warmDarkTextPrimary: RGBA = (0.937, 0.914, 0.871, 1.0)    // #EFE9DE
    private static let warmDarkTextSecondary: RGBA = (0.667, 0.639, 0.596, 1.0)  // #AAA398
    private static let warmDarkTextMuted: RGBA = (0.541, 0.518, 0.478, 1.0)      // #8A847A

    var lightTokens: ModeTokens {
        switch self {
        case .coral:
            return ModeTokens(
                bg: Self.warmLightBg,
                card: Self.warmLightCard,
                raised: Self.warmLightRaised,
                textPrimary: Self.warmLightTextPrimary,
                textSecondary: Self.warmLightTextSecondary,
                textMuted: Self.warmLightTextMuted,
                accent: (0.761, 0.220, 0.141, 1.0),      // #C23824 (>=5.2:1 on #FDFBF7)
                accentFill: (0.792, 0.243, 0.157, 1.0),  // #CA3E28
                onAccent: (1.000, 0.992, 0.980, 1.0),
                heroSurface: (0.776, 0.235, 0.153, 1.0),
                onHero: (1.000, 0.992, 0.980, 1.0)
            )
        case .sky:
            return ModeTokens(
                bg: Self.warmLightBg,
                card: Self.warmLightCard,
                raised: Self.warmLightRaised,
                textPrimary: Self.warmLightTextPrimary,
                textSecondary: Self.warmLightTextSecondary,
                textMuted: Self.warmLightTextMuted,
                accent: (0.063, 0.369, 0.722, 1.0),      // #105EB8
                accentFill: (0.075, 0.396, 0.761, 1.0),  // #1365C2
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.075, 0.396, 0.761, 1.0),
                onHero: (1.000, 1.000, 1.000, 1.0)
            )
        case .mint:
            return ModeTokens(
                bg: Self.warmLightBg,
                card: Self.warmLightCard,
                raised: Self.warmLightRaised,
                textPrimary: Self.warmLightTextPrimary,
                textSecondary: Self.warmLightTextSecondary,
                textMuted: Self.warmLightTextMuted,
                accent: (0.039, 0.451, 0.322, 1.0),      // #0A7352
                accentFill: (0.047, 0.482, 0.345, 1.0),  // #0C7B58
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.047, 0.482, 0.345, 1.0),
                onHero: (1.000, 1.000, 1.000, 1.0)
            )
        case .sunburst:
            return ModeTokens(
                bg: Self.warmLightBg,
                card: Self.warmLightCard,
                raised: Self.warmLightRaised,
                textPrimary: Self.warmLightTextPrimary,
                textSecondary: Self.warmLightTextSecondary,
                textMuted: Self.warmLightTextMuted,
                accent: (0.643, 0.361, 0.020, 1.0),      // #A45C05
                accentFill: (0.910, 0.647, 0.078, 1.0),  // #E8A514
                onAccent: (0.122, 0.082, 0.000, 1.0),    // #1F1500
                heroSurface: (0.910, 0.647, 0.078, 1.0),
                onHero: (0.122, 0.082, 0.000, 1.0)
            )
        case .berry:
            return ModeTokens(
                bg: Self.warmLightBg,
                card: Self.warmLightCard,
                raised: Self.warmLightRaised,
                textPrimary: Self.warmLightTextPrimary,
                textSecondary: Self.warmLightTextSecondary,
                textMuted: Self.warmLightTextMuted,
                accent: (0.710, 0.133, 0.369, 1.0),      // #B5225E
                accentFill: (0.737, 0.153, 0.388, 1.0),  // #BC2763
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.737, 0.153, 0.388, 1.0),
                onHero: (1.000, 1.000, 1.000, 1.0)
            )
        case .ink:
            // Ink / Graphite 中性色阶（保持沉静石板气质）
            return ModeTokens(
                bg: (0.961, 0.969, 0.980, 1.0),          // #F5F7FA
                card: (1.000, 1.000, 1.000, 1.0),        // #FFFFFF
                raised: (0.925, 0.937, 0.957, 1.0),      // #ECEFF4
                textPrimary: (0.067, 0.094, 0.153, 1.0), // #111827
                textSecondary: (0.294, 0.333, 0.396, 1.0), // #4B5565
                textMuted: (0.420, 0.455, 0.529, 1.0),   // #6B7487
                accent: (0.145, 0.310, 0.467, 1.0),      // #254F77
                accentFill: (0.118, 0.259, 0.396, 1.0),  // #1E4265
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.094, 0.125, 0.188, 1.0), // #182030
                onHero: (1.000, 1.000, 1.000, 1.0)
            )
        }
    }

    var darkTokens: ModeTokens {
        switch self {
        case .coral:
            return ModeTokens(
                bg: Self.warmDarkBg,
                card: Self.warmDarkCard,
                raised: Self.warmDarkRaised,
                textPrimary: Self.warmDarkTextPrimary,
                textSecondary: Self.warmDarkTextSecondary,
                textMuted: Self.warmDarkTextMuted,
                accent: (0.941, 0.482, 0.392, 1.0),      // #F07B64
                accentFill: (0.792, 0.243, 0.157, 1.0),  // #CA3E28
                onAccent: (1.000, 0.992, 0.980, 1.0),
                heroSurface: (0.737, 0.220, 0.141, 1.0),
                onHero: (1.000, 0.992, 0.980, 1.0)
            )
        case .sky:
            return ModeTokens(
                bg: Self.warmDarkBg,
                card: Self.warmDarkCard,
                raised: Self.warmDarkRaised,
                textPrimary: Self.warmDarkTextPrimary,
                textSecondary: Self.warmDarkTextSecondary,
                textMuted: Self.warmDarkTextMuted,
                accent: (0.408, 0.678, 0.961, 1.0),      // #68ADF5
                accentFill: (0.098, 0.427, 0.808, 1.0),  // #196DCE
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.090, 0.380, 0.725, 1.0),
                onHero: (1.000, 1.000, 1.000, 1.0)
            )
        case .mint:
            return ModeTokens(
                bg: Self.warmDarkBg,
                card: Self.warmDarkCard,
                raised: Self.warmDarkRaised,
                textPrimary: Self.warmDarkTextPrimary,
                textSecondary: Self.warmDarkTextSecondary,
                textMuted: Self.warmDarkTextMuted,
                accent: (0.298, 0.765, 0.541, 1.0),      // #4CC38A
                accentFill: (0.047, 0.482, 0.345, 1.0),  // #0C7B58
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.043, 0.424, 0.306, 1.0),
                onHero: (1.000, 1.000, 1.000, 1.0)
            )
        case .sunburst:
            return ModeTokens(
                bg: Self.warmDarkBg,
                card: Self.warmDarkCard,
                raised: Self.warmDarkRaised,
                textPrimary: Self.warmDarkTextPrimary,
                textSecondary: Self.warmDarkTextSecondary,
                textMuted: Self.warmDarkTextMuted,
                accent: (0.961, 0.753, 0.259, 1.0),      // #F5C042
                accentFill: (0.910, 0.647, 0.078, 1.0),  // #E8A514
                onAccent: (0.122, 0.082, 0.000, 1.0),
                heroSurface: (0.863, 0.608, 0.067, 1.0),
                onHero: (0.122, 0.082, 0.000, 1.0)
            )
        case .berry:
            return ModeTokens(
                bg: Self.warmDarkBg,
                card: Self.warmDarkCard,
                raised: Self.warmDarkRaised,
                textPrimary: Self.warmDarkTextPrimary,
                textSecondary: Self.warmDarkTextSecondary,
                textMuted: Self.warmDarkTextMuted,
                accent: (0.933, 0.471, 0.659, 1.0),      // #EE78A8
                accentFill: (0.737, 0.153, 0.388, 1.0),  // #BC2763
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.686, 0.141, 0.361, 1.0),
                onHero: (1.000, 1.000, 1.000, 1.0)
            )
        case .ink:
            return ModeTokens(
                bg: (0.055, 0.067, 0.090, 1.0),          // #0E1117
                card: (0.086, 0.102, 0.133, 1.0),        // #161A22
                raised: (0.125, 0.145, 0.188, 1.0),      // #202530
                textPrimary: (0.933, 0.941, 0.961, 1.0), // #EEF0F5
                textSecondary: (0.639, 0.663, 0.722, 1.0), // #A3A9B8
                textMuted: (0.478, 0.510, 0.588, 1.0),   // #7A8296
                accent: (0.443, 0.647, 0.835, 1.0),      // #71A5D5
                accentFill: (0.157, 0.325, 0.494, 1.0),  // #28537E
                onAccent: (1.000, 1.000, 1.000, 1.0),
                heroSurface: (0.118, 0.157, 0.227, 1.0),
                onHero: (1.000, 1.000, 1.000, 1.0)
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

/// 全局可观测主题管理器（UserDefaults 持久化）
@Observable
final class ThemeManager {
    static let shared = ThemeManager()

    private static let paletteKey = "selectedThemePalette"
    private static let appearanceKey = "selectedThemeAppearance"
    private static let backdropKey = "selectedDeskBackdropStyle"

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

    var backdropStyle: DeskBackdropStyle {
        didSet {
            UserDefaults.standard.set(backdropStyle.rawValue, forKey: Self.backdropKey)
        }
    }

    private init() {
        let savedPalette = UserDefaults.standard.string(forKey: Self.paletteKey) ?? ""
        self.palette = ThemePalette(rawValue: savedPalette) ?? .coral

        let savedAppearance = UserDefaults.standard.string(forKey: Self.appearanceKey) ?? ""
        self.appearance = ThemeAppearance(rawValue: savedAppearance) ?? .light

        let savedBackdrop = UserDefaults.standard.string(forKey: Self.backdropKey) ?? ""
        self.backdropStyle = DeskBackdropStyle(rawValue: savedBackdrop) ?? .liquidFrosted
    }
}

/// 全局动态设计令牌（遵循 unslop 4px 网格、同心圆角与拟物桌面材质体系）
enum AppTheme {
    // MARK: - 1. 4px 网格间距 & 同心圆角

    static let tagRadius: CGFloat = 6
    static let controlRadius: CGFloat = 10
    static let innerCardRadius: CGFloat = 12
    static let cardRadius: CGFloat = 16

    // MARK: - 2. 动态表面色阶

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

    static var heroSurface: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.heroSurface, dark: p.darkTokens.heroSurface)
    }

    static var onHero: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.onHero, dark: p.darkTokens.onHero)
    }

    static var hairline: Color {
        let p = ThemeManager.shared.palette
        let l = p.lightTokens.textPrimary
        let d = p.darkTokens.textPrimary
        return adaptive(light: (l.0, l.1, l.2, 0.08), dark: (d.0, d.1, d.2, 0.09))
    }

    // MARK: - 3. 实物桌面材质令牌（昼：手账纸 / 浅棕缝线皮 / 拉丝银铝；夜：深炭桌垫 / 暗咖皮 / 太空灰钛）

    static var paper: Color {
        adaptive(
            light: (0.992, 0.984, 0.969, 1.0), // #FDFBF7
            dark: (0.110, 0.102, 0.094, 1.0)   // #1C1A18
        )
    }

    static var paperBack: Color {
        adaptive(
            light: (0.949, 0.929, 0.894, 1.0), // #F2EDE4
            dark: (0.137, 0.125, 0.114, 1.0)   // #23201D
        )
    }

    static var leatherTop: Color {
        adaptive(
            light: (0.780, 0.604, 0.447, 1.0), // #C79A72
            dark: (0.176, 0.141, 0.118, 1.0)   // #2D241E
        )
    }

    static var leatherBottom: Color {
        adaptive(
            light: (0.604, 0.420, 0.275, 1.0), // #9A6B46
            dark: (0.106, 0.082, 0.071, 1.0)   // #1B1512
        )
    }

    static var leatherStitch: Color {
        adaptive(
            light: (0.969, 0.910, 0.831, 0.55), // #F7E8D4 @ 55%
            dark: (0.773, 0.635, 0.510, 0.35)   // #C5A282 @ 35%
        )
    }

    static var metalLight: Color {
        adaptive(
            light: (0.925, 0.906, 0.875, 1.0), // #ECE7DF
            dark: (0.192, 0.180, 0.165, 1.0)   // #312E2A
        )
    }

    static var metalDark: Color {
        adaptive(
            light: (0.843, 0.816, 0.773, 1.0), // #D7D0C5
            dark: (0.118, 0.114, 0.106, 1.0)   // #1E1D1B
        )
    }

    static var woodRail: Color {
        adaptive(
            light: (0.608, 0.420, 0.263, 1.0), // #9B6B43
            dark: (0.431, 0.294, 0.180, 1.0)   // #6E4B2E
        )
    }

    static var waxRed: Color {
        adaptive(
            light: (0.725, 0.173, 0.173, 1.0), // #B92C2C
            dark: (0.851, 0.275, 0.275, 1.0)   // #D94646
        )
    }

    // MARK: - 4. 三级文本角色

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

    // MARK: - 5. 当前主题强调色 & 语义色（unslop 柔和校准）

    static var accent: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.accent, dark: p.darkTokens.accent)
    }

    static var accentFill: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.accentFill, dark: p.darkTokens.accentFill)
    }

    static var onAccent: Color {
        let p = ThemeManager.shared.palette
        return adaptive(light: p.lightTokens.onAccent, dark: p.darkTokens.onAccent)
    }

    static var positive: Color {
        adaptive(
            light: (0.086, 0.639, 0.290, 1.0), // #16A34A
            dark: (0.298, 0.765, 0.541, 1.0)   // #4CC38A
        )
    }

    static var warning: Color {
        adaptive(
            light: (0.761, 0.380, 0.047, 1.0), // #C2610C
            dark: (0.961, 0.620, 0.043, 1.0)   // #F59E0B
        )
    }

    static var danger: Color {
        adaptive(
            light: (0.863, 0.149, 0.149, 1.0), // #DC2626
            dark: (0.898, 0.282, 0.302, 1.0)   // #E5484D
        )
    }

    static var onSemanticFill: Color {
        adaptive(
            light: (1.000, 1.000, 1.000, 1.0),
            dark: (0.086, 0.082, 0.075, 1.0)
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

// MARK: - 主题选择器组件

struct ThemePaletteSelectorContent: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                Text("桌面背景氛围")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textMuted)

                Picker("桌面背景氛围", selection: $manager.backdropStyle) {
                    ForEach(DeskBackdropStyle.allCases) { style in
                        Text(style.rawValue).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("主题强调色")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(AppTheme.textMuted)

                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(ThemePalette.allCases) { item in
                        let isSelected = manager.palette == item
                        Button {
                            withAnimation(AppMotion.responsive(AppMotion.selection, reduceMotion: reduceMotion)) {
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
                                            .transition(reduceMotion ? .opacity : .scale(scale: 0.7).combined(with: .opacity))
                                    }
                                }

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
                        .buttonStyle(.tactileCard)
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: manager.palette)
        .sensoryFeedback(.selection, trigger: manager.appearance)
        .sensoryFeedback(.selection, trigger: manager.backdropStyle)
    }
}

struct ThemeSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ThemePaletteSelectorContent()

                    Text("桌面表面遵循昼夜中性材质：白天为暖白手账纸与浅棕缝线皮，夜晚为深炭桌垫与暗咖皮；主题色仅点缀挂绳金属扣、游标卡尺与强调状态。")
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

// MARK: - Apple HIG Liquid Glass 控制层封装

struct LiquidGlassBarContainer<Content: View>: View {
    var spacing: CGFloat = 8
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

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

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
    private func fallbackGlass(content: Content, shape: RoundedRectangle) -> some View {
        let specularTop = Color.white.opacity(colorScheme == .dark ? 0.16 : 0.72)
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
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.05), radius: 6, x: 0, y: 2)
    }
}

private struct SolidCardSurfaceModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let highlightedBorder: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(AppTheme.card))
            .overlay(shape.strokeBorder(highlightedBorder ?? AppTheme.hairline, lineWidth: 1))
            .shadow(
                color: colorScheme == .dark ? .clear : Color.black.opacity(0.04),
                radius: 6,
                x: 0,
                y: 2
            )
    }
}

extension View {
    func liquidGlassControl(
        cornerRadius: CGFloat = AppTheme.controlRadius,
        tintColor: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        modifier(LiquidGlassControlModifier(cornerRadius: cornerRadius, tintColor: tintColor, interactive: interactive))
    }

    func solidCardSurface(
        cornerRadius: CGFloat = AppTheme.cardRadius,
        highlightedBorder: Color? = nil
    ) -> some View {
        modifier(SolidCardSurfaceModifier(cornerRadius: cornerRadius, highlightedBorder: highlightedBorder))
    }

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
}
