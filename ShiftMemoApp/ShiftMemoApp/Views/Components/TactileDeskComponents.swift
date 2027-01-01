import SwiftUI

// MARK: - 1. 柔和流体毛玻璃桌面背景（iOS 18+ MeshGradient，iOS 17 轻量渐变回退，无大半径 blur）

struct LiquidDeskBackgroundView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var themeManager: ThemeManager { ThemeManager.shared }

    var body: some View {
        ZStack {
            AppTheme.bg

            if themeManager.backdropStyle == .liquidFrosted && !reduceTransparency {
                if #available(iOS 18.0, *) {
                    meshLayer
                } else {
                    legacyGradientLayer
                }

                // 安静磨砂面纱，保证卡片与文字对比度始终舒适克制
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .opacity(colorScheme == .dark ? 0.22 : 0.34)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @available(iOS 18.0, *)
    private var meshLayer: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0.0 : context.date.timeIntervalSinceReferenceDate * 0.45
            let dx = Float(sin(t) * 0.09)
            let dy = Float(cos(t * 0.82) * 0.08)
            let dx2 = Float(cos(t * 0.63 + 1.2) * 0.08)

            let base = AppTheme.bg
            let tint = AppTheme.accent.opacity(colorScheme == .dark ? 0.12 : 0.08)
            let warmShift = (colorScheme == .dark ? Color(red: 0.20, green: 0.17, blue: 0.14) : Color(red: 0.94, green: 0.90, blue: 0.84))
                .opacity(colorScheme == .dark ? 0.35 : 0.65)
            let coolShift = (colorScheme == .dark ? Color(red: 0.14, green: 0.15, blue: 0.18) : Color(red: 0.91, green: 0.92, blue: 0.94))
                .opacity(colorScheme == .dark ? 0.30 : 0.50)

            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    SIMD2<Float>(0.0, 0.0), SIMD2<Float>(0.5, 0.0), SIMD2<Float>(1.0, 0.0),
                    SIMD2<Float>(0.0, 0.5), SIMD2<Float>(0.5 + dx, 0.46 + dy), SIMD2<Float>(1.0, 0.5),
                    SIMD2<Float>(0.0, 1.0), SIMD2<Float>(0.5 + dx2, 1.0), SIMD2<Float>(1.0, 1.0)
                ],
                colors: [
                    base, warmShift, base,
                    coolShift, tint, warmShift,
                    base, coolShift, base
                ],
                background: base
            )
            .opacity(colorScheme == .dark ? 0.82 : 0.90)
        }
    }

    private var legacyGradientLayer: some View {
        ZStack {
            LinearGradient(
                colors: [
                    AppTheme.bg,
                    AppTheme.paperBack.opacity(colorScheme == .dark ? 0.65 : 0.85),
                    AppTheme.bg
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [
                    AppTheme.accent.opacity(colorScheme == .dark ? 0.11 : 0.07),
                    .clear
                ],
                center: .topTrailing,
                startRadius: 20,
                endRadius: 340
            )
            RadialGradient(
                colors: [
                    AppTheme.raised.opacity(colorScheme == .dark ? 0.36 : 0.65),
                    .clear
                ],
                center: .bottomLeading,
                startRadius: 10,
                endRadius: 320
            )
        }
    }
}

// MARK: - 2. 纸张撕线与左右半圆打孔

struct PerforatedTearLine: View {
    var showsNotches: Bool = true
    var notchSize: CGFloat = 12
    var notchColor: Color = AppTheme.bg
    var lineColor: Color = AppTheme.hairline

    var body: some View {
        HStack(spacing: 0) {
            if showsNotches {
                Circle()
                    .fill(notchColor)
                    .frame(width: notchSize, height: notchSize)
                    .offset(x: -notchSize * 0.5)
            }

            Rectangle()
                .fill(Color.clear)
                .frame(height: 1)
                .overlay(
                    GeometryReader { geo in
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: 0.5))
                            path.addLine(to: CGPoint(x: geo.size.width, y: 0.5))
                        }
                        .stroke(
                            lineColor,
                            style: StrokeStyle(lineWidth: 1, dash: [4, 4])
                        )
                    }
                )
                .padding(.horizontal, showsNotches ? 4 : 0)

            if showsNotches {
                Circle()
                    .fill(notchColor)
                    .frame(width: notchSize, height: notchSize)
                    .offset(x: notchSize * 0.5)
            }
        }
        .frame(height: showsNotches ? notchSize : 4)
        .allowsHitTesting(false)
    }
}

