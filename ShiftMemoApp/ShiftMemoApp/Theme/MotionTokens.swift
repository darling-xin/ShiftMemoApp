import SwiftUI

/// 全局动效时长、阻尼曲线与触控反馈令牌（遵循减少动态效果 Reduced Motion 降级原则）
enum AppMotion {
    static let pressDown: Animation = .easeOut(duration: 0.11)
    static let pressRelease: Animation = .snappy(duration: 0.22, extraBounce: 0.08)
    static let selection: Animation = .snappy(duration: 0.24, extraBounce: 0.04)
    static let layout: Animation = .snappy(duration: 0.28, extraBounce: 0.0)
    static let reduced: Animation = .easeOut(duration: 0.16)

    static func responsive(_ animation: Animation, reduceMotion: Bool) -> Animation {
        reduceMotion ? reduced : animation
    }
}

/// 统一按压态反馈（Scale Feedback + Press Rebound）：按下时轻微缩放，松手弹簧回弹，遵循减少动态效果
struct TactilePressButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97
    var pressedOpacity: Double = 0.92

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? pressedOpacity : 1.0)
            .animation(
                configuration.isPressed
                    ? AppMotion.pressDown
                    : AppMotion.responsive(AppMotion.pressRelease, reduceMotion: reduceMotion),
                value: configuration.isPressed
            )
    }
}

extension ButtonStyle where Self == TactilePressButtonStyle {
    static var tactileCard: TactilePressButtonStyle {
        TactilePressButtonStyle(pressedScale: 0.975, pressedOpacity: 0.94)
    }

    static var tactileControl: TactilePressButtonStyle {
        TactilePressButtonStyle(pressedScale: 0.955, pressedOpacity: 0.88)
    }
}

/// 克制骨架屏微光（Shimmer）：1.5s 匀速单向扫光，开启减少动态效果时自动降级为静态占位
private struct SkeletonShimmerModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var phase: CGFloat = -1.0

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        let bandWidth = max(proxy.size.width * 0.55, 80)
                        let travel = proxy.size.width + bandWidth * 2

                        LinearGradient(
                            colors: [
                                Color.clear,
                                Color.white.opacity(colorScheme == .dark ? 0.10 : 0.45),
                                Color.clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: bandWidth, height: proxy.size.height)
                        .offset(x: -bandWidth + (phase + 1.0) * 0.5 * travel)
                    }
                    .clipped()
                    .allowsHitTesting(false)
                    .onAppear {
                        phase = -1.0
                        withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                            phase = 1.0
                        }
                    }
                }
            }
            .mask(content)
    }
}

extension View {
    func skeletonShimmer() -> some View {
        modifier(SkeletonShimmerModifier())
    }
}
