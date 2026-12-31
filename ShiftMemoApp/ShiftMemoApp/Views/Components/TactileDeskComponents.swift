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
            let dy2 = Float(sin(t * 0.74 + 0.6) * 0.07)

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
                    SIMD2(0.0, 0.0), SIMD2(0.5, 0.0), SIMD2(1.0, 0.0),
                    SIMD2(0.0, 0.5), SIMD2(0.5 + dx, 0.46 + dy), SIMD2(1.0, 0.5),
                    SIMD2(0.0, 1.0), SIMD2(0.5 + dx2, 1.0 + min(0, dy2) * 0.0), SIMD2(1.0, 1.0)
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

// MARK: - 3. 缝线皮革卡包前袋轮廓与材质

struct StitchedLeatherPocketShape: Shape {
    var cornerRadius: CGFloat = 22
    var notchWidth: CGFloat = 96
    var notchDepth: CGFloat = 18

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let r = min(cornerRadius, min(w, h) * 0.25)
        let halfNotch = min(notchWidth * 0.5, w * 0.30)
        let cx = w * 0.5

        var path = Path()
        path.move(to: CGPoint(x: 0, y: r))
        path.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: cx - halfNotch, y: 0))
        path.addCurve(
            to: CGPoint(x: cx, y: notchDepth),
            control1: CGPoint(x: cx - halfNotch * 0.55, y: 0),
            control2: CGPoint(x: cx - halfNotch * 0.42, y: notchDepth)
        )
        path.addCurve(
            to: CGPoint(x: cx + halfNotch, y: 0),
            control1: CGPoint(x: cx + halfNotch * 0.42, y: notchDepth),
            control2: CGPoint(x: cx + halfNotch * 0.55, y: 0)
        )
        path.addLine(to: CGPoint(x: w - r, y: 0))
        path.addQuadCurve(to: CGPoint(x: w, y: r), control: CGPoint(x: w, y: 0))
        path.addLine(to: CGPoint(x: w, y: h - r))
        path.addQuadCurve(to: CGPoint(x: w - r, y: h), control: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: r, y: h))
        path.addQuadCurve(to: CGPoint(x: 0, y: h - r), control: CGPoint(x: 0, y: h))
        path.closeSubpath()
        return path
    }
}

struct StitchedLeatherSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 22
    var notchWidth: CGFloat = 96
    var notchDepth: CGFloat = 18

    var body: some View {
        let shape = StitchedLeatherPocketShape(
            cornerRadius: cornerRadius,
            notchWidth: notchWidth,
            notchDepth: notchDepth
        )
        ZStack {
            shape
                .fill(
                    LinearGradient(
                        colors: [AppTheme.leatherTop, AppTheme.leatherBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.20),
                    radius: 12,
                    x: 0,
                    y: 6
                )

            // 顶部细微皮革边缘高光
            shape
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(colorScheme == .dark ? 0.14 : 0.30), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )

            // 内缩手工缝线
            shape
                .inset(by: 7)
                .stroke(
                    AppTheme.leatherStitch,
                    style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [4.5, 4])
                )
        }
    }
}

// MARK: - 4. 拉丝金属表面

struct BrushedMetalCardSurface: View {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 14
    var tintOverlay: Color? = nil

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        ZStack {
            shape.fill(
                LinearGradient(
                    colors: [AppTheme.metalLight, AppTheme.metalDark, AppTheme.metalLight.opacity(0.92)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

            // 极淡拉丝纹理
            Canvas { ctx, size in
                let step: CGFloat = 3.0
                var y: CGFloat = 0
                let lineAlpha = colorScheme == .dark ? 0.035 : 0.045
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
                shape.fill(tintOverlay.opacity(colorScheme == .dark ? 0.14 : 0.10))
            }

            shape.strokeBorder(
                LinearGradient(
                    colors: [
                        Color.white.opacity(colorScheme == .dark ? 0.20 : 0.72),
                        AppTheme.hairline
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                lineWidth: 1
            )
        }
    }
}

// MARK: - 5. 火漆印章 / 圆形邮戳

struct WaxSealStampView: View {
    let text: String
    var subtitle: String? = nil
    var color: Color = AppTheme.waxRed
    var size: CGFloat = 60
    var angleDegrees: Double = -12

    var body: some View {
        ZStack {
            Circle()
                .fill(color.opacity(0.10))
            Circle()
                .strokeBorder(color.opacity(0.82), lineWidth: 2)
            Circle()
                .strokeBorder(color.opacity(0.60), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
                .padding(4)

            VStack(spacing: 1) {
                Text(text)
                    .font(.system(size: max(10, size * 0.19), weight: .bold))
                    .foregroundStyle(color.opacity(0.90))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: max(7, size * 0.12), weight: .medium).monospacedDigit())
                        .foregroundStyle(color.opacity(0.72))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 6)
        }
        .frame(width: size, height: size)
        .rotationEffect(.degrees(angleDegrees))
        .allowsHitTesting(false)
    }
}

// MARK: - 6. 机械翻页钟数字片

struct SplitFlapDigitView: View {
    @Environment(\.colorScheme) private var colorScheme
    let character: String
    var accentColor: Color? = nil
    var width: CGFloat = 32
    var height: CGFloat = 46

    var body: some View {
        let topColor = colorScheme == .dark ? Color(red: 0.17, green: 0.16, blue: 0.15) : Color(red: 0.18, green: 0.16, blue: 0.14)
        let bottomColor = colorScheme == .dark ? Color(red: 0.12, green: 0.11, blue: 0.10) : Color(red: 0.13, green: 0.12, blue: 0.10)
        let textColor = accentColor ?? Color(red: 0.96, green: 0.93, blue: 0.88)

        ZStack {
            VStack(spacing: 1) {
                UnevenRoundedRectangle(
                    topLeadingRadius: 6,
                    bottomLeadingRadius: 2,
                    bottomTrailingRadius: 2,
                    topTrailingRadius: 6,
                    style: .continuous
                )
                .fill(topColor)

                UnevenRoundedRectangle(
                    topLeadingRadius: 2,
                    bottomLeadingRadius: 6,
                    bottomTrailingRadius: 6,
                    topTrailingRadius: 2,
                    style: .continuous
                )
                .fill(bottomColor)
            }

            Text(character)
                .font(.system(size: height * 0.56, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(textColor)
                .contentTransition(.numericText())

            // 中轴折缝与两侧微缩金属铆钉
            Rectangle()
                .fill(Color.black.opacity(0.55))
                .frame(height: 1.5)

            HStack {
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 3, height: 3)
                Spacer()
                Circle()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 3, height: 3)
            }
            .padding(.horizontal, 2)
        }
        .frame(width: width, height: height)
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.8)
        )
        .shadow(color: Color.black.opacity(0.16), radius: 2, x: 0, y: 1)
    }
}

// MARK: - 7. 拟物手账纸卡片修饰符

private struct TactilePaperCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let cornerRadius: CGFloat
    let highlightedBorder: Color?

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(shape.fill(AppTheme.paper))
            .overlay(shape.strokeBorder(highlightedBorder ?? AppTheme.hairline, lineWidth: 1))
            .shadow(
                color: colorScheme == .dark ? .clear : Color.black.opacity(0.05),
                radius: 6,
                x: 0,
                y: 2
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