/// 垂直撕线（用于电影票副券）
struct VerticalPerforatedLine: View {
    var lineColor: Color = AppTheme.hairline

    var body: some View {
        GeometryReader { geo in
            Path { path in
                path.move(to: CGPoint(x: 0.5, y: 0))
                path.addLine(to: CGPoint(x: 0.5, y: geo.size.height))
            }
            .stroke(
                lineColor,
                style: StrokeStyle(lineWidth: 1, dash: [4, 4])
            )
        }
        .frame(width: 1)
        .allowsHitTesting(false)
    }
}

// MARK: - 3. 写实荔枝纹真皮卡包前袋轮廓与材质

struct StitchedLeatherPocketShape: InsettableShape {
    var cornerRadius: CGFloat = 22
    var notchWidth: CGFloat = 96
    var notchDepth: CGFloat = 18
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in rect: CGRect) -> Path {
        let rRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let w = rRect.width
        let h = rRect.height
        let minX = rRect.minX
        let minY = rRect.minY
        let maxX = rRect.maxX
        let maxY = rRect.maxY
        let r = max(0, min(cornerRadius - insetAmount, min(w, h) * 0.25))
        let halfNotch = min(notchWidth * 0.5, w * 0.30)
        let cx = rRect.midX

        var path = Path()
        path.move(to: CGPoint(x: minX, y: minY + r))
        path.addQuadCurve(to: CGPoint(x: minX + r, y: minY), control: CGPoint(x: minX, y: minY))
        path.addLine(to: CGPoint(x: cx - halfNotch, y: minY))
        path.addCurve(
            to: CGPoint(x: cx, y: minY + notchDepth),
            control1: CGPoint(x: cx - halfNotch * 0.55, y: minY),
            control2: CGPoint(x: cx - halfNotch * 0.42, y: minY + notchDepth)
        )
        path.addCurve(
            to: CGPoint(x: cx + halfNotch, y: minY),
            control1: CGPoint(x: cx + halfNotch * 0.42, y: minY + notchDepth),
            control2: CGPoint(x: cx + halfNotch * 0.55, y: minY)
        )
        path.addLine(to: CGPoint(x: maxX - r, y: minY))
        path.addQuadCurve(to: CGPoint(x: maxX, y: minY + r), control: CGPoint(x: maxX, y: minY))
        path.addLine(to: CGPoint(x: maxX, y: maxY - r))
        path.addQuadCurve(to: CGPoint(x: maxX - r, y: maxY), control: CGPoint(x: maxX, y: maxY))
        path.addLine(to: CGPoint(x: minX + r, y: maxY))
        path.addQuadCurve(to: CGPoint(x: minX, y: maxY - r), control: CGPoint(x: minX, y: maxY))
        path.closeSubpath()
        return path
    }
}

struct StitchedLeatherSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 24
    var notchWidth: CGFloat = 96
    var notchDepth: CGFloat = 20
    var showsTopLipShadow: Bool = true

    var body: some View {
        let shape = StitchedLeatherPocketShape(
            cornerRadius: cornerRadius,
            notchWidth: notchWidth,
            notchDepth: notchDepth
        )
        let textureName = colorScheme == .dark ? "tex_dark_leather" : "tex_saddle_leather"

        ZStack {
            // 底部厚皮边缘投影（增强卡片插入前袋的纵深）
            if showsTopLipShadow {
                shape
                    .fill(Color.black.opacity(colorScheme == .dark ? 0.55 : 0.24))
                    .offset(y: -3)
                    .blur(radius: 3)
                    .mask(
                        Rectangle()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .offset(y: -8)
                    )
            }

            // 真实荔枝纹小牛皮贴图填充 + 立体受光渐变
            shape
                .fill(
                    LinearGradient(
                        colors: [AppTheme.leatherTop, AppTheme.leatherBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay {
                    Image(textureName)
                        .resizable()
                        .scaledToFill()
                        .opacity(colorScheme == .dark ? 0.90 : 0.94)
                        .clipShape(shape)
                }
                .overlay {
                    // 顶部柔和鼓包高光 + 下沿压暗阴影
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.11 : 0.20),
                                Color.clear,
                                Color.black.opacity(colorScheme == .dark ? 0.42 : 0.26)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                }
                .overlay {
                    // 两侧与底部油边暗化轮廓
                    shape.strokeBorder(
                        Color(red: 0.18, green: 0.10, blue: 0.05).opacity(colorScheme == .dark ? 0.70 : 0.45),
                        lineWidth: 2.2
                    )
                }
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.52 : 0.26),
                    radius: 12,
                    x: 0,
                    y: 7
                )

            // 袋口弧线顶部皮革切面高光
            shape
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(colorScheme == .dark ? 0.20 : 0.42),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.2
                )

            // 压印凹槽缝线底沟
            shape
                .inset(by: 6.5)
                .stroke(
                    Color.black.opacity(colorScheme == .dark ? 0.58 : 0.30),
                    style: StrokeStyle(lineWidth: 2.2, lineCap: .round)
                )

            // 凸起奶油色打蜡手工缝线
            shape
                .inset(by: 6.5)
                .stroke(
                    Color(red: 0.96, green: 0.89, blue: 0.78).opacity(colorScheme == .dark ? 0.58 : 0.86),
                    style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [4.5, 3.8])
                )
        }
    }
}

// MARK: - 4. 拉丝金属表面 & 全彩阳极氧化芯片卡

struct BrushedMetalCardSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 14
    var tintOverlay: Color? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [AppTheme.metalLight, AppTheme.metalDark, AppTheme.metalLight.opacity(0.94)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // 细微拉丝金属纹路
            Canvas { ctx, size in
                let step: CGFloat = 2.6
                var y: CGFloat = 0
                let lineAlpha = colorScheme == .dark ? 0.04 : 0.05
                while y < size.height {
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: size.width, y: y))
                    ctx.stroke(p, with: .color((Int(y / step) % 2 == 0 ? Color.white : Color.black).opacity(lineAlpha)), lineWidth: 0.6)
                    y += step
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)

            if let tintOverlay {
                shape.fill(tintOverlay.opacity(colorScheme == .dark ? 0.16 : 0.10))
            }

            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(colorScheme == .dark ? 0.24 : 0.82),
                        Color.black.opacity(colorScheme == .dark ? 0.35 : 0.10)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1.1
            )
        }
    }
}

/// 阳极氧化全彩拉丝金属卡表面（对标真皮卡包参考图：带放射角向金属光泽 + 横向拉丝 + 高光倒角）
struct AnodizedMetalCardSurface: View {
    let palette: AccentPalette
    var isSilverVariant: Bool = false
    var cornerRadius: CGFloat = 15

    /// 卡片表面是否为深色（决定文字用亮白还是深炭色）
    static func usesLightText(palette: AccentPalette, isSilverVariant: Bool) -> Bool {
        if isSilverVariant { return false }
        switch palette {
        case .blue, .indigo, .purple, .pink, .red, .green:
            return true
        case .teal, .orange:
            return true
        }
    }

    private var gradientColors: [Color] {
        if isSilverVariant {
            return [
                Color(red: 0.86, green: 0.87, blue: 0.89),
                Color(red: 0.72, green: 0.74, blue: 0.77),
                Color(red: 0.89, green: 0.90, blue: 0.92),
                Color(red: 0.68, green: 0.70, blue: 0.73)
            ]
        }
        switch palette {
        case .blue:
            return [
                Color(red: 0.18, green: 0.24, blue: 0.44),
                Color(red: 0.28, green: 0.36, blue: 0.60),
                Color(red: 0.15, green: 0.20, blue: 0.38),
                Color(red: 0.34, green: 0.42, blue: 0.66)
            ]
        case .indigo:
            return [
                Color(red: 0.21, green: 0.22, blue: 0.42),
                Color(red: 0.34, green: 0.33, blue: 0.62),
                Color(red: 0.17, green: 0.18, blue: 0.36),
                Color(red: 0.38, green: 0.36, blue: 0.66)
            ]
        case .purple:
            return [
                Color(red: 0.34, green: 0.22, blue: 0.50),
                Color(red: 0.52, green: 0.34, blue: 0.72),
                Color(red: 0.26, green: 0.17, blue: 0.40),
                Color(red: 0.58, green: 0.40, blue: 0.76)
            ]
        case .pink:
            return [
                Color(red: 0.86, green: 0.43, blue: 0.39),
                Color(red: 0.76, green: 0.56, blue: 0.56),
                Color(red: 0.68, green: 0.66, blue: 0.69),
                Color(red: 0.88, green: 0.47, blue: 0.43)
            ]
        case .red:
            return [
                Color(red: 0.78, green: 0.29, blue: 0.26),
                Color(red: 0.89, green: 0.42, blue: 0.36),
                Color(red: 0.62, green: 0.22, blue: 0.20),
                Color(red: 0.86, green: 0.38, blue: 0.33)
            ]
        case .orange:
            return [
                Color(red: 0.78, green: 0.47, blue: 0.22),
                Color(red: 0.90, green: 0.64, blue: 0.36),
                Color(red: 0.64, green: 0.38, blue: 0.17),
                Color(red: 0.88, green: 0.60, blue: 0.33)
            ]
        case .teal:
            return [
                Color(red: 0.19, green: 0.60, blue: 0.68),
                Color(red: 0.44, green: 0.80, blue: 0.85),
                Color(red: 0.16, green: 0.52, blue: 0.60),
                Color(red: 0.50, green: 0.83, blue: 0.88)
            ]
        case .green:
            return [
                Color(red: 0.16, green: 0.47, blue: 0.37),
                Color(red: 0.30, green: 0.66, blue: 0.53),
                Color(red: 0.12, green: 0.38, blue: 0.30),
                Color(red: 0.34, green: 0.70, blue: 0.57)
            ]
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let baseColors = gradientColors

        ZStack {
            // 基础阳极氧化金属底色
            shape.fill(
                LinearGradient(
                    colors: [baseColors[0], baseColors[1], baseColors[2]],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // 放射状拉丝光泽（模拟金属卡折光）
            shape.fill(
                AngularGradient(
                    gradient: Gradient(colors: [
                        Color.white.opacity(0.22),
                        Color.clear,
                        Color.black.opacity(0.14),
                        Color.white.opacity(0.26),
                        Color.clear,
                        Color.black.opacity(0.12),
                        Color.white.opacity(0.22)
                    ]),
                    center: UnitPoint(x: 0.42, y: 0.46)
                )
            )
            .blendMode(.overlay)

            // 横向精密拉丝纹理
            Canvas { ctx, size in
                var y: CGFloat = 0
                let step: CGFloat = 1.8
                while y < size.height {
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: y))
                    p.addLine(to: CGPoint(x: size.width, y: y))
                    let isLight = Int(y * 1.7) % 3 == 0
                    ctx.stroke(
                        p,
                        with: .color((isLight ? Color.white : Color.black).opacity(isSilverVariant ? 0.055 : 0.065)),
                        lineWidth: 0.55
                    )
                    y += step
                }
            }
            .clipShape(shape)
            .allowsHitTesting(false)

            // CNC 倒角边缘高光与底影
            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.68),
                        Color.white.opacity(0.18),
                        Color.black.opacity(0.28)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1.15
            )
        }
    }
}

/// 立体金色 EMV 金属芯片
struct GoldEMVChipView: View {
    var width: CGFloat = 32
    var height: CGFloat = 23

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [
                        Color(red: 0.96, green: 0.87, blue: 0.60),
                        Color(red: 0.82, green: 0.68, blue: 0.36),
                        Color(red: 0.91, green: 0.79, blue: 0.48),
                        Color(red: 0.73, green: 0.56, blue: 0.25)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // 蚀刻触点线
            Canvas { ctx, size in
                let w = size.width
                let h = size.height
                var p = Path()
                p.move(to: CGPoint(x: w * 0.34, y: 0))
                p.addLine(to: CGPoint(x: w * 0.34, y: h))
                p.move(to: CGPoint(x: w * 0.66, y: 0))
                p.addLine(to: CGPoint(x: w * 0.66, y: h))
                p.move(to: CGPoint(x: 0, y: h * 0.35))
                p.addLine(to: CGPoint(x: w * 0.34, y: h * 0.35))
                p.move(to: CGPoint(x: 0, y: h * 0.65))
                p.addLine(to: CGPoint(x: w * 0.34, y: h * 0.65))
                p.move(to: CGPoint(x: w * 0.66, y: h * 0.35))
                p.addLine(to: CGPoint(x: w, y: h * 0.35))
                p.move(to: CGPoint(x: w * 0.66, y: h * 0.65))
                p.addLine(to: CGPoint(x: w, y: h * 0.65))
                p.addRoundedRect(
                    in: CGRect(x: w * 0.30, y: h * 0.22, width: w * 0.40, height: h * 0.56),
                    cornerSize: CGSize(width: 3, height: 3)
                )
                ctx.stroke(p, with: .color(Color(red: 0.42, green: 0.30, blue: 0.10).opacity(0.62)), lineWidth: 0.85)
            }
            .clipShape(shape)

            shape.strokeBorder(Color(red: 0.45, green: 0.32, blue: 0.10).opacity(0.45), lineWidth: 0.7)
        }
        .frame(width: width, height: height)
        .shadow(color: Color.black.opacity(0.22), radius: 1.5, x: 0, y: 1)
        .allowsHitTesting(false)
    }
}

// MARK: - 5. 3D 浮雕火漆蜡印 & 做旧圆形邮戳

struct WaxSealStampView: View {
    enum StampStyle {
        case waxSeal
        case inkPostmark
    }

    let text: String
    var subtitle: String? = nil
    var color: Color = AppTheme.waxRed
    var size: CGFloat = 60
    var angleDegrees: Double = -12
    var style: StampStyle = .waxSeal

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stamped: Bool = false

    var body: some View {
        Group {
            switch style {
            case .waxSeal:
                waxBody
            case .inkPostmark:
                postmarkBody
            }
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(angleDegrees))
        .scaleEffect(stamped || reduceMotion ? 1.0 : 1.45)
        .opacity(stamped || reduceMotion ? 1.0 : 0.0)
        .onAppear {
            guard !reduceMotion else {
                stamped = true
                return
            }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.56)) {
                stamped = true
            }
        }
        .allowsHitTesting(false)
    }

    private var waxBody: some View {
        ZStack {
            Image("prop_wax_seal")
                .resizable()
                .scaledToFit()
                .shadow(color: Color.black.opacity(0.32), radius: 4, x: 1, y: 3)

            // 凹刻内环
            Circle()
                .strokeBorder(
                    Color(red: 0.38, green: 0.04, blue: 0.04).opacity(0.35),
                    lineWidth: max(0.8, size * 0.02)
                )
                .padding(size * 0.21)

            VStack(spacing: 0.5) {
                Text(text)
                    .font(.system(size: max(9, size * 0.165), weight: .heavy, design: .serif))
                    .foregroundStyle(Color(red: 0.99, green: 0.90, blue: 0.84).opacity(0.92))
                    .shadow(color: Color(red: 0.28, green: 0.02, blue: 0.02).opacity(0.85), radius: 0.8, x: 0, y: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: max(6.5, size * 0.11), weight: .bold).monospacedDigit())
                        .foregroundStyle(Color(red: 0.98, green: 0.85, blue: 0.78).opacity(0.82))
                        .shadow(color: Color(red: 0.28, green: 0.02, blue: 0.02).opacity(0.75), radius: 0.5, x: 0, y: 0.7)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, size * 0.20)
        }
    }

    private var postmarkBody: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.06))
            Circle()
                .strokeBorder(color.opacity(0.72), lineWidth: 1.8)
            Circle()
                .strokeBorder(color.opacity(0.48), style: StrokeStyle(lineWidth: 0.9, dash: [3.2, 2.0]))
                .padding(4)

            // 邮政波浪横纹
            VStack(spacing: 2.5) {
                Capsule().fill(color.opacity(0.28)).frame(width: size * 0.42, height: 1)
                Spacer().frame(height: size * 0.30)
                Capsule().fill(color.opacity(0.28)).frame(width: size * 0.42, height: 1)
            }

            VStack(spacing: 1) {
                Text(text)
                    .font(.system(size: max(8.5, size * 0.165), weight: .bold, design: .rounded))
                    .foregroundStyle(color.opacity(0.88))
                    .lineLimit(1)
                    .minimumScaleFactor(0.68)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: max(7, size * 0.125), weight: .semibold).monospacedDigit())
                        .foregroundStyle(color.opacity(0.76))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
        }
    }
}

// MARK: - 6. 机械翻页钟数字片（带两侧金属铰链与 3D 翻片质感）

struct SplitFlapDigitView: View {
    @Environment(\.colorScheme) private var colorScheme
    let character: String
    var accentColor: Color? = nil
    var width: CGFloat = 32
    var height: CGFloat = 46

    var body: some View {
        let topTop = Color(red: 0.21, green: 0.20, blue: 0.18)
        let topBottom = Color(red: 0.14, green: 0.13, blue: 0.12)
        let botTop = Color(red: 0.11, green: 0.10, blue: 0.09)
        let botBottom = Color(red: 0.16, green: 0.15, blue: 0.13)
        let textColor = accentColor ?? Color(red: 0.97, green: 0.94, blue: 0.89)

        ZStack {
            // 外壳凹槽底框
            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                .fill(Color(red: 0.06, green: 0.06, blue: 0.05))
                .padding(-1.5)

            VStack(spacing: 1.5) {
                UnevenRoundedRectangle(
                    topLeadingRadius: 5.5,
                    bottomLeadingRadius: 1.5,
                    bottomTrailingRadius: 1.5,
                    topTrailingRadius: 5.5,
                    style: .continuous
                )
                .fill(LinearGradient(colors: [topTop, topBottom], startPoint: .top, endPoint: .bottom))

                UnevenRoundedRectangle(
                    topLeadingRadius: 1.5,
                    bottomLeadingRadius: 5.5,
                    bottomTrailingRadius: 5.5,
                    topTrailingRadius: 1.5,
                    style: .continuous
                )
                .fill(LinearGradient(colors: [botTop, botBottom], startPoint: .top, endPoint: .bottom))
            }

            Text(character)
                .font(.system(size: height * 0.56, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(textColor)
                .id(character)
                .contentTransition(.numericText(countsDown: true))
                .transition(.asymmetric(
                    insertion: .scale(scale: 0.9, anchor: .center).combined(with: .opacity),
                    removal: .opacity
                ))

            // 机械中轴深缝 + 顶部微弱高光线
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Color.black.opacity(0.75))
                    .frame(height: 1.6)
                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(height: 0.6)
            }

            // 两侧立体金属铰链耳柱
            HStack {
                RoundedRectangle(cornerRadius: 1)
                    .fill(LinearGradient(colors: [Color(white: 0.72), Color(white: 0.28)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 2.8, height: 10)
                    .offset(x: -1.4)
                Spacer()
                RoundedRectangle(cornerRadius: 1)
                    .fill(LinearGradient(colors: [Color(white: 0.72), Color(white: 0.28)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 2.8, height: 10)
                    .offset(x: 1.4)
            }
        }
        .frame(width: width, height: height)
        .overlay(
            RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(colorScheme == .dark ? 0.16 : 0.22), Color.black.opacity(0.35)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
        )
        .shadow(color: Color.black.opacity(0.26), radius: 3, x: 0, y: 2)
    }
}

// MARK: - 7. 矢量条形码组件（工牌、电影票根、卡砖铭牌、登机牌复用）

struct BarcodeStripView: View {
    let seed: String
    var vertical: Bool = false
    var color: Color = AppTheme.textPrimary.opacity(0.78)

    var body: some View {
        Canvas { ctx, size in
            var hash: UInt64 = 14695981039346656037
            for byte in seed.utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 1099511628211
            }

            if vertical {
                var y: CGFloat = 0
                while y < size.height {
                    hash = hash &* 6364136223846793005 &+ 1442695040888963407
                    let barH: CGFloat = CGFloat((hash >> 32) % 3) + 1.0
                    let gap: CGFloat = CGFloat((hash >> 36) % 3) + 1.2
                    if y + barH <= size.height {
                        ctx.fill(Path(CGRect(x: 0, y: y, width: size.width, height: barH)), with: .color(color))
                    }
                    y += barH + gap
                }
            } else {
                var x: CGFloat = 0
                while x < size.width {
                    hash = hash &* 6364136223846793005 &+ 1442695040888963407
                    let barW: CGFloat = CGFloat((hash >> 32) % 3) + 1.0
                    let gap: CGFloat = CGFloat((hash >> 36) % 3) + 1.2
                    if x + barW <= size.width {
                        ctx.fill(Path(CGRect(x: x, y: 0, width: barW, height: size.height)), with: .color(color))
                    }
                    x += barW + gap
                }
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 8. 立体银色金属回形针（排班表“本人”行别针）

struct SilverPaperclipView: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let cy = h * 0.5

            func makeClipPath() -> Path {
                var p = Path()
                p.move(to: CGPoint(x: w * 0.72, y: cy - h * 0.14))
                p.addLine(to: CGPoint(x: w * 0.24, y: cy - h * 0.14))
                p.addArc(center: CGPoint(x: w * 0.24, y: cy), radius: h * 0.14, startAngle: .degrees(-90), endAngle: .degrees(-270), clockwise: true)
                p.addLine(to: CGPoint(x: w * 0.80, y: cy + h * 0.14))
                p.addArc(center: CGPoint(x: w * 0.80, y: cy - h * 0.04), radius: h * 0.18, startAngle: .degrees(90), endAngle: .degrees(-90), clockwise: true)
                p.addLine(to: CGPoint(x: w * 0.18, y: cy - h * 0.22))
                p.addArc(center: CGPoint(x: w * 0.18, y: cy + h * 0.02), radius: h * 0.24, startAngle: .degrees(-90), endAngle: .degrees(-270), clockwise: true)
                p.addLine(to: CGPoint(x: w * 0.66, y: cy + h * 0.26))
                return p
            }

            let clip = makeClipPath()
            // 接触阴影
            ctx.translateBy(x: 0.8, y: 1.8)
            ctx.stroke(clip, with: .color(Color.black.opacity(0.28)), style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
            ctx.translateBy(x: -0.8, y: -1.8)

            // 暗银外轮廓
            ctx.stroke(clip, with: .color(Color(red: 0.48, green: 0.50, blue: 0.53)), style: StrokeStyle(lineWidth: 2.8, lineCap: .round, lineJoin: .round))
            // 钢丝柱体银灰中调
            ctx.stroke(clip, with: .color(Color(red: 0.79, green: 0.81, blue: 0.84)), style: StrokeStyle(lineWidth: 1.9, lineCap: .round, lineJoin: .round))
            // 柱面白色镜面高光
            ctx.translateBy(x: -0.25, y: -0.45)
            ctx.stroke(clip, with: .color(Color.white.opacity(0.86)), style: StrokeStyle(lineWidth: 0.75, lineCap: .round, lineJoin: .round))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 9. 拟物棉纸手账卡片修饰符

private struct TactilePaperCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let highlightedBorder: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(AppTheme.paper)
                    Image("tex_cotton_paper")
                        .resizable(resizingMode: .tile)
                        .opacity(colorScheme == .dark ? 0.045 : 0.14)
                        .clipShape(shape)
                        .allowsHitTesting(false)
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            highlightedBorder ?? Color.white.opacity(colorScheme == .dark ? 0.10 : 0.85),
                            highlightedBorder ?? AppTheme.hairline,
                            highlightedBorder ?? Color.black.opacity(colorScheme == .dark ? 0.30 : 0.09)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: highlightedBorder != nil ? 1.3 : 1.0
                )
            )
            .shadow(
                color: colorScheme == .dark ? Color.black.opacity(0.26) : Color(red: 0.22, green: 0.16, blue: 0.10).opacity(0.08),
                radius: 7,
                x: 0,
                y: 3
            )
            .shadow(
                color: colorScheme == .dark ? .clear : Color.black.opacity(0.03),
                radius: 1.5,
                x: 0,
                y: 1
            )
    }
}

extension View {
    func tactilePaperCard(
        cornerRadius: CGFloat = AppTheme.cardRadius,
        highlightedBorder: Color? = nil
    ) -> some View {
        modifier(TactilePaperCardModifier(cornerRadius: cornerRadius, highlightedBorder: highlightedBorder))
    }
}
